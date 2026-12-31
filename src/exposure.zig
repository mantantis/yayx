// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! The picture of `nachleuchten`: a whole run on one film, time from left to right.
//! Whatever takes time is an arc of light, as wide as it took and the higher the
//! longer, so what the time went into is what the eye finds first. Waiting for an
//! answer is not work and leaves nothing on the film.

const std = @import("std");
const Allocator = std.mem.Allocator;
const text = @import("text.zig");
const light = @import("light.zig");
const Canvas = light.Canvas;
const V = light.V;
const P = light.P;
const splat = light.splat;
const mix = light.mix;
const flt = text.flt;

pub const Kind = enum { load, check, package, hook, build };

pub const Event = struct {
    kind: Kind,
    name: []const u8,
    from: f64,
    /// Null while it works.
    to: ?f64 = null,
    /// Seconds it takes on other days.
    usual: ?f64 = null,
    /// How far a download is, 0 to 1, and how large.
    part: f64 = 0,
    bytes: f64 = 0,
    failed: bool = false,
    /// Seconds its arc is wide right now: an estimate until it has landed.
    wide: f64 = 0,
};

/// Everything that happened, in the order it began.
pub const Film = struct {
    const most = 20_000;
    /// A longer pause than this was somebody else's.
    const breath = 0.3;

    events: std.ArrayList(Event) = .empty,
    /// The one thing pacman does right now. Downloads run side by side and are not in here.
    open: ?usize = null,
    at: ?f64 = null,
    /// Seconds from edge to edge, and the longest arc. Both follow slowly.
    scale: f64 = 0,
    tall: f64 = 0,

    pub fn begin(m: *Film, keep: Allocator, e: Event) Allocator.Error!void {
        m.rest(e.from);
        if (m.events.items.len >= most) return;
        m.open = m.events.items.len;
        var own = e;
        own.name = try keep.dupe(u8, e.name);
        try m.events.append(keep, own);
    }

    /// pacman is done with it, or has to wait.
    pub fn rest(m: *Film, now: f64) void {
        const e = &m.events.items[m.open orelse return];
        m.open = null;
        e.to = @max(e.from, now);
    }

    pub fn fail(m: *Film) void {
        if (m.open) |i| m.events.items[i].failed = true;
    }

    pub fn doing(m: *const Film, kind: Kind, name: []const u8) bool {
        const e = m.events.items[m.open orelse return false];
        return e.kind == kind and std.mem.eql(u8, e.name, name);
    }

    /// How a download is. `first`: where those of this transaction begin.
    pub fn load(m: *Film, keep: Allocator, first: usize, name: []const u8, part: f64, bytes: f64, now: f64) Allocator.Error!void {
        const from = @min(first, m.events.items.len);
        const e = for (m.events.items[from..]) |*e| {
            if (e.kind == .load and std.mem.eql(u8, e.name, name)) break e;
        } else new: {
            if (m.events.items.len >= most) return;
            try m.events.append(keep, .{ .kind = .load, .name = try keep.dupe(u8, name), .from = now });
            break :new &m.events.items[m.events.items.len - 1];
        };
        if (e.to != null) return;
        e.part = part;
        e.bytes = bytes;
        if (part >= 1) e.to = now;
    }

    /// No download goes on without the others.
    pub fn loaded(m: *Film, now: f64) void {
        for (m.events.items) |*e| if (e.kind == .load and e.to == null) {
            e.to = now;
            e.failed = e.part < 1;
        };
    }

    // -- where it all lies ----------------------------------------------------

    /// Seconds on the film. `b` is where its light is now, or where it came down.
    pub const Spot = struct { e: *Event, a: f64, b: f64 };

    pub const Layout = struct {
        spots: []Spot,
        total: f64 = 0,
        /// Side by side counts once.
        sums: std.EnumArray(Kind, f64) = .initFill(0),
    };

    pub fn layout(m: *Film, a: Allocator, now: f64) Allocator.Error!Layout {
        var out: Layout = .{ .spots = try a.alloc(Spot, m.events.items.len) };
        var off: f64 = if (m.events.items.len > 0) m.events.items[0].from else 0;
        var edges: std.EnumArray(Kind, f64) = .initFill(0);
        for (m.events.items, out.spots) |*e, *s| {
            const gap = e.from - off - out.total;
            if (gap > breath) off += gap - breath;
            const from = e.from - off;
            const to = @max(from, (e.to orelse now) - off);
            s.* = .{ .e = e, .a = from, .b = to };
            out.sums.getPtr(e.kind).* += @max(0, to - @max(from, edges.get(e.kind)));
            edges.set(e.kind, @max(to, edges.get(e.kind)));
            out.total = @max(out.total, to);
        }
        return out;
    }

    /// Lets arcs, axis and height follow what is known by now. `over`: nothing works any
    /// more, `still`: and nothing moves either.
    pub fn follow(m: *Film, l: Layout, now: f64, over: bool, still: bool) void {
        const dt = std.math.clamp(now - (m.at orelse now), 0, 0.25);
        m.at = now;
        var end: f64 = l.total;
        var tall: f64 = 0.1;
        for (l.spots) |s| {
            const e = s.e;
            const d = s.b - s.a;
            const goal = if (e.to != null) d else if (e.usual) |u| @max(u, d / 0.94) else if (e.part >= 0.03) d / @min(0.98, e.part) else @max(0.8, d * 1.7);
            e.wide = if (still or e.wide == 0) goal else @max(d, e.wide + (goal - e.wide) * @min(1, dt * 7));
            end = @max(end, s.a + e.wide);
            if (e.kind != .package or d > 0.25) tall = @max(tall, e.wide);
        }
        const scale = @max(0.1, if (over) l.total else @max(3, end * 1.04));
        m.scale = if (still or m.scale == 0) scale else @max(l.total, m.scale + (scale - m.scale) * @min(1, dt * @as(f64, if (over) 9 else 4)));
        m.tall = if (still or m.tall == 0) tall else m.tall + (tall - m.tall) * @min(1, dt * 7);
    }
};

// -- colors as light: more than 1 is brighter than the film can show ------------

const ruby: V = .{ 1.0, 0.14, 0.26, 0 };
const amber: V = .{ 1.0, 0.50, 0.23, 0 };
const pure: V = .{ 1.0, 0.90, 0.82, 0 };
const pink: V = .{ 1.0, 0.0, 0.53, 0 };

fn colorOf(e: *const Event) V {
    if (e.failed) return pink;
    return switch (e.kind) {
        .load => ruby,
        .hook, .build => amber,
        .check, .package => pure,
    };
}

/// A package on the axis: how high its needle stands, 0 to 1.
pub const Pin = struct { high: f32 = 0, major: bool = false, gone: bool = false };

pub const Picture = struct {
    film: *const Film,
    layout: Film.Layout,
    now: f64,
    /// One for every spot, only read where it is a package.
    pins: []const Pin,
    /// Those that stay bright in the end, and how much the others step back.
    chosen: []const usize = &.{},
    settled: f32 = 0,
    /// Where something usually comes down.
    usual: bool = true,
    torn: bool = false,
};

/// Where a second lies in the picture, in cells.
pub fn place(m: *const Film, t: f64, width: f32) f32 {
    return @floatCast(1 + t / @max(1e-3, m.scale) * (width - 2));
}

const Arc = struct {
    c: Canvas,
    x0: f32,
    x1: f32,
    y: f32,
    high: f32,

    fn point(o: Arc, u: f32) P {
        return .{ o.x0 + (o.x1 - o.x0) * u, o.y - o.high * 4 * u * (1 - u) };
    }

    fn pieces(o: Arc) usize {
        return @intFromFloat(std.math.clamp((o.x1 - o.x0) * 0.7 + @abs(o.high) * 1.6, 6, 72));
    }

    /// `upto`: where the light is. `fresh`: it is still on its way, and what lies behind it cools.
    fn draw(o: Arc, upto: f32, col: V, v: f32, fresh: bool, halo: bool) void {
        const n = o.pieces();
        var p = o.point(0);
        for (0..n) |i| {
            const from = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(n));
            if (from >= upto) break;
            const to = @min(upto, @as(f32, @floatFromInt(i + 1)) / @as(f32, @floatFromInt(n)));
            const q = o.point(to);
            const behind = (upto - to) * (o.x1 - o.x0);
            const lit = splat(if (fresh) v * (0.45 + 0.55 * @exp(-behind / 9)) else v);
            if (halo and !o.c.dots) {
                o.c.link(p, q, 1.5, col * lit * splat(0.055), col * lit * splat(0.055));
                o.c.link(p, q, 0.45, col * lit * splat(0.16), col * lit * splat(0.16));
            }
            o.c.link(p, q, 0.13, col * lit, col * lit);
            p = q;
        }
    }

    fn dashes(o: Arc, from: f32, col: V, v: f32) void {
        const n = o.pieces() * 3;
        var p = o.point(from);
        var way: f32 = 0;
        for (1..n + 1) |i| {
            const q = o.point(from + (1 - from) * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(n)));
            const mid = way;
            way += std.math.hypot(q[0] - p[0], q[1] - p[1]);
            if (@mod(mid, 1.3) < 0.62) o.c.link(p, q, 0.08, col * splat(v), col * splat(v));
            p = q;
        }
    }
};

/// Seconds between two marks, never more than forty of them.
fn stepOf(scale: f64) f64 {
    for ([_]f64{ 1, 5, 10, 30, 60, 300, 600 }) |s| if (scale / s <= 40) return s;
    return scale / 20;
}

pub fn draw(c: Canvas, o: Picture) void {
    const m = o.film;
    const cell = c.uh / @as(f32, @floatFromInt(c.rows));
    const ground = c.uh - cell * @min(2.1, @as(f32, @floatFromInt(c.rows)) * 0.17);
    const room = ground - cell * 0.9;
    const here = place(m, o.layout.total, c.uw);

    // the axis: what is over, what is to come, and the seconds
    c.beam(.{ 0, ground }, .{ here, ground }, 0.07, ruby * splat(0.55), ruby * splat(0.55));
    if (o.settled == 0) c.beam(.{ here, ground }, .{ c.uw, ground }, 0.07, ruby * splat(0.14), ruby * splat(0.14));
    const step = stepOf(m.scale);
    var k: f64 = 0;
    while (k * step <= m.scale) : (k += 1) {
        const x = place(m, k * step, c.uw);
        const large = @mod(k, 5) == 0;
        c.beam(.{ x, ground + 0.1 }, .{ x, ground + @as(f32, if (large) 0.6 else 0.34) }, 0.06, pure * splat(if (large) 0.34 else 0.15), pure * splat(if (large) 0.34 else 0.15));
    }

    for (o.layout.spots, 0..) |s, i| {
        const e = s.e;
        const d = s.b - s.a;
        const pinned = e.kind == .package;
        const x0 = place(m, s.a, c.uw);
        const age: f32 = @floatCast(@max(0, o.now - (e.to orelse o.now)));
        const glow = @exp(-age / 0.7) * (1 - o.settled);
        if (pinned) {
            const pin = o.pins[i];
            const top = ground - 0.4 - 2.0 * pin.high;
            const col = if (e.failed or pin.major) pink else pure;
            const v: f32 = if (pin.gone) 0.16 else 0.42 + 0.9 * glow;
            c.beam(.{ x0, ground }, .{ x0, top }, 0.075, col * splat(v), col * splat(v));
            if (!pin.gone) c.glow(x0, top, 0.17, 0.17, col * splat(1.0 + 0.8 * glow));
        }
        // a package that is through in no time is a needle and nothing else
        if (e.wide <= 0 or pinned and (d < 0.25 or e.wide < m.scale * 0.015)) continue;
        const high: f32 = @floatCast(std.math.pow(f64, @min(1, e.wide / @max(1e-3, m.tall)), 0.62));
        const arc: Arc = .{ .c = c, .x0 = x0, .x1 = place(m, s.a + e.wide, c.uw), .y = ground, .high = room * high };
        const col = colorOf(e);
        const calm: f32 = if (pinned or e.kind == .check) 0.45 else 1.2;
        const picked = std.mem.indexOfScalar(usize, o.chosen, i) != null;
        const v = calm + (if (picked) @max(calm, 1.1) * 1.75 else 0.75 * calm - calm) * o.settled + 0.75 * calm * glow;
        const busy = e.to == null;
        const upto: f32 = if (busy) @floatCast(d / e.wide) else 1;
        const mirror: Arc = .{ .c = c, .x0 = arc.x0, .x1 = arc.x1, .y = ground, .high = -cell * 1.75 * high };
        if (!c.dots) mirror.draw(upto, col, v * 0.13, false, false);
        arc.draw(upto, col, if (busy) 2.0 else v, busy, true);
        if (!busy) continue;
        if (o.usual and e.usual != null) arc.dashes(upto, col, 0.62);
        const p = arc.point(upto);
        c.glow(p[0], p[1], 0.21, 0.21, pure * splat(2.4));
        c.glow(p[0], p[1], 1.1, 1.1, mix(col, pure, 0.5) * splat(0.16));
    }
    if (o.torn) for ([_]f32{ -1, 1 }) |side| c.beam(.{ here - 0.6, ground - 0.6 * side }, .{ here + 0.6, ground + 0.6 * side }, 0.10, pink * splat(1.4), pink * splat(1.4));
}

// -- what is worth a name -------------------------------------------------------------

/// The longest ones, at most `n`, from left to right. Of those that ran side by side only one:
/// the others took none of your time. And no name comes twice.
pub fn longest(a: Allocator, l: Film.Layout, n: usize) Allocator.Error![]usize {
    var out: std.ArrayList(usize) = .empty;
    while (out.items.len < n) {
        var best: ?usize = null;
        for (l.spots, 0..) |s, i| {
            const d = s.b - s.a;
            if (d < 0.5 or d < l.total * 0.06) continue;
            if (best) |b| if (d <= l.spots[b].b - l.spots[b].a) continue;
            for (out.items) |k| {
                const o = l.spots[k];
                if (s.a < o.b - 1e-6 and s.b > o.a + 1e-6 or std.mem.eql(u8, s.e.name, o.e.name)) break;
            } else best = i;
        }
        try out.append(a, best orelse break);
    }
    std.sort.insertion(usize, out.items, {}, std.sort.asc(usize));
    return out.items;
}

const testing = std.testing;

test "waiting for an answer leaves nothing on the film, and side by side counts once" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var m: Film = .{};
    try m.load(a, 0, "one", 0.1, 5, 100);
    try m.load(a, 0, "two", 0.2, 5, 101);
    try m.load(a, 0, "one", 1, 50, 104);
    m.loaded(106);
    try testing.expect(!m.events.items[0].failed and m.events.items[1].failed);
    // half a minute later somebody has said yes
    try m.begin(a, .{ .kind = .hook, .name = "slow", .from = 136, .usual = 3 });
    try m.begin(a, .{ .kind = .hook, .name = "quick", .from = 140 });
    try testing.expect(m.doing(.hook, "quick") and !m.doing(.hook, "slow"));
    m.rest(141);
    m.rest(200);
    const l = try m.layout(a, 300);
    try testing.expectApproxEqAbs(6 + Film.breath + 5, l.total, 1e-9);
    try testing.expectApproxEqAbs(6, l.sums.get(.load), 1e-9);
    try testing.expectApproxEqAbs(5, l.sums.get(.hook), 1e-9);
    m.follow(l, 300, true, true);
    try testing.expectApproxEqAbs(l.total, m.scale, 1e-9);
    try testing.expectApproxEqAbs(5, m.tall, 1e-9);
    // "one" ran beside "two", which took longer
    try testing.expectEqualSlices(usize, &.{ 1, 2, 3 }, try longest(a, l, 3));
    try testing.expectEqualSlices(usize, &.{1}, try longest(a, l, 1));
    // built in two goes, named once
    try m.begin(a, .{ .kind = .build, .name = "slow", .from = 141 });
    m.rest(143);
    try testing.expectEqualSlices(usize, &.{ 1, 2, 3 }, try longest(a, try m.layout(a, 300), 4));
}

test "an arc lands where it usually does, and never before its light" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var m: Film = .{};
    try m.begin(a, .{ .kind = .hook, .name = "initramfs", .from = 0, .usual = 8 });
    var now: f64 = 0;
    while (now < 12) : (now += 0.04) {
        const l = try m.layout(a, now);
        m.follow(l, now, false, false);
        const e = m.events.items[0];
        if (now < 7) try testing.expectApproxEqAbs(8, e.wide, 1e-9);
        try testing.expect(e.wide >= now and m.scale >= l.total);
    }
}
