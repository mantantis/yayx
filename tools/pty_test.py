#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.
"""Checks the PTY runner with a stand-in for yay; touches neither pacman nor the system.

Usage: pty_test.py <ptytest binary>"""
import fcntl, os, pty, re, select, signal, struct, subprocess, sys, tempfile, termios, time
from concurrent.futures import ThreadPoolExecutor

BIN = os.path.abspath(sys.argv[1])
TABLE = "Paket (2)    Alte Version  Neue Version  Netto-Veränderung  Größe des Downloads"
FAKE = r'''
import os, signal, sys, time
signal.signal(signal.SIGHUP, lambda *a: (open(sys.argv[1], "a").write("HUP\n"), os._exit(99)))
def p(s, t=0.02): sys.stdout.write(s); sys.stdout.flush(); time.sleep(t)
p(":: Vollständige Systemaktualisierung wird gestartet …\n")
p("''' + TABLE + r'''\n\n")
p("extra/alpha  1.0-1         2.0-1                  0,10 MiB             1,00 MiB\n")
p("extra/beta   1.0-1         1.1-1                  0,10 MiB             2,00 MiB\n\n")
p("Gesamtgröße des Downloads:  3,00 MiB\n\n")
p(":: Installation fortsetzen? [J/n] ", 0)
p("got<%s>\n" % sys.stdin.readline().strip())
p(":: Paketänderungen werden verarbeitet …\n")
for i, n in ((1, "alpha"), (2, "beta")):
    for q in (0, 50, 100): p("(%d/2) Aktualisiert wird %s  [%-10s] %3d%%%s" % (i, n, "#" * (q // 10), q, "\n" if q == 100 else "\r"))
p("Warnung: merkwürdige Zeile mit Ümläuten\n")
p(":: Post-transaction-Hooks werden gestartet …\n")
p("(1/1) Reloading system manager configuration\n", 0.1)
b = "Schluß äöü\n".encode()
for c in b: os.write(1, bytes([c])); time.sleep(0.002)
p("the end\n")
open(sys.argv[1], "a").write("done\n")
sys.exit(7)
'''
bad = 0


def check(name, ok, info=""):
    global bad
    if not ok:
        bad += 1
        print("FAILED", name, info)


def session(kind, word, code, *, after=None, limit=20, tube=False, flags=0, old=""):
    """Runs the stand-in; returns output, exit status, its own log, the error log and whether the terminal was put back."""
    with tempfile.TemporaryDirectory() as d:
        script, mark, log = (os.path.join(d, n) for n in ("fake.py", "mark", "error.log"))
        open(script, "w").write(code)
        if old:
            open(log, "w").write(old)
        master, slave = pty.openpty()
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 100, 0, 0))
        before = termios.tcgetattr(slave)
        fcntl.fcntl(slave, fcntl.F_SETFL, fcntl.fcntl(slave, fcntl.F_GETFL) | flags)
        p = subprocess.Popen([BIN, kind, word, log, sys.executable, script, mark], stdin=slave, stdout=slave, stderr=slave, start_new_session=True, env=os.environ | ({"TUBE": "1"} if tube else {}))
        out, end, answered = b"", time.time() + limit, False
        while time.time() < end:
            gone = p.poll() is not None  # asked first, or its last words get lost
            if select.select([master], [], [], 0.05)[0]:
                out += os.read(master, 65536)
            elif gone:
                break
            if not answered and b"[J/n]" in out:
                answered = True
                os.write(master, "jä\r".encode())
            if after:
                after(p, out, slave, master)
        hung = p.poll() is None
        if hung:
            p.kill()
        same = termios.tcgetattr(slave) == before
        read = lambda f: open(f).read() if os.path.exists(f) else ""
        r = out.decode(errors="replace"), "hung" if hung else p.wait(), read(mark), read(log), same
        os.close(master)
        os.close(slave)
        return r


def plain(s):
    return re.sub(r"\x1b_G.*?\x1b\\|\x1b\[[0-9;:?]*[A-Za-z]", "", s)


def survives(kind, word, tube=False):
    out, code, mark, log, same = session(kind, word, FAKE, tube=tube)
    n, t = f"{kind} at {word!r}" + (" with the tube" if tube else ""), plain(out)
    if tube:
        check(n + ": no film stays", out.count("C=1,z=10,") == out.count("a=d,d=I,i=5242887") + out.count("a=d,d=I,i=5242888") > 0, (out.count("C=1,z=10,"), re.findall("a=d,d=I,i=\\d+", out)))
    check(n + ": exit status", code == 7, code)
    check(n + ": yay undisturbed", mark == "done\n", mark)
    check(n + ": terminal restored", same)
    check(n + ": cursor visible", out.rfind("\x1b[?25h") >= out.rfind("\x1b[?25l"))
    for w in ("alpha", "beta", "got<jä>", "merkwürdige Zeile mit Ümläuten", "Schluß äöü", "the end", "fortsetzen? [J/n]"):
        check(n + ": shows " + w, w in t, t[-1500:])
    broken = kind not in ("none", "raw", "late")
    if kind != "raw" and word not in ("beta   1", "Gesamtgr", "fortsetzen"):
        check(n + ": manifest drawn", "2 packages · 3,00 MiB" in t and TABLE not in t, t)
    check(n + ": noted", ("drawing failed" in log) == broken and ("drawing failed" in t) == broken, (log, t[-300:]))
    if broken:
        check(n + ": question once", t.count("fortsetzen?") == 1, t.count("fortsetzen?"))
        if word in ("beta   1", "Gesamtgr", "fortsetzen"):
            check(n + ": table in the original", "extra/alpha  1.0-1" in t and t.count("extra/beta") == 1, t)


def from_the_start(kind):
    """yayx falls over before yay runs: yay has to run all the same."""
    out, code, mark, log, same = session(kind, "the start", FAKE)
    n = f"{kind} before yay"
    check(n + ": yay undisturbed", (code, mark) == (7, "done\n"), (code, mark, out[-500:]))
    check(n + ": terminal restored", same)
    check(n + ": bare", TABLE in out and "got<jä>" in out and "the end" in out, out[-1500:])
    check(n + ": noted", "drawing failed" in log and "yay runs unadorned" in out, (log, out[:300]))


def paste():
    """More typed than yay takes: its output still gets through, and so does a signal."""
    code = "import signal, sys, time\nprint('ready', flush=True)\ntime.sleep(1)\nprint('y' * 300000, flush=True)\nprint('the end', flush=True)\ntime.sleep(10)"
    typed, sent = [0], []

    def type_on(p, out, _, master):
        if b"ready" in out and typed[0] < 300:
            os.set_blocking(master, False)
            try:
                while typed[0] < 300:
                    os.write(master, b"z" * 1023 + b"\n")
                    typed[0] += 1
            except BlockingIOError:
                pass
        if b"the end" in out and not sent:
            sent.append(1)
            p.send_signal(signal.SIGTERM)
    r = session("none", "", code, after=type_on, limit=8)
    check("a long paste", r[1] == 143 and "the end" in r[0] and r[4], (r[1], typed, r[0][-200:]))


def crowded():
    """Somebody else has made the terminal non-blocking: nothing may get lost."""
    code = "import sys\nfor i in range(20000): print('%05d' % i, 'x' * 60)"
    r = session("none", "", code, after=lambda *_: time.sleep(0.002), flags=os.O_NONBLOCK)
    n = len(re.findall(r"\d{5} x{60}\r\n", r[0]))
    check("non-blocking terminal", r[1] == 0 and n == 20000, (r[1], n))


def full_log():
    """The error log does not grow for good, but what is new gets in."""
    line = "1790000000 drawing failed: before\n"
    for n, stays in ((10, True), (4000, False)):
        log = session("panic", "50%", FAKE, old=line * n)[3]
        check(f"error log of {n} lines", log.count("drawing failed") == (n + 1 if stays else 1) and "before" not in log.splitlines()[-1], (len(log), log[-200:]))


def background():
    """A process left behind keeps the terminal open: yayx must end with yay all the same."""
    code = FAKE.replace("sys.exit(7)", "import subprocess; subprocess.Popen(['sleep', '15'], start_new_session=True); sys.exit(7)")
    t = time.time()
    r = session("none", "", code)
    check("background process", r[1] == 7 and time.time() - t < 8, (r[1], time.time() - t))


def signals():
    code = "import os, signal, time\nsignal.signal(signal.SIGTERM, lambda *a: (os.write(1, b'told'), os._exit(5)))\nos.write(1, b'ready\\n')\ntime.sleep(10)"
    sent = []

    def term(p, out, *_):
        if b"ready" in out and not sent:
            sent.append(1)
            p.send_signal(signal.SIGTERM)
    r = session("none", "", code, after=term)
    check("SIGTERM reaches yay", r[1] == 5 and "told" in r[0] and r[4], r)
    r = session("none", "", "import os, signal\nos.kill(os.getpid(), signal.SIGKILL)")
    check("killed yay", r[1] == 137, r[1])


def window():
    code = "import os, signal, time\nsay = lambda w: os.write(1, b'%s %d\\n' % (w, os.get_terminal_size().columns))\nsignal.signal(signal.SIGWINCH, lambda *a: (say(b'now'), os._exit(0)))\nsay(b'ready')\ntime.sleep(10)"
    sent = []

    def grow(p, out, slave, _):
        if b"ready" in out and not sent:
            sent.append(1)
            fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 50, 133, 0, 0))
            p.send_signal(signal.SIGWINCH)
    r = session("none", "", code, after=grow)
    check("window size", "ready 100" in r[0] and "now 133" in r[0], r[0])


jobs = [(survives, k, w) for k in ("error", "panic", "segv", "stack") for w in ("beta   1", "Gesamtgr", "fortsetzen", "50%", "Warnung", "Reloading")]
jobs += [(survives, k, w, True) for k in ("error", "panic", "segv", "stack") for w in ("50%", "the curtain")] + [(survives, "none", "", True)]
jobs += [(survives, "loop", w) for w in ("50%", "Reloading")] + [(from_the_start, k) for k in ("panic", "segv", "stack", "loop")] + [(paste,), (crowded,), (full_log,)]
jobs += [(survives, "none", ""), (survives, "raw", ""), (survives, "late", ""), (background,), (signals,), (window,)]
with ThreadPoolExecutor(8) as pool:
    for f in [pool.submit(*j) for j in jobs]:
        f.result()
print(f"{len(jobs)} sessions,", f"{bad} failures" if bad else "all fine")
sys.exit(bad > 0)
