// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! Small pictures for the classic themes through the Kitty graphics protocol:
//! pixel art, icons and rendered lettering, all of it from art/.
//!
//! A picture is colored and sent when it first appears, right before its
//! placeholder, so a run transmits only what it shows.

const std = @import("std");
const Allocator = std.mem.Allocator;
const flate = std.compress.flate;
const text = @import("text.zig");
const theme = @import("theme.zig");
const lines = @import("lines.zig");
const atlas = @import("atlas.zig");
const Pack = atlas.Pack;
const Word = atlas.Word;
const greek_words = atlas.greek_words;
const title_words = atlas.title_words;
const Buf = text.Buf;
const Rgb = text.Rgb;
const Error = text.Error;
const rgb = theme.rgb;

pub const Grid = enum(u8) {
    yak_wide,
    yak_mid,
    yak_closed,
    yak_super,
    segfault_a,
    segfault_b,
    race_a,
    race_b,
    leak_a,
    leak_b,
    deadlock_a,
    deadlock_b,
    coffee,
    floppy,
    star,
    muzzle,
    bolt_a,
    bolt_b,
    target,
    boom,
    blade_a,
    blade_b,
    crystal,
    sliced,
    skull_a,
    skull_b,
    hit_a,
    hit_b,
    crown,
    chip_a,
    chip_b,
    core,
};
pub const Icon = enum(u8) { hex_a, hex_b, sync_ok, eye_a, eye_b, eye_open, tail_a, tail_b, spark };
pub const Fate = enum(u8) { idle, wait_a, wait_b, ok, ng };
pub const Needle = enum(u8) { tail_a, tail_b, spark };

/// What gets in the way of the yak in `arcade`.
pub const Bug = enum(u2) { segfault, race, leak, deadlock };

pub const Sprite = union(enum) {
    /// Pixel art of 16x16 pixels.
    grid: Grid,
    bug: struct { who: Bug, b: bool },
    /// The same bug on its back.
    beaten: struct { who: Bug, b: bool, hot: bool },
    icon: Icon,
    fate: struct { who: u8, state: Fate },
    needle: Needle,
    /// Kanji, dark on a colored panel or bright.
    ink: u8,
    lit: u8,
    title_kanji: u8,
    title_digit: u8,
    greek: u8,
    title_greek: u8,
    symbol: struct { large: bool, name: u8 },

    const count = 368;

    /// Tells pictures apart in Kitty, the same in every run.
    fn number(s: Sprite) usize {
        return switch (s) {
            .grid => |g| @backingInt(g),
            .bug => |g| 32 + @as(usize, @backingInt(g.who)) * 2 + @intFromBool(g.b),
            .beaten => |g| 352 + @as(usize, @backingInt(g.who)) * 4 + @as(usize, @intFromBool(g.hot)) * 2 + @intFromBool(g.b),
            .icon => |i| 48 + @as(usize, @backingInt(i)),
            .fate => |f| 64 + @as(usize, f.who) * 5 + @backingInt(f.state),
            .needle => |n| 80 + @as(usize, @backingInt(n)),
            .ink => |i| 96 + @as(usize, i),
            .lit => |i| 160 + @as(usize, i),
            .title_kanji => |i| 224 + @as(usize, i),
            .title_digit => |i| 240 + @as(usize, i),
            .greek => |i| 256 + @as(usize, i),
            .title_greek => |i| 272 + @as(usize, i),
            .symbol => |y| 320 + @as(usize, @intFromBool(y.large)) * 16 + y.name,
        };
    }

    const Size = struct { w: usize, h: usize, cols: usize, rows: usize };

    fn size(s: Sprite) Size {
        return switch (s) {
            .grid, .bug, .beaten => .{ .w = 16, .h = 16, .cols = 2, .rows = 1 },
            .icon, .fate, .needle, .ink, .lit => .{ .w = 32, .h = 32, .cols = 2, .rows = 1 },
            .title_kanji => .{ .w = 64, .h = 64, .cols = 4, .rows = 2 },
            .title_digit => .{ .w = 32, .h = 64, .cols = 2, .rows = 2 },
            .greek => |i| .{ .w = greek_words[i].cells * 16, .h = 32, .cols = greek_words[i].cells, .rows = 1 },
            .title_greek => |i| .{ .w = title_words[i].cells * 16, .h = 64, .cols = title_words[i].cells, .rows = 2 },
            .symbol => |y| if (y.large) .{ .w = 96, .h = 140, .cols = 3, .rows = 2 } else .{ .w = 64, .h = 70, .cols = 2, .rows = 1 },
        };
    }

    /// A character of the small kanji set.
    pub fn smallKanji(cp: u21) ?u8 {
        return at("同期更新受信導入実行進検証清掃警告異常構築確認審可否次回予計画起動封印", cp);
    }

    pub fn titleKanji(cp: u21) ?u8 {
        return at("第話更新導入除去探索終", cp);
    }

    fn at(set: []const u8, cp: u21) ?u8 {
        var i: usize = 0;
        var k: u8 = 0;
        while (i < set.len) : (k += 1) {
            const g = text.next(set[i..]);
            if (g.cp == cp) return k;
            i += g.len;
        }
        return null;
    }

    pub fn greekWord(s: []const u8) ?u8 {
        return find(&greek_words, s);
    }

    pub fn titleGreek(s: []const u8) ?u8 {
        return find(&title_words, s);
    }

    fn find(list: []const Word, s: []const u8) ?u8 {
        for (list, 0..) |w, i| if (std.mem.eql(u8, w.s, s)) return @intCast(i);
        return null;
    }
};

/// Packed by `tools/pack.zig`: the size, then zlib. Unpacked on first use.
fn packed_(p: Pack) []const u8 {
    return switch (p) {
        inline else => |t| @embedFile(@tagName(t)),
    };
}

const id_base: u32 = 0x796100;
const placeholder = "\u{10eeee}";
/// Row and column marks 0..15 of the placeholder encoding.
const marks = [16][]const u8{
    "\u{305}", "\u{30d}", "\u{30e}", "\u{310}", "\u{312}", "\u{33d}", "\u{33e}", "\u{33f}",
    "\u{346}", "\u{34a}", "\u{34b}", "\u{34c}", "\u{350}", "\u{351}", "\u{352}", "\u{357}",
};

pub const Sheet = struct {
    gpa: Allocator,
    p: theme.Palette,
    sent: std.StaticBitSet(Sprite.count) = .empty,
    packs: std.EnumArray(Pack, ?[]const u8) = .initFill(null),
    compress: *flate.Compress,
    window: []u8,

    pub fn init(gpa: Allocator, p: theme.Palette) Error!Sheet {
        const compress = try gpa.create(flate.Compress);
        errdefer gpa.destroy(compress);
        return .{ .gpa = gpa, .p = p, .compress = compress, .window = try gpa.alloc(u8, flate.max_window_len) };
    }

    pub fn deinit(s: *Sheet) void {
        for (s.packs.values) |v| if (v) |d| s.gpa.free(d);
        s.gpa.destroy(s.compress);
        s.gpa.free(s.window);
    }

    /// One string per row of the picture; all rows start in the same column.
    pub fn block(s: *Sheet, a: Allocator, sprite: Sprite) Error![]const []const u8 {
        const z = sprite.size();
        const nr = sprite.number();
        const id = id_base + 1 + @as(u32, @intCast(nr));
        const out = try a.alloc([]const u8, z.rows);
        for (out, 0..) |*line, r| {
            var b: Buf = .empty;
            if (r == 0 and !s.sent.isSet(nr)) {
                try s.send(a, &b, sprite, id);
                s.sent.set(nr);
            }
            try b.print(a, "{f}", .{rgb(@intCast(id >> 16), @intCast(id >> 8 & 255), @intCast(id & 255))});
            for (0..z.cols) |c| try b.print(a, placeholder ++ "{s}{s}", .{ marks[r], marks[c] });
            try b.appendSlice(a, "\x1b[39m");
            line.* = b.items;
        }
        return out;
    }

    /// A picture of a single row.
    pub fn cell(s: *Sheet, a: Allocator, sprite: Sprite) Error![]const u8 {
        return (try s.block(a, sprite))[0];
    }

    fn send(s: *Sheet, a: Allocator, out: *Buf, sprite: Sprite, id: u32) Error!void {
        const z = sprite.size();
        const px = try a.alloc([4]u8, z.w * z.h);
        try s.paint(a, sprite, px);
        var body: std.Io.Writer.Allocating = try .initCapacity(a, 4096);
        s.deflate(&body.writer, std.mem.sliceAsBytes(px)) catch return error.OutOfMemory;
        const enc = std.base64.standard.Encoder;
        const data = enc.encode(try a.alloc(u8, enc.calcSize(body.written().len)), body.written());
        var i: usize = 0;
        while (i < data.len) : (i += 4096) {
            const more: u1 = if (i + 4096 < data.len) 1 else 0;
            if (i == 0) {
                try out.print(a, "\x1b_Ga=T,f=32,o=z,s={d},v={d},i={d},U=1,c={d},r={d},q=2,m={d};", .{ z.w, z.h, id, z.cols, z.rows, more });
            } else try out.print(a, "\x1b_Gm={d},q=2;", .{more});
            try out.print(a, "{s}\x1b\\", .{data[i..@min(data.len, i + 4096)]});
        }
    }

    fn deflate(s: *Sheet, w: *std.Io.Writer, bytes: []const u8) std.Io.Writer.Error!void {
        s.compress.* = try .init(w, s.window, .zlib, .level_6);
        try s.compress.writer.writeAll(bytes);
        try s.compress.finish();
    }

    fn unpack(s: *Sheet, p: Pack) Error![]const u8 {
        if (s.packs.get(p)) |d| return d;
        const data = packed_(p);
        const out = try s.gpa.alloc(u8, std.mem.readInt(u32, data[0..4], .little));
        errdefer s.gpa.free(out);
        var in: std.Io.Reader = .fixed(data[4..]);
        var d: flate.Decompress = .init(&in, .zlib, s.window);
        d.reader.readSliceAll(out) catch return error.OutOfMemory;
        s.packs.set(p, out);
        return out;
    }

    // -- coloring ------------------------------------------------------------

    fn paint(s: *Sheet, a: Allocator, sprite: Sprite, px: [][4]u8) Error!void {
        const n = px.len;
        switch (sprite) {
            .grid => |g| try s.pixelArt(g, null, px),
            .bug => |g| try s.pixelArt(steps(g.who, g.b), null, px),
            .beaten => |g| {
                try s.pixelArt(steps(g.who, g.b), g.hot, px);
                for (0..8) |y| for (0..16) |x| std.mem.swap([4]u8, &px[y * 16 + x], &px[(15 - y) * 16 + x]);
            },
            .icon => |i| copy(try s.unpack(.icons), @backingInt(i), px),
            .fate => |f| copy(try s.unpack(.fates), @as(usize, f.who) * 5 + @backingInt(f.state), px),
            .needle => |k| try s.lightNeedle(a, k, px),
            .ink => |i| letters(try s.unpack(.kanji), n * i, rgb(14, 8, 4), px),
            .lit => |i| letters(try s.unpack(.kanji), n * i, theme.paper, px),
            .title_kanji => |i| letters(try s.unpack(.kanji_big), n * i, theme.paper, px),
            .title_digit => |i| letters(try s.unpack(.figures), n * i, theme.paper, px),
            .greek => |i| letters(try s.unpack(.greek), before(&greek_words, i) * 16 * 32, theme.paper, px),
            .title_greek => |i| letters(try s.unpack(.greek_big), before(&title_words, i) * 16 * 64, theme.paper, px),
            .symbol => |y| try s.pantheon(y.large, y.name, px),
        }
    }

    fn before(list: []const Word, i: usize) usize {
        var n: usize = 0;
        for (list[0..i]) |w| n += w.cells;
        return n;
    }

    fn copy(data: []const u8, i: usize, px: [][4]u8) void {
        const bytes = std.mem.sliceAsBytes(px);
        @memcpy(bytes, data[i * bytes.len ..][0..bytes.len]);
    }

    /// Two pixels per byte, 16 steps of coverage.
    fn letters(data: []const u8, from: usize, c: Rgb, px: [][4]u8) void {
        for (px, from..) |*o, i| {
            const v = data[i / 2] >> @intCast(i % 2 * 4) & 15;
            o.* = .{ c.r, c.g, c.b, v * 17 };
        }
    }

    /// The two steps of a bug follow each other in `Grid`.
    fn steps(who: Bug, b: bool) Grid {
        return @fromBackingInt(@backingInt(Grid.segfault_a) + @as(u8, @backingInt(who)) * 2 + @intFromBool(b));
    }

    fn pixelArt(s: *Sheet, g: Grid, beaten: ?bool, px: [][4]u8) Error!void {
        const data = (try s.unpack(.pixels))[@as(usize, @backingInt(g)) * 256 ..][0..256];
        for (px, data) |*o, ch| o.* = if (ch == '.') @splat(0) else s.ink(g, beaten, ch);
    }

    fn ink(s: *const Sheet, g: Grid, beaten: ?bool, ch: u8) [4]u8 {
        const p = s.p;
        const c: Rgb, const alpha: u8 = switch (g) {
            .yak_wide, .yak_mid, .yak_closed, .yak_super => switch (ch) {
                'Y' => .{ rgb(206, 132, 60), 255 },
                'H' => .{ rgb(255, 198, 118), 255 },
                'D' => .{ rgb(126, 72, 32), 255 },
                'W' => .{ rgb(240, 244, 248), 255 },
                'E' => .{ rgb(16, 16, 28), 255 },
                'P' => .{ rgb(255, 214, 184), 255 },
                'R' => .{ rgb(150, 24, 52), 255 },
                'K' => .{ rgb(70, 48, 40), 255 },
                'A' => .{ rgb(34, 238, 255), 195 },
                else => .{ .black, 0 },
            },
            .segfault_a, .segfault_b, .race_a, .race_b, .leak_a, .leak_b, .deadlock_a, .deadlock_b => blk: {
                const body, const shine = if (beaten) |hot|
                    if (hot) .{ rgb(255, 0, 135), rgb(255, 150, 205) } else .{ rgb(87, 150, 158), rgb(158, 204, 210) }
                else
                    bugs[(@backingInt(g) - @backingInt(Grid.segfault_a)) / 2];
                break :blk switch (ch) {
                    'B' => .{ body, 255 },
                    'H' => .{ shine, 255 },
                    'D' => .{ body, 105 }, // the second one, a moment behind
                    'W' => .{ rgb(248, 252, 255), 255 },
                    'E' => .{ rgb(14, 18, 30), 255 },
                    else => .{ .black, 0 },
                };
            },
            .coffee => switch (ch) {
                'W' => .{ rgb(244, 248, 252), 255 },
                'C' => .{ rgb(120, 66, 30), 255 },
                'P' => .{ p.pink, 255 },
                'S' => .{ rgb(150, 190, 200), 220 },
                else => .{ .black, 0 },
            },
            .floppy => switch (ch) {
                'B' => .{ rgb(34, 120, 255), 255 },
                'S' => .{ rgb(196, 208, 216), 255 },
                'E' => .{ rgb(24, 40, 66), 255 },
                'W' => .{ rgb(248, 252, 255), 255 },
                'M' => .{ rgb(150, 170, 186), 255 },
                else => .{ .black, 0 },
            },
            .star => switch (ch) {
                'W' => .{ .white, 255 },
                'Y' => .{ rgb(255, 224, 48), 255 },
                'C' => .{ rgb(34, 238, 255), 220 },
                else => .{ .black, 0 },
            },
            .muzzle, .bolt_a, .bolt_b, .target, .boom => switch (ch) {
                'D' => .{ rgb(34, 46, 54), 255 },
                'M' => .{ rgb(82, 108, 120), 255 },
                'C' => .{ p.secondary, 255 },
                'A' => .{ p.accent, 255 },
                'W' => .{ p.white, 255 },
                else => .{ .black, 0 },
            },
            .blade_a, .blade_b, .crystal, .sliced => switch (ch) {
                'W' => .{ p.white, 255 },
                'C' => .{ p.secondary, 255 },
                'M' => .{ p.magenta, 255 },
                'S' => .{ p.gold, 255 },
                'G' => .{ rgb(255, 210, 88), 255 },
                'D' => .{ rgb(78, 28, 56), 255 },
                else => .{ .black, 0 },
            },
            .skull_a, .skull_b, .hit_a, .hit_b, .crown => switch (ch) {
                'B' => .{ rgb(230, 226, 220), 255 },
                'H' => .{ .white, 255 },
                'D' => .{ rgb(28, 18, 26), 255 },
                'E', 'R' => .{ p.danger, 255 },
                'F' => .{ p.warn, 255 },
                'W' => .{ p.white, 255 },
                'G' => .{ rgb(255, 214, 58), 255 },
                else => .{ .black, 0 },
            },
            .chip_a, .chip_b, .core => switch (ch) {
                'P' => .{ p.secondary, 255 },
                'C' => .{ p.primary, 255 },
                'A' => .{ p.accent, 255 },
                'B' => .{ text.lerp(rgb(12, 42, 36), p.primary, 0.45), 255 },
                'D' => .{ rgb(16, 28, 30), 255 },
                'W' => .{ p.white, 255 },
                else => .{ .black, 0 },
            },
        };
        return .{ c.r, c.g, c.b, alpha };
    }

    /// Colored masks on top of each other.
    fn lightNeedle(s: *Sheet, a: Allocator, k: Needle, px: [][4]u8) Error!void {
        const data = try s.unpack(.needle);
        const white = rgb(255, 244, 250);
        const Layer = struct { usize, Rgb, f64 };
        const pink = s.p.pink;
        const layers: [4]Layer = switch (k) {
            .tail_a => .{ .{ 0, pink, 0.6 }, .{ 3, pink, 1 }, .{ 1, pink, 1 }, .{ 2, white, 1 } },
            .tail_b => .{ .{ 0, pink, 0.42 }, .{ 3, pink, 1 }, .{ 1, pink, 1 }, .{ 2, text.lerp(pink, white, 0.7), 1 } },
            .spark => .{ .{ 6, s.p.cyan, 0.6 }, .{ 4, s.p.cyan, 1 }, .{ 5, pink, 1 }, .{ 7, white, 1 } },
        };
        const acc = try a.alloc([4]f64, px.len);
        @memset(acc, @splat(0));
        for (layers) |l| for (acc, data[l[0] * 1024 ..][0..1024]) |*o, v| {
            const al = @min(1.0, text.flt(v) * l[2] / 255.0);
            const over = [4]f64{ text.flt(l[1].r), text.flt(l[1].g), text.flt(l[1].b), 1 };
            for (o, over) |*x, y| x.* = y * al + x.* * (1 - al);
        };
        for (px, acc) |*o, v| {
            o.* = @splat(0);
            if (v[3] <= 0) continue;
            for (o[0..3], v[0..3]) |*x, y| x.* = @intFromFloat(@min(255.0, y / v[3]));
            o[3] = @intFromFloat(@min(255.0, v[3] * 255));
        }
    }

    /// A table of color mixtures (main, paper, cyan, amber), then an index per pixel.
    fn pantheon(s: *Sheet, large: bool, name: u8, px: [][4]u8) Error!void {
        const data = try s.unpack(if (large) .symbols_big else .symbols);
        const main = switch (name) {
            @backingInt(lines.Phase.WARN) => theme.amber,
            @backingInt(lines.Phase.ERR) => theme.alarm,
            owl_awake => s.p.cyan,
            owl_dozing => text.shade(text.lerp(s.p.cyan, theme.paper, 0.35), 0.55),
            else => s.p.pink,
        };
        const colors = [4]Rgb{ main, theme.paper, s.p.cyan, theme.amber };
        const table = data[2..];
        const at = std.mem.readInt(u16, data[0..2], .little) * @as(usize, 4) + px.len * 2 * name;
        for (px, 0..) |*o, i| {
            const k: usize = std.mem.readInt(u16, table[at + i * 2 ..][0..2], .little);
            const mix = table[k * 4 ..][0..4];
            var sum: [4]u32 = @splat(0);
            for (mix, colors) |m, c| for (&sum, [4]u32{ c.r, c.g, c.b, 1 }) |*t, v| {
                t.* += v * m;
            };
            o.* = @splat(0);
            if (sum[3] == 0) continue;
            for (o[0..3], sum[0..3]) |*x, v| x.* = @intCast(v / sum[3]);
            o[3] = @intCast(@min(255, sum[3] * 255 / 63));
        }
    }
};

/// Symbols 0..12 are the phases in their order.
pub const owl_awake = 13;
pub const owl_dozing = 14;

/// Body and highlight of the four bugs, in the order of `Bug`.
pub const bugs = [4][2]Rgb{
    .{ rgb(255, 77, 77), rgb(255, 158, 150) },
    .{ rgb(61, 225, 255), rgb(180, 246, 255) },
    .{ rgb(124, 240, 98), rgb(206, 255, 190) },
    .{ rgb(176, 124, 255), rgb(218, 192, 255) },
};

const testing = std.testing;

test "every sprite unpacks, once, under its own number" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var sheet: Sheet = try .init(testing.allocator, .{});
    defer sheet.deinit();
    var all: std.ArrayList(Sprite) = .empty;
    for (std.enums.values(Grid)) |g| try all.append(a, .{ .grid = g });
    for (std.enums.values(Icon)) |i| try all.append(a, .{ .icon = i });
    for (std.enums.values(Needle)) |i| try all.append(a, .{ .needle = i });
    for (std.enums.values(Bug)) |who| for ([_]bool{ false, true }) |b| {
        try all.append(a, .{ .bug = .{ .who = who, .b = b } });
        for ([_]bool{ false, true }) |hot| try all.append(a, .{ .beaten = .{ .who = who, .b = b, .hot = hot } });
    };
    for (0..3) |w| for (std.enums.values(Fate)) |f| try all.append(a, .{ .fate = .{ .who = @intCast(w), .state = f } });
    for (0..35) |i| {
        try all.append(a, .{ .ink = @intCast(i) });
        try all.append(a, .{ .lit = @intCast(i) });
        try all.append(a, .{ .title_greek = @intCast(i) });
    }
    for (0..11) |i| try all.append(a, .{ .title_kanji = @intCast(i) });
    for (0..10) |i| try all.append(a, .{ .title_digit = @intCast(i) });
    for (0..16) |i| try all.append(a, .{ .greek = @intCast(i) });
    for (0..15) |i| for ([_]bool{ true, false }) |large| try all.append(a, .{ .symbol = .{ .large = large, .name = @intCast(i) } });
    for (all.items) |sprite| {
        const z = sprite.size();
        const rows = try sheet.block(a, sprite);
        try testing.expectEqual(z.rows, rows.len);
        for (rows) |r| try testing.expectEqual(z.cols, text.width(r));
        try testing.expect(std.mem.startsWith(u8, rows[0], "\x1b_Ga=T"));
        try testing.expect(!std.mem.startsWith(u8, try sheet.cell(a, sprite), "\x1b_G"));
    }
    try testing.expectEqual(all.items.len, sheet.sent.count());
    for (std.enums.values(Pack)) |k| try testing.expectEqual(switch (k.shape()) {
        .text => std.enums.values(Grid).len * 256,
        .color => |t| t.w * t.h * t.n * 4,
        .light => |t| t.w * t.h * t.n,
        .letters => |t| t.w * t.h * t.n / 2,
        .words => |t| Sheet.before(t.list, t.list.len) * 16 * t.h / 2,
        .mixed => |t| 2 + std.mem.readInt(u16, (try sheet.unpack(k))[0..2], .little) * @as(usize, 4) + t.w * t.h * t.n * 2,
    }, (try sheet.unpack(k)).len);
}
