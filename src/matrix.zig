// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! The `matrix` theme: rain that knows something. Downloads fall as fast as the
//! line delivers, names decode while they arrive, and a white rabbit sits in the
//! rain. Every package makes it clearer, the hooks run beside it, and once all is
//! done it leaves through a hole, out of which comes the finale.
//!
//! Everything is made of characters with colors, so it needs no pictures.

const std = @import("std");
const Allocator = std.mem.Allocator;
const text = @import("text.zig");
const lines = @import("lines.zig");
const theme = @import("theme.zig");
const draw = @import("draw.zig");
const stages = @import("stages.zig");
const Ctx = draw.Ctx;
const List = draw.List;
const Rgb = text.Rgb;
const Error = text.Error;
const fmt = text.fmt;
const flt = text.flt;
const lerp = text.lerp;
const rgb = theme.rgb;
const reset = text.reset;
const noise = @import("bars.zig").noise;
const rabbit = @import("rabbit.zig");
const Rabbit = rabbit.Rabbit;

/// What the theme does on top of its picture. The first three are there from the start.
pub const Fx = struct {
    /// The white rabbit. Without it rain, list and finale have the picture for themselves.
    rabbit: bool = true,
    /// A cloudburst with the name in it before a run.
    burst: bool = true,
    /// A shock wave when all is done.
    wave: bool = true,
    /// Packages jump out of the list as sparks and lightning.
    bolts: bool = false,
    /// Time stands still while a snapshot is taken.
    freeze: bool = false,
    rockets: bool = false,
    /// Two pills beside the question.
    pills: bool = false,
};

pub const fps = 24;

pub const green = theme.matrix_green;
const pale = rgb(226, 255, 240);
const deep = rgb(10, 52, 38);
const ink = rgb(206, 222, 214);
const dim = rgb(104, 138, 124);
const faint = rgb(58, 82, 72);
const unlit = rgb(22, 34, 30);
const white: Rgb = .white;
const black: Rgb = .black;

fn smooth(a: f64, b: f64, v: f64) f64 {
    const t = text.clamp01((v - a) / (b - a));
    return t * t * (3 - 2 * t);
}

const letters = "ｱｲｳｴｵｶｷｸｹｺｻｼｽｾｿﾀﾁﾂﾃﾄﾅﾆﾇﾈﾉﾊﾋﾌﾍﾎﾏﾐﾑﾒﾓﾔﾕﾖﾗﾘﾙﾚﾛﾜﾝ";

/// Every cell changes its character at a quiet pace of its own.
fn kana(x: i64, y: i64, t: f64) []const u8 {
    const step = text.int(t * (1 + 3 * noise(x, y, 7)) + 9 * noise(y, x, 0));
    const i = text.idx(noise(x, y, step) * (letters.len / 3 - 1));
    return letters[i * 3 ..][0..3];
}

// -- a sheet of characters ------------------------------------------------------

const Cell = struct { s: []const u8 = " ", fg: Rgb = .black, bg: ?Rgb = null };

const Grid = struct {
    a: Allocator,
    w: usize,
    h: usize,
    c: []Cell,

    fn init(a: Allocator, w: usize, h: usize) Error!Grid {
        const c = try a.alloc(Cell, w * h);
        @memset(c, .{});
        return .{ .a = a, .w = w, .h = h, .c = c };
    }

    fn at(g: Grid, x: i64, y: i64) ?*Cell {
        if (x < 0 or y < 0 or x >= g.w or y >= g.h) return null;
        return &g.c[@as(usize, @intCast(y)) * g.w + @as(usize, @intCast(x))];
    }

    fn set(g: Grid, x: i64, y: i64, s: []const u8, c: Rgb) void {
        if (g.at(x, y)) |cell| cell.* = .{ .s = s, .fg = c };
    }

    /// `s` has to outlive the grid. Returns the column after it.
    fn write(g: Grid, x: usize, y: usize, s: []const u8, c: Rgb) usize {
        var i: usize = 0;
        var col = x;
        while (i < s.len) : (col += 1) {
            const n = text.next(s[i..]).len;
            g.set(@intCast(col), @intCast(y), s[i..][0..n], c);
            i += n;
        }
        return col;
    }

    /// The name itself is the bar: plain on the left, still code on the right.
    fn decode(g: Grid, x: usize, y: usize, s: []const u8, part: f64, t: f64, c: Rgb) usize {
        const n = text.clamp01(part) * flt(text.count(s));
        const known = text.idx(n);
        var i: usize = 0;
        var k: usize = 0;
        while (i < s.len) : (k += 1) {
            const len = text.next(s[i..]).len;
            const col: i64 = @intCast(x + k);
            if (k < known) {
                g.set(col, @intCast(y), s[i..][0..len], if (part >= 1) c else lerp(pale, c, (n - flt(k)) / 3));
            } else g.set(col, @intCast(y), kana(@intCast(k), @intCast(y + 40), t * 4), if (k == known) green else lerp(deep, green, 0.35));
            i += len;
        }
        return x + k;
    }

    fn rail(g: Grid, x: usize, y: usize, w: usize, part: f64) void {
        const head: usize = text.idx(text.halfEven(text.clamp01(part) * flt(w -| 1), 1));
        for (0..w) |i| g.set(@intCast(x + i), @intCast(y), if (i == head) "━" else "─", if (i == head) pale else if (i < head) lerp(deep, green, flt(i) / flt(@max(1, head))) else unlit);
    }

    /// Without what is empty at the end of a line.
    fn into(g: Grid, out: *List) Error!void {
        for (0..g.h) |y| {
            const row = g.c[y * g.w ..][0..g.w];
            var end = row.len;
            while (end > 0 and row[end - 1].bg == null and row[end - 1].s[0] == ' ') end -= 1;
            var b: text.Buf = .empty;
            try b.appendSlice(g.a, "   ");
            var fg: ?Rgb = null;
            var bg: ?Rgb = null;
            for (row[0..end]) |c| {
                if (!std.meta.eql(c.bg, bg)) {
                    if (c.bg) |v| try b.print(g.a, "\x1b[48;2;{d};{d};{d}m", .{ v.r, v.g, v.b }) else {
                        try b.appendSlice(g.a, reset);
                        fg = null;
                    }
                    bg = c.bg;
                }
                if (c.s[0] != ' ' and !std.meta.eql(fg, @as(?Rgb, c.fg))) {
                    try b.print(g.a, "{f}", .{c.fg});
                    fg = c.fg;
                }
                try b.appendSlice(g.a, c.s);
            }
            try b.appendSlice(g.a, reset);
            try out.append(g.a, b.items);
        }
    }
};

/// Cells a picture may be wide, without its margin.
fn span(x: Ctx) usize {
    return @min(96, x.cols -| 5);
}

// -- rain -------------------------------------------------------------------------

/// How far everything has fallen. It adds up, so the speed can change without a jump.
pub const Rain = struct {
    flow: f64 = 0,
    power: f64 = 0,
    at: ?f64 = null,

    /// `power` 0 to 1: how many columns fall, and how fast.
    fn go(r: *Rain, now: f64, power: f64) void {
        const dt = std.math.clamp(now - (r.at orelse now), 0, 0.25);
        if (r.at == null) r.power = power;
        r.at = now;
        r.power += (power - r.power) * @min(1, dt * 4);
        r.flow += dt * (0.35 + 1.3 * r.power);
    }
};

const Fall = struct { h: usize, t: f64, flow: f64, power: f64, light: f64 = 1, rare: Rgb };

fn rain(g: Grid, o: Fall) void {
    const h = flt(o.h);
    for (0..g.w) |ux| {
        const x: i64 = @intCast(ux);
        const live = smooth(0, 0.18, o.power - 0.92 * noise(x, 11, 0));
        if (live <= 0.02) continue;
        const tail = 4 + 7 * noise(x, 5, 0);
        const all = h + tail + 9 * noise(x, 3, 0);
        const fall = o.flow * (5 + 6 * noise(x, 2, 0)) + all * noise(x, 1, 0);
        const hue = if (noise(x, text.int(fall / all), 21) > 0.985) o.rare else green;
        for (0..o.h) |y| {
            const behind = @mod(fall, all) - flt(y);
            if (behind < 0 or behind >= tail) continue;
            const c = if (behind < 1) lerp(hue, pale, 0.8) else lerp(deep, hue, 0.75 * std.math.pow(f64, 1 - behind / tail, 1.3));
            g.set(x, @intCast(y), kana(x, @intCast(y), o.t), lerp(black, c, live * o.light));
        }
    }
}

// -- large characters ---------------------------------------------------------------

fn shape(ch: u8) ?[7]u5 {
    return switch (ch) {
        '0' => .{ 0b01110, 0b10001, 0b10011, 0b10101, 0b11001, 0b10001, 0b01110 },
        '1' => .{ 0b00100, 0b01100, 0b00100, 0b00100, 0b00100, 0b00100, 0b01110 },
        '2' => .{ 0b01110, 0b10001, 0b00001, 0b00110, 0b01000, 0b10000, 0b11111 },
        '3' => .{ 0b11110, 0b00001, 0b00001, 0b01110, 0b00001, 0b00001, 0b11110 },
        '4' => .{ 0b00010, 0b00110, 0b01010, 0b10010, 0b11111, 0b00010, 0b00010 },
        '5' => .{ 0b11111, 0b10000, 0b11110, 0b00001, 0b00001, 0b10001, 0b01110 },
        '6' => .{ 0b01110, 0b10000, 0b10000, 0b11110, 0b10001, 0b10001, 0b01110 },
        '7' => .{ 0b11111, 0b00001, 0b00010, 0b00100, 0b00100, 0b01000, 0b01000 },
        '8' => .{ 0b01110, 0b10001, 0b10001, 0b01110, 0b10001, 0b10001, 0b01110 },
        '9' => .{ 0b01110, 0b10001, 0b10001, 0b01111, 0b00001, 0b00001, 0b01110 },
        '.' => .{ 0, 0, 0, 0, 0, 0b11000, 0b11000 },
        'A' => .{ 0b01110, 0b10001, 0b10001, 0b11111, 0b10001, 0b10001, 0b10001 },
        'X' => .{ 0b10001, 0b10001, 0b01010, 0b00100, 0b01010, 0b10001, 0b10001 },
        'Y' => .{ 0b10001, 0b10001, 0b01010, 0b00100, 0b00100, 0b00100, 0b00100 },
        else => null,
    };
}

fn advance(ch: u8) usize {
    return if (ch == '.') 6 else 12;
}

fn wide(word: []const u8) usize {
    var n: usize = 0;
    for (word) |ch| n += advance(ch);
    return n -| 2;
}

const Bright = struct { x: i64, y: i64, nr: usize };

/// The cells of a word from column 0 on, `nr` counting its characters.
fn lit(a: Allocator, word: []const u8) Error![]const Bright {
    var out: std.ArrayList(Bright) = .empty;
    var x: usize = 0;
    for (word, 0..) |ch, nr| {
        for (shape(ch) orelse continue, 0..) |row, y| for (0..5) |i| {
            if (row >> @intCast(4 - i) & 1 == 0) continue;
            for (0..2) |k| try out.append(a, .{ .x = @intCast(x + 2 * i + k), .y = @intCast(y), .nr = nr });
        };
        x += advance(ch);
    }
    return out.items;
}

// -- the cloudburst before a run ------------------------------------------------------

pub const burst_seconds = 2.6;
pub const burst_rows = 9;

pub fn burstFits(x: Ctx) bool {
    return x.cols >= 56 and x.rows >= burst_rows + 4;
}

/// The name stays in the rain, its X strikes last, then everything is washed away.
pub fn burst(x: Ctx, t: f64) Error!List {
    const g: Grid = try .init(x.a, span(x), burst_rows);
    const hit = @exp(-std.math.pow(f64, (t - 1.3) / 0.12, 2));
    rain(g, .{ .h = g.h, .t = t * 2.2, .flow = t * 2, .power = smooth(0, 0.3, t) * (1 - smooth(2.2, burst_seconds, t)), .light = 0.5 + 0.5 * hit, .rare = x.k.p.pink });
    const left: i64 = @intCast((g.w - wide("YAYX")) / 2);
    for (try lit(x.a, "YAYX")) |c| {
        const cross = c.nr == 3;
        const col = left + c.x;
        const y = c.y + 1;
        const born = if (cross) 1.25 else 0.25 + 0.6 * noise(@divFloor(col, 2), 31, 0) + 0.02 * flt(y);
        const gone = 2.0 + 0.3 * noise(col, 41, 0) + 0.025 * flt(y);
        if (t >= born and t < gone) g.set(col, y, kana(col, y, t * 2.2), lerp(pale, if (cross) x.k.p.pink else green, (t - born) * 3));
    }
    var out: List = .empty;
    try g.into(&out);
    return out;
}

/// Two pills above the question. What yay asks stays as it is.
pub fn pills(x: Ctx) Error![]const u8 {
    const pill: []const u8 = if (x.px != null) "\u{e0b6}██\u{e0b4}" else "(██)";
    return fmt(x.a, "   {f}{s}" ++ reset ++ " {f}{s}" ++ reset ++ "     {f}{s}" ++ reset ++ " {f}{s}" ++ reset, .{
        x.k.p.pink, pill, ink, x.t("y  down the hole", "j  hinein"), x.k.p.cyan, pill, dim, x.t("n  all stays as it was", "n  alles bleibt, wie es war"),
    });
}

// -- the rabbit -------------------------------------------------------------------------

/// The one in the picture, and a small one for the end.
pub const Den = struct { rabbit: Rabbit, small: Rabbit };

const Pose = struct {
    /// Its corner in the picture, and the first row that hides it.
    x: i64 = 0,
    y: i64 = 0,
    below: i64 = 1 << 20,
    t: f64,
    /// 0 to 1: how much of it can be told from the rain.
    clear: f64 = 1,
    /// Seconds since the last package.
    since: f64 = 9,
    flash: f64 = 0,
    /// The run broke off.
    torn: bool = false,
};

/// Marks what it covers in `solid`.
fn portrait(g: Grid, x: Ctx, cols: usize, dots: []const rabbit.Dot, o: Pose, solid: []bool) void {
    const pink = x.k.p.pink;
    const blink = @mod(o.t, 4.3) < 0.14;
    const hot = @exp(-o.since * 3);
    for (dots, 0..) |d, i| {
        if (d.kind == .none) continue;
        const nx: i64 = @intCast(i % cols);
        const ny: i64 = @intCast(i / cols);
        const y = ny + o.y;
        if (y >= o.below) continue;
        const shift: i64 = if (o.torn) 3 + if (noise(@divFloor(ny, 2), 91, 0) > 0.45) text.int(noise(ny, 92, 0) * 13) - 6 else 0 else 0;
        const cell = g.at(nx + o.x + shift, y) orelse continue;
        const born = 0.08 + 0.84 * noise(nx, ny, 72);
        const there = smooth(born - 0.08, born + 0.08, o.clear);
        const v = @as(f64, d.light) * (0.92 + 0.16 * noise(nx, ny, text.int(o.t * 3)));
        var c = switch (d.kind) {
            .ear => lerp(lerp(black, pink, 0.4 + 0.75 * v), rgb(255, 225, 242), 0.7 * hot),
            .eye => if (blink) lerp(deep, green, 0.3) else pink,
            else => blk: {
                const shade = lerp(lerp(black, deep, 0.4 + v * 3), if (o.torn) pink else lerp(green, pale, 0.72), (v - 0.1) * 2.1);
                break :blk lerp(shade, white, (v - 0.4) * 1.6);
            },
        };
        if (o.clear < 1) c = lerp(c, white, 0.7 * @exp(-std.math.pow(f64, (o.clear - born) / 0.05, 2)));
        c = lerp(c, white, @min(0.8, o.flash * (0.12 + 1.1 * v)));
        if (there < 0.06) { // no more than a shadow in the rain
            cell.fg = lerp(cell.fg, black, 0.45);
            if (cell.s[0] == ' ') cell.* = .{ .s = kana(nx, ny, o.t * 0.7), .fg = lerp(black, deep, 0.5) };
            continue;
        }
        solid[(@intFromPtr(cell) - @intFromPtr(g.c.ptr)) / @sizeOf(Cell)] = true;
        const strong: f64 = if (d.kind == .eye and !blink) 1 else @min(0.8, 0.08 + 0.74 * v);
        cell.* = .{ .s = kana(nx, ny, o.t * 0.7), .fg = lerp(deep, c, there), .bg = lerp(black, c, strong * there) };
    }
}

/// Where the rabbit goes, and everything else comes from.
const Hole = struct {
    x: i64,
    y: i64,
    rx: f64,
    ry: f64,

    fn of(w: usize, rows: usize) Hole {
        return .{ .x = @intCast(w / 2), .y = if (rows > 15) 17 else 11, .rx = if (rows > 15) 19 else 13, .ry = if (rows > 15) 2.6 else 1.6 };
    }

    /// The far edge, or the near one, which hides what stands in the hole.
    fn edge(o: Hole, g: Grid, open: f64, t: f64, near: bool) void {
        if (open <= 0) return;
        const rx = o.rx * open;
        const high: i64 = text.int(o.ry) + 1;
        var y = -high;
        while (y <= high) : (y += 1) {
            if ((y > 0) != near) continue;
            var x = -text.int(rx) - 1;
            while (x <= text.int(rx) + 1) : (x += 1) {
                const r = std.math.hypot(flt(x) / rx, flt(y) / (o.ry * open));
                if (r > 1.08) continue;
                const rim = smooth(0.68, 1, r);
                const c = g.at(o.x + x, o.y + y) orelse continue;
                const beat = 0.75 + 0.25 * @sin(t * 1.7 - flt(x) * 0.18);
                const hue = lerp(lerp(black, deep, 0.35), if (near) green else lerp(deep, green, 0.55), rim * beat);
                c.* = .{ .s = kana(x, y, t * 0.6), .fg = hue, .bg = lerp(black, hue, 0.14 * rim) };
            }
        }
    }
};

const jump_from = 0.3;
/// When it is gone, and the rest begins.
const jump_to = 1.05;
/// The same without a rabbit.
const calm_to = 0.3;

/// Out of the crouch, over the picture and down into the hole.
fn jump(g: Grid, x: Ctx, den: *Den, keep: Allocator, hole: Hole, q: f64, t: f64, solid: []bool) Error!void {
    const r = &den.rabbit;
    const rows = flt(r.rows);
    const cx = flt(r.cols) / 2 + (flt(hole.x) - flt(r.cols) / 2) * q;
    const cy = rows * 0.55 + (flt(hole.y) + rows * 0.45 - rows * 0.55) * q * q * q - rows * 0.3 * @sin(std.math.pi * @min(1, q * 1.15));
    portrait(g, x, r.cols, try r.leap(keep, q * 1.05), .{
        .x = text.int(cx - flt(r.cols) / 2),
        .y = text.int(cy - rows / 2),
        .below = if (q > 0.45) hole.y + 1 else 1 << 20,
        .t = t,
    }, solid);
}

/// The side it shows, going back and forth.
fn swing(t: f64) f64 {
    return 0.55 - 0.45 * @cos(t * 0.5);
}

// -- lightning, rockets, shock wave ---------------------------------------------------------

const Bolt = struct { from: [2]i64, to: [2]i64, age: f64, seed: i64, big: bool };

/// A small one ends at the rabbit, lightning goes across it.
fn bolt(g: Grid, x: Ctx, h: i64, solid: []const bool, o: Bolt) void {
    if (o.age < 0 or o.age >= @as(f64, if (o.big) 0.42 else 0.2)) return;
    const n: usize = @max(1, @abs(o.from[0] - o.to[0]));
    const beat = text.int(o.age * 20);
    for (0..if (o.big) 3 else 1) |strand| {
        const hue = if (!o.big) green else if (strand == 1) x.k.p.cyan else x.k.p.pink;
        const c = lerp(lerp(white, hue, 0.25 + o.age * @as(f64, if (o.big) 2 else 4)), black, 0.35 * flt(strand) + o.age);
        const seed = o.seed + @as(i64, @intCast(strand)) * 7;
        var before = o.from[1];
        for (0..n + 1) |i| {
            const q = flt(i) / flt(n);
            const step: i64 = @intCast(i / 4);
            const a = noise(seed, step, beat);
            const stray = a + (noise(seed, step + 1, beat) - a) * flt(i % 4) / 4 - 0.5;
            const y = text.int(text.halfEven(flt(o.from[1]) + flt(o.to[1] - o.from[1]) * q + @sin(q * std.math.pi) * @as(f64, if (o.big) 7 else 1.2) * stray, 1));
            const col = if (o.from[0] > o.to[0]) o.from[0] - @as(i64, @intCast(i)) else o.from[0] + @as(i64, @intCast(i));
            if (!o.big and y >= 0 and y < h and col >= 0 and col < g.w and solid[@as(usize, @intCast(y)) * g.w + @as(usize, @intCast(col))]) break;
            if (y < h) g.set(col, y, if (y == before) "━" else if (y > before) "╱" else "╲", c);
            var k = @min(y, before) + 1;
            while (k < @max(y, before)) : (k += 1) if (k < h) g.set(col, k, "┃", c);
            before = y;
        }
    }
}

const rocket_count = 17;

/// They come out of the hole.
fn rockets(g: Grid, x: Ctx, h: usize, hole: Hole, t: f64, solid: []const bool) void {
    const hues = [5]Rgb{ green, x.k.p.pink, x.k.p.cyan, x.k.p.pink, green };
    const w = flt(g.w);
    for (0..rocket_count) |i| {
        const nr: i64 = @intCast(i);
        const hue = hues[i % hues.len];
        const cx = w * (0.08 + 0.84 * @mod(noise(nr, 82, 0) * 0.4 + flt(i) * 0.618, 1));
        const cy = 2.5 + 6 * noise(nr, 83, 0) * flt(h) / 21;
        const u = t - 0.02 - flt(i) * 0.2 - 0.12 * noise(nr, 81, 0);
        if (u < 0 or u >= 1.95) continue;
        if (u < 0.45) {
            for (0..7) |k| {
                const q = smooth(-0.1, 0.45, u - flt(k) * 0.02);
                if (u < flt(k) * 0.02) break;
                const x0 = flt(hole.x);
                spark(g, h, solid, text.int(x0 + (cx - x0) * q), text.int(flt(hole.y) + (cy - flt(hole.y)) * @sin(q * std.math.pi / 2)), t * 5, lerp(if (k == 0) pale else hue, black, flt(k) / 7));
            }
            continue;
        }
        const e = u - 0.45;
        for (0..54) |k| {
            const a = flt(k) * 2.399963;
            const v = (0.35 + 0.65 * @sqrt(noise(nr, @intCast(k), 84))) * 7.5;
            const flicker: f64 = if (noise(@intCast(k), text.int(t * 14), 0) > 0.7) 0.25 else 0;
            var lag: usize = 4;
            while (lag > 0) {
                lag -= 1;
                const q = @max(0, e - flt(lag) * 0.055);
                const r = v * (1 - @exp(-3.2 * q));
                const gone = std.math.pow(f64, e / 1.5, 1.4) + flt(lag) * 0.2 + flicker;
                if (gone < 1) spark(g, h, solid, text.int(cx + @cos(a) * r * 2.1), text.int(cy + @sin(a) * r + 2.6 * q * q), t * 3, lerp(lerp(white, hue, 0.25 + e * 2.4), black, gone));
            }
        }
    }
}

fn spark(g: Grid, h: usize, solid: []const bool, x: i64, y: i64, t: f64, c: Rgb) void {
    if (x < 0 or y < 0 or x >= g.w or y >= h) return;
    if (!solid[@as(usize, @intCast(y)) * g.w + @as(usize, @intCast(x))]) g.set(x, y, kana(x, y, t), c);
}

fn wave(g: Grid, h: usize, cx: f64, cy: f64, u: f64, solid: []const bool) void {
    for (0..h) |y| for (0..g.w) |x| {
        const behind = u * 95 - std.math.hypot(flt(x) - cx, 2.1 * (flt(y) - cy));
        if (behind < 0 or behind >= 11 or noise(@intCast(x), @intCast(y), 51) >= 0.9 - behind / 14) continue;
        spark(g, h, solid, @intCast(x), @intCast(y), u * 9, lerp(if (behind < 2) pale else green, black, behind / 11));
    };
}

// -- checks and downloads -------------------------------------------------------------------

/// Five locks, one after the other.
pub fn locks(x: Ctx, names: []const []const u8, pcts: []const usize) Error!List {
    var room: usize = 0;
    for (names) |n| room += text.count(n) + 2;
    const gap: usize = if (room + 3 * names.len + 5 < x.cols) 3 else 1;
    const g: Grid = try .init(x.a, x.cols -| 4, 1);
    var at: usize = 0;
    for (names, pcts) |n, p| {
        at = g.decode(at, 0, n, flt(p) / 100, flt(p) / 9, dim) + 1;
        at = g.write(at, 0, if (p >= 100) "◉" else "◌", if (p >= 100) green else faint) + gap;
    }
    var out: List = .empty;
    try g.into(&out);
    return out;
}

pub fn transfers(s: *stages.Download, x: Ctx, now: f64, final: bool) Error!List {
    const a = x.a;
    const v = try s.view(a);
    try s.sample(if (final) now + 1 else now, v);
    var out: List = .empty;
    const word = text.plural(v.all, x.t("package", "Paket"), x.t("packages", "Pakete"));
    if (final) {
        if (!s.got) return out;
        const el = @max(0.1, now - s.t0);
        const whole_run = v.pct >= 100;
        const peak = if (s.peak > 0) try fmt(a, " · {s} {s}", .{ x.t("peak", "Spitze"), try x.rate(s.peak) }) else "";
        try out.append(a, try fmt(a, "   {f}{s}" ++ reset ++ " {f}{d} {s} · {s} in {s}" ++ reset ++ " {s}" ++ reset, .{
            if (whole_run) green else x.k.tones.time,
            if (whole_run) "✓" else try fmt(a, "◌ {d} %", .{v.pct}),
            ink,
            v.all,
            word,
            try x.size(v.xfer),
            try text.mmss(a, el),
            try x.hl(try fmt(a, "· Ø {s}{s}", .{ try x.rate(v.xfer / el), peak }), x.k.tones.dim, x.k.tones.val),
        }));
        return out;
    }
    const w = span(x);
    const high: usize = if (x.rows >= 22) 9 else if (x.rows >= 14) 5 else 0;
    const list = @min(6, x.rows -| (high + 6));
    const g: Grid = try .init(a, w, high + 2 + list);
    const cur = if (s.samples.items.len > 0) s.samples.items[s.samples.items.len - 1] else 0;
    s.rain.go(now, if (!s.got) 0.12 else if (s.peak > 0) @max(0.1, 0.95 * cur / s.peak) else 0.4);
    rain(g, .{ .h = high, .t = now, .flow = s.rain.flow, .power = s.rain.power, .rare = x.k.p.pink });
    g.rail(0, high, w, flt(v.pct) / 100);
    if (!s.got) {
        _ = g.write(0, high + 1, x.t("Looking for a mirror …", "Verbindung zu den Spiegeln wird aufgebaut …"), dim);
        try g.into(&out);
        return out;
    }
    const all = if (v.pct > 0) v.xfer * 100 / flt(v.pct) else 0;
    var at = g.write(0, high + 1, if (all > 0) try fmt(a, "{s} {s} {s}", .{ try x.size(v.xfer), x.t("of", "von"), try x.size(all) }) else try x.size(v.xfer), dim);
    at = g.write(at + 2, high + 1, try x.rate(cur), green);
    if (w >= 64) {
        const right = try fmt(a, "{d}/{d} {s} · {s}{s}{s}", .{ v.done, v.all, word, x.t("", "noch "), v.eta, x.t(" left", "") });
        const from = w - text.count(right);
        if (from > at + 1) _ = g.write(from, high + 1, right, dim);
    }
    // unfinished ones first, so that the list never stands still
    const nw: usize = @min(34, w -| 22);
    var row: usize = 0;
    for ([_]bool{ false, true }) |ready| for (v.items) |d| {
        if ((d.pct >= 100) != ready or row == list) continue;
        const y = high + 2 + row;
        row += 1;
        _ = g.decode(0, y, try text.fit(a, d.name, nw), flt(d.pct) / 100, now, if (ready) dim else ink);
        const size = try x.size(d.xfer);
        _ = g.write(nw + 1 + (12 -| text.count(size)), y, size, faint);
        _ = g.write(nw + 15, y, if (ready) "✓" else try fmt(a, "{d:>3} %", .{d.pct}), if (ready) green else faint);
    };
    try g.into(&out);
    return out;
}

// -- installation, hooks and finale in one picture -------------------------------------------

/// What the picture remembers from one frame to the next.
pub const Show = struct {
    rain: Rain = .{},
    /// Runs like the clock, but stands still with the rain.
    t: f64 = 0,
    at: ?f64 = null,
    frozen: ?f64 = null,
    /// How clear the rabbit is. Small updates are done at once, it takes its time.
    clear: f64 = 0,
};

const still_seconds = 1.1;
/// How far the list reaches when it has the left side.
const list_cols = 44;

/// Rows of the picture that fit the window, null when there is no room for one.
pub fn pictureRows(x: Ctx) ?usize {
    if (x.k.fx.rabbit and x.rows >= 28 and span(x) >= 77) return 21; // with something beside it
    if (x.rows >= 18 and span(x) >= 44) return 13;
    return null;
}

/// How long the finale takes, 0 without one.
pub fn finale(fx: Fx) f64 {
    const long: f64 = if (fx.rockets) 6.7 else if (fx.wave) 3.4 else return 0;
    return if (fx.rabbit) long else long - (jump_to - calm_to);
}

/// Until then a finale does not let itself be cut short: the rabbit always gets into its hole.
pub fn landing(fx: Fx) f64 {
    return if (fx.rabbit) jump_to else 0;
}

/// What the run was about: the new kernel, else the first major update, else how much it was.
fn headline(s: *const stages.Forge, x: Ctx, run: *stages.Run) Error![2][]const u8 {
    for ([_]bool{ true, false }) |kernels| for (s.items.values()) |it| {
        if (it.kind == .remove) continue;
        if (if (kernels) !lines.isKernel(it.name) else !run.majors.contains(it.name)) continue;
        const v = bare((run.versions.get(it.name) orelse continue)[1]);
        if (v.len == 0) continue;
        return .{ v, try fmt(x.a, "{s} · {s}", .{ it.name, if (kernels) x.t("new kernel", "neuer Kernel") else x.t("major update", "großer Sprung") }) };
    };
    const n = s.items.count();
    return .{ try fmt(x.a, "{d}", .{n}), text.plural(n, x.t("package", "Paket"), x.t("packages", "Pakete")) };
}

/// "1:7.3.8.arch1-1" → "7.3.8"
fn bare(version: []const u8) []const u8 {
    const v = version[if (std.mem.indexOfScalar(u8, version, ':')) |c| c + 1 else 0..];
    var end: usize = 0;
    var groups: usize = 0;
    var i: usize = 0;
    while (groups < 3) : (groups += 1) {
        const from = i;
        while (i < v.len and std.ascii.isDigit(v[i])) i += 1;
        if (i == from) break;
        end = i;
        if (i == v.len or v[i] != '.') break;
        i += 1;
    }
    return v[0..end];
}

/// `bow`: seconds since everything was done. Null while something still works.
pub fn forge(s: *stages.Forge, x: Ctx, run: *stages.Run, now: f64, bow: ?f64) Error!List {
    const a = x.a;
    const rows = pictureRows(x) orelse 13;
    if (run.den == null or run.den.?.rabbit.rows != rows) {
        run.den = try run.keep.create(Den);
        run.den.?.* = .{ .rabbit = .size(rows), .small = .size(13) };
    }
    const den = run.den.?;
    const h = &den.rabbit;
    const fx = x.k.fx;
    const w = span(x);
    const g: Grid = try .init(a, w, rows + 2);
    const n = @max(1, s.n);
    var done: usize = 0;
    var last: ?struct { nr: usize, it: stages.Forge.Item } = null;
    var counts: std.EnumArray(lines.Kind, usize) = .initFill(0);
    for (s.items.keys(), s.items.values()) |nr, it| {
        const t1 = it.t1 orelse continue;
        done += 1;
        counts.getPtr(it.kind).* += 1;
        if (last == null or t1 >= last.?.it.t1.?) last = .{ .nr = nr, .it = it };
    }
    const cur = s.items.get(s.cur);
    const torn = bow != null and done < n;
    const part: f64 = if (cur) |it| (if (it.t1 != null) 0 else flt(it.pct) / 100) else 0;
    const frac = @min(1.0, (flt(done) + part) / flt(n));

    // time, which a snapshot may stop
    const show = &s.show;
    const dt = std.math.clamp(now - (show.at orelse now), 0, 0.25);
    show.at = now;
    const hooks: ?*stages.Hooks = if (s.after) |*k| k else null;
    if (fx.freeze and show.frozen == null and bow == null) if (hooks) |k| if (k.snapping()) {
        show.frozen = now;
    };
    const held = if (show.frozen) |since| now - since else null;
    const still = held != null and held.? < still_seconds;
    if (!still) show.t += dt;
    show.clear = if (bow != null) @min(1, frac) else @min(frac, show.clear + dt * 1.1);
    const calm = 1 - smooth(0.2, 1.6, bow orelse 0);
    if (!still) show.rain.go(now, 0.62) else show.rain.at = now;
    if (bow == null or calm > 0) rain(g, .{ .h = rows, .t = show.t, .flow = show.rain.flow, .power = 0.62 * calm, .light = if (still) 0.85 else 0.5 * calm, .rare = x.k.p.pink });

    var turn = swing(show.t);
    if (still) turn += (@as(f64, if (turn > 0.5) 0 else 1) - turn) * @sin(std.math.pi * smooth(0, still_seconds, held.?)); // only the camera moves
    if (bow) |f| turn += (1 - turn) * smooth(0, 0.25, f);
    const since = if (last) |l| now - l.it.t1.? else 9;
    const big = if (last) |l| l.it.kind != .remove and run.majors.contains(l.it.name) else false;
    const leaves = bow != null and !torn;
    const begins: f64 = if (fx.rabbit) jump_to else calm_to;
    const gone = leaves and bow.? >= begins;
    var hole: Hole = .of(w, rows);
    if (!fx.rabbit) hole.y = @intCast(rows); // everything comes from below then
    const open = if (leaves and fx.rabbit) smooth(0, 0.35, bow.?) else 0;
    const solid = try a.alloc(bool, g.c.len);
    @memset(solid, false);
    if (gone) {
        const f = bow.? - begins;
        if (fx.wave and f < 1.3) wave(g, rows, flt(hole.x), if (fx.rabbit) flt(hole.y) else flt(rows / 2), f, solid);
        if (fx.rockets) rockets(g, x, rows, hole, f, solid);
    }
    hole.edge(g, open, show.t, false);
    const dots: []const rabbit.Dot = if (!fx.rabbit) &.{} else try h.sit(run.keep, turn, !still and (since < 0.18 or @mod(show.t, 5.7) < 0.16));
    if (!fx.rabbit) {} else if (leaves and bow.? >= jump_from) {
        if (!gone) try jump(g, x, den, run.keep, hole, (bow.? - jump_from) / (jump_to - jump_from), show.t, solid);
    } else {
        var pose: Pose = .{ .t = show.t, .clear = @min(1, 0.1 + show.clear * 0.95), .since = since, .torn = torn, .y = if (leaves and bow.? > 0.12) 1 else 0 };
        if (fx.bolts and bow == null) pose.flash = @as(f64, if (big) 0.8 else 0.12) * @exp(-since * 9);
        portrait(g, x, h.cols, dots, pose, solid);
    }

    const side = if (fx.rabbit) h.cols + 3 else 0;
    const room = w -| side;
    const panel = room >= 28;
    if (panel and !leaves) {
        // the list pushes the rain aside
        const from = if (fx.rabbit) 2 * rows / 15 else 0;
        for (from..rows - from) |y| for (side -| 1..w) |cx| {
            const c = g.at(@intCast(cx), @intCast(y)).?;
            c.fg = lerp(c.fg, black, if (fx.rabbit) 0.72 else 0.8 * (1 - smooth(list_cols - 12, list_cols + 8, flt(cx))));
        };
        const top: usize = if (rows > 15) 2 else 0;
        const list = rows - top - @as(usize, if (rows > 15) 5 else 1);
        if (hooks) |k| {
            try hookList(g, x, k, side, top, list, room, show.t, now);
        } else try packageList(g, s, x, run, side, top, list, room, show.t);
    }
    if (bow == null and fx.bolts and !fx.rabbit) if (last) |l| { // out into the rain
        const list = rows - 1;
        const y = 1 + @min(list -| 2, @min(s.items.count(), list) -| 2);
        const to = text.int(noise(@intCast(l.nr), 95, 0) * flt(rows - 1));
        bolt(g, x, @intCast(rows), solid, .{ .from = .{ @intCast(@min(list_cols, w / 2)), @intCast(y) }, .to = .{ @intCast(w - 1), to }, .age = since, .seed = @intCast(l.nr), .big = big });
    };
    if (bow == null and fx.bolts) if (last) |l| for (dots, 0..) |d, i| if (d.kind == .ear) { // into the tip of an ear
        const list = rows - @as(usize, if (rows > 15) 7 else 1);
        const y = if (!panel) rows / 2 else @as(usize, if (rows > 15) 3 else 1) + @min(list -| 2, @min(s.items.count(), list) -| 2);
        bolt(g, x, @intCast(rows), solid, .{ .from = .{ @intCast(if (panel) side - 2 else w - 1), @intCast(y) }, .to = .{ @intCast(i % h.cols), @intCast(i / h.cols) }, .age = since, .seed = @intCast(l.nr), .big = big });
        break;
    };
    if (gone) {
        const what = try headline(s, x, run);
        const f = bow.? - begins - @as(f64, if (fx.rockets) 0.5 else 0.05);
        var word = what[0];
        while (wide(word) > w) word = word[0 .. std.mem.lastIndexOfScalar(u8, word, '.') orelse break];
        const y0: i64 = if (rows > 15 or !fx.rabbit) 2 else 0;
        if (wide(word) <= w) { // rises from below
            const x1: i64 = @intCast((w - wide(word)) / 2);
            for (try lit(a, word)) |c| {
                const u = f - 0.35 * noise(@divFloor(c.x, 2), 31, 0) - 0.05 * flt(6 - c.y);
                if (u <= 0) continue;
                const to = y0 + c.y;
                const y = to + text.int(flt(hole.y - to) * (1 - smooth(-0.15, 0.3, u)));
                g.set(x1 + c.x, y, kana(c.x, c.y, @min(3, f) * 0.5), lerp(pale, green, u * 2));
            }
            // a number cut short stands in full in the line below
            const said = if (word.len == what[0].len) what[1] else if (std.mem.indexOf(u8, what[1], " · ")) |dot| try fmt(a, "{s} {s}{s}", .{ what[1][0..dot], what[0], what[1][dot..] }) else what[1];
            const line = try text.fit(a, said, w);
            if (f > 0.7) _ = g.decode((w - text.count(line)) / 2, @intCast(y0 + @as(i64, if (y0 > 0) 8 else 7)), line, (f - 0.7) * 1.6, f, dim);
        }
        // it wants to know how it went
        const peek = if (fx.rabbit) smooth(0.95, 1.35, f) else 0;
        const up: i64 = if (rows > 15) 7 else 4;
        if (peek > 0) portrait(g, x, den.small.cols, try den.small.sit(run.keep, 0, false), .{
            .x = hole.x - @as(i64, @intCast(den.small.cols / 2)),
            .y = hole.y + 1 - text.int(flt(up) * peek),
            .below = hole.y + 1,
            .t = if (bow.? > 100) 1 else show.t, // the last picture has its eyes open
        }, solid);
    }
    hole.edge(g, open, show.t, true);

    const hooked = if (hooks) |k| k.part(now) else null;
    g.rail(0, rows, w, if (leaves) 1 else hooked orelse frac);
    try status(g, s, x, run, .{ .y = rows + 1, .done = done, .n = n, .counts = &counts, .panel = panel, .final = bow != null, .torn = torn, .still = still, .t = show.t, .now = now });
    var out: List = .empty;
    try g.into(&out);
    return out;
}

fn sq64(v: f64) f64 {
    return v * v;
}

const Status = struct { y: usize, done: usize, n: usize, counts: *const std.EnumArray(lines.Kind, usize), panel: bool, final: bool, torn: bool, still: bool, t: f64, now: f64 };

fn status(g: Grid, s: *stages.Forge, x: Ctx, run: *stages.Run, o: Status) Error!void {
    const a = x.a;
    const word = text.plural(o.n, x.t("package", "Paket"), x.t("packages", "Pakete"));
    if (o.final) {
        const tint = if (o.torn) x.k.p.pink else green;
        var at = g.write(0, o.y, if (o.torn) "✗" else "✓", tint) + 1;
        at = g.write(at, o.y, try fmt(a, "{d} {s} {d} {s}", .{ o.done, x.t("of", "von"), o.n, text.plural(o.n, x.t("package", "Paket"), x.t("packages", "Paketen")) }), ink) + 1;
        if (o.now - s.t0 >= 1) at = g.write(at, o.y, try fmt(a, "in {s}", .{try text.mmss(a, o.now - s.t0)}), ink) + 1;
        for (std.enums.values(lines.Kind)) |k| if (o.counts.get(k) > 0) {
            at = try more(g, a, at, o.y, dim, "· {d} {s}", .{ o.counts.get(k), stages.Forge.label(x, k) });
        };
        if (s.after) |k| at = try more(g, a, at, o.y, dim, "· {d} {s}", .{ k.hooks.items.len, text.plural(k.hooks.items.len, x.t("hook", "Hook"), x.t("hooks", "Hooks")) });
        if (o.torn) return;
        for (s.items.values()) |it| if (it.kind != .remove and lines.isKernel(it.name)) {
            _ = try more(g, a, at, o.y, x.k.p.pink, "· {s}", .{x.t("reboot recommended", "Neustart empfohlen")});
            break;
        };
        return;
    }
    if (s.after) |k| {
        const at = g.write(0, o.y, try fmt(a, "✓ {d} {s}", .{ o.done, word }), dim) + 2;
        if (o.still) {
            _ = g.write(at, o.y, x.t("◎ Snapshot. Time stands still.", "◎ Schnappschuss. Die Zeit steht."), pale);
        } else if (!o.panel and k.hooks.items.len > 0) {
            _ = g.write(at, o.y, try text.fit(a, k.hooks.items[k.hooks.items.len - 1].desc, g.w -| at), green);
        } else _ = g.write(at, o.y, x.t("Hooks are running", "Hooks laufen"), green);
        return;
    }
    if (s.n == 0) return;
    const at = g.write(0, o.y, try fmt(a, "{d}/{d} {s}", .{ @max(1, s.cur), o.n, word }), dim) + 2;
    if (o.panel) return;
    if (s.items.get(s.cur)) |it| _ = g.decode(at, o.y, try text.fit(a, it.name, g.w -| at), flt(it.pct) / 100, o.t, if (run.majors.contains(it.name)) x.k.p.pink else ink);
}

/// Appends if there is room for all of it.
fn more(g: Grid, a: Allocator, at: usize, y: usize, c: Rgb, comptime f: []const u8, args: anytype) Error!usize {
    const s = try fmt(a, f, args);
    return if (at + text.count(s) <= g.w) g.write(at, y, s, c) + 1 else at;
}

fn packageList(g: Grid, s: *const stages.Forge, x: Ctx, run: *stages.Run, side: usize, top: usize, high: usize, room: usize, t: f64) Error!void {
    _ = g.write(side, top, if (s.n == 0) "INSTALL" else try fmt(x.a, "INSTALL  {d}/{d}", .{ s.cur, s.n }), green);
    const all = s.items.values();
    const from = all.len -| (high - 1);
    for (all[from..], top + 1..) |it, y| {
        const major = it.kind != .remove and run.majors.contains(it.name);
        const now_on = it.t1 == null;
        _ = g.write(side, y, if (it.kind == .remove) "◦" else if (major) "◆" else "•", if (major) x.k.p.pink else green);
        const name = try text.fit(x.a, it.name, room - 2);
        const at = g.decode(side + 2, y, name, if (now_on) flt(it.pct) / 100 else 1, t, if (major) x.k.p.pink else if (now_on) ink else dim) + 2;
        const v = run.versions.get(it.name) orelse continue;
        if (!now_on and it.kind != .remove and at + text.count(v[1]) <= side + room) _ = g.write(at, y, v[1], if (major) lerp(black, x.k.p.pink, 0.6) else faint);
    }
}

fn hookList(g: Grid, x: Ctx, k: *stages.Hooks, side: usize, top: usize, high: usize, room: usize, t: f64, now: f64) Error!void {
    const all = k.hooks.items;
    var done: usize = 0;
    for (all) |h| done += @intFromBool(h.t1 != null);
    _ = g.write(side, top, try fmt(x.a, "HOOKS  {d}/{d}", .{ done, @max(k.n, all.len) }), green);
    const from = all.len -| (high - 1) / 2;
    var y = top + 2 - @intFromBool(high < 14);
    for (all[from..]) |*h| {
        if (y + 1 >= g.h - 2) break;
        const busy = h.t1 == null;
        const tint = if (h.failed) x.k.p.pink else if (busy) pale else green;
        _ = g.write(side, y, if (h.failed) "✗" else if (busy) "◌" else "◉", tint);
        const el = now - h.t0;
        const name = try text.fit(x.a, std.mem.trimEnd(u8, h.desc, ". …"), room - 2);
        _ = g.decode(side + 2, y, name, if (busy) el * 2.5 else 1, t, if (busy) ink else dim);
        if (busy) {
            const n = @min(30, room - 2);
            // nobody knows how long: the light runs to and fro
            g.rail(side + 2, y + 1, n, if (h.usual) |u| @min(0.97, el / @max(0.1, u)) else 0.5 - 0.5 * @cos(el * 2.4));
        } else {
            const said = try text.plain(x.a, try stages.Hooks.detail(x, h));
            _ = g.write(side + 2, y + 1, try text.fit(x.a, said, room - 2), faint);
            if (said.len == 0) y -= 1;
        }
        y += 2;
    }
}

// -- tests -------------------------------------------------------------------------------------

const testing = std.testing;

test "the number of a version" {
    for ([_][2][]const u8{ .{ "7.3.8.arch1-1", "7.3.8" }, .{ "1:26.2.0-1", "26.2.0" }, .{ "20261111-1", "20261111" }, .{ "3.8_a-1", "3.8" }, .{ "r42.abc", "" }, .{ "5.", "5" }, .{ "", "" } }) |c|
        try testing.expectEqualStrings(c[1], bare(c[0]));
}
