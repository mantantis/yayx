// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! Terminal text helpers: colors, cell widths, clipping, sizes and times.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Lang = @import("lang.zig").Lang;

pub const Error = Allocator.Error;
pub const Buf = std.ArrayList(u8);
pub const reset = "\x1b[0m";

pub const Rgb = struct {
    r: u8,
    g: u8,
    b: u8,

    pub const white: Rgb = .{ .r = 255, .g = 255, .b = 255 };
    pub const black: Rgb = .{ .r = 0, .g = 0, .b = 0 };

    /// Prints as the escape sequence selecting this foreground color.
    pub fn format(c: Rgb, w: *std.Io.Writer) std.Io.Writer.Error!void {
        try w.print("\x1b[38;2;{d};{d};{d}m", .{ c.r, c.g, c.b });
    }

    pub fn hex(comptime s: *const [7]u8) Rgb {
        @setEvalBranchQuota(20_000);
        return comptime parseHex(s).?;
    }

    pub fn parseHex(s: []const u8) ?Rgb {
        if (s.len != 7 or s[0] != '#') return null;
        for (s[1..]) |ch| if (!std.ascii.isHex(ch)) return null;
        const v = std.fmt.parseInt(u24, s[1..], 16) catch return null;
        return .{ .r = @intCast(v >> 16), .g = @intCast(v >> 8 & 255), .b = @intCast(v & 255) };
    }
};

pub fn clamp01(v: f64) f64 {
    return @max(0.0, @min(1.0, v));
}

fn mix(a: u8, b: u8, t: f64) u8 {
    const x: f64 = @floatFromInt(a);
    const y: f64 = @floatFromInt(b);
    return @intFromFloat(@max(0.0, @min(255.0, x + (y - x) * t)));
}

pub fn lerp(a: Rgb, b: Rgb, t_raw: f64) Rgb {
    const t = clamp01(t_raw);
    return .{ .r = mix(a.r, b.r, t), .g = mix(a.g, b.g, t), .b = mix(a.b, b.b, t) };
}

pub fn shade(c: Rgb, t: f64) Rgb {
    return lerp(.black, c, t);
}

/// Truncates like an integer cast, but never traps on odd input.
pub fn int(v: f64) i64 {
    if (!(v > -9e15 and v < 9e15)) return 0;
    return @intFromFloat(v);
}

pub fn idx(v: f64) usize {
    return @intCast(@max(0, int(v)));
}

pub fn flt(v: anytype) f64 {
    return @floatFromInt(v);
}

pub fn fmt(a: Allocator, comptime f: []const u8, args: anytype) Error![]const u8 {
    return std.fmt.allocPrint(a, f, args);
}

pub fn plural(n: usize, one: []const u8, many: []const u8) []const u8 {
    return if (n == 1) one else many;
}

// -- escape sequences and widths --------------------------------------------

/// Length of the escape sequence starting at `s[0] == ESC`. Unterminated ones run to the end.
pub fn escLen(s: []const u8) usize {
    if (s.len < 2) return s.len;
    switch (s[1]) {
        '[' => {
            var i: usize = 2;
            while (i < s.len) : (i += 1) if (s[i] >= '@' and s[i] <= '~') return i + 1;
            return s.len;
        },
        ']', '_', 'P', '^', 'X' => {
            var i: usize = 2;
            while (i < s.len) : (i += 1) {
                if (s[i] == 0x07 and s[1] == ']') return i + 1;
                if (s[i] == 0x1b and i + 1 < s.len and s[i + 1] == '\\') return i + 2;
            }
            return s.len;
        },
        // `ESC ( B` is part of what tput sgr0 sends, and with it of every line of makepkg
        ' '...'/' => {
            var i: usize = 2;
            while (i < s.len) : (i += 1) if (s[i] < ' ' or s[i] > '/') return i + 1;
            return s.len;
        },
        else => return 2,
    }
}

pub const Glyph = struct { len: usize, cp: u21 };

/// Decodes one code point; a broken byte counts as one replacement character.
pub fn next(s: []const u8) Glyph {
    const n = std.unicode.utf8ByteSequenceLength(s[0]) catch return .{ .len = 1, .cp = 0xfffd };
    if (n > s.len) return .{ .len = 1, .cp = 0xfffd };
    const cp = std.unicode.utf8Decode(s[0..n]) catch return .{ .len = 1, .cp = 0xfffd };
    return .{ .len = n, .cp = cp };
}

/// Cells taken by a code point. Covers what pacman, makepkg and yayx print.
pub fn cells(cp: u21) usize {
    return switch (cp) {
        0x0300...0x036f, 0x1ab0...0x1aff, 0x1dc0...0x1dff, 0x200b...0x200f, 0x20d0...0x20ff, 0xfe00...0xfe0f => 0,
        0x1100...0x115f, 0x2e80...0x303e, 0x3041...0x33ff, 0x3400...0x4dbf, 0x4e00...0x9fff, 0xa000...0xa4cf => 2,
        0x26a1, 0x2705, 0x2728, 0x274c, 0xac00...0xd7a3, 0xf900...0xfaff, 0xfe30...0xfe6f, 0xff00...0xff60, 0xffe0...0xffe6 => 2,
        0x1f300...0x1f64f, 0x1f680...0x1f6ff, 0x1f900...0x1f9ff, 0x20000...0x3fffd => 2,
        else => 1,
    };
}

pub fn width(s: []const u8) usize {
    var w: usize = 0;
    var i: usize = 0;
    while (i < s.len) {
        if (s[i] == 0x1b) {
            i += escLen(s[i..]);
            continue;
        }
        const g = next(s[i..]);
        i += g.len;
        if (g.cp >= 0x20 and g.cp != 0x7f) w += cells(g.cp);
    }
    return w;
}

/// Shortens a styled line to `max` cells. Image uploads and links survive behind the
/// cut, otherwise an image already counted as sent would be missing later on.
pub fn clip(out: *Buf, gpa: Allocator, s: []const u8, max: usize) Error!void {
    var w: usize = 0;
    var cut = false;
    var i: usize = 0;
    while (i < s.len) {
        if (s[i] == 0x1b) {
            const n = escLen(s[i..]);
            const keep = n > 1 and (s[i + 1] == '_' or s[i + 1] == ']');
            if (keep or !cut) try out.appendSlice(gpa, s[i..][0..n]);
            i += n;
            continue;
        }
        const g = next(s[i..]);
        defer i += g.len;
        if (cut or s[i] == '\r' or s[i] == '\n') continue;
        const cw = cells(g.cp);
        if (w + cw > max) {
            cut = true;
            continue;
        }
        w += cw;
        try out.appendSlice(gpa, s[i..][0..g.len]);
    }
}

/// Text without escape sequences and control characters. Everything yayx draws
/// itself from foreign data passes through here, so package metadata can never
/// smuggle commands to the terminal.
pub fn plain(a: Allocator, s: []const u8) Error![]const u8 {
    var out: Buf = try .initCapacity(a, s.len);
    var i: usize = 0;
    while (i < s.len) {
        if (s[i] == 0x1b) {
            i += escLen(s[i..]);
            continue;
        }
        const g = next(s[i..]);
        if (g.cp == '\t') {
            out.appendAssumeCapacity(' ');
        } else if (g.cp >= 0x20 and !(g.cp >= 0x7f and g.cp < 0xa0) and g.cp != 0xfffd) {
            out.appendSliceAssumeCapacity(s[i..][0..g.len]);
        }
        i += g.len;
    }
    return out.items;
}

pub fn count(s: []const u8) usize {
    var n: usize = 0;
    var i: usize = 0;
    while (i < s.len) : (n += 1) i += next(s[i..]).len;
    return n;
}

/// Byte offset of the `n`th code point.
pub fn offset(s: []const u8, n: usize) usize {
    var k: usize = 0;
    var i: usize = 0;
    while (i < s.len and k < n) : (k += 1) i += next(s[i..]).len;
    return i;
}

/// At most `w` characters, with an ellipsis when shortened.
pub fn fit(a: Allocator, s: []const u8, w: usize) Error![]const u8 {
    if (count(s) <= w) return s;
    return fmt(a, "{s}…", .{s[0..offset(s, @max(1, w -| 1))]});
}

pub fn spaces(a: Allocator, n: usize) Error![]const u8 {
    const s = try a.alloc(u8, n);
    @memset(s, ' ');
    return s;
}

pub fn repeat(a: Allocator, s: []const u8, n: usize) Error![]const u8 {
    const out = try a.alloc(u8, s.len * n);
    for (0..n) |i| @memcpy(out[i * s.len ..][0..s.len], s);
    return out;
}

pub fn pad(a: Allocator, s: []const u8, w: usize) Error![]const u8 {
    return fmt(a, "{s}{s}", .{ s, try spaces(a, w -| width(s)) });
}

pub fn padLeft(a: Allocator, s: []const u8, w: usize) Error![]const u8 {
    return fmt(a, "{s}{s}", .{ try spaces(a, w -| width(s)), s });
}

pub fn fitPad(a: Allocator, s: []const u8, w: usize) Error![]const u8 {
    return pad(a, try fit(a, s, w), w);
}

pub fn trim(s: []const u8) []const u8 {
    return std.mem.trim(u8, s, " \t\r\n");
}

pub fn has(s: []const u8, needle: []const u8) bool {
    return std.ascii.findIgnoreCase(s, needle) != null;
}

pub fn hasAny(s: []const u8, needles: []const []const u8) bool {
    for (needles) |n| if (has(s, n)) return true;
    return false;
}

pub fn starts(s: []const u8, prefix: []const u8) bool {
    return std.ascii.startsWithIgnoreCase(s, prefix);
}

pub fn startsAny(s: []const u8, prefixes: []const []const u8) bool {
    for (prefixes) |p| if (starts(s, p)) return true;
    return false;
}

fn isWord(s: []const u8) bool {
    if (s.len == 0) return false;
    return std.ascii.isAlphanumeric(s[0]) or s[0] == '_' or s[0] >= 0x80 and switch (next(s).cp) {
        0xc0...0xd6, 0xd8...0xf6, 0xf8...0x24f, 0x370...0x3ff => true, // without × and ÷
        else => false,
    };
}

pub fn wordChar(ch: u8) bool {
    return std.ascii.isAlphanumeric(ch) or ch == '_';
}

fn unitLen(s: []const u8) usize {
    // " MiB/s", " %", " s", not followed by another word character
    if (s.len < 2 or s[0] != ' ') return 0;
    var i: usize = 1;
    if (std.mem.indexOfScalar(u8, "KMGT", s[i]) != null) i += 1;
    if (i < s.len and s[i] == 'i') i += 1;
    if (i < s.len and s[i] == 'B') {
        i += 1;
        if (std.mem.startsWith(u8, s[i..], "/s") and !isWord(s[i + 2 ..])) return i + 2;
        return if (isWord(s[i..])) 0 else i;
    }
    if (s[1] == '%' or s[1] == 's') return if (isWord(s[2..])) 0 else 2;
    return 0;
}

/// Text in `base`, with numbers, versions and sizes in `val`. Changes color only, never width.
pub fn hl(a: Allocator, s: []const u8, base: Rgb, val: Rgb) Error![]const u8 {
    var out: Buf = .empty;
    try out.print(a, "{f}", .{base});
    var i: usize = 0;
    var word = false; // previous character was a word character or a dot
    while (i < s.len) {
        const hash: usize = if (s[i] == '#') 1 else 0;
        const at = i + hash;
        if (at < s.len and std.ascii.isDigit(s[at]) and (hash == 1 or !word)) {
            var e = at;
            while (e < s.len and (isWord(s[e..]) or std.mem.indexOfScalar(u8, ".:+/-", s[e]) != null)) e += next(s[e..]).len;
            if (e + 1 < s.len and s[e] == ',' and std.ascii.isDigit(s[e + 1])) {
                e += 1;
                while (e < s.len and std.ascii.isDigit(s[e])) e += 1;
            }
            e += unitLen(s[e..]);
            try out.print(a, "{f}{s}{f}", .{ val, s[i..e], base });
            i = e;
            word = true;
            continue;
        }
        word = isWord(s[i..]) or s[i] == '.';
        const n = next(s[i..]).len;
        try out.appendSlice(a, s[i..][0..n]);
        i += n;
    }
    return out.items;
}

/// Word wrap by character count, for plain text.
pub fn wrap(a: Allocator, s: []const u8, w: usize) Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var line: Buf = .empty;
    var it = std.mem.tokenizeScalar(u8, s, ' ');
    while (it.next()) |word| {
        if (line.items.len > 0 and count(line.items) + 1 + count(word) > w) {
            try out.append(a, line.items);
            line = .empty;
        }
        if (line.items.len > 0) try line.append(a, ' ');
        try line.appendSlice(a, word);
    }
    if (line.items.len > 0) try out.append(a, line.items);
    return out.items;
}

// -- numbers ----------------------------------------------------------------

const units = [_]struct { name: []const u8, f: f64 }{
    .{ .name = "TiB", .f = 1 << 40 }, .{ .name = "GiB", .f = 1 << 30 },
    .{ .name = "MiB", .f = 1 << 20 }, .{ .name = "KiB", .f = 1 << 10 },
    .{ .name = "B", .f = 1 },
};

pub fn number(s: []const u8) ?f64 {
    var buf: [32]u8 = undefined;
    if (s.len == 0 or s.len > buf.len) return null;
    for (s, 0..) |ch, i| buf[i] = if (ch == ',') '.' else ch;
    return std.fmt.parseFloat(f64, buf[0..s.len]) catch null;
}

pub fn parseSize(num: []const u8, unit: []const u8) f64 {
    const v = number(num) orelse return 0;
    for (units) |u| if (std.mem.eql(u8, u.name, unit)) return v * u.f;
    return v;
}

/// "140,21 MiB" → bytes, 0 when unreadable.
pub fn sizeField(s: []const u8) f64 {
    var it = std.mem.tokenizeScalar(u8, s, ' ');
    return parseSize(it.next() orelse return 0, it.next() orelse return 0);
}

/// Rounds to 1/`steps`, exact halves to the even neighbor. `{d:.1}` alone rounds them up.
pub fn halfEven(v: f64, steps: f64) f64 {
    const s = v * steps;
    const r = @round(s);
    const tie = @abs(s - @trunc(s)) == 0.5 and @mod(r, 2) != 0;
    return (if (tie) r - std.math.sign(s) else r) / steps;
}

test "halves round to even" {
    try std.testing.expectEqual(306.2, halfEven(306.25, 10));
    try std.testing.expectEqual(306.4, halfEven(306.35, 10));
    try std.testing.expectEqual(2, halfEven(2.5, 1));
    try std.testing.expectEqual(4, halfEven(3.5, 1));
}

pub fn humanSize(a: Allocator, b: f64, l: Lang) Error![]const u8 {
    for (units[1..4]) |u| {
        if (b < u.f) continue;
        const s = try std.fmt.allocPrint(a, "{d:.1} {s}", .{ halfEven(b / u.f, 10), u.name });
        if (l == .de) std.mem.replaceScalar(u8, s, '.', ',');
        return s;
    }
    return fmt(a, "{d} B", .{idx(b)});
}

pub fn humanRate(a: Allocator, b: f64, l: Lang) Error![]const u8 {
    return fmt(a, "{s}/s", .{try humanSize(a, b, l)});
}

pub fn mmss(a: Allocator, sec: f64) Error![]const u8 {
    const s = idx(sec);
    return fmt(a, "{d:0>2}:{d:0>2}", .{ s / 60, s % 60 });
}

pub fn braille(a: Allocator, out: *Buf, bits: u8) Error!void {
    var enc: [4]u8 = undefined;
    const n = std.unicode.utf8Encode(@as(u21, 0x2800) + bits, &enc) catch unreachable;
    try out.appendSlice(a, enc[0..n]);
}

const testing = std.testing;

test "width ignores escapes and combining marks" {
    try testing.expectEqual(@as(usize, 5), width("\x1b[38;2;1;2;3mΛ ab…\x1b[0m"));
    try testing.expectEqual(@as(usize, 2), width("\x1b_Ga=T;AAAA\x1b\\\u{10eeee}\u{0305}\u{0305}\u{10eeee}"));
    try testing.expectEqual(@as(usize, 4), width("同期"));
}

test "clip keeps image uploads behind the cut" {
    var out: Buf = .empty;
    defer out.deinit(testing.allocator);
    try clip(&out, testing.allocator, "abc\x1b[1mdef\x1b_Gx\x1b\\", 4);
    try testing.expectEqualStrings("abc\x1b[1md\x1b_Gx\x1b\\", out.items);
}

test "plain drops escape injection" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectEqualStrings("evil name", try plain(arena.allocator(), "ev\x1b]52;c;aGk=\x07il\x07 \x1b[2Jna\u{9b}me"));
}

test "plain drops the character set tput sgr0 chooses" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const line = "\x1b[1m\x1b[32m==>\x1b(B\x1b[m\x1b[1m Retrieving sources...\x1b(B\x1b[m";
    try testing.expectEqualStrings("==> Retrieving sources...", try plain(arena.allocator(), line));
    try testing.expectEqual(@as(usize, 25), width(line));
    try testing.expectEqualStrings("", try plain(arena.allocator(), "\x1b(")); // torn off
}

test "highlights numbers with their unit" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const b: Rgb = .{ .r = 1, .g = 1, .b = 1 };
    const v: Rgb = .{ .r = 2, .g = 2, .b = 2 };
    const B = "\x1b[38;2;1;1;1m";
    const V = "\x1b[38;2;2;2;2m";
    try testing.expectEqualStrings(B ++ "Ø " ++ V ++ "38,4 MiB/s" ++ B ++ " x2 in " ++ V ++ "00:12" ++ B, try hl(a, "Ø 38,4 MiB/s x2 in 00:12", b, v));
    try testing.expectEqualStrings(B ++ V ++ "3" ++ B ++ " sauber", try hl(a, "3 sauber", b, v));
}

test "sizes follow the language" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try testing.expectEqualStrings("1,5 GiB", try humanSize(a, 1.5 * 1024 * 1024 * 1024, .de));
    try testing.expectEqualStrings("1.5 GiB", try humanSize(a, 1.5 * 1024 * 1024 * 1024, .en));
    try testing.expectEqual(@as(f64, 1.5 * 1024 * 1024), sizeField("1,5 MiB"));
}
