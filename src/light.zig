// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! A canvas for light. Whatever is drawn adds up, as on film, and only then
//! becomes a picture: real pixels in Kitty, quarter blocks everywhere else.
//! Black stays transparent, so the picture has no edges.
//!
//! One unit is the width of a cell. A cell is `tall` units high, whatever the
//! number of pixels behind it, so that both kinds of picture show the same.

const std = @import("std");
const Allocator = std.mem.Allocator;
const text = @import("text.zig");
const kitty = @import("kitty.zig");
const Error = text.Error;
const Rgb = text.Rgb;

/// Red, green and blue; the fourth is unused.
pub const V = @Vector(4, f32);

pub fn hue(c: Rgb) V {
    return V{ @floatFromInt(c.r), @floatFromInt(c.g), @floatFromInt(c.b), 0 } / splat(255);
}

pub fn splat(v: f32) V {
    return @splat(v);
}

pub fn mix(a: V, b: V, t: f32) V {
    return a + (b - a) * splat(std.math.clamp(t, 0, 1));
}

pub fn smooth(a: f32, b: f32, v: f32) f32 {
    const t = std.math.clamp((v - a) / (b - a), 0, 1);
    return t * t * (3 - 2 * t);
}

fn f(v: anytype) f32 {
    return @floatFromInt(v);
}

pub const P = [2]f32;

pub const Canvas = struct {
    a: Allocator,
    cols: usize,
    rows: usize,
    /// Pixels, and how many of them a unit has.
    w: usize,
    h: usize,
    sx: f32,
    sy: f32,
    /// The size of the whole in units.
    uw: f32,
    uh: f32,
    px: []V,
    /// Made of dots: a line is one of them wide and never dimmer for being thin.
    dots: bool = false,
    /// A color stays what it is, however bright.
    pure: bool = false,

    /// Height of one cell in units (where one column is one unit).
    pub fn aspect(cell: ?kitty.Cell) f32 {
        return if (cell) |c| std.math.clamp(f(c.h) / f(@max(1, c.w)), 1.4, 3) else 2.1;
    }

    pub fn init(a: Allocator, cols: usize, rows: usize, cell: ?kitty.Cell, sharp: bool) Error!Canvas {
        // less than the screen has is plenty for light, Kitty smooths it
        const fine: usize = if (cell) |c| std.math.clamp(c.w, 2, @as(usize, if (sharp) 8 else 6)) else 2;
        const w = cols * fine;
        const h = if (cell) |c| @max(rows * 2, rows * c.h * fine / @max(1, c.w)) else rows * 2;
        const tall = aspect(cell);
        const px = try a.alloc(V, w * h);
        @memset(px, splat(0));
        const uw = f(cols);
        const uh = f(rows) * tall;
        return .{ .a = a, .cols = cols, .rows = rows, .w = w, .h = h, .sx = f(w) / uw, .sy = f(h) / uh, .uw = uw, .uh = uh, .px = px, .dots = if (cell) |c| std.meta.eql(c, dotted) else false };
    }

    /// Pixels from `lo` to `hi` units, cut to the canvas.
    pub fn span(lo: f32, hi: f32, s: f32, n: usize) [2]usize {
        const from = std.math.clamp(@floor(lo * s), 0, f(n));
        const to = std.math.clamp(@ceil(hi * s), 0, f(n));
        return .{ @intFromFloat(from), @intFromFloat(@max(from, to)) };
    }

    pub fn row(c: Canvas, y: usize) []V {
        return c.px[y * c.w ..][0..c.w];
    }

    /// Where the middle of a row lies.
    pub fn uy(c: Canvas, y: usize) f32 {
        return (f(y) + 0.5) / c.sy;
    }

    pub fn ux(c: Canvas, x: usize) f32 {
        return (f(x) + 0.5) / c.sx;
    }

    /// A soft spot, `rx` and `ry` to its very edge.
    pub fn glow(c: Canvas, cx: f32, cy: f32, rx: f32, ry: f32, col: V) void {
        // never smaller than what the canvas can show
        const wx = @max(rx, 0.75 / c.sx);
        const wy = @max(ry, 0.75 / c.sy);
        const xs = span(cx - wx, cx + wx, c.sx, c.w);
        const ys = span(cy - wy, cy + wy, c.sy, c.h);
        for (ys[0]..ys[1]) |y| {
            const dy = (c.uy(y) - cy) / wy;
            const line = c.row(y);
            for (xs[0]..xs[1]) |x| {
                const dx = (c.ux(x) - cx) / wx;
                const d = 1 - dx * dx - dy * dy;
                if (d > 0) line[x] += col * splat(d * d);
            }
        }
    }

    /// A line of light with a soft edge. Its color may change on the way.
    pub fn beam(c: Canvas, from: P, to: P, wide: f32, a: V, b: V) void {
        c.draw(from, to, wide, a, b, false);
    }

    /// One piece of a longer line: where two of them meet it is no brighter than elsewhere.
    pub fn link(c: Canvas, from: P, to: P, wide: f32, a: V, b: V) void {
        c.draw(from, to, wide, a, b, true);
    }

    fn draw(c: Canvas, from: P, to: P, wide: f32, a: V, b: V, comptime linked: bool) void {
        const r = @max(wide, 0.6 / @min(c.sx, c.sy));
        const thin = splat(if (c.dots) 1 else @min(1, wide / r)); // thinner than a pixel is dimmer than one
        const xs = span(@min(from[0], to[0]) - r, @max(from[0], to[0]) + r, c.sx, c.w);
        const ys = span(@min(from[1], to[1]) - r, @max(from[1], to[1]) + r, c.sy, c.h);
        const dx = to[0] - from[0];
        const dy = to[1] - from[1];
        const len = @max(1e-6, dx * dx + dy * dy);
        for (ys[0]..ys[1]) |y| {
            const line = c.row(y);
            for (xs[0]..xs[1]) |x| {
                const px_ = c.ux(x) - from[0];
                const py = c.uy(y) - from[1];
                const t = std.math.clamp((px_ * dx + py * dy) / len, 0, 1);
                const ex = px_ - dx * t;
                const ey = py - dy * t;
                const d = 1 - (ex * ex + ey * ey) / (r * r);
                if (d <= 0) continue;
                const v = mix(a, b, t) * splat(d * d) * thin;
                line[x] = if (linked) @max(line[x], v) else line[x] + v;
            }
        }
    }

    /// Something that stands in the light: covers what is behind it.
    pub fn box(c: Canvas, x0: f32, y0: f32, x1: f32, y1: f32, col: V) void {
        const xs = span(x0 + 0.5 / c.sx, x1 - 0.5 / c.sx, c.sx, c.w);
        const ys = span(y0 + 0.5 / c.sy, y1 - 0.5 / c.sy, c.sy, c.h);
        for (ys[0]..ys[1]) |y| @memset(c.row(y)[xs[0]..@max(xs[0], xs[1])], col);
    }

    /// The same with corners of its own. Shades from its top to its bottom.
    pub fn shape(c: Canvas, points: []const P, top: V, bottom: V) void {
        var lo: P = points[0];
        var hi: P = points[0];
        for (points) |p| for (0..2) |k| {
            lo[k] = @min(lo[k], p[k]);
            hi[k] = @max(hi[k], p[k]);
        };
        const xs = span(lo[0], hi[0], c.sx, c.w);
        const ys = span(lo[1], hi[1], c.sy, c.h);
        for (ys[0]..ys[1]) |y| {
            const col = mix(top, bottom, (c.uy(y) - lo[1]) / @max(1e-3, hi[1] - lo[1]));
            const line = c.row(y);
            for (xs[0]..xs[1]) |x| {
                var hit: f32 = 0;
                for ([4]P{ .{ 0.25, 0.25 }, .{ 0.75, 0.25 }, .{ 0.25, 0.75 }, .{ 0.75, 0.75 } }) |o| {
                    if (inside(points, (f(x) + o[0]) / c.sx, (f(y) + o[1]) / c.sy)) hit += 0.25;
                }
                if (hit > 0) line[x] = mix(line[x], col, hit);
            }
        }
    }

    fn inside(points: []const P, x: f32, y: f32) bool {
        var in = false;
        var b = points[points.len - 1];
        for (points) |a| {
            if ((a[1] > y) != (b[1] > y) and x < (b[0] - a[0]) * (y - a[1]) / (b[1] - a[1]) + a[0]) in = !in;
            b = a;
        }
        return in;
    }

    /// What stands above `y0` shows once more in the wet ground below it.
    pub fn wet(c: Canvas, y0: f32, strong: f32, t: f32) void {
        const from: usize = @intFromFloat(std.math.clamp(y0 * c.sy, 0, f(c.h)));
        for (from..c.h) |y| {
            const down = (c.uy(y) - y0);
            const above = y0 - down * 1.25;
            if (above <= 0) break;
            const src = c.row(@intFromFloat(above * c.sy));
            const shift: i64 = text.int(@sin(down * 2.1 + t * 1.1) * down * 0.16 * c.sx);
            const v = splat(strong * @exp(-down * 0.17));
            for (c.row(y), 0..) |*p, x| {
                const at: usize = @intCast(std.math.clamp(@as(i64, @intCast(x)) + shift, 0, @as(i64, @intCast(c.w - 1))));
                p.* += src[at] * v;
            }
        }
    }

    // -- the picture --------------------------------------------------------

    /// What the film shows of so much light. Very bright red turns hot, not just red.
    fn develop(c: Canvas, v: V) [3]f32 {
        const peak = @max(v[0], v[1], v[2]);
        const spill = if (c.pure) 0 else @max(0, peak - 1.1) * 0.22;
        const e = splat(1) - @exp(-(v + splat(spill)) * splat(1.5));
        return .{ @max(0, e[0]), @max(0, e[1]), @max(0, e[2]) };
    }

    /// Four bytes per pixel. How bright a pixel is becomes how solid it is.
    pub fn rgba(c: Canvas) Error![]u8 {
        const out = try c.a.alloc(u8, c.px.len * 4);
        for (c.px, 0..) |v, i| {
            const o = out[i * 4 ..][0..4];
            if (@max(v[0], v[1], v[2]) <= 0) { // most of a picture is night
                o.* = @splat(0);
                continue;
            }
            const e = c.develop(v);
            const peak = @max(e[0], e[1], e[2]);
            // a hair of noise, or dark gradients would show their steps
            const grain = kitty.bayer[i / c.w & 3][i % c.w & 3] / 16;
            const solid: u8 = @intFromFloat(@min(255, peak * 252 + @as(f32, @floatCast(grain))));
            if (solid < 3) {
                o.* = @splat(0);
                continue;
            }
            // few steps are enough for a tint, and they pack far better
            for (o[0..3], e) |*to, ch| to.* = @intFromFloat(@min(255, @round(ch / peak * 31) * 255 / 31));
            o[3] = solid;
        }
        return out;
    }

    const quarters = [16][]const u8{ " ", "▘", "▝", "▀", "▖", "▌", "▞", "▛", "▗", "▚", "▐", "▜", "▄", "▙", "▟", "█" };

    /// Two pixels by two in every cell, which has two colors for them.
    pub fn blocks(c: Canvas) Error![]const []const u8 {
        const out = try c.a.alloc([]const u8, c.rows);
        for (out, 0..) |*line, r| {
            var b: text.Buf = .empty;
            var fg: ?Rgb = null;
            var bg: ?Rgb = null;
            for (0..c.cols) |x| {
                var four: [4][3]f32 = undefined;
                var sum: [4]f32 = undefined;
                for (0..4) |k| {
                    four[k] = c.develop(c.px[(r * 2 + k / 2) * c.w + x * 2 + k % 2]);
                    sum[k] = four[k][0] + four[k][1] + four[k][2];
                }
                const lo = @min(sum[0], sum[1], sum[2], sum[3]);
                const hi = @max(sum[0], sum[1], sum[2], sum[3]);
                var mask: u4 = 0;
                for (sum, 0..) |s, k| if (s > (lo + hi) / 2) {
                    mask |= @as(u4, 1) << @intCast(k);
                };
                if (hi - lo < 0.05) mask = 15;
                const front = blend(four, mask);
                const back = if (mask == 15) null else blend(four, ~mask);
                if (!std.meta.eql(back, bg)) {
                    if (back) |v| try b.print(c.a, "\x1b[48;2;{d};{d};{d}m", .{ v.r, v.g, v.b }) else {
                        try b.appendSlice(c.a, text.reset);
                        fg = null;
                    }
                    bg = back;
                }
                const v = front orelse {
                    try b.append(c.a, ' ');
                    continue;
                };
                if (!std.meta.eql(front, fg)) try b.print(c.a, "{f}", .{v});
                fg = front;
                try b.appendSlice(c.a, quarters[mask]);
            }
            try b.appendSlice(c.a, text.reset);
            line.* = b.items;
        }
        return out;
    }

    /// What a cell of Braille is made of, for a picture of nothing but fine lines.
    pub const dotted: kitty.Cell = .{ .w = 2, .h = 4 };

    /// Two dots by four in every cell, which has one color for them. Needs a canvas of `dotted` cells.
    pub fn braille(c: Canvas) Error![]const []const u8 {
        const out = try c.a.alloc([]const u8, c.rows);
        for (out, 0..) |*line, r| {
            var b: text.Buf = .empty;
            var fg: ?Rgb = null;
            for (0..c.cols) |x| {
                var bits: u8 = 0;
                var best: [3]f32 = @splat(0);
                for (0..4) |dy| for (0..2) |dx| {
                    const py = r * 4 + dy;
                    const e = c.develop(c.px[py * c.w + x * 2 + dx]);
                    const peak = @max(e[0], e[1], e[2]);
                    // soft light becomes fewer dots, a line stays one
                    if (peak < 0.10 + 0.014 * @as(f32, @floatCast(kitty.bayer[py & 3][(x * 2 + dx) & 3]))) continue;
                    bits |= @import("draw.zig").dots[dy][dx];
                    if (peak > @max(best[0], best[1], best[2])) best = e;
                };
                if (bits == 0) {
                    try b.append(c.a, ' ');
                    continue;
                }
                const col: Rgb = .{ .r = @intFromFloat(best[0] * 255), .g = @intFromFloat(best[1] * 255), .b = @intFromFloat(best[2] * 255) };
                if (!std.meta.eql(@as(?Rgb, col), fg)) try b.print(c.a, "{f}", .{col});
                fg = col;
                try text.braille(c.a, &b, bits);
            }
            try b.appendSlice(c.a, text.reset);
            line.* = b.items;
        }
        return out;
    }

    /// The middle of the chosen ones, null when there is nothing to see.
    fn blend(four: [4][3]f32, mask: u4) ?Rgb {
        var sum: V = splat(0);
        for (four, 0..) |v, k| if (mask >> @intCast(k) & 1 == 1) {
            sum += V{ v[0], v[1], v[2], 1 };
        };
        const v = sum / splat(@max(1, sum[3])) * splat(255);
        if (@max(v[0], v[1], v[2]) < 7) return null;
        return .{ .r = @intFromFloat(v[0]), .g = @intFromFloat(v[1]), .b = @intFromFloat(v[2]) };
    }
};
