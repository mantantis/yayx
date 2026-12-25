// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! How the pictures in art/ are laid out. `tools/pack.zig` reads them like this
//! while yayx is built, `sprites.zig` finds them again in the packed data.

pub const Pack = enum {
    pixels,
    icons,
    fates,
    needle,
    kanji,
    kanji_big,
    figures,
    no_signal,

    pub fn file(p: Pack) []const u8 {
        return switch (p) {
            .pixels => "pixels.txt",
            inline else => |t| @tagName(t) ++ ".png",
        };
    }

    pub fn shape(p: Pack) Shape {
        return switch (p) {
            .pixels => .text,
            .icons => .{ .color = .{ .w = 32, .h = 32, .n = 9 } },
            .fates => .{ .color = .{ .w = 32, .h = 32, .n = 15 } },
            .needle => .{ .light = .{ .w = 32, .h = 32, .n = 8 } },
            .kanji => .{ .letters = .{ .w = 32, .h = 32, .n = 35 } },
            .kanji_big => .{ .letters = .{ .w = 64, .h = 64, .n = 11 } },
            .no_signal => .{ .light = .{ .w = 160, .h = 24, .n = 1 } },
            .figures => .{ .letters = .{ .w = 32, .h = 64, .n = 10 } },
        };
    }
};

/// `n` pictures of the same size, side by side and row by row.
pub const Tiles = struct { w: usize, h: usize, n: usize };

pub const Shape = union(enum) {
    /// Pixel art as letters.
    text,
    /// Four bytes per pixel.
    color: Tiles,
    /// One byte per pixel: how much light.
    light: Tiles,
    /// White lettering on black, packed as two pixels per byte.
    letters: Tiles,
};
