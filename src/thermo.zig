// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! The `thermoptik` theme: heat is the cloak. The old system stands there cold, the
//! downloads melt it until nothing can be made out, and every installed package
//! lets the new one set, from its feet to its top. The same picture from the first
//! moment to the last. Whatever is still pink at the end went wrong.

const std = @import("std");
const text = @import("text.zig");
const lines = @import("lines.zig");
const theme = @import("theme.zig");
const draw = @import("draw.zig");
const stages = @import("stages.zig");
const reel = @import("reel.zig");
const haze = @import("haze.zig");
const matrix = @import("matrix.zig");
const Ctx = draw.Ctx;
const List = draw.List;
const Rgb = text.Rgb;
const Error = text.Error;
const fmt = text.fmt;
const flt = text.flt;
const rgb = theme.rgb;
const reset = text.reset;
const span = reel.span;
const both = reel.both;

/// What the theme does on top of its picture.
pub const Fx = struct {
    /// The old system shows itself before a run.
    cold: bool = true,
    /// Kernels and major updates let the heat rise once more.
    flare: bool = true,
    /// At the end everything snaps into place.
    snap: bool = true,
    /// How hot the processor really is.
    sensor: bool = true,
};

const ink = rgb(214, 230, 238);
const dim = rgb(122, 150, 166);
const faint = rgb(74, 94, 108);
const look: reel.Look = .{ .hot = theme.haze_blue, .glow = theme.haze_pale, .done = theme.haze_blue, .ink = ink, .dim = dim, .faint = faint, .bar = &thaw };

fn thaw(x: Ctx, cells: usize, part: f64) Error![]const u8 {
    var b: text.Buf = .empty;
    try @import("bars.zig").embers(&b, x.a, cells, part, 0);
    return b.items;
}

/// What a stage remembers from one frame to the next.
pub const Clock = struct {
    at: ?f64 = null,
    t: f64 = 0,
    /// pacman counts in whole percent, heat does not.
    way: f64 = 0,
    wild: f64 = 0.35,
    flare: f64 = 0,
    /// Packages that have had their flare.
    seen: usize = 0,

    fn go(s: *Clock, now: f64) f64 {
        const dt = std.math.clamp(now - (s.at orelse now), 0, 0.25);
        s.at = now;
        s.t += dt;
        s.flare *= @exp(-dt * 2.6);
        return dt;
    }

    fn follow(s: *Clock, goal: f64, dt: f64) void {
        s.way = @max(s.way, s.way + (goal - s.way) * @min(1, dt * 6));
    }
};

fn picture(x: Ctx, rows: usize, out: *List, o: haze.Air, final: bool) Error!void {
    const c = try reel.canvas(x, rows, false); // coarse is what it is about
    haze.paint(c, o);
    try reel.develop(c, x, out, final);
}

/// One line in the middle, right below the feet.
fn caption(x: Ctx, s: []const u8, col: Rgb) Error![]const u8 {
    return fmt(x.a, "{s}{f}{s}" ++ reset, .{ try text.spaces(x.a, 3 + (span(x) -| text.width(s)) / 2), col, s });
}

/// How hot it really is in there, if there is a sensor and room to say so.
fn sensor(x: Ctx, run: *stages.Run, now: f64) Error![]const u8 {
    if (!x.k.fx.thermoptik.sensor) return "";
    const sys = run.sys orelse return "";
    const v = sys.warmth(now) orelse return "";
    return fmt(x.a, "{f}CPU {d:.0} °C  ", .{ text.lerp(theme.haze_blue, theme.haze_pink, (v - 45) / 45), v });
}

// -- before a run -------------------------------------------------------------------

pub const cold_seconds = 2.2;

pub fn coldFits(x: Ctx) bool {
    return (reel.pictureRows(x) orelse return false) + 4 <= x.rows;
}

/// It lights up, one gust goes through it, and it stands still.
pub fn opening(x: Ctx, t: f64) Error!List {
    var out: List = .empty;
    const v: f32 = @floatCast(t);
    try picture(x, reel.pictureRows(x) orelse return out, &out, .{ .t = v, .lit = @min(1, v / 0.5), .gusts = &.{(v - 0.6) / 0.9} }, false);
    try out.append(x.a, try caption(x, matrix.bare(x.k.kernel), text.lerp(.black, dim, t / 0.8)));
    return out;
}

// -- downloads ----------------------------------------------------------------------------

pub fn transfers(s: *stages.Download, x: Ctx, run: *stages.Run, now: f64, final: bool) Error!List {
    const a = x.a;
    const rows = reel.pictureRows(x) orelse return @import("classic.zig").transfers(s, x, now, final);
    const v = try s.view(a);
    try s.sample(if (final) now + 1 else now, v);
    run.peak = @max(run.peak, s.peak);
    if (final) return s.bill(x, now, x.k.tones.ok, x.k.tones.ink);
    const cur = if (s.samples.items.len > 0) s.samples.items[s.samples.items.len - 1] else 0;
    const clock = &s.haze;
    if (clock.at == null) clock.flare = 0.5; // it catches fire
    const dt = clock.go(now);
    clock.follow(flt(v.pct) / 100, dt);
    // a fast line shakes the air, a stalled one lets it hang
    const wild = if (s.peak > 0) 0.25 + 0.75 * text.clamp01(cur / s.peak) else 0.35;
    clock.wild += (wild - clock.wild) * @min(1, dt * 3);

    var out: List = .empty;
    try picture(x, rows, &out, .{ .t = @floatCast(clock.t), .melt = @floatCast(0.08 + 0.92 * clock.way), .wild = @floatCast(clock.wild), .flare = @floatCast(clock.flare) }, false);
    if (!s.got) {
        try out.append(a, try fmt(a, "   {f}{s}" ++ reset, .{ dim, x.t("Looking for a mirror …", "Verbindung zu den Spiegeln wird aufgebaut …") }));
        return out;
    }
    const all = if (v.pct > 0) v.xfer * 100 / flt(v.pct) else 0;
    const got = if (all > 0) try fmt(a, "{s} {s} {s}", .{ try x.size(v.xfer), x.t("of", "von"), try x.size(all) }) else try x.size(v.xfer);
    try out.append(a, try both(x, try fmt(a, "{f}{d} %  {f}{s}  {f}{s}", .{ ink, v.pct, dim, got, theme.haze_pink, try x.rate(cur) }), try fmt(a, "{s}{f}{d}/{d} {s} · {s}{s}{s}", .{
        try sensor(x, run, now), dim, v.done, v.all, text.plural(v.all, x.t("package", "Paket"), x.t("packages", "Pakete")), x.t("", "noch "), v.eta, x.t(" left", ""),
    })));
    // unfinished ones first, so that the list never stands still
    var room = @min(6, x.rows -| (rows + 6));
    const nw: usize = @min(34, span(x) -| 30);
    for ([_]bool{ false, true }) |ready| for (v.items) |d| {
        if ((d.pct >= 100) != ready or room == 0) continue;
        room -= 1;
        var bar: text.Buf = .empty;
        try @import("bars.zig").scorch(&bar, a, span(x) - nw - 19, flt(d.pct) / 100);
        try out.append(a, try fmt(a, "   {f}{s}  {f}{s}  {s} {f}{s}" ++ reset, .{
            if (ready) faint else ink, try text.fitPad(a, d.name, nw),
            faint,                     try text.padLeft(a, try x.size(d.xfer), 10),
            bar.items,                 if (ready) x.k.tones.ok else dim,
            if (ready) "  ✓" else try fmt(a, "{d:>3}", .{d.pct}),
        }));
    };
    return out;
}

// -- pacman's checks ------------------------------------------------------------------------

/// Nothing to be made out any more, and one line of light that looks for it.
pub fn lull(clock: *Clock, x: Ctx, now: f64, said: []const u8) Error!?List {
    const rows = reel.pictureRows(x) orelse return null;
    _ = clock.go(now);
    var out: List = .empty;
    const scan: f32 = @floatCast(@mod(clock.t / 1.5, 1) * 1.2 - 0.1);
    try picture(x, rows, &out, .{ .t = @floatCast(clock.t * 0.35), .melt = 1, .wild = 0.3, .lit = 0.7, .scan = scan }, false);
    try out.append(x.a, said);
    return out;
}

// -- packages and hooks -----------------------------------------------------------------------

pub const snap_seconds = 1.7;

/// How much of it has set. Half of it is how many are done, half how large they were.
fn settled(s: *const stages.Forge, run: *const stages.Run) f64 {
    if (s.complete()) return 1;
    var done: f64 = 0;
    var big: f64 = 0;
    var all: f64 = 0;
    var known = run.sizes.valueIterator();
    while (known.next()) |v| all += v.*;
    for (s.items.values()) |it| {
        const part = if (it.t1 != null) 1 else flt(it.pct) / 100 * 0.9;
        done += part;
        big += part * (run.sizes.get(it.name) orelse 0);
    }
    const count = done / flt(@max(1, s.n));
    return if (all > 0) 0.5 * count + 0.5 * @min(1, big / all) else count;
}

/// `bow`: seconds since everything was done. Null while something still works.
pub fn forge(s: *stages.Forge, x: Ctx, run: *stages.Run, now: f64, bow: ?f64) Error!List {
    const a = x.a;
    const fx = x.k.fx.thermoptik;
    const rows = reel.pictureRows(x) orelse 8;
    const n = @max(1, s.n);
    const clock = &s.haze;
    const dt = clock.go(now);
    const hooks: ?*stages.Hooks = if (s.after) |*k| k else null;
    const still = bow != null and bow.? > 100;
    const items = s.items.values();

    var done: usize = 0;
    var part: f64 = 0;
    var counts: std.EnumArray(lines.Kind, usize) = .initFill(0);
    for (items) |it| {
        if (it.t1 != null) {
            done += 1;
            counts.getPtr(it.kind).* += 1;
        } else part = flt(it.pct) / 100;
    }
    if (done < clock.seen) clock.seen = 0; // another transaction
    for (items[@min(clock.seen, items.len)..@min(done, items.len)]) |it| {
        if (fx.flare and it.kind != .remove and (lines.isKernel(it.name) or run.majors.contains(it.name))) clock.flare = 1;
    }
    clock.seen = done;
    const torn = bow != null and done < n;
    const wounded = if (hooks) |k| k.failed > 0 else false;

    // the top stays hot until the last hook is through
    const top = 0.68;
    if (bow == null) clock.follow(if (hooks) |k| top + (1 - top) * 0.9 * k.part(now) else top * settled(s, run), dt);
    var air: haze.Air = .{ .t = @floatCast(clock.t), .melt = 1, .cool = @floatCast(clock.way), .wild = 0.8, .flare = @floatCast(clock.flare) };
    var gusts: List32 = .empty;
    if (hooks) |k| for (k.hooks.items) |h| {
        const at = (now - (h.t1 orelse continue)) / 0.7;
        if (at < 1.4) try gusts.append(a, @floatCast(at));
    };
    air.gusts = gusts.items;
    if (bow) |t| {
        const end: f64 = if (wounded) 0.9 else 1;
        if (still) {
            air = .{ .t = 2.4, .melt = 1, .cool = @floatCast(if (torn) @max(clock.way, top * settled(s, run)) else end) };
        } else {
            air.cool = @floatCast(clock.way + (end - clock.way) * text.clamp01(t / 0.45));
            air.flare = 0;
            air.gusts = &.{};
            if (t > 0.6) air.gleam = @floatCast((t - 0.6) / 0.8 * 1.3 - 0.15);
        }
    }

    var out: List = .empty;
    try picture(x, rows, &out, air, still);
    const word = text.plural(n, x.t("package", "Paket"), x.t("packages", "Pakete"));
    if (bow != null) {
        if (!torn) try out.append(a, try caption(x, try journey(x, s, run), ink));
        try out.append(a, try reel.verdict(s, x, .{ .look = look, .done = done, .n = n, .torn = torn, .counts = &counts, .now = now, .what = "" }));
        return out;
    }
    const room = std.math.clamp(x.rows -| (rows + 6), 1, 5);
    const warm = try sensor(x, run, now);
    const wide = @min(40, span(x) / 2);
    if (hooks) |k| {
        const all = k.hooks.items;
        var over: usize = 0;
        for (all) |h| over += @intFromBool(h.t1 != null);
        try out.append(a, try both(x, try thaw(x, wide, k.part(now)), try fmt(a, "{s}{f}✓ {f}{d} {s} · {d}/{d} Hooks", .{ warm, x.k.tones.ok, dim, done, word, over, @max(k.n, all.len) })));
        for (0..room) |i| try out.append(a, if (i < all.len) try reel.hookLine(x, look, &all[all.len - 1 - i], now, i) else "");
        return out;
    }
    if (s.n == 0) return out;
    try out.append(a, try both(x, try thaw(x, wide, @min(1, (flt(done) + part) / flt(n))), try fmt(a, "{s}{f}{d}/{d} {s}", .{ warm, dim, @max(1, s.cur), n, word })));
    for (0..room) |i| try out.append(a, if (i < items.len) try reel.packageLine(x, look, run, items[items.len - 1 - i], i) else "");
    return out;
}

const List32 = std.ArrayList(f32);

/// From where to where: the kernel if there is a new one, else how much has changed.
fn journey(x: Ctx, s: *const stages.Forge, run: *const stages.Run) Error![]const u8 {
    for (s.items.values()) |it| {
        if (it.kind == .remove or !lines.isKernel(it.name)) continue;
        const v = run.versions.get(it.name) orelse continue;
        const old = matrix.bare(v[0]);
        const new = matrix.bare(v[1]);
        if (new.len == 0) continue;
        return if (old.len == 0 or std.mem.eql(u8, old, new)) new else fmt(x.a, "{s}  →  {s}", .{ old, new });
    }
    const n = s.items.count();
    return fmt(x.a, "{d} {s}", .{ n, text.plural(n, x.t("package", "Paket"), x.t("packages", "Pakete")) });
}
