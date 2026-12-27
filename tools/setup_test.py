#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.
"""Drives `yayx --setup` like a person would: keys and clicks in, a small terminal reads the screen.

Usage: setup_test.py <yayx binary>
Everything happens in throwaway directories; the setup never starts yay."""
import fcntl, os, pathlib, pty, re, select, shutil, signal, struct, subprocess, sys, tempfile, termios, time, unicodedata
from concurrent.futures import ThreadPoolExecutor

TOKEN = re.compile(r"\x1b_(.*?)\x1b\\|\x1b\[([0-9;:<>=?]*)([@-~])|\x1b\].*?(?:\x07|\x1b\\)|([\r\n\x08])|([^\x1b\r\n\x08]+)", re.S)
KEYS = dict(up="\x1b[A", down="\x1b[B", right="\x1b[C", left="\x1b[D", tab="\t", backtab="\x1b[Z", enter="\r", esc="\x1b", back="\x7f", f2="\x1bOQ", f5="\x1b[15~",
            f9="\x1b[20~", f10="\x1b[21~", home="\x1b[H", end="\x1b[F", pgup="\x1b[5~", pgdn="\x1b[6~")


class Screen:
    """As much of a terminal as the setup uses. A cell is [text, fg, bg, bold]."""

    def __init__(self, cols, rows):
        self.cols, self.rows = cols, rows
        self.blank()
        self.style = (None, None, False)
        self.modes, self.images, self.part, self.wrapped = set(), {}, None, []

    def blank(self):
        self.cells = [[[" ", None, None, False] for _ in range(self.cols)] for _ in range(self.rows)]
        self.x = self.y = 0

    def feed(self, data):
        for m in TOKEN.finditer(data):
            apc, args, final, control, txt = m.groups()
            if txt is not None:
                self.text(txt)
            elif control == "\r":
                self.x = 0
            elif control == "\n":
                self.down()
            elif apc is not None:
                self.image(apc)
            elif final is not None:
                self.csi(args, final)

    def down(self):
        self.y += 1
        if self.y >= self.rows:
            self.cells.append([[" ", None, None, False] for _ in range(self.cols)])
            self.cells.pop(0)
            self.y = self.rows - 1

    def text(self, s):
        for ch in s:
            if unicodedata.combining(ch):
                if self.x:
                    self.cells[self.y][self.x - 1][0] += ch
                continue
            w = 2 if unicodedata.east_asian_width(ch) in "WF" else 1
            if self.x + w > self.cols:
                self.wrapped.append(s)
                self.x = 0
                self.down()
            fg, bg, bold = self.style
            self.cells[self.y][self.x] = [ch, fg, bg, bold]
            if w == 2:
                self.cells[self.y][self.x + 1] = ["", fg, bg, bold]
            self.x += w

    def csi(self, args, final):
        if args[:1] == "?":
            for a in args[1:].split(";"):
                (self.modes.add if final == "h" else self.modes.discard)(a)
                if a == "1049":
                    self.blank()
            return
        n = [int(a or 0) for a in args.split(";")] if re.fullmatch(r"[\d;]*", args) else [0]
        if final == "H":
            self.y, self.x = min(self.rows, max(1, n[0])) - 1, min(self.cols, max(1, n[1] if len(n) > 1 else 1)) - 1
        elif final == "K":
            for i in range(0 if n[0] == 2 else self.x, self.cols):
                self.cells[self.y][i] = [" ", None, None, False]
        elif final == "J":
            for y in range(0 if n[0] == 2 else self.y, self.rows):
                self.cells[y] = [[" ", None, None, False] for _ in range(self.cols)]
        elif final == "A":
            self.y = max(0, self.y - (n[0] or 1))
        elif final == "B":
            self.y = min(self.rows - 1, self.y + (n[0] or 1))
        elif final == "m":
            fg, bg, bold = self.style
            i = 0
            while i < len(n):
                if n[i] in (38, 48) and n[i + 1:i + 2] == [2]:
                    c = tuple(n[i + 2:i + 5])
                    fg, bg = (c, bg) if n[i] == 38 else (fg, c)
                    i += 4
                elif n[i] == 0:
                    fg, bg, bold = None, None, False
                elif n[i] in (1, 22):
                    bold = n[i] == 1
                elif n[i] == 39:
                    fg = None
                elif n[i] == 49:
                    bg = None
                i += 1
            self.style = (fg, bg, bold)

    def image(self, apc):
        head, _, data = apc[1:].partition(";")
        k = dict(p.split("=", 1) for p in head.split(",") if "=" in p)
        if k.get("a") == "d":
            self.images.pop(int(k.get("i", 0)), None)
            return
        if k.get("a") == "a":
            return
        if "i" in k:
            self.part = int(k["i"])
            first = self.images.get(self.part)
            self.images[self.part] = (first[0] if k.get("a") == "f" and first else k, [])  # an animation counts as its last frame
        self.images[self.part][1].append(data)

    def lines(self):
        return ["".join(c[0] for c in row).rstrip() for row in self.cells]


class Session:
    def __init__(self, binary, cols=116, rows=30, config=None, args=(), locked=False, **env):
        self.dir = pathlib.Path(tempfile.mkdtemp(prefix="yayx-setup-"))
        self.file = self.dir / "config/yayx/config"
        self.file.parent.mkdir(parents=True)
        if config is not None:
            self.file.write_text(config)
        if locked:
            self.file.parent.chmod(0o500)
        self.screen, self.stale = None, False
        self.master, slave = pty.openpty()
        self.size(cols, rows)
        self.before = termios.tcgetattr(slave)
        full = {"PATH": "/usr/bin:/bin", "HOME": str(self.dir), "TERM": "xterm-256color", "LANG": "de_DE.UTF-8", "XDG_CONFIG_HOME": str(self.dir / "config"),
                "XDG_STATE_HOME": str(self.dir / "state"), **env}
        self.p = subprocess.Popen([os.path.abspath(binary), *args, "--setup"], stdin=slave, stdout=slave, stderr=slave, env=full, start_new_session=True)
        self.slave = slave
        self.raw = ""
        self.tail = b""
        self.wait(lambda: "Setup Utility" in self.text(), "opens")

    def size(self, cols, rows, px=16, py=35):
        fcntl.ioctl(self.master, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, cols * px, rows * py))
        old, self.screen, self.raw = self.screen, Screen(cols, rows), ""
        if not old:
            return
        self.screen.modes, self.screen.images = old.modes, old.images
        for row, was in zip(self.screen.cells, old.cells):  # what was there stays there
            row[:min(cols, old.cols)] = [list(c) for c in was[:cols]]
        self.stale = True  # frames for the old size may still be on their way
        self.wait(lambda: not self.stale, "draws everything again")

    def feed(self, chunk):
        for frame in re.split(r"(?<=\x1b\[\?2026l)", chunk):
            if self.stale and all((f"\x1b[{y};1H\x1b[2K" in frame) == (y <= self.screen.rows) for y in range(1, self.screen.rows + 2)):
                self.stale = False
                self.screen.wrapped.clear()
            self.screen.feed(frame)

    def read(self, seconds):
        end = time.monotonic() + seconds
        while (left := end - time.monotonic()) > 0:
            if not select.select([self.master], [], [], left)[0]:
                return
            try:
                data = self.tail + os.read(self.master, 1 << 16)
            except OSError:
                return
            # whole frames only: no torn characters, no torn sequences
            cut = data.rfind(b"\x1b[?2026l") + 8
            if cut < 8:
                cut = 0 if b"\x1b[?2026h" in data else len(data)
            chunk, self.tail = data[:cut].decode(errors="replace"), data[cut:]
            self.raw = (self.raw + chunk)[-400_000:]
            self.feed(chunk)

    def wait(self, cond, what, seconds=8):
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            if cond():
                return True
            if self.p.poll() is not None:
                self.read(0.05)
                break
            self.read(0.03)
        if not cond():
            raise AssertionError(f"{what}\n" + "\n".join(self.screen.lines()))
        return True

    def send(self, *keys):
        """Key names, or text as it is; each one gets its own frame."""
        for k in keys:
            os.write(self.master, KEYS.get(k, k).encode())
            self.read(0.12)
        return self

    def text(self):
        return "\n".join(self.screen.lines())

    def find(self, what, nth=0):
        """Column and row of a text, from 1."""
        found = [(l.index(what) + 1, y) for y, l in enumerate(self.screen.lines(), 1) if what in l]
        assert found, f"{what!r} is nowhere\n{self.text()}"
        return found[nth]

    def click(self, what, nth=0, button=0, dx=0):
        x, y = self.find(what, nth) if isinstance(what, str) else what
        self.send(f"\x1b[<{button};{x + dx};{y}M", f"\x1b[<{button};{x + dx};{y}m")
        return self

    def saved(self):
        return self.file.read_text() if self.file.exists() else ""

    def ended(self, code=0, seconds=6):
        end = time.monotonic() + seconds
        while self.p.poll() is None and time.monotonic() < end:
            self.read(0.05)
        assert self.p.poll() == code, f"exit status {self.p.poll()}\n{self.text()}"
        self.read(0.05)
        self.screen.feed(self.tail.decode(errors="replace"))
        assert not self.screen.modes & {"1049", "1000", "1006", "2026"} and "25" in self.screen.modes, f"modes left behind: {self.screen.modes}"
        assert termios.tcgetattr(self.slave)[:4] == self.before[:4], "the terminal stays raw"
        return self

    def close(self):
        if self.p.poll() is None:
            self.p.kill()
        self.p.wait()
        os.close(self.master)
        os.close(self.slave)
        self.file.parent.chmod(0o700)
        shutil.rmtree(self.dir)


TABS = {"de": ("Themes", "Effekte", "Funktionen", "Info", "Speichern & Beenden"), "en": ("Themes", "Effects", "Features", "Info", "Save & Exit")}
WORDS = {"de": ("Update-Theme", "Gilt für", "Manifest vor dem", "Diese Maschine", "Änderungen verwerfen"),
         "en": ("Update theme", "Applies to", "Pre-upgrade manifest", "This machine", "Discard changes")}

FIRST_EFFECT = {("nachleuchten", "de"): "Lichtmalerei", ("nachleuchten", "en"): "Light painting", ("boss-hp", "de"): "Nebelwand", ("boss-hp", "en"): "Fog gate"}


def sound(s):
    """Nothing wraps, and the frame stays closed."""
    assert not s.screen.wrapped, f"a line is too long: {s.screen.wrapped}\n" + s.text()
    if s.screen.cols >= 60 and s.screen.rows >= 18:
        for row in s.screen.cells[3:-2]:
            assert row[0][0] == "│" and row[-1][0] in "│┤", "frame is broken\n" + s.text()


def every_page(cols, rows, lang, theme):
    def go(new):
        s = new(cols=cols, rows=rows, config=f"language = {lang}\ntheme = {theme}\ntube = true\n")
        for i, word in enumerate(WORDS[lang]):
            if i == 1:  # its effects, not the tube's card
                word = FIRST_EFFECT.get((theme, lang), word)
            s.wait(lambda: word in s.text(), f"page {i}")
            sound(s)
            if i == 2:
                for _ in range(10):
                    s.send("down")
                    sound(s)
            s.send("right")
        s.wait(lambda: WORDS[lang][0] in s.text(), "around once")
        s.send("f10")
        s.wait(lambda: "[ Ja ]" in s.text() or "[ Yes ]" in s.text(), "dialog")
        sound(s)
        s.send("n", "esc").ended()
    go.__name__ = f"pages {cols}x{rows} {lang} {theme}"
    return go


def too_small(new):
    s = new(cols=59, rows=17)
    assert "60 × 18" in s.text()
    s.size(100, 30)
    s.wait(lambda: "Update-Theme" in s.text(), "grows")
    sound(s)
    s.size(60, 18)
    s.wait(lambda: "Update-Theme" in s.text() and "F10" in s.text(), "shrinks")
    sound(s)
    s.size(59, 17)
    assert len(s.text().split("\n")) == 17 and len(s.text().split()) == len("yayx Setup Utility braucht mindestens 60 × 18 Zeichen. Esc beendet.".split()), "leftovers\n" + s.text()
    s.send("esc").ended()


def saving(new):
    s = new(config="theme = boss-hp\n")
    s.send("home", "down", "down", "enter")
    assert "ungespeichert" in s.text() and "[railgun]" in s.text(), s.text()
    s.send("f10")
    s.wait(lambda: "Konfiguration speichern" in s.text(), "asks")
    s.send("enter")
    s.wait(lambda: "Konfiguration gespeichert" in s.text(), "farewell")
    assert "theme = railgun" in s.saved(), s.saved()
    s.ended()  # closes by itself


def saving_stays(new):
    s = new(config="")
    s.send("end", "enter", "left", "down", "down", "enter", "j")
    s.wait(lambda: "Gespeichert." in s.text(), "says so")
    assert "theme = random" in s.saved() and "ungespeichert" not in s.text()
    s.send("q").ended()


def discarding(new):
    s = new(config="theme = boss-hp\n")
    s.send("up", "enter", "esc")
    s.wait(lambda: "verwerfen und beenden?" in s.text(), "asks")
    s.send("esc")
    assert "verwerfen" not in s.text()
    s.send("q", "right", "enter")
    assert "verwerfen" not in s.text(), "no stays"
    s.send("q", "enter").ended()
    assert s.saved() == "theme = boss-hp\n"


def not_writable(new):
    if os.getuid() == 0:
        return
    s = new(locked=True)
    s.send("down", "enter", "f10", "enter")
    s.wait(lambda: "nicht speichern" in s.text(), "complains")
    assert "ungespeichert" in s.text()
    s.send("\x03").ended()


def taking_back(new):
    s = new(config="theme = boss-hp\nreport_always_full = true\n")
    s.send("home", "enter", "2", "enter", "3", "end", "enter")
    s.send("f10")
    for line in ("boss-hp → mohawk-ii", "aus → an", "immer voll → nur bei Änderungen"):
        assert line in s.text(), line + "\n" + s.text()
    sound(s)
    s.send("n", "back", "2", "back", "1")
    assert "ungespeichert" in s.text()
    s.send("back")
    assert "ungespeichert" not in s.text() and "[boss-hp]" in s.text(), s.text()
    s.send("q").ended()


def papers(new):
    s = new(config="")
    state = s.dir / "state/yayx"
    s.send("4")
    assert "noch keiner" in s.text(), s.text()
    s.send("enter")
    s.wait(lambda: "Noch kein Lagebericht gespeichert" in s.text(), "report")
    sound(s)
    s.send("esc")
    assert "Diese Maschine" in s.text() and not state.exists(), "looking leaves no traces"
    s.click("Akte")
    s.wait(lambda: "Esc schließt" in s.text() and "Wird gelesen" not in s.text(), "case study", 20)
    sound(s)
    s.send("end", "down", "home", "q", "q").ended()


def language(new):
    s = new(config="")
    assert "Auto · Deutsch" in s.text()
    s.send("f2")
    s.wait(lambda: "Save & Exit" in s.text() and "F2 English" in s.text(), "English")
    s.click("F2 English")
    s.wait(lambda: "F2 Deutsch" in s.text(), "German")
    s.send("f2").send("q").ended()


def language_of_the_call(new):
    s = new(config="", args=("--lang=en",))
    assert "Save & Exit" in s.text() and "unsaved" not in s.text()
    s.send("down", "enter", "f10", "y").send("x").ended()
    assert "language = auto" in s.saved(), s.saved()


def features(new):
    s = new(config="")
    s.send("tab", "tab")
    assert "[Standard]" in s.text(), s.text()
    s.send("home", "down", "down", "enter")
    s.wait(lambda: "[Kino]" in s.text(), "cinema")
    s.click("Download-Gesamtbild")
    s.wait(lambda: "[Eigene Auswahl]" in s.text(), "custom")
    s.click("immer voll")
    s.send("f10", "enter").send("x").ended()
    for line in ("profile = custom", "download_graph = false", "install_mosaic = true", "tube = true", "report_always_full = true"):
        assert line in s.saved(), line + "\n" + s.saved()


def tube(new):
    s = new(config="")
    s.click("Effekte")
    assert "Aus: Ein Lauf beginnt" in s.text()
    s.send("+")
    s.wait(lambda: "Aus:" not in s.text() and "Braucht kitty oder Ghostty 1.4+" in s.text(), "tube")
    s.send("esc", "j").ended()


def effects(new):
    s = new(config="theme = matrix\n")
    s.click("Effekte")
    for what in ("Weißes Kaninchen", "Wolkenbruch", "Druckwelle", "Blitze", "Zeitstillstand", "Raketen", "Zwei Pillen"):
        assert what in s.text(), what + "\n" + s.text()
    s.click("Weißes Kaninchen")
    s.send("down")  # its help names the rockets, too
    s.click("Raketen")
    sound(s)
    s.send("3")
    s.wait(lambda: "[Eigene Auswahl]" in s.text(), "custom")
    s.send("f10", "enter").send("x").ended()
    assert "matrix_rockets = true" in s.saved() and "matrix_rabbit = false" in s.saved(), s.saved()
    s = new(config="theme = boss-hp\n")
    s.click("Effekte")
    for what in ("Nebelwand", "Zweite Form", "Boss gefallen", "YOU DIED", "Phantome", "Botschaften"):
        assert what in s.text(), what + "\n" + s.text()
    s.send("down", "down", "down")
    s.wait(lambda: "404 Not Found" in s.text(), "the end of a run that failed")
    sound(s)
    s.send("enter", "f10", "enter").send("x").ended()
    assert "boss_hp_death = false" in s.saved() and "boss_hp_gate" not in s.saved(), s.saved()
    s = new(config="theme = matrix\nprofile = cinema\n")
    s.click("Effekte")
    s.read(1)
    sound(s)
    s.send("esc").ended()


def episode(new):
    s = new(config="theme = synchro\ntube = true\n")
    s.click("Effekte")
    s.wait(lambda: "EPISODE 01" in s.text() and "yay -Syu" in s.text() and "DEMO" in s.text() and "第1話" in s.text(), "card")
    s.send("esc", "j").ended()


def defaults(new):
    s = new(config="theme = boss-hp\nlanguage = en\nicons = off\ngreek_names = true\nreport_always_full = true\n")
    s.send("f9", "enter")
    s.wait(lambda: "[mohawk-ii]" in s.text() and "Standardwerte geladen" in s.text(), "defaults")
    s.send("f10", "enter", "x").ended()
    for line in ("theme = mohawk-ii", "language = auto", "profile = standard", "report_always_full = false"):
        assert line in s.saved(), line
    assert "icons" not in s.saved() and "greek_names" not in s.saved(), "settings that are gone do no harm and leave"


def mouse(new):
    s = new(config="")
    s.click("railgun")
    assert "[railgun]" in s.text()
    s.click((5, 10), button=65).click((5, 10), button=2)
    assert "[railgun]" in s.text() and "zu Speeren" in s.text(), s.text()
    s.click("F10   ")
    s.click("boss-hp")  # behind the dialog
    assert "[railgun]" in s.text()
    s.click("[ Nein ]").click("Esc").click("[ Ja ]").ended()


def full_demo(new):
    s = new(config="")
    s.send("f5")
    s.wait(lambda: "yay -Syu" in s.text() and "1049" not in s.screen.modes, "demo")
    s.read(0.5)
    s.send("x")
    s.wait(lambda: "Update-Theme" in s.text() and "1049" in s.screen.modes, "back")
    s.send("esc").ended()


def pictures(new):
    s = new(config="", KITTY_WINDOW_ID="1")
    s.wait(lambda: len(s.screen.images) > 5, "images")
    used = lambda: {(c[1][0] << 16) + (c[1][1] << 8) + c[1][2] for row in s.screen.cells for c in row if c[0][:1] == "\U0010eeee"}
    for page in range(5):
        s.read(0.3)
        assert used() <= set(s.screen.images), f"page {page} shows images that were never sent"
        sound(s)
        s.send("right")
    s.send("f5")
    s.wait(lambda: "1049" not in s.screen.modes, "demo")
    s.send("x")
    s.screen.images.clear()  # they were on the other screen
    s.wait(lambda: "1049" in s.screen.modes and "Update-Theme" in s.text() and s.screen.images, "sent again")
    s.read(0.3)
    s.screen.images and s.send("esc").ended()


def odd_input(new):
    s = new(config="")
    s.send("\x1b[<0;9999;1M", "\x1b[<;;M", "\x1b[200~", "äöü", "\x1b[1;5C", "\x1bx", "\x00", "\x1b[<65;3;3M" * 60)
    s.wait(lambda: "Update-Theme" in s.text(), "alive")
    os.write(s.master, b"\x1b")
    time.sleep(0.004)
    os.write(s.master, b"[C")  # torn on the way
    s.wait(lambda: "Gilt für" in s.text(), "arrow in two parts")
    s.send("\x03").ended()


def killed(new):
    s = new(config="")
    os.killpg(s.p.pid, signal.SIGTERM)
    s.p.wait(5)


SIZES = ((116, 30), (100, 40), (89, 30), (60, 18), (200, 60))
jobs = [every_page(c, r, l, t) for i, (c, r) in enumerate(SIZES) for l, t in (("de", ("mohawk-ii", "synchro", "nachleuchten")[i % 3]), ("en", ("arcade", "boss-hp", "random")[i % 3]))]
jobs += [too_small, saving, saving_stays, discarding, not_writable, language, language_of_the_call, features, tube, effects, episode, defaults, mouse, taking_back, papers, full_demo, pictures, odd_input, killed]


def attempt(job):
    open_ = []

    def new(**kw):
        open_.append(Session(sys.argv[1], **kw))
        return open_[-1]
    try:
        job(new)
        return None
    except Exception as e:
        return f"FAILED {job.__name__}: {type(e).__name__}: {e}"
    finally:
        for s in open_:
            s.close()


if __name__ == "__main__":
    if len(sys.argv) > 2:
        jobs = [j for j in jobs if any(a in j.__name__ for a in sys.argv[2:])]
    with ThreadPoolExecutor(8) as pool:
        bad = [r for r in pool.map(attempt, jobs) if r]
    print("\n".join(bad) if bad else f"setup: all {len(jobs)} walks as expected")
    sys.exit(bool(bad))
