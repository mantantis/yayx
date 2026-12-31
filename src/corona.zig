// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! The picture of `umbra`: a black sun. Its corona is what the log knows about the
//! package, one ray for every update: the angle is the day, clockwise from where the log
//! begins, and the length is how far the version jumped. The ring inside is what is
//! left to do, and it goes dark piece by piece.

const std = @import("std");
const Allocator = std.mem.Allocator;
const text = @import("text.zig");
const light = @import("light.zig");
const kitty = @import("kitty.zig");
const Past = @import("sysinfo.zig").Past;
const Canvas = light.Canvas;
const V = light.V;
const splat = light.splat;
const mix = light.mix;
const smooth = light.smooth;
const tau: f32 = std.math.tau;

/// A piece of the ring. `left` of it, 0 to 1, is still to be done.
pub const Piece = struct {
    pub const State = enum { waiting, loaded, gone, failed };
    size: f32 = 1,
    left: f32 = 1,
    state: State = .waiting,
    loud: bool = false,
    /// Something works on it right now.
    busy: bool = false,
};

pub const Picture = struct {
    past: Past,
    /// The day of this run.
    now: f64,
    /// How far this run has jumped, null until it has.
    today: ?@import("lines.zig").Jump.Size = null,
    /// How much of its ray is there, 0 to 1.
    grown: f32 = 1,
    ring: []const Piece = &.{},
    /// The diamond at the end: how bright, 1 is where it comes to rest.
    diamond: f32 = 0,
    /// It broke off: a crack where it stopped, and less light.
    torn: bool = false,
};

// light as it adds up; `film` makes it what the eye sees
const gold: V = .{ 0.767, 0.480, 0.181, 0 };
const red: V = .{ 0.791, 0.0130, 0.0177, 0 };
const white: V = .{ 1.0, 0.871, 0.685, 0 };
const pink: V = .{ 1.0, 0.0, 0.246, 0 };

/// The corona only changes with the size of the picture or the package, so it is kept.
pub const Still = struct {
    key: ?struct { w: usize, h: usize, name: usize, n: usize, dim: bool } = null,
    px: []V = &.{},
};

const Sun = struct {
    c: Canvas,
    x: f32,
    y: f32,
    r: f32,

    fn of(c: Canvas) Sun {
        return .{ .c = c, .x = c.uw / 2, .y = c.uh / 2, .r = c.uh * 0.262 };
    }

    fn point(s: Sun, angle: f32, r: f32) light.P {
        return .{ s.x + @sin(angle) * r, s.y - @cos(angle) * r };
    }

    fn reach(s: Sun, step: @import("lines.zig").Jump.Size) f32 {
        return s.r * @as(f32, switch (step) {
            .rebuild => 0.18,
            .patch => 0.36,
            .minor, .new => 0.72,
            .major => 0.88,
        });
    }
};

fn film(v: V) V {
    var out: V = splat(0);
    inline for (0..3) |i| {
        const seen = std.math.pow(f32, 1 - @exp(-1.9 * @max(0, v[i])), 1.0 / 2.2);
        out[i] = -@log(1 - @min(0.995, seen)) / 1.5;
    }
    return out;
}

fn turn(dx: f32, dy: f32) f32 {
    const a = std.math.atan2(dx, -dy);
    return if (a < 0) a + tau else a;
}

fn apart(a: f32, b: f32) f32 {
    const d = @mod(a - b + tau / 2, tau) - tau / 2;
    return @abs(d);
}

/// Just short of a whole turn is today, just past it where the log begins.
fn angleOf(p: Picture, at: f64) f32 {
    const whole = @max(86400, p.now - p.past.from);
    return @floatCast(0.08 + std.math.clamp((at - p.past.from) / whole, 0, 1) * (tau - 0.16));
}

const today_angle: f32 = tau - 0.08;

/// Like a flame: broad at its foot, nothing at its tip.
fn ray(s: Sun, angle: f32, long: f32, col: V, lit: f32, px: []V) void {
    if (long <= 0) return;
    const c = s.c;
    const tip = s.point(angle, s.r + long);
    const foot = s.point(angle, s.r);
    const wide = 0.75;
    const xs = Canvas.span(@min(tip[0], foot[0]) - wide, @max(tip[0], foot[0]) + wide, c.sx, c.w);
    const ys = Canvas.span(@min(tip[1], foot[1]) - wide, @max(tip[1], foot[1]) + wide, c.sy, c.h);
    const dir: light.P = .{ @sin(angle), -@cos(angle) };
    for (ys[0]..ys[1]) |y| for (xs[0]..xs[1]) |x| {
        const dx = c.ux(x) - s.x;
        const dy = c.uy(y) - s.y;
        const d = @sqrt(dx * dx + dy * dy);
        const u = (d - s.r) / long;
        const edge = std.math.clamp((d - s.r) * c.sx, 0, 1);
        if (edge <= 0 or u >= 1) continue;
        const aside = dx * dir[1] - dy * dir[0];
        const w = 0.13 * (1 - u) + 0.045;
        const calm = 1 - @max(0, u);
        const core = @exp(-(aside / w) * (aside / w)) * std.math.pow(f32, calm, 1.25);
        const halo = @exp(-(aside / (w * 4)) * (aside / (w * 4))) * calm * calm * 0.16;
        px[y * c.w + x] += col * splat((core + halo) * lit * edge);
    };
}

fn corona(s: Sun, p: Picture, px: []V) void {
    const c = s.c;
    const calm: f32 = if (p.torn) 0.35 else 1;
    const end = @min(c.uw, c.uh) / 2;
    for (0..c.h) |y| for (0..c.w) |x| {
        const dx = c.ux(x) - s.x;
        const dy = c.uy(y) - s.y;
        const d = @sqrt(dx * dx + dy * dy);
        const edge = std.math.clamp((d - s.r) * c.sx, 0, 1);
        if (edge <= 0 or d >= end) continue;
        const q = d / s.r - 1;
        const v = @exp(-q / 0.10) * 0.17 + @exp(-q / 0.38) * 0.036;
        px[y * c.w + x] += gold * splat(v * edge * std.math.pow(f32, (end - d) / (end - s.r), 1.5) * calm);
    };
    for (p.past.updates) |u| ray(s, angleOf(p, u.at), s.reach(u.step), gold, 0.5 * calm, px);
}

/// `name`: whose corona it is, so that another one is drawn anew.
pub fn draw(c: Canvas, keep: Allocator, still: *Still, name: usize, p: Picture) Allocator.Error!void {
    const s: Sun = .of(c);
    if (c.dots) return dots(s, p);
    const key: @TypeOf(still.key) = .{ .w = c.w, .h = c.h, .name = name, .n = p.past.updates.len, .dim = p.torn };
    if (!std.meta.eql(still.key, key)) {
        if (still.px.len < c.px.len) still.px = try keep.alloc(V, c.px.len);
        const px = still.px[0..c.px.len];
        @memset(px, splat(0));
        corona(s, p, px);
        for (px) |*v| if (v[0] > 0) {
            v.* = film(v.*);
        };
        still.key = key;
    }
    @memcpy(c.px, still.px[0..c.px.len]);
    if (p.today) |step| if (p.grown > 0) {
        const own = try c.a.alloc(V, c.px.len);
        @memset(own, splat(0));
        ray(s, today_angle, s.reach(step) * p.grown, white, 1.5, own);
        for (own, c.px) |v, *to| if (v[0] > 0) {
            to.* = @max(to.*, film(v));
        };
    };
    if (p.ring.len > 0) ring(s, p);
    if (p.torn) crack(s, p);
    if (p.diamond > 0) {
        const at = s.point(today_angle, s.r);
        const v = p.diamond;
        const swell = 1 + 0.5 * @max(0, v - 1);
        for (0..c.h) |y| for (0..c.w) |x| {
            const dx = c.ux(x) - s.x;
            const dy = c.uy(y) - s.y;
            const rim = (@sqrt(dx * dx + dy * dy) - s.r) / 0.10;
            const far = std.math.hypot(c.ux(x) - at[0], c.uy(y) - at[1]) / swell;
            var lit = (@exp(-(far / 0.28) * (far / 0.28)) * 1.8 + @exp(-far / 0.5) * 0.30) * (1 - smooth(0.6, 3.2, far));
            if (@abs(rim) < 3) lit += @exp(-rim * rim) * @exp(-apart(turn(dx, dy), today_angle) / 0.75) * 0.6;
            lit *= v;
            if (lit > 1e-5) c.px[y * c.w + x] += film(white * splat(lit));
        };
    }
}

/// Where the pieces lie: angle by angle, with a gap between them.
const Cuts = struct {
    whole: f32 = 0,
    least: f32,
    gap: f32,
    room: f32,

    fn of(list: []const Piece, gap: f32) Cuts {
        const n: f32 = @floatFromInt(list.len);
        var out: Cuts = .{ .least = 0, .gap = if (list.len < 2) 0 else @min(gap, 0.3 * tau / n), .room = 0 };
        for (list) |p| out.whole += p.size;
        out.least = @max(1e-6, out.whole * @min(0.004, 0.4 / n)); // even the smallest can be seen
        out.whole = 0;
        for (list) |p| out.whole += @max(out.least, p.size);
        out.room = tau - out.gap * n;
        return out;
    }

    fn wide(s: Cuts, p: Piece) f32 {
        return @max(s.least, p.size) / s.whole * s.room;
    }
};

const inner = 0.90;

fn colorOf(p: Piece, done: bool) V {
    if (p.state == .failed) return pink * splat(0.9);
    if (p.state == .loaded or done) return red * splat(0.68);
    return (if (p.loud) pink else mix(gold, white, 0.55)) * splat(0.9);
}

fn ring(s: Sun, p: Picture) void {
    const c = s.c;
    const rr = s.r * inner;
    const half: f32 = @max(0.13, 0.9 / c.sx);
    const cuts: Cuts = .of(p.ring, 0.16 / rr + 0.8 / (c.sx * rr));
    const soft = 0.5 / (c.sx * rr);
    const xs = Canvas.span(s.x - s.r, s.x + s.r, c.sx, c.w);
    const ys = Canvas.span(s.y - s.r, s.y + s.r, c.sy, c.h);
    for (ys[0]..ys[1]) |y| for (xs[0]..xs[1]) |x| {
        const dx = c.ux(x) - s.x;
        const dy = c.uy(y) - s.y;
        const d = @sqrt(dx * dx + dy * dy);
        const off = (d - rr) / half;
        if (@abs(off) > 4 or d > s.r) continue;
        const a = turn(dx, dy);
        const body = @exp(-off * off * off * off);
        const thin = @exp(-(off * 2.4) * (off * 2.4));
        const halo = @exp(-(off / 2.6) * (off / 2.6)) * 0.035;
        var from: f32 = 0;
        var lit: V = splat(0);
        for (p.ring) |piece| {
            const to = from + cuts.wide(piece);
            defer from = to + cuts.gap;
            if (a > to + soft) continue;
            const inside = std.math.clamp((a - from) / (2 * soft) + 0.5, 0, 1) * std.math.clamp((to - a) / (2 * soft) + 0.5, 0, 1);
            if (inside <= 0) break;
            if (piece.state == .gone) {
                lit = gold * splat(thin * 0.035 * inside);
                break;
            }
            const edge = to - (to - from) * std.math.clamp(piece.left, 0, 1);
            lit = colorOf(piece, a < edge) * splat((body + halo) * inside * @as(f32, if (p.torn) 0.5 else 1));
            break;
        }
        c.px[y * c.w + x] += film(lit);
    };
    var from: f32 = 0;
    for (p.ring) |piece| {
        const to = from + cuts.wide(piece);
        defer from = to + cuts.gap;
        if (!piece.busy or piece.state == .gone or piece.left >= 1 or p.torn) continue;
        const at = s.point(to - (to - from) * std.math.clamp(piece.left, 0, 1), rr);
        c.glow(at[0], at[1], 0.42, 0.42, white * splat(1.5));
    }
}

/// Where the work stopped.
fn stopped(p: Picture) f32 {
    if (p.ring.len == 0) return 0.6;
    const cuts: Cuts = .of(p.ring, 0.03);
    var from: f32 = 0;
    for (p.ring) |piece| {
        const w = cuts.wide(piece);
        if (piece.state != .gone and piece.left > 0) return from + w * (1 - std.math.clamp(piece.left, 0, 1));
        from += w + cuts.gap;
    }
    return 0.6;
}

fn crack(s: Sun, p: Picture) void {
    const a = stopped(p);
    // the same crooked line every time
    const path = [_][2]f32{ .{ 0.70, -0.05 }, .{ 0.80, 0.035 }, .{ 0.88, -0.03 }, .{ 0.96, 0.05 }, .{ 1.05, -0.012 }, .{ 1.16, 0.04 } };
    if (!s.c.dots) {
        const xs = Canvas.span(s.x - s.r * 1.3, s.x + s.r * 1.3, s.c.sx, s.c.w);
        const ys = Canvas.span(s.y - s.r * 1.3, s.y + s.r * 1.3, s.c.sy, s.c.h);
        for (path[0 .. path.len - 1], path[1..]) |f, t| { // it takes the light away first
            const from = s.point(a + f[1], s.r * f[0]);
            const to = s.point(a + t[1], s.r * t[0]);
            const dx = to[0] - from[0];
            const dy = to[1] - from[1];
            for (ys[0]..ys[1]) |y| for (xs[0]..xs[1]) |x| {
                const px = s.c.ux(x) - from[0];
                const py = s.c.uy(y) - from[1];
                const k = std.math.clamp((px * dx + py * dy) / (dx * dx + dy * dy), 0, 1);
                const d = std.math.hypot(px - dx * k, py - dy * k);
                if (d < 0.5) s.c.px[y * s.c.w + x] *= splat(smooth(0.2, 0.5, d));
            };
        }
    }
    for (path[0 .. path.len - 1], path[1..]) |f, t| s.c.link(s.point(a + f[1], s.r * f[0]), s.point(a + t[1], s.r * t[0]), 0.10, pink * splat(1.4), pink * splat(1.4));
}

/// The same made of dots: lines only, no soft light.
fn dots(s: Sun, p: Picture) void {
    const c = s.c;
    const calm: f32 = if (p.torn) 0.5 else 1;
    const steps = 180;
    for (0..steps) |i| {
        const f = @as(f32, @floatFromInt(i)) / steps * tau;
        c.link(s.point(f, s.r), s.point(f + tau / steps, s.r), 0.1, gold * splat(0.22 * calm), gold * splat(0.22 * calm));
    }
    for (p.past.updates) |u| {
        const a = angleOf(p, u.at);
        c.link(s.point(a, s.r), s.point(a, s.r + s.reach(u.step)), 0.1, gold * splat(0.9 * calm), gold * splat(0.35 * calm));
    }
    if (p.today) |step| c.link(s.point(today_angle, s.r), s.point(today_angle, s.r + s.reach(step) * p.grown), 0.1, white * splat(3), white * splat(2));
    const cuts: Cuts = .of(p.ring, 0.09);
    const rr = s.r * 0.82;
    var from: f32 = 0;
    for (p.ring) |piece| {
        const to = from + cuts.wide(piece);
        defer from = to + cuts.gap;
        if (piece.state == .gone) continue;
        const edge = to - (to - from) * std.math.clamp(piece.left, 0, 1);
        const n: usize = @intFromFloat(@ceil((to - from) / tau * steps) + 1);
        for (0..n) |i| {
            const a = from + (to - from) * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(n));
            const b = from + (to - from) * @as(f32, @floatFromInt(i + 1)) / @as(f32, @floatFromInt(n));
            const col = colorOf(piece, a < edge) * splat(1.6 * calm);
            c.link(s.point(a, rr), s.point(b, rr), 0.1, col, col);
        }
    }
    if (p.torn) crack(s, p);
    if (p.diamond > 0) {
        const at = s.point(today_angle, s.r);
        c.glow(at[0], at[1], 0.9, 0.9, white * splat(3));
    }
}

const testing = std.testing;

test "the pieces fill the ring, however many there are" {
    var list: [700]Piece = undefined;
    for ([_]usize{ 1, 2, 23, 700 }) |n| {
        for (list[0..n], 0..) |*p, i| p.* = .{ .size = if (i == 0) 150e6 else @floatFromInt(i % 3) };
        const cuts: Cuts = .of(list[0..n], 0.03);
        var sum: f32 = 0;
        for (list[0..n]) |p| {
            try testing.expect(cuts.wide(p) > 0);
            sum += cuts.wide(p) + cuts.gap;
        }
        try testing.expectApproxEqAbs(tau, sum, 1e-2);
    }
}

test "an old update stands on the right, a fresh one on the left" {
    const p: Picture = .{ .past = .{ .from = 0 }, .now = 100 * 86400 };
    try testing.expectApproxEqAbs(0.08, angleOf(p, 0), 1e-4);
    try testing.expectApproxEqAbs(tau / 2, angleOf(p, 50 * 86400), 1e-3);
    try testing.expectApproxEqAbs(today_angle, angleOf(p, 200 * 86400), 1e-4);
}
