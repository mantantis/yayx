// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! The progress bars of the ten classic themes, and their emblems.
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
fn noise(a: i64, b: i64, c: i64) f64 {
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
        .katana => katana(&p),
        .boss_hp => bossHp(&p),
        .matrix => matrix(&p),
        .synchro => synchro(&p),
        .thermoptik => thermoptik(&p),
        .konsens => konsens(&p),
        .nachleuchten => nachleuchten(&p),
        .mohawk => mohawk(&p),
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

// -- railgun: a plasma shot on its way to the target --------------------------

fn railgun(p: *Pen) Error![]const u8 {
    const c = p.k.p;
    const w = p.w;
    const t = p.t;
    const px = p.sheet != null;
    try p.open(c.track, "▕");
    if (p.pct >= 100) {
        if (px) try p.grid(.muzzle);
        const n = if (px) w - 4 else w;
        for (0..@intCast(n)) |u| {
            const i: i64 = @intCast(u);
            const col = lerp(c.secondary, c.accent, flt(i) / flt(@max(1, n - 1)));
            if (px) {
                try p.fat(col, if (@mod(i + t, 3) == 0) "═" else "━");
            } else if (i == n - 1) try p.fat(c.white, "✦") else try p.fat(col, "━");
        }
        if (px) try p.grid(.boom);
        return p.close(if (px) c.accent else c.track, "▏", c.accent, c.accent);
    }
    const hot = lerp(c.secondary, c.accent, p.part());
    if (px) {
        const at = @max(2, @min(w - 2, 2 + round(p.part() * flt(@max(0, w - 4)))));
        try p.grid(.muzzle);
        var i: i64 = 2;
        while (i < w) : (i += 1) {
            if (p.pct > 0 and i == at) {
                try p.grid(if (p.even()) .bolt_a else .bolt_b);
                i += 1;
            } else if (i == w - 2 and w - 2 >= at + 2) {
                try p.grid(.target);
                i += 1;
            } else if (p.pct > 0 and i < at) {
                try beam(p, at - i, flt(i - 2) / flt(@max(1, w - 2)), if (@mod(i + t, 4) == 0) "═" else "━");
            } else try rail(p, i, 0.45);
        }
        return p.close(c.track, "▏", hot, c.accent);
    }
    const exact = p.part() * flt(w);
    const filled = text.int(exact);
    const frac = exact - flt(filled);
    var i: i64 = 0;
    while (i < w) : (i += 1) {
        if (i < filled) {
            try beam(p, filled - i, flt(i) / flt(@max(1, w - 1)), if (@mod(i + t, 5) != 0) "━" else "═");
        } else if (i == filled and p.pct > 0) {
            if (frac > 0.35) try p.fat(c.white, glyph("❯»◈✦▸◆", t)) else try p.fat(c.accent, glyph(" ▏▎▍▌▋▊▉", @min(7, @max(1, text.int(frac * 8)))));
        } else try rail(p, i, 0.35);
    }
    return p.close(c.track, "▏", hot, c.accent);
}

fn beam(p: *Pen, behind: i64, ratio: f64, s: []const u8) Error!void {
    const c = p.k.p;
    try p.fat(if (behind <= 2) lerp(c.white, c.accent, flt(behind) / 3) else lerp(c.secondary, c.primary, ratio), s);
}

fn rail(p: *Pen, i: i64, light: f64) Error!void {
    const c = p.k.p;
    if (@mod(i - p.t, 6) == 0) try p.put(lerp(c.track, c.secondary, light), "·") else try p.put(c.track, "┄");
}

// -- katana: a neon blade cuts a crystal of data ------------------------------

fn katana(p: *Pen) Error![]const u8 {
    const c = p.k.p;
    const w = p.w;
    const t = p.t;
    const px = p.sheet != null;
    const ember = rgb(150, 28, 72);
    try p.open(c.magenta, "⟨");
    if (p.pct >= 100) {
        const n = if (px) w - 2 else w;
        for (0..@intCast(n)) |u| {
            const i: i64 = @intCast(u);
            try p.fat(lerp(c.magenta, c.white, wave(flt(i + t) * 0.45) * 0.7), if (px or i < n - 1) "▰" else "✦");
        }
        if (px) try p.grid(.sliced);
        return p.close(if (px) c.secondary else c.magenta, "⟩", c.secondary, c.secondary);
    }
    const hot = lerp(c.magenta, c.secondary, p.part());
    const at = if (px) @max(0, @min(w - 2, round(p.part() * flt(w - 2)))) else round(p.part() * flt(w));
    var i: i64 = 0;
    while (i < w) : (i += 1) {
        const behind = at - i;
        if (px and i == at) {
            try p.grid(if (p.even()) .blade_a else .blade_b);
            i += 1;
        } else if (px and i == w - 2 and w - 2 >= at + 2) {
            try p.grid(.crystal);
            i += 1;
        } else if (!px and behind == 1) {
            try p.fat(c.white, glyph("╱❯⟩✧", t));
        } else if (behind > 0 and behind <= @as(i64, if (px) 3 else 4)) {
            try p.fat(lerp(c.secondary, c.white, 1 - flt(behind - 1) / @as(f64, if (px) 3 else 4)), "▰");
        } else if (behind > 0) {
            try p.put(lerp(ember, c.magenta, flt(i) / flt(@max(1, at))), "━");
        } else if (behind == 0 and p.pct > 0) {
            try p.put(c.warn, "░");
        } else try p.put(c.track, if (@mod(i, 3) == 0) "▫" else "─");
    }
    return p.close(c.magenta, "⟩", hot, c.secondary);
}

// -- boss-hp: a health bar melting away ---------------------------------------

fn bossHp(p: *Pen) Error![]const u8 {
    const c = p.k.p;
    const w = p.w;
    const px = p.sheet != null;
    const done = p.pct >= 100;
    const edge = if (done) c.primary else c.danger;
    try p.out.print(p.a, bold ++ "{f}┃" ++ reset, .{edge});
    if (done) {
        const label = if (w >= @as(i64, if (px) 11 else 9)) " SLAIN " else " OK ";
        const room = w - @as(i64, @intCast(label.len)) - @as(i64, if (px) 2 else 0);
        const left = @divFloor(@max(0, room), 2);
        if (px) try p.grid(.crown);
        try p.put(c.primary, try text.repeat(p.a, "═", @intCast(left)));
        try p.fat(c.white, label);
        try p.raw(reset);
        try p.put(c.primary, try text.repeat(p.a, "═", @intCast(@max(0, room - left))));
        try p.raw(reset ++ bold);
        return bossEnd(p, edge, c.primary);
    }
    const pulse = wave(flt(p.t) * 0.8);
    const lo, const hi = if (p.pct < 35)
        .{ rgb(180, 20, 65), c.danger }
    else if (p.pct < 75)
        .{ c.danger, c.warn }
    else
        .{ lerp(rgb(220, 20, 40), c.white, pulse * 0.55), lerp(c.warn, c.white, pulse * 0.7) };
    const area = if (px) w - 2 else w;
    const left = @max(0, @min(area, text.int(@ceil(flt(100 - p.pct) / 100.0 * flt(area)))));
    if (px) try p.grid(if (p.pct >= 65 and p.even()) .skull_b else .skull_a);
    var i: i64 = 0;
    while (i < area) : (i += 1) {
        const last = i == left - 1 and p.pct > 0;
        if (px and p.pct > 0 and i == left and left + 2 <= area) {
            try p.grid(if (p.even()) .hit_a else .hit_b);
            i += 1;
        } else if (i < left) {
            if (last and !px) try p.fat(c.white, "▓") else try p.put(lerp(lo, hi, flt(i) / flt(@max(1, left))), if (last) "▓" else "█");
        } else if (!px and i == left and p.pct > 0) {
            try p.put(c.gold, "▒");
        } else try p.put(c.track, if (!px and i == left + 1 and p.pct > 0) "░" else "·");
    }
    try p.raw(reset ++ bold);
    return bossEnd(p, edge, lerp(c.danger, c.gold, p.part()));
}

fn bossEnd(p: *Pen, edge: Rgb, hot: Rgb) Error![]const u8 {
    try p.out.print(p.a, "{f}┃" ++ reset ++ " " ++ bold ++ "{f}{d:>3}%" ++ reset, .{ edge, hot, p.pct });
    return p.out.items;
}

// -- matrix: katakana streaming into the core ---------------------------------

fn matrix(p: *Pen) Error![]const u8 {
    const c = p.k.p;
    const t = p.t;
    const px = p.sheet != null;
    const done = p.pct >= 100;
    try p.open(c.primary, "⟦");
    if (px) try p.grid(if (p.even()) .chip_a else .chip_b);
    const n = if (px) p.w - 4 else p.w;
    const filled = round(p.part() * flt(n));
    for (0..@intCast(n)) |u| {
        const i: i64 = @intCast(u);
        const behind = filled - i;
        if (done) {
            try p.fat(lerp(c.primary, c.accent, flt(@mod(i, 5)) / 4), "█");
        } else if (behind > 0) {
            const g = glyph("ｱｲｳｴｵｶｷｸｹｺｻｼｽｾｿﾀﾁﾂﾃﾄﾅﾆﾇﾈﾉ01", i * 3 + t);
            if (behind <= 3) {
                try p.fat(if (behind == 1) c.white else c.accent, g);
            } else try p.put(lerp(rgb(22, 95, 75), c.primary, wave((flt(i) - flt(t) * 0.7) * 0.5)), g);
        } else try p.put(c.track, glyph("⠁⠂⠄⠈⠐⠠", i + t));
    }
    if (px) try p.grid(.core);
    return p.close(if (done and px) c.accent else c.primary, "⟧", if (done and px) c.accent else c.primary, c.accent);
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

// -- thermoptik: a cloaked bar, breaking cover at 85 % ------------------------

const thermo_cyan = rgb(90, 225, 255);
const thermo_deep = rgb(0, 105, 128);
const thermo_track = rgb(24, 34, 38);

fn thermoptik(p: *Pen) Error![]const u8 {
    const px = p.sheet != null and p.w >= 10;
    const eye: i64 = if (px) 2 else 1;
    const done = p.pct >= 100;
    const edge = if (done) thermo_cyan else thermo_track;
    const n = p.w - eye;
    try p.open(edge, "▕");
    if (done) {
        for (0..@intCast(n)) |u| {
            const i: i64 = @intCast(u);
            var c = lerp(thermo_deep, thermo_cyan, flt(i) / flt(@max(1, n - 1)));
            if (@mod(i - p.t, n + 8) < 2) c = lerp(c, rgb(235, 252, 255), 0.75);
            try p.fat(c, "━");
        }
        if (px) try p.show(.{ .icon = .eye_open }) else try p.fat(thermo_cyan, "◉");
        return p.close(edge, "▏", thermo_cyan, thermo_cyan);
    }
    const at = round(p.part() * flt(n));
    const unstable = @max(0.0, (flt(p.pct) - 85) / 15.0);
    const t = flt(p.t);
    var i: i64 = 0;
    while (i < p.w) : (i += 1) {
        if (i == at) {
            if (px) try p.show(.{ .icon = if (@mod(@divFloor(p.t, 5), 2) == 0) .eye_a else .eye_b }) else try p.fat(thermo_cyan, "◉");
            i += eye - 1;
        } else if (i < at) {
            const ripple = 0.5 + 0.5 * @sin(flt(i) * 0.9 - t * 0.5) * @cos(flt(i) * 0.31 + t * 0.17);
            const r = noise(i, @divFloor(p.t, 2), 7);
            if (unstable > 0 and r < unstable * 0.4) {
                try p.put(lerp(thermo_deep, thermo_cyan, noise(i, p.t, 3)), if (r < unstable * 0.15) "▓" else "━");
            } else try p.put(lerp(rgb(6, 10, 12), rgb(36, 56, 64), @min(1.0, ripple * 0.85 + r * 0.25)), if (ripple > 0.78) "▒" else "░");
        } else if (@mod(i, 3) == 0) try p.put(thermo_track, "·") else try p.raw(" ");
    }
    return p.close(edge, "▏", lerp(rgb(60, 80, 88), thermo_cyan, p.part() * p.part()), thermo_cyan);
}

// -- konsens: Clotho spins the thread, Lachesis measures, Atropos cuts --------

const vote_amber = rgb(255, 170, 0);
const vote_dim = rgb(110, 72, 0);
const vote_green = rgb(70, 255, 130);
pub const fates = [3][]const u8{ "Κ", "Λ", "Α" };

fn konsens(p: *Pen) Error![]const u8 {
    const big = p.w >= 14;
    const px = p.sheet != null and big;
    const done = p.pct >= 100;
    const edge = if (done) vote_green else vote_amber;
    const n = p.w - 1 - 3 * @as(i64, if (big) 2 else 1);
    const fill = if (done) n else round(p.part() * flt(n));
    try p.open(edge, "▕");
    for (0..@intCast(n)) |u| {
        const i: i64 = @intCast(u);
        const mark = n >= 6 and (i == @divFloor(n, 3) or i == @divFloor(2 * n, 3));
        if (i < fill) {
            const c = if (done) vote_green else lerp(vote_amber, rgb(255, 222, 140), 0.3 * wave(flt(i) * 0.6 - flt(p.t) * 0.5));
            try p.put(c, if (mark) "┃" else "━");
        } else try p.put(vote_dim, if (mark) "┆" else "╌");
    }
    try p.raw(reset ++ " ");
    const agreed = @as(usize, @intFromBool(p.pct >= 34)) + @intFromBool(p.pct >= 67) + @intFromBool(done);
    const beat = @mod(@divFloor(p.t, 3), 2) == 0;
    for (fates, 0..) |name, i| {
        const state: sprites.Fate = if (i < agreed) .ok else if (i > agreed) .idle else if (beat) .wait_a else .wait_b;
        if (px) {
            try p.show(.{ .fate = .{ .who = @intCast(i), .state = state } });
            continue;
        }
        try p.fat(switch (state) {
            .ok => vote_green,
            .wait_a => vote_amber,
            .wait_b => vote_dim,
            else => rgb(70, 50, 0),
        }, name);
        if (big) try p.raw(" ");
        try p.raw(reset);
    }
    return p.close(edge, "▏", vote_amber, vote_green);
}

// -- nachleuchten: a tail light with afterglow --------------------------------

const night_deep = rgb(90, 0, 16);
const night_red = rgb(235, 22, 44);
const night_hot = rgb(255, 110, 90);
const night_white = rgb(255, 236, 226);
const night_gold = rgb(255, 200, 80);

fn nachleuchten(p: *Pen) Error![]const u8 {
    const px = p.sheet != null and p.w >= 10;
    const head: i64 = if (px) 2 else 1;
    const n = p.w - head;
    const done = p.pct >= 100;
    try p.open(if (done) night_red else night_deep, "▕");
    if (done) { // full stop: a glowing brake mark, sparks at its end
        for (0..@intCast(n)) |u| {
            const i: i64 = @intCast(u);
            var c = lerp(night_deep, night_hot, std.math.pow(f64, flt(i) / flt(@max(1, n - 1)), 1.5));
            if (@mod(i + p.t, 6) == 0) c = lerp(c, night_gold, 0.5);
            try p.fat(c, if (@mod(i + p.t, 4) != 0) "━" else "╍");
        }
        if (px) try p.show(.{ .icon = .spark }) else try p.fat(night_gold, "✦");
        return p.close(night_red, "▏", night_hot, night_gold);
    }
    const at = round(p.part() * flt(n));
    const decay = @max(3.0, flt(n) * 0.45);
    var i: i64 = 0;
    while (i < p.w) : (i += 1) {
        if (i == at) {
            if (px) try p.show(.{ .icon = if (p.even()) .tail_a else .tail_b }) else try p.fat(night_white, "▶");
            i += head - 1;
        } else if (i < at) {
            const d = at - i;
            const light = @exp(-flt(d - 1) / decay);
            var c = if (d == 1) lerp(night_hot, night_white, 0.45) else lerp(night_deep, night_red, light);
            if (d == 3) c = lerp(c, rgb(255, 40, 150), 0.35); // chromatic aberration behind the light
            try p.put(c, if (light > 0.3 and @mod(i + p.t, 7) == 0) "═" else if (light > 0.55) "━" else if (light > 0.22) "─" else "╌");
        } else if (i == at + head) {
            try p.put(lerp(rgb(60, 200, 255), .black, 0.5), "─");
        } else if (@mod(i + p.t * 2, 9) < 2) {
            try p.put(rgb(28, 34, 74), "─");
        } else if (noise(i, p.t, 11) < 0.05) {
            try p.put(rgb(80, 70, 100), "·"); // film grain
        } else try p.raw(" ");
    }
    return p.close(night_deep, "▏", lerp(night_red, night_hot, p.part()), night_gold);
}

// -- mohawk: a needle of light on a hairline ----------------------------------

fn mohawk(p: *Pen) Error![]const u8 {
    const pink = p.k.p.pink;
    const cyan = p.k.p.cyan;
    const needle = rgb(255, 236, 246);
    const edge = text.shade(cyan, 0.45);
    const px = p.sheet != null and p.w >= 10;
    const head: i64 = if (px) 2 else 1;
    const n = p.w - head;
    try p.put(edge, "▕");
    if (p.pct >= 100) { // a single point of light runs along the line
        const spot = @mod(p.t * 2, @max(1, n));
        for (0..@intCast(n)) |u| {
            const i: i64 = @intCast(u);
            const c = text.shade(lerp(pink, cyan, flt(i) / flt(@max(1, n - 1))), 0.8);
            try p.put(switch (@abs(i - spot)) {
                0 => needle,
                1 => lerp(c, needle, 0.4),
                else => c,
            }, "─");
        }
        if (px) try p.show(.{ .needle = .spark }) else try p.put(cyan, "✧");
        return p.close(edge, "▏", cyan, cyan);
    }
    const at = round(p.part() * flt(n));
    const decay = @max(3.0, flt(n) * 0.4);
    var i: i64 = 0;
    while (i < p.w) : (i += 1) {
        if (i == at) {
            if (px) try p.show(.{ .needle = if (p.even()) .tail_a else .tail_b }) else try p.put(needle, "▸");
            i += head - 1;
        } else if (i < at) {
            const d = at - i;
            const light = @exp(-flt(d - 1) / decay);
            try p.put(if (d == 1) lerp(pink, needle, 0.3) else lerp(text.shade(pink, 0.2), pink, light), if (light > 0.22) "─" else "╌");
        } else {
            const gap = i - at - head;
            if (@mod(gap, 2) == 1) {
                try p.raw(" ");
            } else try p.put(text.shade(cyan, if (@mod(i - p.t, 14) == 0) 0.6 else if (gap == 0) 0.42 else 0.24), "·");
        }
    }
    return p.close(edge, "▏", lerp(pink, cyan, p.part()), cyan);
}

// -- emblems -------------------------------------------------------------------

/// The sign of a theme for heads and transitions.
pub fn badge(a: Allocator, k: *Kit) Error![]const u8 {
    const c = k.p;
    if (k.sheet) |s| {
        const list: []const Sprite = switch (k.theme) {
            .railgun => &.{ .{ .grid = .muzzle }, .{ .grid = .bolt_a }, .{ .grid = .target } },
            .katana => &.{ .{ .grid = .blade_a }, .{ .grid = .sliced } },
            .boss_hp => &.{ .{ .grid = .skull_b }, .{ .grid = .hit_a }, .{ .grid = .crown } },
            .matrix => &.{ .{ .grid = .chip_a }, .{ .grid = .core } },
            .synchro => &.{ .{ .icon = .hex_a }, .{ .icon = .sync_ok } },
            .thermoptik => &.{.{ .icon = .eye_open }},
            .konsens => &.{ .{ .fate = .{ .who = 0, .state = .ok } }, .{ .fate = .{ .who = 1, .state = .ok } }, .{ .fate = .{ .who = 2, .state = .wait_a } } },
            .nachleuchten => &.{ .{ .icon = .tail_a }, .{ .icon = .spark } },
            .mohawk => &.{ .{ .needle = .tail_a }, .{ .needle = .spark } },
            .arcade => &.{
                .{ .grid = .yak_wide },
                .{ .bug = .{ .who = .segfault, .b = false } },
                .{ .bug = .{ .who = .race, .b = false } },
                .{ .bug = .{ .who = .leak, .b = false } },
                .{ .bug = .{ .who = .deadlock, .b = false } },
            },
            .mohawk_ii, .random => &.{},
        };
        var out: text.Buf = .empty;
        for (list, 0..) |sprite, i| {
            try out.appendSlice(a, try s.cell(a, sprite));
            if (i == 0 and k.theme == .arcade) try out.append(a, ' ');
        }
        if (list.len > 0) return out.items;
    }
    return switch (k.theme) {
        .railgun => text.fmt(a, bold ++ "{f}⚡Λ" ++ reset, .{c.accent}),
        .katana => text.fmt(a, bold ++ "{f}⟨╱⟩" ++ reset, .{c.magenta}),
        .boss_hp => text.fmt(a, bold ++ "{f}┃☠┃" ++ reset, .{c.danger}),
        .matrix => text.fmt(a, bold ++ "{f}⟦ｱ⟧" ++ reset, .{c.primary}),
        .synchro => text.fmt(a, bold ++ "{f}◢◤{f}≈" ++ reset, .{ eva_orange, eva_green }),
        .thermoptik => text.fmt(a, bold ++ "{f}◉" ++ reset, .{thermo_cyan}),
        .konsens => text.fmt(a, bold ++ "{f}Κ Λ {f}Α" ++ reset, .{ vote_green, vote_amber }),
        .nachleuchten => text.fmt(a, bold ++ "{f}━▶" ++ reset, .{night_red}),
        .mohawk => text.fmt(a, "{f}─{f}▸" ++ reset, .{ c.pink, c.cyan }),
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
        .railgun => .{ .grid = .boom },
        .katana => .{ .grid = .sliced },
        .boss_hp => .{ .grid = .crown },
        .matrix => .{ .grid = .core },
        .synchro => .{ .icon = .sync_ok },
        .thermoptik => .{ .icon = .eye_open },
        .konsens => .{ .fate = .{ .who = 2, .state = .ok } },
        .nachleuchten => .{ .icon = .spark },
        .mohawk => .{ .needle = .spark },
        .arcade, .mohawk_ii, .random => .{ .grid = .star },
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
            var k: Kit = .init(testing.allocator, t, .{}, .{}, s, true, .off);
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
