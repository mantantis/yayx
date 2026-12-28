// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! The picture of `thermoptik`: one mark, and the hot air in front of it. Every line
//! of the screen is moved on its own, as raster interrupts did it in 1984. Heat tears
//! the mark apart until nobody can tell what it is, cold puts it back together.

const std = @import("std");
const light = @import("light.zig");
const kitty = @import("kitty.zig");
const text = @import("text.zig");
const Canvas = light.Canvas;
const V = light.V;
const smooth = light.smooth;
const splat = light.splat;

/// The mark, one unit from its middle to its top.
const outline = [_]light.P{
    .{ 0, 1 },         .{ 0.30, 0.30 },   .{ 0.62, -0.36 },  .{ 0.93, -1 },     .{ 0.62, -0.86 },
    .{ 0.31, -0.74 },  .{ 0.30, -0.55 },  .{ 0.25, -0.37 },  .{ 0.15, -0.23 },  .{ 0, -0.17 },
    .{ -0.15, -0.23 }, .{ -0.25, -0.37 }, .{ -0.30, -0.55 }, .{ -0.31, -0.74 }, .{ -0.62, -0.86 },
    .{ -0.93, -1 },    .{ -0.62, -0.36 }, .{ -0.30, 0.30 },
};

/// From cold to hot: a handful of fixed colors, like back then.
const inks = [_]V{ ink(28, 164, 232), ink(84, 190, 240), ink(168, 214, 236), ink(255, 170, 196), ink(255, 84, 160), ink(150, 40, 110) };
const white = ink(232, 246, 252);

/// The light it takes for the canvas to show this color.
fn ink(r: f32, g: f32, b: f32) V {
    @setEvalBranchQuota(10_000);
    var v = splat(0);
    for ([_]f32{ r, g, b }, 0..) |c, i| v[i] = -@log(1 - @min(0.93, c / 255.0)) / 1.5;
    return v;
}

pub const Air = struct {
    t: f32 = 0,
    /// How far heat has climbed, and how far cold after it. 0 is the feet, 1 the top.
    melt: f32 = 0,
    cool: f32 = 0,
    /// How hard the air shakes.
    wild: f32 = 1,
    /// Heat that comes over everything at once.
    flare: f32 = 0,
    /// Small gusts on their way up.
    gusts: []const f32 = &.{},
    /// A line of light on its way down that shows what is really there.
    scan: ?f32 = null,
    /// The same at the very end, over a mark that no longer hides.
    gleam: ?f32 = null,
    /// How much of the light is on.
    lit: f32 = 1,
};

/// `up`: 0 at the feet, 1 at the top.
pub fn heat(o: Air, up: f32) f32 {
    const soft = 0.3;
    const hot = smooth(0, 1, (o.melt * (1 + soft) - up) / soft);
    const cold = smooth(0, 1, (o.cool * (1 + soft) - up) / soft);
    var v = hot * (1 - cold) + o.flare * (0.45 + 0.3 * @sin(up * 5 - o.t * 9));
    for (o.gusts) |at| {
        const d = (up - at) / 0.13;
        v += 0.5 * @exp(-d * d);
    }
    return std.math.clamp(v, 0, 1);
}

pub fn paint(c: Canvas, o: Air) void {
    // big pixels where there are enough small ones
    const big: usize = if (c.sx >= 4) 2 else 1;
    const r = c.uh * 0.44;
    const cx = c.uw / 2;
    const cy = c.uh * 0.52;
    var y: usize = 0;
    while (y + big <= c.h) : (y += big) {
        const at = (@as(f32, @floatFromInt(y)) + @as(f32, @floatFromInt(big)) / 2) / c.sy;
        const up = (cy + r - at) / (2 * r);
        const down = at / c.uh;
        const shown = if (o.scan) |s| near(down, s, 0.05) else 0;
        const gleam = if (o.gleam) |s| near(down, s, 0.07) else 0;
        const h = heat(o, up) * (1 - shown);
        const ly = (cy - at) / r;
        // three waves, none a multiple of another, so it never repeats
        const s = @sin(ly * 12.8 + o.t * 7.1) + 0.6 * @sin(ly * 28.7 + o.t * 11.3 + 1) + 0.45 * @sin(ly * 80 + o.t * 17 + 2);
        // and a jolt of its own for every few lines, or the shape would still show through
        const torn = scatter(@intFromFloat(@max(0, @floor((ly + 2) * 9)))) * 0.55 * h * h;
        const push = s * h * (0.15 + 0.26 * h) * (0.45 + 0.55 * o.wild) + torn;
        const lift = @sin(ly * 20 + o.t * 9) * h * 0.08;
        const dense = 1 - 0.74 * h;
        const row = y / big;

        if (o.scan != null or o.gleam != null) ray(c, y, big, @max(if (o.scan) |v| near(down, v, 0.02) else 0, if (o.gleam) |v| near(down, v, 0.02) else 0) * o.lit);
        var cuts: [outline.len]f32 = undefined;
        const n = crossings(ly + lift, &cuts);
        var k: usize = 0;
        while (k + 1 < n) : (k += 2) {
            const from = c.sx * (cx + (cuts[k] + push) * r) / @as(f32, @floatFromInt(big));
            const to = c.sx * (cx + (cuts[k + 1] + push) * r) / @as(f32, @floatFromInt(big));
            const last: f32 = @floatFromInt(c.w / big);
            const a: usize = @intFromFloat(std.math.clamp(@round(from), 0, last));
            const b: usize = @intFromFloat(std.math.clamp(@round(to), 0, last));
            for (a..@max(a, b)) |x| {
                const grain: f32 = @floatCast((kitty.bayer[row & 3][x & 3] + 0.5) / 16);
                if (grain > dense) continue;
                const tone: usize = if (h < 0.02) 0 else @intFromFloat(std.math.clamp(@round(h * 4.6 + (grain - 0.5) * 0.9), 0, 5));
                const v = light.mix(inks[tone], white, @max(gleam, shown * 0.75)) * splat(o.lit);
                dot(c, x * big, y, big, v);
            }
        }
    }
}

/// A big pixel, darker at its lower edge: the gap between two lines of the tube.
fn dot(c: Canvas, x: usize, y: usize, big: usize, v: V) void {
    for (0..big) |dy| for (c.row(y + dy)[x..][0..big]) |*p| {
        p.* = if (dy > 0) v * splat(0.58) else v;
    };
}

fn ray(c: Canvas, y: usize, big: usize, strong: f32) void {
    if (strong < 0.02) return;
    var x: usize = 0;
    while (x + big <= c.w) : (x += big) {
        const off = @abs(c.ux(x) / c.uw - 0.5) * 2;
        dot(c, x, y, big, inks[1] * splat(strong * 0.5 * (1 - off * off)));
    }
}

/// From -1 to 1, the same for the same line.
fn scatter(line: u32) f32 {
    return @as(f32, @floatFromInt((line *% 0x9E37_79B1) >> 16 & 0x3ff)) / 511.5 - 1;
}

fn near(a: f32, b: f32, wide: f32) f32 {
    const d = (a - b) / wide;
    return @exp(-d * d);
}

/// Where a line at this height meets the outline, from left to right.
fn crossings(y: f32, out: *[outline.len]f32) usize {
    var n: usize = 0;
    var b = outline[outline.len - 1];
    for (outline) |a| {
        if ((a[1] > y) != (b[1] > y)) {
            out[n] = (b[0] - a[0]) * (y - a[1]) / (b[1] - a[1]) + a[0];
            n += 1;
        }
        b = a;
    }
    std.mem.sort(f32, out[0..n], {}, std.sort.asc(f32));
    return n;
}

const testing = std.testing;

test "heat climbs from the feet, and so does the cold after it" {
    try testing.expectEqual(0, heat(.{}, 0.5));
    try testing.expect(heat(.{ .melt = 0.5 }, 0.1) > 0.9 and heat(.{ .melt = 0.5 }, 0.9) == 0);
    try testing.expectEqual(1, heat(.{ .melt = 1 }, 1));
    try testing.expect(heat(.{ .melt = 1, .cool = 0.5 }, 0.1) < 0.1 and heat(.{ .melt = 1, .cool = 0.5 }, 0.9) == 1);
    for (0..11) |i| try testing.expectEqual(0, heat(.{ .melt = 1, .cool = 1 }, @as(f32, @floatFromInt(i)) / 10));
}

test "cold it is a mark like its mirror image, hot it is not" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]?kitty.Cell{ null, .{ .w = 14, .h = 32 } }) |cell| for ([_]f32{ 0, 1 }) |melt| {
        const c: Canvas = try .init(arena.allocator(), 80, 15, cell, true);
        paint(c, .{ .melt = melt, .t = 1.3 });
        var lit: usize = 0;
        var odd: usize = 0;
        for (0..c.h) |y| for (0..c.w / 2) |x| {
            const a = c.row(y)[x][2] > 0;
            const b = c.row(y)[c.w - 1 - x][2] > 0;
            lit += @as(usize, @intFromBool(a)) + @intFromBool(b);
            odd += @intFromBool(a != b);
        };
        try testing.expect(lit > c.px.len / 60);
        try testing.expect(if (melt == 0) odd * 12 < lit else odd * 3 > lit);
    };
}
