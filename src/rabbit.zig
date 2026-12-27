// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! The white rabbit of the `matrix` theme: a solid described by distances, looked
//! at from `turns` sides while it sits, and from one side while it leaps. Every
//! view is worked out once, when it is first needed.

const std = @import("std");
const Allocator = std.mem.Allocator;

const V = [3]f32;
pub const turns = 25;
pub const strides = 9;

pub const Kind = enum { none, fur, ear, eye };
pub const Dot = struct { kind: Kind = .none, light: f32 = 0 };

/// Looks along z, y is up, the ground is at -1.
const Pose = union(enum) {
    /// One ear goes down by this angle.
    sit: f32,
    leap,
};

fn ell(p: V, c: V, r: V) f32 {
    var k0: f32 = 0;
    var k1: f32 = 0;
    for (0..3) |i| {
        const q = (p[i] - c[i]) / r[i];
        k0 += q * q;
        k1 += (q / r[i]) * (q / r[i]);
    }
    k0 = @sqrt(k0);
    return k0 * (k0 - 1) / @max(@sqrt(k1), 1e-6);
}

/// The smaller one, with a soft seam.
fn melt(a: f32, b: f32, k: f32) f32 {
    const h = std.math.clamp(0.5 + 0.5 * (b - a) / k, 0, 1);
    return b + (a - b) * h - k * h * (1 - h);
}

/// A limb from `a` to `b`.
fn limb(p: V, a: V, b: V, r: f32) f32 {
    var pa: V = undefined;
    var ba: V = undefined;
    var on: f32 = 0;
    var len: f32 = 0;
    for (0..3) |i| {
        pa[i] = p[i] - a[i];
        ba[i] = b[i] - a[i];
        on += pa[i] * ba[i];
        len += ba[i] * ba[i];
    }
    const h = std.math.clamp(on / len, 0, 1);
    var d: f32 = 0;
    for (0..3) |i| d += sq(pa[i] - ba[i] * h);
    return @sqrt(d) - r;
}

fn sq(v: f32) f32 {
    return v * v;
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

/// An ear grows from `root`, leaning back by `back` and out by `out`.
fn ear(p: V, root: V, back: f32, out: f32, long: f32) [2]f32 {
    const x = p[0] - root[0];
    const y = p[1] - root[1];
    const z = p[2] - root[2];
    const y1 = y * @cos(back) - z * @sin(back);
    const z1 = y * @sin(back) + z * @cos(back);
    const q: V = .{ x * @cos(out) - y1 * @sin(out), x * @sin(out) + y1 * @cos(out), z1 };
    return .{
        ell(q, .{ 0, long, 0 }, .{ 0.115, long * 1.08, 0.085 }),
        ell(q, .{ 0.045, long * 1.02, 0.05 }, .{ 0.062, long * 0.82, 0.062 }),
    };
}

fn body(p: V, pose: Pose) Parts {
    const s: V = .{ @abs(p[0]), p[1], p[2] };
    switch (pose) {
        .sit => |down| {
            var d = melt(ell(p, .{ 0, -0.46, -0.44 }, .{ 0.47, 0.5, 0.55 }), ell(p, .{ 0, -0.36, 0.12 }, .{ 0.34, 0.5, 0.4 }), 0.22);
            d = melt(d, ell(s, .{ 0.31, -0.62, -0.28 }, .{ 0.2, 0.34, 0.42 }), 0.05); // thighs
            d = melt(d, ell(p, .{ 0, 0.26, 0.42 }, .{ 0.27, 0.28, 0.33 }), 0.14); // head
            d = melt(d, ell(p, .{ 0, 0.17, 0.7 }, .{ 0.16, 0.15, 0.17 }), 0.08); // muzzle
            d = melt(d, ell(s, .{ 0.31, -0.93, 0.08 }, .{ 0.12, 0.08, 0.36 }), 0.04); // hind feet
            d = melt(d, limb(s, .{ 0.15, -0.45, 0.34 }, .{ 0.14, -0.92, 0.46 }, 0.085), 0.05);
            d = @min(d, ell(p, .{ 0, -0.6, -1.03 }, .{ 0.17, 0.17, 0.17 })); // tail
            const tilt = if (p[0] > 0) down else 0;
            const e = ear(s, .{ 0.1, 0.46, 0.3 }, 0.24 + tilt, 0.17, 0.44);
            return .{ .fur = melt(d, e[0], 0.04), .ear = e[1], .eye = ell(s, .{ 0.215, 0.33, 0.56 }, .{ 0.05, 0.068, 0.068 }) };
        },
        .leap => {
            var d = melt(ell(p, .{ 0, 0, -0.42 }, .{ 0.36, 0.36, 0.5 }), ell(p, .{ 0, -0.02, 0.2 }, .{ 0.3, 0.29, 0.5 }), 0.2);
            d = melt(d, ell(p, .{ 0, 0.2, 0.72 }, .{ 0.24, 0.25, 0.3 }), 0.12);
            d = melt(d, ell(p, .{ 0, 0.12, 0.97 }, .{ 0.14, 0.13, 0.16 }), 0.08);
            d = melt(d, limb(s, .{ 0.13, -0.12, 0.45 }, .{ 0.13, -0.34, 1.05 }, 0.08), 0.06);
            d = melt(d, limb(s, .{ 0.22, -0.1, -0.6 }, .{ 0.2, -0.3, -1.05 }, 0.12), 0.1);
            d = melt(d, limb(s, .{ 0.2, -0.3, -1.05 }, .{ 0.2, -0.36, -1.42 }, 0.075), 0.05);
            d = @min(d, ell(p, .{ 0, 0.2, -0.95 }, .{ 0.15, 0.15, 0.15 }));
            const e = ear(s, .{ 0.1, 0.36, 0.6 }, 1.12, 0.14, 0.42);
            return .{ .fur = melt(d, e[0], 0.04), .ear = e[1], .eye = ell(s, .{ 0.2, 0.27, 0.83 }, .{ 0.05, 0.06, 0.06 }) };
        },
    }
}

const Ray = struct {
    x: f32,
    y: f32,
    ca: f32,
    sa: f32,
    pose: Pose,

    fn at(r: Ray, z: f32) V {
        return .{ r.x * r.ca - z * r.sa, r.y, r.x * r.sa + z * r.ca };
    }

    fn far(r: Ray, p: V) f32 {
        return body(p, r.pose).least();
    }

    fn hit(r: Ray) ?f32 {
        var z: f32 = 1.6;
        for (0..80) |_| {
            const d = r.far(r.at(z));
            if (d < 0.008) return z;
            z -= @min(d, 0.4) * 0.8;
            if (z < -1.6) return null;
        }
        return if (r.far(r.at(z)) < 0.03) z else null;
    }

    /// How bright the surface at `z` is.
    fn light(r: Ray, z: f32) f32 {
        const e = 0.02;
        const p = r.at(z);
        const d = r.far(p);
        var up = p;
        up[1] += e;
        const n: V = .{ r.far(.{ p[0] + e * r.ca, p[1], p[2] + e * r.sa }) - d, r.far(up) - d, r.far(r.at(z + e)) - d };
        const len = @max(@sqrt(sq(n[0]) + sq(n[1]) + sq(n[2])), 1e-6);
        const key = @max(0, (0.5 * n[0] + 0.66 * n[1] + 0.56 * n[2]) / len);
        const rim = 1 - std.math.clamp(n[2] / len, 0, 1);
        return 0.1 + 0.9 * std.math.pow(f32, key, 1.4) + 0.3 * sq(sq(rim));
    }
};

pub const Rabbit = struct {
    rows: usize,
    cols: usize,
    seen: [2][turns]?[]const Dot = @splat(@splat(null)),
    leaps: [strides]?[]const Dot = @splat(null),

    pub fn size(rows: usize) Rabbit {
        return .{ .rows = rows, .cols = (rows * 46 + 10) / 21 };
    }

    /// `turn` 0 looks at the viewer, 1 to the right. `twitch`: an ear goes down.
    pub fn sit(r: *Rabbit, keep: Allocator, turn: f64, twitch: bool) Allocator.Error![]const Dot {
        const i: usize = @intFromFloat(@round(std.math.clamp(turn, 0, 1) * (turns - 1)));
        const place = &r.seen[@intFromBool(twitch)][i];
        if (place.* == null) place.* = try r.view(keep, .{ .sit = if (twitch) 0.5 else 0 }, std.math.degreesToRadians(20 + 62 * @as(f32, @floatFromInt(i)) / (turns - 1)), 0);
        return place.*.?;
    }

    /// 0 rises, 1 dives.
    pub fn leap(r: *Rabbit, keep: Allocator, part: f64) Allocator.Error![]const Dot {
        const i: usize = @intFromFloat(@round(std.math.clamp(part, 0, 1) * (strides - 1)));
        if (r.leaps[i] == null) r.leaps[i] = try r.view(keep, .leap, std.math.degreesToRadians(78), std.math.degreesToRadians(34 - 100 * @as(f32, @floatFromInt(i)) / (strides - 1)));
        return r.leaps[i].?;
    }

    fn view(r: *const Rabbit, keep: Allocator, pose: Pose, a: f32, tilt: f32) Allocator.Error![]const Dot {
        const out = try keep.alloc(Dot, r.rows * r.cols);
        for (out, 0..) |*d, k| d.* = r.dot(k % r.cols, k / r.cols, .{ .x = 0, .y = 0, .ca = @cos(a), .sa = @sin(a), .pose = pose }, tilt);
        return out;
    }

    fn dot(r: *const Rabbit, col: usize, row: usize, from: Ray, tilt: f32) Dot {
        var counts: std.EnumArray(Kind, u8) = .initFill(0);
        var sum: f32 = 0;
        for (0..4) |k| {
            const fx = (@as(f32, @floatFromInt(col)) + 0.25 + 0.5 * @as(f32, @floatFromInt(k % 2))) / @as(f32, @floatFromInt(r.cols));
            const fy = (@as(f32, @floatFromInt(row)) + 0.25 + 0.5 * @as(f32, @floatFromInt(k / 2))) / @as(f32, @floatFromInt(r.rows));
            var ray = from;
            if (from.pose == .leap) {
                const x = (fx - 0.5) * 3;
                const y = (0.5 - fy) * 3;
                ray.x = x * @cos(tilt) + y * @sin(tilt) - 0.15;
                ray.y = y * @cos(tilt) - x * @sin(tilt);
            } else {
                ray.x = (fx - 0.5) * 2.6 - 0.1;
                ray.y = 1.5 - fy * 2.55;
            }
            const z = ray.hit() orelse continue;
            const b = body(ray.at(z), from.pose);
            const kind: Kind = if (b.eye <= @min(b.fur, b.ear)) .eye else if (b.ear < b.fur) .ear else .fur;
            counts.getPtr(kind).* += 1;
            sum += ray.light(z);
        }
        const n = counts.get(.fur) + counts.get(.ear) + counts.get(.eye);
        if (n < 2) return .{};
        return .{
            .kind = if (counts.get(.eye) >= @as(u8, if (r.rows > 15) 2 else 1)) .eye else if (counts.get(.ear) * 2 >= n) .ear else .fur,
            .light = sum / @as(f32, @floatFromInt(n)),
        };
    }
};

const testing = std.testing;

test "the rabbit has everything it needs, from every side" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]usize{ 21, 13 }) |rows| {
        var r: Rabbit = .size(rows);
        for (0..turns + strides) |i| {
            const dots = if (i < turns) try r.sit(arena.allocator(), @as(f64, @floatFromInt(i)) / (turns - 1), i % 2 == 1) else try r.leap(arena.allocator(), @as(f64, @floatFromInt(i - turns)) / (strides - 1));
            try testing.expectEqual(rows * r.cols, dots.len);
            var counts: std.EnumArray(Kind, usize) = .initFill(0);
            for (dots) |d| counts.getPtr(d.kind).* += 1;
            errdefer std.debug.print("{d} rows, view {d}: {any}\n", .{ rows, i, counts.values });
            try testing.expect(counts.get(.fur) * 8 > dots.len and counts.get(.eye) > 0);
            if (i < turns) try testing.expect(counts.get(.ear) > rows / 6);
        }
    }
}
