// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! Packs one picture of art/ for src/sprites.zig. `zig build` runs it by itself.
//!
//! Usage: pack <name> <source> <output>
//! Writes the size of the data (four bytes, little endian), then the data as zlib.

const std = @import("std");
const atlas = @import("atlas");
const Allocator = std.mem.Allocator;
const flate = std.compress.flate;
const Bytes = std.ArrayList(u8);

fn fail(comptime why: []const u8, args: anytype) noreturn {
    std.debug.print("art: " ++ why ++ "\n", args);
    std.process.exit(1);
}

const Image = struct {
    w: usize,
    h: usize,
    /// Bytes per pixel: 1 gray, 4 colored.
    n: usize,
    px: []const u8,

    fn at(m: Image, x: usize, y: usize) []const u8 {
        return m.px[(y * m.w + x) * m.n ..][0..m.n];
    }

    /// PNG with 8 bits per channel, gray or RGBA, as every image editor writes it.
    fn read(a: Allocator, png: []const u8, name: []const u8) !Image {
        if (!std.mem.startsWith(u8, png, "\x89PNG\r\n\x1a\n")) fail("{s} is no PNG", .{name});
        var m: Image = undefined;
        var body: Bytes = .empty;
        var i: usize = 8;
        while (i + 12 <= png.len) {
            const n = std.mem.readInt(u32, png[i..][0..4], .big);
            const kind = png[i + 4 ..][0..4];
            const data = png[i + 8 ..][0..n];
            if (std.mem.eql(u8, kind, "IHDR")) {
                m.w = std.mem.readInt(u32, data[0..4], .big);
                m.h = std.mem.readInt(u32, data[4..8], .big);
                m.n = switch (data[9]) {
                    0 => 1,
                    6 => 4,
                    else => 0,
                };
                if (data[8] != 8 or m.n == 0 or data[12] != 0) fail("{s} has to be gray or RGBA with 8 bits per channel, not interlaced", .{name});
            } else if (std.mem.eql(u8, kind, "IDAT")) try body.appendSlice(a, data);
            i += 12 + n;
        }
        var in: std.Io.Reader = .fixed(body.items);
        var d: flate.Decompress = .init(&in, .zlib, try a.alloc(u8, flate.max_window_len));
        const line = m.w * m.n;
        const raw = try a.alloc(u8, m.h * (line + 1));
        try d.reader.readSliceAll(raw);
        const px = try a.alloc(u8, m.h * line);
        for (0..m.h) |y| {
            const filter = raw[y * (line + 1)];
            for (raw[y * (line + 1) + 1 ..][0..line], 0..) |v, x| {
                const left: u8 = if (x >= m.n) px[y * line + x - m.n] else 0;
                const up: u8 = if (y > 0) px[(y - 1) * line + x] else 0;
                const across: u8 = if (y > 0 and x >= m.n) px[(y - 1) * line + x - m.n] else 0;
                px[y * line + x] = v +% switch (filter) {
                    0 => 0,
                    1 => left,
                    2 => up,
                    3 => @as(u8, @intCast((@as(u16, left) + up) / 2)),
                    4 => paeth(left, up, across),
                    else => fail("{s} is damaged", .{name}),
                };
            }
        }
        m.px = px;
        return m;
    }

    fn paeth(a: u8, b: u8, c: u8) u8 {
        const p = @as(i16, a) + b - c;
        const pa = @abs(p - a);
        const pb = @abs(p - b);
        const pc = @abs(p - c);
        return if (pa <= pb and pa <= pc) a else if (pb <= pc) b else c;
    }
};

/// Where picture `i` begins.
fn corner(m: Image, w: usize, h: usize, i: usize, name: []const u8) [2]usize {
    const across = m.w / w;
    if (across == 0 or (i / across + 1) * h > m.h) fail("{s} is too small for picture {d} of {d}x{d}", .{ name, i + 1, w, h });
    return .{ i % across * w, i / across * h };
}

fn letters(a: Allocator, out: *Bytes, m: Image, x0: usize, y0: usize, w: usize, h: usize) !void {
    for (y0..y0 + h) |y| for (0..w / 2) |i| {
        const pair = [2]u16{ m.at(x0 + i * 2, y)[0], m.at(x0 + i * 2 + 1, y)[0] };
        try out.append(a, @intCast((pair[0] + 8) / 17 | (pair[1] + 8) / 17 << 4));
    };
}

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const args = try init.minimal.args.toSlice(a);
    const name = args[1];
    const shape = std.meta.stringToEnum(atlas.Pack, name).?.shape();
    const cwd = std.Io.Dir.cwd();
    const source = try cwd.readFileAlloc(init.io, args[2], a, .unlimited);
    var out: Bytes = .empty;
    if (shape == .text) {
        var it = std.mem.tokenizeScalar(u8, source, '\n');
        while (it.next()) |l| if (l.len == 16 and std.mem.indexOfScalar(u8, l, ' ') == null) try out.appendSlice(a, l);
    } else {
        const m: Image = try .read(a, source, name);
        if ((shape == .color) != (m.n == 4)) fail("{s} has to be {s}", .{ name, if (shape == .color) "RGBA" else "gray" });
        switch (shape) {
            .text => unreachable,
            .color, .light => |t| for (0..t.n) |i| {
                const x, const y = corner(m, t.w, t.h, i, name);
                for (y..y + t.h) |row| try out.appendSlice(a, m.px[(row * m.w + x) * m.n ..][0 .. t.w * m.n]);
            },
            .letters => |t| for (0..t.n) |i| {
                const x, const y = corner(m, t.w, t.h, i, name);
                try letters(a, &out, m, x, y, t.w, t.h);
            },
            .words => |t| {
                var x: usize = 0;
                var y: usize = 0;
                for (t.list) |word| {
                    const w = word.cells * 16;
                    if (x + w > atlas.line_width) {
                        x = 0;
                        y += t.h;
                    }
                    if (x + w > m.w or y + t.h > m.h) fail("{s} is too small for {s}", .{ name, word.s });
                    try letters(a, &out, m, x, y, w, t.h);
                    x += w;
                }
            },
            // a table of all mixtures, then an index per pixel
            .mixed => |t| {
                var known: std.AutoArrayHashMapUnmanaged([4]u8, void) = .empty;
                var index: Bytes = .empty;
                for (0..t.n) |i| {
                    const x, const y = corner(m, t.w * 4, t.h, i, name);
                    for (y..y + t.h) |row| for (x..x + t.w) |col| {
                        var mix: [4]u8 = undefined;
                        for (&mix, 0..) |*v, layer| v.* = m.at(col + layer * t.w, row)[0] / 4;
                        const e = try known.getOrPut(a, mix);
                        try index.appendSlice(a, &std.mem.toBytes(std.mem.nativeToLittle(u16, @intCast(e.index))));
                    };
                }
                try out.appendSlice(a, &std.mem.toBytes(std.mem.nativeToLittle(u16, @intCast(known.count()))));
                for (known.keys()) |mix| try out.appendSlice(a, &mix);
                try out.appendSlice(a, index.items);
            },
        }
    }
    var file: std.Io.Writer.Allocating = try .initCapacity(a, 1 << 16);
    try file.writer.writeInt(u32, @intCast(out.items.len), .little);
    const c = try a.create(flate.Compress);
    c.* = try .init(&file.writer, try a.alloc(u8, flate.max_window_len), .zlib, .best);
    try c.writer.writeAll(out.items);
    try c.finish();
    try cwd.writeFile(init.io, .{ .sub_path = args[3], .data = file.written() });
}
