// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! Cycle framing: a title card before the run, a transition before the
//! installation, a forecast at the end. The kanji themes call it an episode.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const text = @import("text.zig");
const lines = @import("lines.zig");
const theme = @import("theme.zig");
const sprites = @import("sprites.zig");
const bars = @import("bars.zig");
const classic = @import("classic.zig");
const draw = @import("draw.zig");
const stages = @import("stages.zig");
const sysinfo = @import("sysinfo.zig");
const cli = @import("cli.zig");
const lang = @import("lang.zig");
const Ctx = draw.Ctx;
const Rgb = text.Rgb;
const Error = text.Error;
const Buf = text.Buf;
const Text = lang.Text;
const lerp = text.lerp;
const shade = text.shade;
const fmt = text.fmt;
const flt = text.flt;
const reset = text.reset;
const bold = "\x1b[1m";
const nl = "\r\n";
const paper = theme.paper;
const card_gray = theme.rgb(78, 78, 78);

pub const Card = struct { word: lines.Word, title: Text, names: []const u8 = "" };

/// The card for a call, null for one that changes nothing.
pub fn cardFor(a: Allocator, args: []const []const u8) Error!?Card {
    var names: Buf = .empty;
    var n: usize = 0;
    var op: u8 = 0;
    for (args) |arg| {
        if (std.mem.startsWith(u8, arg, "-")) {
            for (arg[1..]) |ch| if (op == 0 and !std.mem.startsWith(u8, arg, "--") and std.ascii.isUpper(ch)) {
                op = ch;
            };
            continue;
        }
        n += 1;
        if (n <= 4) try names.print(a, "{s}{s}", .{ if (n > 1) ", " else "", std.fs.path.basename(arg) });
    }
    if (n > 4) try names.appendSlice(a, " …");
    return switch (cli.runOf(args)) {
        .query => null,
        .update => .{ .word = .UPGRADE, .title = .{ .en = "System upgrade", .de = "Systemaktualisierung" }, .names = names.items },
        .remove => .{ .word = .REMOVE, .title = .{ .en = "Removal", .de = "Entfernung" }, .names = names.items },
        .install => switch (op) {
            0 => .{ .word = .SEARCH, .title = .{ .en = "Search", .de = "Suche" }, .names = names.items },
            'U' => .{ .word = .INSTALL, .title = .{ .en = "Local installation", .de = "Lokale Installation" }, .names = names.items },
            else => .{ .word = .INSTALL, .title = .{ .en = "Installation", .de = "Installation" }, .names = names.items },
        },
    };
}

// -- counter --------------------------------------------------------------------

fn counterPath(env: *const std.process.Environ.Map, buf: []u8) ?[]const u8 {
    const xdg = env.get("XDG_STATE_HOME") orelse "";
    if (xdg.len > 0) return std.fmt.bufPrint(buf, "{s}/yayx/cycle", .{xdg}) catch null;
    return std.fmt.bufPrint(buf, "{s}/.local/state/yayx/cycle", .{env.get("HOME") orelse return null}) catch null;
}

/// Number of the coming cycle. `keep` false only looks, for the demo.
pub fn count(gpa: Allocator, io: Io, env: *const std.process.Environ.Map, keep: bool) usize {
    var buf: [Io.Dir.max_path_bytes]u8 = undefined;
    const path = counterPath(env, &buf) orelse return 1;
    const cwd = Io.Dir.cwd();
    const n = 1 + if (cwd.readFileAlloc(io, path, gpa, .limited(64))) |raw| blk: {
        defer gpa.free(raw);
        break :blk std.fmt.parseInt(u32, text.trim(raw), 10) catch 0;
    } else |_| 0;
    if (keep) save(io, path, n) catch {};
    return n;
}

fn save(io: Io, path: []const u8, n: usize) !void {
    const cwd = Io.Dir.cwd();
    if (std.fs.path.dirname(path)) |dir| try cwd.createDirPath(io, dir);
    var buf: [32]u8 = undefined;
    var f = try cwd.createFile(io, path, .{ .truncate = true });
    defer f.close(io);
    try f.writeStreamingAll(io, try std.fmt.bufPrint(&buf, "{d}\n", .{n}));
}

/// 1 to 24 like the books of Homer (Α to Ω), above in the classical system: 25 = ΚΕʹ.
fn greekNumber(a: Allocator, n: usize) Error![]const u8 {
    if (n >= 1 and n <= 24) return "ΑΒΓΔΕΖΗΘΙΚΛΜΝΞΟΠΡΣΤΥΦΧΨΩ"[(n - 1) * 2 ..][0..2];
    if (n == 0 or n >= 10_000) return fmt(a, "{d}", .{n});
    const ones = "ΑΒΓΔΕϚΖΗΘ";
    var out: Buf = .empty;
    if (n >= 1000) try out.print(a, "\u{375}{s}", .{ones[(n / 1000 - 1) * 2 ..][0..2]});
    for ([_][]const u8{ "ΡΣΤΥΦΧΨΩϠ", "ΙΚΛΜΝΞΟΠϞ", ones }, [_]usize{ n / 100 % 10, n / 10 % 10, n % 10 }) |row, d| {
        if (d > 0) try out.appendSlice(a, row[(d - 1) * 2 ..][0..2]);
    }
    try out.appendSlice(a, "\u{2b9}");
    return out.items;
}

// -- title card -----------------------------------------------------------------

const upgrades = [_]Text{
    .{ .en = "Rolling release. No reverse gear.", .de = "Rolling Release. Kein Rückwärtsgang." },
    .{ .en = "The mirrors whisper — the kernel listens.", .de = "Die Spiegel flüstern — der Kern hört zu." },
    .{ .en = "All signatures in the green. For now.", .de = "Alle Signaturen im grünen Bereich. Noch." },
    .{ .en = "No backup, no mercy — we have Snapper.", .de = "Kein Backup, kein Mitleid — wir haben Snapper." },
    .{ .en = "Synchronizing with Olympus.", .de = "Synchronisation mit dem Olymp." },
    .{ .en = "A kernel that never sleeps.", .de = "Ein Kernel, der nicht schläft." },
    .{ .en = "Dependencies resolved. Moving on.", .de = "Abhängigkeiten aufgelöst. Weiter im Text." },
    .{ .en = "Silence before the procedure.", .de = "Stille vor dem Eingriff." },
};
const installs = [_]Text{
    .{ .en = "A new module is bound into the core.", .de = "Neues Modul wird in den Kern gebunden." },
    .{ .en = "Hestia opens the gate.", .de = "Hestia öffnet das Tor." },
    .{ .en = "Welcome to the system.", .de = "Willkommen im Systemverbund." },
    .{ .en = "Fresh code for the machine.", .de = "Frischer Code für die Maschine." },
};
const removals = [_]Text{
    .{ .en = "Charon ferries across — no return ticket.", .de = "Charon setzt über — ohne Rückfahrkarte." },
    .{ .en = "Clearing traces. Dropping ballast.", .de = "Spuren bereinigen. Ballast abwerfen." },
    .{ .en = "Dismantling authorized.", .de = "Demontage autorisiert." },
};
const searches = [_]Text{
    .{ .en = "Sensors active. Acquiring target.", .de = "Sensoren aktiv. Zielerfassung läuft." },
    .{ .en = "Artemis roams the archives.", .de = "Artemis streift durch die Archive." },
    .{ .en = "Sector scan in progress.", .de = "Sektor-Scan im Gange." },
};

fn subtitle(w: lines.Word, nr: usize) Text {
    const pool: []const Text = switch (w) {
        .INSTALL => &installs,
        .REMOVE => &removals,
        .SEARCH => &searches,
        else => &upgrades,
    };
    return pool[nr % pool.len];
}

/// A hairline running from one color into the other.
fn fade(a: Allocator, n: usize, from: Rgb, to: Rgb) Error![]const u8 {
    if (n == 1) return fmt(a, "{f}─", .{from});
    const span = @min(n, 28);
    var out: Buf = .empty;
    for (0..span) |i| try out.print(a, "{f}─", .{lerp(from, to, flt(i) / flt(@max(1, span - 1)))});
    if (n > span) try out.print(a, "{f}{s}", .{ to, try text.repeat(a, "─", n - span) });
    return out.items;
}

fn telemetry(a: Allocator, sys: ?*const sysinfo.Sys) Error![]const u8 {
    const now = sysinfo.localTime() orelse return "";
    const clock = try fmt(a, "{d:0>2}:{d:0>2}", .{ now.hour, now.minute });
    const release = if (sys) |s| s.kernel else "";
    const kernel = release[0 .. std.mem.indexOfScalar(u8, release, '-') orelse release.len];
    return if (kernel.len > 0) fmt(a, "ARCH {s} · {s}", .{ kernel, clock }) else clock;
}

/// How a cycle is called: 第7話, ΚΥΚΛΟΣ Η or CYCLE 07.
pub fn name(x: Ctx, nr: usize) Error![]const u8 {
    if (theme.kanji(x.k.theme)) return fmt(x.a, "第{d}話", .{nr});
    if (x.greek) return fmt(x.a, "ΚΥΚΛΟΣ {s}", .{try greekNumber(x.a, nr)});
    return fmt(x.a, "{s} {d:0>2}", .{ x.t("CYCLE", "ZYKLUS"), nr });
}

pub fn title(x: Ctx, card: Card, nr: usize, cmd: []const u8, sys: ?*const sysinfo.Sys, demo: bool) Error![]const u8 {
    const a = x.a;
    const c = x.k.tones;
    const kanji = theme.kanji(x.k.theme);
    const big = x.k.word(card.word);
    const ink = if (kanji) paper else c.ink;
    const cap: usize = @max(24, @min(74, x.cols -| 4));
    const label = try fmt(a, "{s} {d:0>2}", .{ if (kanji) "EPISODE" else x.t("CYCLE", "ZYKLUS"), nr });
    const tag = if (demo) " · DEMO" else "";
    var out: Buf = .empty;
    try out.print(a, nl ++ "  {f}▍" ++ reset ++ bold ++ "{f}{s}" ++ reset, .{ c.accent, ink, label });
    if (demo) try out.print(a, "{f}{s}" ++ reset, .{ c.faint, tag });
    try out.append(a, ' ');
    const used = label.len + text.count(tag) + 2;
    if (kanji) {
        try out.print(a, "{f}{s}", .{ card_gray, try text.repeat(a, "─", @max(8, @min(56, cap -| used))) });
    } else {
        const facts = try telemetry(a, sys);
        const n = text.count(facts);
        const room = cap >= used + n + 10;
        try out.appendSlice(a, try fade(a, if (room) cap - used - n - 1 else @max(6, cap -| used), shade(c.accent, 0.72), c.frame));
        if (room) try out.print(a, reset ++ " {s}", .{try x.hl(facts, c.faint, c.dim)});
    }
    try out.appendSlice(a, reset ++ nl);

    if (big.len > 0) {
        if (x.k.sheet) |s| {
            const rows = try lettering(a, s, kanji, nr, big);
            for (rows) |r| try out.print(a, "  {s}" ++ nl, .{r});
        } else if (kanji) {
            try out.print(a, "  " ++ bold ++ "{f}第{d}話　{s}" ++ reset ++ nl, .{ paper, nr, big });
        } else try out.print(a, "  " ++ bold ++ "{f}ΚΥΚΛΟΣ {s}  {s}" ++ reset ++ nl, .{ c.ink, try greekNumber(a, nr), big });
    }

    try out.print(a, "  " ++ bold ++ "{f}{s}" ++ reset, .{ c.accent, card.title.in(x.l) });
    if (card.names.len > 0) {
        const long = text.count(card.names) > @max(12, x.cols -| 30);
        const cut = if (long) text.offset(card.names, @max(10, x.cols -| 31)) else card.names.len;
        try out.print(a, "{f}: " ++ reset ++ "{f}{s}{s}" ++ reset, .{ if (kanji) card_gray else c.faint, ink, card.names[0..cut], if (long) "…" else "" });
    }
    try out.print(a, nl ++ "  \x1b[3m{f}{s}{s}{s}" ++ reset ++ nl, .{ if (kanji) paper else c.dim, x.t("“", "„"), subtitle(card.word, nr).in(x.l), x.t("”", "“") });
    const shown = try text.fit(a, cmd, @max(8, cap -| 10));
    const rule = try text.repeat(a, "─", @max(6, cap -| text.count(shown) -| 1));
    if (kanji) {
        try out.print(a, "  {f}{s}" ++ reset ++ " \x1b[2m{s}", .{ card_gray, rule, shown });
    } else try out.print(a, "  {f}{s}" ++ reset ++ " {f}{s}", .{ c.frame, rule, c.faint, shown });
    try out.appendSlice(a, reset ++ nl ++ nl);
    return out.items;
}

/// Number and name of the cycle in large letters, two rows high.
fn lettering(a: Allocator, s: *sprites.Sheet, kanji: bool, nr: usize, big: []const u8) Error![2][]const u8 {
    const Sprite = sprites.Sprite;
    var rows: [2]Buf = .{ .empty, .empty };
    const add = struct {
        fn f(al: Allocator, sheet: *sprites.Sheet, to: *[2]Buf, sprite: ?Sprite) Error!void {
            const pic = try sheet.block(al, sprite orelse return);
            for (to, pic) |*b, p| try b.appendSlice(al, p);
        }
    }.f;
    try add(a, s, &rows, if (kanji) .{ .title_kanji = 0 } else .{ .title_greek = 0 });
    if (!kanji) for (&rows) |*b| try b.append(a, ' ');
    const number = if (kanji) try fmt(a, "{d}", .{nr}) else try greekNumber(a, nr);
    var i: usize = 0;
    while (i < number.len) {
        const n = text.next(number[i..]).len;
        const ch = number[i..][0..n];
        try add(a, s, &rows, if (std.ascii.isDigit(ch[0])) .{ .title_digit = ch[0] - '0' } else if (Sprite.titleGreek(ch)) |k| .{ .title_greek = k } else null);
        i += n;
    }
    if (kanji) try add(a, s, &rows, .{ .title_kanji = 1 });
    for (&rows) |*b| try b.appendSlice(a, "  ");
    i = 0;
    if (!kanji) try add(a, s, &rows, if (Sprite.titleGreek(big)) |k| .{ .title_greek = k } else null) else while (i < big.len) {
        const g = text.next(big[i..]);
        try add(a, s, &rows, if (Sprite.titleKanji(g.cp)) |k| .{ .title_kanji = k } else null);
        i += g.len;
    }
    return .{ rows[0].items, rows[1].items };
}

// -- transition -----------------------------------------------------------------

/// Stands once before the first change to the system.
pub fn transition(x: Ctx) Error![]const u8 {
    const c = x.k.tones;
    const badge = try bars.badge(x.a, x.k);
    if (theme.kanji(x.k.theme)) return fmt(x.a, nl ++ "  {f}━━━━━━" ++ reset ++ " " ++ bold ++ "{f}{s}" ++ reset ++ "  {s}  " ++ bold ++ "{f}{s}" ++ reset ++ " {f}Installation" ++ reset ++ " {f}━━━━━━" ++ reset ++ nl ++ nl, .{
        card_gray, paper, x.t("END OF PART A", "A-TEIL ENDE"), badge, c.accent, x.t("PART B", "B-TEIL"), paper, card_gray,
    });
    return fmt(x.a, nl ++ "  {s}{f}╴" ++ reset ++ " {f}{s}" ++ reset ++ "  {s}  " ++ bold ++ "{f}{s}" ++ reset ++ " {f}╶{s}" ++ reset ++ nl ++ nl, .{
        try fade(x.a, 10, c.frame, shade(c.system, 0.85)), c.system,                  c.dim,    x.t("LEAD-IN", "VORLAUF"),                         badge,
        c.accent,                                          x.t("ENGAGE", "EINGRIFF"), c.accent, try fade(x.a, 10, shade(c.accent, 0.85), c.frame),
    });
}

// -- forecast -------------------------------------------------------------------

pub const Result = struct { code: u8, seconds: f64, run: *const stages.Run, pacnew: []const []const u8 };

fn duration(x: Ctx, sec: f64) Error![]const u8 {
    if (sec >= 60) return text.mmss(x.a, sec);
    const s = try std.fmt.allocPrint(x.a, "{d:.1} s", .{text.halfEven(@max(0.0, sec), 10)});
    if (x.l == .de) std.mem.replaceScalar(u8, s, '.', ',');
    return s;
}

pub fn forecast(x: Ctx, r: Result) Error![]const u8 {
    const a = x.a;
    const c = x.k.tones;
    const kanji = theme.kanji(x.k.theme);
    const ink = if (kanji) paper else c.ink;
    var out: Buf = .empty;
    const w = try classic.lettering(x, .PREVIEW, false, ink);
    try out.appendSlice(a, nl ++ "  ");
    if (w.len > 0) try out.print(a, "{s}{s}{s}  ", .{ if (x.k.sheet == null) bold else "", w, if (x.k.sheet == null) reset else "" });
    try out.print(a, bold ++ "{f}{s}" ++ reset ++ nl, .{ c.accent, if (kanji) x.t("NEXT TIME", "NÄCHSTES MAL") else x.t("FORECAST", "PROGNOSE") });

    const Row = struct {
        fn add(o: *Buf, al: Allocator, hue: Rgb, icon: []const u8, s: []const u8) Error!void {
            try o.print(al, "  {f}{s}" ++ reset ++ " {s}" ++ reset ++ nl, .{ hue, icon, s });
        }
    };
    const before = out.items.len;
    if (r.code != 0) try Row.add(&out, a, c.failure, "✖", try fmt(a, bold ++ "{f}{s} {d}{s}", .{
        c.failure,
        if (kanji) x.t("The episode ends unresolved (exit code", "Die Folge endet ohne Auflösung (Exit-Code") else x.t("Cycle aborted (exit code", "Zyklus abgebrochen (Exit-Code"),
        r.code,
        x.t("). The log above does not lie.", "). Das Protokoll oben lügt nicht."),
    }));
    var kernel: draw.List = .empty;
    var core: draw.List = .empty;
    var hypr: draw.List = .empty;
    for ([_]lines.Kind{ .upgrade, .install, .reinstall, .downgrade }) |k| for (r.run.ops.get(k).items) |n| {
        if (lines.isKernel(n)) try kernel.append(a, n);
        if (lines.isCore(n)) try core.append(a, n);
        if (lines.isHyprland(n)) try hypr.append(a, n);
    };
    const boot = if (kernel.items.len > 0) kernel.items else core.items;
    if (boot.len > 0) try Row.add(&out, a, c.signal, "⏻", try fmt(a, "{f}{s} {f}({f}{s}{f}): " ++ bold ++ "{f}{s}", .{
        c.ink,                   if (kernel.items.len > 0) x.t("New kernel", "Neuer Kernel") else x.t("Base system renewed", "Systembasis erneuert"),
        c.dim,                   lerp(c.ink, c.signal, 0.55),
        try draw.names(a, boot), c.dim,
        c.ink,                   x.t("reboot recommended.", "Neustart empfohlen."),
    }));
    if (hypr.items.len > 0) try Row.add(&out, a, c.system, "↪", try fmt(a, "{f}{s} {f}({f}{s}{f}): {f}{s}", .{
        c.ink,                         x.t("Hyprland stack updated", "Hyprland-Stack frisch"), c.dim, lerp(c.ink, c.system, 0.55),
        try draw.names(a, hypr.items), c.dim,                                                  c.dim, x.t("log in again when convenient.", "bei Gelegenheit neu anmelden."),
    }));
    if (r.pacnew.len > 0) {
        const one = r.pacnew.len == 1;
        try Row.add(&out, a, c.signal, "!", try fmt(a, "{s}{f}{s}: {f}{s}", .{
            try x.hl(try fmt(a, "{d} {s}", .{ r.pacnew.len, x.t(".pacnew file", ".pacnew-Datei") }), c.ink, c.signal),
            c.ink,
            if (one) x.t(" is waiting for you", " wartet auf dich") else x.t("s are waiting for you", "en warten auf dich"),
            c.val,
            try draw.names(a, r.pacnew),
        }));
    }
    var parts: draw.List = .empty;
    for (std.enums.values(lines.Kind)) |k| {
        const n = r.run.ops.get(k).items.len;
        if (n > 0) try parts.append(a, try fmt(a, "{d} {s}", .{ n, stages.Forge.label(x, k) }));
    }
    if (parts.items.len > 0) {
        try Row.add(&out, a, c.dim, "▸", try x.hl(try fmt(a, "{s}: {s} · {s} {s}.", .{
            x.t("Totals", "Bilanz"),
            try std.mem.join(a, " · ", parts.items),
            x.t("runtime", "Laufzeit"),
            try duration(x, r.seconds),
        }), c.dim, c.val));
    } else if (r.code == 0 and r.run.nothing) try Row.add(&out, a, c.ok, "✓", try x.hl(if (kanji)
        x.t("Silence. The system is already up to date.", "Stille. Das System ist bereits auf dem neuesten Stand.")
    else
        try fmt(a, "{s} ({s})", .{ x.t("Quiet sector. The system is up to date.", "Ruhiger Sektor. Das System ist auf dem neuesten Stand."), try duration(x, r.seconds) }), c.dim, c.val));
    if (out.items.len == before) try Row.add(&out, a, c.dim, "▸", try fmt(a, "{f}{s}", .{ c.dim, if (kanji)
        x.t("The next update. It always comes back.", "Das nächste Update. Es kommt immer wieder.")
    else
        x.t("The next cycle is sure to come.", "Der nächste Zyklus kommt bestimmt.") }));

    const end = x.k.word(.END);
    const edge = shade(c.accent, 0.55);
    const near = shade(c.accent, 0.65);
    if (end.len == 0) {
        try out.print(a, nl ++ "  {s}" ++ reset ++ nl, .{try fade(a, 36, edge, c.frame)});
    } else if (x.k.sheet) |s| {
        const pic = try s.block(a, if (kanji) .{ .title_kanji = sprites.Sprite.titleKanji('終').? } else .{ .title_greek = sprites.Sprite.titleGreek(end).? });
        try out.print(a, nl ++ "    {s}" ++ nl ++ "    {s}" ++ nl, .{ pic[0], pic[1] });
        if (!kanji) try out.print(a, "  {s}" ++ reset ++ nl, .{try fade(a, 36, edge, c.frame)});
    } else if (kanji) {
        try out.print(a, nl ++ "  {f}───" ++ reset ++ " " ++ bold ++ "{f}{s}" ++ reset ++ " {f}───" ++ reset ++ nl, .{ card_gray, paper, end, card_gray });
    } else try out.print(a, nl ++ "  {s} " ++ bold ++ "{f}{s}" ++ reset ++ " {s}" ++ reset ++ nl, .{ try fade(a, 12, c.frame, near), c.ink, end, try fade(a, 12, near, c.frame) });
    try out.appendSlice(a, nl);
    return out.items;
}

/// Last line of a demo without framing.
pub fn demoDone(x: Ctx) Error![]const u8 {
    const c = x.k.p;
    return fmt(x.a, bold ++ "{f}{s} [DONE]" ++ reset ++ " {f}{s}" ++ reset ++ nl ++ nl, .{
        c.accent, try bars.trophy(x.a, x.k), c.primary,
        x.t("Demo finished — no real packages were touched.", "Demo abgeschlossen — echte Pakete wurden nicht angefasst."),
    });
}

const testing = std.testing;

test greekNumber {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]usize{ 1, 24, 25, 1026, 10_000 }, [_][]const u8{ "Α", "Ω", "ΚΕ\u{2b9}", "\u{375}ΑΚϚ\u{2b9}", "10000" }) |n, s|
        try testing.expectEqualStrings(s, try greekNumber(arena.allocator(), n));
}

test cardFor {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try testing.expectEqual(null, try cardFor(a, &.{"-Qu"}));
    try testing.expectEqual(.UPGRADE, (try cardFor(a, &.{})).?.word);
    try testing.expectEqual(.SEARCH, (try cardFor(a, &.{"zig"})).?.word);
    const local = (try cardFor(a, &.{ "-U", "--noconfirm", "/x/y.zst", "b", "c", "d", "e" })).?;
    try testing.expectEqualStrings("Lokale Installation", local.title.de);
    try testing.expectEqualStrings("y.zst, b, c, d …", local.names);
}
