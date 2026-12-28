// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! The picture tube of 1984. It lights up before a run, collapses into the line
//! the run is drawn from, and shuts down into the closing line. If the run
//! failed, the picture tears.
//!
//! A film lies above the text and is transparent where the tube is dark for good,
//! so yay works underneath and nobody waits. Kitty plays the frames by itself;
//! `Film.more` hands them over a little ahead of time.

const std = @import("std");
const Allocator = std.mem.Allocator;
const kitty = @import("kitty.zig");
const text = @import("text.zig");
const Roles = @import("ichor.zig").Roles;
const Trouble = @import("lines.zig").Trouble;
const Image = kitty.Image;
const Pixels = kitty.Pixels;
const Error = text.Error;
const Buf = text.Buf;
const Rgb = text.Rgb;
const flt = text.flt;
const idx = text.idx;
const clamp01 = text.clamp01;

pub const fps = 30;

// -- lettering --------------------------------------------------------------------

const Point = [2]f64;
/// Y, A and X consist of straight lines, so their corners are all it takes.
const glyph_y = [_]Point{ .{ 864, 0 }, .{ 1428, 0 }, .{ 1428, 541 }, .{ 2289, 1350 }, .{ 1653, 1350 }, .{ 1148, 860 }, .{ 639, 1350 }, .{ 3, 1350 }, .{ 864, 543 } };
const glyph_a = [_]Point{ .{ 99, 0 }, .{ 689, 0 }, .{ 821, 264 }, .{ 1575, 264 }, .{ 1705, 0 }, .{ 2295, 0 }, .{ 1567, 1350 }, .{ 829, 1350 } };
const hole_a = [_]Point{ .{ 968, 606 }, .{ 1199, 1072 }, .{ 1430, 606 } };
const glyph_x = [_]Point{ .{ 0, 0 }, .{ 684, 0 }, .{ 1104, 432 }, .{ 1522, 0 }, .{ 2204, 0 }, .{ 1478, 668 }, .{ 2184, 1350 }, .{ 1502, 1350 }, .{ 1104, 908 }, .{ 704, 1350 }, .{ 20, 1350 }, .{ 722, 668 } };

pub const Letter = struct { at: f64, rings: []const []const Point };
pub const letters = [4]Letter{
    .{ .at = 0, .rings = &.{&glyph_y} },
    .{ .at = 2092, .rings = &.{ &glyph_a, &hole_a } },
    .{ .at = 4288, .rings = &.{&glyph_y} },
    .{ .at = 6544, .rings = &.{&glyph_x} },
};
pub const wide = 8748.0;
pub const tall = 1350.0;

/// Where a horizontal line at height `y` enters and leaves the letter.
pub fn crossings(l: Letter, y: f64, out: *[8]f64) []f64 {
    var n: usize = 0;
    for (l.rings) |ring| for (ring, 0..) |a, i| {
        const b = ring[(i + 1) % ring.len];
        if ((a[1] <= y) == (b[1] <= y)) continue;
        out[n] = l.at + a[0] + (b[0] - a[0]) * (y - a[1]) / (b[1] - a[1]);
        n += 1;
    };
    std.mem.sort(f64, out[0..n], {}, std.sort.asc(f64));
    return out[0..n];
}

/// Seven strips from top to bottom; the letters are put together from them.
const cuts = [8]f64{ 0, 0.16, 0.32, 0.48, 0.63, 0.77, 0.91, 1.02 };
/// Dark slits, wider towards the bottom.
pub const slits = [4][2]f64{ .{ 0.47, 0.020 }, .{ 0.615, 0.028 }, .{ 0.755, 0.037 }, .{ 0.89, 0.046 } };

// -- colors -------------------------------------------------------------------------

const Hue = enum(u8) { cyan, pink };
const steps = 40;
const white = 16;
const ramp_len = steps + white;
const veil = 24;
const frost = 16;
const fringe_at = 2 + 2 * ramp_len;
const veil_at = fringe_at + 4 * 4;
const frost_at = veil_at + 2 * veil;
const colors = frost_at + frost;

fn linear(v: u8) f64 {
    return std.math.pow(f64, flt(v) / 255, 2.2);
}

fn lit(c: Rgb, v: f64) Rgb {
    const f = struct {
        fn f(x: u8, by: f64) u8 {
            return @intFromFloat(@round(255 * std.math.pow(f64, clamp01(linear(x) * by), 1.0 / 2.2)));
        }
    }.f;
    return .{ .r = f(c.r, v), .g = f(c.g, v), .b = f(c.b, v) };
}

fn over(bg: Rgb, c: Rgb, v: f64) Rgb {
    const f = struct {
        fn f(b: u8, x: u8, by: f64) u8 {
            const lb = linear(b);
            const lx = linear(x);
            const mixed = if (lb > 0.5) lb + (lx - lb) * by else clamp01(lb + lx * by);
            return @intFromFloat(@round(255 * std.math.pow(f64, mixed, 1.0 / 2.2)));
        }
    }.f;
    return .{ .r = f(bg.r, c.r, v), .g = f(bg.g, c.g, v), .b = f(bg.b, c.b, v) };
}

/// 0 clear, 1 terminal background, then both hues from background over full to white,
/// the color fringes, and the transparent light for wherever text shows through.
fn palette(a: Allocator, c: Roles, bg: Rgb) Error![]const u8 {
    var rgb: [colors * 3]u8 = @splat(0);
    var alpha: [colors]u8 = @splat(255);
    alpha[0] = 0;
    const set = struct {
        fn f(to: []u8, i: usize, v: Rgb) void {
            to[i * 3 ..][0..3].* = .{ v.r, v.g, v.b };
        }
    }.f;
    set(&rgb, 1, bg);
    const hues = [2]Rgb{ c.accent, c.signal };
    for (hues, 0..) |hue, h| {
        for (0..steps) |i| set(&rgb, 2 + h * ramp_len + i, over(bg, hue, std.math.pow(f64, flt(i + 1) / steps, 2)));
        for (0..white) |i| set(&rgb, 2 + h * ramp_len + steps + i, text.lerp(hue, .white, flt(i + 1) / white));
        for (0..veil) |i| {
            set(&rgb, veil_at + h * veil + i, hue);
            alpha[veil_at + h * veil + i] = @intCast((i + 1) * 255 / veil);
        }
        for (0..4) |i| { // blue runs ahead on the left, the rest stays behind on the right
            const v = std.math.pow(f64, flt(i + 1) / 4, 2);
            set(&rgb, fringe_at + h * 8 + i, over(bg, .{ .r = 0, .g = 0, .b = hue.b }, v));
            set(&rgb, fringe_at + h * 8 + 4 + i, over(bg, if (h == 0) .{ .r = 0, .g = hue.g, .b = 0 } else .{ .r = hue.r, .g = 0, .b = 0 }, v));
        }
    }
    for (0..frost) |i| {
        set(&rgb, frost_at + i, text.lerp(c.accent, .white, 0.75));
        alpha[frost_at + i] = @intCast((i + 1) * 255 / frost);
    }
    var out: Buf = .empty;
    try Pixels.chunk(a, &out, "PLTE", &rgb);
    try Pixels.chunk(a, &out, "tRNS", &alpha);
    return out.items;
}

// -- one frame ------------------------------------------------------------------------

const Beam = struct { x0: f64, x1: f64, y: f64, w: f64 = 1.6, light: f64 = 1, taper: f64 = 0.18, hue: Hue = .cyan };

const Frame = struct {
    /// Rows where the tube hides the text, in pixels.
    black: [2]f64 = .{ 0, 0 },
    /// What waits above the closing line: hidden down to here, and as far to the right as this.
    cover: [2]f64 = .{ 0, 0 },
    /// The row of the closing line, from its top, is hidden from this column on. In pixels.
    row: f64 = 0,
    typed: ?f64 = null,
    letters: bool = false,
    /// How much of YAY has arrived.
    build: f64 = 1,
    ghost: f64 = 0,
    /// The X: 0 dark, 1 on.
    x: f64 = 1,
    fill: f64 = 0.8,
    /// Afterglow of the X striking.
    hit: f64 = 0,
    colors: enum { full, drained, pink } = .full,
    /// Height of the picture and where its middle lies.
    squash: f64 = 1,
    middle: f64 = 0,
    tear: f64 = 0,
    seed: u64 = 0,
    /// How far the colors are apart.
    shift: f64 = 1.6,
    glow: f64 = 0.5,
    beam: ?Beam = null,
    point: ?struct { x: f64, y: f64, r: f64 } = null,
    /// A line that has broken, from here to there.
    crack: ?struct { x0: f64, x1: f64, y: f64, amp: f64, light: f64, seed: u64 } = null,
};

/// The image is half as wide as its place on the screen. Kitty stretches it, which
/// also gives the soft edges of a tube, and there is only half as much to send.
/// Only a film may do that: a picture that stands in the text keeps its proportions.
const half = 2;

fn broad(a: Allocator, m: Image) Error!Image {
    var b: Image = try .init(a, m.w * half, m.h);
    b.palette = m.palette;
    for (b.px, 0..) |*v, i| v.* = m.px[i / half]; // rows stay whole, twice as long
    return b;
}
const gx = 4;
const gy = 8;

const Screen = struct {
    a: Allocator,
    w: usize,
    h: usize,
    /// Screen pixels per pixel of the design, which had cells of 14 by 30.
    unit: f64,
    /// The word: left edge and height in screen pixels.
    left: f64,
    size: f64,
    pal: []const u8,

    fn scale(s: Screen) f64 {
        return s.size / tall;
    }

    /// 0..1: how bright a line of the picture is, `r` in pixels below its upper edge.
    fn line(s: Screen, r: f64, squash: f64) f64 {
        for (slits) |g| if (r >= g[0] * s.size and r < (g[0] + g[1]) * s.size) return 0;
        if (squash < 0.7) return 0.62;
        const pitch = @max(3, @round(s.size / 57));
        const d = @abs(@mod(r, pitch) - pitch / 2);
        return 0.10 + 0.90 * clamp01(0.62 / 2.0 * pitch + 0.5 - d);
    }

    const Arrival = struct { dx: f64, light: f64 };

    fn arrival(s: Screen, f: Frame, r: f64, n: usize) ?Arrival {
        if (f.build >= 1) return .{ .dx = 0, .light = 1 };
        const rel = r / s.size;
        var k: usize = 0;
        while (k < 6 and rel >= cuts[k + 1]) k += 1;
        const late = flt(6 - k) / 7.0 * 0.78 + flt(n) * 0.05;
        const z = 1 - std.math.pow(f64, 1 - clamp01((f.build * 1.12 - late) / 0.16), 3);
        if (z <= 0) return null;
        const side: f64 = if ((k + n) % 2 == 1) 1 else -1;
        return .{ .dx = (1 - z) * 300 * s.unit * side, .light = 0.35 + 0.65 * z };
    }

    const Row = struct {
        light: []f32,
        heat: []f32,
        pink: []bool,
        fringe: []u8,
    };

    fn paint(s: Screen, f: Frame) Error!Image {
        var m: Image = try .init(s.a, s.w, s.h);
        m.palette = s.pal;
        const shifts = try s.tears(f);
        const glow = try s.bloom(f, shifts);
        const r: Row = .{ .light = try s.a.alloc(f32, s.w), .heat = try s.a.alloc(f32, s.w), .pink = try s.a.alloc(bool, s.w), .fringe = try s.a.alloc(u8, s.w) };
        for (0..s.h) |y| {
            const fy = flt(y) + 0.5;
            @memset(r.light, 0);
            @memset(r.heat, 0);
            @memset(r.pink, false);
            @memset(r.fringe, 0);
            if (f.letters) s.word(f, r, fy, shifts[y]);
            if (f.beam) |b| s.ray(r, b, fy);
            if (f.crack) |c| s.broken(r, c.x0, c.x1, c.y, c.amp, c.light, c.seed, fy);
            if (f.point) |p| s.spot(r, p.x, p.y, p.r, fy);
            const hidden = fy >= f.black[0] and fy < f.black[1];
            const cell = @as(f64, 30) * s.unit;
            const writing = f.typed != null and fy >= f.row and fy < f.row + cell;
            const out = m.px[y * s.w ..][0..s.w];
            const soft: f32 = @floatCast(clamp01(@min(fy, flt(s.h) - fy) / (22 * s.unit))); // no edge where the picture ends
            for (out, 0..) |*px, x| {
                var g = glow.at(x, y);
                for (&g) |*v| v.* *= soft;
                const at = flt(x * half);
                const dark = hidden or (fy < f.cover[0] and at < f.cover[1]) or (writing and at >= f.typed.?);
                px.* = tone(r, x, y, g, dark);
            }
        }
        return m;
    }

    fn tone(r: Row, x: usize, y: usize, g: [2]f32, dark: bool) u8 {
        const dither: f32 = @floatCast((kitty.bayer[y & 3][x & 3] + 0.5) / 16);
        const own = r.light[x];
        // where both hues glow, the pixels share them out
        const pink = if (own > 0.02) r.pink[x] else g[1] > (g[0] + g[1]) * (1 - dither);
        const hue: u8 = @intFromBool(pink);
        const v = own + (if (own > 0.02) g[hue] else g[0] + g[1]);
        const hot = r.heat[x];
        if (!dark) {
            if (hot > 0.05) return @as(u8, frost_at) + @min(frost - 1, @as(u8, @intFromFloat(@sqrt(@min(1, hot)) * (frost - 1) + dither)));
            const i: u8 = @intFromFloat(@min(veil, @sqrt(@max(0, v - 0.0016)) * veil + dither));
            return if (i == 0) 0 else veil_at + hue * @as(u8, veil) + i - 1;
        }
        if (r.fringe[x] > 0 and own <= 0.02) return r.fringe[x];
        const base = 2 + hue * @as(u8, ramp_len);
        const all = v + hot;
        if (all > 1) return base + steps + @as(u8, @intFromFloat(@min(white - 1, (all - 1) / 0.7 * white + dither)));
        const i: u8 = @intFromFloat(@min(steps, @sqrt(@max(0, all - 0.0016)) * steps + dither));
        return if (i == 0) 1 else base + i - 1;
    }

    fn hueOf(f: Frame, n: usize) Hue {
        return if (n == 3 or f.colors == .pink) .pink else .cyan;
    }

    fn word(s: Screen, f: Frame, r: Row, y: f64, dx: f64) void {
        const at = (y - f.middle) / f.squash + s.size / 2;
        if (at < 0 or at >= s.size) return;
        const b = s.line(at, f.squash);
        const edge = 0.5 * @exp(-at / (5 * s.unit));
        const k = s.scale();
        for (letters, 0..) |l, n| {
            const come: ?Arrival = if (n == 3) (if (f.x > 0) .{ .dx = 0, .light = f.x } else null) else s.arrival(f, at, n);
            const weak: f64 = if (f.colors == .drained and n < 3) 0.30 else 1;
            var xs: [8]f64 = undefined;
            const cross = crossings(l, tall - at / k, &xs);
            if (f.ghost > 0) s.spans(r, cross, dx, f.ghost * b, 0, f, n, y, 0);
            const a = come orelse continue;
            s.spans(r, cross, dx + a.dx, f.fill * b * a.light * weak, edge * b * a.light * weak, f, n, y, f.shift);
        }
    }

    fn spans(s: Screen, r: Row, cross: []const f64, dx: f64, light: f64, heat: f64, f: Frame, n: usize, y: f64, shift: f64) void {
        const k = s.scale();
        const pink = hueOf(f, n) == .pink;
        const hot = f.hit > 0 and n >= 2 and shift > 0;
        // the third Y catches the flash on its right, the X burns from its middle
        const mid = s.left + (if (n == 3) letters[3].at + 1104 else 6700) * k;
        const reach = 120 * s.unit;
        const low = if (n == 3) @exp(-std.math.pow(f64, (y - f.middle) / (64 * s.unit), 2)) else 0.85;
        var i: usize = 0;
        while (i + 1 < cross.len) : (i += 2) {
            const x0 = (s.left + cross[i] * k + dx) / half;
            const x1 = (s.left + cross[i + 1] * k + dx) / half;
            const wide_ = shift * s.unit / half;
            const step: u8 = @intFromFloat(@min(2, @sqrt(light) * 3));
            const first: u8 = fringe_at + @as(u8, if (pink) 8 else 0) + step;
            if (shift > 0 and light > 0.05) {
                const l0, const l1 = s.within(@round(x0 - wide_), @round(x0));
                for (l0..l1) |x| r.fringe[x] = first;
                const r0, const r1 = s.within(@round(x1), @round(x1 + wide_));
                for (r0..r1) |x| r.fringe[x] = first + 4;
            }
            const from, const to = s.within(x0, x1 + 1);
            for (from..to) |x| {
                const c = clamp01(flt(x) + 1 - x0) * clamp01(x1 - flt(x));
                if (c <= 0) continue;
                const v: f32 = @floatCast(light * c);
                if (v < r.light[x]) continue;
                r.light[x] = v;
                r.pink[x] = pink;
                r.heat[x] = @floatCast(heat * c);
                if (hot) {
                    const d = (flt(x * half) - mid) / reach;
                    r.heat[x] += @floatCast(f.hit * low * light * c * @exp(-d * d));
                }
            }
        }
    }

    /// The part of a stretch that lies in the picture: none, if it is torn off its edge.
    fn within(s: Screen, x0: f64, x1: f64) [2]usize {
        const from = @min(s.w, idx(x0));
        return .{ from, std.math.clamp(idx(x1), from, s.w) };
    }

    /// The same between two places on the screen.
    fn span(s: Screen, x0: f64, x1: f64) [2]usize {
        return s.within(x0 / half, x1 / half + 1);
    }

    fn ray(s: Screen, r: Row, b: Beam, y: f64) void {
        const m = clamp01(b.w * s.unit / 2 + 0.5 - @abs(y - b.y)) * b.light;
        if (m <= 0 or b.x1 <= b.x0) return;
        const from, const to = s.span(b.x0, b.x1);
        for (from..to) |x| {
            const q = (flt(x * half) - b.x0) / (b.x1 - b.x0);
            const e = std.math.pow(f64, clamp01(@min(q, 1 - q) / b.taper), 1.4);
            r.light[x] = @max(r.light[x], @as(f32, @floatCast(m * e)));
            r.heat[x] = @max(r.heat[x], @as(f32, @floatCast(m * e * e)));
            if (b.hue == .pink) r.pink[x] = true;
        }
    }

    fn spot(s: Screen, r: Row, cx: f64, cy: f64, rad: f64, y: f64) void {
        const from, const to = s.span(cx - rad, cx + rad + half);
        for (from..to) |x| {
            const c = clamp01(rad + 0.5 - std.math.hypot(flt(x * half) + 1 - cx, y - cy));
            if (c > r.heat[x]) {
                r.heat[x] = @floatCast(c);
                r.light[x] = @floatCast(c);
            }
        }
    }

    /// Pieces of a line that no longer lie on one level.
    fn broken(s: Screen, r: Row, x0: f64, x1: f64, cy: f64, amp: f64, light: f64, seed: u64, y: f64) void {
        var rnd: std.Random.DefaultPrng = .init(seed);
        var x = x0;
        var first = true;
        while (x < x1) {
            const q = 1 - (x - x0) / (x1 - x0);
            const n = (16 + 104 * rnd.random().float(f64)) * s.unit * (0.45 + 0.55 * q);
            const off = if (first) 0 else std.math.clamp(rnd.random().floatNorm(f64), -2, 2) * amp * s.unit;
            const m = clamp01(0.7 * s.unit + 0.5 - @abs(y - cy - off));
            const from, const to = s.span(x, @min(x1, x + n) - half);
            if (m > 0) for (from..to) |i| {
                r.light[i] = @floatCast(m * light * (0.25 + 0.75 * q));
                r.heat[i] = @floatCast(m * light * 0.6 * q * q * q * q);
                r.pink[i] = true;
            };
            x += n + (2 + 13 * rnd.random().float(f64)) * s.unit * (1 + 1.4 * (1 - q));
            first = false;
        }
    }

    /// How far each row has slipped sideways.
    fn tears(s: Screen, f: Frame) Error![]f64 {
        const out = try s.a.alloc(f64, s.h);
        @memset(out, 0);
        if (f.tear <= 0) return out;
        var state: std.Random.DefaultPrng = .init(f.seed);
        const rnd = state.random();
        for (0..4 + idx(8 * f.tear)) |_| {
            const y = rnd.uintLessThan(usize, s.h);
            const n = idx((3 + 23 * rnd.float(f64)) * s.unit);
            const by = std.math.clamp(rnd.floatNorm(f64), -2, 2) * 34 * f.tear * s.unit;
            for (out[y..@min(s.h, y + n)]) |*v| v.* += by;
        }
        return out;
    }

    const Glow = struct {
        w: usize,
        h: usize,
        v: [2][]f32,

        /// Between four coarse cells.
        fn at(g: Glow, x: usize, y: usize) [2]f32 {
            const fx = (@as(f32, @floatFromInt(x)) + 0.5) / gx - 0.5;
            const fy = (@as(f32, @floatFromInt(y)) + 0.5) / gy - 0.5;
            const cx: usize = @intFromFloat(@max(0, fx));
            const cy: usize = @intFromFloat(@max(0, fy));
            const nx = @min(g.w - 1, cx + 1);
            const ny = @min(g.h - 1, cy + 1);
            const tx = @max(0, fx) - @as(f32, @floatFromInt(cx));
            const ty = @max(0, fy) - @as(f32, @floatFromInt(cy));
            var out: [2]f32 = undefined;
            for (&out, g.v) |*o, v| {
                const top = v[cy * g.w + cx] * (1 - tx) + v[cy * g.w + nx] * tx;
                const low = v[ny * g.w + cx] * (1 - tx) + v[ny * g.w + nx] * tx;
                o.* = top * (1 - ty) + low * ty;
            }
            return out;
        }
    };

    /// The light around everything that shines, worked out on a coarse grid.
    fn bloom(s: Screen, f: Frame, shifts: []const f64) Error!Glow {
        const w = (s.w + gx - 1) / gx;
        const h = (s.h + gy - 1) / gy;
        var g: Glow = .{ .w = w, .h = h, .v = undefined };
        const r: Row = .{ .light = try s.a.alloc(f32, s.w), .heat = try s.a.alloc(f32, s.w), .pink = try s.a.alloc(bool, s.w), .fringe = try s.a.alloc(u8, s.w) };
        for (&g.v) |*v| {
            v.* = try s.a.alloc(f32, w * h);
            @memset(v.*, 0);
        }
        for (0..s.h / 2) |i| { // every second row is enough
            const y = i * 2;
            const fy = flt(y) + 0.5;
            @memset(r.light, 0);
            @memset(r.heat, 0);
            @memset(r.pink, false);
            if (f.letters) s.word(f, r, fy, shifts[y]);
            if (f.beam) |b| s.ray(r, .{ .x0 = b.x0, .x1 = b.x1, .y = b.y, .w = b.w + 2, .light = b.light * 1.4, .taper = b.taper, .hue = b.hue }, fy);
            if (f.crack) |c| s.broken(r, c.x0, c.x1, c.y, c.amp, c.light * 1.5, c.seed, fy);
            if (f.point) |p| s.spot(r, p.x, p.y, p.r * 1.6, fy);
            for (r.light, r.heat, r.pink, 0..) |v, hot, pink, x| if (v > 0) {
                g.v[@intFromBool(pink)][y / gy * w + x / gx] += (v + hot) * 2.0 / (gx * gy);
            };
        }
        const tmp = try s.a.alloc(f32, w * h);
        for (&g.v) |*v| {
            const near = try s.a.dupe(f32, v.*);
            blur(near, tmp, w, h, 11 * s.unit / 8);
            blur(v.*, tmp, w, h, 34 * s.unit / 8);
            for (v.*, near) |*far, n| far.* = @floatCast(f.glow * (0.30 * n + 0.08 * far.*));
        }
        return g;
    }

    /// Gaussian, one direction after the other.
    fn blur(v: []f32, tmp: []f32, w: usize, h: usize, sigma: f64) void {
        var kernel: [64]f32 = undefined;
        const r = @min(kernel.len - 1, idx(sigma * 3.6) + 1);
        var sum: f64 = 0;
        for (kernel[0 .. r + 1], 0..) |*k, i| {
            const e = @exp(-flt(i * i) / (2 * sigma * sigma));
            k.* = @floatCast(e);
            sum += if (i == 0) e else 2 * e;
        }
        for (kernel[0 .. r + 1]) |*k| k.* /= @floatCast(sum);
        const pass = struct {
            fn f(from: []const f32, to: []f32, n: usize, stride: usize, rows: usize, jump: usize, ks: []const f32) void {
                for (0..rows) |row| for (0..n) |i| {
                    var t: f32 = from[row * jump + i * stride] * ks[0];
                    for (ks[1..], 1..) |k, d| {
                        if (i >= d) t += k * from[row * jump + (i - d) * stride];
                        if (i + d < n) t += k * from[row * jump + (i + d) * stride];
                    }
                    to[row * jump + i * stride] = t;
                };
            }
        }.f;
        pass(v, tmp, w, 1, h, w, kernel[0 .. r + 1]);
        pass(tmp, v, h, w, w, 1, kernel[0 .. r + 1]);
    }
};

// -- films ------------------------------------------------------------------------------

fn part(t: f64, a: f64, b: f64) f64 {
    return clamp01((t - a) / (b - a));
}

fn mix(a: f64, b: f64, q: f64) f64 {
    return a + (b - a) * q;
}

fn settle(q: f64) f64 {
    return 1 - (1 - q) * (1 - q) * (1 - q);
}

pub const Kind = enum { on, off, lost };

pub const Film = struct {
    kind: Kind,
    id: u32,
    cols: usize,
    rows: usize,
    cw: f64,
    ch: f64,
    s: Screen,
    /// Where the light goes in the end: a height, and a stretch from left to right. In pixels.
    land: [3]f64,
    /// How far to the right the rows above that line are hidden, in pixels.
    hides: f64 = 0,
    /// When it began on the clock, and its own time for the next frame.
    t0: f64,
    next: f64 = 0,
    shown: f64 = 0,
    sent: usize = 0,
    hurried: bool = false,

    const strike = 0.84;
    const fall = 1.20;
    /// At the end: when a lost picture begins to tear, and how long it takes to collapse.
    const tearing = 0.45;
    const folding = 0.24;
    /// What a terminal loses with every frame, at most.
    const lag = 0.005;
    const torn_for = 1.40;

    pub const Place = struct {
        cols: usize,
        /// Rows from the top of the picture down to the line it leaves behind.
        line: f64,
        /// First and last column of that line.
        from: f64,
        to: f64,
        /// Columns to hide above that line until the picture is gone.
        hides: usize = 0,
    };

    /// Rows the film takes, null when the window is too small for it.
    pub fn room(kind: Kind, cell: kitty.Cell, cols: usize, rows: usize) ?struct { cols: usize, rows: usize, size: f64, top: f64 } {
        const c = @min(cols -| 1, 112);
        if (c < 56) return null;
        const most = flt((c - 6) * cell.w) * tall / wide;
        const ch = flt(cell.h);
        const size = if (kind == .on) most else @min(4.05 * ch, most);
        const top = if (kind == .on) 1.2 * ch else 0.8 * ch;
        const n = idx(@ceil((top + size) / ch + 0.8));
        if (n + 3 > rows) return null;
        return .{ .cols = c, .rows = n, .size = size, .top = top };
    }

    pub fn init(keep: Allocator, px: *Pixels, c: Roles, kind: Kind, place: Place, rows: usize, now: f64) Error!?Film {
        if (!px.animations) return null;
        const r = room(kind, px.cell, place.cols, rows) orelse return null;
        const cw = flt(px.cell.w);
        const ch = flt(px.cell.h);
        const tall_enough = @max(r.rows, idx(@ceil(place.line + 0.5)));
        return .{
            .hides = flt(place.hides) * cw,
            .kind = kind,
            .id = px.base + 6 + @as(u32, @intFromBool(kind != .on)),
            .cols = r.cols,
            .rows = tall_enough,
            .cw = cw,
            .ch = ch,
            .t0 = now,
            .land = .{ place.line * ch, place.from * cw, place.to * cw },
            .s = .{
                .a = keep,
                .w = r.cols * px.cell.w / half,
                .h = tall_enough * px.cell.h,
                .unit = ch / 30,
                .left = 3 * cw,
                .size = r.size,
                .pal = try palette(keep, c, px.bg),
            },
        };
    }

    fn length(f: *const Film) f64 {
        return if (f.kind == .on) 1.62 else f.gone() + 0.56;
    }

    /// From here on only the closing line is still being written.
    fn gone(f: *const Film) f64 {
        return if (f.kind == .lost) torn_for else 1.22;
    }

    /// How long the frame at `t` stands. Where nothing moves, one is enough.
    fn stand(f: *const Film, t: f64) f64 {
        const frame = 1.0 / @as(f64, fps);
        const rest: [2]f64 = switch (f.kind) {
            .on => .{ if (f.hurried) fall else 1.08, fall },
            .off => .{ 0.10, f.gone() - folding },
            .lost => .{ 0.10, tearing },
        };
        if (t >= rest[0] and t < rest[1] - 0.001) return rest[1] - t;
        // tearing wants to be coarse, everything else at the end is quick and takes twice the frames
        const torn = f.kind == .lost and t >= tearing and t < f.gone() - folding;
        return if (f.kind == .on or torn) frame else frame / 2;
    }

    /// Whether every frame is with the terminal.
    pub fn handedOver(f: *const Film) bool {
        return f.next > f.length();
    }

    /// Whether everything has been played. Kitty counts each frame from when it really
    /// came up, so it falls behind a little with every one. The last frame is empty:
    /// waiting costs nothing, wiping too early would cut the end off.
    pub fn over(f: *const Film, now: f64) bool {
        return f.handedOver() and now >= f.t0 + f.shown + lag * flt(f.sent);
    }

    /// Nothing more to see; the next look at `over` says so.
    pub fn stop(f: *Film) void {
        f.next = f.length() + 1;
        f.t0 = -std.math.inf(f64);
    }

    /// Somebody is asked something underneath: straight to the end.
    pub fn hurry(f: *Film) void {
        if (f.kind != .on or f.hurried) return;
        f.hurried = true;
        f.next = @max(f.next, strike);
    }

    pub fn wipe(f: *const Film, buf: *[48]u8) []const u8 {
        if (f.sent == 0) return "";
        return std.fmt.bufPrint(buf, "\x1b_Ga=d,d=I,i={d},q=2\x1b\\", .{f.id}) catch unreachable;
    }

    /// The frames that will soon be needed, at most `most` of them.
    pub fn more(f: *Film, tmp: Allocator, px: *Pixels, now: f64, most: usize) Error![]const u8 {
        var out: Buf = .empty;
        var n: usize = 0;
        const ahead: f64 = if (f.kind == .on) 0.20 else 9; // nothing comes in between any more
        while (n < most and f.next <= f.length() and now + ahead >= f.t0 + f.shown) : (n += 1) {
            const afterglow = f.kind == .on and f.next >= 1.08 and f.next < fall;
            if (afterglow and f.hurried) f.next = fall;
            const step = f.stand(f.next);
            const last = f.next + step > f.length();
            const ms = idx(@round(step * 1000));
            f.s.a = tmp;
            const m = try f.s.paint(if (last) .{} else if (f.kind == .on) f.rise(f.next) else f.sink(f.next));
            if (f.sent == 0) {
                // room first, so that the picture lies whole on the screen; the cursor stays in front of it
                for (0..f.rows) |_| try out.appendSlice(tmp, "\r\n");
                try out.print(tmp, "\x1b[{d}A", .{f.rows});
                try px.send(tmp, &out, m, try text.fmt(tmp, "a=T,f=100,i={d},c={d},r={d},C=1,z=10,", .{ f.id, f.cols, f.rows }), "");
                try out.print(tmp, "\x1b_Ga=a,i={d},r=1,z={d},s=2,v=2,q=2\x1b\\", .{ f.id, ms });
            } else try px.send(tmp, &out, m, try text.fmt(tmp, "a=f,f=100,i={d},z={d},", .{ f.id, ms }), "a=f,");
            f.sent += 1;
            f.shown += step;
            f.next += step;
        }
        return out.items;
    }

    /// Hides whole rows of text, never half a letter.
    fn rowsAround(f: *const Film, y0: f64, y1: f64) [2]f64 {
        return .{ @floor(y0 / f.ch) * f.ch, @ceil(y1 / f.ch) * f.ch };
    }

    fn rise(f: *const Film, t: f64) Frame {
        const u = f.s.unit;
        const all: [2]f64 = .{ 0, flt(f.s.h) };
        const mid = 1.2 * f.ch + f.s.size / 2;
        const x0 = f.s.left;
        const x1 = x0 + f.s.size / tall * wide;
        const seed: u64 = @intFromFloat(t * 97);
        if (t < 0.20) {
            const q = std.math.pow(f64, part(t, 0.04, 0.18), 1.6);
            const l = mix(14 * u, (x1 - x0) / 2 + 26 * u, q);
            const cx = (x0 + x1) / 2;
            return .{
                .black = all,
                .glow = 1.2,
                .beam = .{ .x0 = cx - l, .x1 = cx + l, .y = mid, .w = mix(1, 1.8, q), .light = mix(0.8, 1.1, q), .taper = mix(0.5, 0.18, q) },
                .point = if (q < 0.6) .{ .x = cx, .y = mid, .r = mix(1.2, 2.8, part(t, 0, 0.05)) * u * (1 - q) } else null,
            };
        }
        if (t < fall) {
            const open = settle(part(t, 0.20, 0.30));
            const build = part(t, 0.20, 0.80);
            const hit = if (t >= strike) 1 - part(t, strike, 1.08) else 0;
            return .{
                .black = all,
                .letters = true,
                .build = build,
                .ghost = 0.055,
                .x = if (t >= strike) 1 else 0,
                .fill = 0.8 + 0.15 * hit,
                .hit = hit,
                .squash = mix(0.05, 1, open),
                .middle = mid,
                .shift = 1.6 + 2.4 * hit,
                .glow = 0.5 + 0.45 * hit,
                .tear = if (hit > 0) 0.34 * hit else if (build < 1) 0.10 else 0,
                .seed = seed,
                .beam = if (open < 1)
                    .{ .x0 = x0 - 26 * u, .x1 = x1 + 26 * u, .y = mid, .light = 1 - open }
                else if (hit > 0)
                    .{ .x0 = mix(x0, x1, mix(0.69, 0.16, hit)), .x1 = flt(f.s.w * half) + 60 * u, .y = mid, .w = 1.8, .light = hit, .hue = .pink, .taper = 0.4 }
                else
                    null,
            };
        }
        const line = f.land[0];
        if (t < 1.36) {
            const q = std.math.pow(f64, part(t, fall, 1.36), 1.5);
            const squash = mix(1, 0.02, q);
            const y = mix(mid, line, q);
            const reach = f.s.size / 2 * squash + 12 * u;
            return .{
                .black = f.rowsAround(y - reach, y + reach),
                .letters = true,
                .fill = mix(0.85, 1, q),
                .squash = squash,
                .middle = y,
                .shift = 1.6 + 2 * q,
                .glow = 0.5 + 0.4 * q,
                .beam = .{ .x0 = x0 - 26 * u, .x1 = x1 + 26 * u, .y = y, .w = 1.5, .light = q },
            };
        }
        const q = settle(part(t, 1.36, 1.60));
        return .{ .glow = 0.9, .beam = .{ .x0 = f.land[1], .x1 = mix(x1 + 26 * u, f.land[2], q), .y = line, .light = 1 - q, .taper = 0.08 } };
    }

    fn sink(f: *const Film, t: f64) Frame {
        const lost = f.kind == .lost;
        const u = f.s.unit;
        const mid = 0.8 * f.ch + f.s.size / 2;
        const line = f.land[0];
        // the closing line already lies there; around it the window may be see-through
        const dark = f.rowsAround(line, line);
        const from = f.land[1];
        const x1 = f.s.left + f.s.size / tall * wide;
        // as wide as the letters at least: an edge right through them would show
        const cover: [2]f64 = if (f.hides > 0) .{ dark[0], @max(f.hides, x1 + 60 * u) } else .{ 0, 0 };
        const seed: u64 = @intFromFloat(t * 61);
        const fold = f.gone() - folding;
        if (t < fold) {
            const torn = if (lost) part(t, tearing, tearing + 0.16) else 0;
            return .{
                .black = dark,
                .cover = cover,
                .letters = true,
                .fill = 0.82,
                .colors = if (torn > 0.45) .drained else .full,
                .squash = mix(0.04, 1, settle(part(t, 0, 0.09))),
                .middle = mid,
                .shift = 1.4 + 1.6 * torn,
                .tear = torn,
                .seed = seed,
            };
        }
        if (t < f.gone()) {
            const q = std.math.pow(f64, part(t, fold, f.gone()), 1.4);
            const y = mix(mid, line, q);
            return .{
                .black = dark,
                .cover = cover,
                .letters = true,
                .fill = 0.95,
                .colors = if (lost) .pink else .full,
                .squash = mix(1, 0.03, q),
                .middle = y,
                .shift = 2.4,
                .glow = 0.8,
                .tear = if (lost) 0.6 else 0,
                .seed = seed,
                .beam = if (lost) null else .{ .x0 = f.s.left - 20 * u, .x1 = x1, .y = y, .w = 1.4, .light = q },
            };
        }
        const v = t - f.gone();
        const q = settle(part(v, 0, 0.30));
        const wait: f64 = if (lost) 0.14 else 0.06;
        const n = 5 + 520 * std.math.pow(f64, @max(0, v - wait), 2);
        return .{
            .row = dark[0],
            .typed = n * f.cw,
            .glow = 0.9,
            .point = .{ .x = from, .y = line, .r = 4.5 * u * (1 - part(v, 0.32, 0.50)) },
            .beam = if (lost or q >= 1) null else .{ .x0 = from, .x1 = mix(x1, from + 8 * u, q), .y = line, .light = 1 - q, .taper = 0.25 },
            .crack = if (lost and v < wait) .{ .x0 = from, .x1 = x1, .y = line, .amp = mix(1, 7, q), .light = 1, .seed = 4 + seed / 2 } else null,
        };
    }
};

// -- what stays -------------------------------------------------------------------------

/// The line that broke. It stays in the scrollback.
pub fn crack(a: Allocator, px: *Pixels, c: Roles, cells: usize) Error![]const u8 {
    const s: Screen = .{ .a = a, .w = cells * px.cell.w / half, .h = px.cell.h, .unit = flt(px.cell.h) / 30, .left = 0, .size = 1, .pal = try palette(a, c, px.bg) };
    const m = try s.paint(.{ .glow = 0, .crack = .{ .x0 = 0, .x1 = flt(cells * px.cell.w), .y = flt(px.cell.h) / 2, .amp = 3, .light = 0.9, .seed = 9 } });
    const id = try px.ownId();
    var out: Buf = .empty;
    try px.show(a, &out, id, try broad(a, m), cells, 1);
    return (try Pixels.prefix(a, try Pixels.place(a, id, cells, 1), out.items))[0];
}

/// The line that broke, for terminals without pictures.
pub fn brokenLine(a: Allocator, c: Rgb, cells: usize) Error![]const u8 {
    var rnd: std.Random.DefaultPrng = .init(9);
    var out: Buf = .empty;
    var i: usize = 0;
    while (i < cells) {
        const left = 1 - flt(i) / flt(cells);
        const n = @min(cells - i, 1 + rnd.random().uintLessThan(usize, 2 + idx(7 * left)));
        try out.print(a, "{f}{s}", .{ text.shade(c, 0.35 + 0.65 * left), try text.repeat(a, "─", n) });
        const gap = @min(cells - i - n, 1 + rnd.random().uintLessThan(usize, 2 + idx(3 * (1 - left))));
        try out.appendSlice(a, try text.spaces(a, gap));
        i += n + gap;
    }
    return out.items;
}

/// The tube for the setup, at most `rows` high. With `lights` it comes on: the
/// point, the line, and the X striking. The same `nr` shows the same picture.
pub fn picture(a: Allocator, px: *Pixels, c: Roles, cols: usize, rows: usize, nr: usize, lights: bool) Error![]const []const u8 {
    var f = (try Film.init(a, px, c, .on, .{ .cols = cols, .line = 0, .from = 0, .to = 0 }, 99, 0)) orelse return &.{};
    f.rows = @min(@min(f.rows, rows), 11);
    if (f.rows < 4) return &.{};
    f.s.h = f.rows * px.cell.h;
    f.s.size = @min(f.s.size, (flt(f.rows) - 1.8) * f.ch);
    f.s.a = a;
    const animate = lights and px.animations;
    const key = px.keyOf("tube", .{ f.cols, f.rows, nr, animate });
    const id = px.fixedId(key);
    const lines = try Pixels.place(a, id, f.cols, f.rows);
    if (px.used.contains(id)) return lines;
    try px.used.put(px.gpa, id, key);
    var out: Buf = .empty;
    const step = 1.0 / @as(f64, fps);
    var t: f64 = if (animate) 0 else 1.1;
    try px.show(a, &out, id, try broad(a, try f.s.paint(f.rise(t))), f.cols, f.rows);
    if (!animate) return Pixels.prefix(a, lines, out.items);
    try out.print(a, "\x1b_Ga=a,i={d},r=1,z=33,q=2\x1b\\", .{id});
    while (t < 1.09) {
        t += step;
        if (t > 0.24 and t < Film.strike) t = Film.strike;
        try px.send(a, &out, try broad(a, try f.s.paint(f.rise(t))), try text.fmt(a, "a=f,f=100,i={d},z=33,", .{id}), "a=f,");
    }
    try out.print(a, "\x1b_Ga=a,i={d},s=3,v=2,q=2\x1b\\", .{id});
    return Pixels.prefix(a, lines, out.items);
}

// -- no signal ----------------------------------------------------------------------------

pub const card_cols = 16;
pub const card_rows = 4;
const label_w = 160;
const label_h = 24;

/// A run with nothing to do, one that failed, and one that failed with a film before the card.
pub const Mood = enum { idle, lost, after };

/// A small test card. It opens like the tube and flickers once; after a failure it does not recover.
pub fn card(a: Allocator, px: *Pixels, c: Roles, mood: Mood) Error![]const []const u8 {
    const label = try inflate(a);
    const pal = try cardColors(a, c, mood != .idle);
    const id = try px.ownId();
    var out: Buf = .empty;
    const Beat = struct { open: f64 = 1, jolt: f64 = 0, ms: usize = 33 };
    const opens = [_]Beat{ .{ .open = 0.03 }, .{ .open = 0.55 }, .{ .open = 0.88 } };
    const idle = opens ++ [_]Beat{ .{ .ms = 620 }, .{ .jolt = 1 }, .{ .jolt = 0.5 }, .{ .ms = 90 }, .{ .jolt = 0.8 }, .{} };
    const lost = opens ++ [_]Beat{ .{ .ms = 300 }, .{ .jolt = 1 }, .{ .jolt = 1.4 }, .{ .jolt = 0.6, .ms = 260 }, .{ .jolt = 1.4 }, .{ .jolt = 0.9 }, .{ .jolt = 0.49 } };
    // until the film above it is over there is nothing to see
    const after = [_]Beat{.{ .open = 0, .ms = idx(1000 * Film.torn_for) + 80 }} ++ lost;
    const seq: []const Beat = switch (mood) {
        .idle => &idle,
        .lost => &lost,
        .after => &after,
    };
    if (!px.animations) {
        const last = seq[seq.len - 1];
        try px.show(a, &out, id, try drawCard(a, px, pal, label, last.open, last.jolt, seq.len - 1), card_cols, card_rows);
        return Pixels.prefix(a, try Pixels.place(a, id, card_cols, card_rows), out.items);
    }
    for (seq, 0..) |b, i| {
        const m = if (b.open > 0) try drawCard(a, px, pal, label, b.open, b.jolt, i) else blank: {
            var none: Image = try .init(a, card_cols * px.cell.w, card_rows * px.cell.h);
            none.palette = pal;
            break :blank none;
        };
        if (i == 0) {
            try px.show(a, &out, id, m, card_cols, card_rows);
            try out.print(a, "\x1b_Ga=a,i={d},r=1,z={d},q=2\x1b\\", .{ id, b.ms });
        } else try px.send(a, &out, m, try text.fmt(a, "a=f,f=100,i={d},z={d},", .{ id, b.ms }), "a=f,");
    }
    try out.print(a, "\x1b_Ga=a,i={d},s=3,v=2,q=2\x1b\\", .{id});
    return Pixels.prefix(a, try Pixels.place(a, id, card_cols, card_rows), out.items);
}

fn inflate(a: Allocator) Error![]const u8 {
    const data = @embedFile("no_signal")[4..]; // the first four bytes are its size
    const out = try a.alloc(u8, label_w * label_h);
    var in: std.Io.Reader = .fixed(data);
    var d: std.compress.flate.Decompress = .init(&in, .zlib, try a.alloc(u8, std.compress.flate.max_window_len));
    d.reader.readSliceAll(out) catch return error.OutOfMemory;
    return out;
}

const bars_n = 7;
const bar_levels = 8;

/// 0 clear, 1..16 black to white, then the seven bars from dark to full, then from full to white.
fn cardColors(a: Allocator, c: Roles, lost: bool) Error![]const u8 {
    const hues = [bars_n]Rgb{ lit(.hex("#F2FEFF"), 0.80), text.lerp(c.accent, .white, 0.52), c.accent, lit(c.accent, 0.36), lerpHue(c.info), c.signal, lit(c.signal, 0.10) };
    var rgb: [(17 + bars_n * bar_levels * 2) * 3]u8 = @splat(0);
    var alpha: [17 + bars_n * bar_levels * 2]u8 = @splat(255);
    alpha[0] = 0;
    for (0..16) |i| {
        const line = if (lost) text.lerp(.black, c.signal, flt(i) / 15) else text.lerp(.black, .white, flt(i) / 15);
        rgb[(1 + i) * 3 ..][0..3].* = .{ line.r, line.g, line.b };
    }
    for (hues, 0..) |hue, h| for (0..bar_levels) |i| {
        const q = flt(i + 1) / bar_levels;
        const dark = lit(hue, q);
        const pale = text.lerp(hue, .white, q);
        rgb[(17 + h * bar_levels + i) * 3 ..][0..3].* = .{ dark.r, dark.g, dark.b };
        rgb[(17 + (bars_n + h) * bar_levels + i) * 3 ..][0..3].* = .{ pale.r, pale.g, pale.b };
    };
    var out: Buf = .empty;
    try Pixels.chunk(a, &out, "PLTE", &rgb);
    try Pixels.chunk(a, &out, "tRNS", &alpha);
    return out.items;
}

/// The violet of a run is made for text; between cyan and pink it needs more body.
fn lerpHue(c: Rgb) Rgb {
    const low = @min(c.r, @min(c.g, c.b));
    return .{ .r = c.r - low / 3, .g = c.g - low / 2, .b = 255 };
}

fn drawCard(a: Allocator, px: *Pixels, pal: []const u8, label: []const u8, open: f64, jolt: f64, seed: usize) Error!Image {
    var m: Image = try .init(a, card_cols * px.cell.w, card_rows * px.cell.h);
    m.palette = pal;
    const unit = flt(px.cell.h) / 30;
    const w = flt(m.w);
    const inset = 11 * unit;
    const h = flt(m.h) - 2 * inset;
    const cx = w / 2;
    const cy = flt(m.h) / 2;
    const pitch = @max(3, @round(3 * unit));
    var rnd: std.Random.DefaultPrng = .init(seed);
    const box = [2]f64{ w * 0.335, h * 0.135 };
    var slip: f64 = 0;
    var rows_left: usize = 0;
    for (0..m.h) |yy| {
        if (rows_left == 0) {
            rows_left = 2 + rnd.random().uintLessThan(usize, 9);
            slip = std.math.clamp(rnd.random().floatNorm(f64), -2, 2) * 6 * jolt * unit;
        }
        rows_left -= 1;
        const y = (flt(yy) + 0.5 - cy) / open + cy; // squashed while it opens
        const v = (y - inset) / h;
        if (v < 0 or v >= 1) continue;
        const scan = open < 1 or @mod(flt(yy), pitch) < pitch * 0.6;
        for (0..m.w) |xx| {
            const x = flt(xx) + 0.5 + slip;
            if (x < 0 or x >= w) continue;
            const p = m.at(xx, yy);
            const n = @min(bars_n - 1, idx(x / w * bars_n));
            const gap = @min(@mod(x, w / bars_n), w / bars_n - @mod(x, w / bars_n)) < 0.8 * unit;
            var bar: ?usize = null; // which color, and how much of it
            var much: usize = bar_levels - 1;
            if (!gap and v < 0.74 and scan) bar = n;
            if (!gap and v >= 0.80 and n % 2 == 0) {
                bar = bars_n - 1 - n;
                much = 4;
            }
            p.* = if (bar) |b| @intCast(17 + b * bar_levels + much) else 1;
            // hairlines and lettering, which stay readable when the bars only tremble
            const lx = if (jolt < 0.5) x - slip * 0.8 else x;
            const dx = @abs(lx - cx);
            const dy = @abs(y - cy);
            var light: f64 = 0;
            if (dx < box[0] and dy < box[1]) {
                bar = null;
                p.* = 1;
                const edge = @min(box[0] - dx, box[1] - dy);
                light = 0.7 * clamp01(1.1 * unit + 0.5 - edge);
                light = @max(light, lettering(label, (lx - cx) / (box[0] * 1.72) + 0.5, (y - cy) / (box[0] * 1.72 * label_h / label_w) + 0.5));
            } else light = clamp01(0.65 * unit + 0.5 - @abs(std.math.hypot(lx - cx, y - cy) - h / 2));
            if (light < 0.06) continue;
            p.* = if (bar) |b| @intCast(17 + (bars_n + b) * bar_levels + @min(bar_levels - 1, idx(light * bar_levels))) else @intCast(1 + idx(@round(light * 15)));
        }
    }
    return m;
}

/// NO SIGNAL at a place between 0 and 1, between four of its pixels.
fn lettering(label: []const u8, u: f64, v: f64) f64 {
    const x = u * label_w - 0.5;
    const y = v * label_h - 0.5;
    if (x < 0 or y < 0 or x >= label_w - 1 or y >= label_h - 1) return 0;
    const i = idx(y) * label_w + idx(x);
    const tx = x - @floor(x);
    const ty = y - @floor(y);
    const top = flt(label[i]) * (1 - tx) + flt(label[i + 1]) * tx;
    const low = flt(label[i + label_w]) * (1 - tx) + flt(label[i + label_w + 1]) * tx;
    return (top * (1 - ty) + low * ty) / 255;
}

pub const Quip = struct { head: []const u8, line: []const u8 };

/// Two lines beside the test card, in English for everyone. They only claim what is true.
pub fn quip(a: Allocator, unchanged: bool, packages: usize, hour: ?u8) Error!Quip {
    if (hour) |h| if (h >= 22 or h < 5) return .{ .head = "0x04 EOT", .line = "End of transmission." };
    if (unchanged) return .{ .head = "304 Not Modified", .line = "The mirrors shrug." };
    return .{ .head = "0x90 NOP", .line = if (packages > 0) try text.fmt(a, "{d} packages, 0 changes.", .{packages}) else "0 changes." };
}

/// The same after a failure.
pub fn alarm(why: Trouble) Quip {
    return switch (why) {
        .missing => .{ .head = "404 Not Found", .line = "No such package." },
        .conflict => .{ .head = "409 Conflict", .line = "That file is taken." },
        .locked => .{ .head = "423 Locked", .line = "The database is locked." },
        .offline => .{ .head = "503 Service Unavailable", .line = "The mirrors stay silent." },
        .other => .{ .head = "0x15 NAK", .line = "yay said no." },
    };
}

const testing = std.testing;

test crossings {
    var xs: [8]f64 = undefined;
    try testing.expectEqual(4, crossings(letters[0], 1300, &xs).len);
    try testing.expectEqual(2, crossings(letters[0], 300, &xs).len);
    try testing.expectEqual(4, crossings(letters[1], 800, &xs).len); // the hole
    const x = crossings(letters[3], 100, &xs);
    try testing.expect(x[0] > 6544 and x[3] < wide);
}

test "a film ends with nothing on the screen" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var px: Pixels = try .init(testing.allocator, .{}, .{ .w = 6, .h = 13 }, 1);
    defer px.deinit();
    for ([_]Kind{ .on, .off, .lost }) |kind| {
        var f = (try Film.init(a, &px, .{}, kind, .{ .cols = 100, .line = 2.8, .from = 3, .to = 33 }, 40, 10)).?;
        var now: f64 = 10;
        var frames: usize = 0;
        while (!f.over(now)) : (now += 0.03) {
            const bytes = try f.more(a, &px, now, 3);
            frames += std.mem.count(u8, bytes, "f=100");
            try testing.expect(now < 13);
        }
        try testing.expectEqual(f.sent, frames);
        for ((try f.s.paint(.{})).px) |v| try testing.expectEqual(0, v);
    }
}

test quip {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try testing.expectEqualStrings("0x04 EOT", (try quip(a, true, 5, 23)).head);
    try testing.expectEqualStrings("304 Not Modified", (try quip(a, true, 5, 12)).head);
    try testing.expectEqualStrings("1287 packages, 0 changes.", (try quip(a, false, 1287, 5)).line);
    try testing.expectEqualStrings("0 changes.", (try quip(a, false, 0, null)).line);
}

/// Columns and rows a picture asks for, and its size in pixels.
fn asked(sent: []const u8) ![4]usize {
    var got: [4]usize = undefined;
    for ([_][]const u8{ ",c=", ",r=" }, got[0..2]) |key, *v| {
        const at = std.mem.indexOf(u8, sent, key).? + key.len;
        v.* = try std.fmt.parseInt(usize, sent[at..std.mem.indexOfScalarPos(u8, sent, at, ',').?], 10);
    }
    var head: [24]u8 = undefined;
    try std.base64.standard.Decoder.decode(&head, sent[std.mem.indexOfScalar(u8, sent, ';').? + 1 ..][0..32]);
    for (got[2..], [_]usize{ 16, 20 }) |*v, at| v.* = std.mem.readInt(u32, head[at..][0..4], .big);
    return got;
}

test "test card, broken line and setup picture in every size of cell" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_]kitty.Cell{ .{ .w = 5, .h = 9 }, .{}, .{ .w = 20, .h = 40 } }) |cell| {
        var px: Pixels = try .init(testing.allocator, .{}, cell, 1);
        defer px.deinit();
        try testing.expectEqual(card_rows, (try card(a, &px, .{}, .idle)).len);
        try testing.expectEqual(40, text.width(try crack(a, &px, .{}, 40)));
        const first = try picture(a, &px, .{}, 100, 9, 1, true);
        // kitty keeps the proportions of what stands in the text: a wrong size leaves a gap
        for ([_][]const u8{ first[0], (try card(a, &px, .{}, .after))[0], try crack(a, &px, .{}, 40) }) |sent| {
            const cols, const rows, const w, const h = try asked(sent);
            try testing.expect(w <= cols * cell.w and w + 2 > cols * cell.w);
            try testing.expectEqual(rows * cell.h, h);
        }
        try testing.expect(first[0].len > 1000);
        try testing.expect((try picture(a, &px, .{}, 100, 9, 1, true))[0].len < 1000);
        try testing.expectEqual(0, (try picture(a, &px, .{}, 100, 3, 1, true)).len);
    }
    for (0..60) |n| try testing.expectEqual(n, text.width(try brokenLine(a, .white, n)));
}

test "the end can be seen, and is not cut off" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var px: Pixels = try .init(testing.allocator, .{}, .{ .w = 6, .h = 13 }, 1);
    defer px.deinit();
    for ([_]Kind{ .off, .lost }) |kind| {
        var f = (try Film.init(a, &px, .{}, kind, .{ .cols = 100, .line = 2.8, .from = 3, .to = 33 }, 40, 0)).?;
        _ = try f.more(a, &px, 0, 8);
        try testing.expect(f.shown > 0.4); // the picture stands while the rest is being drawn
        while (!f.handedOver()) _ = try f.more(a, &px, 0, 9);
        try testing.expect(f.shown > 1.6 and f.shown < 2.3);
        try testing.expect(!f.over(f.shown + 0.1)); // the terminal may be behind
        try testing.expect(f.over(f.shown + 1));
        f.stop();
        try testing.expect(f.over(0));
    }
}

test "every width that has a tube can show it" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]kitty.Cell{ .{ .w = 4, .h = 11 }, .{ .w = 10, .h = 20 }, .{ .w = 9, .h = 9 } }) |cell| for ([_]usize{ 57, 58, 66, 80, 81, 97, 113, 240 }) |cols| {
        var px: Pixels = try .init(testing.allocator, .{}, cell, 1);
        defer px.deinit();
        for ([_]Kind{ .on, .off, .lost }) |kind| for ([_]f64{ 3, 40, 111 }) |to| {
            errdefer std.debug.print("{t}, {d} columns, line up to {d}\n", .{ kind, cols, to });
            _ = arena.reset(.retain_capacity);
            var f = (try Film.init(arena.allocator(), &px, .{}, kind, .{ .cols = cols, .line = if (kind == .lost) card_rows + 0.5 else 1.8, .from = 2.5, .to = to, .hides = if (kind == .lost) 48 else 0 }, 60, 0)).?;
            var t: f64 = 0;
            while (t < f.length()) : (t += 0.04) _ = try f.s.paint(if (kind == .on) f.rise(t) else f.sink(t));
        };
    };
}

test "a question shortens the start" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var px: Pixels = try .init(testing.allocator, .{}, .{ .w = 6, .h = 13 }, 1);
    defer px.deinit();
    var f = (try Film.init(a, &px, .{}, .on, .{ .cols = 100, .line = 2.8, .from = 3, .to = 33 }, 40, 0)).?;
    _ = try f.more(a, &px, 0, 9);
    f.hurry();
    var now: f64 = 0;
    while (!f.over(now)) : (now += 0.02) _ = try f.more(a, &px, now, 3);
    try testing.expect(f.shown < 1.05);
}

test "too small a window has no tube" {
    try testing.expectEqual(null, Film.room(.on, .{}, 50, 40));
    try testing.expectEqual(null, Film.room(.on, .{}, 120, 10));
    try testing.expect(Film.room(.on, .{}, 120, 40) != null);
}
