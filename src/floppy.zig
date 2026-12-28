// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! What `crt84` draws with: the screen of an amber monitor, dot by dot, the letters
//! from its ROM, a diskette with its tracks and sectors, and the glass in front of
//! it all. Kitty gets four dots per cell, quarter blocks have two.

const std = @import("std");
const light = @import("light.zig");
const rom = @import("rom.zig");
const tube = @import("tube.zig");
const text = @import("text.zig");
const Canvas = light.Canvas;
const V = light.V;
const splat = light.splat;
const rgb = @import("theme.zig").rgb;
const Error = text.Error;

/// How bright a dot is. Above `on` the phosphor turns pale.
pub const off = 0.12;
pub const low = 0.26;
pub const mid = 0.5;
pub const on = 0.86;
pub const hot = 1.5;
const most = 2.2;

const ramp = [_]struct { f32, text.Rgb }{
    .{ 0, rgb(0, 0, 0) },
    .{ off, rgb(48, 25, 2) },
    .{ low, rgb(104, 57, 5) },
    .{ mid, rgb(174, 104, 10) },
    .{ on, rgb(232, 154, 22) },
    .{ hot, rgb(255, 208, 84) },
    .{ most, rgb(255, 230, 172) },
};

/// The light it takes for the canvas to show that much.
fn phosphor(v: f32) V {
    for (ramp[1..], ramp[0 .. ramp.len - 1]) |b, a| if (v <= b[0] or b[0] == most) {
        const c = light.mix(light.hue(a[1]), light.hue(b[1]), (v - a[0]) / (b[0] - a[0]));
        return -@log(splat(1) - @min(c, splat(0.97))) / splat(1.5);
    };
    unreachable;
}

/// Four by four, for grays that are none.
pub fn bayer(x: usize, y: usize) f32 {
    return @floatCast(@import("kitty.zig").bayer[y & 3][x & 3] / 16);
}

fn f(v: anytype) f32 {
    return @floatFromInt(v);
}

fn whole(v: f32) i32 {
    return @intFromFloat(@round(v));
}

pub const Screen = struct {
    a: std.mem.Allocator,
    w: usize,
    h: usize,
    /// How much higher than wide a dot is.
    tall: f32,
    /// Room for lines of text next to the diskette. Without it three words have to do.
    fine: bool,
    dots: []f32,

    pub fn init(c: Canvas) Error!Screen {
        const k = scale(c);
        const w = c.w / k;
        const h = c.h / k;
        const dots = try c.a.alloc(f32, w * h);
        @memset(dots, 0);
        return .{ .a = c.a, .w = w, .h = h, .tall = c.sx / c.sy, .fine = h >= 60, .dots = dots };
    }

    fn scale(c: Canvas) usize {
        return if (c.sx >= 4) 2 else 1;
    }

    /// Lights one dot, never dims it.
    fn lit(s: Screen, x: i32, y: i32, v: f32) void {
        if (x < 0 or y < 0 or x >= s.w or y >= s.h) return;
        const p = &s.dots[@as(usize, @intCast(y)) * s.w + @as(usize, @intCast(x))];
        p.* = @max(p.*, v);
    }

    pub fn box(s: Screen, x0: i32, y0: i32, x1: i32, y1: i32, v: f32) void {
        const from: usize = @intCast(std.math.clamp(x0, 0, @as(i32, @intCast(s.w))));
        const to: usize = @intCast(std.math.clamp(x1, @as(i32, @intCast(from)), @as(i32, @intCast(s.w))));
        var y = @max(0, y0);
        while (y < @min(y1, @as(i32, @intCast(s.h)))) : (y += 1) @memset(s.dots[@as(usize, @intCast(y)) * s.w ..][from..to], v);
    }

    /// Only some of the dots, evenly spread.
    pub fn shade(s: Screen, x0: i32, y0: i32, x1: i32, y1: i32, part: f32, v: f32) void {
        var y = @max(0, y0);
        while (y < y1) : (y += 1) {
            var x = @max(0, x0);
            while (x < x1) : (x += 1) if (bayer(@intCast(x), @intCast(y)) < part) s.lit(x, y, v);
        }
    }

    pub const Ink = struct {
        v: f32 = on,
        kx: usize = 1,
        ky: usize = 1,
        /// Dark letters on whatever is there.
        dark: bool = false,

        pub fn of(v: f32, k: usize) Ink {
            return .{ .v = v, .kx = k, .ky = k };
        }
    };

    pub fn write(s: Screen, x: i32, y: i32, o: Ink, said: []const u8) void {
        for (said, 0..) |ch, i| {
            for (rom.glyph(ch), 0..) |line, gy| for (0..rom.size) |gx| {
                if (line >> @intCast(7 - gx) & 1 == 0) continue;
                const px = x + @as(i32, @intCast((i * rom.size + gx) * o.kx));
                const py = y + @as(i32, @intCast(gy * o.ky));
                for (0..o.ky) |dy| for (0..o.kx) |dx| {
                    const to_x = px + @as(i32, @intCast(dx));
                    const to_y = py + @as(i32, @intCast(dy));
                    if (o.dark) s.box(to_x, to_y, to_x + 1, to_y + 1, 0.07) else s.lit(to_x, to_y, o.v);
                };
            };
        }
    }

    pub fn print(s: Screen, x: i32, y: i32, o: Ink, comptime form: []const u8, args: anytype) Error!void {
        s.write(x, y, o, try text.fmt(s.a, form, args));
    }

    /// Blocks in a row: done, the one that is being worked on, still to do.
    pub fn bar(s: Screen, x: i32, y: i32, wide: usize, part: f32, v: f32) void {
        const n = wide / 6;
        const at: usize = @intFromFloat(std.math.clamp(part, 0, 1) * f(n));
        for (0..n) |i| {
            const from = x + @as(i32, @intCast(i * 6));
            s.shade(from, y, from + 5, y + 8, if (i < at) 1 else if (i == at) 0.55 else 0.13, if (i < at) v else if (i == at) hot else mid);
        }
    }

    // -- the picture --------------------------------------------------------

    /// Every dot leaves a dark line below it, and its light spills into the glass.
    pub fn glass(s: Screen, c: Canvas) std.mem.Allocator.Error!void {
        var table: [256]V = undefined;
        for (&table, 0..) |*to, i| to.* = phosphor(f(i) / 255 * most);
        const k = scale(c);
        for (0..s.h * k) |y| {
            const gap: V = splat(if (k > 1 and y % k == k - 1) 0.42 else 1);
            const from = s.dots[y / k * s.w ..][0..s.w];
            for (c.row(y)[0 .. s.w * k], 0..) |*to, x| {
                const v = from[x / k];
                if (v > 0) to.* = table[@intFromFloat(@min(1, v / most) * 255)] * gap;
            }
        }
        if (k > 1) try shine(c);
    }
};

// -- the diskette ---------------------------------------------------------------------------

pub const tracks = 14;
pub const sectors = 9;
pub const all = tracks * sectors;

pub const Disk = struct {
    /// Its middle and its radius, in dots. The radius counts lines.
    x: f32,
    y: f32,
    r: f32,
    /// Turns since the beginning.
    turn: f32 = 0,
    /// The faster, the more it blurs.
    spin: f32 = 0,
    /// From the first one of the outermost track inwards.
    lit: *const [all]f32,
    /// Sectors nobody can read any more.
    bad: std.StaticBitSet(all) = .empty,
    /// The track the head is on.
    head: ?f32 = null,
    arm: f32 = mid,
    jacket: f32 = low,

    /// Half of the jacket, in lines.
    pub fn half(r: f32) f32 {
        return r * 1.08;
    }

    pub fn draw(d: Disk, s: Screen) void {
        const k = d.r / 62;
        const inner = d.r * 0.323;
        const pitch = (d.r - inner) / tracks;
        const gap: f32 = if (s.fine) 0.95 else 0;
        const seam: f32 = if (s.fine) 0.75 else 0.3;
        const reach = half(d.r) * s.tall;
        const from: usize = @intFromFloat(std.math.clamp(d.x - reach, 0, f(s.w)));
        const to: usize = @intFromFloat(std.math.clamp(d.x + reach + 1, 0, f(s.w)));
        for (0..s.h) |y| for (from..to) |x| {
            const dx = (f(x) + 0.5 - d.x) / s.tall;
            const dy = f(y) + 0.5 - d.y;
            const r = @sqrt(dx * dx + dy * dy);
            var v: f32 = 0;
            const q = (d.r - r) / pitch;
            if (q >= 0 and q < tracks) {
                const round = std.math.atan2(dy, dx) / std.math.tau - d.turn;
                const a = round - @floor(round);
                const u = a * sectors - @floor(a * sectors);
                const n = @as(usize, @intFromFloat(q)) * sectors + @min(sectors - 1, @as(usize, @intFromFloat(a * sectors)));
                if ((q - @floor(q)) * pitch <= pitch - gap and @min(u, 1 - u) * std.math.tau * r / sectors >= seam) {
                    v = if (d.bad.isSet(n)) (if ((x + y) & 1 == 0) hot else 0) else d.lit[n];
                    const sheen = a * 3 - @floor(a * 3);
                    if (d.spin > 0) v *= 1 - d.spin * 0.5 * sheen;
                }
            } else if (s.fine) {
                // the hub, and the hole that says where the first sector is
                if (@abs(r - 15 * k) < 0.6 or @abs(r - 10 * k) < 0.5) v = if (d.spin > 0) mid else low;
                const at = (0.14 + d.turn) * std.math.tau;
                const hx = dx - 17.5 * k * @cos(at);
                const hy = dy - 17.5 * k * @sin(at);
                if (hx * hx + hy * hy < 2.6 * k * k) v = mid;
            }
            if (v > 0) s.lit(@intCast(x), @intCast(y), v);
        };
        if (d.jacket > 0 and s.fine) d.cover(s);
        if (d.head) |track| {
            const x = whole(d.x + (d.r - (track + 0.5) * pitch) * s.tall);
            const y = whole(d.y);
            const end = whole(d.x + reach) - 1;
            if (!s.fine) return s.box(x - 1, y - 1, x + 2, y + 1, d.arm);
            s.box(x - 3, y - 4, end + 1, y + 5, 0);
            outline(s, x + 4, y - 3, end, y + 4, mid);
            s.box(x - 1, y - 3, x + 5, y + 4, d.arm);
            s.box(x + 9, y - 1, end, y + 2, low);
        }
    }

    /// The square it lives in, with the notch that lets it be written.
    fn cover(d: Disk, s: Screen) void {
        const h = half(d.r);
        const x0 = whole(d.x - h);
        const x1 = whole(d.x + h);
        const y0 = whole(d.y - h);
        const y1 = whole(d.y + h);
        outline(s, x0, y0, x1, y1, d.jacket);
        const n0 = y0 + whole(h * 0.37);
        const n1 = n0 + whole(h * 0.18);
        s.box(x1 - 4, n0, x1, n1, 0);
        s.box(x1 - 4, n0, x1, n0 + 1, d.jacket);
        s.box(x1 - 4, n1 - 1, x1, n1, d.jacket);
        s.box(x1 - 4, n0, x1 - 3, n1, d.jacket);
    }
};

fn outline(s: Screen, x0: i32, y0: i32, x1: i32, y1: i32, v: f32) void {
    s.box(x0, y0, x1, y0 + 1, v);
    s.box(x0, y1 - 1, x1, y1, v);
    s.box(x0, y0, x0 + 1, y1, v);
    s.box(x1 - 1, y0, x1, y1, v);
}

// -- the name -------------------------------------------------------------------------------

pub const Logo = struct {
    x: f32,
    y: usize,
    w: f32,
    t: f32 = 0,
    /// From the top: how far it is written, and how far its lines are held.
    written: f32 = 1,
    held: f32 = 1,
    name: f32 = on,
    x_: f32 = hot,

    const ratio: f32 = @floatCast(tube.wide / tube.tall);

    pub fn lines(w: f32, s: Screen) usize {
        return @intFromFloat(@max(1, @round(w / ratio / s.tall)));
    }

    /// As wide as it can be in so many lines.
    pub fn fit(w: f32, h: f32, s: Screen) f32 {
        return @min(w, h * ratio * s.tall);
    }

    pub fn draw(o: Logo, s: Screen) void {
        const n = lines(o.w, s);
        for (0..n) |i| {
            const q = (f(i) + 0.5) / f(n);
            if (q > o.written) break;
            const slit = for (tube.slits) |cut| {
                const d = @abs(q - @as(f32, @floatCast(cut[0] + cut[1] / 2)));
                if (d < @max(@as(f32, @floatCast(cut[1] / 2)), 0.5 / f(n))) break true;
            } else false;
            if (slit and n >= 14) continue;
            const away = slip(q, o.held, o.t) * o.w / 100;
            for (tube.letters, 0..) |letter, k| {
                var cuts: [8]f64 = undefined;
                const at = tube.crossings(letter, (1 - q) * tube.tall, &cuts);
                var c: usize = 0;
                while (c + 1 < at.len) : (c += 2) s.box(o.dot(at[c]) + whole(away), @intCast(o.y + i), o.dot(at[c + 1]) + whole(away), @intCast(o.y + i + 1), if (k == 3) o.x_ else o.name);
            }
        }
    }

    fn dot(o: Logo, x: f64) i32 {
        return whole(o.x + @as(f32, @floatCast(x / tube.wide)) * o.w);
    }
};

/// How far a line runs away, on a tube that is 100 wide. 0 when it is held.
fn slip(q: f32, held: f32, t: f32) f32 {
    if (q < held) return 0;
    const group = @floor(q * 9);
    return std.math.clamp((q - held) / 0.12 + 0.2, 0, 1) * (3 * @sin(q * 9.5 + t * 9) + 6 * @sin(group * 2.4 + @floor(t * 9)));
}

// -- the glass ------------------------------------------------------------------------------

/// A hot line that thins out towards its ends.
pub fn ray(c: Canvas, from: f32, to: f32, y: f32, v: f32) void {
    const m = (from + to) / 2;
    const col = phosphor(most) * splat(v);
    c.link(.{ from, y }, .{ m, y }, 0.17, splat(0), col);
    c.link(.{ m, y }, .{ to, y }, 0.17, col, splat(0));
}

/// Light that spills into the glass, near and far. Computed on a quarter of the
/// picture in each direction, where nobody can tell.
fn shine(c: Canvas) std.mem.Allocator.Error!void {
    const k = 4;
    const w = (c.w + k - 1) / k;
    const h = (c.h + k - 1) / k;
    const near = try c.a.alloc(V, w * h);
    const far = try c.a.alloc(V, w * h);
    const spare = try c.a.alloc(V, w * h);
    @memset(near, splat(0));
    for (0..c.h) |y| for (c.row(y), 0..) |v, x| {
        near[y / k * w + x / k] += @min(v, splat(1.6)) * splat(1.0 / @as(f32, k * k));
    };
    blur(near, spare, w, h, 1);
    @memcpy(far, near);
    for (0..2) |_| blur(far, spare, w, h, 4);
    for (0..c.h) |y| {
        // nothing may end at the edge of the picture
        const edge = @min(1, @min(c.uy(y), c.uh - c.uy(y)) / 1.5);
        const fy = @max(0, (f(y) + 0.5) / k - 0.5);
        const y0: usize = @min(h - 1, @as(usize, @intFromFloat(fy)));
        const y1 = @min(h - 1, y0 + 1);
        for (c.row(y), 0..) |*to, x| {
            const fx = @max(0, (f(x) + 0.5) / k - 0.5);
            const x0: usize = @min(w - 1, @as(usize, @intFromFloat(fx)));
            const x1 = @min(w - 1, x0 + 1);
            const side = @min(1, @min(c.ux(x), c.uw - c.ux(x)) / 1.5);
            var sum = splat(0);
            for ([_][]const V{ near, far }, [_]f32{ 0.16, 0.26 }) |from, part| {
                const a = light.mix(from[y0 * w + x0], from[y0 * w + x1], fx - @floor(fx));
                const b = light.mix(from[y1 * w + x0], from[y1 * w + x1], fx - @floor(fx));
                sum += light.mix(a, b, fy - @floor(fy)) * splat(part);
            }
            // below that the glass is really dark
            to.* += @max(splat(0), sum - splat(0.012)) * splat(edge * side);
        }
    }
}

/// The mean of everything `r` around, across and then down.
fn blur(px: []V, spare: []V, w: usize, h: usize, r: usize) void {
    const part = splat(1 / f(2 * r + 1));
    for (0..h) |y| {
        const row = px[y * w ..][0..w];
        var sum = splat(0);
        for (row[0..@min(w, r)]) |v| sum += v;
        for (0..w) |x| {
            if (x + r < w) sum += row[x + r];
            if (x > r) sum -= row[x - r - 1];
            spare[y * w + x] = sum * part;
        }
    }
    for (0..w) |x| {
        var sum = splat(0);
        for (0..@min(h, r)) |y| sum += spare[y * w + x];
        for (0..h) |y| {
            if (y + r < h) sum += spare[(y + r) * w + x];
            if (y > r) sum -= spare[(y - r - 1) * w + x];
            px[y * w + x] = @max(splat(0), sum * part);
        }
    }
}

const testing = std.testing;

fn lightOf(s: Screen) f32 {
    var out: f32 = 0;
    for (s.dots) |v| out += v;
    return out;
}

test "nothing leaves the screen, wherever it is drawn" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lit: [all]f32 = @splat(on);
    for ([_]?@import("kitty.zig").Cell{ null, .{ .w = 14, .h = 32 }, .{ .w = 5, .h = 11 } }) |cell| for ([_][2]usize{ .{ 44, 8 }, .{ 100, 15 } }) |z| {
        const c: Canvas = try .init(a, z[0], z[1], cell, true);
        const s: Screen = try .init(c);
        for ([_]f32{ -500, -3, 20, 900 }) |x| for ([_]f32{ -80, 10, 300 }) |y| {
            const d: Disk = .{ .x = x, .y = y, .r = f(s.h) * 0.46, .turn = x * 0.37, .spin = 1, .lit = &lit, .bad = .full, .head = 5 };
            d.draw(s);
            s.write(@intFromFloat(x), @intFromFloat(y), .of(hot, 3), "A:\\>");
            s.bar(@intFromFloat(x), @intFromFloat(y), 90, 0.5, on);
        };
        const logo: Logo = .{ .x = -40, .y = s.h - 3, .w = 700, .held = 0.3 };
        logo.draw(s);
        try s.glass(c);
        for (c.px) |v| try testing.expect(@reduce(.And, v >= splat(0)) and @reduce(.And, v < splat(20)));
    };
}

test "a sector that is written shows, and a line that is held stands still" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const c: Canvas = try .init(arena.allocator(), 100, 15, .{ .w = 14, .h = 32 }, true);
    var lit: [all]f32 = @splat(off);
    const before: Screen = try .init(c);
    const d: Disk = .{ .x = 68, .y = 68, .r = 62, .lit = &lit };
    d.draw(before);
    lit[0] = hot;
    const after: Screen = try .init(c);
    d.draw(after);
    try testing.expect(lightOf(after) > lightOf(before) + 20);
    for (0..50) |i| {
        const q = f(i) / 50;
        try testing.expect((slip(q, 0.5, 1.3) == 0) == (q < 0.5));
        try testing.expect(@abs(slip(q, 0, f(i) * 0.3)) < 10);
    }
}
