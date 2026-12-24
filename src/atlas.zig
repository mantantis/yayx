// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! How the pictures in art/ are laid out. `tools/pack.zig` reads them like this
//! while yayx is built, `sprites.zig` finds them again in the packed data.

const std = @import("std");

pub const Pack = enum {
    pixels,
    icons,
    fates,
    needle,
    kanji,
    kanji_big,
    figures,
    greek,
    greek_big,
    symbols,
    symbols_big,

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
            .figures => .{ .letters = .{ .w = 32, .h = 64, .n = 10 } },
            .greek => .{ .words = .{ .h = 32, .list = &greek_words } },
            .greek_big => .{ .words = .{ .h = 64, .list = &title_words } },
            .symbols => .{ .mixed = .{ .w = 64, .h = 70, .n = 15 } },
            .symbols_big => .{ .mixed = .{ .w = 96, .h = 140, .n = 15 } },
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
    /// The same with words of different widths, set like text in lines of 256 pixels.
    words: struct { h: usize, list: []const Word },
    /// Four gray layers next to each other: how much of the main color, paper, cyan and amber.
    mixed: Tiles,
};

/// `cells` of 16 pixels each.
pub const Word = struct { s: []const u8, cells: usize };
pub const line_width = 256;

pub const greek_words = words("ΙΡΙΣ:3 ΜΗΤΙΣ:5 ΠΥΘΙΑ:5 ΕΡΜΗΣ:5 ΘΕΜΙΣ:5 ΦΟΙΝΙΞ:6 ΕΣΤΙΑ:5 ΗΦΑΙΣΤΟΣ:8 ΤΑΛΩΣ:5 ΛΗΘΗ:5 ΧΡΟΝΟΣ:6 " ++
    "ΚΑΣΣΑΝΔΡΑ:9 ΝΕΜΕΣΙΣ:7 ΣΤΥΞ:4 ΑΡΧΗ:4 ΧΡΗΣΜΟΣ:7", 16);
pub const title_words = words("ΚΥΚΛΟΣ:14 ΦΟΙΝΙΞ:13 ΕΣΤΙΑ:10 ΧΑΡΩΝ:12 ΑΡΤΕΜΙΣ:15 ΤΕΛΟΣ:11 Α:3 Β:3 Γ:3 Δ:3 Ε:3 Ζ:3 Η:3 Θ:3 Ι:2 Κ:3 " ++
    "Λ:3 Μ:4 Ν:3 Ξ:3 Ο:3 Π:3 Ρ:3 Σ:3 Τ:3 Υ:3 Φ:4 Χ:3 Ψ:4 Ω:3 Ϛ:3 Ϟ:2 Ϡ:3 \u{2b9}:1 \u{375}:1", 35);

fn words(comptime spec: []const u8, comptime n: usize) [n]Word {
    @setEvalBranchQuota(20_000);
    comptime {
        var out: [n]Word = undefined;
        var it = std.mem.tokenizeScalar(u8, spec, ' ');
        for (&out) |*o| {
            const item = it.next().?;
            const colon = std.mem.indexOfScalar(u8, item, ':').?;
            o.* = .{ .s = item[0..colon], .cells = std.fmt.parseInt(usize, item[colon + 1 ..], 10) catch unreachable };
        }
        return out;
    }
}
