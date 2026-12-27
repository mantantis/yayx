#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.
"""Runs the finished program with stand-ins for yay, journalctl, pacman, fc-list and kitty.

Usage: run_test.py <yayx binary>
Where /usr/bin/yay exists, bubblewrap hides it behind the stand-in; without bubblewrap the test refuses to run."""
import fcntl, json, os, pathlib, pty, re, select, shutil, struct, subprocess, sys, tempfile, termios, time
from concurrent.futures import ThreadPoolExecutor

BIN = os.path.abspath(sys.argv[1])
YAY = "/usr/bin/yay"
STAND_IN = """#!/bin/sh
printf '%s' "$(basename "$0")" >> "$CALLS"; printf ' <%s>' "$@" >> "$CALLS"; echo >> "$CALLS"
"""
FAKES = {
    "yay": 'echo ":: Synchronizing package databases..."; ${YAY_SAYS:+echo "$YAY_SAYS"}; [ -z "$YAY_GRUMBLES" ] || echo "$YAY_GRUMBLES" >&2; echo "the end"; exit ${YAY_CODE:-0}',
    "kitty": "",
    "fc-list": 'echo "$1"',
    "pacman": 'ls -l /proc/$$/fd | grep -q ptmx && echo "pacman holds the terminal" >> "$CALLS"; [ "$1" = -Qqo ] && echo owner-of-it; [ "$1" = -Qdtq ] && echo "$ORPHAN"; exit 0',
    "journalctl": """case "$*" in
*MESSAGE_ID*) sleep ${JOURNAL_SLEEP:-0}; echo '{"__REALTIME_TIMESTAMP":"1800000000123000","COREDUMP_EXE":"/usr/bin/true","COREDUMP_SIGNAL_NAME":"SIGSEGV"}'; echo nonsense;;
*) echo "1790000000.5 first line";;
esac""",
}
if os.path.exists(YAY) and not shutil.which("bwrap"):
    sys.exit("run_test.py: yay is installed but bubblewrap is not; not risking a real upgrade")
NAMESPACES = subprocess.run(["unshare", "-r", "true"], capture_output=True).returncode == 0
bad = 0


def check(name, ok, info=""):
    global bad
    if not ok:
        bad += 1
        print("FAILED", name, info)


def run(args, *, tty=True, config=None, installed=True, bare=True, first=(), root=False, stderr=None, **more):
    """→ exit status, output, calls of the stand-ins, saved configuration, remembered crashes.

    `first` goes to the front of PATH: "loop" has a yay that is yayx, "folder" one that is a directory, "other" a real one."""
    with tempfile.TemporaryDirectory() as d:
        d = pathlib.Path(d)
        for name, body in FAKES.items():
            f = d / "bin" / name
            f.parent.mkdir(exist_ok=True)
            f.write_text(STAND_IN + body + "\n")
            f.chmod(0o755 if installed or name != "yay" else 0o644)
        for name in ("loop", "folder/yay", "other"):
            (d / name).mkdir(parents=True)
        (d / "loop/yay").symlink_to(BIN)
        (d / "other/yay").write_text(STAND_IN + FAKES["yay"] + "\n")
        (d / "other/yay").chmod(0o755)
        if config:
            (d / "config/yayx").mkdir(parents=True)
            (d / "config/yayx/config").write_text(config)
        env = {"PATH": "".join(f"{d}/{n}:" for n in first) + f"{d}/bin:/usr/bin:/bin", "HOME": str(d), "CALLS": str(d / "calls"), "TERM": "xterm-256color", "LANG": "en_US.UTF-8",
               "XDG_CONFIG_HOME": str(d / "config"), "XDG_STATE_HOME": str(d / "state"), **more}
        cmd = [BIN, *args]
        if first:
            cmd = ["prlimit", "--cpu=5", "--", *cmd]  # ends a yayx that starts itself forever
        if root:
            cmd = ["unshare", "-r", *cmd] if NAMESPACES else ["sudo", "-n", "env", *(f"{k}={v}" for k, v in env.items()), *cmd]
        if os.path.exists(YAY):
            cmd = ["bwrap", "--dev-bind", "/", "/", "--ro-bind", str(d / "bin/yay"), YAY, "--die-with-parent", "--", *cmd]
        out = b""
        if tty:
            master, slave = pty.openpty()
            fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 100, 0, 0))
            p = subprocess.Popen(cmd, stdin=slave, stdout=slave, stderr=slave if stderr is None else stderr, env=env, start_new_session=True)
            os.close(slave)
            end = time.time() + 30
            while time.time() < end:
                gone = p.poll() is not None  # asked first, or its last words get lost
                if select.select([master], [], [], 0.05)[0]:
                    try:
                        out += os.read(master, 65536)
                    except OSError:
                        break
                elif gone:
                    break
                if b"Setup Utility" in out:
                    os.write(master, b"q")
            os.close(master)
        else:
            p = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT if stderr is None else stderr, env=env)
            out = p.communicate(timeout=30)[0]
        code = p.wait(10)
        read = lambda n: (d / n).read_text() if (d / n).exists() else ""
        crashes = read("state/yayx/crashes.json")
        for f in (d / "state").glob("yayx/*.json"):
            check(f"{args}: {f.name} is nobody else's business", f.stat().st_mode & 0o77 == 0, oct(f.stat().st_mode))
        out = out.decode(errors="replace")
        return code, re.sub(r"\x1b_G.*?\x1b\\|\x1b\[[0-9;:?]*[A-Za-z]", "", out) if bare else out, read("calls").splitlines(), read("config/yayx/config"), json.loads(crashes)["crashes"] if crashes else None


def yays(calls):
    return [c for c in calls if c.startswith("yay")]


def stays_off(args, tty):
    """These do something else, or complain; yay must not start."""
    code, out, calls, *_ = run(args, tty=tty)
    check(f"{args} tty={tty}: no yay", not yays(calls), calls)
    check(f"{args} tty={tty}: says something", out.strip() or "--setup-window" in args, out)


def passes(args, expect, tty):
    code, out, calls, *_ = run(args, tty=tty, YAY_CODE="3")
    check(f"{args} tty={tty}: exit status", code == 3, (code, out))
    check(f"{args} tty={tty}: arguments", yays(calls) == ["yay" + "".join(f" <{a}>" for a in expect) if expect else "yay <>"], calls)


def crashes(args, noted, **more):
    code, out, calls, _, got = run(args, YAY_CODE="5", **more)
    n = f"crashes after {args} {more}"
    check(n + ": exit status", code == 5, (code, out))
    check(n, (got == [{"t": 1800000000.123, "exe": "/usr/bin/true", "pkg": "owner-of-it", "sig": "SIGSEGV"}]) if noted else got is None, got)
    check(n + ": silent", "the end" in out and "SIGSEGV" not in out and "owner" not in out, out)


def missing(tty):
    """Without yay there is a word about it, and no report on a run that never was."""
    code, out, calls, _, got = run(["-Syu"], tty=tty, installed=False)
    check(f"yay missing tty={tty}: exit status", code == 127, (code, out))
    check(f"yay missing tty={tty}: says so, once", out.count("yay is not installed") == 1 and len(out.strip().splitlines()) == 1, out)
    check(f"yay missing tty={tty}: leaves it at that", not calls and got is None, (calls, got))


def itself():
    """A link named yay that leads back to yayx is no yay. No terminal here: a relapse would nest one in the other."""
    code, out, calls, *_ = run(["-Qu"], tty=False, installed=False, first=["loop"])
    check("only yayx itself: says so", code == 127 and out.count("yay is not installed") == 1 and not calls, (code, out, calls))
    code, out, calls, *_ = run(["-Qu"], tty=False, installed=False, first=["loop", "folder", "other"], YAY_CODE="3")
    check("yay behind yayx itself", code == 3 and yays(calls) == ["yay <-Qu>"], (code, out, calls))


def helpers():
    """yay's terminal is not for the programs the report asks."""
    calls = run(["-Syu"])[2]
    check("the report asks pacman", any(c.startswith("pacman <") for c in calls), calls)
    check("yay's terminal stays with yayx", "pacman holds the terminal" not in calls, calls)


def odd_name():
    """A name that looks like an option is a name."""
    calls = [c for c in run(["-Syu"], ORPHAN="--root=x")[2] if "--root=x" in c]
    check("odd package name", calls and all("<--> <--root=x>" in c for c in calls), calls)


def anywhere():
    """Position-independent, so that nobody knows beforehand where its code lies."""
    with open(BIN, "rb") as f:
        head = f.read(18)
    check("position-independent", struct.unpack_from("<H", head, 16)[0] == 3, head)  # ET_DYN


def as_root(tty):
    if not NAMESPACES and "GITHUB_ACTIONS" not in os.environ:
        return print("skipped: root, needs user namespaces")
    for args in (["-Syu"], [], ["--set-theme=boss-hp"], ["--setup"]):
        code, out, calls, cfg, got = run(args, tty=tty, root=True)
        check(f"root, {args} tty={tty}", code == 1 and out.count("not as root") == 1 and not calls and not cfg and got is None, (code, out, calls, cfg))
    for a in ("--yayx-version", "--yayx-help"):
        code, out, *_ = run([a], tty=tty, root=True)
        check(f"root, {a} tty={tty}", code == 0 and "Mausmann" in out, (code, out))


def slip(typed, meant):
    code, out, calls, *_ = run([typed])
    check(f"{typed}: no yay", code == 2 and not calls, (code, calls))
    check(f"{typed}: asks back", f"Did you mean {meant}?" in out, out)


def saving():
    code, out, calls, cfg, _ = run(["--set-theme=boss-hp", "--tube", "on", "--set-lang", "de"], config="hook_stage = false\n")
    check("saving", code == 0 and not yays(calls), (code, calls))
    for line in ("theme = boss-hp", "tube = true", "language = de", "hook_stage = false", "download_graph = true"):
        check("saved: " + line, line in cfg, cfg)


def saving_on_the_way(tty):
    """A setting in front of a command is kept, and the command runs. What yayx says about it stays out of yay's output."""
    with tempfile.TemporaryFile() as aside:
        code, out, calls, cfg, _ = run(["--tube", "on", "--set-theme=boss-hp", "-Syu"], tty=tty, stderr=aside, YAY_CODE="3")
        aside.seek(0)
        said = aside.read().decode()
    n = f"saving before a run tty={tty}"
    check(n + ": yay runs", code == 3 and yays(calls) == ["yay <-Syu>"], (code, calls, out))
    check(n + ": kept", "tube = true" in cfg and "theme = boss-hp" in cfg, cfg)
    check(n + ": says so aside", "theme saved: boss-hp" in said and "saved" not in out, (said, out))
    for args in (["--tube=on", "--no-banner"], ["--set-lang=de", "--"]):
        code, out, calls, *_ = run(args, tty=tty)
        check(f"{args} tty={tty}: no yay", code == 0 and not yays(calls), (code, calls))


def in_german():
    """A new language holds from this very call on."""
    out = run(["--set-lang=de", "--theme=synchro", "-Syu"], YAY_CODE="1", YAYX_TUBE="1")[1]
    check("a new language holds at once", "Sprache gespeichert" in out and "Die Folge endet" in out, out)


def not_saved(tty):
    """yay does not wait for a setting that cannot be kept."""
    code, out, calls, *_ = run(["--tube=on", "-Syu"], tty=tty, YAY_CODE="3", XDG_CONFIG_HOME="/dev/null")
    check(f"cannot save tty={tty}: yay runs", code == 3 and yays(calls) == ["yay <-Syu>"], (code, calls, out))
    check(f"cannot save tty={tty}: says so", out.count("could not save") == 1, out)
    code, out, calls, *_ = run(["--tube=on"], tty=tty, XDG_CONFIG_HOME="/dev/null")
    check(f"cannot save tty={tty}: nothing else to do", code == 1 and not calls and "could not save" in out and "trace" not in out, (code, calls, out))


def aside():
    """What goes elsewhere with 2> gets there, and only there."""
    for args in (["-Syu"], ["--profile=cinema", "-Syu"], ["-Qu"]):
        with tempfile.TemporaryFile() as f:
            code, out, *_ = run(args, stderr=f, YAY_GRUMBLES="error: no luck", YAY_CODE="3")
            f.seek(0)
            got = f.read()
        check(f"{args} with 2>file", code == 3 and got == b"error: no luck\n" and "no luck" not in out and "the end" in out, (code, got, out))
    out = run(["-Syu"], YAY_GRUMBLES="error: no luck")[1]
    check("without 2> it stays on the screen", "no luck" in out, out)


def lasting():
    """What holds for one call is not kept."""
    env = dict(YAYX_THEME="arcade", YAYX_TUBE="1", YAYX_STILL="1")
    *_, cfg, _ = run(["--set-lang", "de", "--theme", "railgun", "--no-banner"], config="theme = boss-hp\n", **env)
    for line in ("language = de", "theme = boss-hp", "tube = false", "manifest = true"):
        check("kept: " + line, line in cfg, cfg)


def shape():
    head = lambda *a, **e: run([*a, "-Syu"], **e)[1]
    check("head", "yay -Syu" in head())
    check("no head", "yay -Syu" not in head("--no-banner"), head("--no-banner"))
    failed = dict(YAY_CODE="1", YAYX_TUBE="1")
    check("tube from the environment", "SIGNAL LOST · exit 1" in head(**failed), head(**failed))
    check("no tube", "SIGNAL" not in head("--no-tube", **failed), head("--no-tube", **failed))
    check("an episode instead", "EPISODE 01" in head("--theme=synchro", YAYX_TUBE="1") and "exit code 1" in head("--theme=synchro", **failed), head("--theme=synchro", **failed))
    check("the name it had before", "SIGNAL LOST" in run(["-Syu"], config="cycles = true\n", YAY_CODE="1")[1])
    raw = run(["-Syu"], bare=False, KITTY_WINDOW_ID="1", **failed)[1]
    check("both films come and go", raw.count("C=1,z=10,") == raw.count("a=d,d=I") == 2, (raw.count("C=1,z=10,"), raw.count("a=d,d=I")))
    told = dict(YAY_SAYS="warning: /etc/pacman.conf installed as /etc/pacman.conf.pacnew", YAYX_TUBE="1")
    raw = run(["-Syu"], bare=False, KITTY_WINDOW_ID="1", **told)[1]
    check("the report waits for the film", 0 < raw.rfind("a=d,d=I") < raw.find("pacdiff"), (raw.rfind("a=d,d=I"), raw.find("pacdiff")))
    check("queries have no tube", "C=1,z=10," not in run(["-Ss", "x"], bare=False, KITTY_WINDOW_ID="1", **failed)[1])
    check("pictures", "\x1b_G" not in run(["--no-sprites", "--demo-all"], KITTY_WINDOW_ID="1")[1])
    g14 = run(["-Syu"], bare=False, TERM_PROGRAM="ghostty", TERM_PROGRAM_VERSION="1.4.0-arch2", **failed)[1]
    check("ghostty 1.4+ plays both films", g14.count("C=1,z=10,") == g14.count("a=d,d=I") == 2, (g14.count("C=1,z=10,"), g14.count("a=d,d=I")))
    g13 = run(["-Syu"], bare=False, TERM_PROGRAM="ghostty", TERM_PROGRAM_VERSION="1.3.0", **failed)[1]
    check("ghostty <1.4 draws static pictures without film", "\x1b_G" in g13 and "C=1,z=10," not in g13, (g13.count("\x1b_G"), g13.count("C=1,z=10,")))


def window():
    code, out, calls, *_ = run(["--setup-window"], tty=False)
    call = [c for c in calls if c.startswith("kitty")]
    check("setup window", code == 0 and len(call) == 1 and call[0].endswith(f"<font_family=BlexMono Nerd Font Mono> <{BIN}> <--setup>") and "<--class> <yayx-setup>" in call[0], (code, out, calls))


actions = "--setup --setup-window --themes --report --lage --case --akte --chronicle --chronik --demo-all --yayx-help --yayx-version".split()
values = "--theme --lang --profile --set-theme --set-lang --tube".split()
flags = "--still --no-tube --no-banner --sprites --no-sprites".split()
jobs = [(stays_off, [a], t) for a in actions for t in (True, False)]
jobs += [(stays_off, ["--demo"], False)]
jobs += [(stays_off, a, t) for v in values for a in ([v], [v, "nonsense"], [v + "="], [v + "=nonsense"]) for t in (True, False)]
jobs += [(stays_off, [a + "=on"], True) for a in flags + actions]
jobs += [(stays_off, [v, x], True) for v, x in (("--set-theme", "random"), ("--set-lang", "de"), ("--tube", "off"), ("--tube", "an"))]
jobs += [(passes, [f, "-Qu"], ["-Qu"], t) for f in flags + ["--theme=boss-hp", "--lang=de", "--profile=kino"] for t in (True, False)]
jobs += [(passes, a, a, t) for a in ([], ["-Qu", "--quiet"], ["-S", "x", "--answerclean=None", "--noconfirm"]) for t in (True, False)]
jobs += [(passes, a, a, t) for a in (["-S", "--", "--setup"], ["--", "--raport"], ["-Rns", "--", "--tube"]) for t in (True, False)]
jobs += [(f, t) for f in (saving_on_the_way, not_saved) for t in (True, False)]
jobs += [(crashes, a, True) for a in ([], ["-Syu"], ["-S", "x"], ["-Rns", "x"], ["--still", "-Syu"], ["-Yc"], ["--", "x"], ["--sync", "--refresh", "--sysupgrade"], ["--noconfirm"])]
jobs += [(crashes, a, False) for a in (["-Qu"], ["-Ss", "x"], ["-Sc"], ["--sync", "--search", "x"], ["--help"])]
jobs += [(f, t) for f in (missing, as_root) for t in (True, False)]
jobs += [(slip, *w) for w in (("--setpu", "--setup"), ("-setup", "--setup"), ("--raport", "--report"), ("--them=railgun", "--theme"))]
jobs += [(saving,), (lasting,), (shape,), (window,), (itself,), (helpers,), (aside,), (in_german,), (odd_name,), (anywhere,)]
with ThreadPoolExecutor(8) as pool:
    for f in [pool.submit(*j) for j in jobs]:
        f.result()
print(f"{len(jobs)} checks of the program,", f"{bad} failures" if bad else "all fine")
sys.exit(bad > 0)
