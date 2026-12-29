// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! Recognizes the lines pacman, yay and makepkg print, in English and German.
//! All functions take plain text without escape sequences.

const std = @import("std");
const Allocator = std.mem.Allocator;
const text = @import("text.zig");
const has = text.has;
const hasAny = text.hasAny;
const starts = text.starts;
const startsAny = text.startsAny;
const digit = std.ascii.isDigit;

pub const Phase = enum {
    SYNC,
    PLAN,
    ASK,
    FETCH,
    VERIFY,
    UPGRADE,
    INSTALL,
    AUR,
    HOOKS,
    CLEAN,
    STAGE,
    WARN,
    ERR,
};

pub fn phaseOf(body: []const u8) Phase {
    if (hasAny(body, &.{ "synchroni", "datenbank", "database" })) return .SYNC;
    if (hasAny(body, &.{ "systemaktualisierung", "full system upgrade", "aur", "durchsuche", "searching" })) return .UPGRADE;
    if (isRetrieve(body) or has(body, "herunterladen")) return .FETCH;
    if (hasAny(body, &.{ "paketänderungen", "änderungen an paketen", "processing package", "installier", "aktualisier" })) return .INSTALL;
    if (has(body, "hooks")) return .HOOKS;
    if (hasAny(body, &.{ "abhängigkeiten", "dependencies", "konflikte", "conflicts", "schlüssel", "keyring", "integrität", "integrity" })) return .VERIFY;
    if (hasAny(body, &.{ "paketcache", "clean", "bereinig" })) return .CLEAN;
    return .STAGE;
}

pub fn isRetrieve(s: []const u8) bool {
    return hasAny(s, &.{ "pakete werden empfangen", "retrieving packages" });
}

pub fn isProcessing(s: []const u8) bool {
    return hasAny(s, &.{ "paketänderungen werden verarbeitet", "processing package changes" });
}

pub fn isHooks(s: []const u8) bool {
    return hasAny(s, &.{
        "post-transaction-hooks werden gestartet", "pre-transaction-hooks werden gestartet",
        "running post-transaction hooks",          "running pre-transaction hooks",
    });
}

/// makepkg begins. Hooks say "==>" as well, but never this.
pub fn makesPackage(s: []const u8) bool {
    return startsAny(s, &.{ "==> erstelle paket", "==> making package" });
}

pub fn isNothing(s: []const u8) bool {
    return hasAny(s, &.{ "es gibt nichts zu tun", "there is nothing to do" });
}

/// " extra is up to date": this database had nothing new.
pub fn isFresh(plain: []const u8) bool {
    if (plain.len == 0 or plain[0] != ' ') return false;
    const t = std.mem.trimEnd(u8, plain, " ");
    return std.mem.endsWith(u8, t, " is up to date") or std.mem.endsWith(u8, t, " ist aktuell");
}

/// Why a run failed, as far as yay and pacman say so.
pub const Trouble = enum { other, missing, conflict, locked, offline };

pub fn trouble(s: []const u8) ?Trouble {
    const Sign = struct { of: Trouble, words: []const []const u8 };
    for ([_]Sign{
        // a locked database also fails to synchronize, so it comes first
        .{ .of = .locked, .words = &.{ "unable to lock database", "could not lock database", "Kann Datenbank nicht sperren", "Datenbank konnte nicht gesperrt werden" } },
        .{ .of = .offline, .words = &.{ "failed to synchronize all databases", "Keine Datenbank konnte synchronisiert werden", "failed to retrieve some files", "Konnte manche Dateien nicht übertragen", "Konnte einige Dateien nicht übertragen" } },
        .{ .of = .conflict, .words = &.{ "conflicting files", "In Konflikt stehende Dateien" } },
        .{ .of = .missing, .words = &.{ "target not found", "Ziel nicht gefunden", "no package found for targets", "No AUR package found for", "Kein AUR-Paket gefunden", "could not find or read package", "Konnte Paket nicht finden oder lesen" } },
    }) |sign| for (sign.words) |w| if (std.ascii.findIgnoreCasePos(s, 0, w) != null) return sign.of;
    return null;
}

/// The answer at the end of a question's line says no.
pub fn isNo(s: []const u8) bool {
    const t = std.mem.trimEnd(u8, s, " ");
    const word = t[if (std.mem.lastIndexOfScalar(u8, t, ' ')) |i| i + 1 else 0..];
    for ([_][]const u8{ "n", "no", "nein" }) |no| if (std.ascii.eqlIgnoreCase(word, no)) return true;
    return false;
}

pub fn isError(s: []const u8) bool {
    return startsAny(s, &.{ "fehler:", "error:" });
}

pub fn isWarning(s: []const u8) bool {
    return startsAny(s, &.{ "warnung:", "warning:" });
}

/// `needle` as a whole word, case-insensitive.
pub fn hasWord(s: []const u8, needle: []const u8) bool {
    var from: usize = 0;
    while (std.ascii.findIgnoreCasePos(s, from, needle)) |at| {
        const end = at + needle.len;
        if ((at == 0 or !text.wordChar(s[at - 1])) and (end == s.len or !text.wordChar(s[end]))) return true;
        from = at + 1;
    }
    return false;
}

/// A yes/no question: position right behind `[J/n]` or `[Y/n]`.
pub fn yesNo(s: []const u8) ?usize {
    var i: usize = 0;
    while (std.mem.indexOfScalarPos(u8, s, i, '[')) |at| : (i = at + 1) {
        if (at + 5 > s.len) return null;
        const q = s[at..][0..5];
        if (std.mem.indexOfScalar(u8, "JjYyNn", q[1]) != null and q[2] == '/' and
            std.mem.indexOfScalar(u8, "JjYyNn", q[3]) != null and q[4] == ']') return at + 5;
    }
    return null;
}

// -- progress ---------------------------------------------------------------

pub const Bar = struct { start: usize, end: usize, cells: usize, pct: usize };

/// pacman's progress bar, plain `####` as well as ILoveCandy.
pub fn bar(s: []const u8) ?Bar {
    var from: usize = 0;
    while (std.mem.indexOfScalarPos(u8, s, from, '[')) |at| : (from = at + 1) {
        var i = at + 1;
        while (i < s.len and std.mem.indexOfScalar(u8, "- #Cco", s[i]) != null) i += 1;
        const n = i - at - 1;
        if (n < 6 or i >= s.len or s[i] != ']') continue;
        i += 1;
        while (i < s.len and s[i] == ' ') i += 1;
        const d = i;
        while (i < s.len and i - d < 3 and digit(s[i])) i += 1;
        if (i == d or i >= s.len or s[i] != '%') continue;
        const pct = std.fmt.parseInt(usize, s[d..i], 10) catch continue;
        return .{ .start = at, .end = i + 1, .cells = n, .pct = @min(100, pct) };
    }
    return null;
}

pub const Counter = struct { i: usize, n: usize, rest: []const u8 };

/// "( 3/11) rest"
pub fn counter(s_raw: []const u8) ?Counter {
    const s = std.mem.trimStart(u8, s_raw, " ");
    if (s.len == 0 or s[0] != '(') return null;
    const close = std.mem.indexOfScalar(u8, s, ')') orelse return null;
    const slash = std.mem.indexOfScalar(u8, s[0..close], '/') orelse return null;
    const i = std.fmt.parseInt(u32, text.trim(s[1..slash]), 10) catch return null;
    const n = std.fmt.parseInt(u32, text.trim(s[slash + 1 .. close]), 10) catch return null;
    if (close + 1 >= s.len or s[close + 1] != ' ') return null;
    const rest = text.trim(s[close + 1 ..]);
    return if (rest.len == 0) null else .{ .i = i, .n = n, .rest = rest };
}

pub const Kind = enum { upgrade, install, reinstall, downgrade, remove };

pub const Op = struct { i: usize, n: usize, label: []const u8, pct: usize, kind: ?Kind, name: []const u8 };

const verbs = [_]struct { []const u8, Kind }{
    .{ "aktualisiert wird ", .upgrade },    .{ "upgrading ", .upgrade },
    .{ "reinstalliert wird ", .reinstall }, .{ "reinstalling ", .reinstall },
    .{ "installiert wird ", .install },     .{ "installing ", .install },
    .{ "entfernung läuft ", .remove },
    .{ "removing ", .remove },
    .{ "herunterstufung läuft ", .downgrade },
    .{ "downgrading ", .downgrade },
};

/// "( 3/11) upgrading linux  [####] 40%"
pub fn op(s: []const u8) ?Op {
    const b = bar(s) orelse return null;
    const c = counter(s[0..b.start]) orelse return null;
    var out: Op = .{ .i = c.i, .n = c.n, .label = c.rest, .pct = b.pct, .kind = null, .name = c.rest };
    if (std.mem.lastIndexOfScalar(u8, c.rest, ' ')) |sp| out.name = c.rest[sp + 1 ..];
    for (verbs) |v| {
        if (!starts(c.rest, v[0])) continue;
        out.kind = v[1];
        const name = text.trim(c.rest[v[0].len..]);
        out.name = name[0 .. std.mem.indexOfScalar(u8, name, ' ') orelse name.len];
        break;
    }
    return out;
}

pub const Transfer = struct {
    name: []const u8,
    xfer: f64 = 0,
    rate: f64 = 0,
    eta: []const u8 = "--:--",
    pct: usize = 0,
};

/// " name  12,3 MiB  4,5 MiB/s 00:12 [####]  40%"
pub fn transfer(s: []const u8) ?Transfer {
    const open = std.mem.lastIndexOfScalar(u8, s, '[') orelse return null;
    const close = std.mem.indexOfScalarPos(u8, s, open, ']') orelse return null;
    const tail = text.trim(s[close + 1 ..]);
    const pc = std.mem.indexOfScalar(u8, tail, '%') orelse return null;
    const pct = std.fmt.parseInt(usize, tail[0..pc], 10) catch return null;
    var rest = text.trim(s[0..open]);
    const eta = lastWord(&rest);
    const speed = lastWord(&rest);
    const rate = lastWord(&rest);
    const unit = lastWord(&rest);
    const size = lastWord(&rest);
    if (rest.len == 0 or eta.len != 5 or eta[2] != ':' or !std.mem.endsWith(u8, speed, "B/s") or !std.mem.endsWith(u8, unit, "B")) return null;
    if (text.number(size) == null or text.number(rate) == null) return null;
    return .{
        .name = rest,
        .xfer = text.parseSize(size, unit),
        .rate = text.parseSize(rate, speed[0 .. speed.len - 2]),
        .eta = eta,
        .pct = @min(100, pct),
    };
}

fn lastWord(s: *[]const u8) []const u8 {
    const t = std.mem.trimEnd(u8, s.*, " ");
    const at = if (std.mem.lastIndexOfScalar(u8, t, ' ')) |i| i + 1 else 0;
    s.* = std.mem.trimEnd(u8, t[0..at], " ");
    return t[at..];
}

/// A download just starting prints only its file name: " hyprland-0.57.2-4-x86_64"
pub fn transferName(s: []const u8) ?[]const u8 {
    if (s.len < 4 or s[0] != ' ' or s[1] == ' ') return null;
    const t = std.mem.trimEnd(u8, s[1..], " ");
    if (std.mem.indexOfAny(u8, t, " /") != null) return null;
    const dash = std.mem.indexOfScalar(u8, t, '-') orelse return null;
    if (dash == 0 or dash + 1 >= t.len or std.mem.indexOfScalar(u8, t[0..1], ':') != null) return null;
    return t;
}

pub const Total = struct { done: usize, all: usize };

/// "Total (3/8)"
pub fn total(name: []const u8) ?Total {
    if (!startsAny(name, &.{ "gesamt", "total" })) return null;
    const at = std.mem.indexOfScalar(u8, name, '(') orelse return null;
    if (text.trim(name[0..at]).len > 6) return null;
    const slash = std.mem.indexOfScalarPos(u8, name, at, '/') orelse return null;
    if (name[name.len - 1] != ')' or slash > name.len - 1) return null;
    return .{
        .done = std.fmt.parseInt(u32, text.trim(name[at + 1 .. slash]), 10) catch return null,
        .all = std.fmt.parseInt(u32, text.trim(name[slash + 1 .. name.len - 1]), 10) catch return null,
    };
}

// -- makepkg ----------------------------------------------------------------

/// What makepkg is about to do, with the part of the message that changes.
pub const Step = struct {
    what: What,
    name: []const u8 = "",

    pub const What = enum { making, retrieve, load, found, unsigned, check, unpack, version, run, pack, file, ready, made, quiet };
};

/// One `%` stands for the name. English, German.
const steps = [_]struct { Step.What, []const u8, []const u8 }{
    .{ .making, "==> Making package: %", "==> Erstelle Paket: %" },
    .{ .retrieve, "==> Retrieving sources...", "==> Empfange Quellen..." },
    .{ .load, "-> Downloading %...", "-> Lade % herunter..." },
    .{ .load, "-> Cloning % repo...", "-> Klone das % Repo..." },
    .{ .load, "-> Updating % repo...", "-> Aktualisiere das % Repo..." },
    .{ .load, "-> Pulling %...", "-> Lade % herunter..." },
    .{ .load, "-> Branching %...", "-> Verzweige %..." },
    .{ .found, "-> Found %", "-> % gefunden" },
    .{ .unsigned, "==> WARNING: Skipping verification of source file PGP signatures.", "==> WARNUNG: Überspringe Überprüfung der PGP-Signaturen der Quell-Dateien." },
    .{ .check, "==> Validating %...", "==> Überprüfe %..." },
    .{ .check, "==> Verifying source file signatures %...", "==> Überprüfe Signaturen %..." },
    .{ .unpack, "-> Extracting %", "-> Entpacke %" },
    .{ .unpack, "-> Creating working copy of % repo...", "-> Erstelle Arbeitskopie des % Repos..." },
    .{ .version, "==> Updated version: %", "==> Aktualisierte Version: %" },
    .{ .run, "==> Starting %()...", "==> Beginne %()..." },
    .{ .pack, "==> Creating package \"%", "==> Erstelle Paket \"%" },
    .{ .file, "-> Generating % file...", "-> Erstelle % Datei..." },
    .{ .file, "-> Adding % file...", "-> Erstelle %-Datei..." },
    .{ .file, "-> Adding % file...", "-> Füge % Datei hinzu..." },
    .{ .ready, "==> Sources are ready.", "==> Quellen sind fertig." },
    .{ .made, "==> Finished making: %", "==> Beendete Erstellung: %" },
    .{ .quiet, "==> WARNING: Using existing % tree", "==> WARNUNG: Verwende bestehenden % Baum" },
    .{ .quiet, "==> Checking runtime dependencies...", "==> Prüfe Laufzeit-Abhängigkeiten..." },
    .{ .quiet, "==> Checking buildtime dependencies...", "==> Prüfe Buildtime-Abhängigkeiten..." },
    .{ .quiet, "==> Removing existing % directory...", "==> Entferne existierendes % Verzeichnis..." },
    .{ .quiet, "==> Extracting sources...", "==> Entpacke Quellen..." },
    .{ .quiet, "==> Entering % environment...", "==> Betrete % Umgebung..." },
    .{ .quiet, "==> Leaving % environment.", "==> Verlasse % Umgebung." },
    .{ .quiet, "==> Tidying install...", "==> Säubere Installation..." },
    .{ .quiet, "==> Checking for packaging issues...", "==> Prüfe auf Paketierungsprobleme..." },
    .{ .quiet, "==> Cleaning up...", "==> Räume auf..." },
    .{ .quiet, "-> Removing % files...", "-> Entferne % Dateien..." },
    .{ .quiet, "-> Removing static library files...", "-> Entferne statische Bibliotheken..." },
    .{ .quiet, "-> Removing doc files...", "-> Entferne Doku-Dateien..." },
    .{ .quiet, "-> Removing empty directories...", "-> Entferne leere Verzeichnisse..." },
    .{ .quiet, "-> Purging unwanted files...", "-> Bereinige ungewollte Dateien..." },
    .{ .quiet, "-> Purging unreproducible ruby files...", "-> Purging unreproducible ruby files..." },
    .{ .quiet, "-> Stripping unneeded symbols from %...", "-> Entferne unnötige Symbole aus %..." },
    .{ .quiet, "-> Copying source files needed for debug symbols...", "-> Kopiere benötigte Quelldateien für Debug-Symbole..." },
    .{ .quiet, "-> Compressing man and info pages...", "-> Komprimiere Man-Pages und Info-Seiten..." },
    .{ .quiet, "-> Compressing package...", "-> Komprimiere Paket..." },
};

/// A message makepkg is known to print. Everything else belongs to the PKGBUILD or a compiler.
pub fn step(line: []const u8) ?Step {
    const t = text.trim(line);
    if (!std.mem.startsWith(u8, t, "==>") and !std.mem.startsWith(u8, t, "->")) return null;
    for (steps) |s| for ([_][]const u8{ s[1], s[2] }) |form| if (hole(t, form)) |name| return .{ .what = s[0], .name = name };
    return null;
}

fn hole(s: []const u8, form: []const u8) ?[]const u8 {
    const at = std.mem.indexOfScalar(u8, form, '%') orelse return if (std.mem.eql(u8, s, form)) "" else null;
    const after = form[at + 1 ..];
    if (s.len <= form.len - 1 or !std.mem.startsWith(u8, s, form[0..at]) or !std.mem.endsWith(u8, s, after)) return null;
    return s[at .. s.len - after.len];
}

/// How far a source is, whoever fetches it. Without a size nobody knows how much is left.
pub const Fetch = struct { pct: ?usize = null, size: f64 = 0, rate: f64 = 0 };

/// The progress of aria2, curl and git.
pub fn fetch(line: []const u8) ?Fetch {
    const t = text.trim(line);
    if (std.mem.startsWith(u8, t, "[#")) return aria(t);
    return curl(t) orelse git(t);
}

/// "[#a53360 60MiB/110MiB(54%) CN:8 DL:79MiB ETA:1s]"
fn aria(t: []const u8) ?Fetch {
    var it = std.mem.tokenizeAny(u8, t, " []");
    _ = it.next();
    const sizes = it.next() orelse return null;
    const slash = std.mem.indexOfScalar(u8, sizes, '/') orelse return null;
    const end = std.mem.indexOfScalarPos(u8, sizes, slash, '(') orelse sizes.len;
    var out: Fetch = .{ .size = glued(sizes[slash + 1 .. end]) orelse return null, .pct = percent(sizes[end..]) };
    while (it.next()) |w| if (std.mem.startsWith(u8, w, "DL:")) {
        out.rate = glued(w[3..]) orelse 0;
    };
    return out;
}

/// " 25 38.14M  25  9.53M   0      0  9.37M      0   00:04   00:01   00:03  9.37M"
fn curl(t: []const u8) ?Fetch {
    var words: [16][]const u8 = undefined;
    var n: usize = 0;
    var it = std.mem.tokenizeScalar(u8, t, ' ');
    while (it.next()) |w| : (n += 1) {
        if (n == words.len) return null;
        words[n] = w;
    }
    if (n < 9 or n > 12) return null;
    for (words[0..8]) |w| if (glued(w) == null) return null;
    const pct = std.fmt.parseInt(usize, words[0], 10) catch return null;
    const size = glued(words[1]).?;
    if (pct > 100) return null;
    return .{ .pct = if (size > 0) pct else null, .size = size, .rate = glued(words[n - 1]) orelse 0 };
}

/// "Receiving objects:  54% (123/456), 1.20 MiB | 3.10 MiB/s"
fn git(t: []const u8) ?Fetch {
    const at = std.mem.indexOf(u8, t, "% (") orelse return null;
    const colon = std.mem.indexOf(u8, t[0..at], ": ") orelse return null;
    var out: Fetch = .{ .pct = std.fmt.parseInt(usize, text.trim(t[colon + 1 .. at]), 10) catch return null };
    if (out.pct.? > 100) return null;
    if (std.mem.indexOf(u8, t, " | ")) |bar_| {
        var it = std.mem.tokenizeAny(u8, t[bar_ + 3 ..], " /,");
        out.rate = text.parseSize(it.next() orelse "", it.next() orelse "");
    }
    return out;
}

fn percent(s: []const u8) ?usize {
    if (s.len < 3 or s[0] != '(') return null;
    const end = std.mem.indexOfScalar(u8, s, '%') orelse return null;
    return @min(100, std.fmt.parseInt(usize, s[1..end], 10) catch return null);
}

/// "110MiB", "38.14M", "512k" or plain bytes.
fn glued(s: []const u8) ?f64 {
    var n: usize = 0;
    while (n < s.len and (digit(s[n]) or s[n] == '.')) n += 1;
    const v = text.number(s[0..n]) orelse return null;
    const unit = s[n..];
    if (unit.len == 0 or std.mem.eql(u8, unit, "B")) return v;
    if (unit.len != 1 and !std.mem.eql(u8, unit[1..], "iB")) return null;
    return v * @as(f64, switch (unit[0]) {
        'k', 'K' => 1 << 10,
        'M' => 1 << 20,
        'G' => 1 << 30,
        'T' => 1 << 40,
        else => return null,
    });
}

/// What aria2, curl and git say around their progress when all goes well.
pub fn fetchTalk(line: []const u8) bool {
    const t = text.trim(line);
    return t.len == 0 or std.mem.indexOf(u8, t, " [NOTICE] ") != null or std.mem.indexOf(u8, t, "|OK  |") != null or for ([_][]const u8{
        "gid   |stat|",   "======+====+", "(OK):",    "Download Results:",
        "Übertragungsergebnisse:",
        "Status Legend:",
        "Statuserläuterung:",
        "% Total ",       "Dload ",       "remote: ", "Cloning into ",
        "Klone nach ",    "Klone in ",
    }) |p| {
        if (std.mem.startsWith(u8, t, p)) break true;
    } else false;
}

/// "a53360|OK  |    83MiB/s|/path": the average, from aria2's bill.
pub fn fetched(line: []const u8) ?f64 {
    const at = std.mem.indexOf(u8, line, "|OK  |") orelse return null;
    const rest = line[at + 6 ..];
    const end = std.mem.indexOf(u8, rest, "/s|") orelse return null;
    return glued(text.trim(rest[0..end]));
}

pub const Verdict = enum { passed, skipped, failed };

/// "    zen.desktop ... Passed"
pub fn verdict(line: []const u8) ?struct { name: []const u8, is: Verdict } {
    const t = text.trim(line);
    const at = std.mem.lastIndexOf(u8, t, " ... ") orelse return null;
    const w = t[at + 5 ..];
    return .{ .name = t[0..at], .is = if (startsAny(w, &.{ "passed", "erfolg" })) .passed else if (startsAny(w, &.{ "skipped", "Übersprungen" })) .skipped else .failed };
}

/// An unfinished line that waits for somebody, sudo's or gpg's for example.
pub fn asks(plain: []const u8) bool {
    const t = text.trim(plain);
    if (t.len == 0) return false;
    return std.mem.indexOfScalar(u8, t, '?') != null or yesNo(t) != null or t[t.len - 1] == ':' or t[t.len - 1] == '>';
}

// -- package table ----------------------------------------------------------

pub const Row = struct {
    repo: []const u8,
    name: []const u8,
    old: []const u8,
    new: []const u8,
    dl: []const u8,
};

pub const TableHead = struct { old: usize, new: usize, net: ?usize };

/// Header of pacman's VerbosePkgLists table; columns are byte offsets of the ASCII/UTF-8 header,
/// counted in characters.
pub fn tableHead(s: []const u8) ?TableHead {
    if (!startsAny(s, &.{ "Paket (", "Package (" })) return null;
    const o = find(s, "Alte Version", "Old Version") orelse return null;
    const n = find(s, "Neue Version", "New Version") orelse return null;
    if (n < o) return null;
    const net = find(s, "Netto-Veränderung", "Net Change");
    return .{
        .old = text.count(s[0..o]),
        .new = text.count(s[0..n]),
        .net = if (net) |x| text.count(s[0..x]) else null,
    };
}

fn find(s: []const u8, de: []const u8, en: []const u8) ?usize {
    return std.mem.indexOf(u8, s, de) orelse std.mem.indexOf(u8, s, en);
}

pub fn tableRow(s: []const u8, h: TableHead) ?Row {
    const co = text.offset(s, h.old);
    const cn = text.offset(s, h.new);
    const ce = if (h.net) |x| text.offset(s, x) else s.len;
    const first = text.trim(s[0..co]);
    const old = text.trim(s[co..cn]);
    const new = text.trim(s[cn..ce]);
    if (first.len == 0 or (old.len == 0 and new.len == 0)) return null;
    for ([_][]const u8{ first, old, new }) |x| if (std.mem.indexOfScalar(u8, x, ' ') != null) return null;
    const slash = std.mem.lastIndexOfScalar(u8, first, '/');
    var row: Row = .{
        .repo = if (slash) |i| first[0..i] else "",
        .name = if (slash) |i| first[i + 1 ..] else first,
        .old = old,
        .new = new,
        .dl = "",
    };
    // net change, then download size
    var it = std.mem.tokenizeScalar(u8, s[ce..], ' ');
    var k: usize = 0;
    while (it.next()) |num| {
        const unit = it.next() orelse break;
        k += 1;
        if (k == 2) {
            const at = @intFromPtr(num.ptr) - @intFromPtr(s.ptr);
            row.dl = s[at .. @intFromPtr(unit.ptr) - @intFromPtr(s.ptr) + unit.len];
        }
    }
    return row;
}

pub const Sum = enum { download, net, other };

pub const Summary = struct { kind: Sum, value: []const u8 };

pub fn summary(s: []const u8) ?Summary {
    const at = std.mem.indexOfScalar(u8, s, ':') orelse return null;
    const key = s[0..at];
    const value = text.trim(s[at + 1 ..]);
    if (value.len == 0) return null;
    const keys = [_]struct { []const u8, Sum }{
        .{ "Gesamtgröße des Downloads", .download },
        .{ "Total Download Size", .download },
        .{ "Größendifferenz der Aktualisierung", .net },
        .{ "Net Upgrade Size", .net },
        .{ "Gesamtgröße der installierten Pakete", .other },
        .{ "Total Installed Size", .other },
        .{ "Gesamtgröße der entfernten Pakete", .other },
        .{ "Total Removed Size", .other },
    };
    for (keys) |k| if (std.mem.eql(u8, k[0], key)) return .{ .kind = k[1], .value = value };
    return null;
}

pub const Group = enum { boot, base, gfx, desk, lib, app, aur, gone };

fn eqlAny(s: []const u8, list: []const []const u8) bool {
    for (list) |x| if (std.mem.eql(u8, s, x)) return true;
    return false;
}

fn prefixAny(s: []const u8, list: []const []const u8) bool {
    for (list) |x| if (std.mem.startsWith(u8, s, x)) return true;
    return false;
}

pub fn group(r: Row) Group {
    if (r.new.len == 0) return .gone;
    if (r.repo.len == 0) return .aur;
    const n = r.name;
    if (eqlAny(n, &.{ "linux", "intel-ucode", "amd-ucode", "dracut", "sbctl", "efibootmgr", "grub", "systemd-ukify", "booster" }) or
        prefixAny(n, &.{ "linux-", "limine", "mkinitcpio", "shim", "plymouth" })) return .boot;
    const m = if (std.mem.startsWith(u8, n, "lib32-")) n[6..] else n;
    if (eqlAny(m, &.{ "intel-media-driver", "intel-compute-runtime", "intel-graphics-compiler", "libdrm", "libglvnd", "vpl-gpu-rt", "libvpl", "intel-gpu-tools" }) or
        prefixAny(m, &.{ "mesa", "vulkan-", "nvidia", "libva", "level-zero-", "xf86-video-", "opencl-", "spirv-", "egl-" })) return .gfx;
    if (eqlAny(n, &.{ "aquamarine", "uwsm", "qt6-wayland", "swww", "xorg-xwayland" }) or
        prefixAny(n, &.{ "hypr", "quickshell", "xdg-desktop-portal", "wlroots", "pipewire", "wireplumber", "libwireplumber", "kitty", "sddm", "matugen" }) or
        std.mem.startsWith(u8, m, "wayland")) return .desk;
    if (std.mem.eql(u8, r.repo, "core")) return .base;
    if (!std.mem.startsWith(u8, n, "libreoffice") and (eqlAny(n, &.{ "gtk", "gtk2", "gtk3", "gtk4" }) or
        prefixAny(n, &.{ "lib", "python-", "perl-", "ruby-", "haskell-", "qt5-", "qt6-", "kf5-", "kf6-", "gst", "glib2", "java-", "ocaml-", "lua-", "lua5", "nodejs-", "r-", "rust-", "go-" }))) return .lib;
    return .app;
}

pub fn isKernel(n: []const u8) bool {
    return eqlAny(n, &.{ "linux", "linux-lts", "linux-zen", "linux-hardened", "linux-rt", "linux-rt-lts" }) or prefixAny(n, &.{"linux-cachyos"});
}

pub fn isCore(n: []const u8) bool {
    return eqlAny(n, &.{ "systemd", "glibc", "intel-ucode", "amd-ucode", "mesa" }) or prefixAny(n, &.{ "nvidia", "linux-firmware" });
}

pub fn isHyprland(n: []const u8) bool {
    return eqlAny(n, &.{ "aquamarine", "hyprutils", "hyprgraphics", "hyprlang", "hyprcursor", "xdg-desktop-portal-hyprland" }) or
        prefixAny(n, &.{ "hyprland", "quickshell" });
}

pub const Jump = struct {
    pub const Size = enum { major, minor, patch, rebuild, new };
    size: Size,
    /// First byte in which the new version differs.
    at: usize,
};

const Version = struct { epoch: []const u8, up: []const u8 };

fn splitVersion(v: []const u8) Version {
    const colon = std.mem.indexOfScalar(u8, v, ':');
    const rest = if (colon) |i| v[i + 1 ..] else v;
    return .{
        .epoch = if (colon) |i| v[0..i] else "",
        .up = rest[0 .. std.mem.lastIndexOfScalar(u8, rest, '-') orelse rest.len],
    };
}

pub fn jump(old: []const u8, new: []const u8) Jump {
    if (old.len == 0) return .{ .size = .new, .at = 0 };
    var k: usize = 0;
    while (k < @min(old.len, new.len) and old[k] == new[k]) k += 1;
    while (k > 0 and std.mem.indexOfScalar(u8, ".-:_+~", new[k - 1]) == null) k -= 1;
    const o = splitVersion(old);
    const n = splitVersion(new);
    if (!std.mem.eql(u8, o.epoch, n.epoch)) return .{ .size = .major, .at = k };
    if (std.mem.eql(u8, o.up, n.up)) return .{ .size = .rebuild, .at = k };
    var a = std.mem.splitAny(u8, o.up, ".+_~");
    var b = std.mem.splitAny(u8, n.up, ".+_~");
    const first = std.mem.sliceTo(o.up, '.');
    var same: usize = 0;
    while (a.next()) |x| : (same += 1) if (!std.mem.eql(u8, x, b.next() orelse break)) break;
    // versions made of a date or a revision number say nothing about the size of a step
    const rev = first.len > 1 and first[0] == 'r' and allDigits(first[1..]);
    if (rev or (first.len >= 6 and allDigits(first))) return .{ .size = .minor, .at = k };
    const base: usize = if (std.mem.eql(u8, first, "0")) 1 else 0;
    return .{ .size = if (same <= base) .major else if (same == base + 1) .minor else .patch, .at = k };
}

fn allDigits(s: []const u8) bool {
    for (s) |ch| if (!digit(ch)) return false;
    return s.len > 0;
}

const testing = std.testing;

test "progress bars" {
    const b = bar("(1/2) upgrading linux [####----]  50%").?;
    try testing.expectEqual(@as(usize, 8), b.cells);
    try testing.expectEqual(@as(usize, 50), b.pct);
    try testing.expect(bar("(1/2) x [c o o ]  7%") != null);
    try testing.expect(bar("array[12] 50%") == null);
    try testing.expect(bar("[") == null and bar("[######") == null and bar("[######]") == null and bar("[######] 5") == null);
}

test "operations in both languages" {
    const a = op("( 3/11) Entfernung läuft foo-bar     [######] 100%").?;
    try testing.expectEqual(Kind.remove, a.kind.?);
    try testing.expectEqualStrings("foo-bar", a.name);
    const b = op("(1/1) reinstalling zig [######]  0%").?;
    try testing.expectEqual(Kind.reinstall, b.kind.?);
    try testing.expect(op("(1/5) checking keys in keyring [######] 10%").?.kind == null);
}

test "download lines" {
    const t = transfer(" zig-0.17.1-2-x86_64    68,5 MiB  12,4 MiB/s 00:03 [###---]  45%").?;
    try testing.expectEqualStrings("zig-0.17.1-2-x86_64", t.name);
    try testing.expectEqual(@as(usize, 45), t.pct);
    try testing.expectEqualStrings("00:03", t.eta);
    try testing.expectEqual(@as(f64, 68.5 * 1024 * 1024), t.xfer);
    const g = total(transfer(" Total ( 3/8)  1.0 KiB  2.0 KiB/s --:-- [------]   0%").?.name).?;
    try testing.expectEqual(@as(usize, 8), g.all);
    try testing.expectEqualStrings("zig-0.17.1-2-x86_64", transferName(" zig-0.17.1-2-x86_64  ").?);
    try testing.expect(transferName("  two") == null and transferName(" http://a-b") == null);
}

test "package table with umlauts in the header" {
    const h = tableHead("Paket (2)   Alte Version  Neue Version  Netto-Veränderung  Größe des Downloads").?;
    const r = tableRow("core/linux  7.3.7-1       7.3.8-1               0,04 MiB           140,21 MiB", h).?;
    try testing.expectEqualStrings("linux", r.name);
    try testing.expectEqualStrings("core", r.repo);
    try testing.expectEqualStrings("7.3.8-1", r.new);
    try testing.expectEqualStrings("140,21 MiB", r.dl);
    const gone = tableRow("foo         1-1                         -0,04 MiB", h).?;
    try testing.expectEqual(Group.gone, group(gone));
}

test "version steps" {
    try testing.expectEqual(Jump.Size.major, jump("4.1.8-2", "5.0.2-2").size);
    try testing.expectEqual(Jump.Size.major, jump("0.57.1-1", "0.58.0-1").size);
    try testing.expectEqual(Jump.Size.minor, jump("1:26.1.0-1", "1:26.2.0-1").size);
    try testing.expectEqual(Jump.Size.patch, jump("4.2.2-1", "4.2.3-1").size);
    try testing.expectEqual(Jump.Size.rebuild, jump("1.2-1", "1.2-2").size);
    try testing.expectEqual(Jump.Size.minor, jump("20260812-1", "20261111-1").size);
    try testing.expectEqual(Jump.Size.new, jump("", "1-1").size);
    try testing.expectEqual(@as(usize, 4), jump("7.3.7.arch1-1", "7.3.8.arch1-1").at);
}

test "yes/no questions" {
    try testing.expect(yesNo("Proceed with installation? [Y/n]") != null);
    try testing.expect(yesNo("a[0] [J/n] ") != null);
    try testing.expect(yesNo("[J/n") == null);
}

test "reasons a run failed" {
    try testing.expectEqual(Trouble.locked, trouble("error: failed to synchronize all databases (unable to lock database)").?);
    try testing.expectEqual(Trouble.offline, trouble("error: failed to synchronize all databases (no servers configured for repository)").?);
    try testing.expectEqual(Trouble.offline, trouble("error: failed to retrieve some files").?);
    try testing.expectEqual(Trouble.offline, trouble("Fehler: Konnte manche Dateien nicht übertragen").?);
    try testing.expectEqual(Trouble.offline, trouble("Fehler: Konnte einige Dateien nicht übertragen").?);
    try testing.expectEqual(Trouble.conflict, trouble("error: failed to commit transaction (conflicting files)").?);
    try testing.expectEqual(Trouble.missing, trouble("error: target not found: yak").?);
    try testing.expect(trouble("all good") == null);
}

test "what makepkg says, in both languages" {
    const Case = struct { []const u8, Step.What, []const u8 };
    for ([_]Case{
        .{ "==> Making package: foo 1-1 (Tue)", .making, "foo 1-1 (Tue)" },
        .{ "==> Erstelle Paket: foo 1-1 (Di)", .making, "foo 1-1 (Di)" },
        .{ "==> Erstelle Paket \"foo\"...", .pack, "foo\"..." },
        .{ "  -> Lade foo.tar.xz herunter...", .load, "foo.tar.xz" },
        .{ "  -> Klone das foo git Repo...", .load, "foo git" },
        .{ "  -> foo.sh gefunden", .found, "foo.sh" },
        .{ "==> Überprüfe source_x86_64 Dateien mit sha256sums...", .check, "source_x86_64 Dateien mit sha256sums" },
        .{ "  -> Extracting foo.deb with bsdtar", .unpack, "foo.deb with bsdtar" },
        .{ "==> Beginne build()...", .run, "build" },
        .{ "  -> Erstelle .PKGINFO Datei...", .file, ".PKGINFO" },
        .{ "  -> Erstelle .MTREE-Datei...", .file, ".MTREE" },
        .{ "  -> Komprimiere Paket... ", .quiet, "" },
        .{ "==> WARNUNG: Verwende bestehenden $srcdir/ Baum", .quiet, "$srcdir/" },
    }) |c| {
        errdefer std.debug.print("{s}\n", .{c[0]});
        const s = step(c[0]) orelse return error.TestUnexpectedResult;
        try std.testing.expectEqual(c[1], s.what);
        try std.testing.expectEqualStrings(c[2], s.name);
    }
    for ([_][]const u8{ "==> Applying my own patches...", "  -> foo", "Found foo", "==> Starting ()...", "==> WARNING: Failure while pulling foo", "" }) |other| try std.testing.expect(step(other) == null);
}

test "progress of whoever fetches a source" {
    const Case = struct { []const u8, ?usize, f64, f64 };
    const M = 1 << 20;
    for ([_]Case{
        .{ "[#a53360 60MiB/110MiB(54%) CN:8 DL:79MiB]", 54, 110 * M, 79 * M },
        .{ "[#a53360 0B/0B CN:1 DL:0B]", null, 0, 0 },
        .{ " 25 38.50M  25  9.53M   0      0  9.50M      0   00:04   00:01   00:03  9.50M", 25, 38.5 * M, 9.5 * M },
        .{ "  0      0   0      0   0      0      0      0                              0", null, 0, 0 },
        .{ "Receiving objects:  54% (123/456), 1.20 MiB | 3.50 MiB/s", 54, 0, 3.5 * M },
    }) |c| {
        errdefer std.debug.print("{s}\n", .{c[0]});
        const f = fetch(c[0]) orelse return error.TestUnexpectedResult;
        try std.testing.expectEqual(c[1], f.pct);
        try std.testing.expectEqual(c[2], f.size);
        try std.testing.expectEqual(c[3], f.rate);
    }
    for ([_][]const u8{ "[3/9] CC foo.o", "[#", "50% of nothing", "curl: (22) The requested URL returned error: 404", "1 2 3" }) |other| try std.testing.expect(fetch(other) == null);
    try std.testing.expectEqual(83 * M, fetched("a53360|OK  |    83MiB/s|/home/you/foo.part").?);
}
