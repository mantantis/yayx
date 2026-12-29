// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! A complete upgrade as raw pacman/yay text with pauses, in both languages.
//! `yayx --demo` and the tests send it through the same `Stream` as a real run.

const std = @import("std");
const Allocator = std.mem.Allocator;
const text = @import("text.zig");
const config = @import("config.zig");
const theme = @import("theme.zig");
const draw = @import("draw.zig");
const bars = @import("bars.zig");
const Lang = @import("lang.zig").Lang;
const Error = text.Error;
const flt = text.flt;

pub const Piece = struct { bytes: []const u8, pause: f64 };

/// `yayx --demo-all`: the bars of all themes side by side, one step per frame.
pub const Race = struct {
    pub const frames = 118;
    pub const seconds = 0.032;
    const all = config.Theme.all[0 .. config.Theme.all.len - 1]; // without `random`

    kits: [all.len]theme.Kit,

    /// `like` has everything but the theme.
    pub fn init(like: theme.Kit) Race {
        var r: Race = undefined;
        for (&r.kits, all) |*k, t| k.* = .init(like.gpa, t, like.p, like.roles, like.sheet);
        return r;
    }

    pub fn deinit(r: *Race) void {
        for (&r.kits) |*k| k.deinit();
    }

    pub fn frame(r: *Race, ctx: draw.Ctx, n: usize) Error![]const u8 {
        var x = ctx;
        const cells = std.math.clamp(x.cols -| 28, 20, 42);
        var out: text.Buf = .empty;
        // in one go, so that neither lines nor cursor flicker
        try out.appendSlice(x.a, "\x1b[?2026h");
        if (n > 0) try out.print(x.a, "\x1b[{d}A", .{all.len});
        for (&r.kits, all, 0..) |*k, t, i| {
            x.k = k;
            const pct = @min(100, n);
            k.ticks = n + i; // each a little ahead of the one above
            const bar = if (t == .mohawk_ii) (try draw.bar(x, cells, pct, n))[1..] else try bars.bar(x.a, k, cells, pct, t.keyName());
            try out.print(x.a, "\r\x1b[2K  \x1b[1m{f}{s}" ++ text.reset ++ " {s}\r\n", .{ k.p.white, try text.pad(x.a, t.keyName(), 14), bar });
        }
        try out.appendSlice(x.a, "\x1b[?2026l");
        return out.items;
    }
};

const Package = struct { repo: []const u8, name: []const u8, old: []const u8, new: []const u8, net: []const u8, dl: []const u8 };
const packages = [_]Package{
    .{ .repo = "core", .name = "linux", .old = "7.3.7.arch1-1", .new = "7.3.8.arch1-1", .net = "0.04", .dl = "140.21" },
    .{ .repo = "core", .name = "intel-ucode", .old = "20260812-1", .new = "20261111-1", .net = "0.12", .dl = "7.20" },
    .{ .repo = "core", .name = "systemd", .old = "259.4-1", .new = "259.5-1", .net = "0.31", .dl = "9.84" },
    .{ .repo = "extra", .name = "mesa", .old = "1:26.1.0-1", .new = "1:26.2.0-1", .net = "1.02", .dl = "42.10" },
    .{ .repo = "extra", .name = "hyprland", .old = "0.57.1-1", .new = "0.58.0-1", .net = "0.48", .dl = "18.40" },
    .{ .repo = "extra", .name = "apparmor", .old = "4.1.8-2", .new = "5.0.2-2", .net = "0.85", .dl = "2.10" },
    .{ .repo = "extra", .name = "libxkbcommon", .old = "1.13.2-1", .new = "1.13.3-1", .net = "0.01", .dl = "0.31" },
    .{ .repo = "extra", .name = "python-filelock", .old = "4.2.2-1", .new = "4.2.3-1", .net = "0.00", .dl = "0.03" },
    .{ .repo = "extra", .name = "kitty", .old = "0.51.1-1", .new = "0.51.2-1", .net = "0.22", .dl = "15.90" },
    .{ .repo = "extra", .name = "zig", .old = "0.17.0-1", .new = "0.17.1-2", .net = "0.90", .dl = "68.50" },
    .{ .repo = "extra", .name = "tmux", .old = "3.8-1", .new = "3.8_a-1", .net = "0.00", .dl = "0.42" },
};

const Download = struct { name: []const u8, mib: f64, speed: f64 };
const downloads = [_]Download{
    .{ .name = "linux-7.3.8.arch1-1-x86_64", .mib = 140.2, .speed = 0.80 },
    .{ .name = "zig-0.17.1-2-x86_64", .mib = 68.5, .speed = 1.05 },
    .{ .name = "mesa-1:26.2.0-1-x86_64", .mib = 42.1, .speed = 1.20 },
    .{ .name = "hyprland-0.58.0-1-x86_64", .mib = 18.4, .speed = 1.55 },
    .{ .name = "kitty-0.51.2-1-x86_64", .mib = 15.9, .speed = 1.70 },
    .{ .name = "systemd-259.5-1-x86_64", .mib = 9.8, .speed = 1.90 },
    .{ .name = "intel-ucode-20261111-1-any", .mib = 7.2, .speed = 2.10 },
    .{ .name = "apparmor-5.0.2-2-x86_64", .mib = 2.1, .speed = 2.40 },
};

const Hook = struct { name: []const u8, out: []const []const u8 = &.{}, secs: f64 };
/// An empty line stands for a pause while the hook works.
const hooks = [_]Hook{
    .{ .name = "Arming ConditionNeedsUpdate...", .secs = 0.25 },
    .{ .name = "Reloading system manager configuration...", .secs = 0.45 },
    .{ .name = "Updating module dependencies...", .secs = 0.6 },
    .{ .name = "Install DKMS modules", .secs = 1.8, .out = &.{
        "==> dkms install --no-depmod hid-xpadneo/v0.10.5 -k 7.3.8-arch1-1",
        "==> dkms install --no-depmod msi_ec/0.13 -k 7.3.8-arch1-1",
        "==> depmod 7.3.8-arch1-1",
    } },
    .{ .name = "Updating initramfs...", .secs = 2.6, .out = &.{
        "Building initramfs for linux (7.3.8-arch1-1)",                           "",
        "Copied: /tmp/limine-dracut.Qx81/initramfs -> /efi/7f3c/linux/initramfs", "Updated: /efi/limine.conf",
        "Config file BLAKE2B successfully enrolled.",
        "✓ Signed /efi/EFI/limine/limine_x64.efi",
    } },
    .{ .name = "Signing EFI binaries...", .secs = 0.7, .out = &.{ "Generating EFI bundles....", "File has already been signed /efi/EFI/BOOT/BOOTX64.EFI" } },
    .{ .name = "Performing snapper post snapshots for the following configurations...", .secs = 0.8, .out = &.{"==> root: 2432"} },
};

pub fn command(l: Lang) []const u8 {
    return if (l == .de) "yay -Syu  (Vorführung)" else "yay -Syu  (demonstration)";
}

pub fn tape(a: Allocator, l: Lang, cols: usize, t: config.Theme) Error![]const Piece {
    return (try scene(a, l, cols, .all, t)).pieces;
}

/// `finale` is the end of the hooks and what comes after, `begin` has nothing but the opening,
/// `fall` goes wrong.
pub const Scene = enum { all, manifest, download, install, hooks, finale, begin, fall };
/// The first `before` pieces only prepare the scene.
pub const Cut = struct { pieces: []const Piece, before: usize = 0 };

/// One part of the upgrade, for the previews of the setup.
pub fn scene(a: Allocator, l: Lang, cols: usize, which: Scene, theme_: config.Theme) Error!Cut {
    var t: Tape = .{ .a = a, .l = l, .cols = cols, .room = @max(20, cols -| 19) };
    switch (which) {
        .all => {
            try t.play();
            // its finale belongs to the end of a run, and building goes on after this line
            if (!@import("film.zig").plays(theme_)) try t.build();
        },
        .begin => {},
        .finale => {
            try t.table();
            try t.changes();
            try t.after();
            var before = t.out.items.len;
            while (std.mem.indexOf(u8, t.out.items[before - 1].bytes, "snapper post") == null) before -= 1;
            return .{ .pieces = t.out.items, .before = before - 1 };
        },
        .manifest => {
            try t.table();
            try t.say(1.1, ":: {s} ", .{t.question()});
        },
        .download => try t.fetch(),
        .install => {
            try t.table(); // versions and major updates are known from here
            const before = t.out.items.len;
            try t.changes();
            return .{ .pieces = t.out.items, .before = before };
        },
        .hooks => try t.after(),
        .fall => {
            try t.say(0.4, ":: {s}\r\n", .{t.t("Searching AUR for updates...", "Durchsuche AUR nach Updates...")});
            try t.say(0.3, "{s}: arch-btw\r\n", .{t.t("error: target not found", "Fehler: Ziel nicht gefunden")});
        },
    }
    return .{ .pieces = t.out.items };
}

/// Two AUR packages the way yay has them made: sources first, then what the repositories have,
/// then the builds, and at last their installation. In makepkg's own colors, with aria2 for one
/// package and curl for the other.
pub fn making(a: Allocator, l: Lang, cols: usize) Error![]const Piece {
    var t: Tape = .{ .a = a, .l = l, .cols = cols, .room = cols };
    // as pacman does it: names first, then up to each line and down again
    try t.say(0.2, ":: {s}\r\n core\r\n extra\r\n\x1b[2F {s}\x1b[K\x1b[1E {s}\x1b[K\x1b[1E", .{
        t.t("Synchronizing package databases...", "Paketdatenbanken werden synchronisiert …"),
        t.t("core is up to date", "core ist aktuell"),
        t.t("extra is up to date", "extra ist aktuell"),
    });
    for ([_]bool{ false, true }) |building| {
        for ([_][]const u8{ "arkhe-bin 2.1-1", "yak-shaver 0.9-3" }, 0..) |name, i| {
            const file = ([_][]const u8{ "arkhe-2.1-x86_64.tar.zst", "yak-shaver-0.9.tar.gz" })[i];
            try t.message("==>", "Making package: {s} (Tue Dec 29 15:15:28 2026)", "Erstelle Paket: {s} (Di 29 Dez 2026 15:15:28 CET)", name);
            if (building) try t.message("==>", "Checking runtime dependencies...", "Prüfe Laufzeit-Abhängigkeiten...", null);
            try t.message("==>", "Retrieving sources...", "Empfange Quellen...", null);
            try t.message("  ->", "Found {s}", "{s} gefunden", "launcher.desktop");
            if (building) try t.message("  ->", "Found {s}", "{s} gefunden", file) else try t.source(file, i == 0);
            try t.message("==> !", "Skipping verification of source file PGP signatures.", "Überspringe Überprüfung der PGP-Signaturen der Quell-Dateien.", null);
            try t.message("==>", "Validating source files with sha256sums...", "Überprüfe source Dateien mit sha256sums...", null);
            for ([_][]const u8{ "launcher.desktop", file }) |f| try t.say(0.1, "    {s} ... {s}\r\n", .{ f, t.t("Passed", "Erfolg") });
            if (!building) continue;
            try t.message("==>", "Extracting sources...", "Entpacke Quellen...", null);
            try t.message("  ->", "Extracting {s} with bsdtar", "Entpacke {s} mit bsdtar", file);
            try t.say(0.5, "", .{});
            try t.message("==>", "Sources are ready.", "Quellen sind fertig.", null);
            try t.message("==>", "Making package: {s} (Tue Dec 29 15:15:40 2026)", "Erstelle Paket: {s} (Di 29 Dez 2026 15:15:40 CET)", name);
            try t.message("==> !", "Using existing $srcdir/ tree", "Verwende bestehenden $srcdir/ Baum", null);
            if (i == 1) {
                try t.message("==>", "Starting build()...", "Beginne build()...", null);
                try t.say(0.6, "checking for a razor... ", .{});
                try t.say(0.1, "yes\r\n", .{});
                for (1..10) |n| try t.say(0.12, "[{d}/9] Shaving yak_{d}.c\r", .{ n, n });
                try t.say(0.1, "\r\nyak.c:41:7: \x1b[01;35m\x1b[Kwarning: \x1b[m\x1b[Kstill hairy\r\n", .{});
                try t.message("==> !", "Library listed in 'depends' is not required by any files: libwool.so", "Library listed in 'depends' is not required by any files: libwool.so", null);
            }
            try t.message("==>", "Entering fakeroot environment...", "Betrete fakeroot Umgebung...", null);
            try t.message("==>", "Starting package()...", "Beginne package()...", null);
            try t.message("==>", "Tidying install...", "Säubere Installation...", null);
            try t.message("==>", "Creating package \"{s}\"...", "Erstelle Paket \"{s}\"...", name[0..std.mem.indexOfScalar(u8, name, ' ').?]);
            for ([_][]const u8{ ".PKGINFO", ".BUILDINFO" }) |f| try t.message("  ->", "Generating {s} file...", "Erstelle {s} Datei...", f);
            try t.message("  ->", "Generating .MTREE file...", "Erstelle .MTREE-Datei...", null);
            try t.message("  ->", "Compressing package...", "Komprimiere Paket... ", null);
            try t.say(0.8, "", .{});
            try t.message("==>", "Leaving fakeroot environment.", "Verlasse fakeroot Umgebung.", null);
            try t.message("==>", "Finished making: {s} (Tue Dec 29 15:15:44 2026)", "Beendete Erstellung: {s} (Di 29 Dez 2026 15:15:44 CET)", name);
            try t.message("==>", "Cleaning up...", "Räume auf...", null);
        }
        if (building) break;
        try t.say(0.1, ":: (1/1) {s}: yak-shaver\r\n", .{t.t("Parsing SRCINFO", "SRCINFO geparst")});
        try t.resolve();
        try t.table();
        try t.ask();
        try t.changes();
        try t.after();
    }
    try t.say(0, "{s}\r\n", .{t.t("loading packages...", "Pakete werden geladen …")});
    try t.resolve();
    try t.ask();
    try t.say(0.1, ":: {s}\r\n", .{t.t("Processing package changes...", "Paketänderungen werden verarbeitet …")});
    for ([_][]const u8{ "arkhe-bin", "yak-shaver" }, 1..) |name, i|
        try t.run(try text.fmt(a, "({d}/2) {s} {s}", .{ i, t.t("installing", "Installiert wird"), name }), 20, 0.05);
    try t.say(0.1, ":: {s}\r\n(1/1) {s}\r\n", .{ t.t("Running post-transaction hooks...", "Post-transaction-Hooks werden gestartet …"), hooks[0].name });
    return t.out.items;
}

const Tape = struct {
    a: Allocator,
    l: Lang,
    cols: usize,
    /// What fits in front of a bar of ten.
    room: usize,
    out: std.ArrayList(Piece) = .empty,

    fn t(p: *const Tape, en: []const u8, de: []const u8) []const u8 {
        return if (p.l == .de) de else en;
    }

    fn say(p: *Tape, pause: f64, comptime f: []const u8, args: anytype) Error!void {
        try p.out.append(p.a, .{ .bytes = try text.fmt(p.a, f, args), .pause = pause });
    }

    /// English decimal point → the language of the tape.
    fn num(p: *const Tape, comptime f: []const u8, v: anytype) Error![]const u8 {
        const s = try std.fmt.allocPrint(p.a, f, .{v});
        if (p.l == .de) std.mem.replaceScalar(u8, s, '.', ',');
        return s;
    }

    fn bar(p: *const Tape, before: usize, pct: usize) Error![]const u8 {
        // like pacman: the bar takes what the line leaves
        const want: usize = std.math.clamp(p.cols -| 48, 20, 40);
        const w: usize = std.math.clamp(p.cols -| (before + 9), 10, want);
        const s = try p.a.alloc(u8, w);
        @memset(s, '-');
        @memset(s[0 .. w * pct / 100], '#');
        return text.fmt(p.a, "[{s}] {d:>3}%", .{ s, pct });
    }

    fn run(p: *Tape, head: []const u8, step: usize, pause: f64) Error!void {
        var pct: usize = 0;
        while (true) : (pct = @min(100, pct + step)) {
            try p.say(pause, "{s} {s}{s}", .{ head, try p.bar(text.width(head), pct), if (pct == 100) "\r\n" else "\r" });
            if (pct == 100) return;
        }
    }

    fn play(p: *Tape) Error!void {
        try p.say(0.05, ":: {s}\r\n", .{p.t("Synchronizing package databases...", "Paketdatenbanken werden synchronisiert …")});
        const db_width: usize = std.math.clamp(p.room -| 31, 8, 20);
        for ([_][]const u8{ "core", "extra", "multilib" }) |db|
            try p.run(try text.fmt(p.a, " {s} {s} KiB  {s} MiB/s 00:00", .{ try text.fitPad(p.a, db, db_width), try p.num("{s}", "842.1"), try p.num("{s}", "38.4") }), 5, 0.015);
        try p.say(0.05, " -> quickshell: local (0.3.2-1.1) is newer than extra (0.3.2-1)\r\n", .{});
        try p.say(0.15, ":: {s}\r\n", .{p.t("Searching AUR for updates...", "Durchsuche AUR nach Updates...")});
        try p.say(0.05, " -> {s}: makemkv  libretro-mrboom-git\r\n", .{p.t("Flagged Out Of Date AUR Packages", "Als nicht aktuell markierte AUR-Pakete")});
        try p.say(0.2, ":: {s}\r\n", .{p.t("Starting full system upgrade...", "Vollständige Systemaktualisierung wird gestartet …")});
        try p.resolve();
        try p.table();
        try p.ask();
        try p.fetch();
        const total = packages.len;
        for ([_][]const u8{
            p.t("checking keys in keyring", "Schlüssel im Schlüsselbund werden geprüft"),
            p.t("checking package integrity", "Paket-Integrität wird überprüft"),
            p.t("loading package files", "Paket-Dateien werden geladen"),
            p.t("checking for file conflicts", "Auf Dateikonflikte wird geprüft"),
            p.t("checking available disk space", "Verfügbarer Festplattenspeicher wird ermittelt"),
        }, 1..) |label, i|
            try p.run(try text.fmt(p.a, "({d:>2}/{d}) {s}", .{ i, total, try text.fitPad(p.a, label, std.math.clamp(p.room -| 9, 10, 46)) }), 10, 0.010);

        try p.say(0.1, ":: {s}\r\n", .{p.t("Running pre-transaction hooks...", "Pre-transaction-Hooks werden gestartet …")});
        try p.say(0.35, "(1/2) Performing snapper pre snapshots for the following configurations...\r\n", .{});
        try p.say(0.1, "==> root: 2431\r\n", .{});
        try p.say(0.3, "(2/2) Waiting for limine-snapper-sync to finish...\r\n", .{});
        try p.changes();
        try p.after();
    }

    /// A message of makepkg. `!` is a warning.
    fn message(p: *Tape, mark: []const u8, comptime en: []const u8, comptime de: []const u8, name: ?[]const u8) Error!void {
        const off = "\x1b(B\x1b[m";
        const warns = std.mem.endsWith(u8, mark, "!");
        const said = std.mem.replaceOwned(u8, p.a, p.t(en, de), "{s}", name orelse "") catch return error.OutOfMemory;
        try p.say(0.05, "\x1b[1m\x1b[3{d}m{s}{s}" ++ off ++ "\x1b[1m {s}" ++ off ++ "\r\n", .{
            @as(u8, if (warns) 3 else if (mark[0] == ' ') 4 else 2), if (warns) mark[0..4] else mark, if (warns) p.t("WARNING:", "WARNUNG:") else "", said,
        });
    }

    fn source(p: *Tape, file: []const u8, aria: bool) Error!void {
        try p.message("  ->", "Downloading {s}...", "Lade {s} herunter...", file);
        if (!aria) {
            try p.say(0.1, "  % Total    % Received % Xferd  Average Speed  Time    Time    Time   Current\r\n                                 Dload  Upload  Total   Spent   Left   Speed\r\n", .{});
            for ([_]usize{ 0, 25, 50, 75, 100 }) |pct| try p.say(0.3, "\r{d:>3} 38.14M {d:>3} {d:.2}M   0      0  9.40M      0   00:04   00:01   00:03  9.40M", .{ pct, pct, 38.14 * flt(pct) / 100 });
            return p.say(0.05, "\r\n", .{});
        }
        try p.say(0.1, "\r\n12/29 15:15:28 [\x1b[1;32mNOTICE\x1b[0m] Downloading 1 item(s)\r\n", .{});
        for ([_]usize{ 11, 38, 54, 81 }) |pct| try p.say(0.3, "\r                    \r\x1b[35m[\x1b[0m#a53360 {d}MiB/110MiB\x1b[36m({d}%)\x1b[0m CN:8 DL:\x1b[32m79MiB\x1b[0m\x1b[35m]\x1b[0m", .{ pct * 11 / 10, pct });
        try p.say(0.05, "\r                    \r12/29 15:15:30 [\x1b[1;32mNOTICE\x1b[0m] Download complete: /home/you/{s}.part\r\n\r\n{s}\r\ngid   |stat|avg speed  |path/URI\r\n======+====+===========+====\r\n" ++
            "a53360|\x1b[1;32mOK\x1b[0m  |    83MiB/s|/home/you/{s}.part\r\n\r\n{s}\r\n(OK):download completed.\r\n", .{ file, p.t("Download Results:", "Übertragungsergebnisse:"), file, p.t("Status Legend:", "Statuserläuterung:") });
    }

    fn build(p: *Tape) Error!void {
        try p.say(0.3, "==> {s}: arkhe-cli-git 0.1.r42-1 (2026-12-10 23:41:07)\r\n", .{p.t("Making package", "Erstelle Paket")});
    }

    fn resolve(p: *Tape) Error!void {
        try p.say(0.15, "{s}\r\n{s}\r\n\r\n", .{
            p.t("resolving dependencies...", "Abhängigkeiten werden aufgelöst …"),
            p.t("looking for conflicting packages...", "Nach in Konflikt stehenden Paketen wird gesucht …"),
        });
    }

    fn ask(p: *Tape) Error!void {
        try p.say(1.1, ":: {s} ", .{p.question()});
        try p.say(0.15, "{s}\r\n", .{p.t("y", "j")});
    }

    fn question(p: *const Tape) []const u8 {
        return p.t("Proceed with installation? [Y/n]", "Installation fortsetzen? [J/n]");
    }

    fn changes(p: *Tape) Error!void {
        const total = packages.len;
        try p.say(0.4, ":: {s}\r\n", .{p.t("Processing package changes...", "Paketänderungen werden verarbeitet …")});
        for (packages, 1..) |k, i| {
            const name = try text.fitPad(p.a, k.name, std.math.clamp(p.room -| 27, 6, 24));
            try p.run(try text.fmt(p.a, "({d:>2}/{d}) {s} {s}", .{ i, total, p.t("upgrading", "Aktualisiert wird"), name }), 10, 0.022);
            if (std.mem.eql(u8, k.name, "systemd"))
                try p.say(0.05, "{s}\r\n", .{p.t("warning: /etc/pacman.conf installed as /etc/pacman.conf.pacnew", "Warnung: /etc/pacman.conf wurde als /etc/pacman.conf.pacnew installiert")});
            if (std.mem.eql(u8, k.name, "kitty"))
                try p.say(0.05, "{s}\r\n", .{p.t(
                    "Optional dependencies for kitty\r\n    imagemagick: viewing images with icat [installed]",
                    "Optionale Abhängigkeiten für kitty\r\n    imagemagick: Bilder mit icat anzeigen [installiert]",
                )});
        }
    }

    fn after(p: *Tape) Error!void {
        try p.say(0.1, ":: {s}\r\n", .{p.t("Running post-transaction hooks...", "Post-transaction-Hooks werden gestartet …")});
        for (hooks, 1..) |h, i| {
            try p.say(0.05, "({d}/{d}) {s}\r\n", .{ i, hooks.len, h.name });
            if (h.out.len == 0) try p.say(h.secs, "", .{});
            for (h.out) |o| if (o.len == 0) try p.say(h.secs * 0.7, "", .{}) else try p.say(h.secs * 0.3 / flt(h.out.len), "{s}\r\n", .{o});
        }
    }

    /// pacman's table with VerbosePkgLists.
    fn table(p: *Tape) Error!void {
        const head = [5][]const u8{
            try text.fmt(p.a, "{s} ({d})", .{ p.t("Package", "Paket"), packages.len }), p.t("Old Version", "Alte Version"), p.t("New Version", "Neue Version"),
            p.t("Net Change", "Netto-Veränderung"),
            p.t("Download Size", "Größe des Downloads"),
        };
        var rows: [packages.len][5][]const u8 = undefined;
        var widths: [5]usize = undefined;
        for (head, &widths) |h, *w| w.* = text.width(h);
        for (packages, &rows) |k, *r| {
            r.* = .{ try text.fmt(p.a, "{s}/{s}", .{ k.repo, k.name }), k.old, k.new, try p.num("{s} MiB", k.net), try p.num("{s} MiB", k.dl) };
            for (r, &widths) |c, *w| w.* = @max(w.*, text.width(c));
        }
        var out: text.Buf = .empty;
        try p.tableLine(&out, head, widths);
        try out.appendSlice(p.a, "\r\n");
        for (rows) |r| try p.tableLine(&out, r, widths);
        try out.appendSlice(p.a, "\r\n");
        for ([_][2][]const u8{
            .{ p.t("Total Download Size:", "Gesamtgröße des Downloads:"), "305.01" },
            .{ p.t("Total Installed Size:", "Gesamtgröße der installierten Pakete:"), "1210.52" },
            .{ p.t("Net Upgrade Size:", "Größendifferenz der Aktualisierung:"), "3.95" },
        }) |s| try out.print(p.a, "{s}{s}\r\n", .{ try text.pad(p.a, s[0], 38), try text.padLeft(p.a, try p.num("{s} MiB", s[1]), 12) });
        try out.appendSlice(p.a, "\r\n");
        try p.say(0, "{s}", .{out.items});
    }

    fn tableLine(p: *Tape, out: *text.Buf, cells: [5][]const u8, widths: [5]usize) Error!void {
        for (cells, widths, 0..) |c, w, i| {
            if (i > 0) try out.appendSlice(p.a, "  ");
            try out.appendSlice(p.a, if (i >= 3) try text.padLeft(p.a, c, w) else try text.pad(p.a, c, w));
        }
        try out.appendSlice(p.a, "\r\n");
    }

    /// Parallel downloads: pacman jumps up to each line and back down again.
    fn fetch(p: *Tape) Error!void {
        try p.say(0.1, ":: {s}\r\n", .{p.t("Retrieving packages...", "Pakete werden empfangen …")});
        const n = downloads.len;
        var widest: usize = 0;
        var all: f64 = 0;
        for (downloads) |d| {
            widest = @max(widest, d.name.len + 2);
            all += d.mib;
        }
        const nw: usize = @max(10, @min(widest, p.room -| 32));
        var done: [n]f64 = @splat(0);
        var rnd: std.Random.DefaultPrng = .init(7);
        var frame: usize = 0;
        while (true) : (frame += 1) {
            var out: text.Buf = .empty;
            var got: f64 = 0;
            var rates: f64 = 0;
            var ready: usize = 0;
            for (downloads, done, 0..) |d, v, i| {
                const rate = if (v >= 100) 0 else 11 + d.speed * 16 + 3 * @sin(flt(frame) * 0.3 + flt(i));
                const have = d.mib * @floor(v) / 100;
                got += have;
                rates += rate;
                ready += @intFromBool(v >= 100);
                try p.place(&out, frame, n + 1 - i, try p.transfer(d.name, nw, have, rate, d.mib - have, text.idx(v)));
            }
            const label = try text.fmt(p.a, "{s} ({d}/{d})", .{ p.t("Total", "Gesamt"), ready, n });
            try p.place(&out, frame, 1, try p.transfer(label, nw, got, rates, all - got, if (ready == n) 100 else text.idx(got * 100 / all)));
            try p.say(0.032, "{s}", .{out.items});
            if (ready == n) return;
            for (downloads, &done) |d, *v| v.* = @min(100, v.* + d.speed * (1.1 + 1.4 * rnd.random().float(f64)));
        }
    }

    fn place(p: *Tape, out: *text.Buf, frame: usize, up: usize, line: []const u8) Error!void {
        if (frame == 0) return out.print(p.a, "{s}\r\n", .{line});
        try out.print(p.a, "\x1b[{d}A\r{s}\x1b[K\x1b[{d}B\r", .{ up, line, up });
    }

    fn transfer(p: *Tape, name: []const u8, nw: usize, have: f64, rate: f64, left: f64, pct: usize) Error![]const u8 {
        const small = have < 1;
        const head = try text.fmt(p.a, " {s} {s} {s}  {s} MiB/s {s}", .{
            try text.fitPad(p.a, name, nw),
            try text.padLeft(p.a, try p.num("{d:.1}", if (small) have * 1024 else have), 6),
            if (small) "KiB" else "MiB",
            try text.padLeft(p.a, try p.num("{d:.1}", rate), 4),
            try text.mmss(p.a, if (rate > 0) left / rate else 0),
        });
        return text.fmt(p.a, "{s} {s}", .{ head, try p.bar(text.width(head), pct) });
    }
};
