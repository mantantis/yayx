// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! The `nachleuchten` theme: a night ride, as film sees it when the shutter stays
//! open. Every download is a tail light on its way into town, and the skyline is
//! the speed of the line. Every package lights its share of the windows, the hooks
//! are the lamps of a tunnel, and behind it somebody brakes late.

const std = @import("std");
const Allocator = std.mem.Allocator;
const text = @import("text.zig");
const lines = @import("lines.zig");
const theme = @import("theme.zig");
const draw = @import("draw.zig");
const stages = @import("stages.zig");
const light = @import("light.zig");
const Canvas = light.Canvas;
const V = light.V;
const P = light.P;
const splat = light.splat;
const mix = light.mix;
const smooth = light.smooth;
const Ctx = draw.Ctx;
const List = draw.List;
const Rgb = text.Rgb;
const Error = text.Error;
const fmt = text.fmt;
const flt = text.flt;
const lerp = text.lerp;
const rgb = theme.rgb;
const reset = text.reset;

fn noise(a: i64, b: i64, c: i64) f32 {
    return @floatCast(@import("bars.zig").noise(a, b, c));
}

fn f(v: anytype) f32 {
    return @floatFromInt(v);
}

fn frac(v: f32) f32 {
    return v - @floor(v);
}

fn whole(v: f32) i64 {
    return text.int(v);
}

// -- colors as light: more than 1 is brighter than the film can show ------------

const red: V = .{ 1.0, 0.035, 0.09, 0 };
const ember: V = .{ 1.0, 0.28, 0.06, 0 };
const sodium: V = .{ 1.0, 0.52, 0.14, 0 };
const warm: V = .{ 1.0, 0.72, 0.38, 0 };
const cold: V = .{ 0.62, 0.80, 1.0, 0 };
const pink: V = .{ 1.0, 0.0, 0.53, 0 };
const pure: V = .{ 1.0, 0.94, 0.86, 0 };
const haze: V = .{ 0.30, 0.02, 0.09, 0 };

// -- and as text ------------------------------------------------------------------

const ruby = theme.night_red;
const glowing = theme.night_glow;
const ink = rgb(236, 224, 222);
const dim = rgb(158, 132, 134);
const faint = rgb(98, 76, 80);

/// What the theme does on top of its picture. The first three are there from the start.
pub const Fx = struct {
    /// The name, written into the dark with a lamp before a run.
    paint: bool = true,
    /// The hooks have a tunnel of their own.
    tunnel: bool = true,
    /// Out of the tunnel, and on the brakes.
    slide: bool = true,
    rain: bool = false,
    /// Somebody comes the other way.
    traffic: bool = false,
};

// -- the town ---------------------------------------------------------------------

/// Its skyline from left to right, 0 to 1. Outlives the download that built it.
pub const Town = struct {
    pub const n = 48;
    tops: [n]f32,

    /// The one that is there when nothing was downloaded.
    pub fn old() Town {
        var out: Town = undefined;
        for (&out.tops, 0..) |*t, i| {
            const x = f(i) / (n - 1);
            t.* = 0.32 + 0.5 * @exp(-(x - 0.58) * (x - 0.58) * 22) + 0.25 * noise(@intCast(i), 3, 5);
        }
        return out;
    }

    fn at(o: Town, x: f32) f32 {
        return o.tops[@intFromFloat(std.math.clamp(x, 0, 1) * (n - 1))];
    }
};

/// A light that goes on: how long ago, and whether it is a large one.
pub const Lamp = struct { since: ?f32 = null, major: bool = false };

/// A vehicle and how far it has come.
pub const Car = struct { at: f32, lane: f32, col: V = red, bright: f32 = 1 };

pub const Sight = struct {
    t: f32,
    /// How far we have come, and how fast we are, 0 to 1.
    way: f32 = 0,
    speed: f32 = 0.5,
    town: Town,
    /// How much of the town is there, from the left.
    built: f32 = 1,
    lamps: []const Lamp = &.{},
    cars: []const Car = &.{},
    /// What is left on the film of those who are through, 0 to 1.
    trace: f32 = 0,
    /// 0 to 1: everything is dimmed when something else takes the stage.
    power: f32 = 1,
    rain: bool = false,
    traffic: bool = false,
    /// Without it there is nothing but wet asphalt in front of the town.
    road: bool = true,
};

const horizon = 0.60;

const Road = struct {
    c: Canvas,
    y0: f32,

    fn of(c: Canvas) Road {
        return .{ .c = c, .y0 = c.uh * horizon };
    }

    /// Middle and half width where the road is `q` near, 0 at the horizon and 1 at our feet.
    fn mid(r: Road, q: f32) f32 {
        const s = @sqrt(@max(0, q));
        return r.c.uw * (0.5 + 0.30 * @sin(4.3 * s) * s * (0.55 + 0.45 * s));
    }

    fn half(r: Road, q: f32) f32 {
        return r.c.uw * 0.21 * q + 0.12;
    }

    fn y(r: Road, q: f32) f32 {
        return r.y0 + (r.c.uh - r.y0) * q;
    }

    /// Progress to nearness. Even steps look even enough, and the start is not off the picture.
    fn near(at: f32) f32 {
        const left = 1 - std.math.clamp(at, 0, 1);
        return 0.012 + 0.80 * left * @sqrt(left);
    }
};

pub fn city(c: Canvas, o: Sight) void {
    const r: Road = .of(c);
    const y0 = r.y0;
    const pw = splat(o.power);

    // the sky over a town is never dark
    for (0..@intFromFloat(@min(f(c.h), y0 * c.sy))) |y| {
        const up = (y0 - c.uy(y)) / y0;
        const v = @exp(-up * 4.2) * (0.42 + 0.30 * o.speed) + 0.012;
        for (c.row(y), 0..) |*p, x| {
            const u = c.ux(x) / c.uw;
            const off = (u - 0.52) * 2.1;
            const there = smooth(-0.08, 0.05, o.built - u);
            p.* += haze * splat(v * @exp(-off * off) * (0.25 + 0.75 * there)) * pw;
        }
    }
    houses(c, o, y0, true);
    houses(c, o, y0, false);

    // the horizon, and what the wet asphalt makes of the lights above it
    const deep = c.uh - y0;
    const mirror = c.a.alloc(V, c.w) catch return;
    const from: usize = @intFromFloat(@min(f(c.h), y0 * c.sy));
    for (mirror, 0..) |*m, x| {
        var sum = splat(0);
        for (from / 3..from) |y| sum += c.px[y * c.w + x];
        m.* = sum / splat(@max(1, f(from - from / 3)));
    }
    for (from..c.h) |y| {
        const down = (c.uy(y) - y0) / deep;
        const ripple = 0.55 + 0.45 * @sin(down * down * 60 + 9 * down - o.way * 0.7);
        const fade = 1.5 * @exp(-down * 5) * ripple;
        const shift: i64 = whole(@sin(down * 70 - o.way * 1.3) * down * 1.6 * c.sx);
        for (c.row(y), 0..) |*p, x| {
            const at: usize = @intCast(std.math.clamp(@as(i64, @intCast(x)) + shift, 0, @as(i64, @intCast(c.w - 1))));
            p.* += mirror[at] * splat(fade);
        }
    }
    c.beam(.{ 0, y0 }, .{ c.uw, y0 }, 0.16, haze * splat(0.9) * pw, haze * splat(0.9) * pw);

    if (o.road) road(c, r, o);
    if (o.rain) rain(c, o.t, o.speed, o.power);
}

/// Two rows of them, the far one only a shadow.
fn houses(c: Canvas, o: Sight, y0: f32, far: bool) void {
    const seed: i64 = if (far) 400 else 0;
    var x: f32 = -1.5;
    var i: i64 = 0;
    while (x < c.uw) : (i += 1) {
        const wide = if (far) 2.5 + 4 * noise(i, 1, seed) else 2.6 + 3.8 * noise(i, 1, seed);
        const gap = if (far) 0 else 1.6 * noise(i, 2, seed) * noise(i, 8, seed);
        const mid = (x + wide / 2) / c.uw;
        const there = smooth(0, 0.05, o.built - mid);
        const own = 0.45 + 0.55 * noise(i, 3, seed);
        const high = @max(0.7, y0 * 0.90 * o.town.at(mid) * own * (if (far) @as(f32, 0.82) else 1)) * there;
        const top = y0 - high;
        defer x += wide + gap;
        if (there <= 0) continue;
        const dusk = if (far) haze * splat(0.16) else haze * splat(0.045);
        c.shape(&.{ .{ x, y0 }, .{ x, top }, .{ x + wide, top }, .{ x + wide, y0 } }, dusk * splat(o.power), haze * splat(if (far) 0.42 else 0.10) * splat(o.power));
        if (far) continue;
        // the edge that catches the light
        c.beam(.{ x + 0.1, top }, .{ x + wide - 0.1, top }, 0.11, haze * splat(1.4 * o.power), haze * splat(0.5 * o.power));
        windows(c, o, i, x, top, wide, high);
        if (noise(i, 4, 9) > 0.72 and high > y0 * 0.45) { // a mast with its warning light
            const tip = top - 1.2 - 2 * noise(i, 5, 9);
            c.beam(.{ x + wide / 2, top }, .{ x + wide / 2, tip }, 0.07, haze * splat(1.2), haze * splat(0.8));
            const beat = 0.35 + 0.65 * smooth(0.55, 0.95, @sin(o.t * 2.6 + f(i)));
            c.glow(x + wide / 2, tip, 0.55, 0.55, red * splat(1.6 * beat * o.power));
        }
    }
}

const pane_w = 1.0;
const pane_h = 1.25;

fn windows(c: Canvas, o: Sight, i: i64, x: f32, top: f32, wide: f32, high: f32) void {
    const across: usize = @intFromFloat(@max(0, (wide - 0.5) / pane_w));
    const down: usize = @intFromFloat(@max(0, (high - 0.6) / pane_h));
    const left = x + (wide - f(across) * pane_w) / 2;
    for (0..down) |r| for (0..across) |k| {
        const nr = @as(i64, @intCast(r * 16 + k));
        if (noise(i, nr, 31) > 0.66) continue; // somebody sleeps
        const cx = left + (f(k) + 0.5) * pane_w;
        const cy = top + 0.5 + (f(r) + 0.5) * pane_h;
        const lamp: Lamp = if (o.lamps.len > 0) o.lamps[@min(o.lamps.len - 1, @as(usize, @intFromFloat(noise(i, nr, 33) * f(o.lamps.len))))] else .{};
        const own = noise(i, nr, 35);
        var col = if (own < 0.70) warm else if (own < 0.88) sodium else cold;
        var v: f32 = 0.028; // unlit, but there
        if (lamp.since) |s| {
            const born = s - 0.55 * noise(i, nr, 37); // not all at once
            if (born > 0) {
                v = (0.42 + 0.38 * noise(i, nr, 39)) * (1 + 3.4 * @exp(-born * 2.6));
                if (lamp.major and own < 0.6) col = pink;
                if (noise(i, nr, whole(o.t * 2.5)) > 0.992) v *= 0.4;
            }
        }
        const light_ = col * splat(v * o.power);
        c.box(cx - 0.29, cy - 0.36, cx + 0.29, cy + 0.36, light_);
        if (v > 0.6) c.glow(cx, cy, 1.5, 1.5, light_ * splat(0.16));
    };
}

fn road(c: Canvas, r: Road, o: Sight) void {
    const from: usize = @intFromFloat(@min(f(c.h), r.y0 * c.sy + 0.5));
    const pw = splat(o.power);
    for (from..c.h) |y| {
        const q = (c.uy(y) - r.y0) / (c.uh - r.y0);
        if (q <= 0.004) continue;
        const mid = r.mid(q);
        const hw = r.half(q);
        const slope = @abs(r.mid(q + 0.004) - r.mid(q - 0.004)) / (0.008 * (c.uh - r.y0));
        const lean = @sqrt(1 + slope * slope);
        const z = 1 / (q + 0.035); // how far away
        // edges, lane marks, and a glow of everything on the way
        const wide = 0.05 + 0.55 * q;
        streak(c, y, mid - hw * 1.04, wide * 0.55 * lean, cold * splat(0.10 + 0.05 * q) * pw);
        streak(c, y, mid + hw * 1.04, wide * 0.55 * lean, cold * splat(0.10 + 0.05 * q) * pw);
        if (frac(z * 0.55 + o.way * 0.55) < 0.42) for ([_]f32{ -0.02, 0.48 }) |lane| streak(c, y, mid + hw * lane, wide * 0.5 * lean, pure * splat(0.16 + 0.10 * q) * pw);
        const residue = o.trace * (0.30 + 0.10 * @sin(z * 0.9 + o.way));
        if (residue > 0) for ([_]f32{ 0.16, 0.30, 0.64, 0.80 }) |lane| {
            streak(c, y, mid + hw * lane, (0.10 + 0.55 * q) * lean, red * splat(residue) * pw);
        };
        for (o.cars) |car| {
            const head = Road.near(car.at);
            if (q < head) continue;
            const behind = (q - head) / (q + 0.10); // on the film, not on the road
            const v = car.bright * (0.16 + 1.15 * @exp(-behind * 5.5)) * (0.86 + 0.14 * @sin(z * 2.2 + o.way * 2 + car.lane * 40));
            const x = mid + hw * car.lane;
            const gauge = hw * 0.055; // two lamps, two lines
            for ([_]f32{ -1, 1 }) |side| {
                streak(c, y, x + side * gauge, (0.10 + 0.42 * q) * lean, car.col * splat(v) * pw);
            }
            streak(c, y, x, (0.5 + 5.5 * q) * lean, car.col * splat(v * 0.13) * pw);
        }
        if (o.traffic) for ([_]f32{ -0.34, -0.46, -0.78 }, 0..) |lane, k| {
            const seed: i64 = @intCast(k);
            const run = z * 0.16 - o.t * (0.9 + 0.3 * noise(seed, 1, 71)) + 7 * noise(seed, 2, 71);
            const there = smooth(0.35, 0.75, noise(whole(@floor(run)), seed, 73)) * smooth(0, 0.08, frac(run)) * smooth(1, 0.35, frac(run));
            if (there > 0) {
                streak(c, y, mid + hw * lane, (0.08 + 0.45 * q) * lean, mix(pure, cold, 0.3) * splat(0.9 * there) * pw);
                streak(c, y, mid + hw * lane, (0.5 + 4 * q) * lean, warm * splat(0.10 * there) * pw);
            }
        };
    }
    // street lamps, coming towards us
    const every = 2.6;
    const first = frac(o.way * 0.55 / every) * every;
    var k: f32 = 26;
    while (k >= 0) : (k -= 1) {
        const z = 0.95 + (k + 1) * every - first;
        const q = 1 / z - 0.035;
        if (q <= 0.006 or q > 1.25) continue;
        const x = r.mid(@min(1.1, q)) + r.half(q) * 1.22;
        const y = r.y(q);
        const tall = 19 * q;
        const v = o.power * smooth(0.006, 0.03, q) * (1 - smooth(0.6, 1.2, q));
        c.beam(.{ x, y }, .{ x, y - tall }, 0.05 + 0.16 * q, haze * splat(0.5 * v), sodium * splat(0.16 * v));
        const lx = x - 3.2 * q;
        c.beam(.{ x, y - tall }, .{ lx, y - tall - 0.5 * q }, 0.05 + 0.14 * q, sodium * splat(0.2 * v), sodium * splat(0.5 * v));
        const stretch = 1 + 1.6 * o.speed * q; // the shutter is open
        c.glow(lx, y - tall, 0.22 + 1.2 * q * stretch, 0.2 + 0.6 * q, mix(sodium, pure, 0.3) * splat(1.7 * v));
        c.glow(lx, y - tall, 0.6 + 5 * q * stretch, 0.6 + 4 * q, sodium * splat(0.15 * v));
        c.glow(lx - 2 * q, y, 0.6 + 7 * q, 0.15 + 1.1 * q, sodium * splat(0.13 * v));
    }
    for (o.cars) |car| tail(c, r, car, o.power);
}

/// Adds a soft stripe to one row.
fn streak(c: Canvas, y: usize, cx: f32, half: f32, col: V) void {
    const r = @max(half, 0.7 / c.sx);
    const thin = @min(1, half / r); // thinner than a pixel is dimmer than one
    const xs = Canvas.span(cx - r, cx + r, c.sx, c.w);
    const line = c.row(y);
    for (xs[0]..xs[1]) |x| {
        const d = (c.ux(x) - cx) / r;
        const v = 1 - d * d;
        if (v > 0) line[x] += col * splat(v * v * thin);
    }
}

/// The lamps themselves, with whoever sits in front of them while near enough.
fn tail(c: Canvas, r: Road, car: Car, power: f32) void {
    const q = Road.near(car.at);
    const x = r.mid(q) + r.half(q) * car.lane;
    const y = r.y(q);
    const gauge = @max(0.12, r.half(q) * 0.055);
    const s = 7.5 * q; // height of it all
    const v = car.bright * power;
    if (q > 0.10) {
        const dark = haze * splat(0.05);
        const rim = haze * splat(0.5 * v);
        c.shape(&.{ .{ x - 0.15 * s, y }, .{ x - 0.21 * s, y - 0.34 * s }, .{ x - 0.12 * s, y - 0.55 * s }, .{ x + 0.12 * s, y - 0.55 * s }, .{ x + 0.21 * s, y - 0.34 * s }, .{ x + 0.15 * s, y } }, rim, dark);
        c.shape(&.{ .{ x - 0.17 * s, y - 0.5 * s }, .{ x - 0.21 * s, y - 0.72 * s }, .{ x - 0.09 * s, y - 0.86 * s }, .{ x + 0.09 * s, y - 0.86 * s }, .{ x + 0.21 * s, y - 0.72 * s }, .{ x + 0.17 * s, y - 0.5 * s } }, rim, dark);
        c.shape(&.{ .{ x - 0.08 * s, y - 0.84 * s }, .{ x - 0.10 * s, y - 1.0 * s }, .{ x, y - 1.1 * s }, .{ x + 0.10 * s, y - 1.0 * s }, .{ x + 0.08 * s, y - 0.84 * s } }, rim, dark);
    }
    const lamp = y - 0.42 * s;
    c.beam(.{ x - gauge, lamp }, .{ x + gauge, lamp }, 0.14 + 0.55 * q, car.col * splat(2.6 * v), car.col * splat(2.6 * v));
    c.beam(.{ x - gauge * 0.7, lamp }, .{ x + gauge * 0.7, lamp }, 0.07 + 0.2 * q, pure * splat(1.3 * v), pure * splat(1.3 * v));
    c.glow(x, lamp, 0.9 + 7 * q, 0.7 + 4.5 * q, car.col * splat(0.5 * v));
    c.glow(x, lamp, 3 + 20 * q, 0.14 + 0.35 * q, car.col * splat(0.55 * v)); // the lens draws a line across it
}

fn rain(c: Canvas, t: f32, speed: f32, power: f32) void {
    for (0..90) |i| {
        const k: i64 = @intCast(i);
        const near = 0.3 + 0.7 * noise(k, 1, 91);
        const run = t * (1.5 + 1.2 * near) + noise(k, 2, 91);
        const y = frac(run) * (c.uh + 6) - 3;
        const x = noise(k, whole(@floor(run)), 93) * (c.uw + 20) - 10;
        const long = 1.2 + 2.6 * near;
        const drift = 0.25 + 0.6 * speed;
        c.beam(.{ x, y }, .{ x - drift * long, y + long }, 0.05 + 0.05 * near, cold * splat(0.02), cold * splat(0.26 * near * power));
    }
}

// -- the tunnel -----------------------------------------------------------------

pub const Hook = enum { waiting, busy, done, failed };

pub const Tube = struct {
    t: f32,
    way: f32,
    hooks: []const Hook,
    /// How much of it lies behind us.
    part: f32,
    /// 0 to 1: how far its mouth has come over us.
    open: f32 = 1,
};

pub fn tunnel(c: Canvas, o: Tube) void {
    const cx = c.uw * (0.5 + 0.02 * @sin(o.t * 0.6));
    const cy = c.uh * 0.50;
    const b = c.uh * 0.055;
    const a = b * 1.9;
    const r_max = @max(c.uw * 0.5 / a, cy / b);
    const mouth = 0.6 + r_max * 1.25 * o.open * o.open;
    const n: i64 = @intCast(@max(1, o.hooks.len));
    for (0..c.h) |y| {
        const ny = (c.uy(y) - cy) / b;
        const line = c.row(y);
        for (line, 0..) |*p, x| {
            const nx = (c.ux(x) - cx) / a;
            const x2 = nx * nx;
            const y2 = ny * ny;
            const r = @sqrt(@sqrt(x2 * x2 + y2 * y2));
            if (o.open < 1 and r > mouth) {
                if (r < mouth * 1.07) p.* = sodium * splat(0.55); // the rim of the portal
                continue;
            }
            if (r < 0.62) {
                p.* = splat(0);
                continue;
            }
            const z = 22 / r; // depth
            const near = @min(1, r * 0.16);
            const u = nx / r; // -1..1 across, both on the ceiling and on the floor
            const w = ny / r;
            const s = z * 0.62 + o.way;
            const ring = whole(@floor(s));
            const in = s - @floor(s);
            const hook = if (o.hooks.len > 0) o.hooks[@intCast(@mod(ring, n))] else Hook.waiting;
            const beat = 0.5 + 0.5 * @sin(o.t * 9);
            const col, const v: f32 = switch (hook) {
                .waiting => .{ haze, 0.55 },
                .busy => .{ pure, 0.55 + 0.6 * beat },
                .done => .{ mix(ember, sodium, 0.45), 1.0 },
                .failed => .{ pink, 1.2 },
            };
            const air = @min(1, 0.10 + 1.5 * near) * smooth(0.6, 1.6, r);
            var out = splat(0);
            const spread = 0.5 + 0.5 * @cos((in - 0.25) * 2 * std.math.pi);
            if (w < 0 or @abs(u) > 0.985) { // walls and ceiling
                const lamps = @abs(@abs(u) - 0.52);
                if (w < 0 and lamps < 0.055 and in < 0.5) {
                    out = col * splat(2.6 * v * air);
                } else {
                    const fall = @exp(-lamps * 3.0) * 0.42 + 0.05;
                    out = col * splat(fall * v * air * (0.25 + 0.75 * spread));
                    if (in > 0.96) out = out * splat(0.4); // the joint between two rings
                    const side = @abs(w - 0.30) * 40;
                    if (side < 1) out += red * splat((1 - side) * 0.9 * air); // a line of light on either side
                }
            } else { // the road, wet as well
                const lamps = @abs(@abs(u) - 0.52);
                const shine = @exp(-lamps * 9) * 0.42 + 0.03;
                out = col * splat(shine * v * air * @max(0.1, spread));
                if (@abs(u) < 0.014 + 0.004 * near and in < 0.45) out += pure * splat(0.32 * air);
                for ([_]f32{ 0.20, 0.27, 0.36, 0.43, -0.24, -0.31 }, 0..) |lane, k| {
                    const d = @abs(u - lane) * 70;
                    if (d < 1) out += (if (k < 4) red else ember) * splat((1 - d) * (0.55 + 0.45 * @sin(s * 0.8 + f(k) * 2)) * 0.9 * air);
                }
            }
            p.* = out;
        }
    }
    // the way out, larger with every hook
    const exit = (0.5 + 2.6 * o.part * o.part) * smooth(0.4, 1, o.open);
    c.glow(cx, cy, a * exit * 1.3, b * exit * 1.6, pure * splat(1.9));
    c.glow(cx, cy, a * exit * 4, b * exit * 4, mix(cold, pure, 0.5) * splat(0.35));
    c.glow(cx + a * 0.25, cy + b * 0.85, 1.7, 0.45, red * splat(2.2)); // the one ahead of us
    c.glow(cx + a * 0.25, cy + b * 0.85, 9, 0.22, red * splat(0.6));
}

// -- light painting ----------------------------------------------------------------

/// The way of the lamp for one character, on a grid of 4 by 6.
fn strokes(ch: u8) []const []const P {
    return switch (ch) {
        '0' => &.{&.{ .{ 0, 1 }, .{ 1, 0 }, .{ 3, 0 }, .{ 4, 1 }, .{ 4, 5 }, .{ 3, 6 }, .{ 1, 6 }, .{ 0, 5 }, .{ 0, 1 } }},
        '1' => &.{&.{ .{ 0.7, 1.4 }, .{ 2.2, 0 }, .{ 2.2, 6 } }},
        '2' => &.{&.{ .{ 0, 1.2 }, .{ 1, 0 }, .{ 3, 0 }, .{ 4, 1 }, .{ 4, 2.2 }, .{ 0, 6 }, .{ 4, 6 } }},
        '3' => &.{&.{ .{ 0, 0.8 }, .{ 1, 0 }, .{ 3, 0 }, .{ 4, 1 }, .{ 4, 2 }, .{ 3, 2.9 }, .{ 1.6, 2.9 }, .{ 3, 2.9 }, .{ 4, 3.9 }, .{ 4, 5 }, .{ 3, 6 }, .{ 1, 6 }, .{ 0, 5.2 } }},
        '4' => &.{&.{ .{ 3, 6 }, .{ 3, 0 }, .{ 0, 4.2 }, .{ 4, 4.2 } }},
        '5' => &.{&.{ .{ 3.8, 0 }, .{ 0.2, 0 }, .{ 0, 2.6 }, .{ 3, 2.6 }, .{ 4, 3.6 }, .{ 4, 5 }, .{ 3, 6 }, .{ 0, 6 } }},
        '6' => &.{&.{ .{ 3.4, 0 }, .{ 1.2, 0 }, .{ 0, 1.4 }, .{ 0, 5 }, .{ 1, 6 }, .{ 3, 6 }, .{ 4, 5 }, .{ 4, 3.8 }, .{ 3, 2.8 }, .{ 0.2, 2.8 } }},
        '7' => &.{&.{ .{ 0, 0 }, .{ 4, 0 }, .{ 1.4, 6 } }},
        '8' => &.{&.{ .{ 1, 2.9 }, .{ 0, 2 }, .{ 0, 1 }, .{ 1, 0 }, .{ 3, 0 }, .{ 4, 1 }, .{ 4, 2 }, .{ 3, 2.9 }, .{ 1, 2.9 }, .{ 0, 3.9 }, .{ 0, 5 }, .{ 1, 6 }, .{ 3, 6 }, .{ 4, 5 }, .{ 4, 3.9 }, .{ 3, 2.9 } }},
        '9' => &.{&.{ .{ 3.8, 3.2 }, .{ 1, 3.2 }, .{ 0, 2.2 }, .{ 0, 1 }, .{ 1, 0 }, .{ 3, 0 }, .{ 4, 1 }, .{ 4, 4.6 }, .{ 2.8, 6 }, .{ 0.6, 6 } }},
        '.' => &.{&.{ .{ 0.2, 5.8 }, .{ 0.2, 6 } }},
        'Y' => &.{&.{ .{ 0, 0 }, .{ 2, 3 }, .{ 4, 0 }, .{ 2, 3 }, .{ 2, 6 } }},
        'A' => &.{&.{ .{ 0, 6 }, .{ 2, 0 }, .{ 4, 6 }, .{ 3.3, 4 }, .{ 0.7, 4 } }},
        'X' => &.{ &.{ .{ 0, 0 }, .{ 4, 6 } }, &.{ .{ 4, 0 }, .{ 0, 6 } } },
        else => &.{},
    };
}

fn advance(ch: u8) f32 {
    return if (ch == '.') 1.9 else 5.7;
}

fn lettersWide(word: []const u8) f32 {
    var out: f32 = -1.7;
    for (word) |ch| out += advance(ch);
    return out;
}

const Hand = struct {
    x: f32,
    y: f32,
    /// Units per step of the grid.
    size: f32,
    /// How many characters are written, with a part of the next.
    done: f32,
    col: V = red,
    v: f32 = 1,
    /// The hand moves on while the shutter is still open.
    pull: f32 = 0,
};

fn write(c: Canvas, word: []const u8, o: Hand) void {
    var x = o.x;
    for (word, 0..) |ch, nr| {
        defer x += advance(ch) * o.size;
        const part = std.math.clamp(o.done - f(nr), 0, 1);
        if (part <= 0) return;
        const col = if (ch == 'X') pink else o.col;
        const list = strokes(ch);
        var all: f32 = 0;
        for (list) |s| for (s[1..], s[0 .. s.len - 1]) |b, a| {
            all += std.math.hypot(b[0] - a[0], b[1] - a[1]);
        };
        var left = all * part;
        const cooling = @exp(-@max(0, o.done - f(nr) - 1) * 1.1); // still white where it has just been
        for (list) |s| for (s[1..], s[0 .. s.len - 1]) |b, a| {
            if (left <= 0) break;
            const len = std.math.hypot(b[0] - a[0], b[1] - a[1]);
            const go = @min(1, left / @max(1e-3, len));
            left -= len;
            const from: P = .{ x + a[0] * o.size, o.y + a[1] * o.size };
            const to: P = .{ x + (a[0] + (b[0] - a[0]) * go) * o.size, o.y + (a[1] + (b[1] - a[1]) * go) * o.size };
            const thick = 0.16 + 0.12 * o.size;
            c.link(from, to, thick * 5, col * splat(0.22 * o.v), col * splat(0.22 * o.v));
            c.link(from, to, thick, col * splat(1.7 * o.v), col * splat(1.7 * o.v));
            c.link(from, to, thick * 0.45, pure * splat((0.35 + 0.8 * cooling) * o.v), pure * splat((0.35 + 0.8 * cooling) * o.v));
            if (o.pull > 0) for ([_]P{ from, to }) |p| c.beam(p, .{ p[0] + o.pull * (6 + 0.35 * p[0]), p[1] }, thick * 0.8, col * splat(0.8 * o.v), splat(0));
            if (part < 1 and go < 1 and left <= 0) { // the lamp itself
                c.glow(to[0], to[1], 2.6, 2.6, col * splat(0.9 * o.v));
                c.glow(to[0], to[1], 0.9, 0.9, pure * splat(2.4 * o.v));
                c.glow(to[0], to[1], 13, 0.3, col * splat(0.8 * o.v));
            }
        };
    }
}

/// What stands above `y0` shows once more in the wet ground below it.
fn wet(c: Canvas, y0: f32, strong: f32, t: f32) void {
    const from: usize = @intFromFloat(std.math.clamp(y0 * c.sy, 0, f(c.h)));
    for (from..c.h) |y| {
        const down = (c.uy(y) - y0);
        const above = y0 - down * 1.25;
        if (above <= 0) break;
        const src = c.row(@intFromFloat(above * c.sy));
        const shift: i64 = whole(@sin(down * 2.1 + t * 1.1) * down * 0.16 * c.sx);
        const v = splat(strong * @exp(-down * 0.17));
        for (c.row(y), 0..) |*p, x| {
            const at: usize = @intCast(std.math.clamp(@as(i64, @intCast(x)) + shift, 0, @as(i64, @intCast(c.w - 1))));
            p.* += src[at] * v;
        }
    }
}

pub const paint_seconds = 2.5;
const paint_rows = 9;

/// Somebody writes the name into the dark with a tail light. The X takes two strokes.
pub fn paint(c: Canvas, t: f32) void {
    const size = @min(c.uh * 0.105, c.uw / (lettersWide("YAYX") + 5));
    const x = (c.uw - lettersWide("YAYX") * size) / 2;
    const y = c.uh * 0.10;
    const ground = y + 6 * size + 0.9;
    const off = smooth(2.0, paint_seconds, t);
    const done = smooth(0.05, 1.25, t) * 3 + smooth(1.30, 1.5, t);
    write(c, "YAYX", .{ .x = x + off * off * c.uw * 0.35, .y = y, .size = size, .done = done, .v = 1 - off, .pull = off * 6 });
    const hit = @exp(-(t - 1.52) * (t - 1.52) * 130) + 0.6 * smooth(1.5, 1.52, t) * @exp(-@max(0, t - 1.52) * 6);
    const cx = x + (3 * 5.7 + 2) * size;
    c.glow(cx, y + 3 * size, 26, 0.5, pink * splat(1.6 * hit));
    c.glow(cx, y + 3 * size, 14, 9, pink * splat(0.28 * hit));
    c.beam(.{ 0, ground }, .{ c.uw, ground }, 0.14, haze * splat(0.8 * (1 - off)), haze * splat(0.8 * (1 - off)));
    wet(c, ground, 0.42, t);
}

// -- the end of the ride ---------------------------------------------------------------

/// The machine seen from its side, one unit about a hand wide. Its middle on the ground is 0, 0.
const Bike = struct {
    c: Canvas,
    x: f32,
    y: f32,
    s: f32,
    /// How far its nose is up, in radians.
    turn: f32,

    fn at(b: Bike, p: P) P {
        const co = @cos(b.turn);
        const si = @sin(b.turn);
        const x = p[0] - 7.1; // it stands on its front wheel
        return .{ b.x + (7.1 + x * co - p[1] * si) * b.s, b.y - (x * si + p[1] * co) * b.s };
    }

    fn part(b: Bike, comptime n: usize, points: [n]P, top: V, bottom: V) void {
        var out: [n]P = undefined;
        for (points, &out) |p, *o| o.* = b.at(p);
        b.c.shape(&out, top, bottom);
    }

    fn edge(b: Bike, points: []const P, r: f32, col: V) void {
        for (points[1..], points[0 .. points.len - 1]) |q, p| b.c.link(b.at(p), b.at(q), r * b.s, col, col);
    }

    fn wheel(b: Bike, p: P, v: f32) void {
        const n = 20;
        var ring: [n]P = undefined;
        for (&ring, 0..) |*o, i| {
            const a = f(i) * std.math.tau / n;
            o.* = .{ p[0] + 2.25 * @cos(a), p[1] + 2.25 * @sin(a) };
        }
        b.part(n, ring, haze * splat(0.10), splat(0.002));
        for (0..n) |i| {
            const a = f(i) * std.math.tau / n;
            const lit = 0.25 + 0.75 * smooth(-0.2, 1, @sin(a + 0.5));
            const q = ring[(i + 1) % n];
            b.edge(&.{ .{ p[0] + (ring[i][0] - p[0]) * 0.80, p[1] + (ring[i][1] - p[1]) * 0.80 }, .{ p[0] + (q[0] - p[0]) * 0.80, p[1] + (q[1] - p[1]) * 0.80 } }, 0.24, red * splat(1.25 * lit * v));
        }
        b.c.glow(b.at(p)[0], b.at(p)[1], 0.5 * b.s, 0.5 * b.s, pure * splat(0.5 * v));
    }

    fn ride(b: Bike, v: f32) void {
        const dark = haze * splat(0.03);
        b.wheel(.{ -6.7, 2.25 }, v);
        b.wheel(.{ 7.1, 2.25 }, v);
        // rider: the far leg, back, arm, helmet
        b.part(6, .{ .{ -3.4, 4.6 }, .{ -3.7, 6.3 }, .{ -1.7, 8.7 }, .{ 0.3, 8.6 }, .{ 0.5, 7.0 }, .{ -0.6, 4.6 } }, haze * splat(0.30), dark);
        b.part(4, .{ .{ -0.4, 8.3 }, .{ 0.5, 7.6 }, .{ 3.9, 6.6 }, .{ 3.6, 5.9 } }, haze * splat(0.24), dark);
        b.part(8, .{ .{ -0.7, 8.9 }, .{ -0.9, 10.0 }, .{ -0.2, 10.9 }, .{ 0.9, 11.0 }, .{ 1.7, 10.4 }, .{ 1.8, 9.5 }, .{ 1.2, 8.8 }, .{ 0.2, 8.6 } }, haze * splat(0.5), dark);
        b.edge(&.{ .{ -3.7, 6.3 }, .{ -1.7, 8.7 }, .{ -0.8, 9.0 }, .{ -0.9, 10.0 }, .{ -0.2, 10.9 }, .{ 0.9, 11.0 } }, 0.16, red * splat(0.55 * v));
        b.edge(&.{ .{ 1.0, 10.1 }, .{ 1.8, 9.8 } }, 0.26, cold * splat(0.8 * v));
        // body: long, low, with a nose that reaches over the front wheel
        b.part(13, .{ .{ -9.6, 5.6 }, .{ -7.2, 6.1 }, .{ -3.8, 4.7 }, .{ -0.2, 4.8 }, .{ 2.4, 6.5 }, .{ 5.8, 6.3 }, .{ 9.4, 4.2 }, .{ 9.9, 3.3 }, .{ 6.2, 4.7 }, .{ 4.2, 1.2 }, .{ -3.2, 0.9 }, .{ -4.3, 3.0 }, .{ -8.6, 4.8 } }, red * splat(0.62 * v), red * splat(0.05 * v));
        b.part(4, .{ .{ 1.6, 6.3 }, .{ 2.9, 8.5 }, .{ 5.0, 7.5 }, .{ 6.6, 6.0 } }, cold * splat(0.16 * v), red * splat(0.10 * v)); // glass
        b.edge(&.{ .{ 2.9, 8.5 }, .{ 5.0, 7.5 }, .{ 6.6, 6.0 }, .{ 9.4, 4.2 } }, 0.15, cold * splat(0.7 * v));
        b.edge(&.{ .{ -9.6, 5.6 }, .{ -7.2, 6.1 }, .{ -3.8, 4.7 }, .{ -0.2, 4.8 }, .{ 2.4, 6.5 } }, 0.15, mix(red, pure, 0.35) * splat(0.9 * v));
        b.edge(&.{ .{ -3.0, 1.1 }, .{ 4.0, 1.4 } }, 0.14, ember * splat(0.7 * v));
        b.edge(&.{ .{ -2.4, 2.9 }, .{ 3.9, 3.2 } }, 0.10, red * splat(0.9 * v));
        // the near leg, foot on the ground
        b.part(6, .{ .{ -2.6, 5.4 }, .{ -0.8, 5.3 }, .{ 1.7, 3.5 }, .{ 2.4, 0.2 }, .{ 0.7, 0.2 }, .{ 0.0, 2.9 } }, haze * splat(0.34), dark);
        b.edge(&.{ .{ -2.6, 5.4 }, .{ -0.8, 5.3 }, .{ 1.7, 3.5 }, .{ 2.4, 0.4 } }, 0.13, red * splat(0.5 * v));
        // lamps
        const back = b.at(.{ -9.4, 5.3 });
        b.c.glow(back[0], back[1], 1.1 * b.s, 0.8 * b.s, red * splat(2.4 * v));
        b.c.glow(back[0], back[1], 5 * b.s, 3.4 * b.s, red * splat(0.45 * v));
        const front = b.at(.{ 9.7, 3.8 });
        b.c.glow(front[0], front[1], 1.0 * b.s, 0.7 * b.s, pure * splat(2.6 * v));
        b.c.glow(front[0], front[1], 9 * b.s, 0.28 * b.s, cold * splat(0.9 * v));
        const far = b.at(.{ 24, 1.2 });
        b.c.beam(front, far, 1.1 * b.s, cold * splat(0.34 * v), splat(0));
    }
};

pub const Slide = struct {
    /// Seconds since the tunnel let go of us.
    t: f32,
    /// The clock of everything that goes on regardless.
    clock: f32,
    town: Town,
    lamps: []const Lamp,
    /// What is written into the sky, for example the new kernel.
    word: []const u8,
    /// Straight out of the tunnel, into the light.
    dazzled: bool = true,
    rain: bool = false,
};

/// Everything has come to rest from here on.
pub const slide_seconds = 3.6;

pub fn slide(c: Canvas, o: Slide) void {
    const t = o.t;
    city(c, .{ .t = o.clock, .speed = 0.2, .town = o.town, .lamps = o.lamps, .power = 0.50, .road = false, .way = o.clock });
    const ground = c.uh * 0.86;
    const s = @min(c.uh / 31, c.uw / 74);
    const goal = c.uw * 0.70;
    const slow = @exp(-@max(0, t - 0.10) * 3.1);
    const x = goal - (goal + 16 * s) * slow;
    const b: Bike = .{ .c = c, .x = x, .y = ground, .s = s, .turn = -0.30 * smooth(0.25, 0.75, t) * (1 - smooth(0.95, 1.22, t)) };

    // the track on the film: it swings in from the left and stays
    const n = 44;
    var before: P = .{ -2, ground - 9 * s };
    const last = b.at(.{ -9.4, 5.3 });
    for (1..n + 1) |i| {
        const q = f(i) / n;
        const bend = (1 - q) * (1 - q);
        const p: P = .{ -2 + (last[0] + 2) * q, last[1] - 5.2 * s * bend + 1.6 * s * @sin(q * std.math.pi) };
        const v = (0.18 + 0.82 * q * q) * (0.55 + 0.45 * @exp(-t * 0.6));
        c.link(before, p, (0.35 + 0.9 * q) * s, red * splat(1.5 * v), red * splat(1.5 * v));
        c.link(before, p, (2 + 4 * q) * s, red * splat(0.30 * v), red * splat(0.30 * v));
        c.link(before, p, (0.15 + 0.35 * q) * s, mix(red, pure, 0.7 * q) * splat(2.2 * v), mix(red, pure, 0.7 * q) * splat(2.2 * v));
        before = p;
    }
    b.ride(1);

    // rubber and steel
    for (0..110) |i| {
        const k: i64 = @intCast(i);
        const born = 0.12 + 1.15 * noise(k, 1, 61) * noise(k, 7, 61);
        const age = t - born;
        const life = 0.35 + 0.75 * noise(k, 2, 61);
        if (age < 0 or age > life) continue;
        const was = @exp(-@max(0, born - 0.10) * 3.1);
        const from = goal - (goal + 16 * s) * was + 3 * s;
        const vx = (10 + 34 * was + 16 * noise(k, 3, 61)) * s;
        const vy = (6 + 24 * noise(k, 4, 61)) * s;
        const px = from + vx * age;
        const py = ground - vy * age + 30 * s * age * age;
        if (py > ground + 1) continue;
        const v = 1 - age / life;
        const lag = 0.045;
        c.beam(.{ px - vx * lag, py + (vy - 60 * s * age) * lag }, .{ px, py }, 0.13 + 0.10 * s, ember * splat(0.25 * v), mix(ember, pure, v) * splat(2.2 * v));
    }
    for (0..16) |i| { // smoke
        const k: i64 = @intCast(i);
        const age = t - 0.2 - 0.9 * noise(k, 1, 63);
        if (age < 0 or age > 6) continue;
        const cx = goal - (goal + 16 * s) * @exp(-(0.1 + 0.9 * noise(k, 1, 63)) * 3.1) - 3 * s;
        const r = (2 + 4 * age) * s;
        c.glow(cx + 2 * age, ground - (0.6 + 1.6 * age) * s, r * 1.6, r, haze * splat(0.28 * @exp(-age * 1.3)));
    }
    // Out of the tunnel its last light lingers. Never the whole picture in white: people sit in the dark.
    if (o.dazzled and t < 0.8) c.glow(c.uw * 0.5, c.uh * 0.5, c.uw * 0.26, c.uh * 0.30, warm * splat(0.55 * @exp(-t * 6)));
    if (t > 0.9 and o.word.len > 0) {
        const size = @min(c.uh * 0.052, (c.uw * 0.62 - 4) / lettersWide(o.word));
        write(c, o.word, .{ .x = c.uw * 0.05, .y = c.uh * 0.06, .size = size, .done = (t - 0.9) * f(o.word.len) / 1.1 });
    }
    wet(c, ground + 0.2, 0.30, o.clock);
    if (o.rain) rain(c, o.clock, 0.1, 1);
}

// -- the picture in the terminal ----------------------------------------------------------

/// Cells a picture may be wide, without its margin.
fn span(x: Ctx) usize {
    return @min(100, x.cols -| 5);
}

/// Rows of the picture that fit the window, null when there is no room for one.
pub fn pictureRows(x: Ctx) ?usize {
    if (span(x) < 44) return null;
    if (x.rows >= 32) return 15;
    if (x.rows >= 26) return 13;
    if (x.rows >= 20) return 11;
    return if (x.rows >= 16) 8 else null;
}

fn canvas(x: Ctx, rows: usize, sharp: bool) Error!Canvas {
    return .init(x.a, span(x), rows, if (x.px) |px| px.cell else null, sharp);
}

fn develop(c: Canvas, x: Ctx, out: *List, final: bool) Error!void {
    const list = if (x.px) |px| try px.film(x.a, .{ .w = c.w, .h = c.h, .px = try c.rgba() }, c.cols, c.rows, final) else try c.blocks();
    for (list) |l| try out.append(x.a, try std.mem.concat(x.a, u8, &.{ "   ", l }));
}

pub fn paintFits(x: Ctx) bool {
    return x.cols >= 56 and x.rows >= paint_rows + 4;
}

pub fn opening(x: Ctx, t: f64) Error!List {
    const c = try canvas(x, paint_rows, false);
    paint(c, @floatCast(t));
    var out: List = .empty;
    try develop(c, x, &out, false);
    return out;
}

/// What the ride remembers from one frame to the next.
pub const Ride = struct {
    at: ?f64 = null,
    /// How long it has lasted, how far it went, and how fast it is.
    t: f64 = 0,
    way: f64 = 0,
    speed: f64 = 0.3,
    built: f64 = 0,
    /// pacman counts in whole percent, a vehicle does not.
    cars: [8]f64 = @splat(0),
    /// The package on the road.
    nr: usize = 0,

    fn go(r: *Ride, now: f64, speed: f64) f64 {
        const dt = std.math.clamp(now - (r.at orelse now), 0, 0.25);
        r.at = now;
        r.t += dt;
        r.speed += (speed - r.speed) * @min(1, dt * 3);
        r.way += dt * (1 + 7 * r.speed);
        return dt;
    }

    fn ease(v: *f64, to: f64, dt: f64) f32 {
        v.* = if (to < v.*) to else v.* + (to - v.*) * @min(1, dt * 7);
        return @floatCast(v.*);
    }
};

const lanes = [8]f32{ 0.30, 0.80, 0.16, 0.64, 0.36, 0.72, 0.22, 0.88 };

/// The same line the bars are made of.
fn trail(x: Ctx, cells: usize, part: f64) Error![]const u8 {
    var b: text.Buf = .empty;
    try @import("bars.zig").trail(&b, x.a, cells, part);
    return b.items;
}

/// `left`, and `right` at the end of the line if there is room for both.
fn both(x: Ctx, left: []const u8, right: []const u8) Error![]const u8 {
    const used = text.width(left) + text.width(right);
    const w = span(x);
    if (right.len == 0 or used + 2 > w) return fmt(x.a, "   {s}" ++ reset, .{left});
    return fmt(x.a, "   {s}{s}{s}" ++ reset, .{ left, try text.spaces(x.a, w - used), right });
}

pub fn transfers(s: *stages.Download, x: Ctx, run: *stages.Run, now: f64, final: bool) Error!List {
    const a = x.a;
    const high = pictureRows(x) orelse return @import("classic.zig").transfers(s, x, now, final);
    const v = try s.view(a);
    try s.sample(if (final) now + 1 else now, v);
    try s.mark(v.pct);
    if (s.got and s.peak > 0) { // as fast as the line was, so high are the houses
        var town: Town = undefined;
        for (&town.tops, try s.terrain(a, v.pct, Town.n), 0..) |*to, speed, i| to.* = @floatCast(0.20 + 0.72 * @min(1, speed / s.peak) + 0.08 * noise(@intCast(i), 1, 3));
        run.town = town;
    }
    if (final) return s.bill(x, now, x.k.tones.ok, x.k.tones.ink);
    const cur = if (s.samples.items.len > 0) s.samples.items[s.samples.items.len - 1] else 0;
    const ride = &s.ride;
    const dt = ride.go(now, if (!s.got) 0.15 else if (s.peak > 0) @max(0.12, cur / s.peak) else 0.4);

    var cars: [lanes.len]Car = undefined;
    var n: usize = 0;
    for (v.items, 0..) |d, i| {
        if (d.pct >= 100 or n == cars.len) continue;
        const k = i % lanes.len;
        cars[n] = .{ .at = Ride.ease(&ride.cars[k], flt(d.pct) / 100, dt), .lane = lanes[k], .bright = if (d.xfer > 0) 1 else 0.35 };
        n += 1;
    }
    const c = try canvas(x, high, false);
    const fx = x.k.fx.nachleuchten;
    city(c, .{
        .t = @floatCast(ride.t),
        .way = @floatCast(ride.way),
        .speed = @floatCast(ride.speed),
        .town = run.town orelse .old(),
        .built = Ride.ease(&ride.built, flt(v.pct) / 100, dt) * 1.06,
        .cars = cars[0..n],
        .trace = f(v.done) / f(@max(1, v.all)),
        .rain = fx.rain,
        .traffic = fx.traffic,
    });
    var out: List = .empty;
    try develop(c, x, &out, false);
    try out.append(a, try fmt(a, "   {s}", .{try trail(x, span(x), flt(v.pct) / 100)}));
    if (!s.got) {
        try out.append(a, try fmt(a, "   {f}{s}" ++ reset, .{ dim, x.t("Looking for a mirror …", "Verbindung zu den Spiegeln wird aufgebaut …") }));
        return out;
    }
    const all = if (v.pct > 0) v.xfer * 100 / flt(v.pct) else 0;
    const got = if (all > 0) try fmt(a, "{s} {s} {s}", .{ try x.size(v.xfer), x.t("of", "von"), try x.size(all) }) else try x.size(v.xfer);
    try out.append(a, try both(x, try fmt(a, "{f}{s}  {f}{s}", .{ dim, got, glowing, try x.rate(cur) }), try fmt(a, "{f}{d}/{d} {s} · {s}{s}{s}", .{
        dim, v.done, v.all, text.plural(v.all, x.t("package", "Paket"), x.t("packages", "Pakete")), x.t("", "noch "), v.eta, x.t(" left", ""),
    })));
    // unfinished ones first, so that the list never stands still
    var room = @min(6, x.rows -| (high + 6));
    const nw: usize = @min(34, span(x) -| 30);
    for ([_]bool{ false, true }) |ready| for (v.items) |d| {
        if ((d.pct >= 100) != ready or room == 0) continue;
        room -= 1;
        try out.append(a, try fmt(a, "   {f}{s}  {f}{s}  {s} {f}{s}" ++ reset, .{
            if (ready) faint else ink,                         try text.fitPad(a, d.name, nw),
            faint,                                             try text.padLeft(a, try x.size(d.xfer), 10),
            try trail(x, span(x) - nw - 19, flt(d.pct) / 100), if (ready) x.k.tones.ok else dim,
            if (ready) "  ✓" else try fmt(a, "{d:>3}", .{d.pct}),
        }));
    };
    return out;
}

/// `bow`: seconds since everything was done. Null while something still works.
pub fn forge(s: *stages.Forge, x: Ctx, run: *stages.Run, now: f64, bow: ?f64) Error!List {
    const a = x.a;
    const fx = x.k.fx.nachleuchten;
    const high = pictureRows(x) orelse 8;
    const n = @max(1, s.n);
    const ride = &s.ride;
    const dt = ride.go(now, if (s.after == null) 0.55 else 0.9);
    const hooks: ?*stages.Hooks = if (s.after) |*k| k else null;

    // every package has its share of the windows, and lights it when it gets there
    const lamps = try a.alloc(Lamp, @min(n, 4096));
    @memset(lamps, .{});
    const travel = 0.55;
    var cars: [lanes.len]Car = undefined;
    var on_road: usize = 0;
    var done: usize = 0;
    var counts: std.EnumArray(lines.Kind, usize) = .initFill(0);
    for (s.items.keys(), s.items.values()) |nr, it| {
        const t1 = it.t1 orelse continue;
        done += 1;
        counts.getPtr(it.kind).* += 1;
        const since: f32 = @floatCast(@min(99, now - t1));
        const major = it.kind != .remove and run.majors.contains(it.name);
        const lamp = &lamps[@min(lamps.len - 1, (nr -| 1) * lamps.len / n)];
        if (bow != null or since > travel) lamp.* = .{ .since = if (bow != null) 9 else since - travel, .major = major or lamp.major };
        if (since < travel and on_road < cars.len) {
            const q = since / travel;
            cars[on_road] = .{ .at = 0.30 + 0.70 * q * (2 - q), .lane = lanes[nr % lanes.len], .col = if (major) pink else red };
            on_road += 1;
        }
    }
    const cur = s.items.get(s.cur);
    if (cur) |it| if (it.t1 == null and on_road < cars.len) {
        if (s.cur != ride.nr) ride.cars[0] = 0;
        ride.nr = s.cur;
        cars[on_road] = .{ .at = 0.30 * Ride.ease(&ride.cars[0], flt(it.pct) / 100, dt), .lane = lanes[s.cur % lanes.len], .col = if (run.majors.contains(it.name)) pink else red };
        on_road += 1;
    };
    const part: f64 = if (cur) |it| (if (it.t1 != null) 0 else flt(it.pct) / 100) else 0;
    const share = @min(1.0, (flt(done) + part) / flt(n));
    const torn = bow != null and done < n;

    const slides = bow != null and !torn and fx.slide;
    const c = try canvas(x, high, slides);
    const open: f32 = if (hooks != null and fx.tunnel and bow == null) @floatCast(text.clamp01((now - hooks.?.t0) / 0.9)) else 0;
    const town = run.town orelse Town.old();
    const what = if (bow != null and !torn) try @import("matrix.zig").headline(s, x, run) else .{ "", "" };
    if (slides) {
        slide(c, .{ .t = @floatCast(bow.?), .clock = @floatCast(ride.t), .town = town, .lamps = lamps, .word = what[0], .dazzled = hooks != null and fx.tunnel, .rain = fx.rain });
    } else if (open < 1) city(c, .{
        .t = @floatCast(ride.t),
        .way = @floatCast(ride.way),
        .speed = @floatCast(ride.speed),
        .town = town,
        .lamps = lamps,
        .cars = cars[0..on_road],
        .trace = @floatCast(0.25 + 0.5 * share),
        .rain = fx.rain,
        .traffic = fx.traffic and bow == null,
    });
    if (open > 0) {
        const list = hooks.?.hooks.items;
        const states = try a.alloc(Hook, @min(64, @max(1, hooks.?.n, list.len)));
        for (states, 0..) |*to, i| to.* = if (i >= list.len) .waiting else if (list[i].failed) .failed else if (list[i].t1 == null) .busy else .done;
        tunnel(c, .{ .t = @floatCast(ride.t), .way = @floatCast(ride.way), .hooks = states, .part = @floatCast(hooks.?.part(now)), .open = open });
    }
    var out: List = .empty;
    try develop(c, x, &out, bow != null and bow.? > 100);
    const word = text.plural(n, x.t("package", "Paket"), x.t("packages", "Pakete"));
    if (bow != null) {
        try out.append(a, try verdict(s, x, .{ .done = done, .n = n, .torn = torn, .counts = &counts, .now = now, .what = what[1] }));
        return out;
    }

    try out.append(a, try fmt(a, "   {s}", .{try trail(x, span(x), if (hooks) |k| k.part(now) else share)}));
    const room = std.math.clamp(x.rows -| (high + 6), 1, 5);
    if (hooks) |k| {
        const all = k.hooks.items;
        var over: usize = 0;
        for (all) |h| over += @intFromBool(h.t1 != null);
        try out.append(a, try both(x, try fmt(a, "{f}✓ {f}{d} {s}  {f}{s}", .{ x.k.tones.ok, dim, done, word, ink, x.t("Hooks are running", "Hooks laufen") }), try fmt(a, "{f}{d}/{d} Hooks", .{ dim, over, @max(k.n, all.len) })));
        for (0..room) |i| try out.append(a, if (i < all.len) try hookLine(x, &all[all.len - 1 - i], now, i) else "");
    } else {
        if (s.n == 0) return out;
        try out.append(a, try both(x, try fmt(a, "{f}{s}", .{ ink, x.t("Lights go on", "Die Lichter gehen an") }), try fmt(a, "{f}{d}/{d} {s}", .{ dim, @max(1, s.cur), n, word })));
        const all = s.items.values();
        for (0..room) |i| try out.append(a, if (i < all.len) try packageLine(x, run, all[all.len - 1 - i], i) else "");
    }
    return out;
}

/// The newest one on top, the others cool down.
fn packageLine(x: Ctx, run: *stages.Run, it: stages.Forge.Item, age: usize) Error![]const u8 {
    const major = it.kind != .remove and run.majors.contains(it.name);
    const hot = if (major) x.k.p.pink else ruby;
    const cool = 1 - 0.17 * flt(age);
    const v = run.versions.get(it.name) orelse .{ "", "" };
    const nw: usize = @min(28, span(x) / 3);
    const left = try fmt(x.a, "{f}{s} {f}{s}", .{ lerp(.black, hot, cool), if (it.kind == .remove) "◦" else if (major) "◆" else "●", lerp(.black, if (major) hot else ink, cool), try text.fitPad(x.a, it.name, nw) });
    if (it.t1 == null) return both(x, try fmt(x.a, "{s}  {s}", .{ left, try trail(x, @min(40, span(x) -| (nw + 14)), flt(it.pct) / 100) }), try fmt(x.a, "{f}{d} %", .{ dim, it.pct }));
    const said = if (it.kind == .remove or v[1].len == 0) stages.Forge.label(x, it.kind) else if (v[0].len == 0) v[1] else try fmt(x.a, "{s} → {s}", .{ v[0], v[1] });
    return fmt(x.a, "   {s}  {f}{s}" ++ reset, .{ left, lerp(.black, dim, cool), try text.fit(x.a, said, span(x) -| (nw + 4)) });
}

fn hookLine(x: Ctx, h: *const stages.Hooks.Hook, now: f64, age: usize) Error![]const u8 {
    const busy = h.t1 == null;
    const cool = 1 - 0.17 * flt(age);
    const hot = if (h.failed) x.k.p.pink else if (busy) glowing else theme.amber;
    const nw: usize = @min(44, span(x) / 2);
    const left = try fmt(x.a, "{f}{s} {f}{s}", .{ lerp(.black, hot, cool), if (h.failed) "✗" else if (busy) "◌" else "●", lerp(.black, ink, cool), try text.fitPad(x.a, std.mem.trimEnd(u8, h.desc, ". …"), nw) });
    const el = now - h.t0;
    if (busy) {
        // nobody knows how long: the light runs to and fro
        const part = if (h.usual) |u| @min(0.97, el / @max(0.1, u)) else 0.5 - 0.5 * @cos(el * 2.4);
        return both(x, try fmt(x.a, "{s}  {s}", .{ left, try trail(x, @min(30, span(x) -| (nw + 12)), part) }), if (el >= 1) try fmt(x.a, "{f}{s}", .{ dim, try text.mmss(x.a, el) }) else "");
    }
    const said = try text.plain(x.a, try stages.Hooks.detail(x, h));
    return fmt(x.a, "   {s}  {f}{s}" ++ reset, .{ left, lerp(.black, dim, cool), try text.fit(x.a, said, span(x) -| (nw + 4)) });
}

const Verdict = struct { done: usize, n: usize, torn: bool, counts: *const std.EnumArray(lines.Kind, usize), now: f64, what: []const u8 };

/// The line under the last picture. What finds no room in it is left out.
fn verdict(s: *stages.Forge, x: Ctx, o: Verdict) Error![]const u8 {
    const a = x.a;
    var b: text.Buf = .empty;
    try b.print(a, "{f}{s} {f}{d} {s} {d} {s}", .{
        if (o.torn) x.k.p.pink else x.k.tones.ok,
        if (o.torn) "✗" else "✓",
        ink,
        o.done,
        x.t("of", "von"),
        o.n,
        text.plural(o.n, x.t("package", "Paket"), x.t("packages", "Paketen")),
    });
    if (o.now - s.t0 >= 1) try b.print(a, " in {s}", .{try text.mmss(a, o.now - s.t0)});
    var more: List = .empty;
    if (std.mem.indexOf(u8, o.what, " · ") != null) try more.append(a, try fmt(a, "{f}{s}", .{ glowing, o.what })); // what stands in the sky
    for (std.enums.values(lines.Kind)) |k| if (o.counts.get(k) > 0) try more.append(a, try fmt(a, "{f}{d} {s}", .{ dim, o.counts.get(k), stages.Forge.label(x, k) }));
    if (s.after) |k| try more.append(a, try fmt(a, "{f}{d} {s}", .{ dim, k.hooks.items.len, text.plural(k.hooks.items.len, x.t("hook", "Hook"), x.t("hooks", "Hooks")) }));
    if (!o.torn) for (s.items.values()) |it| if (it.kind != .remove and lines.isKernel(it.name)) {
        try more.append(a, try fmt(a, "{f}{s}", .{ x.k.p.pink, x.t("reboot recommended", "Neustart empfohlen") }));
        break;
    };
    for (more.items) |m| {
        if (text.width(b.items) + text.width(m) + 3 <= span(x)) try b.print(a, " {f}· {s}", .{ faint, m });
    }
    return fmt(a, "   {s}" ++ reset, .{b.items});
}
