// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! Capitals as if cut into stone, drawn with light: heavy stems, thin bars, small
//! feet. For the large words of `boss-hp`.

const std = @import("std");
const light = @import("light.zig");
const V = light.V;
const splat = light.splat;

/// From, bend, to. On a grid 10 high, y goes down.
const Stroke = [6]f32;

fn l(x0: f32, y0: f32, x1: f32, y1: f32) Stroke {
    return .{ x0, y0, (x0 + x1) / 2, (y0 + y1) / 2, x1, y1 };
}

const Glyph = struct { w: f32, s: []const Stroke };

fn drawn(ch: u8) Glyph {
    return switch (ch) {
        'A' => .{ .w = 8, .s = &.{ l(4, 0.1, 0.5, 10), l(4, 0.1, 7.5, 10), l(1.8, 6.4, 6.2, 6.4) } },
        'B' => .{ .w = 6.6, .s = &.{ l(1, 0, 1, 10), l(1, 0.1, 3, 0.1), .{ 3, 0.1, 5.4, 0.1, 5.4, 2.4 }, .{ 5.4, 2.4, 5.4, 4.7, 3, 4.7 }, l(3, 4.7, 1, 4.7), .{ 3, 4.7, 6.2, 4.7, 6.2, 7.3 }, .{ 6.2, 7.3, 6.2, 9.9, 3, 9.9 }, l(3, 9.9, 1, 9.9) } },
        'C' => .{ .w = 8, .s = &.{ .{ 7.4, 1.9, 6.4, 0, 4.5, 0 }, .{ 4.5, 0, 0.5, 0, 0.5, 5 }, .{ 0.5, 5, 0.5, 10, 4.6, 10 }, .{ 4.6, 10, 6.6, 10, 7.6, 8 } } },
        'D' => .{ .w = 8, .s = &.{ l(1, 0, 1, 10), l(1, 0.1, 3.2, 0.1), .{ 3.2, 0.1, 7.6, 0.1, 7.6, 5 }, .{ 7.6, 5, 7.6, 9.9, 3.2, 9.9 }, l(3.2, 9.9, 1, 9.9) } },
        'E' => .{ .w = 6, .s = &.{ l(1, 0, 1, 10), l(1, 0.1, 5.4, 0.1), l(1, 4.8, 4.6, 4.8), l(1, 9.9, 5.7, 9.9) } },
        'F' => .{ .w = 5.6, .s = &.{ l(1, 0, 1, 10), l(1, 0.1, 5.4, 0.1), l(1, 4.8, 4.6, 4.8) } },
        'G' => .{ .w = 8.4, .s = &.{ .{ 7.4, 1.9, 6.4, 0, 4.5, 0 }, .{ 4.5, 0, 0.5, 0, 0.5, 5 }, .{ 0.5, 5, 0.5, 10, 4.6, 10 }, .{ 4.6, 10, 6.6, 10, 7.5, 8.9 }, l(7.5, 9.4, 7.5, 5.8), l(5.6, 5.8, 8.2, 5.8) } },
        'H' => .{ .w = 8, .s = &.{ l(1, 0, 1, 10), l(7, 0, 7, 10), l(1, 4.8, 7, 4.8) } },
        'I' => .{ .w = 2, .s = &.{l(1, 0, 1, 10)} },
        'J' => .{ .w = 4, .s = &.{ l(2.8, 0, 2.8, 8.4), .{ 2.8, 8.4, 2.8, 11.4, 0.4, 11.6 } } },
        'K' => .{ .w = 7.4, .s = &.{ l(1, 0, 1, 10), l(6.4, 0, 1, 5.6), l(2.9, 3.9, 7, 10) } },
        'L' => .{ .w = 5.8, .s = &.{ l(1, 0, 1, 10), l(1, 9.9, 5.6, 9.9), l(5.6, 9.9, 5.7, 8.3) } },
        'M' => .{ .w = 9.6, .s = &.{ l(1.2, 0, 0.8, 10), l(1.2, 0.1, 4.8, 8.6), l(4.8, 8.6, 8.4, 0.1), l(8.4, 0, 8.8, 10) } },
        'N' => .{ .w = 8.4, .s = &.{ l(1, 0, 1, 10), l(1, 0.1, 7.4, 9.9), l(7.4, 0, 7.4, 9.9) } },
        'O' => .{ .w = 9, .s = &.{ .{ 4.5, 0, 0.5, 0, 0.5, 5 }, .{ 0.5, 5, 0.5, 10, 4.5, 10 }, .{ 4.5, 10, 8.5, 10, 8.5, 5 }, .{ 8.5, 5, 8.5, 0, 4.5, 0 } } },
        'P' => .{ .w = 6.4, .s = &.{ l(1, 0, 1, 10), l(1, 0.1, 3, 0.1), .{ 3, 0.1, 6, 0.1, 6, 2.8 }, .{ 6, 2.8, 6, 5.5, 3, 5.5 }, l(3, 5.5, 1, 5.5) } },
        'Q' => .{ .w = 9, .s = &.{ .{ 4.5, 0, 0.5, 0, 0.5, 5 }, .{ 0.5, 5, 0.5, 10, 4.5, 10 }, .{ 4.5, 10, 8.5, 10, 8.5, 5 }, .{ 8.5, 5, 8.5, 0, 4.5, 0 }, .{ 4.6, 9.8, 6.4, 11.6, 8.8, 11.6 } } },
        'R' => .{ .w = 7.2, .s = &.{ l(1, 0, 1, 10), l(1, 0.1, 3, 0.1), .{ 3, 0.1, 5.8, 0.1, 5.8, 2.6 }, .{ 5.8, 2.6, 5.8, 5.1, 3, 5.1 }, l(3, 5.1, 1, 5.1), l(3.4, 5.1, 7, 10) } },
        'S' => .{ .w = 6.2, .s = &.{ .{ 5.4, 1.7, 4.7, 0, 3.1, 0 }, .{ 3.1, 0, 0.8, 0, 0.8, 2.3 }, .{ 0.8, 2.3, 0.8, 4, 3.1, 4.9 }, .{ 3.1, 4.9, 5.7, 5.9, 5.7, 7.6 }, .{ 5.7, 7.6, 5.7, 10, 3, 10 }, .{ 3, 10, 1.2, 10, 0.5, 8.1 } } },
        'T' => .{ .w = 7, .s = &.{ l(3.5, 0.1, 3.5, 10), l(0.3, 0.1, 6.7, 0.1), l(0.3, 0.1, 0.2, 1.5), l(6.7, 0.1, 6.8, 1.5) } },
        'U' => .{ .w = 8, .s = &.{ l(1, 0, 1, 6.2), .{ 1, 6.2, 1, 10, 4, 10 }, .{ 4, 10, 7, 10, 7, 6.2 }, l(7, 6.2, 7, 0) } },
        'V' => .{ .w = 8, .s = &.{ l(0.5, 0, 4, 9.9), l(7.5, 0, 4, 9.9) } },
        'W' => .{ .w = 11.4, .s = &.{ l(0.5, 0, 3.2, 9.9), l(5.7, 0.4, 3.2, 9.9), l(5.7, 0.4, 8.2, 9.9), l(10.9, 0, 8.2, 9.9) } },
        'X' => .{ .w = 8, .s = &.{ l(0.8, 0, 7.4, 10), l(7.0, 0, 0.6, 10) } },
        'Y' => .{ .w = 7.6, .s = &.{ l(0.5, 0, 3.8, 5.2), l(7.1, 0, 3.8, 5.2), l(3.8, 5.2, 3.8, 10) } },
        'Z' => .{ .w = 7, .s = &.{ l(0.8, 0.1, 6.4, 0.1), l(6.4, 0.1, 0.6, 9.9), l(0.6, 9.9, 6.6, 9.9) } },
        '0' => .{ .w = 6.6, .s = &.{ .{ 3.3, 0, 0.5, 0, 0.5, 5 }, .{ 0.5, 5, 0.5, 10, 3.3, 10 }, .{ 3.3, 10, 6.1, 10, 6.1, 5 }, .{ 6.1, 5, 6.1, 0, 3.3, 0 } } },
        '1' => .{ .w = 3.6, .s = &.{ l(2, 0.1, 2, 10), l(2, 0.1, 0.4, 1.5) } },
        '2' => .{ .w = 6, .s = &.{ .{ 0.6, 2.4, 0.8, 0, 3, 0 }, .{ 3, 0, 5.4, 0, 5.4, 2.6 }, .{ 5.4, 2.6, 5.4, 5, 0.6, 9.9 }, l(0.6, 9.9, 5.8, 9.9) } },
        '3' => .{ .w = 6, .s = &.{ .{ 0.8, 1.6, 1.4, 0, 3, 0 }, .{ 3, 0, 5.2, 0, 5.2, 2.3 }, .{ 5.2, 2.3, 5.2, 4.7, 2.4, 4.7 }, .{ 2.4, 4.7, 5.6, 4.7, 5.6, 7.3 }, .{ 5.6, 7.3, 5.6, 10, 2.8, 10 }, .{ 2.8, 10, 1.1, 10, 0.5, 8.4 } } },
        '4' => .{ .w = 6.4, .s = &.{ l(4.6, 0.1, 4.6, 10), l(4.6, 0.1, 0.4, 7), l(0.4, 7, 6.2, 7) } },
        '5' => .{ .w = 6, .s = &.{ l(1.4, 0.1, 5.2, 0.1), l(1.4, 0.1, 1.1, 4.4), .{ 1.1, 4.4, 5.6, 3.4, 5.6, 6.9 }, .{ 5.6, 6.9, 5.6, 10, 2.7, 10 }, .{ 2.7, 10, 1.1, 10, 0.5, 8.5 } } },
        '6' => .{ .w = 6.2, .s = &.{ .{ 5, 0.2, 0.6, 1.2, 0.6, 6.4 }, .{ 0.6, 6.4, 0.6, 10, 3.2, 10 }, .{ 3.2, 10, 5.7, 10, 5.7, 7 }, .{ 5.7, 7, 5.7, 4.2, 3.3, 4.2 }, .{ 3.3, 4.2, 1.2, 4.2, 0.7, 6.4 } } },
        '7' => .{ .w = 6, .s = &.{ l(0.6, 0.1, 5.6, 0.1), l(5.6, 0.1, 2, 9.9) } },
        '8' => .{ .w = 6.2, .s = &.{ .{ 3.1, 0, 0.9, 0, 0.9, 2.3 }, .{ 0.9, 2.3, 0.9, 4.6, 3.1, 4.6 }, .{ 3.1, 4.6, 5.3, 4.6, 5.3, 2.3 }, .{ 5.3, 2.3, 5.3, 0, 3.1, 0 }, .{ 3.1, 4.6, 0.5, 4.6, 0.5, 7.3 }, .{ 0.5, 7.3, 0.5, 10, 3.1, 10 }, .{ 3.1, 10, 5.7, 10, 5.7, 7.3 }, .{ 5.7, 7.3, 5.7, 4.6, 3.1, 4.6 } } },
        '9' => .{ .w = 6.2, .s = &.{ .{ 1.2, 9.8, 5.6, 8.8, 5.6, 3.6 }, .{ 5.6, 3.6, 5.6, 0, 3, 0 }, .{ 3, 0, 0.5, 0, 0.5, 3 }, .{ 0.5, 3, 0.5, 5.8, 2.9, 5.8 }, .{ 2.9, 5.8, 5, 5.8, 5.5, 3.6 } } },
        '.' => .{ .w = 2, .s = &.{l(1, 9.7, 1, 9.9)} },
        '-' => .{ .w = 4, .s = &.{l(0.6, 5.4, 3.4, 5.4)} },
        else => .{ .w = 3.6, .s = &.{} },
    };
}

const table = blk: {
    @setEvalBranchQuota(20_000);
    var out: [128]Glyph = undefined;
    for (&out, 0..) |*g, ch| g.* = drawn(ch);
    break :blk out;
};

fn glyph(ch: u8) Glyph {
    return table[if (ch < table.len) ch else ' '];
}

/// Whether every character of it can be written.
pub fn knows(word: []const u8) bool {
    for (word) |ch| if (glyph(ch).s.len == 0 and ch != ' ') return false;
    return true;
}

/// In steps of the grid.
pub fn width(word: []const u8, gap: f32) f32 {
    var out: f32 = -gap;
    for (word) |ch| out += glyph(ch).w + gap;
    return @max(0, out);
}

pub const Style = struct {
    /// Left edge, and the top of the letters.
    x: f32,
    y: f32,
    /// Units per step of the grid.
    size: f32,
    gap: f32 = 2.4,
    col: V,
    /// The light around the letters.
    halo: f32 = 0.2,
};

/// `last` colors the last letter, for the X of the name.
pub fn write(c: light.Canvas, word: []const u8, o: Style, last: ?V) void {
    var x = o.x;
    for (word, 0..) |ch, nr| {
        const g = glyph(ch);
        defer x += (g.w + o.gap) * o.size;
        const col = if (last != null and nr + 1 == word.len) last.? else o.col;
        for (g.s) |s| {
            const bent = @abs(s[2] - (s[0] + s[4]) / 2) + @abs(s[3] - (s[1] + s[5]) / 2) > 0.01;
            const n: usize = if (bent) 9 else 1;
            var before: light.P = .{ x + s[0] * o.size, o.y + s[1] * o.size };
            for (1..n + 1) |i| {
                const t = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(n));
                const u = 1 - t;
                const p: light.P = .{
                    x + (u * u * s[0] + 2 * u * t * s[2] + t * t * s[4]) * o.size,
                    o.y + (u * u * s[1] + 2 * u * t * s[3] + t * t * s[5]) * o.size,
                };
                const dx = p[0] - before[0];
                const dy = p[1] - before[1];
                const steep = @abs(dy) / @max(1e-4, std.math.hypot(dx, dy));
                // a pen held at an angle: strokes that fall to the right are the heavy ones
                const heavy = if (!bent and dx * dy < -0.01) 0.62 else @as(f32, 1);
                const thick = o.size * (0.26 + 0.50 * steep * heavy);
                c.link(before, p, thick, col, col);
                if (o.halo > 0) c.link(before, p, thick + 3.4 * o.size, col * splat(o.halo), col * splat(o.halo));
                before = p;
            }
            if (!bent and @abs(s[5] - s[1]) > 2) for ([_][2]f32{ .{ s[0], s[1] }, .{ s[4], s[5] } }) |end| {
                if (end[1] != 0 and end[1] != 10) continue;
                const y = o.y + end[1] * o.size;
                c.link(.{ x + (end[0] - 1.05) * o.size, y }, .{ x + (end[0] + 1.05) * o.size, y }, 0.26 * o.size, col, col);
            };
        }
    }
}

test "every letter stays on its grid" {
    for ("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-") |ch| {
        const g = glyph(ch);
        try std.testing.expect(g.s.len > 0);
        for (g.s) |s| for (0..3) |k| {
            try std.testing.expect(s[k * 2] >= 0 and s[k * 2] <= g.w);
            try std.testing.expect(s[k * 2 + 1] >= 0 and s[k * 2 + 1] <= 12);
        };
    }
    try std.testing.expect(knows("YOU DIED") and !knows("linux"));
}
