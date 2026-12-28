// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! The progress bars of the classic themes, and their emblems.
//!
//! Every bar is exactly as wide as pacman's: `width` cells between its edges,
//! plus 7. Parallel downloads move the cursor and must never wrap.

const std = @import("std");
const Allocator = std.mem.Allocator;
const text = @import("text.zig");
const theme = @import("theme.zig");
const draw = @import("draw.zig");
const sprites = @import("sprites.zig");
const Kit = theme.Kit;
const Sprite = sprites.Sprite;
const Rgb = text.Rgb;
const Error = text.Error;
const rgb = theme.rgb;
const lerp = text.lerp;
const flt = text.flt;
const reset = text.reset;
const bold = "\x1b[1m";
const paper = theme.paper;

/// Rounds like the original: exact halves to the even neighbor.
fn round(v: f64) i64 {
    return text.int(text.halfEven(v, 1));
}

/// Even noise 0..1.
pub fn noise(a: i64, b: i64, c: i64) f64 {
    var h: u32 = @truncate(@as(u64, @bitCast(a *% 374761393 +% b *% 668265263 +% c *% 2246822519)));
    h = (h ^ (h >> 13)) *% 1274126177;
    return flt((h ^ (h >> 16)) & 0xFFFF) / 65535.0;
}

/// Swings between 0 and 1.
fn wave(v: f64) f64 {
    return 0.5 + 0.5 * @sin(v);
}

fn glyph(set: []const u8, k: i64) []const u8 {
    const from = text.offset(set, @intCast(@mod(k, @as(i64, @intCast(text.count(set))))));
    return set[from..][0..text.next(set[from..]).len];
}

const Pen = struct {
    a: Allocator,
    k: *Kit,
    /// Null when the bar is too narrow for pictures.
    sheet: ?*sprites.Sheet,
    out: text.Buf = .empty,
    w: i64,
    pct: usize,
    t: i64,

    fn put(p: *Pen, c: Rgb, s: []const u8) Error!void {
        try p.out.print(p.a, "{f}{s}", .{ c, s });
    }

    fn fat(p: *Pen, c: Rgb, s: []const u8) Error!void {
        try p.out.print(p.a, bold ++ "{f}{s}", .{ c, s });
    }

    fn raw(p: *Pen, s: []const u8) Error!void {
        try p.out.appendSlice(p.a, s);
    }

    fn show(p: *Pen, s: Sprite) Error!void {
        try p.raw(try p.sheet.?.cell(p.a, s));
    }

    fn grid(p: *Pen, g: sprites.Grid) Error!void {
        try p.show(.{ .grid = g });
    }

    fn open(p: *Pen, c: Rgb, s: []const u8) Error!void {
        try p.out.print(p.a, "{f}{s}" ++ reset, .{ c, s });
    }

    fn close(p: *Pen, c: Rgb, s: []const u8, hot: Rgb, done: Rgb) Error![]const u8 {
        try p.out.print(p.a, reset ++ "{f}{s}" ++ reset ++ " " ++ bold ++ "{f}{d:>3}%" ++ reset, .{ c, s, if (p.pct >= 100) done else hot, p.pct });
        return p.out.items;
    }

    fn part(p: *const Pen) f64 {
        return flt(p.pct) / 100;
    }

    fn even(p: *const Pen) bool {
        return @mod(p.t, 2) == 0;
    }
};

/// `key` is the item being worked on; it picks bug and score in `arcade`.
pub fn bar(a: Allocator, k: *Kit, cells: usize, pct: usize, key: []const u8) Error![]const u8 {
    k.ticks += 1;
    const w = @max(6, cells);
    var p: Pen = .{
        .a = a,
        .k = k,
        .sheet = if (w >= 8) k.sheet else null,
        .w = @intCast(w),
        .pct = @min(100, pct),
        .t = @intCast(k.ticks),
    };
    return switch (k.theme) {
        .railgun => railgun(&p),
        .boss_hp => bossHp(&p),
        .matrix => matrix(&p),
        .synchro => synchro(&p),
        .thermoptik => thermoptik(&p),
        .nachleuchten => nachleuchten(&p),
        .arcade, .random, .mohawk_ii => arcade(&p, key),
    };
}

// -- arcade: a yak eats packages, four bugs get in its way, coffee turns them over

fn bugFor(key: []const u8) sprites.Bug {
    if (key.len == 0) return .segfault;
    var d: [2]u8 = undefined;
    std.crypto.hash.blake2.Blake2b(16).hash(key, &d, .{});
    return @fromBackingInt(@as(u2, @truncate(d[0])));
}

fn arcade(p: *Pen, key: []const u8) Error![]const u8 {
    const c = p.k.p;
    const w = p.w;
    const pct = p.pct;
    const t = p.t;
    const coffee = [2]i64{ @max(2, text.int(flt(w) * 0.30)), @max(4, text.int(flt(w) * 0.62)) };
    const charged = (pct >= 28 and pct <= 42) or (pct >= 60 and pct <= 99);
    const panic = pct >= 78 and !p.even();
    const edge = if (charged) c.neon else c.secondary;
    try p.open(edge, "[");
    if (pct >= 100) {
        const px = p.sheet != null;
        const star = if (px) "" else "★ ";
        const points = try p.k.score(key); // counts in a narrow bar too
        const tag = if (w >= 12) try text.fmt(p.a, " +{d} {s}", .{ points, star }) else if (px) "" else " ★ ";
        const rest = w - @as(i64, if (px) 2 else 0) - @as(i64, @intCast(text.count(tag)));
        const left = if (px) @max(0, rest - 1) else @divFloor(rest, 2);
        const right = rest - left;
        for (0..@intCast(left)) |i| try p.fat(lerp(c.neon, c.magenta, flt(i) / flt(@max(1, left))), "═");
        if (tag.len > 0) try p.fat(c.gold, tag);
        for (0..@intCast(right)) |i| try p.fat(if (px) c.magenta else lerp(c.magenta, c.gold, flt(i) / flt(@max(1, right))), "═");
        if (px) try p.grid(.floppy);
        return p.close(c.accent, "]", c.gold, c.accent);
    }
    if (p.sheet != null) {
        const at = @max(0, @min(w - 2, round(p.part() * flt(w - 2))));
        const bug_at = if (charged) w - 2 else @min(w - 2, text.int(flt(w) * 0.78) + @as(i64, if (@mod(@divFloor(t, 4), 2) == 0) 1 else 0));
        const who = bugFor(key);
        var i: i64 = 0;
        while (i < w) : (i += 1) {
            if (i == at) {
                try p.grid(if (charged and @mod(t, 3) == 0) .yak_super else ([4]sprites.Grid{ .yak_wide, .yak_mid, .yak_closed, .yak_mid })[@intCast(@mod(t, 4))]);
                i += 1;
            } else if (i == bug_at and bug_at >= at + 2) {
                try p.show(if (charged) .{ .beaten = .{ .who = who, .b = !p.even(), .hot = panic } } else .{ .bug = .{ .who = who, .b = !p.even() } });
                i += 1;
            } else if (i < at) {
                const ratio = flt(i) / flt(@max(1, w - 1));
                if (charged) {
                    try p.put(lerp(c.neon, c.accent, @mod(ratio + flt(@mod(t, 5)) * 0.08, 1.0)), if (@mod(i + t, 4) != 0) "═" else "━");
                } else try p.put(lerp(c.neon, c.magenta, ratio), "━");
            } else if ((i == coffee[0] or i == coffee[1]) and i + 1 < w and i + 1 != bug_at) {
                try p.grid(.coffee);
                i += 1;
            } else try package(p, i);
        }
        return p.close(edge, "]", c.gold, c.accent);
    }
    const at = round(p.part() * flt(w - 1));
    const bug_at = if (charged) w - 1 else @min(w - 2, text.int(flt(w) * 0.80));
    const who: usize = @backingInt(bugFor(key));
    var i: i64 = 0;
    while (i < w) : (i += 1) {
        if (i < at) {
            try p.put(lerp(c.neon, if (charged) c.accent else c.magenta, flt(i) / flt(@max(1, w - 1))), if (charged) "═" else "━");
        } else if (i == at) {
            try p.fat(if (charged and @mod(t, 3) == 0) c.white else c.gold, if (p.even()) "Y" else "y");
        } else if (i == bug_at) {
            try p.fat(if (!charged) sprites.bugs[who][0] else if (panic) c.pink else rgb(87, 150, 158), bug_letters[who]);
        } else if (i == coffee[0] or i == coffee[1]) {
            try p.fat(if (@mod(t, 3) != 0) rgb(176, 110, 62) else c.gold, "●"); // a coffee bean
        } else try package(p, i);
    }
    return p.close(edge, "]", c.gold, c.accent);
}

/// Six legs each; feelers, a drip and a lid tell them apart.
const bug_letters = [4][]const u8{ "ж", "ӝ", "җ", "ӂ" };

fn package(p: *Pen, i: i64) Error!void {
    if (@mod(i, 3) == 0) try p.put(p.k.p.text, "▪") else try p.raw(" ");
}

// -- railgun: a flat trajectory in Braille ------------------------------------

/// What has flown is bright amber, the computed rest faint dots.
pub fn parabola(out: *text.Buf, a: Allocator, cells: usize, part: f64) Allocator.Error!void {
    if (cells == 0) return;
    const at = text.idx(text.halfEven(text.clamp01(part) * flt(cells), 1));
    for (0..cells) |i| {
        var bits: u8 = 0;
        for (0..2) |half| {
            const u = (flt(2 * i + half) + 0.5) / flt(2 * cells);
            const h = 4 * u * (1 - u);
            const row: usize = @min(3, text.idx((1 - h) * 3.4));
            bits |= draw.dots[row][half];
        }
        if (i >= at) {
            if (i == at) try out.print(a, "{f}", .{rgb(82, 56, 22)});
            bits &= draw.dots[0][0] | draw.dots[1][0] | draw.dots[2][0] | draw.dots[3][0];
            try text.braille(a, out, bits);
            continue;
        }
        const near = @exp(-flt(at - (i + 1)) / @max(4, flt(cells) * 0.22));
        try out.print(a, "{f}", .{if (i + 1 == at and at < cells) theme.rail_glow else lerp(rgb(112, 62, 14), theme.rail_amber, near)});
        try text.braille(a, out, bits);
    }
    try out.appendSlice(a, reset);
}

fn railgun(p: *Pen) Error![]const u8 {
    try p.raw(" ");
    try parabola(&p.out, p.a, @intCast(p.w), p.part());
    return p.close(theme.rail_glow, " ", rgb(246, 226, 188), theme.rail_amber);
}

// -- boss-hp: health, until there is none -------------------------------------

fn bossHp(p: *Pen) Error![]const u8 {
    try p.raw(" ");
    const left = 1 - p.part();
    try @import("boss.zig").health(&p.out, p.a, @intCast(p.w), left, if (p.pct == 0) 1 else left + 0.08);
    return p.close(theme.boss_gold, if (p.pct >= 100) "†" else " ", rgb(232, 224, 210), theme.boss_gold);
}

// -- matrix: code until everything has arrived ---------------------------------

fn matrix(p: *Pen) Error![]const u8 {
    const green = theme.matrix_green;
    const deep = rgb(10, 52, 38);
    const done = p.pct >= 100;
    const filled = round(p.part() * flt(p.w));
    try p.raw(" ");
    for (0..@intCast(p.w)) |u| {
        const i: i64 = @intCast(u);
        const behind = filled - i;
        if (done) { // read and understood
            try p.put(lerp(deep, green, flt(i + 1) / flt(p.w)), "─");
        } else if (behind > 0) {
            const g = glyph("ｱｲｳｴｵｶｷｸｹｺｻｼｽｾｿﾀﾁﾂﾃﾄﾅﾆﾇﾈﾉﾊﾋﾌﾍﾎﾏﾐﾑﾒﾓﾔﾕﾖﾗﾘﾙﾚﾛﾜﾝ", i * 7 + @divFloor(p.t, 2 + @mod(i, 3)));
            try p.put(if (behind == 1) rgb(226, 255, 240) else lerp(deep, green, @exp(-flt(behind - 2) / @max(4.0, flt(p.w) * 0.3))), g);
        } else try p.put(rgb(22, 34, 30), "─");
    }
    return p.close(if (done) green else rgb(22, 34, 30), if (done) "◉" else "·", rgb(206, 222, 214), green);
}

// -- synchro: two waves find each other ---------------------------------------

const eva_orange = rgb(255, 112, 0);
const eva_green = rgb(80, 255, 130);

fn synchro(p: *Pen) Error![]const u8 {
    const t = flt(p.t);
    const px = p.sheet != null and p.w >= 10;
    const done = p.pct >= 100;
    const edge = if (done) eva_green else eva_orange;
    try p.open(edge, "▕");
    if (px) try p.show(.{ .icon = if (done) .sync_ok else if (@mod(@divFloor(p.t, 3), 2) == 0) .hex_a else .hex_b });
    const n = if (px) p.w - 2 else p.w;
    const fill = if (done) n else round(p.part() * flt(n));
    const apart = 1 - p.part();
    for (0..@intCast(n)) |u| {
        const i: i64 = @intCast(u);
        if (i == fill) {
            try p.fat(paper, "┃" ++ reset);
            continue;
        }
        const synced = i < fill;
        var bits: u8 = 0;
        for (0..2) |s| {
            const x = 2 * i + @as(i64, @intCast(s));
            const phase = flt(x) * 0.42 - t * 0.35;
            var y = 1.5 + 1.5 * @sin(phase);
            if (!synced) {
                const rough = @sin(flt(x) * 1.37 + t * 0.9) * 0.6 + (noise(x, @divFloor(p.t, 2), 5) - 0.5) * 1.4;
                y = 1.5 + 1.5 * @sin(phase + 1.8 * apart) + 2.2 * apart * rough;
            }
            bits |= draw.dots[@intCast(3 - @max(0, @min(3, round(y))))][s];
        }
        var c = lerp(eva_orange, rgb(92, 38, 0), @min(1.0, flt(i - fill) / flt(@max(1, n - fill)) * 0.9));
        if (synced) {
            const glow = wave(flt(i) * 0.45 - t * 0.5);
            c = if (done and glow > 0.92) lerp(eva_green, paper, 0.6) else lerp(rgb(20, 110, 50), eva_green, 0.45 + 0.55 * glow);
        }
        try p.put(c, "");
        try text.braille(p.a, &p.out, bits);
    }
    return p.close(edge, "▏", eva_orange, eva_green);
}

// -- thermoptik: hot where it is working, cold where it is done ---------------

/// `t` lets the air shake. Zero stands still.
pub fn embers(out: *text.Buf, a: Allocator, cells: usize, part: f64, t: i64) Allocator.Error!void {
    const at = text.idx(text.halfEven(text.clamp01(part) * flt(cells), 1));
    const hot = [_][]const u8{ "▓", "▒", "▒", "░", "░" };
    for (0..cells) |i| {
        if (i < at) {
            const near = @exp(-flt(at - (i + 1)) / @max(3, flt(cells) * 0.12));
            try out.print(a, "{f}━", .{lerp(theme.haze_blue, theme.haze_pale, if (at < cells) near else 0)});
        } else if (at > 0 and i - at < hot.len) {
            const shake: usize = if (t == 0) 0 else @intFromBool(noise(@intCast(i), t, 7) > 0.6);
            try out.print(a, "{f}{s}", .{ lerp(theme.haze_pink, rgb(96, 26, 72), flt(i - at) / 5), hot[@min(hot.len - 1, i - at + shake)] });
        } else try out.print(a, "{f}·", .{rgb(40, 52, 62)});
    }
    try out.appendSlice(a, reset);
}

/// The other way round: what has arrived is hot.
pub fn scorch(out: *text.Buf, a: Allocator, cells: usize, part: f64) Allocator.Error!void {
    const at = text.idx(text.halfEven(text.clamp01(part) * flt(cells), 1));
    for (0..cells) |i| {
        if (i >= at) {
            try out.print(a, "{f}━", .{rgb(18, 58, 82)});
            continue;
        }
        const near = @exp(-flt(at - (i + 1)) / @max(4, flt(cells) * 0.22));
        try out.print(a, "{f}━", .{if (i + 1 == at and at < cells) rgb(255, 196, 216) else lerp(rgb(118, 32, 86), theme.haze_pink, near)});
    }
    try out.appendSlice(a, reset);
}

fn thermoptik(p: *Pen) Error![]const u8 {
    try p.raw(" ");
    try embers(&p.out, p.a, @intCast(p.w), p.part(), if (p.pct >= 100) 0 else @divFloor(p.t, 2) + 1);
    return p.close(theme.haze_blue, " ", rgb(214, 230, 238), theme.haze_blue);
}

// -- nachleuchten: a line of light, as the shutter sees it ---------------------

/// Long since cooled on the left, white where it is now.
pub fn trail(out: *text.Buf, a: Allocator, cells: usize, part: f64) Allocator.Error!void {
    const at = text.idx(text.halfEven(text.clamp01(part) * flt(cells), 1));
    for (0..cells) |i| {
        const near = @exp(-flt(at -| (i + 1)) / @max(4, flt(cells) * 0.22));
        if (i >= at) {
            if (i == at) try out.print(a, "{f}", .{rgb(46, 22, 28)});
            try out.appendSlice(a, "─");
        } else try out.print(a, "{f}{s}", .{ if (i + 1 == at) theme.night_glow else lerp(rgb(92, 8, 22), theme.night_red, near), if (near > 0.5) "━" else "─" });
    }
    try out.appendSlice(a, reset);
}

fn nachleuchten(p: *Pen) Error![]const u8 {
    try p.raw(" ");
    try trail(&p.out, p.a, @intCast(p.w), p.part());
    return p.close(theme.night_glow, " ", rgb(236, 224, 222), rgb(158, 132, 134));
}

// -- emblems -------------------------------------------------------------------

/// The sign of a theme for heads and transitions.
pub fn badge(a: Allocator, k: *Kit) Error![]const u8 {
    const c = k.p;
    if (k.sheet) |s| {
        const list: []const Sprite = switch (k.theme) {
            .matrix => &.{ .{ .grid = .chip_a }, .{ .grid = .core } },
            .synchro => &.{ .{ .icon = .hex_a }, .{ .icon = .sync_ok } },
            .nachleuchten => &.{ .{ .icon = .tail_a }, .{ .icon = .spark } },
            .arcade => &.{
                .{ .grid = .yak_wide },
                .{ .bug = .{ .who = .segfault, .b = false } },
                .{ .bug = .{ .who = .race, .b = false } },
                .{ .bug = .{ .who = .leak, .b = false } },
                .{ .bug = .{ .who = .deadlock, .b = false } },
            },
            .mohawk_ii, .railgun, .boss_hp, .thermoptik, .random => &.{},
        };
        var out: text.Buf = .empty;
        for (list, 0..) |sprite, i| {
            try out.appendSlice(a, try s.cell(a, sprite));
            if (i == 0 and k.theme == .arcade) try out.append(a, ' ');
        }
        if (list.len > 0) return out.items;
    }
    return switch (k.theme) {
        .railgun => text.fmt(a, bold ++ "{f}─┼─" ++ reset, .{theme.rail_amber}),
        .boss_hp => text.fmt(a, bold ++ "{f}†" ++ reset, .{theme.boss_gold}),
        .matrix => text.fmt(a, bold ++ "{f}⟦ｱ⟧" ++ reset, .{c.primary}),
        .synchro => text.fmt(a, bold ++ "{f}◢◤{f}≈" ++ reset, .{ eva_orange, eva_green }),
        .thermoptik => text.fmt(a, "{f}░{f}▒{f}█" ++ reset, .{ text.shade(theme.haze_pink, 0.7), theme.haze_pink, theme.haze_blue }),
        .nachleuchten => text.fmt(a, bold ++ "{f}━▶" ++ reset, .{theme.night_red}),
        .arcade => text.fmt(a, bold ++ "{f}Y" ++ reset ++ " {f}ж{f}ӝ{f}җ{f}ӂ" ++ reset, .{
            c.gold, sprites.bugs[0][0], sprites.bugs[1][0], sprites.bugs[2][0], sprites.bugs[3][0],
        }),
        .mohawk_ii, .random => text.fmt(a, "{f}⠤{f}⠤{f}⠶" ++ reset ++ "{f}Λ" ++ reset, .{ k.roles.ramp(0.2), k.roles.ramp(0.6), k.roles.ramp(1), k.roles.text }),
    };
}

/// The picture a finished demo ends with.
pub fn trophy(a: Allocator, k: *Kit) Error![]const u8 {
    const s = k.sheet orelse return "✦";
    return s.cell(a, switch (k.theme) {
        .matrix => .{ .grid = .core },
        .synchro => .{ .icon = .sync_ok },
        .nachleuchten => .{ .icon = .spark },
        .arcade, .railgun, .boss_hp, .thermoptik, .mohawk_ii, .random => .{ .grid = .star },
    });
}

const testing = std.testing;

test "every bar is as wide as pacman's" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var sheet: sprites.Sheet = try .init(testing.allocator, .{});
    defer sheet.deinit();
    for (theme.Theme.all) |t| {
        if (t == .random or t == .mohawk_ii) continue;
        for ([_]?*sprites.Sheet{ null, &sheet }) |s| {
            var k: Kit = .init(testing.allocator, t, .{}, .{}, s);
            defer k.deinit();
            for (6..70) |w| for (0..101) |pct| {
                const got = text.width(try bar(arena.allocator(), &k, w, pct, "foo"));
                if (got != w + 7) std.debug.print("{t}, width {d}, {d} %\n", .{ t, w, pct });
                try testing.expectEqual(w + 7, got);
            };
            _ = arena.reset(.retain_capacity);
        }
    }
}
