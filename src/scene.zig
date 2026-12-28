// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! A small stage for the setup: a real `Stream` plays part of the demo, and
//! what it writes lands in a window of a few lines instead of the terminal.

const std = @import("std");
const Allocator = std.mem.Allocator;
const text = @import("text.zig");
const demo = @import("demo.zig");
const kitty = @import("kitty.zig");
const stream = @import("stream.zig");
const Error = text.Error;
const Buf = text.Buf;

/// Understands exactly what `Stream` writes: whole styled lines, moving up, erasing.
pub const Mini = struct {
    gpa: Allocator,
    lines: std.ArrayList(Buf) = .empty,
    row: usize = 0,
    /// The next text replaces the line instead of continuing it.
    fresh: bool = true,

    pub fn deinit(m: *Mini) void {
        for (m.lines.items) |*l| l.deinit(m.gpa);
        m.lines.deinit(m.gpa);
    }

    pub fn clear(m: *Mini) void {
        m.cut(0);
        m.row = 0;
        m.fresh = true;
    }

    fn cut(m: *Mini, n: usize) void {
        while (m.lines.items.len > n) {
            var l = m.lines.pop().?;
            l.deinit(m.gpa);
        }
    }

    fn line(m: *Mini) Error!*Buf {
        while (m.lines.items.len <= m.row) try m.lines.append(m.gpa, .empty);
        const l = &m.lines.items[m.row];
        if (m.fresh) l.clearRetainingCapacity();
        m.fresh = false;
        return l;
    }

    /// Images go to `uploads`, they belong to the terminal and not to a line.
    pub fn write(m: *Mini, bytes: []const u8, a: Allocator, uploads: *Buf) Error!void {
        var i: usize = 0;
        while (i < bytes.len) {
            const rest = bytes[i..];
            switch (rest[0]) {
                '\r' => {
                    i += 1;
                    m.fresh = true;
                },
                '\n' => {
                    i += 1;
                    m.row += 1;
                    m.fresh = true;
                },
                0x1b => {
                    const n = text.escLen(rest);
                    i += n;
                    if (n < 3) continue;
                    if (rest[1] == '_') {
                        try uploads.appendSlice(a, rest[0..n]);
                        continue;
                    }
                    if (rest[1] != '[') continue;
                    switch (rest[n - 1]) {
                        'm' => try (try m.line()).appendSlice(m.gpa, rest[0..n]),
                        'A' => m.row -|= std.fmt.parseInt(usize, rest[2 .. n - 1], 10) catch 1,
                        'B' => m.row += std.fmt.parseInt(usize, rest[2 .. n - 1], 10) catch 1,
                        'J' => {
                            m.cut(m.row);
                            m.fresh = true;
                        },
                        'K' => m.fresh = true,
                        else => {},
                    }
                },
                else => {
                    const n = text.next(rest).len;
                    i += n;
                    if (rest[0] >= 0x20) try (try m.line()).appendSlice(m.gpa, rest[0..n]);
                },
            }
        }
    }

    /// The last `room` lines, as a terminal of that height would show them.
    pub fn tail(m: *const Mini, room: usize) []const Buf {
        var end = m.lines.items.len;
        while (end > 0 and text.width(m.lines.items[end - 1].items) == 0) end -= 1;
        return m.lines.items[end -| room..end];
    }
};

pub const Scene = struct {
    gpa: Allocator,
    which: demo.Scene,
    px: ?*kitty.Pixels,
    o: stream.Options,
    /// Holds the tape.
    arena: std.heap.ArenaAllocator,
    pieces: []const demo.Piece = &.{},
    at: usize = 0,
    due: f64 = 0,
    s: ?*stream.Stream = null,
    screen: Mini,
    /// How often it has started, for whoever wants to change something in between.
    rounds: usize = 0,

    /// Rest on the last picture before it starts over.
    const pause = 2.5;

    pub fn init(gpa: Allocator, px: ?*kitty.Pixels, which: demo.Scene, o: stream.Options) Scene {
        return .{ .gpa = gpa, .which = which, .px = px, .o = o, .arena = .init(gpa), .screen = .{ .gpa = gpa } };
    }

    pub fn deinit(sc: *Scene) void {
        if (sc.s) |s| s.destroy();
        sc.screen.deinit();
        sc.arena.deinit();
    }

    fn start(sc: *Scene, now: f64, a: Allocator, uploads: *Buf) Error!void {
        if (sc.s) |s| s.destroy();
        sc.s = null;
        sc.screen.clear();
        _ = sc.arena.reset(.retain_capacity);
        const cut = try demo.scene(sc.arena.allocator(), sc.o.lang, sc.o.cols, sc.which, sc.o.theme);
        sc.o.now = now;
        const s = try stream.Stream.create(sc.gpa, sc.px, sc.o);
        sc.s = s;
        for (cut.pieces[0..cut.before]) |p| try sc.screen.write(try s.feed(p.bytes, now), a, uploads);
        sc.screen.clear();
        if (sc.which == .begin) try sc.screen.write(try s.opening(demo.command(sc.o.lang), true, true, now), a, uploads);
        sc.pieces = cut.pieces[cut.before..];
        sc.at = 0;
        sc.due = now + @as(f64, if (sc.which == .begin) 3 else 0);
        sc.rounds += 1;
    }

    /// The next `play` starts from the beginning.
    pub fn over(sc: *const Scene, now: f64) bool {
        return sc.s == null or sc.at == sc.pieces.len and now >= sc.due;
    }

    /// Everything that is due by `now`.
    pub fn play(sc: *Scene, now: f64, a: Allocator, uploads: *Buf) Error!void {
        if (sc.over(now)) try sc.start(now, a, uploads);
        if (now - sc.due > 0.5) sc.due = now; // nobody was watching
        const s = sc.s.?;
        while (sc.at < sc.pieces.len and now >= sc.due) {
            const p = sc.pieces[sc.at];
            try sc.screen.write(try s.feed(p.bytes, @max(now, sc.due)), a, uploads);
            sc.at += 1;
            sc.due += p.pause;
            if (sc.at < sc.pieces.len) continue;
            if (sc.which != .manifest) {
                s.mortal = sc.which == .fall;
                try sc.screen.write(try s.finish(now), a, uploads);
                try sc.screen.write(try s.close(@intFromBool(sc.which == .fall), now), a, uploads);
            }
            sc.due = now + pause + if (s.bow) |b| b.end else 0;
        }
        try sc.screen.write(if (s.bow != null) (try s.encore(0, now, false)).? else try s.tick(now), a, uploads);
    }
};

const testing = std.testing;

test "the small screen follows a stream" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var up: Buf = .empty;
    var m: Mini = .{ .gpa = testing.allocator };
    defer m.deinit();
    try m.write("one\r\n\x1b[1mtwo\x1b[0m\r\nthree\r\n", a, &up);
    try testing.expectEqual(3, m.tail(9).len);
    try testing.expectEqualStrings("three", m.tail(1)[0].items);
    try m.write("\x1b[2A\r\x1b[J\x1b_Ga=T;x\x1b\\four\rfive\r\n", a, &up);
    try testing.expectEqual(2, m.tail(9).len);
    try testing.expectEqualStrings("five", m.tail(9)[1].items);
    try testing.expectEqualStrings("\x1b_Ga=T;x\x1b\\", up.items);
}

test "every scene plays in every size and starts over" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]@FieldType(stream.Options, "theme"){ .mohawk_ii, .matrix, .nachleuchten, .boss_hp, .railgun, .thermoptik, .crt84 }) |theme| for (std.enums.values(demo.Scene)) |which| for ([_][2]usize{ .{ 56, 5 }, .{ 76, 12 }, .{ 76, 15 } }) |z| {
        const all: @FieldType(stream.Options, "fx") = .{ .matrix = .{ .rabbit = z[1] != 12, .bolts = true, .freeze = true, .rockets = true, .pills = true }, .nachleuchten = .{ .rain = true, .traffic = true }, .boss_hp = .{ .phantoms = true, .messages = true }, .railgun = .{ .mrsi = true, .mach = true } };
        var sc: Scene = .init(testing.allocator, null, which, .{ .theme = theme, .fx = all, .cols = z[0] + 1, .rows = z[1] + 3, .lang = .de });
        defer sc.deinit();
        var now: f64 = 0;
        var most: usize = 0;
        while (sc.rounds < 2) : (now += 0.05) {
            var up: Buf = .empty;
            try sc.play(now, arena.allocator(), &up);
            most = @max(most, sc.screen.tail(99).len);
            try testing.expect(now < 60);
        }
        try testing.expect(most >= @as(usize, if (which == .begin or which == .fall) 1 else 3));
    };
}
