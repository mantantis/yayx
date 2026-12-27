// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! The pictures of `boss-hp`: a drowned hall under an eclipse, the one who waits
//! in it, and the small one who came anyway.

const std = @import("std");
const text = @import("text.zig");
const light = @import("light.zig");
const serif = @import("serif.zig");
const Canvas = light.Canvas;
const V = light.V;
const P = light.P;
const splat = light.splat;
const mix = light.mix;
const smooth = light.smooth;

fn noise(a: i64, b: i64, c: i64) f32 {
    return @floatCast(@import("bars.zig").noise(a, b, c));
}

fn f(v: anytype) f32 {
    return @floatFromInt(v);
}

fn whole(v: f32) i64 {
    return text.int(@floor(v));
}

const gold: V = .{ 1.0, 0.66, 0.30, 0 };
const pale: V = .{ 1.0, 0.86, 0.62, 0 };
const pure: V = .{ 1.0, 0.95, 0.86, 0 };
const ember: V = .{ 1.0, 0.27, 0.05, 0 };
const blood: V = .{ 0.78, 0.03, 0.05, 0 };
const mist: V = .{ 0.42, 0.50, 0.62, 0 };
const pink: V = .{ 1.0, 0.0, 0.53, 0 };

/// Smooth noise in the plane, 0 to 1.
fn cloud(x: f32, y: f32, seed: i64) f32 {
    const ix = whole(x);
    const iy = whole(y);
    const tx = smooth(0, 1, x - @floor(x));
    const ty = smooth(0, 1, y - @floor(y));
    const top = noise(ix, iy, seed) * (1 - tx) + noise(ix + 1, iy, seed) * tx;
    const low = noise(ix, iy + 1, seed) * (1 - tx) + noise(ix + 1, iy + 1, seed) * tx;
    return top * (1 - ty) + low * ty;
}

/// A download: a spear of light above the small one. Thrown once it is complete.
pub const Spear = struct { slot: usize, part: f32 = 0, thrown: ?f32 = null };
/// A package: one strike. `since` in seconds.
pub const Cut = struct { nr: usize, since: f32, major: bool = false };
/// A hook: a mark on the ring of the eclipse.
pub const Rune = enum { waiting, busy, done, failed };

pub const Sight = struct {
    t: f32,
    /// 0 to 1: its second form.
    rage: f32 = 0,
    spears: []const Spear = &.{},
    cuts: []const Cut = &.{},
    runes: []const Rune = &.{},
    /// Others who came to help.
    phantoms: usize = 0,
    /// 0 to 1: how much of it is ash.
    ash: f32 = 0,
    power: f32 = 1,
    /// Seconds since the last blow of all.
    last: ?f32 = null,
    /// 0 to 1: the moon moves on.
    dawn: f32 = 0,
    /// Up close, even while nothing happens.
    stays: bool = false,
    /// Without it nobody is left to fight.
    hero: bool = true,
};

pub const Hall = struct {
    c: Canvas,
    ground: f32,
    /// The eclipse, and where its owner stands.
    ex: f32,
    ey: f32,
    er: f32,
    /// Height of a person's hand, more or less.
    s: f32,

    pub fn of(c: Canvas) Hall {
        const s = c.uh / 31.5;
        return .{ .c = c, .ground = c.uh * 0.875, .ex = c.uw * 0.64, .ey = c.uh * 0.40, .er = 8.4 * s, .s = s };
    }
};

const spears_max = 8;

pub fn arena(c: Canvas, o: Sight) void {
    const h: Hall = .of(c);
    sky(h, o);
    ruins(h, o);
    runes(h, o);
    const hurt = wounded(o);
    const b: Lord = .{ .h = h, .o = o, .hurt = hurt, .x = h.ex + 0.55 * h.s * hurt * @sin(o.t * 60) };
    if (o.ash < 1) {
        const before: ?[]const V = if (o.ash > 0) c.a.dupe(V, c.px) catch null else null;
        b.stand();
        if (before) |px| crumble(b, px);
    }
    if (o.ash > 0) ashes(b);
    if (o.hero) {
        const x = c.uw * (if (o.stays or o.last != null) @as(f32, 0.40) else 0.24);
        for (0..@min(o.phantoms, 4)) |i| person(h, x - (7.2 + 6.4 * f(i)) * h.s, 0.92, o.t + 2.1 * f(i), gold, true);
        person(h, x, 1, o.t, mix(gold, ember, o.rage), false);
        for (o.spears) |s| spear(b, s, x);
    }
    for (o.cuts) |k| cut(b, k);
    if (o.last) |t| lastCut(b, t);
    c.wet(h.ground + 0.1, 0.36, o.t);
    dust(h, o);
}

/// How hard the last strike still shakes it, 0 to 1.
fn wounded(o: Sight) f32 {
    var out: f32 = 0;
    for (o.cuts) |k| out = @max(out, @exp(-k.since * 9) * @as(f32, if (k.major) 1 else 0.7));
    for (o.spears) |s| if (s.thrown) |t| {
        if (t >= flight) out = @max(out, @exp(-(t - flight) * 8));
    };
    if (o.last) |t| out = @max(out, @exp(-t * 3));
    return out;
}

fn sky(h: Hall, o: Sight) void {
    const c = h.c;
    const near = mix(gold, ember, o.rage * 0.8);
    const far = mix(gold * splat(0.55) + mist * splat(0.35), ember * splat(0.8), o.rage);
    const v0 = o.power * (1 + 0.35 * o.rage);
    const drift = o.t * 0.22;
    for (0..c.h) |y| {
        const uy = c.uy(y);
        const dy = (uy - h.ey) / h.er;
        const low = smooth(0.25, 1.0, uy / h.ground); // mist lies on the floor
        const over: f32 = if (uy > h.ground) @exp(-(uy - h.ground) * 0.9) * 0.55 else 1;
        for (c.row(y), 0..) |*p, x| {
            const ux = c.ux(x);
            const dx = (ux - h.ex) / h.er;
            const d = @sqrt(dx * dx + dy * dy);
            const mx = dx - 0.20 * o.dawn;
            const my = dy - 0.13 * o.dawn;
            const moon = if (o.dawn > 0) @sqrt(mx * mx + my * my) else d;
            if (moon < 0.985 and uy < h.ground) { // the moon in front of it: nothing, not even night
                p.* = near * splat(0.10 * smooth(0.80, 1, moon) * v0);
                continue;
            }
            const out = @max(0, d - 1);
            const smoke = cloud(ux * 0.085 / h.s + drift, uy * 0.20 / h.s, 11) * 0.65 + cloud(ux * 0.21 / h.s - drift * 1.4, uy * 0.42 / h.s, 12) * 0.35;
            const edge = smooth(0, 0.10, ux / c.uw) * smooth(1, 0.94, ux / c.uw);
            const glow = @exp(-out * 1.05) * 0.60 + @exp(-out * 0.36) * 0.17;
            var ray: f32 = 0;
            if (out < 1.6) { // the corona
                const a = std.math.atan2(dy, dx);
                ray = (1 + 1.4 * o.dawn) * @exp(-out * 5.5) * (0.35 + 0.9 * cloud(a * 5 + 20, o.t * 0.35, 13)) + @exp(-out * 34) * 1.5;
            }
            const bank = low * low * smoke * smoke * 0.42 * edge;
            p.* = (mix(near, far, @min(1, out * 0.5)) * splat(glow * (0.45 + 0.85 * smoke) * edge * over) + pale * splat(ray * over) + (mist * splat(1 - 0.7 * o.rage) + near * splat(0.6)) * splat(bank * over)) * splat(v0);
        }
    }
}

/// What is left of the hall: piers that stand in the light, and arches between them.
fn ruins(h: Hall, o: Sight) void {
    const c = h.c;
    const s = h.s;
    const rim = mix(gold, ember, o.rage) * splat(o.power);
    // far away and pale: a row of pointed arches
    const bay = 11.5 * s;
    const n: usize = @intFromFloat(@ceil(c.uw / bay) + 1);
    for (0..n) |i| {
        const x = (f(i) - 0.35) * bay;
        const near = @exp(-@abs(x - h.ex) / (26 * s));
        if (@abs(x + bay / 2 - h.ex) < h.er + bay / 2) continue; // nothing in front of the light but its owner
        const line = rim * splat(0.05 + 0.13 * near);
        const spring = h.ground - 11.5 * s;
        const broken = noise(@intCast(i), 5, 21) > 0.62;
        c.beam(.{ x, h.ground }, .{ x, spring - s }, 0.34 * s, line, line);
        const parts: usize = 8;
        for ([_]f32{ 1, -1 }) |side| {
            const from = if (side > 0) x else x + bay;
            var last: P = .{ from, spring };
            const stop: usize = if (broken and side < 0) 3 else parts;
            for (1..stop + 1) |k| {
                const a = f(k) / f(parts) * 1.02;
                const p: P = .{ from + side * (1 - @cos(a)) * bay * 1.05, spring - @sin(a) * bay * 0.86 };
                c.link(last, p, 0.26 * s, line, line);
                last = p;
            }
        }
    }
    // close and black, on both sides
    for ([_][4]f32{ .{ 0.035, 3.4, 33, 1 }, .{ 0.135, 2.4, 19, 2 }, .{ 0.90, 2.8, 24, 3 }, .{ 0.985, 3.8, 33, 4 } }) |k| {
        const x = c.uw * k[0];
        const w = k[1] * s;
        const top = h.ground - k[2] * s;
        const seed: i64 = whole(k[3]);
        const to_light: f32 = if (x < h.ex) 1 else -1;
        const dark = rim * splat(0.018);
        const lean = (noise(seed, 1, 22) - 0.5) * 2.4 * s;
        c.shape(&.{ .{ x - w, h.ground }, .{ x - w, top + 1.5 * s }, .{ x - 0.3 * w, top - lean }, .{ x + 0.2 * w, top + 1.2 * s }, .{ x + w, top + lean }, .{ x + w, h.ground } }, dark, dark);
        c.shape(&.{ .{ x - 1.35 * w, h.ground }, .{ x - 1.35 * w, h.ground - 1.3 * s }, .{ x + 1.35 * w, h.ground - 1.3 * s }, .{ x + 1.35 * w, h.ground } }, dark, dark);
        const lit = rim * splat(0.55 * @exp(-@abs(x - h.ex) / (46 * s)));
        c.beam(.{ x + to_light * w, h.ground - 1.3 * s }, .{ x + to_light * w, top + 2 * s }, 0.20 * s, lit, lit * splat(0.4));
        c.beam(.{ x + to_light * 0.35 * w, h.ground - 1.3 * s }, .{ x + to_light * 0.35 * w, top + 2 * s }, 0.14 * s, lit * splat(0.30), splat(0));
        c.beam(.{ x - 1.35 * w, h.ground - 1.3 * s }, .{ x + 1.35 * w, h.ground - 1.3 * s }, 0.14 * s, lit * splat(0.5), lit * splat(0.5));
    }
}

fn runes(h: Hall, o: Sight) void {
    const n = o.runes.len;
    for (o.runes, 0..) |r, i| {
        const a = (f(i) + 0.5) / f(n) * std.math.tau * 0.80 - std.math.pi * 0.5 - std.math.pi * 0.80; // open where it stands
        const dir: P = .{ @cos(a), @sin(a) };
        const q = h.er * 1.30;
        const p: P = .{ h.ex + dir[0] * q, h.ey + dir[1] * q };
        if (p[1] > h.ground - h.s) continue;
        const beat = 0.5 + 0.5 * @sin(o.t * 7);
        const col, const v: f32 = switch (r) {
            .waiting => .{ mist, 0.22 },
            .busy => .{ pure, 0.8 + 1.4 * beat },
            .done => .{ ember, 1.5 },
            .failed => .{ pink, 2.2 },
        };
        const long: f32 = if (r == .waiting) 0.5 else 1.15;
        const lit = col * splat(v * o.power);
        h.c.beam(.{ p[0] - dir[0] * long * h.s, p[1] - dir[1] * long * h.s }, .{ p[0] + dir[0] * long * h.s, p[1] + dir[1] * long * h.s }, 0.24 * h.s, lit, lit);
        if (r != .waiting) h.c.glow(p[0], p[1], 2.3 * h.s, 2.3 * h.s, lit * splat(0.20));
    }
}

// -- the one who waits ---------------------------------------------------------------

const Lord = struct {
    h: Hall,
    o: Sight,
    x: f32,
    hurt: f32,

    /// Its middle on the ground is 0, 0, and up is up.
    fn at(b: Lord, p: P) P {
        const breath = 0.10 * @sin(b.o.t * 1.5) * smooth(4, 16, p[1]);
        const sink = 1.1 * b.hurt * smooth(3, 14, p[1]);
        return .{ b.x + p[0] * b.h.s, b.h.ground - (p[1] + breath - sink) * b.h.s };
    }

    fn part(b: Lord, comptime n: usize, points: [n]P, top: V, bottom: V) void {
        var out: [n]P = undefined;
        for (points, &out) |p, *q| q.* = b.at(p);
        b.h.c.shape(&out, top, bottom);
    }

    fn edge(b: Lord, points: []const P, r: f32, from: V, to: V) void {
        const n = f(points.len - 1);
        for (points[1..], points[0 .. points.len - 1], 0..) |q, p, i|
            b.h.c.link(b.at(p), b.at(q), r * b.h.s, mix(from, to, f(i) / n), mix(from, to, f(i + 1) / n));
    }

    fn both(b: Lord, points: []const P, r: f32, from: V, to: V) void {
        for ([_]f32{ -1, 1 }) |side| {
            var out: [12]P = undefined;
            for (points, out[0..points.len]) |p, *q| q.* = .{ p[0] * side, p[1] };
            b.edge(out[0..points.len], r, from, to);
        }
    }

    fn stand(b: Lord) void {
        const o = b.o;
        const warm = mix(gold, ember, o.rage * 0.7);
        const v = o.power * (1 + 1.6 * b.hurt);
        const rim = mix(warm, pure, b.hurt * 0.6) * splat(0.95 * v);
        const low = warm * splat(0.10 * v);
        const dark = warm * splat(0.012);
        const cloth = warm * splat(0.045);

        // the cloak, its hem in rags
        const hem = 15;
        var cloak: [hem + 12]P = undefined;
        for (0..hem) |i| {
            const q = f(i) / (hem - 1);
            const k: i64 = @intCast(i);
            const sway = 0.45 * @sin(o.t * 1.1 + q * 7) * (0.4 + @abs(q - 0.5));
            cloak[i] = .{ -7.4 + 14.8 * q + sway, if (i % 2 == 0) 0 else 0.7 + 1.5 * noise(k, 1, 31) };
        }
        const right = [_]P{ .{ 6.3, 4.6 }, .{ 5.2, 9.0 }, .{ 4.9, 13.0 }, .{ 4.5, 15.2 }, .{ 2.6, 16.6 }, .{ 1.0, 16.9 } };
        for (right, 0..) |p, i| {
            cloak[hem + i] = p;
            cloak[hem + 11 - i] = .{ -p[0], p[1] };
        }
        b.part(hem + 12, cloak, cloth, dark);
        b.both(&.{ .{ 1.0, 16.9 }, .{ 2.6, 16.6 }, .{ 4.5, 15.2 }, .{ 4.9, 13.0 }, .{ 5.2, 9.0 }, .{ 6.3, 4.6 }, .{ 7.4, 0.2 } }, 0.17, rim, low);
        for ([_][4]f32{ .{ 2.6, 13.4, 3.6, 1.6 }, .{ 3.7, 12.0, 5.3, 1.2 }, .{ 1.6, 10.0, 2.0, 1.4 } }) |k| b.both(&.{ .{ k[0], k[1] }, .{ (k[0] + k[2]) / 2 + 0.2, (k[1] + k[3]) / 2 }, .{ k[2], k[3] } }, 0.10, warm * splat(0.22 * v), splat(0));

        // shoulders like broken wings
        for ([_]f32{ -1, 1 }) |side| {
            b.part(7, .{ .{ 1.8 * side, 16.4 }, .{ 3.4 * side, 17.4 }, .{ 6.6 * side, 18.3 }, .{ 5.7 * side, 16.4 }, .{ 7.0 * side, 15.6 }, .{ 5.4 * side, 14.2 }, .{ 2.6 * side, 13.8 } }, cloth, dark);
        }
        b.both(&.{ .{ 1.8, 16.4 }, .{ 3.4, 17.4 }, .{ 6.6, 18.3 }, .{ 5.7, 16.4 }, .{ 7.0, 15.6 }, .{ 5.4, 14.2 } }, 0.16, rim, rim * splat(0.5));
        b.both(&.{ .{ 5.4, 14.2 }, .{ 3.9, 13.7 }, .{ 2.6, 13.8 } }, 0.11, rim * splat(0.45), rim * splat(0.15));

        // helm and crown
        b.part(9, .{ .{ -1.25, 16.2 }, .{ -1.5, 18.2 }, .{ -1.1, 19.8 }, .{ 0, 20.5 }, .{ 1.1, 19.8 }, .{ 1.5, 18.2 }, .{ 1.25, 16.2 }, .{ 0.4, 15.0 }, .{ -0.4, 15.0 } }, cloth, dark);
        b.both(&.{ .{ 0, 20.5 }, .{ 1.1, 19.8 }, .{ 1.5, 18.2 }, .{ 1.25, 16.2 }, .{ 0.4, 15.0 } }, 0.13, rim, low);
        for ([_]f32{ -1, 1 }) |side| {
            b.part(7, .{ .{ 1.0 * side, 19.9 }, .{ 2.9 * side, 20.5 }, .{ 3.9 * side, 22.2 }, .{ 3.5 * side, 24.6 }, .{ 4.7 * side, 22.2 }, .{ 3.6 * side, 19.7 }, .{ 1.4 * side, 18.8 } }, dark, dark);
            b.part(3, .{ .{ 0.25 * side, 20.3 }, .{ 0.75 * side, 22.6 }, .{ 0.95 * side, 19.9 } }, dark, dark);
        }
        b.both(&.{ .{ 1.4, 18.8 }, .{ 3.6, 19.7 }, .{ 4.7, 22.2 }, .{ 3.5, 24.6 } }, 0.15, rim * splat(0.7), rim);
        b.both(&.{ .{ 1.0, 19.9 }, .{ 2.9, 20.5 }, .{ 3.9, 22.2 }, .{ 3.5, 24.6 } }, 0.10, rim * splat(0.4), rim);
        b.both(&.{ .{ 0.25, 20.3 }, .{ 0.75, 22.6 }, .{ 0.95, 19.9 } }, 0.10, rim, rim * splat(0.5));
        // the slit, and what looks out of it
        const eye = mix(pale, ember, 0.35 + 0.65 * o.rage);
        const wink = 0.8 + 0.2 * @sin(o.t * 2.3);
        for ([_]f32{ -0.58, 0.58 }) |ex| {
            const p = b.at(.{ ex, 17.9 });
            b.h.c.beam(b.at(.{ ex * 0.45, 17.75 }), b.at(.{ ex * 1.6, 18.1 }), 0.20 * b.h.s, eye * splat(2.2 * wink * o.power), eye * splat(1.2 * wink * o.power));
            b.h.c.glow(p[0], p[1], (1.6 + 2.2 * o.rage) * b.h.s, (0.8 + 0.7 * o.rage) * b.h.s, eye * splat((0.35 + 0.35 * o.rage) * o.power));
        }
        b.sword(rim, dark);
    }

    /// Planted in front of it, or over its shoulder and on fire.
    fn sword(b: Lord, rim: V, dark: V) void {
        const o = b.o;
        const up = smooth(0.15, 1, o.rage);
        // every few seconds it comes down
        const beat = o.t / 3.4 - @floor(o.t / 3.4);
        const swing = up * (smooth(0.52, 0.60, beat) - smooth(0.72, 0.98, beat));
        const hand: P = .{ (3.9 - 5.4 * swing) * up, 12.0 + (0.8 - 2.6 * swing) * up };
        const rest = -std.math.pi / 2.0; // straight down
        const turn = rest * (1 - up) + up * (0.95 + 2.45 * swing);
        const d: P = .{ @cos(turn), @sin(turn) };
        const n: P = .{ -d[1], d[0] };
        const on = struct {
            fn on(h: P, dir: P, side: P, along: f32, off: f32) P {
                return .{ h[0] + dir[0] * along + side[0] * off, h[1] + dir[1] * along + side[1] * off };
            }
        }.on;
        const long: f32 = 11.6 + 2.2 * up;
        // arms
        for ([_]f32{ -1, 1 }) |side| {
            const elbow: P = .{ (5.0 + 0.4 * up) * side, 11.0 };
            const grip = on(hand, d, n, 0.3 * side - 0.4, 0.4 * side);
            b.part(4, .{ .{ 4.6 * side, 14.4 }, .{ 5.9 * side, 11.4 }, .{ elbow[0] * 0.92, 10.2 }, .{ 3.2 * side, 13.2 } }, dark * splat(3), dark);
            b.edge(&.{ .{ 5.4 * side, 13.6 }, elbow, grip }, 0.62, rim * splat(0.10), rim * splat(0.13));
            b.edge(&.{ .{ 5.7 * side, 13.6 }, .{ elbow[0] + 0.5 * side, 10.8 }, grip }, 0.12, rim * splat(0.6), rim * splat(0.8));
        }
        const fire = smooth(0.4, 1, o.rage) * o.power;
        const steel = mix(pale, ember, 0.75 * fire) * splat(o.power);
        b.part(5, .{ on(hand, d, n, 1.5, -0.62), on(hand, d, n, long - 1.6, -0.50), on(hand, d, n, long, 0), on(hand, d, n, long - 1.6, 0.50), on(hand, d, n, 1.5, 0.62) }, steel * splat(0.16), steel * splat(0.05));
        for ([_]f32{ -1, 1 }) |k| b.edge(&.{ on(hand, d, n, 1.5, 0.62 * k), on(hand, d, n, long - 1.6, 0.50 * k), on(hand, d, n, long, 0) }, 0.12, steel * splat(1.0), steel * splat(1.3 - 0.7 * (1 - up)));
        b.edge(&.{ on(hand, d, n, 1.6, 0), on(hand, d, n, long - 2, 0) }, 0.09, steel * splat(0.55), splat(0));
        b.edge(&.{ on(hand, d, n, 1.2, -2.1), on(hand, d, n, 1.45, 0), on(hand, d, n, 1.2, 2.1) }, 0.26, steel * splat(1.0), steel * splat(1.0));
        b.edge(&.{ on(hand, d, n, 1.3, 0), on(hand, d, n, -1.5, 0) }, 0.20, steel * splat(0.5), steel * splat(0.7));
        const knob = b.at(on(hand, d, n, -1.7, 0));
        b.h.c.glow(knob[0], knob[1], 0.55 * b.h.s, 0.55 * b.h.s, steel * splat(1.4));
        if (fire <= 0) return;
        for (0..46) |i| { // flames climb, whichever way the blade points
            const k: i64 = @intCast(i);
            const life = o.t * (1.5 + noise(k, 1, 33)) + noise(k, 2, 33);
            const age = life - @floor(life);
            const base = b.at(on(hand, d, n, 1.8 + (long - 1.8) * noise(k, whole(life), 34), 0));
            const p: P = .{ base[0] + (@sin(age * 5 + f(i)) * 0.7 - 1.4 * swing * age) * b.h.s, base[1] - age * 3.8 * b.h.s };
            const r = (1.15 * (1 - age) + 0.2) * b.h.s;
            b.h.c.glow(p[0], p[1], r, r * 1.5, mix(mix(pale, ember, smooth(0, 0.4, age)), blood, age * 0.8) * splat(0.62 * (1 - age) * fire));
        }
        const tip = b.at(on(hand, d, n, long * 0.6, 0));
        b.h.c.glow(tip[0], tip[1], 8 * b.h.s, 8 * b.h.s, ember * splat(0.16 * fire));
        const slam = beat - 0.60;
        if (slam > 0 and slam < 0.22 and up > 0.9) { // the floor feels it
            const q = slam / 0.22;
            const p = b.at(.{ -10.5, 0.4 });
            for ([_]f32{ -1, 1 }) |k| b.h.c.beam(.{ p[0], p[1] }, .{ p[0] + k * 13 * q * b.h.s, p[1] }, 0.5 * b.h.s, splat(0), ember * splat(2.2 * (1 - q)));
            b.h.c.glow(p[0], p[1], 6 * b.h.s, 2.2 * b.h.s, pale * splat(0.9 * (1 - q)));
        }
    }
};

/// It burns away from the crown down, with an edge that glows.
fn crumble(b: Lord, before: []const V) void {
    const c = b.h.c;
    const s = b.h.s;
    const xs = Canvas.span(b.x - 19 * s, b.x + 19 * s, c.sx, c.w);
    const ys = Canvas.span(b.h.ground - 27 * s, b.h.ground + s, c.sy, c.h);
    for (ys[0]..ys[1]) |y| {
        const uy = c.uy(y);
        const high = (b.h.ground - uy) / (26 * s);
        for (xs[0]..xs[1]) |x| {
            const ux = c.ux(x);
            const grain = cloud(ux * 0.55 / s, uy * 0.55 / s, 41) * 0.6 + cloud(ux * 1.15 / s, uy * 1.15 / s, 42) * 0.4;
            const when = 0.08 + 0.52 * (1 - high) + 0.36 * grain;
            const i = y * c.w + x;
            const gone = b.o.ash - when;
            if (gone <= 0) continue;
            const was = c.px[i] - before[i];
            const solid = @abs(was[0]) + @abs(was[1]) + @abs(was[2]) > 0.02;
            c.px[i] = before[i];
            if (solid and gone < 0.07) c.px[i] += mix(pale, ember, gone / 0.07) * splat(1.5 * (1 - gone / 0.07));
        }
    }
}

fn ashes(b: Lord) void {
    const s = b.h.s;
    for (0..150) |i| {
        const k: i64 = @intCast(i);
        const high = noise(k, 1, 43);
        const born = 0.10 + 0.50 * (1 - high) + 0.32 * noise(k, 2, 43);
        const age = (b.o.ash - born) * 2.6;
        if (age <= 0 or age > 1.5) continue;
        const wide = 3 + 4.5 * (1 - high);
        const x = b.x + ((noise(k, 3, 43) * 2 - 1) * wide - age * (4 + 9 * noise(k, 4, 43)) + @sin(age * 5 + f(i)) * 0.8) * s;
        const y = b.h.ground - (high * 23 + age * (3 + 8 * noise(k, 5, 43))) * s;
        const v = 1 - age / 1.5;
        const col = if (i % 3 == 0) mix(pale, ember, age) * splat(2.0) else mix(ember, mist, @min(1, age * 1.6)) * splat(0.7);
        b.h.c.glow(x, y, (0.20 + 0.22 * noise(k, 6, 43)) * s, (0.16 + 0.18 * noise(k, 6, 43)) * s, col * splat(v * b.o.power));
    }
}

// -- the small one, and what it brings ------------------------------------------------

fn person(h: Hall, x: f32, size: f32, t: f32, col: V, ghost: bool) void {
    const s = h.s * size * 1.16;
    const Doll = struct {
        x: f32,
        y: f32,
        s: f32,
        c: Canvas,
        fn at(d: @This(), p: P) P {
            return .{ d.x + p[0] * d.s, d.y - p[1] * d.s };
        }
        fn part(d: @This(), comptime n: usize, points: [n]P, top: V, bottom: V) void {
            var out: [n]P = undefined;
            for (points, &out) |p, *q| q.* = d.at(p);
            d.c.shape(&out, top, bottom);
        }
        fn edge(d: @This(), points: []const P, r: f32, v: V) void {
            for (points[1..], points[0 .. points.len - 1]) |q, p| d.c.link(d.at(p), d.at(q), r * d.s, v, v);
        }
    };
    const d: Doll = .{ .x = x, .y = h.ground, .s = s, .c = h.c };
    const sway = 0.22 * @sin(t * 1.7);
    const dark = if (ghost) col * splat(0.20) else col * splat(0.012);
    const top = if (ghost) col * splat(0.34) else dark;
    const rim = col * splat(@as(f32, if (ghost) 0.75 else 0.85));
    d.part(7, .{ .{ -1.0, 0 }, .{ -1.7 - sway, 0.9 }, .{ -1.0, 4.4 }, .{ 0.1, 5.0 }, .{ 0.9, 4.4 }, .{ 0.8, 2.4 }, .{ 0.9, 0 } }, top, dark); // cloak and legs
    d.part(6, .{ .{ -0.55, 4.9 }, .{ -0.6, 5.9 }, .{ 0, 6.4 }, .{ 0.6, 5.9 }, .{ 0.65, 5.2 }, .{ 0.1, 4.7 } }, top, dark); // helm
    d.edge(&.{ .{ 0, 6.4 }, .{ 0.6, 5.9 }, .{ 0.65, 5.2 }, .{ 0.2, 4.9 }, .{ 0.9, 4.4 }, .{ 0.85, 2.4 }, .{ 0.95, 0.1 } }, 0.14, rim);
    d.edge(&.{ .{ -1.0, 4.4 }, .{ -1.7 - sway, 0.9 } }, 0.09, rim * splat(0.3));
    // a sword that has seen better updates
    d.edge(&.{ .{ 0.8, 3.7 }, .{ 1.7, 2.9 } }, 0.24, rim * splat(0.5));
    d.edge(&.{ .{ 1.5, 2.7 }, .{ 4.7, 4.4 + 0.5 * sway } }, 0.13, mix(col, pure, 0.6) * splat(1.25));
    d.edge(&.{ .{ 1.75, 3.35 }, .{ 2.05, 2.55 } }, 0.13, rim);
    if (ghost) h.c.glow(x, h.ground - 3 * s, 3.4 * s, 4.6 * s, col * splat(0.13));
}

const flight = 0.26;

fn spear(b: Lord, o: Spear, hero: f32) void {
    const h = b.h;
    const s = h.s;
    const k = f(o.slot % spears_max);
    const goal = b.at(.{ (noise(@intCast(o.slot), 1, 51) - 0.5) * 5, 8 + 7 * noise(@intCast(o.slot), 2, 51) });
    // a fan above the head, one after the other further out
    const a = -2.75 + 2.25 * (if (o.slot % 2 == 0) k / 2 else 4 + (k - 1) / 2) / 7.0;
    const home: P = .{ hero + 10.5 * @cos(a) * s, h.ground - (6.4 - 10.5 * @sin(a)) * s + 0.35 * @sin(b.o.t * 2 + k) * s };
    const way: P = .{ goal[0] - home[0], goal[1] - home[1] };
    const len = @max(1, std.math.hypot(way[0], way[1]));
    const dir: P = .{ way[0] / len, way[1] / len };
    if (o.thrown) |t| {
        if (t >= flight) return burst(b, goal, t - flight, @intCast(o.slot), false);
        const q = t / flight;
        const p: P = .{ home[0] + way[0] * q * q, home[1] + way[1] * q * q };
        const tail = (5 + 16 * q) * s;
        h.c.beam(.{ p[0] - dir[0] * tail, p[1] - dir[1] * tail }, p, 0.40 * s, splat(0), pale * splat(2.4));
        h.c.glow(p[0], p[1], 2.2 * s, 2.2 * s, gold * splat(1.0));
        return;
    }
    const long = (1.2 + 6.4 * o.part) * s;
    const v = 0.35 + 1.15 * o.part;
    const tip: P = .{ home[0] + dir[0] * long / 2, home[1] + dir[1] * long / 2 };
    const end: P = .{ home[0] - dir[0] * long / 2, home[1] - dir[1] * long / 2 };
    h.c.beam(end, tip, (0.16 + 0.16 * o.part) * s, gold * splat(0.3 * v), pale * splat(1.5 * v));
    h.c.beam(end, tip, 1.3 * s, gold * splat(0.04), gold * splat(0.24 * v));
    h.c.glow(tip[0], tip[1], (0.5 + 0.6 * o.part) * s, (0.5 + 0.6 * o.part) * s, pure * splat(1.3 * v));
}

fn burst(b: Lord, p: P, t: f32, seed: i64, major: bool) void {
    if (t > 0.8) return;
    const s = b.h.s;
    const hot = if (major) pink else gold;
    const v = @exp(-t * 9);
    b.h.c.glow(p[0], p[1], (3 + 12 * t) * s, (3 + 12 * t) * s, hot * splat(1.1 * v));
    b.h.c.glow(p[0], p[1], 1.6 * s, 1.6 * s, pure * splat(2.6 * v));
    b.h.c.glow(p[0], p[1], 13 * s, 0.35 * s, hot * splat(1.4 * v));
    for (0..16) |i| {
        const k: i64 = @intCast(i);
        const life = 0.25 + 0.5 * noise(k, 1, seed + 60);
        if (t > life) continue;
        const a = noise(k, 2, seed + 60) * std.math.tau;
        const go = (8 + 20 * noise(k, 3, seed + 60)) * s;
        const vx = @cos(a) * go;
        const vy = @sin(a) * go - 6 * s;
        const q: P = .{ p[0] + vx * t, p[1] + vy * t + 20 * s * t * t };
        if (q[1] > b.h.ground) continue;
        b.h.c.beam(.{ q[0] - vx * 0.035, q[1] - (vy + 40 * s * t) * 0.035 }, q, 0.16 * s, hot * splat(0.3), mix(hot, pure, 0.6) * splat(2 * (1 - t / life)));
    }
}

const cut_for = 0.42;

/// A crescent across the body, thick in the middle.
fn cut(b: Lord, o: Cut) void {
    if (o.since > 0.9) return;
    const s = b.h.s;
    const seed: i64 = @intCast(o.nr);
    const left = o.nr % 2 == 0;
    const lean = (if (left) @as(f32, 0.55) else -0.55) + (noise(seed, 1, 52) - 0.5) * 0.7;
    const mid = b.at(.{ (noise(seed, 2, 52) - 0.5) * 2, 10.5 + 3 * (noise(seed, 3, 52) - 0.5) });
    const hot = if (o.major) pink else gold;
    const big: f32 = if (o.major) 14.5 else 11.5;
    if (o.since < cut_for) {
        const head = smooth(0, 0.13, o.since);
        const fade = 1 - smooth(0.10, cut_for, o.since);
        const n = 26;
        var before: P = undefined;
        for (0..n + 1) |i| {
            const q = f(i) / n;
            const a = (q - 0.5) * 2.3;
            const u: P = .{ @sin(a) * big, (@cos(a) - 0.72) * big * 0.42 };
            const flip: f32 = if (left) 1 else -1;
            const p: P = .{ mid[0] + (u[0] * @cos(lean) - u[1] * @sin(lean)) * flip * s, mid[1] + (u[0] * @sin(lean) * flip + u[1] * @cos(lean)) * s };
            defer before = p;
            if (i == 0) continue;
            if (q > head) break;
            const body = @sin(q * std.math.pi);
            const v = fade * (0.35 + 0.65 * q);
            b.h.c.link(before, p, (0.15 + 1.9 * body) * s, hot * splat(0.42 * v), hot * splat(0.42 * v));
            b.h.c.link(before, p, (0.08 + 0.62 * body) * s, mix(hot, pure, 0.7) * splat(2.4 * v), mix(hot, pure, 0.7) * splat(2.4 * v));
        }
    }
    if (o.since > 0.07) burst(b, mid, o.since - 0.07, seed, o.major);
}

/// Through everything, from edge to edge. The picture holds its breath.
fn lastCut(b: Lord, t: f32) void {
    if (t > 1.1) return;
    const c = b.h.c;
    const s = b.h.s;
    const go = smooth(0, 0.10, t);
    const v = 1 - smooth(0.22, 1.1, t);
    const mid = b.at(.{ 0, 11.5 });
    const from: P = .{ mid[0] - 40 * s, mid[1] + 10.5 * s };
    const to: P = .{ from[0] + 80 * s * go, from[1] - 21 * s * go };
    c.beam(from, to, (0.25 + 0.5 * v) * s, pale * splat(0.4 * v), pure * splat(3.2 * v));
    c.beam(from, to, 2.6 * s, gold * splat(0.1 * v), gold * splat(0.8 * v));
    burst(b, mid, t, 7, false);
}

/// Sparks in the air, all the time.
fn dust(h: Hall, o: Sight) void {
    const n: usize = 22 + @as(usize, @intFromFloat(30 * std.math.clamp(o.rage, 0, 1)));
    for (0..n) |i| {
        const k: i64 = @intCast(i);
        const life = o.t * (0.10 + 0.13 * noise(k, 1, 71)) * (1 + o.rage) + noise(k, 2, 71);
        const age = life - @floor(life);
        const x = noise(k, whole(life), 72) * h.c.uw + @sin(age * 9 + f(i)) * 1.4 * h.s;
        const y = h.ground * (1.02 - age);
        const v = @sin(age * std.math.pi) * (0.35 + 0.65 * noise(k, 3, 71));
        h.c.glow(x, y, 0.24 * h.s, 0.24 * h.s, mix(gold, ember, @max(o.rage, noise(k, 4, 71))) * splat(1.5 * v * o.power));
    }
}

// -- words -------------------------------------------------------------------------------

/// Darkens a band across the picture and writes into it, as such games do.
/// `in`: 0 to 1, how much of it is there.
pub fn banner(c: Canvas, word: []const u8, below: []const u8, dead: bool, in: f32) void {
    if (in <= 0) return;
    const mid = c.uh * (if (below.len > 0) @as(f32, 0.47) else 0.50);
    const half = c.uh * 0.30;
    for (0..c.h) |y| {
        const d = @abs(c.uy(y) - mid) / half;
        const dim = splat(1 - 0.94 * in * (1 - smooth(0.50, 1.30, d)));
        for (c.row(y)) |*p| p.* *= dim;
    }
    const gap: f32 = 2.3 + 1.1 * in;
    const wide = serif.width(word, gap);
    const size = @min(c.uh * @as(f32, if (dead) 0.044 else if (c.sx < 3) 0.026 else 0.0175), c.uw * 0.86 / @max(1, serif.width(word, 3.4)));
    const y = mid - size * (if (below.len > 0) @as(f32, 7.2) else 5);
    const col = if (dead) blood * splat(1.25) else mix(gold, pale, 0.45) * splat(1.25);
    serif.write(c, word, .{ .x = (c.uw - wide * size) / 2, .y = y, .size = size, .gap = gap, .col = col * splat(in * in), .halo = 0.09 }, null);
    if (below.len == 0) return;
    const small = @min(size * 0.42, c.uw * 0.6 / @max(1, serif.width(below, 4)));
    serif.write(c, below, .{ .x = (c.uw - serif.width(below, 4) * small) / 2, .y = y + size * 13.4, .size = small, .gap = 4, .col = pale * splat(0.95 * in), .halo = 0 }, null);
    const line = y + size * 11.9;
    const reach = @min(c.uw * 0.40, wide * size * 0.5) * in;
    for ([_]f32{ -1, 1 }) |k| c.beam(.{ c.uw / 2, line }, .{ c.uw / 2 + k * reach, line }, 0.09, gold * splat(0.8 * in), splat(0));
}

pub const gate_seconds = 2.5;

/// A wall of fog in a doorway. Whoever goes through it does not come back out the same.
pub fn gate(c: Canvas, t: f32) void {
    const mid = c.uw / 2;
    const s = c.uh / 19;
    const ground = c.uh * 0.93;
    const off = 1 - smooth(2.05, gate_seconds, t);
    const in = smooth(0, 0.35, t) * off;
    const wide = @min(c.uw * 0.40, 36 * s);
    const through = smooth(1.45, 1.75, t);
    const wave = @max(0, t - 1.5);
    for (0..c.h) |y| {
        const uy = c.uy(y);
        if (uy > ground) continue;
        const high = (ground - uy) / ground;
        // a pointed arch, wide and low
        const reach = wide * (if (high < 0.55) 1 else @sqrt(@max(0, 1 - std.math.pow(f32, (high - 0.55) / 0.42, 1.6))));
        for (c.row(y), 0..) |*p, x| {
            const dx = @abs(c.ux(x) - mid);
            if (dx > reach + 9 * s) continue;
            const inside = 1 - smooth(reach - 5 * s, reach, dx);
            const u = (c.ux(x) - mid) / s;
            const v = uy / s;
            // falls like a curtain that somebody breathes on
            const bend = (cloud(u * 0.10, v * 0.12 - t * 0.7, 80) - 0.5) * 2.4;
            const flow = cloud(u * 0.16 + bend * 0.5, v * 0.07 - t * 0.8, 81) * 0.45 + cloud(u * 0.42 + bend, v * 0.11 - t * 1.3, 82) * 0.33 + cloud(u * 1.0 + bend, v * 0.24 - t * 2.1, 83) * 0.22;
            const strand = smooth(0.22, 0.86, flow);
            const ring = @exp(-std.math.pow(f32, (@sqrt(u * u + (v - 13) * (v - 13) * 1.4) - wave * 34) / 2.4, 2)) * smooth(0, 0.05, wave) * @exp(-wave * 2.2);
            const outside = @exp(-@max(0, dx - reach) / (2.6 * s)) * 0.05;
            p.* += (mix(mix(gold, mist, 0.35), pale, strand) * splat(inside * (0.05 + 0.62 * strand * strand) * (0.45 + 0.55 * smooth(0, 0.75, high)) + outside) + pure * splat(ring * inside * 0.9)) * splat(in);
        }
    }
    const size = @min(c.uh * 0.058, c.uw * 0.62 / serif.width("YAYX", 3.4));
    const there = smooth(0.35, 1.25, t) * off;
    const x0 = mid - serif.width("YAYX", 3.4) * size / 2;
    const y0 = c.uh * 0.17;
    const struck = @exp(-@max(0, t - 1.5) * 4) * smooth(1.46, 1.5, t);
    serif.write(c, "YAYX", .{ .x = x0, .y = y0, .size = size, .gap = 3.4, .col = pure * splat(1.5 * there * there), .halo = 0.12 }, mix(pure * splat(there * there), pink * splat(1.7 * off), smooth(1.4, 1.55, t)) * splat(1 + struck));
    if (through < 1) { // walks in, and is gone
        const h: Hall = .{ .c = c, .ground = ground + 0.3 * s * (1 - smooth(0, 1.4, t)), .ex = mid, .ey = 0, .er = 1, .s = s * (1.25 - 0.35 * smooth(0, 1.5, t)) };
        person(h, mid - 21 * s * (1 - smooth(0, 1.45, t)), 1, t * 4, gold * splat((1 - through) * smooth(0, 0.2, t)), false);
    }
    c.beam(.{ mid - wide * 1.3, ground }, .{ mid, ground }, 0.14 * s, splat(0), gold * splat(0.5 * in));
    c.beam(.{ mid, ground }, .{ mid + wide * 1.3, ground }, 0.14 * s, gold * splat(0.5 * in), splat(0));
    c.wet(ground, 0.35, t);
}
