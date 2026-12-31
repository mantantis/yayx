// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! The white rabbit of the `matrix` theme: a solid described by distances, four rows
//! high. Shape and light of a pose are worked out once, when it is first needed; what
//! the light does not reach is code, and that runs on. With real pixels it is drawn
//! with characters of its own, elsewhere with the dots of Braille.

const std = @import("std");
const Allocator = std.mem.Allocator;
const kitty = @import("kitty.zig");
const text = @import("text.zig");
const flt = text.flt;

const V = [3]f32;

/// Rows it is high, and columns it takes at most, on the run.
pub const high = 4;
pub const long = 13;

pub const strides = 9;
pub const sides = 9;

pub const Pose = union(enum) {
    sit: struct {
        /// 0 from the side, up to `sides - 1`, which has gone around its nose.
        side: u8 = 0,
        /// One ear goes down.
        twitch: bool = false,
    },
    /// From the takeoff, 0, to the landing, `strides - 1`.
    run: u8,
    /// Out of its hole, a bit closer.
    peek,

    fn key(p: Pose) u16 {
        return switch (p) {
            .sit => |s| s.side * 2 + @as(u16, @intFromBool(s.twitch)),
            .run => |i| 100 + @as(u16, i),
            .peek => 200,
        };
    }
};

fn sq(v: f32) f32 {
    return v * v;
}

fn mix(a: f32, b: f32, t: f32) f32 {
    return a + (b - a) * t;
}

fn smooth(a: f32, b: f32, v: f32) f32 {
    const t = std.math.clamp((v - a) / (b - a), 0, 1);
    return t * t * (3 - 2 * t);
}

fn ell(p: V, c: V, r: V) f32 {
    var k0: f32 = 0;
    var k1: f32 = 0;
    for (0..3) |i| {
        const q = (p[i] - c[i]) / r[i];
        k0 += q * q;
        k1 += sq(q / r[i]);
    }
    k0 = @sqrt(k0);
    return k0 * (k0 - 1) / @max(@sqrt(k1), 1e-6);
}

/// The smaller one, with a soft seam.
fn melt(a: f32, b: f32, k: f32) f32 {
    const h = std.math.clamp(0.5 + 0.5 * (b - a) / k, 0, 1);
    return b + (a - b) * h - k * h * (1 - h);
}

/// A limb from `a` to `b`, getting thinner.
fn limb(p: V, a: V, b: V, r0: f32, r1: f32) f32 {
    var on: f32 = 0;
    var len: f32 = 0;
    for (0..3) |i| {
        on += (p[i] - a[i]) * (b[i] - a[i]);
        len += sq(b[i] - a[i]);
    }
    const h = std.math.clamp(on / len, 0, 1);
    var d: f32 = 0;
    for (0..3) |i| d += sq(p[i] - a[i] - (b[i] - a[i]) * h);
    return @sqrt(d) - mix(r0, r1, h);
}

const Parts = struct {
    fur: f32,
    /// Inside of the ears.
    ear: f32,
    eye: f32,

    fn least(p: Parts) f32 {
        return @min(p.fur, @min(p.ear, p.eye));
    }
};

/// What a pose is made of, worked out once for all points.
const Build = struct {
    sits: bool,
    head: V,
    /// How far the ears lie back, and one of them more than that.
    back: f32,
    drop: f32 = 0,
    paw: V = undefined,
    knee: V = undefined,
    foot: V = undefined,

    fn of(pose: Pose) Build {
        switch (pose) {
            .sit => |s| return .{ .sits = true, .head = .{ 0, 0.27, 0.3 }, .back = 0.22, .drop = if (s.twitch) 0.55 else 0 },
            .peek => return .{ .sits = true, .head = .{ 0, 0.27, 0.3 }, .back = 0.14 },
            .run => |i| {
                const u = @as(f32, @floatFromInt(i)) / (strides - 1);
                // angles from straight ahead, going down
                const front = std.math.degreesToRadians(mix(mix(95, 24, smooth(0, 0.35, u)), 82, smooth(0.6, 1, u)));
                const thigh = std.math.degreesToRadians(mix(158, 58, smooth(0.42, 0.85, u)));
                const shin = std.math.degreesToRadians(mix(152, 26, smooth(0.62, 1, u)));
                // on their way forward the hind legs are drawn in
                const reach = 1 - 0.5 * @sin(std.math.pi * smooth(0.42, 1, u));
                const knee: V = .{ 0.16, -0.1 - 0.4 * reach * @sin(thigh), -0.6 + 0.4 * reach * @cos(thigh) };
                return .{
                    .sits = false,
                    .head = .{ 0, 0.24, 0.74 },
                    .back = mix(1.0, 0.8, smooth(0.6, 1, u)),
                    .paw = .{ 0.1, -0.12 - 0.58 * @sin(front), 0.45 + 0.58 * @cos(front) },
                    .knee = knee,
                    .foot = .{ 0.15, knee[1] - 0.45 * reach * @sin(shin), knee[2] + 0.45 * reach * @cos(shin) },
                };
            },
        }
    }

    fn at(b: Build, p: V) Parts {
        const s: V = .{ @abs(p[0]), p[1], p[2] };
        var d: f32 = undefined;
        if (b.sits) {
            d = melt(ell(p, .{ 0, -0.5, -0.38 }, .{ 0.33, 0.44, 0.52 }), ell(p, .{ 0, -0.3, 0.06 }, .{ 0.25, 0.44, 0.32 }), 0.2);
            d = melt(d, ell(s, .{ 0.23, -0.62, -0.36 }, .{ 0.17, 0.33, 0.37 }), 0.045); // thighs
            d = melt(d, limb(s, .{ 0.22, -0.93, -0.42 }, .{ 0.2, -0.94, 0.06 }, 0.07, 0.055), 0.04);
            d = melt(d, limb(s, .{ 0.12, -0.42, 0.24 }, .{ 0.1, -0.92, 0.3 }, 0.085, 0.052), 0.05);
            d = melt(d, limb(s, .{ 0.1, -0.93, 0.3 }, .{ 0.1, -0.945, 0.4 }, 0.055, 0.05), 0.03);
            d = @min(d, ell(p, .{ 0, -0.66, -0.93 }, .{ 0.1, 0.15, 0.13 })); // tail
        } else {
            d = melt(ell(p, .{ 0, -0.02, -0.46 }, .{ 0.29, 0.33, 0.47 }), ell(p, .{ 0, -0.03, 0.2 }, .{ 0.23, 0.25, 0.48 }), 0.22);
            d = melt(d, limb(s, .{ 0.11, -0.12, 0.45 }, b.paw, 0.085, 0.045), 0.07);
            d = melt(d, limb(s, .{ 0.17, -0.1, -0.6 }, b.knee, 0.17, 0.085), 0.1);
            d = melt(d, limb(s, b.knee, b.foot, 0.075, 0.05), 0.05);
            d = @min(d, ell(p, .{ 0, 0.17, -0.93 }, .{ 0.09, 0.13, 0.12 }));
        }
        const h = b.head;
        const skull = melt(ell(p, h, .{ 0.17, 0.185, 0.235 }), ell(p, .{ 0, h[1] - 0.065, h[2] + 0.2 }, .{ 0.105, 0.1, 0.15 }), 0.09);
        d = melt(d, skull, 0.13);

        // an ear lies back, and out a little
        const back = b.back + if (p[0] > 0) b.drop else 0;
        const y = s[1] - h[1] - 0.12;
        const z = s[2] - h[2] + 0.08;
        const x = s[0] - 0.055;
        const up = y * @cos(back) - z * @sin(back);
        const q: V = .{ x * @cos(0.1) - up * @sin(0.1), x * @sin(0.1) + up * @cos(0.1), y * @sin(back) + z * @cos(back) };
        return .{
            .fur = melt(d, ell(q, .{ 0, 0.342, 0 }, .{ 0.088, 0.36, 0.06 }), 0.035),
            .ear = ell(q, .{ 0.035, 0.36, 0.045 }, .{ 0.05, 0.288, 0.045 }),
            .eye = ell(s, .{ 0.135, h[1] + 0.035, h[2] + 0.075 }, .{ 0.042, 0.047, 0.05 }),
        };
    }
};

/// One point of a pose: how much of it is rabbit, how bright, and whether it is an eye.
const Dot = struct { cover: f32 = 0, light: f32 = 0, eye: f32 = 0 };

/// Dots a row of the terminal is high here. What is on the screen may have more or fewer.
const fine = 24;
/// Dots for 1 in the space of the model.
const unit = 96.0 / 2.24;

const View = struct {
    const w = 126;
    const h = 96;

    dots: []const Dot,

    /// Looks along z, y is up, the ground is at -1.
    fn init(keep: Allocator, pose: Pose) Allocator.Error!View {
        const b: Build = .of(pose);
        const turn = std.math.degreesToRadians(switch (pose) {
            .sit => |s| 62 - 104 * @as(f32, @floatFromInt(s.side)) / (sides - 1),
            .run => @as(f32, 76),
            .peek => 56,
        });
        const lean: f32 = if (pose == .run) mix(0.26, -0.3, @as(f32, @floatFromInt(pose.run)) / (strides - 1)) else 0;
        const off: f32 = if (pose == .run) 0.24 else 0.12;
        const out = try keep.alloc(Dot, w * h);
        for (out, 0..) |*d, i| {
            const x = (@as(f32, @floatFromInt(i % w)) + 0.5 - w / 2) / unit;
            const y = 1.24 - (@as(f32, @floatFromInt(i / w)) + 0.5) / unit;
            const ray: Ray = .{ .b = b, .x = (x - off) * @cos(lean) + y * @sin(lean), .y = y * @cos(lean) - (x - off) * @sin(lean), .ca = @cos(turn), .sa = @sin(turn) };
            d.* = ray.look();
        }
        return .{ .dots = out };
    }

    fn at(v: View, x: isize, y: isize) Dot {
        if (x < 0 or y < 0 or x >= w or y >= h) return .{};
        return v.dots[@as(usize, @intCast(y)) * w + @as(usize, @intCast(x))];
    }

    /// Between the dots, or over all of them that lie within `step`.
    fn sample(v: View, x: f32, y: f32, step: f32) Dot {
        const n: usize = @intFromFloat(@ceil(@max(1, step)));
        var sum: Dot = .{};
        for (0..n) |j| for (0..n) |i| {
            const px = x + step * ((@as(f32, @floatFromInt(i)) + 0.5) / @as(f32, @floatFromInt(n)) - 0.5) - 0.5;
            const py = y + step * ((@as(f32, @floatFromInt(j)) + 0.5) / @as(f32, @floatFromInt(n)) - 0.5) - 0.5;
            if (px < -1 or py < -1 or px > w or py > h) continue;
            const fx = px - @floor(px);
            const fy = py - @floor(py);
            for (0..2) |dy| for (0..2) |dx| {
                const part = (if (dx == 1) fx else 1 - fx) * (if (dy == 1) fy else 1 - fy);
                const d = v.at(@as(isize, @intFromFloat(@floor(px))) + @as(isize, @intCast(dx)), @as(isize, @intFromFloat(@floor(py))) + @as(isize, @intCast(dy)));
                sum.cover += part * d.cover;
                sum.light += part * d.cover * d.light;
                sum.eye += part * d.cover * d.eye;
            };
        };
        if (sum.cover <= 0) return .{};
        const all: f32 = @floatFromInt(n * n);
        return .{ .cover = sum.cover / all, .light = sum.light / sum.cover, .eye = sum.eye / sum.cover };
    }
};

const Ray = struct {
    b: Build,
    x: f32,
    y: f32,
    ca: f32,
    sa: f32,

    fn parts(r: Ray, dx: f32, dy: f32, z: f32) Parts {
        const x = r.x + dx;
        return r.b.at(.{ x * r.ca - z * r.sa, r.y + dy, x * r.sa + z * r.ca });
    }

    fn look(r: Ray) Dot {
        var z: f32 = 1.3;
        var near: f32 = 1;
        var closest = z;
        for (0..60) |_| {
            const d = r.parts(0, 0, z).least();
            if (d < near) {
                near = d;
                closest = z;
            }
            if (d < 0.004 or z < -1.5) break;
            z -= @min(d, 0.4) * 0.9;
        }
        // what goes past closely covers a part of the dot
        const cover = 1 - smooth(0.1, 0.95, near * unit);
        if (cover <= 0) return .{};
        z = closest;
        const e = 0.012;
        const here = r.parts(0, 0, z);
        const d = here.least();
        const n: V = .{ r.parts(e, 0, z).least() - d, r.parts(0, e, z).least() - d, r.parts(0, 0, z + e).least() - d };
        const len = @max(@sqrt(sq(n[0]) + sq(n[1]) + sq(n[2])), 1e-6);
        const key = @max(0, (0.62 * n[0] + 0.66 * n[1] + 0.42 * n[2]) / (len * 0.9976));
        const rim = 1 - std.math.clamp(n[2] / len, 0, 1);
        const eye = here.eye <= @min(here.fur, here.ear);
        const light = 0.1 + 0.95 * std.math.pow(f32, key, 1.25) + 0.35 * rim * rim * rim;
        return .{ .cover = cover, .light = if (eye) 0 else if (here.ear < here.fur) light * 0.42 else light, .eye = if (eye) 1 else 0 };
    }
};

/// The poses there have been so far.
pub const Rabbit = struct {
    views: std.AutoHashMapUnmanaged(u16, View) = .empty,

    fn view(r: *Rabbit, keep: Allocator, pose: Pose) Allocator.Error!View {
        const e = try r.views.getOrPut(keep, pose.key());
        if (!e.found_existing) {
            errdefer _ = r.views.remove(pose.key());
            e.value_ptr.* = try .init(keep, pose);
        }
        return e.value_ptr.*;
    }
};

/// Three by five dots, like characters seen from far away.
const glyphs = [_]u15{
    0b111_001_010_010_100, 0b001_011_101_001_001, 0b010_111_101_001_010, 0b111_010_010_010_111, 0b010_111_011_110_010,
    0b010_111_101_101_001, 0b010_111_010_111_010, 0b111_101_001_001_010, 0b100_111_010_010_001, 0b111_001_001_001_111,
    0b101_111_101_001_010, 0b111_001_010_011_100, 0b100_111_101_100_011, 0b101_101_001_001_010, 0b111_101_011_001_010,
    0b011_010_111_010_100, 0b010_010_011_010_010, 0b111_000_000_000_111, 0b111_001_110_010_101, 0b111_101_101_101_111,
    0b010_110_010_010_111, 0b111_001_010_100_111, 0b111_001_011_001_111, 0b111_100_111_001_111, 0b111_001_001_010_010,
    0b010_101_111_101_010,
};

const noise = @import("bars.zig").noise;

/// From black over green to white.
fn tone(v: f32) [3]f32 {
    const steps = [5][3]f32{ .{ 2, 14, 10 }, .{ 14, 70, 50 }, .{ 72, 200, 142 }, .{ 190, 250, 222 }, .{ 250, 255, 253 } };
    const x = std.math.clamp(v, 0, 1) * 4;
    const i: usize = @min(3, @as(usize, @intFromFloat(x)));
    var out: [3]f32 = undefined;
    for (&out, steps[i], steps[i + 1]) |*o, a, b| o.* = mix(a, b, x - @as(f32, @floatFromInt(i)));
    return out;
}

/// A piece of the picture that has room for the rabbit and its hole. Lengths are in cells.
pub const Sheet = struct {
    a: Allocator,
    x: usize,
    y: usize,
    cols: usize,
    rows: usize,
    cell: kitty.Cell,
    /// Red, green, blue and how much covers what lies behind, each up to 255.
    px: [][4]f32,

    pub const dotted: kitty.Cell = .{ .w = 2, .h = 4 };

    pub fn init(a: Allocator, x: usize, y: usize, cols: usize, rows: usize, cell: ?kitty.Cell) Allocator.Error!Sheet {
        const c = cell orelse dotted;
        const px = try a.alloc([4]f32, cols * c.w * rows * c.h);
        @memset(px, @splat(0));
        return .{ .a = a, .x = x, .y = y, .cols = cols, .rows = rows, .cell = c, .px = px };
    }

    fn coarse(s: Sheet) bool {
        return s.cell.h < 8;
    }

    /// Over what is there already.
    fn put(p: *[4]f32, c: [3]f32, cover: f32) void {
        const under = p[3] / 255 * (1 - cover);
        const all = cover + under;
        if (all <= 0) return;
        for (0..3) |i| p[i] = (c[i] * cover + p[i] * under) / all;
        p[3] = all * 255;
    }

    pub const Stand = struct {
        /// Its middle, and the ground below it.
        x: f64,
        y: f64,
        left: bool = false,
        /// How much larger than life.
        size: f64 = 1,
        t: f64,
        /// The hole it goes into, or looks out of.
        hole: ?Hole = null,
        /// The run broke off: this is what its edges turn into.
        torn: ?text.Rgb = null,
    };

    pub fn rabbit(s: Sheet, r: *Rabbit, keep: Allocator, pose: Pose, o: Stand) Allocator.Error!void {
        const v = try r.view(keep, pose);
        const cw: f32 = @floatFromInt(s.cell.w);
        const ch: f32 = @floatFromInt(s.cell.h);
        const w = s.cols * s.cell.w;
        const mx: f32 = @as(f32, @floatCast(o.x - flt(s.x))) * cw;
        const my: f32 = @as(f32, @floatCast(o.y - flt(s.y))) * ch;
        // a cell is not always twice as high as wide, and the rabbit must not mind
        const step = fine / ch / @as(f32, @floatCast(o.size));
        for (s.px, 0..) |*p, i| {
            const px = @as(f32, @floatFromInt(i % w)) + 0.5;
            const py = @as(f32, @floatFromInt(i / w)) + 0.5;
            if (o.hole) |h| if (h.hides(s, px, py)) continue;
            var x = (px - mx) * step;
            if (o.left) x = -x;
            const y = View.h - (my - py) * step;
            if (y < -1 or y > View.h) continue;
            var pink: f32 = 0;
            if (o.torn != null) { // some lines have slipped
                const band: i64 = @intFromFloat(@floor(y / 8));
                if (noise(band, 91, 0) > 0.5) {
                    x += @floatCast(noise(band, 92, 0) * 34 - 17);
                    pink = 0.75;
                }
            }
            x += View.w / 2;
            if (x < -1 or x > View.w) continue;
            const d = v.sample(x, y, step);
            if (d.cover <= 0.01) continue;
            var c = tone(if (s.coarse()) @max(0.35, d.light * 1.15) else fur(d, x, y, o.t));
            if (s.coarse() and d.eye > 0.3) continue;
            if (o.torn) |hue| for (&c, [3]u8{ hue.r, hue.g, hue.b }) |*k, to| {
                k.* = mix(k.*, @as(f32, @floatFromInt(to)) * (0.35 + 0.65 * d.light), pink);
            };
            put(p, c, d.cover);
        }
    }

    /// White where there is light, and nothing but code where there is not.
    fn fur(d: Dot, x: f32, y: f32, t: f64) f32 {
        if (d.eye > 0.4) return 0.06;
        const gx: i64 = @intFromFloat(@floor(x / 4));
        const gy: i64 = @intFromFloat(@floor(y / 6));
        const col: u4 = @intFromFloat(@max(0, @min(3, x - @as(f32, @floatFromInt(gx * 4)))));
        const row: u4 = @intFromFloat(@max(0, @min(5, y - @as(f32, @floatFromInt(gy * 6)))));
        const beat = text.int(t * (0.6 + 1.6 * noise(gx, gy, 7)) + 9 * noise(gy, gx, 3));
        const g = glyphs[text.idx(noise(gx, gy, beat) * (glyphs.len - 1))];
        const m: f32 = if (col < 3 and row < 5 and g >> (14 - (row * 3 + col)) & 1 == 1) 1 else 0;
        // the rain goes on inside
        const tail = 9 + 8 * noise(gx, 5, 0);
        const behind: f32 = @floatCast(@mod(t * (4 + 4 * noise(gx, 2, 0)) + 40 * noise(gx, 1, 0) - flt(gy), tail) / tail);
        const code = (0.1 + 0.5 * d.light + (0.3 + 0.5 * d.light) * m) * (0.72 + 0.5 * sq(1 - behind));
        const lit = smooth(0.3, 0.72, d.light);
        return mix(code, 0.5 + 0.62 * d.light - 0.2 * (1 - m) * (1 - 0.55 * lit), lit);
    }

    /// A hole in the ground, seen from the side. `x` and `y` are its middle.
    pub const Hole = struct {
        x: f64,
        y: f64,
        /// 0 to 1.
        open: f64 = 1,

        pub const wide = 6.5;
        const deep = 0.55;

        /// Below its near edge there is ground.
        fn hides(h: Hole, s: Sheet, px: f32, py: f32) bool {
            const x = (@as(f64, px) / flt(s.cell.w) + flt(s.x) - h.x) / @max(0.01, wide * h.open);
            const y = @as(f64, py) / flt(s.cell.h) + flt(s.y) - h.y;
            return y > deep * h.open * @sqrt(@max(0, 1 - x * x));
        }
    };

    /// First what lies behind the rabbit, then, `near`, the edge in front of it.
    pub fn hole(s: Sheet, h: Hole, near: bool) void {
        if (h.open <= 0.02) return;
        const w = s.cols * s.cell.w;
        const rx = Hole.wide * h.open * flt(s.cell.w);
        const ry = Hole.deep * h.open * flt(s.cell.h);
        const line = if (s.coarse()) 0.55 else @max(0.8, flt(s.cell.h) / 24);
        for (s.px, 0..) |*p, i| {
            const x = flt(i % w) + 0.5 - (h.x - flt(s.x)) * flt(s.cell.w);
            const y = flt(i / w) + 0.5 - (h.y - flt(s.y)) * flt(s.cell.h);
            const q = std.math.hypot(x / rx, y / ry);
            if (q > 1.6) continue;
            // how far it is to the edge, about
            const slope = @max(1e-6, std.math.hypot(x / (rx * rx), y / (ry * ry))) / @max(1e-6, q);
            const far: f32 = @floatCast(@abs(q - 1) / slope);
            if (!near and q < 1) put(p, .{ 0, 0, 0 }, 1);
            if ((y > 0) != near) continue;
            const edge = 1 - smooth(@floatCast(line * 0.6), @floatCast(line * 0.6 + 1), far);
            const c = tone(if (near) 0.52 else 0.36);
            put(p, c, edge);
        }
    }

    /// Whether anything can be seen in a cell.
    pub fn any(s: Sheet, col: usize, row: usize) bool {
        const w = s.cols * s.cell.w;
        for (0..s.cell.h) |y| for (s.px[(row * s.cell.h + y) * w + col * s.cell.w ..][0..s.cell.w]) |p| {
            if (p[3] > 12) return true;
        };
        return false;
    }

    pub fn rgba(s: Sheet) Allocator.Error![]const u8 {
        const out = try s.a.alloc(u8, s.px.len * 4);
        for (s.px, 0..) |p, i| for (0..4) |k| {
            out[i * 4 + k] = if (p[3] < 1) 0 else @intFromFloat(std.math.clamp(p[k], 0, 255));
        };
        return out;
    }

    /// The dots of a cell and their color. Null if there are none.
    pub fn braille(s: Sheet, col: usize, row: usize) ?struct { bits: u8, c: text.Rgb } {
        var bits: u8 = 0;
        var sum: [3]f32 = @splat(0);
        var n: f32 = 0;
        for (0..4) |y| for (0..2) |x| {
            const p = s.px[(row * 4 + y) * s.cols * 2 + col * 2 + x];
            if (p[3] < 110 or @max(p[0], p[1], p[2]) < 12) continue;
            bits |= @import("draw.zig").dots[y][x];
            for (&sum, p[0..3]) |*to, k| to.* += k;
            n += 1;
        };
        if (bits == 0) return null;
        return .{ .bits = bits, .c = .{ .r = @intFromFloat(sum[0] / n), .g = @intFromFloat(sum[1] / n), .b = @intFromFloat(sum[2] / n) } };
    }
};

const testing = std.testing;

test "the rabbit has everything it needs, in every pose" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var r: Rabbit = .{};
    for (0..strides + 3) |i| {
        const pose: Pose = if (i < strides) .{ .run = @intCast(i) } else if (i == strides + 2) .peek else .{ .sit = .{ .side = @intCast((i - strides) * (sides - 1)), .twitch = i > strides } };
        var fur: usize = 0;
        var eye: usize = 0;
        var edge: usize = 0;
        for ((try r.view(a, pose)).dots, 0..) |d, k| {
            fur += @intFromBool(d.cover > 0.5);
            eye += @intFromBool(d.eye > 0.5);
            edge += @intFromBool(d.cover > 0.5 and (k % View.w == 0 or k % View.w == View.w - 1 or k < View.w));
        }
        errdefer std.debug.print("{any}: {d} fur, {d} eye, {d} cut off\n", .{ pose, fur, eye, edge });
        try testing.expect(fur > View.w * View.h / 10 and eye > 4 and edge == 0);
    }
    for ([_]?kitty.Cell{ null, .{ .w = 11, .h = 24 } }) |cell| {
        const s: Sheet = try .init(a, 3, 2, long, high + 1, cell);
        try s.rabbit(&r, a, .{ .sit = .{} }, .{ .x = 9.5, .y = 7, .t = 1 });
        var cells: usize = 0;
        for (0..s.rows) |y| for (0..s.cols) |x| {
            cells += @intFromBool(s.any(x, y));
        };
        try testing.expect(cells > 12 and cells < s.rows * s.cols);
    }
}
