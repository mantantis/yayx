// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! How the pictures in art/ are laid out. `tools/pack.zig` reads them like this
//! while yayx is built, `sprites.zig` finds them again in the packed data.

pub const Pack = enum {
    pixels,
    icons,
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
            .icons => .{ .color = .{ .w = 32, .h = 32, .n = 1 } },
            .no_signal => .{ .light = .{ .w = 160, .h = 24, .n = 1 } },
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
};
