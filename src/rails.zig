// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! The `railgun` theme: a fire control computer of 1984. Downloads charge a bank of
//! capacitors, every package is a shot whose flight is computed and drawn into a
//! firing table, and every hook a range ring. No film: what stands there at the end
//! is the drawing of this one run.

const std = @import("std");
const text = @import("text.zig");
const lines = @import("lines.zig");
const theme = @import("theme.zig");
const draw = @import("draw.zig");
const stages = @import("stages.zig");
const reel = @import("reel.zig");
const range = @import("range.zig");
const Table = range.Table;
const Shot = range.Shot;
const Canvas = @import("light.zig").Canvas;
const Ctx = draw.Ctx;
const List = draw.List;
const Rgb = text.Rgb;
const Error = text.Error;
const fmt = text.fmt;
const flt = text.flt;
const rgb = theme.rgb;
const reset = text.reset;
const bold = "\x1b[1m";
const span = reel.span;
const both = reel.both;

/// What the theme does on top of its picture. The first is there from the start.
pub const Fx = struct {
    /// Every hook draws a range ring.
    rings: bool = true,
    /// At the end everything is fired once more, and comes down at once.
    mrsi: bool = false,
    mach: bool = false,
};

const ink = rgb(246, 226, 188);
const dim = rgb(178, 146, 94);
const faint = rgb(112, 90, 56);
pub const look: reel.Look = .{ .hot = theme.rail_amber, .glow = theme.rail_glow, .done = theme.rail_amber, .ink = ink, .dim = dim, .faint = faint, .bar = &flight };

/// The same line the bars are made of.
fn flight(x: Ctx, cells: usize, part: f64) Error![]const u8 {
    var b: text.Buf = .empty;
    try @import("bars.zig").parabola(&b, x.a, cells, part);
    return b.items;
}

/// Seconds a shot is on its way here. In truth it is five minutes.
const airborne = 1.1;

/// What a stage remembers from one frame to the next.
pub const Clock = struct {
    at: ?f64 = null,
    t: f64 = 0,
    /// pacman counts in whole percent, a beam does not.
    way: f64 = 0,
    fire: f64 = 0,

    fn go(s: *Clock, now: f64) f64 {
        const dt = std.math.clamp(now - (s.at orelse now), 0, 0.25);
        s.at = now;
        s.t += dt;
        return dt;
    }
};

// -- picture and panel ----------------------------------------------------------------

const Frame = struct { c: Canvas, panel: usize };
const panel_width = 24;

/// Both axes of the table have the same scale, so its size follows from the window.
fn frame(x: Ctx, rows: usize, sharp: bool) Error!Frame {
    // outside kitty everything is made of dots: blocks are too coarse for a line this thin
    const cell = if (x.px) |px| px.cell else Canvas.dotted;
    const tall = Canvas.aspect(cell);
    const panel: usize = if (span(x) >= 86) panel_width else 0;
    const room = span(x) - if (panel > 0) panel + 3 else 0;
    const cols = @min(room, text.idx(@ceil(range.Map.width(flt32(rows) * tall))));
    const high = std.math.clamp(text.idx(@ceil(range.Map.height(flt32(cols)) / tall)), @min(rows, 8), rows);
    return .{ .c = try .init(x.a, cols, high, cell, sharp), .panel = if (panel > 0) span(x) - cols - 3 else 0 };
}

fn flt32(v: usize) f32 {
    return @floatFromInt(v);
}

fn develop(f: Frame, x: Ctx, out: *List, side: []const []const u8, final: bool) Error!void {
    const c = f.c;
    const list = if (x.px) |px| try px.film(x.a, .{ .w = c.w, .h = c.h, .px = try c.rgba() }, c.cols, c.rows, final) else try c.braille();
    for (list, 0..) |l, i| try out.append(x.a, try std.mem.concat(x.a, u8, &.{ "   ", l, reset, if (i < side.len and side[i].len > 0) "   " else "", if (i < side.len) side[i] else "", reset }));
}

/// The panel is real text. What finds no room is left out, from the end.
const Panel = struct {
    x: Ctx,
    w: usize,
    parts: [4]List = @splat(.empty),
    n: usize = 0,

    fn add(p: *Panel, line: []const u8) Error!void {
        try p.parts[p.n].append(p.x.a, line);
    }

    fn head(p: *Panel, s: []const u8, col: Rgb) Error!void {
        if (p.w > 0) try p.add(try fmt(p.x.a, bold ++ "{f}{s}" ++ reset, .{ col, try text.fit(p.x.a, s, p.w) }));
    }

    fn row(p: *Panel, label: []const u8, value: []const u8) Error!void {
        const used = text.width(label) + text.width(value) + 2;
        if (p.w < used) return;
        try p.add(try fmt(p.x.a, "{f}{s} {f}{s} {f}{s}" ++ reset, .{ dim, label, text.shade(faint, 0.55), try text.repeat(p.x.a, "·", p.w - used), theme.rail_glow, value }));
    }

    fn gap(p: *Panel) void {
        p.n = @min(p.parts.len - 1, p.n + 1);
    }

    fn done(p: *Panel, name: []const u8, high: usize) Error![]const []const u8 {
        var out: List = .empty;
        if (p.w == 0) return out.items;
        const a = p.x.a;
        var all: usize = 0;
        for (p.parts) |s| all += s.items.len;
        const air = all + p.n <= high;
        if (all + p.n + 2 <= high) {
            try out.append(a, try fmt(a, "{f}{s} {f}{s}" ++ reset, .{ faint, name, text.shade(faint, 0.55), try text.repeat(a, "─", p.w -| (text.width(name) + 1)) }));
            try out.append(a, "");
        }
        for (p.parts[0 .. p.n + 1], 0..) |s, i| {
            if (i > 0 and air) try out.append(a, "");
            for (s.items) |l| if (out.items.len < high) try out.append(a, l);
        }
        return out.items;
    }
};

fn title(x: Ctx) []const u8 {
    return x.t("FIRE CONTROL", "FEUERLEITUNG");
}

fn num(x: Ctx, comptime spec: []const u8, v: f64, unit: []const u8) Error![]const u8 {
    const s = try std.fmt.allocPrint(x.a, spec, .{v});
    if (x.l == .de) std.mem.replaceScalar(u8, s, '.', ',');
    return if (unit.len == 0) s else fmt(x.a, "{s} {s}", .{ s, unit });
}

/// Words at their place below the picture. `at` in cells of it.
fn axis(x: Ctx, marks: []const struct { at: f64, s: []const u8 }) Error![]const u8 {
    var b: text.Buf = .empty;
    var col: usize = 0;
    for (marks) |m| {
        const from = @max(col, text.idx(@max(0, m.at + 3)) -| text.width(m.s) / 2);
        if (from + text.width(m.s) >= x.cols) break;
        try b.appendSlice(x.a, try text.spaces(x.a, from - col));
        try b.appendSlice(x.a, m.s);
        col = from + text.width(m.s);
    }
    return fmt(x.a, "{f}{s}" ++ reset, .{ faint, b.items });
}

// -- downloads ----------------------------------------------------------------------------

pub fn transfers(s: *stages.Download, x: Ctx, run: *stages.Run, now: f64, final: bool) Error!List {
    const a = x.a;
    const rows = reel.pictureRows(x) orelse return @import("classic.zig").transfers(s, x, now, final);
    const v = try s.view(a);
    try s.sample(if (final) now + 1 else now, v);
    try s.mark(v.pct);
    run.peak = @max(run.peak, s.peak);
    if (final) return s.bill(x, now, x.k.tones.ok, x.k.tones.ink);
    const cur = if (s.samples.items.len > 0) s.samples.items[s.samples.items.len - 1] else 0;
    const clock = &s.shot;
    const dt = clock.go(now);
    const goal = flt(v.pct) / 100;
    clock.way = if (goal < clock.way) goal else clock.way + (goal - clock.way) * @min(1, dt * 7);
    if (v.pct >= 100) clock.fire += dt;

    const f = try frame(x, rows, true);
    const curve = try a.alloc(f32, f.c.cols * 2);
    for (curve, try s.terrain(a, 100, curve.len)) |*to, speed| to.* = @floatCast(if (s.peak > 0) @min(1, speed / s.peak) else 0);
    const caps = try a.alloc(f32, std.math.clamp(v.items.len, 1, range.max_caps));
    @memset(caps, 0);
    for (caps, 0..) |*to, i| {
        const some = v.items[i * v.items.len / caps.len .. (i + 1) * v.items.len / caps.len];
        for (some) |d| to.* += @floatCast(flt(d.pct) / 100 / flt(some.len));
    }
    range.bank(f.c, .{ .t = @floatCast(clock.t), .caps = caps, .trace = curve, .head = @floatCast(clock.way), .idle = !s.got, .fire = @floatCast(clock.fire) });

    const all = if (v.pct > 0) v.xfer * 100 / flt(v.pct) else 0;
    var p: Panel = .{ .x = x, .w = f.panel };
    try p.head(if (s.got) x.t("CHARGING", "LADEN") else x.t("STAND BY", "BEREITSCHAFT"), theme.rail_amber);
    try p.row(x.t("CHARGE", "LADUNG"), try fmt(a, "{d} %", .{v.pct}));
    try p.row(x.t("LOADED", "GELADEN"), try x.size(v.xfer));
    if (all > 0) try p.row(x.t("TOTAL", "GESAMT"), try x.size(all));
    p.gap();
    try p.row(x.t("RATE", "RATE"), try x.rate(cur));
    try p.row(x.t("PEAK", "SPITZE"), try x.rate(s.peak));
    try p.row(x.t("LEFT", "REST"), v.eta);
    p.gap();
    try p.row(x.t("PACKAGES", "PAKETE"), try fmt(a, "{d}/{d}", .{ v.done, v.all }));
    try p.row(x.t("BANKS", "ZELLEN"), try fmt(a, "{d}", .{caps.len}));

    var out: List = .empty;
    try develop(f, x, &out, try p.done(title(x), f.c.rows), false);
    const wide = flt(f.c.cols) - 2.4;
    try out.append(a, try axis(x, &.{ .{ .at = 1.2, .s = "0" }, .{ .at = 1.2 + wide * 0.25, .s = "25" }, .{ .at = 1.2 + wide * 0.5, .s = "50" }, .{ .at = 1.2 + wide * 0.75, .s = "75" }, .{ .at = wide - 1, .s = "100 %" } }));
    if (!s.got) {
        try out.append(a, try fmt(a, "   {f}{s}" ++ reset, .{ dim, x.t("Looking for a mirror …", "Verbindung zu den Spiegeln wird aufgebaut …") }));
        return out;
    }
    if (f.panel == 0) {
        const got = if (all > 0) try fmt(a, "{s} {s} {s}", .{ try x.size(v.xfer), x.t("of", "von"), try x.size(all) }) else try x.size(v.xfer);
        try out.append(a, try both(x, try fmt(a, "{f}{d} %  {f}{s}  {f}{s}", .{ ink, v.pct, dim, got, theme.rail_glow, try x.rate(cur) }), try fmt(a, "{f}{d}/{d} {s} · {s}{s}{s}", .{
            dim, v.done, v.all, text.plural(v.all, x.t("package", "Paket"), x.t("packages", "Pakete")), x.t("", "noch "), v.eta, x.t(" left", ""),
        })));
    }
    // unfinished ones first, so that the list never stands still
    var room = @min(6, x.rows -| (f.c.rows + 6));
    const nw: usize = @min(34, span(x) -| 30);
    for ([_]bool{ false, true }) |ready| for (v.items) |d| {
        if ((d.pct >= 100) != ready or room == 0) continue;
        room -= 1;
        try out.append(a, try fmt(a, "   {f}{s}  {f}{s}  {s} {f}{s}" ++ reset, .{
            if (ready) faint else ink,                          try text.fitPad(a, d.name, nw),
            faint,                                              try text.padLeft(a, try x.size(d.xfer), 10),
            try flight(x, span(x) - nw - 19, flt(d.pct) / 100), if (ready) x.k.tones.ok else dim,
            if (ready) "  ✓" else try fmt(a, "{d:>3}", .{d.pct}),
        }));
    };
    return out;
}

// -- packages and hooks -----------------------------------------------------------------------

fn tableOf(run: *stages.Run) Error!*Table {
    return run.table orelse {
        const t = try run.keep.create(Table);
        t.* = .{};
        run.table = t;
        return t;
    };
}

/// Where it goes depends on the package and its versions, so the next upgrade is another table.
fn aimed(run: *stages.Run, it: stages.Forge.Item) Shot {
    var h: std.hash.Wyhash = .init(1984);
    const v = run.versions.get(it.name) orelse .{ "", "" };
    for ([_][]const u8{ it.name, v[0], v[1] }) |part| {
        h.update(part);
        h.update("\x00");
    }
    return .aim(run.sizes.get(it.name) orelse 0, it.kind != .remove and run.majors.contains(it.name), it.kind == .remove, h.final());
}

/// Seconds until the last shot is down, or everything has been fired once more.
pub fn finale(x: Ctx, s: *const stages.Forge, run: *const stages.Run) f64 {
    if (x.k.fx.railgun.mrsi) return range.salvo_seconds + 1.4;
    const shots = if (run.table) |t| t.shots.items else &.{};
    var least: f64 = if (shots.len < s.items.count()) -0.2 else 1;
    for (shots) |shot| least = @min(least, shot.flown);
    return if (least >= 1) 0 else (1 - least) * airborne + 0.7;
}

/// `bow`: seconds since everything was done. Null while something still works.
pub fn forge(s: *stages.Forge, x: Ctx, run: *stages.Run, now: f64, bow: ?f64) Error!List {
    const a = x.a;
    const fx = x.k.fx.railgun;
    const rows = reel.pictureRows(x) orelse 8;
    const n = @max(1, s.n);
    const clock = &s.shot;
    const dt: f32 = @floatCast(clock.go(now));
    const hooks: ?*stages.Hooks = if (s.after) |*k| k else null;
    const still = bow != null and bow.? > 100;
    const table = try tableOf(run);
    const items = s.items.values();
    if (table.shots.items.len > items.len) table.shots.clearRetainingCapacity(); // another transaction
    for (items[table.shots.items.len..]) |it| try table.add(run.keep, aimed(run, it));

    var done: usize = 0;
    var part: f64 = 0;
    var counts: std.EnumArray(lines.Kind, usize) = .initFill(0);
    for (items, table.shots.items) |it, *shot| {
        var goal: f32 = 1;
        if (it.t1 != null) {
            done += 1;
            counts.getPtr(it.kind).* += 1;
        } else {
            part = flt(it.pct) / 100;
            goal = @floatCast(part * 0.92);
        }
        if (still) {
            shot.torn = goal < 1;
            shot.flown = if (shot.torn) std.math.clamp(goal, 0.3, 0.85) else 1;
            shot.heat = 0;
            shot.hit = 99;
            continue;
        }
        const step = dt / airborne;
        if (shot.flown >= 1) shot.hit += dt;
        // pacman often says 0 and 100 in one breath, the shot takes its time all the same
        const next = if (shot.flown < 0) @min(0, shot.flown + step) else @max(shot.flown, @min(goal, shot.flown + step));
        if (next >= 1 and shot.flown < 1) shot.hit = 0;
        shot.heat = if (next != shot.flown or next < 1) 1 else @max(0, shot.heat - dt / 2.4);
        shot.flown = next;
    }
    const torn = bow != null and done < n;
    const shots = table.shots.items;
    const last: ?*const Shot = if (shots.len > 0) &shots[shots.len - 1] else null;
    if (last) |l| table.barrel = if (still) l.angle else table.barrel + (l.angle - table.barrel) * @min(1, dt * 11);

    const rings: []range.Ring = if (hooks != null and fx.rings) try a.alloc(range.Ring, @min(48, @max(1, hooks.?.n, hooks.?.hooks.items.len))) else &.{};
    for (rings, 0..) |*to, i| {
        const list = hooks.?.hooks.items;
        to.* = .{};
        if (i >= list.len) continue;
        const h = list[i];
        const el = now - h.t0;
        // nobody knows how long: half of it, again and again
        const way = if (h.usual) |u| @min(0.97, el / @max(0.1, u)) else 1 - @exp(-el * 1.6);
        to.* = .{ .state = if (h.failed) .failed else if (h.t1 == null and !still) .busy else .done, .part = @floatCast(way) };
    }

    const f = try frame(x, rows, true);
    const salvo: ?f64 = if (bow != null and !still and !torn and fx.mrsi) bow else null;
    range.diagram(f.c, .{ .table = table, .rings = rings, .final = still, .salvo = if (salvo) |t| @floatCast(t) else null, .mach = fx.mach });

    var p: Panel = .{ .x = x, .w = f.panel };
    const cur: ?stages.Forge.Item = if (items.len > 0) items[items.len - 1] else null;
    if (bow == null and hooks == null) {
        if (cur) |it| try target(&p, s, run, table, it, n);
    } else try results(&p, s, run, table, items, now, .{ .done = done, .n = n, .torn = torn, .salvo = salvo });

    var out: List = .empty;
    try develop(f, x, &out, try p.done(title(x), f.c.rows), still);
    const m: range.Map = .of(f.c.uw, f.c.uh);
    const wide_labels = f.c.cols >= 52;
    try out.append(a, try axis(x, &.{
        .{ .at = range.Map.left + range.posOf(10 * 1024) * m.s, .s = if (wide_labels) "10 KiB" else "10K" },
        .{ .at = range.Map.left + range.posOf(100 * 1024) * m.s, .s = if (wide_labels) "100 KiB" else "100K" },
        .{ .at = range.Map.left + range.posOf(1024 * 1024) * m.s, .s = if (wide_labels) "1 MiB" else "1M" },
        .{ .at = range.Map.left + range.posOf(10 * 1024 * 1024) * m.s, .s = if (wide_labels) "10 MiB" else "10M" },
        .{ .at = range.Map.left + range.posOf(100 * 1024 * 1024) * m.s, .s = if (wide_labels) "100 MiB" else "100M" },
    }));
    const word = text.plural(n, x.t("package", "Paket"), x.t("packages", "Pakete"));
    if (bow != null) {
        const what = if (torn) "" else (try @import("matrix.zig").headline(s, x, run))[1];
        try out.append(a, try reel.verdict(s, x, .{ .look = look, .done = done, .n = n, .torn = torn, .counts = &counts, .now = now, .what = what }));
        return out;
    }
    const room = std.math.clamp(x.rows -| (f.c.rows + 6), 1, 5);
    if (hooks) |k| {
        const all = k.hooks.items;
        var over: usize = 0;
        for (all) |h| over += @intFromBool(h.t1 != null);
        try out.append(a, try both(x, try flight(x, @min(40, span(x) / 2), k.part(now)), try fmt(a, "{f}✓ {f}{d} {s} · {d}/{d} Hooks", .{ x.k.tones.ok, dim, done, word, over, @max(k.n, all.len) })));
        for (0..room) |i| try out.append(a, if (i < all.len) try reel.hookLine(x, look, &all[all.len - 1 - i], now, i) else "");
        return out;
    }
    if (s.n == 0) return out;
    const note = if (f.panel == 0 and last != null and last.?.bytes > 0) try fmt(a, "{f}{s}", .{ dim, try x.size(last.?.bytes) }) else "";
    const right = try fmt(a, "{s}  {f}{d}/{d} {s}", .{ note, dim, @max(1, s.cur), n, word });
    try out.append(a, try both(x, try flight(x, @min(40, span(x) / 2), @min(1, (flt(done) + part) / flt(n))), right));
    for (0..room) |i| try out.append(a, if (i < items.len) try reel.packageLine(x, look, run, items[items.len - 1 - i], i) else "");
    return out;
}

fn kindWord(x: Ctx, it: stages.Forge.Item, major: bool) []const u8 {
    if (major) return x.t("MAJOR", "SPRUNG");
    return switch (it.kind) {
        .upgrade => x.t("UPGRADE", "UPDATE"),
        .install => x.t("INSTALL", "NEU"),
        .remove => x.t("REMOVE", "ENTFERNT"),
        .downgrade => x.t("DOWNGR.", "DOWNGR."),
        .reinstall => x.t("REINST.", "NEUINST."),
    };
}

/// Real package telemetry on the right panel while it is being processed.
fn target(p: *Panel, s: *const stages.Forge, run: *const stages.Run, table: *const Table, it: stages.Forge.Item, n: usize) Error!void {
    const x = p.x;
    const nr = table.shots.items.len - 1;
    const shot = table.shots.items[nr];
    var total: f64 = 0;
    for (table.shots.items) |sh| total += sh.bytes;
    try p.head(it.name, if (shot.major) x.k.p.pink else theme.rail_amber);
    try p.row(x.t("SHOT", "SCHUSS"), try fmt(x.a, "{d}/{d}", .{ @max(1, s.cur), n }));
    try p.row(x.t("TYPE", "TYP"), kindWord(x, it, shot.major));
    try p.row(x.t("SIZE", "GRÖSSE"), if (shot.bytes > 0) try x.size(shot.bytes) else "—");
    if (run.versions.get(it.name)) |ver| {
        p.gap();
        const cap = @max(6, p.w -| 7);
        if (ver[0].len > 0) try p.row(x.t("OLD", "ALT"), try text.fit(x.a, ver[0], cap));
        if (ver[1].len > 0) try p.row(x.t("NEW", "NEU"), try text.fit(x.a, ver[1], cap));
    }
    p.gap();
    try p.row(x.t("STATE", "STAND"), if (it.t1 != null) "✓" else try fmt(x.a, "{d} %", .{it.pct}));
    if (total > 0) try p.row(x.t("TOTAL", "GESAMT"), try x.size(total));
}

const Outcome = struct { done: usize, n: usize, torn: bool, salvo: ?f64 };

fn results(p: *Panel, s: *const stages.Forge, run: *const stages.Run, table: *const Table, items: []const stages.Forge.Item, now: f64, o: Outcome) Error!void {
    const x = p.x;
    var total: f64 = 0;
    var majors: usize = 0;
    var big_bytes: f64 = 0;
    var big_name: []const u8 = "";
    for (table.shots.items, 0..) |shot, i| {
        total += shot.bytes;
        if (shot.major) majors += 1;
        if (shot.bytes > big_bytes and i < items.len) {
            big_bytes = shot.bytes;
            big_name = items[i].name;
        }
    }
    if (o.salvo) |t| {
        const left = @max(0, range.salvo_seconds - t);
        try p.head(try fmt(x.a, "MRSI  T-{d:.1} s", .{left}), theme.rail_glow);
    } else try p.head(if (o.torn) x.t("CEASE FIRE", "FEUER EINGESTELLT") else x.t("EVALUATION", "AUSWERTUNG"), if (o.torn) x.k.p.pink else theme.rail_amber);
    try p.row(x.t("PACKAGES", "PAKETE"), try fmt(x.a, "{d}/{d}", .{ o.done, o.n }));
    if (majors > 0) try p.row(x.t("MAJOR", "SPRÜNGE"), try fmt(x.a, "{d}", .{majors}));
    if (s.after) |k| try p.row(x.t("HOOKS", "HOOKS"), try fmt(x.a, "{d}/{d}", .{ finished(k), @max(k.n, k.hooks.items.len) }));
    if (total > 0 or big_name.len > 0) {
        p.gap();
        if (total > 0) try p.row(x.t("TOTAL", "GESAMT"), try x.size(total));
        if (big_name.len > 0) {
            try p.row(x.t("LARGEST", "GRÖSSTES"), try text.fit(x.a, big_name, @max(6, p.w -| 10)));
            try p.row(x.t("SIZE", "GRÖSSE"), try x.size(big_bytes));
        }
    }
    p.gap();
    const dur = @max(0.0, now - s.t0);
    try p.row(x.t("TIME", "DAUER"), try num(x, "{d:.1}", dur, "s"));
    if (run.peak > 0) try p.row(x.t("PEAK", "SPITZE"), try x.rate(run.peak));
}

fn finished(k: stages.Hooks) usize {
    var out: usize = 0;
    for (k.hooks.items) |h| out += @intFromBool(h.t1 != null);
    return out;
}
