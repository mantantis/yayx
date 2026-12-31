// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! Real pixels for `mohawk-ii` through the Kitty graphics protocol.
//!
//! Every picture is a small palette PNG with smooth, transparent edges, one
//! screen pixel per image pixel. It is shown through Unicode placeholders, so it
//! scrolls with the text. Living pictures alternate between two image ids
//! (replacing one in place flickers); finished ones get their own id and stay in
//! the scrollback.

const std = @import("std");
const Allocator = std.mem.Allocator;
const flate = std.compress.flate;
const text = @import("text.zig");
const Roles = @import("ichor.zig").Roles;
const Buf = text.Buf;
const Rgb = text.Rgb;
const flt = text.flt;
const int = text.int;
const idx = text.idx;

pub const Error = Allocator.Error;

const coverage = [8]f64{ 0.06, 0.13, 0.22, 0.34, 0.48, 0.65, 0.82, 1.0 };
pub const bayer = [4][4]f64{ .{ 0, 8, 2, 10 }, .{ 12, 4, 14, 6 }, .{ 3, 11, 1, 9 }, .{ 15, 7, 13, 5 } };
const placeholder = "\u{10eeee}";
/// Row marks 0..15 of the placeholder encoding.
const marks = [16][]const u8{
    "\u{305}", "\u{30d}", "\u{30e}", "\u{310}", "\u{312}", "\u{33d}", "\u{33e}", "\u{33f}", "\u{346}", "\u{34a}", "\u{34b}",
    "\u{34c}", "\u{350}", "\u{351}", "\u{352}", "\u{357}",
};

/// Palette index: light 1..30, coverage 1..8. 0 = empty, 1..8 = bridge color.
fn entry(light: i64, cover: usize) u8 {
    const li: i64 = @max(1, @min(30, light));
    return @intCast(1 + li * 8 + @as(i64, @intCast(cover)));
}

const levels: [30][65]u8 = blk: {
    @setEvalBranchQuota(100_000);
    var t: [30][65]u8 = undefined;
    for (0..30) |li| {
        for (0..65) |d| {
            const deck = @as(f64, d) / 64.0;
            var best: usize = 0;
            for (coverage, 0..) |v, k| {
                if (@abs(v - deck) < @abs(coverage[best] - deck)) best = k;
            }
            t[li][d] = if (deck <= 0.03) 0 else entry(li + 1, best);
        }
    }
    break :blk t;
};

fn level(light: f64, cover: f64) u8 {
    return levels[@min(29, idx(light))][@min(64, idx(cover * 64))];
}

/// Like `level`, but dithered between the steps: a seamless gradient on real pixels.
fn fine(light: f64, cover: f64, x: usize, y: usize) u8 {
    const s = (bayer[y & 3][x & 3] + 0.5) / 16;
    const li: i64 = @max(1, @min(30, int(light * 29 + 1 + s)));
    var lo: f64 = 0;
    for (coverage, 0..) |hi, k| {
        if (cover < hi) {
            if ((cover - lo) / (hi - lo) > s) return entry(li, k);
            return if (k > 0) entry(li, k - 1) else 0;
        }
        lo = hi;
    }
    return entry(li, 7);
}

/// Makes a pixel brighter and denser, empty ones stay empty.
fn hot(px: u8, light: u8, cover: u8) u8 {
    if (px == 0 or px > 248) return 0;
    const li: u8 = @min(30, (px - 1) / 8 + light);
    const a: u8 = @min(7, (px - 1) % 8 + cover);
    return 1 + li * 8 + a;
}

pub const Cell = struct { w: usize = 16, h: usize = 35 };

pub const Image = struct {
    w: usize,
    h: usize,
    px: []u8,
    /// PLTE and tRNS of its own, for a picture outside the colors of a run.
    palette: ?[]const u8 = null,

    pub fn init(a: Allocator, w: usize, h: usize) Error!Image {
        const px = try a.alloc(u8, w * h);
        @memset(px, 0);
        return .{ .w = w, .h = h, .px = px };
    }

    pub fn at(m: Image, x: usize, y: usize) *u8 {
        return &m.px[y * m.w + x];
    }

    fn dot(m: Image, cx: f64, cy: f64, rad: f64, halo: bool) void {
        const reach = if (halo) rad * 3 else rad + 1;
        var x = idx(cx - reach);
        while (x < @min(m.w, idx(cx + reach) + 2)) : (x += 1) {
            var y = idx(cy - reach);
            while (y < @min(m.h, idx(cy + reach) + 2)) : (y += 1) {
                const d = std.math.hypot(flt(x) + 0.5 - cx, flt(y) + 0.5 - cy);
                const p = m.at(x, y);
                if (d < rad + 0.5) {
                    const v = level(29, @min(1.0, rad + 0.5 - d));
                    if (v != 0) p.* = v;
                } else if (halo and p.* == 0) {
                    const g = @max(0.0, 1 - d / (rad * 3));
                    p.* = level(21, 0.30 * g * g);
                }
            }
        }
    }
};

const Slot = struct { key: u64 = 0, side: u1 = 0, live: bool = false, sent: [2]bool = .{ false, false } };

pub const Pixels = struct {
    gpa: Allocator,
    cell: Cell,
    /// Whether the terminal supports Kitty graphics animations (`a=f`/`a=a`).
    animations: bool = true,
    /// Terminal background color (via OSC 11), so opaque masks blend seamlessly.
    bg: Rgb = .black,
    /// PLTE and tRNS, identical in every picture of a run.
    palette: [12 + 31 * 8 * 3 + 3 + 12 + 31 * 8 + 1]u8,
    salt: u32,
    base: u32,
    used: std.AutoHashMapUnmanaged(u32, u64) = .empty,
    mountain_slot: Slot = .{},
    blade_slot: Slot = .{},
    film_slot: Slot = .{},
    blades: ?[]const u8 = null,
    digits: ?[]const u8 = null,
    compress: *flate.Compress,
    window: []u8,

    pub fn init(gpa: Allocator, c: Roles, cell: Cell, seed: u32) Error!Pixels {
        var rgb: [3 + 31 * 8 * 3]u8 = @splat(0);
        var alpha: [1 + 31 * 8]u8 = @splat(0);
        for (0..31) |li| {
            const col = if (li == 0) c.bridge else c.ramp(flt(li - 1) / 29);
            for (coverage, 0..) |v, k| {
                rgb[3 + (li * 8 + k) * 3 ..][0..3].* = .{ col.r, col.g, col.b };
                alpha[1 + li * 8 + k] = @intFromFloat(@round(v * 255));
            }
        }
        var head: Buf = .empty;
        defer head.deinit(gpa);
        try chunk(gpa, &head, "PLTE", &rgb);
        try chunk(gpa, &head, "tRNS", &alpha);
        const compress = try gpa.create(flate.Compress);
        errdefer gpa.destroy(compress);
        var out: Pixels = .{
            .gpa = gpa,
            .cell = cell,
            .palette = undefined,
            .salt = std.hash.Crc32.hash(&rgb),
            .base = 0x500000 + seed % 0xF0000,
            .compress = compress,
            .window = try gpa.alloc(u8, flate.max_window_len),
        };
        @memcpy(&out.palette, head.items);
        return out;
    }

    pub fn deinit(p: *Pixels) void {
        p.used.deinit(p.gpa);
        if (p.blades) |b| p.gpa.free(b);
        if (p.digits) |b| p.gpa.free(b);
        p.gpa.destroy(p.compress);
        p.gpa.free(p.window);
    }

    pub fn chunk(a: Allocator, out: *Buf, tag: *const [4]u8, data: []const u8) Error!void {
        var n: [4]u8 = undefined;
        std.mem.writeInt(u32, &n, @intCast(data.len), .big);
        try out.appendSlice(a, &n);
        const from = out.items.len;
        try out.appendSlice(a, tag);
        try out.appendSlice(a, data);
        std.mem.writeInt(u32, &n, std.hash.Crc32.hash(out.items[from..]), .big);
        try out.appendSlice(a, &n);
    }

    fn png(p: *Pixels, a: Allocator, m: Image) Error![]const u8 {
        var body: std.Io.Writer.Allocating = try .initCapacity(a, 4096);
        p.deflate(&body.writer, m) catch return error.OutOfMemory;
        var out: Buf = .empty;
        try out.appendSlice(a, "\x89PNG\r\n\x1a\n");
        var ihdr: [13]u8 = .{ 0, 0, 0, 0, 0, 0, 0, 0, 8, 3, 0, 0, 0 };
        std.mem.writeInt(u32, ihdr[0..4], @intCast(m.w), .big);
        std.mem.writeInt(u32, ihdr[4..8], @intCast(m.h), .big);
        try chunk(a, &out, "IHDR", &ihdr);
        try out.appendSlice(a, m.palette orelse &p.palette);
        try chunk(a, &out, "IDAT", body.written());
        try chunk(a, &out, "IEND", "");
        const enc = std.base64.standard.Encoder;
        return enc.encode(try a.alloc(u8, enc.calcSize(out.items.len)), out.items);
    }

    fn deflate(p: *Pixels, w: *std.Io.Writer, m: Image) std.Io.Writer.Error!void {
        p.compress.* = try .init(w, p.window, .zlib, .level_2);
        for (0..m.h) |y| {
            try p.compress.writer.writeByte(0);
            try p.compress.writer.writeAll(m.px[y * m.w ..][0..m.w]);
        }
        try p.compress.finish();
    }

    /// Transmits a picture in parts of at most 4096 bytes. `head` goes into the first one.
    pub fn send(p: *Pixels, a: Allocator, out: *Buf, m: Image, head: []const u8, rest: []const u8) Error!void {
        return parts(a, out, try p.png(a, m), head, rest);
    }

    fn parts(a: Allocator, out: *Buf, s: []const u8, head: []const u8, rest: []const u8) Error!void {
        var i: usize = 0;
        while (i < s.len) : (i += 4096) {
            const more: u1 = if (i + 4096 < s.len) 1 else 0;
            try out.print(a, "\x1b_G{s}q=2,m={d};{s}\x1b\\", .{ if (i == 0) head else rest, more, s[i..@min(s.len, i + 4096)] });
        }
    }

    pub fn show(p: *Pixels, a: Allocator, out: *Buf, id: u32, m: Image, cols: usize, rows: usize) Error!void {
        try p.send(a, out, m, try text.fmt(a, "a=T,f=100,i={d},U=1,c={d},r={d},", .{ id, cols, rows }), "");
    }

    /// Only the first cell names row and column, Kitty counts the others itself.
    pub fn place(a: Allocator, id: u32, cols: usize, rows: usize) Error![][]const u8 {
        const out = try a.alloc([]const u8, rows);
        const col: Rgb = .{ .r = @intCast(id >> 16), .g = @intCast(id >> 8 & 255), .b = @intCast(id & 255) };
        for (out, 0..) |*line, r| {
            var b: Buf = .empty;
            try b.print(a, "{f}{s}{s}{s}", .{ col, placeholder, marks[r], marks[0] });
            for (1..cols) |_| try b.appendSlice(a, placeholder);
            try b.appendSlice(a, text.reset);
            line.* = b.items;
        }
        return out;
    }

    pub fn prefix(a: Allocator, lines: [][]const u8, head: []const u8) Error![]const []const u8 {
        lines[0] = try std.mem.concat(a, u8, &.{ head, lines[0] });
        return lines;
    }

    /// Id of a picture whose content never changes: the same in every run, sent once per run.
    pub fn fixedId(p: *Pixels, key: u64) u32 {
        var id: u32 = 0x600000 | @as(u32, @truncate(key ^ p.salt)) & 0xFFFFF;
        while (p.used.get(id)) |k| : (id = 0x600000 | (id + 1) & 0xFFFFF) if (k == key) break;
        return id;
    }

    pub fn ownId(p: *Pixels) Error!u32 {
        const id = p.base + 16 + p.used.count();
        try p.used.put(p.gpa, id, 0);
        return id;
    }

    pub fn keyOf(p: *const Pixels, name: []const u8, values: anytype) u64 {
        var h: std.hash.Wyhash = .init(p.cell.w * 1000 + p.cell.h);
        h.update(name);
        inline for (values) |v| h.update(std.mem.asBytes(&v));
        return h.final();
    }

    /// Living pictures: null when nothing changed and `id` is still on screen.
    const Turn = struct { id: u32, draw: bool, wipe: []const u8 = "" };

    fn turn(p: *Pixels, a: Allocator, slot: *Slot, nr: u32, key: u64, final: bool) Error!Turn {
        const at = p.base + nr;
        if (final) {
            const sent = slot.sent;
            slot.* = .{};
            var wipe: Buf = .empty;
            if (sent[0]) try wipe.print(a, "\x1b_Ga=d,d=I,i={d},q=2\x1b\\", .{at});
            if (sent[1]) try wipe.print(a, "\x1b_Ga=d,d=I,i={d},q=2\x1b\\", .{at + 1});
            return .{ .id = try p.ownId(), .draw = true, .wipe = wipe.items };
        }
        if (slot.live and slot.key == key) return .{ .id = at + slot.side, .draw = false };
        const next_side: u1 = if (slot.live) slot.side +% 1 else 0;
        slot.key = key;
        slot.side = next_side;
        slot.live = true;
        slot.sent[next_side] = true;
        return .{ .id = at + next_side, .draw = true };
    }

    // -- a film: four bytes per pixel, one picture after the other -----------

    pub const Still = struct { w: usize, h: usize, px: []const u8 };

    pub fn film(p: *Pixels, a: Allocator, m: Still, cols: usize, rows: usize, final: bool) Error![]const []const u8 {
        const s = try p.sprite(a, m, cols, rows, final);
        return prefix(a, try place(a, s.id, cols, rows), s.head);
    }

    /// The same for a picture whose cells stand between others, each of them placed with `cellOf`.
    /// `head` has to be on its way before they are.
    pub const Sprite = struct {
        id: u32,
        head: []const u8,

        pub fn color(s: Sprite) Rgb {
            return .{ .r = @intCast(s.id >> 16), .g = @intCast(s.id >> 8 & 255), .b = @intCast(s.id & 255) };
        }

        /// Named in full up to column 15. From there on it has to follow the one before it.
        pub fn cellOf(a: Allocator, col: usize, row: usize) Error![]const u8 {
            return if (col < marks.len) std.mem.concat(a, u8, &.{ placeholder, marks[row], marks[col] }) else placeholder;
        }

        pub const named = marks.len;
    };

    pub fn sprite(p: *Pixels, a: Allocator, m: Still, cols: usize, rows: usize, final: bool) Error!Sprite {
        const t = try p.turn(a, &p.film_slot, 4, std.hash.Wyhash.hash(cols * 100 + rows, m.px), final);
        if (!t.draw) return .{ .id = t.id, .head = "" };
        var body: std.Io.Writer.Allocating = try .initCapacity(a, 64 * 1024);
        p.pack(&body.writer, m.px) catch return error.OutOfMemory;
        var head: Buf = .empty;
        try head.appendSlice(a, t.wipe);
        const enc = std.base64.standard.Encoder;
        const s = enc.encode(try a.alloc(u8, enc.calcSize(body.written().len)), body.written());
        try parts(a, &head, s, try text.fmt(a, "a=T,f=32,o=z,s={d},v={d},i={d},U=1,c={d},r={d},", .{ m.w, m.h, t.id, cols, rows }), "");
        return .{ .id = t.id, .head = head.items };
    }

    fn pack(p: *Pixels, w: *std.Io.Writer, bytes: []const u8) std.Io.Writer.Error!void {
        p.compress.* = try .init(w, p.window, .zlib, .level_2);
        try p.compress.writer.writeAll(bytes);
        try p.compress.finish();
    }

    // -- progress bar: a blade lying on its side ----------------------------

    pub fn bar(p: *Pixels, a: Allocator, cells: usize, pct: usize) Error![]const u8 {
        const key = p.keyOf("bar", .{ cells, pct });
        const id = p.fixedId(key);
        const lines = try place(a, id, cells, 1);
        if (p.used.contains(id)) return lines[0];
        var head: Buf = .empty;
        try p.show(a, &head, id, try p.drawBar(a, cells, pct), cells, 1);
        try p.used.put(p.gpa, id, key);
        return (try prefix(a, lines, head.items))[0];
    }

    fn drawBar(p: *Pixels, a: Allocator, cells: usize, pct: usize) Error!Image {
        const m: Image = try .init(a, cells * p.cell.w, p.cell.h);
        const w = flt(m.w);
        const mid = flt(m.h) / 2;
        const unit = flt(m.h) / 35;
        const head = w * flt(pct) / 100;
        const long = @max(40 * unit, head * 0.55);
        for (0..m.w) |x| {
            const d = head - flt(x) - 0.5;
            var half = 0.55 * unit;
            var glow: f64 = 0;
            var light: f64 = -1;
            if (pct >= 100) {
                half = 0.9 * unit;
                light = 29 * (0.12 + 0.80 * flt(x) / w);
            } else if (d > 0) {
                const near = @exp(-d / long);
                const round = @min(1.0, d / (15 * unit));
                half = (0.7 + 3.1 * near * near) * unit * (0.25 + 0.75 * round);
                glow = 0.20 * near * near * near * round;
                light = 29 * (0.10 + 0.90 * near);
            }
            for (0..m.h) |y| {
                const off = @abs(flt(y) + 0.5 - mid);
                var c = text.clamp01(half + 0.5 - off);
                if (glow > 0 and c < 1) {
                    const g = @max(0.0, 1 - off / (8 * unit));
                    c = @max(c, glow * g * g);
                }
                m.at(x, y).* = if (light >= 0) level(light, c) else if (c > 0.03) level(0, c) - 8 else 0;
            }
        }
        return m;
    }

    // -- 30 days of updates as one line -------------------------------------

    const beats = 36;
    const beat_ms = 30;

    /// Runs through once: Kitty plays the frames itself and rests on the last one.
    pub fn pulse(p: *Pixels, a: Allocator, days: []const f64, still: bool) Error![]const u8 {
        const line = try p.drawPulse(a, days);
        const id = try p.ownId();
        const static = still or !p.animations;
        var out: Buf = .empty;
        if (static) {
            try p.show(a, &out, id, try p.beat(a, line, 1), days.len, 1);
        } else for (0..beats) |i| {
            const rest = 1 - flt(i) / (beats - 1);
            const m = try p.beat(a, line, 1 - rest * rest); // off quickly, arriving gently at today
            if (i == 0) {
                try p.show(a, &out, id, m, days.len, 1);
                try out.print(a, "\x1b_Ga=a,i={d},r=1,z={d},q=2\x1b\\", .{ id, beat_ms });
            } else {
                try p.send(a, &out, m, try text.fmt(a, "a=f,f=100,i={d},z={d},", .{ id, beat_ms }), "a=f,");
            }
        }
        if (!static) try out.print(a, "\x1b_Ga=a,i={d},s=3,v=2,q=2\x1b\\", .{id});
        return (try prefix(a, try place(a, id, days.len, 1), out.items))[0];
    }

    const Pulse = struct { m: Image, ys: []const f64 };

    fn drawPulse(p: *Pixels, a: Allocator, days: []const f64) Error!Pulse {
        const cw = flt(p.cell.w);
        const m: Image = try .init(a, days.len * p.cell.w, p.cell.h);
        const h = flt(m.h);
        const unit = h / 35;
        const base = h * 0.80;
        const amp = h * 0.66;
        const ys = try a.alloc(f64, m.w);
        for (ys, 0..) |*y, x| {
            y.* = 0;
            for (days, 0..) |v, i| {
                const mid = (flt(i) + 0.5) * cw;
                if (v <= 0 or @abs(flt(x) - mid) >= 2 * cw) continue;
                const e = (flt(x) + 0.5 - mid) / (cw * 0.30);
                y.* = @max(y.*, v * @exp(-e * e / 2) * amp);
            }
        }
        for (ys, 0..) |y, x| {
            const light = 0.16 + 0.84 * std.math.pow(f64, flt(x) / flt(m.w), 1.3);
            const steep = @abs(ys[@min(m.w - 1, x + 1)] - ys[x -| 1]) / 2;
            const top = base - y - 0.75 * unit;
            const thick = 1.5 * unit + steep;
            const li = @min(1.0, light + 0.25 * y / amp);
            for (0..m.h) |yy| {
                const c = text.clamp01(flt(yy) + 1 - top) * text.clamp01(top + thick - flt(yy));
                if (c > 0.03) {
                    m.at(x, yy).* = level(li * 29, c * (0.55 + 0.45 * @min(1.0, y / unit / 4)));
                } else if (top < flt(yy) and flt(yy) < base) {
                    m.at(x, yy).* = fine(light, 0.30 * (base - flt(yy)) / @max(1.0, y), x, yy);
                }
            }
        }
        return .{ .m = m, .ys = ys };
    }

    /// One frame: the point of light has covered `way` of the line, nothing exists to its right.
    fn beat(p: *Pixels, a: Allocator, line: Pulse, way: f64) Error!Image {
        const m: Image = .{ .w = line.m.w, .h = line.m.h, .px = try a.dupe(u8, line.m.px) };
        const unit = flt(m.h) / 35;
        const at = 4 * unit + (flt(m.w) - flt(p.cell.w) / 2 - 4 * unit) * way;
        const tail = @floor(flt(p.cell.w) * 3 * @min(1.0, 4 * (1 - way)));
        for (0..m.w) |x| {
            const d = (at - flt(x)) / @max(1.0, tail);
            for (0..m.h) |y| {
                const px = m.at(x, y);
                if (flt(x) > at) {
                    px.* = 0;
                } else if (tail > 0 and d > 0 and d <= 1) {
                    px.* = if (d < 0.4) hot(px.*, 8, 2) else hot(px.*, 3, 1);
                }
            }
        }
        m.dot(at, flt(m.h) * 0.80 - line.ys[@min(m.w - 1, idx(at))], 3.2 * unit, false);
        return m;
    }

    // -- download: mountains of light over their horizon --------------------

    /// Width in pixels `mountains` expects its values in.
    pub fn span(p: *const Pixels, cells: usize) usize {
        return cells * p.cell.w;
    }

    pub fn mountains(p: *Pixels, a: Allocator, values: []const f64, tick: usize, cells: usize, peak: f64, pct: usize, final: bool) Error![]const []const u8 {
        const t = try p.turn(a, &p.mountain_slot, 0, p.keyOf("mountains", .{ tick, cells, pct, peak }), final);
        const lines = try place(a, t.id, cells, 7);
        if (!t.draw) return lines;
        var head: Buf = .empty;
        try head.appendSlice(a, t.wipe);
        try p.show(a, &head, t.id, try p.drawMountains(a, values, cells, peak, pct), cells, 7);
        return prefix(a, lines, head.items);
    }

    fn drawMountains(p: *Pixels, a: Allocator, values: []const f64, cells: usize, peak: f64, pct: usize) Error!Image {
        const m: Image = try .init(a, cells * p.cell.w, p.cell.h * 7);
        const ch = flt(p.cell.h);
        const unit = ch / 35;
        const base = ch * 4.5;
        const high = ch * 4.25;
        const head = if (pct >= 100) m.w else m.w * pct / 100;
        const ys = try a.alloc(f64, head);
        for (ys, values[0..head]) |*y, v| y.* = @min(1.0, v / (if (peak > 0) peak else 1)) * high;
        const r = @max(2, idx(flt(p.cell.w) * 0.9));
        if (head > 2 * r) for (0..2) |_| try smooth(a, ys, r); // soft ridge
        for (0..m.w) |x| {
            const y: f64 = if (x < head) ys[x] else 0;
            const light: f64 = if (x < head) 29 * (0.30 + 0.70 * flt(x) / flt(@max(1, head))) else -1;
            p.ground(m, x, base, unit, high, light, @floor(y));
            if (y <= 0.6) continue;
            // ridge line, longer on steep flanks so it never tears
            const steep = @abs(ys[@min(head - 1, x + 1)] - ys[x -| 1]) / 2;
            const top = base - y;
            const thick = 1.7 * unit + steep;
            const li = 29 * (0.42 + 0.58 * y / high);
            var yy = idx(top);
            while (yy < @min(idx(base - unit), idx(top + thick) + 1)) : (yy += 1) {
                const c = @min(1.0, flt(yy) + 1 - top) * @min(1.0, top + thick - flt(yy));
                const px = m.at(x, yy);
                px.* = if (c < 0.95) @max(px.*, level(li, @max(0.0, c))) else level(li, 1);
            }
        }
        if (head > 0 and head < m.w) m.dot(flt(head), base, 5.6 * unit, true);
        return m;
    }

    /// Moving average over 2r+1 values.
    fn smooth(a: Allocator, ys: []f64, r: usize) Error!void {
        const src = try a.dupe(f64, ys);
        var sum = src[0] * flt(r); // the window hangs over the edge
        for (src[0..r]) |v| sum += v;
        for (ys, 0..) |*y, i| {
            sum += src[@min(src.len - 1, i + r)];
            y.* = sum / flt(2 * r + 1);
            sum -= if (i >= r) src[i - r] else src[0];
        }
    }

    test smooth {
        var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer arena.deinit();
        var flat: [9]f64 = @splat(4);
        try smooth(arena.allocator(), &flat, 2);
        for (flat) |v| try std.testing.expectApproxEqAbs(4, v, 1e-9);
        var step = [_]f64{ 0, 0, 0, 5, 5, 5 };
        try smooth(arena.allocator(), &step, 1);
        try std.testing.expectApproxEqAbs(5.0 / 3.0, step[2], 1e-9);
        try std.testing.expectApproxEqAbs(0, step[0], 1e-9);
    }

    /// Horizon, fill of light and reflection for one column of height y.
    fn ground(p: *const Pixels, m: Image, x: usize, base: f64, unit: f64, high: f64, light: f64, y: f64) void {
        for (0..m.h) |yy| {
            const up = base - flt(yy) - 0.5;
            const px = m.at(x, yy);
            if (@abs(up) < 1.5 * unit) {
                const c = @min(1.0, 0.9 * unit + 0.5 - @abs(up));
                px.* = if (c <= 0.03) 0 else if (light >= 0) level(light, c) else level(1, c * 0.8);
            } else if (up > 0 and up < y) {
                const rel = up / y;
                var c = 0.05 + 0.34 * std.math.pow(f64, rel, 1.6);
                if (@mod(up, 7 * unit) < unit) c += 0.16 * rel; // contour lines, very quiet
                px.* = fine(0.22 + 0.60 * up / high, c, x, yy);
            } else if (up < 0 and -up < y * 0.46) {
                const deep = -up / (flt(p.cell.h) * 2.4);
                const wave = 0.5 + 0.5 * @sin(deep * deep * 26 + deep * 22); // wider towards the viewer
                const c = @max(0.0, 0.34 * (1 - deep) * wave * (0.35 + 0.65 * (-up / (y * 0.46))));
                px.* = fine(0.42 - 0.25 * deep, c, x, yy);
            }
        }
    }

    // -- the Λ blade --------------------------------------------------------

    fn inflate(p: *Pixels, comptime n: usize, packed_data: []const u8) Error![]const u8 {
        const out = try p.gpa.alloc(u8, n);
        errdefer p.gpa.free(out);
        var in: std.Io.Reader = .fixed(packed_data);
        var d: flate.Decompress = .init(&in, .zlib, p.window);
        d.reader.readSliceAll(out) catch return error.OutOfMemory;
        return out;
    }

    pub fn blade(p: *Pixels, a: Allocator, large: bool, frac: f64, now: f64, final: bool) Error![]const []const u8 {
        // the cut of light wanders diagonally across the polish
        const cut = if (final) 0.80 else @round((2.0 - @mod(now, 3.2) / 3.2 * 2.6) * 100) / 100;
        const front = if (final and frac >= 1) 0 else @round((1 - frac) * 1000) / 1000;
        const cols: usize = if (large) 24 else 13;
        const rows: usize = if (large) 11 else 6;
        const t = try p.turn(a, &p.blade_slot, 2, p.keyOf("blade", .{ @as(u8, @intFromBool(large)), front, cut }), final);
        const lines = try place(a, t.id, cols, rows);
        if (!t.draw) return lines;
        if (p.blades == null) p.blades = try p.inflate(2 * (384 * 385 + 208 * 210), @embedFile("assets/blade.z"));
        var head: Buf = .empty;
        try head.appendSlice(a, t.wipe);
        try p.show(a, &head, t.id, try drawBlade(a, p.blades.?, large, front, cut, now), cols, rows);
        return prefix(a, lines, head.items);
    }

    fn drawBlade(a: Allocator, data: []const u8, large: bool, front: f64, cut: f64, now: f64) Error!Image {
        const m: Image = if (large) try .init(a, 384, 385) else try .init(a, 208, 210);
        const n = m.w * m.h;
        const full = data[if (large) 0 else 2 * 384 * 385..][0..n];
        const ghost = data[if (large) n else 2 * 384 * 385 + n..][0..n];
        const h = flt(m.h);
        const band: i64 = @max(2, int(@round(h * 0.013)));
        const glow: usize = @max(5, idx(@round(h * 0.012)));
        for (0..m.w) |x| {
            const fx = flt(x);
            var s: usize = 0;
            if (front > 0) s = @min(m.h, idx(@round(front * h + h * 0.010 * @sin(fx * 0.045 + now * 2.2) + h * 0.006 * @sin(fx * 0.11 - now * 3.1))));
            const slash = int(cut * h - fx * 0.55 * h / flt(m.w));
            for (0..m.h) |y| {
                var v = full[x * m.h + y];
                if (y < s) {
                    v = ghost[x * m.h + y];
                } else {
                    if (s > 0) { // edge, embers, afterglow
                        if (y < s + @max(1, glow / 3)) v = hot(v, 30, 7) else if (y < s + glow * 2) v = hot(v, 8, 2) else if (y < s + glow * 5) v = hot(v, 3, 1);
                    }
                    const iy: i64 = @intCast(y);
                    if (x < m.w / 2 and iy >= slash and iy < slash + band) v = hot(v, 8, 2);
                }
                m.at(x, y).* = v;
            }
        }
        return m;
    }

    // -- hairline digits, five cells each -----------------------------------

    const dw = 80;
    const dh = 105;

    pub fn number(p: *Pixels, a: Allocator, s: []const u8, lo: f64, hi: f64) Error![]const []const u8 {
        const cols = s.len * 5;
        const key = p.keyOf("digits", .{ std.hash.Wyhash.hash(0, s), lo, hi });
        const id = p.fixedId(key);
        const lines = try place(a, id, cols, 3);
        if (p.used.contains(id)) return lines;
        if (p.digits == null) p.digits = try p.inflate(11 * dw * dh, @embedFile("assets/digits.z"));
        const m: Image = try .init(a, s.len * dw, dh);
        for (0..m.w) |x| {
            const k = std.mem.indexOfScalar(u8, "0123456789/", s[x / dw]) orelse continue;
            const li = int((lo + (hi - lo) * flt(x) / flt(m.w)) * 29 + 1.5);
            for (0..dh) |y| {
                const c = p.digits.?[(k * dw + x % dw) * dh + y];
                if (c > 0) m.at(x, y).* = entry(li, @min(7, c - 1));
            }
        }
        var head: Buf = .empty;
        try p.show(a, &head, id, m, cols, 3);
        try p.used.put(p.gpa, id, key);
        return prefix(a, lines, head.items);
    }
};

const testing = std.testing;

test "every picture is a valid, placed upload" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_]Cell{ .{}, .{ .w = 5, .h = 9 }, .{ .w = 48, .h = 100 } }) |cell| {
        var p: Pixels = try .init(testing.allocator, .{}, cell, 7);
        defer p.deinit();
        for ([_]usize{ 6, 40, 100 }) |w| for ([_]usize{ 0, 1, 50, 99, 100 }) |pct|
            try testing.expectEqual(w, text.width(try p.bar(a, w, pct)));
        var days: [30]f64 = @splat(0);
        days[3] = 1;
        days[29] = 0.5;
        for ([_]bool{ true, false }) |still| try testing.expectEqual(@as(usize, 30), text.width(try p.pulse(a, &days, still)));
        const values = try a.alloc(f64, p.span(70));
        for (values, 0..) |*v, i| v.* = flt(i % 97);
        for ([_]usize{ 0, 1, 40, 99, 100 }) |pct| try testing.expectEqual(@as(usize, 7), (try p.mountains(a, values, pct, 70, 96, pct, pct == 100)).len);
        for ([_]bool{ true, false }) |large| for (0..12) |i|
            try testing.expect((try p.blade(a, large, flt(i) / 11, flt(i) * 0.4, i == 11)).len >= 6);
        try testing.expectEqual(@as(usize, 3), (try p.number(a, "03/11", 1, 0.35)).len);
        _ = arena.reset(.retain_capacity);
    }
}

test "unchanged pictures are sent once" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var p: Pixels = try .init(testing.allocator, .{}, .{}, 7);
    defer p.deinit();
    try testing.expect(std.mem.indexOf(u8, try p.bar(a, 20, 40), "a=T") != null);
    try testing.expect(std.mem.indexOf(u8, try p.bar(a, 20, 40), "a=T") == null);
    try testing.expect(std.mem.indexOf(u8, (try p.blade(a, true, 0.5, 1, false))[0], "a=T") != null);
    try testing.expect(std.mem.indexOf(u8, (try p.blade(a, true, 0.5, 1, false))[0], "a=T") == null);
}
