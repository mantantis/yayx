// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! The `crt84` theme: an amber personal computer of 1984. It counts its memory,
//! writes the downloads to a diskette, and every package gets sectors of its own, the
//! kernel those of the boot sector. The hooks verify it track by track, and then the
//! machine starts from what it has just written. A sector that cannot be read went wrong.

const std = @import("std");
const text = @import("text.zig");
const lines = @import("lines.zig");
const theme = @import("theme.zig");
const draw = @import("draw.zig");
const stages = @import("stages.zig");
const reel = @import("reel.zig");
const light = @import("light.zig");
const floppy = @import("floppy.zig");
const matrix = @import("matrix.zig");
const Ctx = draw.Ctx;
const List = draw.List;
const Rgb = text.Rgb;
const Error = text.Error;
const Screen = floppy.Screen;
const fmt = text.fmt;
const flt = text.flt;
const rgb = theme.rgb;
const reset = text.reset;
const both = reel.both;
const off = floppy.off;
const low = floppy.low;
const mid = floppy.mid;
const on = floppy.on;
const hot = floppy.hot;

/// What the theme does on top of its picture.
pub const Fx = struct {
    /// It counts its memory before a run.
    memory: bool = true,
    /// A new kernel takes over the screen when it gets its track.
    sector: bool = true,
    /// It starts anew when everything is done.
    reboot: bool = true,
    /// Whose machine it is, in the last picture.
    logo: bool = true,
};

const ink = rgb(240, 214, 170);
const dim = rgb(176, 128, 64);
const faint = rgb(112, 80, 40);
const look: reel.Look = .{ .hot = theme.crt_amber, .glow = theme.crt_glow, .done = theme.crt_amber, .loud = theme.crt_glow, .ink = ink, .dim = dim, .faint = faint, .bar = &blocks };

fn blocks(x: Ctx, cells: usize, part: f64) Error![]const u8 {
    var b: text.Buf = .empty;
    try @import("bars.zig").sectors(&b, x.a, cells, part);
    return b.items;
}

/// What a stage remembers from one frame to the next.
pub const Clock = struct {
    at: ?f64 = null,
    t: f64 = 0,
    /// pacman counts in whole percent, a head does not.
    way: f64 = 0,
    turn: f64 = 0,
    speed: f64 = 0.3,
    head: f64 = 0,
    /// Packages that have been on the screen, and the last one that took it over.
    seen: usize = 0,
    boot: ?struct { name: []const u8, t0: f64 } = null,

    /// `speed`: turns per second. Not more than half a sector per picture, or it seems to stand.
    fn go(s: *Clock, now: f64, speed: f64) f64 {
        const dt = std.math.clamp(now - (s.at orelse now), 0, 0.25);
        s.at = now;
        s.t += dt;
        s.speed += (@min(speed, 1.1) - s.speed) * @min(1, dt * 3);
        s.turn = @mod(s.turn + dt * s.speed, 1);
        return dt;
    }

    fn follow(s: *Clock, goal: f64, dt: f64) void {
        s.way = @max(s.way, s.way + (goal - s.way) * @min(1, dt * 7));
    }

    fn seek(s: *Clock, track: f64, dt: f64) f32 {
        s.head += (track - s.head) * @min(1, dt * 14);
        return @floatCast(s.head);
    }
};

// -- the screen -------------------------------------------------------------------------------

/// The diskette on the left, what is said about it on the right.
const View = struct {
    c: light.Canvas,
    s: Screen,
    /// Where the diskette is, and how much of it there is room for.
    x: f32,
    r: f32,
    /// The panel, in dots.
    left: i32,
    wide: usize,
    h: i32,

    fn init(x: Ctx, rows: usize) Error!View {
        var c = try reel.canvas(x, rows, true);
        c.pure = true;
        const s: Screen = try .init(c);
        const w: f32 = @floatFromInt(s.w);
        const h: f32 = @floatFromInt(s.h);
        const full = h * s.tall;
        // the words come first, a narrow window sees only the half with the head
        const shown = std.math.clamp(w - @as(f32, if (s.fine) 260 else 138), full / 2, full);
        const left: i32 = @intFromFloat(shown + @as(f32, if (s.fine) 9 else 5));
        return .{ .c = c, .s = s, .x = shown - full / 2, .r = if (s.fine) (h / 2 - 1) / floppy.Disk.half(1) else h / 2 - 0.5, .left = left, .wide = s.w -| @as(usize, @intCast(left)) -| 1, .h = @intCast(s.h) };
    }

    fn finish(v: View, x: Ctx, out: *List, final: bool) Error!void {
        try v.s.glass(v.c);
        try reel.develop(v.c, x, out, final);
    }

    fn disk(v: View, lit: *const [floppy.all]f32, clock: *const Clock) floppy.Disk {
        return .{ .x = v.x, .y = @as(f32, @floatFromInt(v.s.h)) / 2, .r = v.r, .turn = @floatCast(clock.turn), .lit = lit };
    }

    /// Characters in a line of the panel.
    fn chars(v: View) usize {
        return v.wide / 8;
    }

    /// The largest letters that so many of fit into the panel.
    fn largest(v: View, n: usize, max: usize) usize {
        return std.math.clamp(v.wide / (8 * @max(1, n)), 1, max);
    }

    fn title(v: View, l: []const u8, r: []const u8) void {
        const end = v.left + @as(i32, @intCast(v.wide));
        v.s.box(v.left, 1, end, 11, on);
        v.s.write(v.left + 4, 2, .{ .dark = true }, l[0..@min(l.len, v.chars() -| 1)]);
        if (l.len + r.len + 2 <= v.chars()) v.s.write(end - 4 - @as(i32, @intCast(8 * r.len)), 2, .{ .dark = true }, r);
    }

    /// Without dots for more: up to three words, the most important one on top.
    fn words(v: View, said: []const struct { []const u8, f32 }) void {
        const n = @min(said.len, @as(usize, @intCast(@divFloor(v.h + 2, 10))));
        const top = @divFloor(v.h - @as(i32, @intCast(n * 10)) + 3, 2);
        for (said[0..n], 0..) |w, i| v.s.write(v.left, top + @as(i32, @intCast(i * 10)), .{ .v = w[1] }, w[0][0..@min(w[0].len, v.chars())]);
    }
};

/// As it would be called on a diskette: no more than eight characters.
fn dosName(a: std.mem.Allocator, name: []const u8, most: usize) Error![]const u8 {
    var b: text.Buf = .empty;
    for (name) |ch| {
        if (b.items.len == most) break;
        if (std.ascii.isAlphanumeric(ch) or ch == '-' or ch == '_') try b.append(a, std.ascii.toUpper(ch));
    }
    return b.items;
}

/// Tracks have their marks: no two sectors are equally bright.
fn grain(n: usize) f32 {
    return 0.8 + 0.25 * @as(f32, @floatCast(@import("bars.zig").noise(@intCast(n), 3, 7)));
}

/// A sector without anything in it.
fn blank(n: usize) f32 {
    return if ((n / floppy.sectors + n % floppy.sectors) % 2 == 0) 0.10 else 0.15;
}

const nothing: [floppy.all]f32 = blk: {
    var out: [floppy.all]f32 = undefined;
    for (&out, 0..) |*v, n| v.* = blank(n);
    break :blk out;
};

// -- before a run -------------------------------------------------------------------------------

pub const memory_seconds = 2.3;

pub fn memoryFits(x: Ctx) bool {
    return (reel.pictureRows(x) orelse return false) + 4 <= x.rows;
}

/// It counts what it has, looks for a drive, and somebody puts a diskette in.
pub fn opening(x: Ctx, t: f64) Error!List {
    var out: List = .empty;
    const v: View = try .init(x, reel.pictureRows(x) orelse return out);
    const s = v.s;
    const size = if (x.k.memory > 0) x.k.memory else 640; // ought to be enough
    const part = text.clamp01(t / 1.3);
    const digits = std.fmt.count("{d}", .{size});
    const kernel = matrix.bare(x.k.kernel);
    // in steps, as it always did, and with all of its zeros
    const counted: u64 = @intFromFloat(flt(size) * @floor(part * 40) / 40);
    const number = try std.fmt.allocPrint(x.a, "{d:0>[1]}", .{ counted, digits });
    const slide = light.smooth(1.35, 1.95, @floatCast(t));
    if (!s.fine) {
        const k: usize = if (8 * (digits + 3) <= s.w) 1 else 0;
        if (k > 0) try s.print(1, 1, .of(hot, 1), "{s} KB{s}", .{ number, if (part == 1 and 8 * (digits + 6) <= s.w) " OK" else "" });
        if (v.h >= 20 and part == 1) try s.print(1, 11, .of(mid, 1), "LINUX {s}", .{kernel});
        if (v.h >= 30 and slide > 0) try s.print(1, 21, .of(on, 1), "DRIVE A: {s}", .{if (slide >= 1) "READY" else "..."});
        try v.finish(x, &out, false);
        return out;
    }
    const w: f32 = @floatFromInt(s.w);
    const k = std.math.clamp(s.w * 2 / 3 / (8 * digits), 1, @as(usize, if (v.h >= 100) 4 else 3));
    const from: i32 = @divFloor(v.h * 26, 100);
    s.write(3, 3, .of(on, 1), "YAYX PERSONAL COMPUTER");
    if (from >= 26) s.write(3, 13, .of(mid, 1), "ROM BIOS 1.0  (C) 1984");
    if (part < 1) { // what stood there a moment ago
        const before: u64 = @intFromFloat(flt(size) * @max(0, @floor(part * 40) - 1) / 40);
        s.write(3, from, .of(off, k), try std.fmt.allocPrint(x.a, "{d:0>[1]}", .{ before, digits }));
    }
    s.write(3, from, .of(if (part < 1) on else hot, k), number);
    const right: i32 = @intCast(3 + 8 * k * digits + 6);
    const down = from + @as(i32, @intCast(8 * k));
    s.write(right, down - 9, .of(on, 1), if (part < 1) "KB" else "KB OK");
    const Row = struct { f64, []const u8, []const u8, f32 };
    const insert = if (s.w >= 3 + 30 * 8) "INSERT DISKETTE" else "INSERT DISK";
    const rows = [_]Row{
        .{ 1.35, "KERNEL", kernel, on },
        .{ 1.5, "PACKAGES", try fmt(x.a, "{d}", .{x.k.packages}), on },
        .{ 1.65, "DRIVE A:", if (slide >= 1) "READY" else insert, hot },
    };
    var y = down + 9;
    for (rows, 0..) |row, i| {
        if (i < 2 and (row[2].len == 0 or x.k.packages == 0)) continue;
        if (t < row[0] or y + 8 > v.h) continue;
        s.write(3, y, .of(mid, 1), "............"[0..12]);
        s.box(3, y, 3 + @as(i32, @intCast(8 * row[1].len)), y + 8, 0);
        s.write(3, y, .of(mid, 1), row[1]);
        s.write(3 + 13 * 8, y, .of(row[3], 1), row[2]);
        if (i == 2 and slide < 1) s.box(@intCast(3 + (14 + insert.len) * 8), y, @intCast(3 + (15 + insert.len) * 8 - 1), y + 7, hot);
        y += 11;
    }
    if (slide > 0 and s.w >= 300) {
        const clock: Clock = .{};
        var d = v.disk(&nothing, &clock);
        d.x = w + floppy.Disk.half(d.r) * (1 - 1.3 * slide);
        d.jacket = mid;
        d.draw(s);
    }
    try v.finish(x, &out, false);
    return out;
}

// -- downloads ----------------------------------------------------------------------------

pub fn transfers(s: *stages.Download, x: Ctx, run: *stages.Run, now: f64, final: bool) Error!List {
    const a = x.a;
    const rows = reel.pictureRows(x) orelse return @import("classic.zig").transfers(s, x, now, final);
    const v = try s.view(a);
    try s.sample(if (final) now + 1 else now, v);
    if (s.samples.items.len > 0) try s.mark(v.pct);
    run.peak = @max(run.peak, s.peak);
    if (final) return s.bill(x, now, x.k.tones.ok, x.k.tones.ink);
    const cur = if (s.samples.items.len > 0) s.samples.items[s.samples.items.len - 1] else 0;
    const clock = &s.scan;
    // as fast as the line is
    const dt = clock.go(now, if (s.peak > 0) 0.15 + 0.85 * text.clamp01(cur / s.peak) else 0.3);
    clock.follow(flt(v.pct) / 100, dt);

    var lit = nothing;
    const at: usize = @intFromFloat(@min(floppy.all - 1, clock.way * floppy.all));
    const track = at / floppy.sectors;
    if (s.got) for (lit[0 .. at + 1], 0..) |*to, n| {
        to.* = if (n / floppy.sectors == track) hot * 0.85 else on * grain(n);
    };
    const all = if (v.pct > 0) v.xfer * 100 / flt(v.pct) else 0;
    const p: View = try .init(x, rows);
    var d = p.disk(&lit, clock);
    d.spin = @floatCast(text.clamp01(clock.speed));
    d.head = clock.seek(flt(track), dt);
    d.arm = if (s.got and @mod(clock.t * 11, 1) < 0.7) hot else mid;
    d.draw(p.s);
    const rate = try x.rate(cur);
    const gap = std.mem.indexOfScalar(u8, rate, ' ') orelse rate.len;
    const pct = try fmt(a, "{d}%", .{v.pct});
    if (!p.s.fine) {
        p.words(if (s.got) &.{ .{ pct, hot }, .{ rate, on }, .{ try fmt(a, "TRACK {d:0>2}", .{track}), mid } } else &.{ .{ "SEEKING", on }, .{ "MIRROR", mid } });
    } else if (!s.got) {
        p.title("DRIVE A:", "");
        p.s.write(p.left + 2, 20, .{ .v = on, .kx = p.largest(14, 2), .ky = 2 * p.largest(14, 2) }, "SEEKING MIRROR");
    } else {
        p.title("WRITING DRIVE A:", try fmt(a, "TRACK {d:0>2}", .{track}));
        const big = std.math.clamp((p.wide -| 90) / 24, 2, @as(usize, @intCast(@max(2, @divFloor(p.h, 21)))));
        p.s.write(p.left + 1, 16, .of(hot, big), pct);
        const end = 16 + @as(i32, @intCast(8 * big)); // of the large number
        const side = p.left + @as(i32, @intCast(24 * big + 10 + if (v.pct >= 100) 8 * big else 0));
        const Fact = struct { []const u8, f32, usize };
        var y: i32 = 17;
        for ([_]Fact{ .{ rate[0..gap], on, 2 }, .{ std.mem.trim(u8, rate[gap..], " "), mid, 1 }, .{ try x.size(v.xfer), mid, 1 }, .{ if (all > 0) try fmt(a, "of {s}", .{try x.size(all)}) else "", low * 1.4, 1 } }) |fact| {
            const tall: i32 = @intCast(8 * fact[2]);
            if (y + tall > end + 1 or side + @as(i32, @intCast(8 * fact[2] * fact[0].len)) > @as(i32, @intCast(p.s.w))) break;
            p.s.write(side, y, .of(fact[1], fact[2]), fact[0]);
            y += tall + 2;
        }
        p.s.bar(p.left + 1, end + 6, p.wide, @floatCast(clock.way), on);
        // and below it how fast the line was all the way
        const floor = p.h - 7;
        const high: f32 = @floatFromInt(floor - (end + 18));
        if (high >= 6 and s.peak > 0) {
            const hills = try s.terrain(a, v.pct, p.wide / 6);
            const here = v.pct * hills.len / 100;
            for (hills, 0..) |got, i| {
                const left = p.left + 1 + @as(i32, @intCast(i * 6));
                const tall: i32 = @intFromFloat(@max(1, high * @as(f32, @floatCast(@min(1, got / s.peak)))));
                if (i < here) p.s.shade(left, floor - tall, left + 5, floor, if (i + 1 == here) 1 else 0.5, if (i + 1 == here) hot else on);
            }
            p.s.box(p.left + 1, floor + 1, p.left + @as(i32, @intCast(p.wide)), floor + 2, low);
        }
    }

    var out: List = .empty;
    try p.finish(x, &out, false);
    if (!s.got) {
        try out.append(a, try fmt(a, "   {f}{s}" ++ reset, .{ dim, x.t("Looking for a mirror …", "Verbindung zu den Spiegeln wird aufgebaut …") }));
        return out;
    }
    const got = if (all > 0) try fmt(a, "{s} {s} {s}", .{ try x.size(v.xfer), x.t("of", "von"), try x.size(all) }) else try x.size(v.xfer);
    try out.append(a, try both(x, try fmt(a, "{f}{d} %  {f}{s}  {f}{s}", .{ ink, v.pct, dim, got, theme.crt_amber, rate }), try fmt(a, "{f}{d}/{d} {s} · {s}{s}{s}", .{
        dim, v.done, v.all, text.plural(v.all, x.t("package", "Paket"), x.t("packages", "Pakete")), x.t("", "noch "), v.eta, x.t(" left", ""),
    })));
    try reel.downloads(x, look, v.items, @min(6, x.rows -| (rows + 6)), &out);
    return out;
}

// -- pacman's checks ------------------------------------------------------------------------

/// The head goes to and fro and reads what has just been written.
pub fn lull(clock: *Clock, x: Ctx, run: *const stages.Run, now: f64, said: []const u8) Error!?List {
    const rows = reel.pictureRows(x) orelse return null;
    const dt = clock.go(now, 0.8);
    const p: View = try .init(x, rows);
    // from one end to the other, never at the same pace
    const goal = 6.5 + 6.5 * @sin(clock.t * 3.1) * @cos(clock.t * 0.9);
    const track: usize = @intFromFloat(goal);
    var lit: [floppy.all]f32 = undefined;
    for (&lit, 0..) |*to, n| to.* = if (n / floppy.sectors == track) hot * 0.8 else mid * grain(n);
    var d = p.disk(&lit, clock);
    d.spin = 0.7;
    d.head = clock.seek(goal, dt);
    d.arm = hot;
    d.draw(p.s);
    var bytes: f64 = 0;
    var sizes = run.sizes.valueIterator();
    while (sizes.next()) |v| bytes += v.*;
    const here = try fmt(x.a, "TRACK {d:0>2}", .{track});
    if (!p.s.fine) {
        p.words(&.{ .{ "CHKDSK A:", on }, .{ here, mid } });
    } else {
        p.title("CHKDSK A:", here);
        const k = p.largest(6, 4);
        p.s.write(p.left + 1, 18, .of(hot, k), "CHKDSK"[0..@min(6, 1 + @as(usize, @intFromFloat(clock.t * 24)))]);
        var y: i32 = 18 + @as(i32, @intCast(8 * k)) + 10;
        if (bytes > 0) for ([_]struct { f64, []const u8 }{
            .{ flt(run.versions.count()), "files" },
            .{ bytes, "bytes in files" },
            .{ 362496, "bytes on disk" }, // it does not fit, and never has
        }) |row| {
            if (y + 8 > p.h) break;
            try p.s.print(p.left + 1, y, .of(mid, 1), "{d:>11.0} {s}", .{ row[0], row[1] });
            y += 11;
        };
    }
    var out: List = .empty;
    try p.finish(x, &out, false);
    try out.append(x.a, said);
    return out;
}

// -- packages and hooks -----------------------------------------------------------------------

const Map = struct {
    lit: [floppy.all]f32 = nothing,
    /// The sector that was written last.
    at: usize = 0,
};

/// Which package is where. The outermost tracks belong to the kernel, the others follow in
/// the order they come, as much of it as they are large. Small ones get a little more.
fn allot(s: *const stages.Forge, run: *const stages.Run) Map {
    var m: Map = .{};
    const n = flt(@max(1, s.n));
    var total: f64 = 0;
    var known = run.sizes.iterator();
    while (known.next()) |e| total += e.value_ptr.*;
    const Share = struct {
        fn of(r: *const stages.Run, name: []const u8, count: f64, sum: f64) f64 {
            return if (sum > 0) 0.25 / count + 0.75 * (r.sizes.get(name) orelse 0) / sum else 1 / count;
        }
    };
    var boot: f64 = 0;
    var planned = run.versions.keyIterator();
    while (planned.next()) |name| if (lines.isKernel(name.*)) {
        boot += Share.of(run, name.*, n, total);
    };
    const reserved = if (boot > 0) @max(flt(floppy.sectors) / floppy.all, @min(0.6, boot)) else 0;
    const scale = (1 - reserved) / @max(1e-6, 1 - @min(boot, 0.999));
    var kernels: f64 = 0;
    var others: f64 = reserved;
    const items = s.items.values();
    for (items, 0..) |it, i| {
        const part = if (it.t1 != null) 1 else flt(it.pct) / 100;
        const share = Share.of(run, it.name, n, total);
        const own = lines.isKernel(it.name) and boot > 0;
        const from = if (own) kernels else others;
        const wide = if (own) share * reserved / boot else share * scale;
        if (own) kernels += wide else others += wide;
        const lo: usize = @intFromFloat(@min(floppy.all - 1, @round(from * floppy.all)));
        const hi: usize = @intFromFloat(@min(floppy.all, @max(flt(lo) + 1, @round((from + wide * part) * floppy.all))));
        const newest = i + 1 == items.len;
        for (m.lit[lo..hi], lo..) |*to, k| to.* = if (newest) hot else if (it.kind == .remove) low else on * grain(i * 31 + 5) * (0.9 + 0.1 * grain(k));
        if (newest) m.at = hi - 1;
    }
    if (s.complete()) for (&m.lit, 0..) |*to, k| {
        to.* = @max(to.*, on * grain(k));
    };
    return m;
}

pub const reboot_seconds = 2.8;
const boot_seconds = 1.7;

/// `bow`: seconds since everything was done. Null while something still works.
pub fn forge(s: *stages.Forge, x: Ctx, run: *stages.Run, now: f64, bow: ?f64) Error!List {
    const a = x.a;
    const rows = reel.pictureRows(x) orelse 8;
    const n = @max(1, s.n);
    const clock = &s.scan;
    const dt = clock.go(now, 0.35);
    const hooks: ?*stages.Hooks = if (s.after) |*k| k else null;
    const items = s.items.values();

    var done: usize = 0;
    var counts: std.EnumArray(lines.Kind, usize) = .initFill(0);
    for (items) |it| if (it.t1 != null) {
        done += 1;
        counts.getPtr(it.kind).* += 1;
    };
    if (items.len < clock.seen) clock.seen = 0; // another transaction
    for (items[clock.seen..]) |it| {
        if (x.k.fx.crt84.sector and it.kind != .remove and lines.isKernel(it.name)) clock.boot = .{ .name = it.name, .t0 = now };
    }
    clock.seen = items.len;

    var out: List = .empty;
    const p: View = try .init(x, rows);
    if (bow) |t| {
        const torn = done < n;
        if (torn) try fault(p, s, run, clock) else try reboot(p, x, s, run, t);
        if (!torn and x.k.fx.crt84.logo and t < 100 and t > strike_at) {
            const v: f32 = @floatCast(@exp(-(t - strike_at) * 3.6));
            try p.s.glass(p.c);
            const o = nameplate(p.s);
            const unit = p.c.uw / @as(f32, @floatFromInt(p.s.w));
            const middle = (o.x + o.w * 0.874) * unit;
            const y = (@as(f32, @floatFromInt(o.y)) + @as(f32, @floatFromInt(floppy.Logo.lines(o.w, p.s))) * 0.44) * p.c.uh / @as(f32, @floatFromInt(p.s.h));
            if (p.s.fine and v > 0.02) floppy.ray(p.c, middle - 90 * v, middle + 90 * v, y, v);
            try reel.develop(p.c, x, &out, false);
        } else try p.finish(x, &out, t > 100);
        try out.append(a, try reel.verdict(s, x, .{ .look = look, .done = done, .n = n, .torn = torn, .counts = &counts, .now = now, .what = "" }));
        return out;
    }

    const word = text.plural(n, x.t("package", "Paket"), x.t("packages", "Pakete"));
    const room = std.math.clamp(x.rows -| (rows + 6), 1, 5);
    if (hooks) |k| {
        clock.follow(k.part(now), dt);
        try verify(p, s, k, run, clock, now, dt);
        try p.finish(x, &out, false);
        const all = k.hooks.items;
        var over: usize = 0;
        for (all) |h| over += @intFromBool(h.t1 != null);
        try out.append(a, try both(x, try blocks(x, @min(40, reel.span(x) / 2), k.part(now)), try fmt(a, "{f}✓ {f}{d} {s} · {d}/{d} Hooks", .{ x.k.tones.ok, dim, done, word, over, @max(k.n, all.len) })));
        for (0..room) |i| try out.append(a, if (i < all.len) try reel.hookLine(x, look, &all[all.len - 1 - i], now, i) else "");
        return out;
    }
    const m = allot(s, run);
    var d = p.disk(&m.lit, clock);
    d.head = clock.seek(flt(m.at / floppy.sectors), dt);
    d.arm = if (@mod(clock.t * 9, 1) < 0.75) hot else mid;
    d.draw(p.s);
    if (items.len > 0) {
        const since = if (clock.boot) |b| now - b.t0 else boot_seconds;
        if (since < boot_seconds) {
            try takeover(p, a, run, clock.boot.?.name, since);
        } else try directory(p, a, run, items, done, n);
    }
    try p.finish(x, &out, false);
    if (s.n == 0) return out;
    const part = if (items.len > 0 and items[items.len - 1].t1 == null) flt(items[items.len - 1].pct) / 100 else 0;
    try out.append(a, try both(x, try blocks(x, @min(40, reel.span(x) / 2), @min(1, (flt(done) + part) / flt(n))), try fmt(a, "{f}{d}{f}/{d} {s}", .{ ink, done, dim, n, word })));
    // the directory on the screen has the others
    const list = if (p.s.fine) 1 else room;
    for (0..list) |i| try out.append(a, if (i < items.len) try reel.packageLine(x, look, run, items[items.len - 1 - i], i) else "");
    return out;
}

/// All that remains of an installation when a build comes after it.
pub fn brief(s: *stages.Forge, x: Ctx, now: f64) Error![]const u8 {
    var counts: std.EnumArray(lines.Kind, usize) = .initFill(0);
    for (s.items.values()) |it| counts.getPtr(it.kind).* += 1;
    return reel.verdict(s, x, .{ .look = look, .done = s.n, .n = s.n, .torn = false, .counts = &counts, .now = now, .what = "" });
}

const Pair = struct { old: []const u8, new: []const u8 };

fn versions(run: *const stages.Run, name: []const u8) Pair {
    const v = run.versions.get(name) orelse return .{ .old = "", .new = "" };
    return .{ .old = matrix.bare(v[0]), .new = matrix.bare(v[1]) };
}

/// What is on the diskette by now, the newest one large and on top.
fn directory(p: View, a: std.mem.Allocator, run: *const stages.Run, items: []const stages.Forge.Item, done: usize, n: usize) Error!void {
    const it = items[items.len - 1];
    const v = versions(run, it.name);
    const said = if (it.kind == .remove) "ERASED" else if (v.old.len > 0 and !std.mem.eql(u8, v.old, v.new)) try fmt(a, "{s} > {s}", .{ v.old, v.new }) else v.new;
    const count = try fmt(a, "{d}/{d}", .{ done, n });
    if (!p.s.fine) return p.words(&.{ .{ try dosName(a, it.name, p.chars()), hot }, .{ count, on }, .{ said, mid } });
    p.title("DIRECTORY OF A:\\", count);
    const name = try dosName(a, it.name, p.wide / 16);
    const k = p.largest(name.len, if (p.h >= 100) 4 else 2);
    const loud = it.kind != .remove and run.majors.contains(it.name);
    const wide: i32 = @intCast(8 * k * name.len);
    const tall: i32 = @intCast(8 * k);
    if (loud) p.s.box(p.left, 14, @min(p.left + wide + 2, @as(i32, @intCast(p.s.w))), 16 + tall, hot * 0.8);
    // all of them stand on the same line
    p.s.write(p.left + 1, 16, .{ .v = if (it.kind == .remove) low else hot, .kx = k, .ky = k, .dark = loud }, name);
    var y = 16 + tall + 4;
    if (y + 8 > p.h) return;
    p.s.write(p.left + 1, y, .of(mid, 1), said[0..@min(said.len, p.chars())]);
    y += 14;
    const c = p.chars();
    const levels = [_]f32{ hot, on, 0.68, 0.52, 0.4, 0.31, 0.26, 0.22 };
    for (levels, 0..) |level, i| {
        if (i >= items.len or y + 8 > p.h) break;
        const e = items[items.len - 1 - i];
        const size = if (e.kind == .remove) "<DEL>" else if (run.sizes.get(e.name)) |b| try fmt(a, "{d:.0}", .{b}) else "";
        const short = try dosName(a, e.name, 8);
        const new = versions(run, e.name).new;
        const line = if (c >= 31)
            try fmt(a, "{s:<8} PKG {s:>9} {s:>8}", .{ short, size, new[0..@min(8, new.len)] })
        else if (c >= 22)
            try fmt(a, "{s:<8} PKG {s:>9}", .{ short, size })
        else
            try fmt(a, "{s:<8} {s:>9}", .{ short, size });
        p.s.write(p.left + 1, y, .of(level, 1), line[0..@min(line.len, c)]);
        y += 11;
    }
}

/// The kernel belongs to track 0, and everybody has to look.
fn takeover(p: View, a: std.mem.Allocator, run: *const stages.Run, name: []const u8, t: f64) Error!void {
    const v = versions(run, name);
    const end = p.left + @as(i32, @intCast(p.wide));
    p.s.box(p.left, 1, end, p.h - 1, 1.02 + 0.9 * @as(f32, @floatCast(@exp(-t * 6))));
    const short = try dosName(a, name, p.wide / 8 -| 1);
    if (!p.s.fine) {
        const y = @divFloor(p.h, 2);
        p.s.write(p.left + 3, y - @as(i32, if (p.h >= 20) 9 else 4), .{ .dark = true }, if (v.new.len > 0 and p.h < 20) v.new else short);
        if (p.h >= 20) p.s.write(p.left + 3, y + 2, .{ .dark = true }, v.new);
        return;
    }
    const tall = p.h >= 100;
    p.s.write(p.left + 6, 6, .{ .dark = true, .ky = if (tall) 2 else 1 }, "BOOT SECTOR");
    if (p.chars() >= 21) p.s.write(end - 6 - 64, 6, .{ .dark = true, .ky = if (tall) 2 else 1 }, "TRACK 00");
    const big = if (v.new.len > 0) v.new else short;
    const k = @min((p.wide - 8) / (8 * big.len), @as(usize, if (tall) 6 else 4));
    const known = v.new.len > 0;
    const y: i32 = if (!known) @divFloor(p.h - @as(i32, @intCast(8 * @max(1, k))), 2) + 6 else if (tall) 29 else 18;
    p.s.write(p.left + 6, y, .{ .dark = true, .kx = @max(1, k), .ky = @max(1, k) }, big);
    const below = y + @as(i32, @intCast(8 * @max(1, k))) + 5;
    const kx: usize = if (short.len * 16 + 8 + 80 <= p.wide) 2 else 1;
    if (below + 16 > p.h or !known) return;
    p.s.write(p.left + 6, below, .{ .dark = true, .kx = kx, .ky = if (below + 26 <= p.h) 3 else 2 }, short);
    if (v.old.len > 0) try p.s.print(p.left + 6 + @as(i32, @intCast(short.len * 8 * kx)) + 12, below + 6, .{ .dark = true }, "was {s}", .{v.old});
}

/// Track by track, and the name of the hook as the machine sees it.
fn verify(p: View, s: *const stages.Forge, k: *const stages.Hooks, run: *const stages.Run, clock: *Clock, now: f64, dt: f64) Error!void {
    _ = s;
    _ = run;
    const all = k.hooks.items;
    const n = @max(1, k.n, all.len);
    const track: usize = @intFromFloat(@min(floppy.tracks - 1, clock.way * floppy.tracks));
    var lit: [floppy.all]f32 = undefined;
    for (&lit, 0..) |*to, i| {
        const own = i / floppy.sectors;
        to.* = if (own < track) 1.08 * grain(i) else if (own == track) hot else mid * grain(i);
    }
    var d = p.disk(&lit, clock);
    d.bad = badTracks(k, n);
    d.head = clock.seek(flt(track), dt);
    d.arm = hot;
    d.draw(p.s);
    const here = try fmt(p.s.a, "TRACK {d:0>2}", .{track});
    const count = try fmt(p.s.a, "HOOK {d}/{d}", .{ all.len, n });
    if (!p.s.fine) return p.words(&.{ .{ count, hot }, .{ here, on }, .{ "VERIFY", mid } });
    p.title("VERIFY", count);
    const big = p.largest(here.len, if (p.h >= 100) 3 else 2);
    p.s.write(p.left + 1, 16, .of(hot, big), here);
    const bar = p.h - 14;
    p.s.bar(p.left + 1, bar, p.wide, @floatCast(clock.way), on);
    if (all.len == 0) return;
    const h = all[all.len - 1];
    // address, bytes, and what they say
    const m = std.math.clamp((p.chars() -| 6) / 4, 2, 8);
    const from = 16 + @as(i32, @intCast(8 * big)) + 7;
    const fits: usize = @intCast(@max(0, @divFloor(bar - 3 - from, 11)));
    const said = std.mem.trimEnd(u8, h.desc, ". …");
    const read = @min(said.len, @as(usize, @intFromFloat(@max(0, now - h.t0) * 60)) + 1);
    const used = (read + m - 1) / m;
    const first = used -| fits;
    for (first..used, 0..) |line, i| {
        const y = from + @as(i32, @intCast(i * 11));
        const newest = line + 1 == used;
        const level: f32 = if (newest) hot else @max(low, on - 0.18 * @as(f32, @floatFromInt(used - 2 - line)));
        try p.s.print(p.left + 1, y, .of(low, 1), "{X:0>4}", .{0x100 + line * m});
        for (said[line * m .. @min(read, (line + 1) * m)], 0..) |ch, j| {
            try p.s.print(p.left + 1 + @as(i32, @intCast(40 + j * 24)), y, .of(level, 1), "{X:0>2}", .{ch});
            p.s.write(p.left + 1 + @as(i32, @intCast(40 + m * 24 + j * 8)), y, .of(level, 1), &.{if (ch < 127) ch else '.'});
        }
    }
}

/// Whatever a hook could not do stays unreadable.
fn badTracks(k: *const stages.Hooks, n: usize) std.StaticBitSet(floppy.all) {
    var out: std.StaticBitSet(floppy.all) = .empty;
    for (k.hooks.items, 0..) |h, i| if (h.failed) {
        const from = i * floppy.all / n;
        for (from..@max(from + 2, @min(floppy.all, (i + 1) * floppy.all / n))) |b| {
            if (b < floppy.all) out.set(b);
        }
    };
    return out;
}

// -- how it ends ------------------------------------------------------------------------------

/// The machine knows few words, and one of them always fits.
fn fault(p: View, s: *const stages.Forge, run: *const stages.Run, clock: *const Clock) Error!void {
    const a = p.s.a;
    var m = allot(s, run);
    for (&m.lit) |*v| v.* = if (v.* > low) @min(v.*, on) * 0.62 else v.*;
    var d = p.disk(&m.lit, clock);
    d.turn = 0.05;
    for (m.at..@min(floppy.all, m.at + 3)) |i| d.bad.set(i);
    if (m.at + floppy.sectors < floppy.all) d.bad.set(m.at + floppy.sectors);
    d.head = @floatFromInt(m.at / floppy.sectors);
    d.draw(p.s);
    const items = s.items.values();
    const name = if (items.len > 0) items[items.len - 1].name else "";
    const said: [2][]const u8 = switch (run.trouble) {
        .conflict => .{ "File creation error", "writing drive A:" },
        .offline => .{ "Not ready error", "reading drive A:" },
        .locked => .{ "Sharing violation", "reading drive A:" },
        .missing => .{ "File not found", "reading drive A:" },
        .other => .{ "Sector not found", "writing drive A:" },
    };
    if (!p.s.fine) return p.words(&.{ .{ said[0], hot }, .{ try dosName(a, name, p.chars()), on }, .{ "ABORT", mid } });
    p.title("WRITE FAULT", try fmt(a, "{d}/{d}", .{ items.len -| 1, @max(1, s.n) }));
    const ky: usize = if (p.h >= 115) 2 else 1;
    const step: i32 = @intCast(8 * ky + 1);
    for (said, 0..) |line, i| p.s.write(p.left + 1, 17 + @as(i32, @intCast(i)) * step, .{ .v = on, .ky = ky }, line[0..@min(line.len, p.chars())]);
    const file = try fmt(a, "{s}.PKG", .{try dosName(a, name, 8)});
    const kx = p.largest(file.len, 2);
    const y = 17 + 2 * step + 8;
    if (y + 16 < p.h) p.s.write(p.left + 1, y, .{ .v = hot, .kx = kx, .ky = kx * ky }, file);
    const ask = "Abort, Retry, Ignore? A"; // nobody was asked, and it is answered
    const last = p.h - 6 - @as(i32, @intCast(8 * ky));
    if (last > y + @as(i32, @intCast(8 * kx * ky))) p.s.write(p.left + 1, last, .{ .v = on, .ky = ky }, if (p.chars() >= ask.len) ask else "Abort? A");
}

const strike_at = 1.5;

fn nameplate(s: Screen) floppy.Logo {
    const w: f32 = @floatFromInt(s.w);
    const wide = floppy.Logo.fit(w - @as(f32, if (s.fine) 20 else 6), @as(f32, @floatFromInt(s.h)) * @as(f32, if (s.fine) 0.45 else 0.56), s);
    return .{ .x = (w - wide) / 2, .y = if (s.fine) 3 else 0, .w = wide };
}

/// Off, on again, and it finds what has just been written.
fn reboot(p: View, x: Ctx, forge_: *const stages.Forge, run: *const stages.Run, t: f64) Error!void {
    const s = p.s;
    const logo = x.k.fx.crt84.logo;
    const w: i32 = @intCast(s.w);
    if (t < 0.3) { // what is left of a picture when the current is gone
        const wide: i32 = @intFromFloat(@as(f64, @floatFromInt(s.w)) / 2 * @max(0.01, 1 - t / 0.2));
        const y = @divFloor(p.h, 2);
        return s.box(@divFloor(w, 2) - wide, y, @divFloor(w, 2) + wide, y + @as(i32, if (s.fine) 2 else 1), if (t < 0.2) 2.2 else mid);
    }
    var o = nameplate(s);
    const below: i32 = if (logo) @as(i32, @intCast(o.y + floppy.Logo.lines(o.w, s))) else 0;
    const over = t >= strike_at;
    if (logo) {
        o.t = @floatCast(t);
        o.written = @floatCast(text.clamp01((t - 0.35) / 0.35));
        o.held = @floatCast(text.clamp01((t - 0.75) / 0.6));
        o.x_ = if (over) hot + 0.7 * @as(f32, @floatCast(@exp(-(t - strike_at) * 3))) else low;
        o.draw(s);
    }
    const rest = p.h - below;
    if (!over) {
        const load: usize = @intFromFloat(text.clamp01((t - 0.7) / 0.7) * 8);
        const line = try fmt(p.s.a, "LOADING LINUX{s}", .{"........"[0..load]});
        if (!s.fine) return if (rest >= 9) s.write(1, below + @divFloor(rest - 8, 2), .of(on, 1), line[0..@min(line.len, s.w / 8)]);
        const kx = std.math.clamp(s.w / (8 * 22), 1, 2);
        const ky: usize = if (rest >= 74) kx * 2 else kx;
        if (rest >= 48) s.write(8, below + 9, .{ .v = mid, .ky = if (rest >= 70) 2 else 1 }, "BOOTING FROM A:");
        const y = p.h - 10 - @as(i32, @intCast(8 * ky));
        s.write(8, y, .{ .v = on, .kx = kx, .ky = ky }, line);
        s.box(8 + @as(i32, @intCast(line.len * 8 * kx)), y + @as(i32, @intCast(6 * ky)), 8 + @as(i32, @intCast((line.len + 1) * 8 * kx)) - 2, y + @as(i32, @intCast(7 * ky)), hot);
        return;
    }

    // the kernel if there is a new one, else how much has changed
    var name: []const u8 = "";
    var v: Pair = .{ .old = "", .new = "" };
    for (forge_.items.values()) |it| if (it.kind != .remove and lines.isKernel(it.name)) {
        v = versions(run, it.name);
        name = try dosName(s.a, it.name, 12);
        if (v.new.len > 0) break;
    };
    const n = forge_.items.count();
    const copied = try fmt(s.a, "{d} FILE(S) COPIED", .{n});
    const jump = v.old.len > 0 and !std.mem.eql(u8, v.old, v.new);
    var failed: usize = 0;
    if (forge_.after) |k| failed = k.failed;
    const note = if (failed > 0) try fmt(s.a, "{d} BAD SECTOR(S)", .{failed}) else copied;
    if (!s.fine) {
        const line = if (v.new.len == 0) copied else if (jump) try fmt(s.a, "{s} > {s}", .{ v.old, v.new }) else try fmt(s.a, "LINUX {s}", .{v.new});
        const y = below + @max(1, @divFloor(rest - 8, 2));
        const wide: i32 = @intCast(8 * line.len);
        return s.write(@max(0, @divFloor(w - wide, 2)), y, .of(hot, 1), line);
    }
    const foot = p.h - 6 - 14; // the prompt
    if (t > strike_at + 0.35) {
        s.write(8, foot, .{ .v = on, .ky = 2 }, "A>");
        if (t > 100 or @mod(t * 2, 1) < 0.6) s.box(26, foot + 12, 34, foot + 14, hot);
    }
    if (logo) {
        const y = below + 9;
        const long = if (v.new.len == 0) copied.len else if (jump) v.old.len + 3 + name.len + 1 + v.new.len else name.len + 1 + v.new.len;
        const kx = std.math.clamp((s.w - 16) / (8 * long), 1, 2);
        const ky: usize = if (foot - y >= 36) kx * 2 else if (foot - y >= 18) 2 else 1;
        const left: Screen.Ink = .{ .v = low, .kx = kx, .ky = ky };
        const step: i32 = @intCast(8 * kx);
        var at: i32 = 8;
        if (v.new.len == 0) {
            s.write(at, y, .{ .v = hot, .kx = kx, .ky = ky }, copied);
        } else {
            if (jump) {
                s.write(at, y, left, v.old);
                at += step * @as(i32, @intCast(v.old.len + 1));
                s.write(at, y, .{ .v = mid, .kx = kx, .ky = ky }, ">");
                at += step * 2;
            }
            try s.print(at, y, .{ .v = hot, .kx = kx, .ky = ky }, "{s} {s}", .{ name, v.new });
        }
    } else {
        const big = if (v.new.len > 0) v.new else try fmt(s.a, "{d}", .{n});
        const k = std.math.clamp((s.w - 16) / (8 * big.len), 1, @as(usize, @intCast(@divFloor(foot - 26, 8))));
        try s.print(8, 6, .{ .v = mid, .ky = 2 }, "{s}{s}{s}", .{ if (v.new.len > 0) name else "FILE(S) COPIED", if (jump) "  WAS " else "", if (jump) v.old else "" });
        s.write(8, 25, .of(hot, k), big);
    }
    const wide: i32 = @intCast(8 * note.len);
    if (t > strike_at + 0.35 and (v.new.len > 0 or failed > 0) and w - wide - 8 > 50) s.write(w - 8 - wide, foot + 6, .of(if (failed > 0) hot else mid, 1), note);
}

const testing = std.testing;

test "names as a diskette takes them" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectEqualStrings("PYTHON-F", try dosName(arena.allocator(), "python-filelock", 8));
    try testing.expectEqualStrings("LIBSTDC5", try dosName(arena.allocator(), "libstdc++5", 8));
}

test "a kernel gets the outermost track, and in the end no sector is empty" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var run: stages.Run = .{ .gpa = a, .keep = a };
    var s: stages.Forge = .{ .t0 = 0, .n = 3 };
    const names = [_][]const u8{ "mesa", "linux", "zsh" };
    for (names, [_]f64{ 40, 140, 2 }) |name, size| {
        try run.sizes.put(a, name, size);
        try run.versions.put(a, name, .{ "1", "2" });
    }
    for (names, 1..) |name, i| {
        try s.items.put(a, i, .{ .kind = .upgrade, .name = name, .label = "", .pct = 100, .t1 = 1 });
        const m = allot(&s, &run);
        if (i == 1) try testing.expect(m.lit[0] < low and m.at >= floppy.sectors);
        if (i == 2) try testing.expect(m.lit[0] == hot and m.lit[floppy.all - 1] < low);
        if (i == 3) for (m.lit) |v| try testing.expect(v > mid);
    }
}
