// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! The pictures of `railgun`, as a 1984 amber-phosphor fire control computer
//! would draw them: a bank of capacitors above an oscilloscope, and a logarithmic
//! firing table where every package lands at its real size in KiB / MiB.

const std = @import("std");
const Allocator = std.mem.Allocator;
const text = @import("text.zig");
const light = @import("light.zig");
const Canvas = light.Canvas;
const V = light.V;
const P = light.P;
const splat = light.splat;
const mix = light.mix;
const smooth = light.smooth;

fn f(v: anytype) f32 {
    return @floatFromInt(v);
}

fn frac(v: f32) f32 {
    return v - @floor(v);
}

// -- trajectory on a logarithmic size axis (10 KiB .. 500 MiB) --------------------

/// Horizontal drag factor for an asymmetric ballistic arc (steeper descent).
const drag_k: f32 = 0.45;
const drag_norm: f32 = 1.0 - @exp(-drag_k);

/// Maps a package size in bytes to the table's horizontal coordinate (24..394).
/// 10 KiB → 40, 100 KiB → 115, 1 MiB → 191, 10 MiB → 266, 100 MiB → 341.
pub fn posOf(bytes: f64) f32 {
    const kib = @max(1.0, bytes / 1024.0);
    const x = 40.0 + 75.0 * (@log10(kib) - 1.0);
    return @floatCast(std.math.clamp(x, 24.0, 394.0));
}

pub const Shot = struct {
    /// Launch elevation in degrees, real package size in bytes, landing x and apex on the table, flight time.
    angle: f32,
    bytes: f64 = 0,
    apex: f32 = 0,
    far: f32 = 0,
    time: f32 = 0,
    major: bool = false,
    /// A package that goes: its flight stays dashed.
    gone: bool = false,
    /// Part of the flight that is over. Below zero the barrel is still turning.
    flown: f32 = -0.2,
    /// 1 where something moves, 0 when the phosphor has cooled down.
    heat: f32 = 1,
    /// Seconds since it came down.
    hit: f32 = 99,
    /// Lost on the way.
    torn: bool = false,

    /// `size`: real bytes of the package, 0 if unknown. `seed` spreads elevation angles gently.
    pub fn aim(size: f64, major: bool, gone: bool, seed: u64) Shot {
        const a = f(seed & 0xffff) / 65536;
        const b = f(seed >> 16 & 0xffff) / 65536;
        const far: f32 = if (size > 0) posOf(size) else 50 + 240 * b;
        const want: f32 = if (major) 56 + 8 * a else if (gone) 24 + 10 * a else 32 + 16 * a;
        return .{
            .angle = want,
            .bytes = size,
            .far = far,
            .major = major,
            .gone = gone,
        };
    }
};

/// Where a shot is, at equal intervals of time, in table units.
pub const Way = struct {
    const steps = 64;
    at: [steps + 1]P = @splat(.{ 0, 0 }),

    pub fn point(w: *const Way, part: f32) P {
        const k = std.math.clamp(part, 0, 1) * steps;
        const i: usize = @min(steps - 1, text.idx(k));
        const u = k - f(i);
        const a = w.at[i];
        const b = w.at[i + 1];
        return .{ a[0] + (b[0] - a[0]) * u, a[1] + (b[1] - a[1]) * u };
    }

    /// Relative speed along the arc (scaled to Mach-like values for the optional Mach cone).
    pub fn speed(w: *const Way, part: f32, time: f32) f32 {
        const i: usize = @min(steps - 1, text.idx(std.math.clamp(part, 0, 1) * steps));
        const a = w.at[i];
        const b = w.at[i + 1];
        return std.math.hypot(b[0] - a[0], b[1] - a[1]) * 1000 * steps / @max(1, time);
    }
};

/// Computes the ballistic arc landing cleanly at `(s.far, 0)` and stays within the table.
pub fn compute(s: *Shot) Way {
    const rad = std.math.degreesToRadians(s.angle);
    const max_apex: f32 = Table.high - 14;
    const raw_apex = s.far * @tan(rad) / 3.6;
    const apex = std.math.clamp(raw_apex, 12.0, max_apex);
    s.apex = apex;
    // keep the barrel elevation aligned with the true initial tangent of the arc
    const dx0 = s.far * drag_k / drag_norm;
    const dy0 = 4.0 * apex;
    s.angle = std.math.radiansToDegrees(std.math.atan2(dy0, @max(1e-3, dx0)));
    // flight time scales with sqrt(apex), so big high arcs lead in MRSI salvos
    s.time = 24.0 * @sqrt(apex);
    var way: Way = .{};
    for (&way.at, 0..) |*to, i| {
        const u = f(i) / Way.steps;
        const x = s.far * (1.0 - @exp(-drag_k * u)) / drag_norm;
        // slightly skewed arch: rises smoothly, drops a bit steeper
        const y = 4.0 * apex * u * (1.0 - u) * (1.0 + 0.12 * u);
        to.* = .{ x, @min(max_apex, @max(0, y)) };
    }
    way.at[0] = .{ 0, 0 };
    way.at[Way.steps] = .{ s.far, 0 };
    return way;
}

test "real sizes land monotonically on the logarithmic axis" {
    const sizes = [_]f64{ 10 * 1024, 100 * 1024, 1024 * 1024, 10 * 1024 * 1024, 100 * 1024 * 1024, 250 * 1024 * 1024 };
    var prev: f32 = 0;
    for (sizes) |sz| {
        const p = posOf(sz);
        try std.testing.expect(p > prev and p < Table.wide);
        prev = p;
    }
}

test "whatever is fired stays on the table and lands on its size" {
    for ([_]f64{ 0, 1024, 30 * 1024, 5 * 1024 * 1024, 140 * 1024 * 1024, 1e10 }) |size| for ([_]bool{ false, true }) |major| for ([_]u64{ 0, 0xffff, 0xffff0000, 0xffffffff, 0x80004000 }) |seed| {
        var s: Shot = .aim(size, major, false, seed);
        const w = compute(&s);
        try std.testing.expect(s.far >= 24 and s.far <= 394);
        try std.testing.expect(s.apex >= 12 and s.apex < Table.high);
        if (size > 0) try std.testing.expectApproxEqAbs(posOf(size), s.far, 1e-4);
        try std.testing.expectEqual(@as(f32, 0), w.point(1)[1]);
        try std.testing.expectApproxEqAbs(s.far, w.point(1)[0], 1e-4);
    };
}

/// Everything that was fired in a run.
pub const Table = struct {
    /// Kilometers.
    pub const wide = 400;
    pub const high = 180;
    /// So many flights are drawn, of older ones only where they came down.
    const kept = 96;

    shots: std.ArrayList(Shot) = .empty,
    ways: [kept]Way = @splat(.{}),
    /// Where the barrel points right now.
    barrel: f32 = 12,

    pub fn add(t: *Table, keep: Allocator, shot: Shot) Allocator.Error!void {
        var s = shot;
        const w = compute(&s);
        try t.shots.append(keep, s);
        t.ways[(t.shots.items.len - 1) % kept] = w;
    }

    /// What has been fired on another table comes after what is on this one.
    pub fn follow(t: *Table, keep: Allocator, o: *const Table) Allocator.Error!void {
        for (o.shots.items, 0..) |shot, nr| {
            try t.shots.append(keep, shot);
            if (o.way(nr)) |w| t.ways[(t.shots.items.len - 1) % kept] = w.*;
        }
        t.barrel = o.barrel;
    }

    pub fn way(t: *const Table, nr: usize) ?*const Way {
        return if (nr >= t.shots.items.len or nr + kept < t.shots.items.len) null else &t.ways[nr % kept];
    }
};

// -- colors as light --------------------------------------------------------------

const amber: V = .{ 1.0, 0.56, 0.07, 0 };
const hot: V = .{ 1.0, 0.84, 0.46, 0 };
const pink: V = .{ 1.0, 0.0, 0.53, 0 };

// -- the firing table ---------------------------------------------------------------

pub const Ring = struct { state: enum { waiting, busy, done, failed } = .waiting, part: f32 = 0 };

pub const Diagram = struct {
    table: *const Table,
    rings: []const Ring = &.{},
    /// Nothing moves any more.
    final: bool = false,
    /// Seconds of the last salvo.
    salvo: ?f32 = null,
    mach: bool = false,
};

/// How long the last salvo is in the air. All of it comes down at once.
pub const salvo_seconds = 2.4;

/// Kilometers to units.
pub const Map = struct {
    pub const left = 5.0;
    const right = 1.5;
    const above = 0.6;
    const below = 1.6;

    ground: f32,
    s: f32,

    pub fn of(uw: f32, uh: f32) Map {
        return .{ .ground = uh - below, .s = @max(0.01, @min((uw - left - right) / Table.wide, (uh - above - below) / Table.high)) };
    }

    /// Units a picture of this height wants to be wide, and the other way round.
    pub fn width(uh: f32) f32 {
        return (uh - above - below) / Table.high * Table.wide + left + right;
    }

    pub fn height(uw: f32) f32 {
        return (uw - left - right) / Table.wide * Table.high + above + below;
    }

    fn to(m: Map, p: P) P {
        return .{ left + p[0] * m.s, m.ground - p[1] * m.s };
    }
};

pub fn diagram(c: Canvas, o: Diagram) void {
    const m: Map = .of(c.uw, c.uh);
    const shots = o.table.shots.items;
    // semi-log grid: strong columns on each size decade (10 KiB .. 100 MiB), faint ones at 2x and 5x
    const decades = [_]f64{ 10 * 1024, 100 * 1024, 1024 * 1024, 10 * 1024 * 1024, 100 * 1024 * 1024 };
    const subs = [_]f64{ 1, 2, 5 };
    var gy: usize = 1;
    while (m.ground - f(gy) * 30 * m.s > 0.3) : (gy += 1) {
        const row_strong = gy % 2 == 0;
        for (decades) |dec| for (subs) |sub| {
            const xk = posOf(dec * sub);
            if (xk >= Table.wide - 4) continue;
            const strong = sub == 1;
            if (c.dots and !strong) continue;
            const p = m.to(.{ xk, f(gy) * 30 });
            c.glow(p[0], p[1], 0.17, 0.17, amber * splat(if (strong and row_strong) 0.44 else if (strong) 0.30 else 0.17));
        };
    }
    c.link(.{ 0.4, m.ground }, .{ c.uw - 0.4, m.ground }, 0.09, amber * splat(0.50), amber * splat(0.50));
    for (decades) |dec| for (subs) |sub| {
        const xk = posOf(dec * sub);
        if (xk >= Table.wide - 4) continue;
        const x = Map.left + xk * m.s;
        if (x >= c.uw - 0.4) continue;
        c.link(.{ x, m.ground }, .{ x, m.ground + @as(f32, if (sub == 1) 0.9 else 0.4) }, 0.07, amber * splat(if (sub == 1) 0.55 else 0.32), amber * splat(if (sub == 1) 0.55 else 0.32));
    };
    for (o.rings, 0..) |r, i| ring(c, m, r, f(i + 1) / f(o.rings.len) * Table.wide * 0.97, f(o.rings.len));

    // the more there are, the fainter is each of them
    const crowd = std.math.clamp(2.6 / @sqrt(f(@max(1, shots.len))), 0.26, 0.62);
    const rest: f32 = if (o.salvo != null) crowd * 0.55 else if (o.final) crowd * 1.15 else crowd;
    var fired: f32 = 0;
    var longest: f32 = 1;
    for (shots) |s| longest = @max(longest, s.time);
    for (shots, 0..) |s, nr| {
        const ink = if (s.major) pink else amber;
        const bright = if (s.major) pink * splat(1.15) + splat(0.10) else hot;
        const done = std.math.clamp(s.flown, 0, 1);
        if (s.flown >= 1) impact(c, m.to(.{ s.far, 0 }), s, ink);
        const way = o.table.way(nr) orelse continue;
        // what is still to come has been computed long ago
        if (s.flown < 1) trace(c, m, way, done, 1, 0.06, ink * splat(0.42), ink * splat(0.42), 0.55);
        if (done <= 0) continue;
        const v = rest + 0.75 * s.heat;
        const col = mix(ink, bright, s.heat * 0.7);
        trace(c, m, way, 0, done, 0.085, ink * splat(rest + 0.35 * s.heat), col * splat(v), if (s.gone) 0.35 else null);
        if (s.torn) {
            const p = m.to(way.point(done));
            for ([_]f32{ -1, 1 }) |k| c.beam(.{ p[0] - 0.8, p[1] - 0.8 * k }, .{ p[0] + 0.8, p[1] + 0.8 * k }, 0.13, pink * splat(1.6), pink * splat(1.6));
        } else if (s.flown < 1) {
            dart(c, m, way, done, 1, bright);
            if (o.mach) cone(c, m, way, done, s.time);
            fired = @max(fired, 1 - s.flown / 0.07);
        }
    }
    if (o.salvo) |t| {
        // the longest one leaves first, the others wait for their moment
        const now = t / salvo_seconds * longest;
        for (shots, 0..) |s, nr| {
            const part = (now - (longest - s.time)) / @max(1, s.time);
            const bright = if (s.major) pink * splat(1.3) else hot;
            if (part >= 1) {
                var again = s;
                again.hit = t - salvo_seconds;
                impact(c, m.to(.{ s.far, 0 }), again, if (s.major) pink else amber);
            } else if (part > 0) if (o.table.way(nr)) |way| {
                trace(c, m, way, @max(0, part - 0.16), part, 0.09, splat(0), bright * splat(1.1), null);
                dart(c, m, way, part, 0.8, bright);
                if (o.mach) cone(c, m, way, part, s.time);
                fired = @max(fired, 1 - part / 0.06);
            };
        }
    }
    gun(c, m, o.table.barrel, @max(0, fired));
}

/// Along a flight, dashed or not. `dash`: units that are drawn and as many that are not.
fn trace(c: Canvas, m: Map, way: *const Way, from: f32, to: f32, wide: f32, a: V, b: V, dash: ?f32) void {
    if (to <= from) return;
    const fine: usize = if (dash != null) 4 else 1;
    const all = Way.steps * fine;
    var i: usize = text.idx(from * f(all));
    const end: usize = @min(all, text.idx(@ceil(to * f(all))));
    var before = m.to(way.point(from));
    var gone: f32 = 0;
    while (i < end) : (i += 1) {
        const q = @min(to, f(i + 1) / f(all));
        if (q <= from) continue;
        const p = m.to(way.point(q));
        const v = mix(a, b, (q - from) / (to - from));
        const long = std.math.hypot(p[0] - before[0], p[1] - before[1]);
        const shown = if (dash) |d| @mod(gone, 2 * if (c.dots) @max(1, d) else d) < if (c.dots) @max(1, d) else d else true;
        if (shown) {
            c.link(before, p, wide, v, v);
            if (!c.dots and dash == null) c.link(before, p, wide * 5, v * splat(0.10), v * splat(0.10));
        }
        gone += long;
        before = p;
    }
}

/// The projectile: a short stroke that points where it flies.
fn dart(c: Canvas, m: Map, way: *const Way, part: f32, v: f32, col: V) void {
    const p = m.to(way.point(part));
    const d = heading(m, way, part);
    c.beam(.{ p[0] - d[0] * 1.1, p[1] - d[1] * 1.1 }, .{ p[0] + d[0] * 0.3, p[1] + d[1] * 0.3 }, 0.16, col * splat(0.5 * v), col * splat(2.4 * v));
    if (!c.dots) c.glow(p[0], p[1], 1.1, 1.1, col * splat(0.5 * v));
}

fn heading(m: Map, way: *const Way, part: f32) P {
    const a = m.to(way.point(@max(0, part - 0.01)));
    const b = m.to(way.point(@min(1, part + 0.01)));
    const long = @max(1e-4, std.math.hypot(b[0] - a[0], b[1] - a[1]));
    return .{ (b[0] - a[0]) / long, (b[1] - a[1]) / long };
}

/// Speed of sound: 300 m/s will do up there. The cone fades with the air that makes it.
pub fn machOf(speed: f32) f32 {
    return speed / 300;
}

fn cone(c: Canvas, m: Map, way: *const Way, part: f32, time: f32) void {
    const p = m.to(way.point(part));
    const d = heading(m, way, part);
    const v = @exp(-way.point(part)[1] / 45);
    const open = std.math.asin(@min(1, 1 / @max(1, machOf(way.speed(part, time)))));
    for ([_]f32{ -1, 1 }) |side| {
        const s = @sin(open * side);
        const k = @cos(open);
        const back: P = .{ -(d[0] * k - d[1] * s), -(d[0] * s + d[1] * k) };
        c.beam(p, .{ p[0] + back[0] * 6, p[1] + back[1] * 6 }, 0.07, hot * splat(1.2 * v), splat(0));
    }
}

fn impact(c: Canvas, p: P, s: Shot, ink: V) void {
    const flash = @exp(-s.hit * 3.2);
    const v = splat(0.75 + 1.2 * flash);
    // two strokes into the ground, as on a map
    for ([_]f32{ -1, 1 }) |k| c.link(p, .{ p[0] + 0.42 * k, p[1] - 0.95 }, 0.09, ink * v, ink * v);
    if (s.hit > 1.6) return;
    const r = 0.6 + 4.2 * s.hit;
    arc(c, p, r, r, 0, std.math.pi, 0.08, ink * splat(1.1 * (1 - s.hit / 1.6)));
    c.glow(p[0], p[1], 2.4, 1.2, mix(ink, hot, 0.5) * splat(1.4 * flash));
}

/// Counterclockwise from the right, in radians.
fn arc(c: Canvas, at: P, rx: f32, ry: f32, from: f32, to: f32, wide: f32, col: V) void {
    const n: usize = @intFromFloat(std.math.clamp(@max(rx, ry) * @abs(to - from) / 0.9, 4, 90));
    var before: P = .{ at[0] + rx * @cos(from), at[1] - ry * @sin(from) };
    for (1..n + 1) |i| {
        const q = from + (to - from) * f(i) / f(n);
        const p: P = .{ at[0] + rx * @cos(q), at[1] - ry * @sin(q) };
        if (@max(before[1], p[1]) >= 0 and @min(before[0], p[0]) <= c.uw) c.link(before, p, wide, col, col);
        before = p;
    }
}

fn ring(c: Canvas, m: Map, r: Ring, km: f32, all: f32) void {
    if (r.state == .waiting) return;
    const radius = km * m.s;
    const at = m.to(.{ 0, 0 });
    // where it leaves the picture
    const end = std.math.asin(std.math.clamp((m.ground - 0.2) / radius, 0, 1));
    const v: f32 = std.math.clamp(0.75 / @sqrt(all), 0.12, 0.30);
    switch (r.state) {
        .waiting => {},
        .done => arc(c, at, radius, radius, 0, end, 0.06, amber * splat(v)),
        .failed => arc(c, at, radius, radius, 0, end, 0.09, pink * splat(1.0)),
        .busy => {
            const q = end * std.math.clamp(r.part, 0.02, 1);
            arc(c, at, radius, radius, 0, q, 0.08, hot * splat(0.95));
            c.glow(at[0] + radius * @cos(q), at[1] - radius * @sin(q), 0.8, 0.8, hot * splat(1.8));
        },
    }
}

fn gun(c: Canvas, m: Map, degrees: f32, flash: f32) void {
    const turn = std.math.degreesToRadians(degrees);
    const d: P = .{ @cos(turn), -@sin(turn) };
    const at = m.to(.{ 0, 0 });
    const v = amber * splat(1.05);
    // two rails, that is all there is to it
    for ([_]f32{ -1, 1 }) |side| {
        const o: P = .{ -d[1] * 0.34 * side, d[0] * 0.34 * side };
        c.link(.{ at[0] - d[0] * 0.8 + o[0], at[1] - d[1] * 0.8 + o[1] - 0.5 }, .{ at[0] + d[0] * 3.4 + o[0], at[1] + d[1] * 3.4 + o[1] - 0.5 }, 0.10, v, v);
    }
    arc(c, .{ at[0], at[1] }, 1.5, 1.2, 0, std.math.pi, 0.09, v);
    c.link(.{ at[0] - 2.4, m.ground }, .{ at[0] + 2.4, m.ground }, 0.12, v, v);
    if (flash <= 0) return;
    const p: P = .{ at[0] + d[0] * 3.8, at[1] + d[1] * 3.8 - 0.5 };
    for ([_]f32{ -0.7, -0.3, 0, 0.3, 0.7 }) |k| {
        const long = (2.6 - 1.6 * @abs(k)) * (0.5 + 0.5 * flash);
        const q: P = .{ @cos(turn + k), -@sin(turn + k) };
        c.beam(p, .{ p[0] + q[0] * long, p[1] + q[1] * long }, 0.09, hot * splat(2 * flash), splat(0));
    }
    c.glow(p[0], p[1], 1.5, 1.5, hot * splat(1.2 * flash));
}

// -- the bank and the line ---------------------------------------------------------

pub const Bank = struct {
    t: f32,
    /// How far every download is, 0 to 1.
    caps: []const f32,
    /// The speed of the line along the way, 0 to 1, up to `head`.
    trace: []const f32,
    head: f32,
    /// Nothing has arrived yet.
    idle: bool = false,
    /// Seconds since everything is there.
    fire: f32 = 0,
};

/// More of them share a symbol.
pub const max_caps = 12;

pub fn bank(c: Canvas, o: Bank) void {
    const split = c.uh * 0.52;
    const top: f32 = 1.2;
    const low = split - 1.4;
    const mid = (top + low) / 2;
    const wire = amber * splat(0.62);
    const thin = 0.08;
    // a generator
    const gx: f32 = 2.6;
    const gr: f32 = @min(1.5, (low - top) * 0.24);
    arc(c, .{ gx, mid }, gr, gr, 0, std.math.tau, thin, wire);
    var before: P = .{ gx - gr * 0.6, mid };
    for (1..13) |i| {
        const q = f(i) / 12;
        const p: P = .{ gx + gr * (1.2 * q - 0.6), mid - @sin(q * std.math.tau) * gr * 0.42 };
        c.link(before, p, thin, wire, wire);
        before = p;
    }
    c.link(.{ gx, mid - gr }, .{ gx, top }, thin, wire, wire);
    c.link(.{ gx, mid + gr }, .{ gx, low }, thin, wire, wire);

    // one capacitor for every download
    const from: f32 = gx + 2.6;
    const to = c.uw * 0.64;
    const n = @max(1, o.caps.len);
    const pitch = @min(7, (to - from) / f(n));
    const half = @min(2.0, pitch * 0.34);
    for (o.caps, 0..) |part, i| {
        const x = from + pitch * (f(i) + 0.5);
        const y0 = top + @min(1.5, (low - top) * 0.16);
        const y1 = low - @min(1.5, (low - top) * 0.16);
        const full = part >= 1;
        const plate = if (full) hot * splat(1.0) else amber * splat(0.85);
        c.link(.{ x, top }, .{ x, y0 }, thin, wire, wire);
        c.link(.{ x, y1 }, .{ x, low }, thin, wire, wire);
        c.link(.{ x - half, y0 }, .{ x + half, y0 }, 0.13, plate, plate);
        c.link(.{ x - half, y1 }, .{ x + half, y1 }, 0.13, plate, plate);
        const steps: usize = @intFromFloat(std.math.clamp((y1 - y0) / 0.75, 3, 12));
        const gap = (y1 - y0) / f(steps + 1);
        for (0..steps) |k| {
            const y = y1 - gap * f(k + 1);
            const on = std.math.clamp(part * f(steps) - f(k), 0, 1);
            // the step that is being filled right now
            const live: f32 = if (on > 0 and on < 1) 0.45 + 0.55 * @abs(@sin(o.t * 7)) else on;
            const v = mix(amber * splat(0.10), if (on >= 1 and !full) amber * splat(1.0) else hot * splat(0.85), live);
            c.link(.{ x - half * 0.72, y }, .{ x + half * 0.72, y }, 0.10, v, v);
        }
    }

    // the switch, and behind it two rails
    const sx = to + c.uw * 0.03;
    const shut = smooth(0, 0.15, o.fire);
    const rx = c.uw * 0.74;
    const rail = @min(1.3, (low - top) * 0.2);
    const live = mix(wire, hot * splat(1.3), shut);
    c.link(.{ gx, top }, .{ sx, top }, thin, wire, wire);
    c.link(.{ gx, low }, .{ rx, low }, thin, wire, wire);
    const lever = 0.62 * (1 - shut);
    c.link(.{ sx, top }, .{ sx + 2.9 * @cos(lever), top + 2.9 * @sin(lever) }, 0.10, live, live);
    c.glow(sx, top, 0.42, 0.42, hot * splat(1.6));
    c.glow(sx + 2.9, top, 0.42, 0.42, hot * splat(1.6));
    c.link(.{ sx + 2.9, top }, .{ @max(rx, sx + 2.9), top }, thin, live, live);
    c.link(.{ @max(rx, sx + 2.9), top }, .{ rx, mid - rail }, thin, live, live);
    c.link(.{ rx, low }, .{ rx, mid + rail }, thin, live, live);
    const end = c.uw - 1.2;
    for ([_]f32{ -1, 1 }) |side| c.link(.{ rx, mid + rail * side }, .{ end, mid + rail * side }, 0.13, amber * splat(0.95) + live * splat(0.3 * shut), amber * splat(0.75));
    const at = rx + 1.4 + (end - rx - 1.4) * @min(1.4, o.fire * o.fire * 9);
    if (at < end) {
        const s = rail * 0.72;
        const v = hot * splat(1.1);
        const corners = [_]P{ .{ at - s, mid - s }, .{ at + s * 0.8, mid - s }, .{ at + s * 2.6, mid }, .{ at + s * 0.8, mid + s }, .{ at - s, mid + s } };
        for (corners, 0..) |p, i| c.link(p, corners[(i + 1) % corners.len], 0.09, v, v);
    }

    // below it the line, on an oscilloscope
    const x0: f32 = 1.2;
    const x1 = c.uw - 1.2;
    const y0 = split + 0.5;
    const y1 = c.uh - 0.7;
    const tall = y1 - y0;
    const lines: usize = if (tall > 9) 4 else 2;
    for (0..lines + 1) |i| for (0..41) |k| {
        if (c.dots and k % 4 != 0) continue;
        const p: P = .{ x0 + (x1 - x0) * f(k) / 40, y0 + tall * f(i) / f(lines) };
        c.glow(p[0], p[1], 0.15, 0.15, amber * splat(if (k % 4 == 0) 0.42 else 0.17));
    };
    for ([4]P{ .{ x0, y0 }, .{ x1, y0 }, .{ x0, y1 }, .{ x1, y1 } }) |p| {
        const dx: f32 = if (p[0] == x0) 1.6 else -1.6;
        const dy: f32 = if (p[1] == y0) 0.9 else -0.9;
        c.link(p, .{ p[0] + dx, p[1] }, thin, amber * splat(0.6), amber * splat(0.6));
        c.link(p, .{ p[0], p[1] + dy }, thin, amber * splat(0.6), amber * splat(0.6));
    }
    const flat = y1 - 0.45;
    if (o.idle) { // nothing but a dot on its way
        const x = x0 + (x1 - x0) * frac(o.t * 0.45);
        c.link(.{ x0, flat }, .{ x, flat }, 0.09, amber * splat(0.12), hot * splat(1.0));
        c.glow(x, flat, 0.9, 0.9, hot * splat(1.8));
        return;
    }
    const head = x0 + (x1 - x0) * std.math.clamp(o.head, 0, 1);
    var last: ?P = null;
    for (o.trace, 0..) |v, i| {
        const x = x0 + (x1 - x0) * f(i) / f(@max(2, o.trace.len) - 1);
        if (x > head) break;
        const p: P = .{ x, flat - v * (tall - 1.3) };
        const fresh = @exp(-(head - x) * 0.10);
        const col = mix(amber, hot, fresh) * splat(0.62 + 0.75 * fresh);
        if (last) |b| {
            c.link(b, p, 0.10, col, col);
            if (!c.dots) c.link(b, p, 0.55, col * splat(0.13), col * splat(0.13));
        }
        last = p;
    }
    const p = last orelse P{ x0, flat };
    c.link(.{ p[0], p[1] }, .{ p[0], y1 }, 0.06, amber * splat(0.55), amber * splat(0.2));
    c.glow(p[0], p[1], 0.95, 0.95, hot * splat(1.9));
}
