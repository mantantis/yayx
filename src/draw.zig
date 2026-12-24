// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! The `mohawk-ii` look: one run is one drawing. A thin ridge on the left ties
//! all phases together, downloads rise as mountains of light, installing forges
//! the Λ blade. In Kitty with real pixels, everywhere else in Braille.

const std = @import("std");
const Allocator = std.mem.Allocator;
const text = @import("text.zig");
const lines = @import("lines.zig");
const kitty = @import("kitty.zig");
const sysinfo = @import("sysinfo.zig");
const Roles = @import("ichor.zig").Roles;
const lang = @import("lang.zig");
const Kit = @import("theme.zig").Kit;
const Buf = text.Buf;
const Rgb = text.Rgb;
const Error = text.Error;
const reset = text.reset;
const flt = text.flt;
const int = text.int;
const fmt = text.fmt;

/// The drawing never gets wider than this.
pub const max_width = 100;

pub const dots = [4][2]u8{ .{ 0x01, 0x08 }, .{ 0x02, 0x10 }, .{ 0x04, 0x20 }, .{ 0x40, 0x80 } };

pub const List = std.ArrayList([]const u8);

/// Everything a drawing needs for one frame. `a` lives until the frame is written.
pub const Ctx = struct {
    a: Allocator,
    c: Roles,
    l: lang.Lang,
    greek: bool,
    px: ?*kitty.Pixels,
    cols: usize,
    rows: usize,
    forms: *Forms,
    k: *Kit,

    pub fn t(x: Ctx, en: []const u8, de: []const u8) []const u8 {
        return if (x.l == .en) en else de;
    }

    pub fn width(x: Ctx) usize {
        return @min(max_width, x.cols -| 1);
    }

    pub fn ridge(x: Ctx) Error![]const u8 {
        return fmt(x.a, "{f}│" ++ reset, .{x.c.rail});
    }

    pub fn rate(x: Ctx, v: f64) Error![]const u8 {
        return text.humanRate(x.a, v, x.l);
    }

    pub fn size(x: Ctx, v: f64) Error![]const u8 {
        return text.humanSize(x.a, v, x.l);
    }

    pub fn hl(x: Ctx, s: []const u8, base: Rgb, val: Rgb) Error![]const u8 {
        return text.hl(x.a, s, base, val);
    }
};

/// Turns an indent of three spaces into the ridge, width unchanged.
pub fn onRidge(x: Ctx, line: []const u8) Error![]const u8 {
    var i: usize = 0;
    while (i < line.len and line[i] == 0x1b and i + 1 < line.len and line[i + 1] == '[') {
        const n = text.escLen(line[i..]);
        if (line[i + n - 1] != 'm') return line;
        i += n;
    }
    if (!std.mem.startsWith(u8, line[i..], "   ")) return line;
    return fmt(x.a, "{s}{s}  {s}", .{ try x.ridge(), line[0..i], line[i + 3 ..] });
}

pub fn pad(x: Ctx) usize {
    return if (x.greek) 14 else 7;
}

pub const PhaseOpts = struct { again: bool = false, clock: []const u8 = "", width: usize = 0 };

pub fn phaseLine(x: Ctx, p: lines.Phase, body: []const u8, o: PhaseOpts) Error![]const u8 {
    const hot: Rgb = switch (p) {
        .ERR, .ASK => x.c.signal,
        .WARN => x.c.time,
        else => x.c.accent,
    };
    const node = switch (p) {
        .ERR => "✗",
        .WARN => "▲",
        .ASK => "◆",
        else => "◇",
    };
    const tag = @tagName(p);
    const head = if (o.again)
        try fmt(x.a, "{s}  {s}", .{ try x.ridge(), try text.spaces(x.a, pad(x)) })
    else if (x.greek)
        try fmt(x.a, "{f}{s}  {s} {f}{s}", .{ hot, node, tag, x.c.faint(), try text.pad(x.a, p.greek(), pad(x) -| tag.len -| 1) })
    else
        try fmt(x.a, "{f}{s}  {s}", .{ hot, node, try text.pad(x.a, tag, pad(x)) });
    const out = try fmt(x.a, "{s}  {f}{s}" ++ reset, .{ head, if (o.again) x.c.text_dim else x.c.text, body });
    const gap = o.width -| text.width(out) -| o.clock.len;
    if (o.clock.len == 0 or gap < 2) return out;
    return fmt(x.a, "{s}{s}{f}{s}" ++ reset, .{ out, try text.spaces(x.a, gap), x.c.muted, o.clock });
}

/// Text with a gradient of light, spaces stay plain.
pub fn gradient(x: Ctx, s: []const u8, lo: f64, hi: f64) Error![]const u8 {
    var out: Buf = .empty;
    const n = flt(@max(2, text.count(s)) - 1);
    var i: usize = 0;
    var k: usize = 0;
    while (i < s.len) : (k += 1) {
        const g = text.next(s[i..]);
        if (g.cp != ' ') try out.print(x.a, "{f}", .{x.c.ramp(lo + (hi - lo) * flt(k) / n)});
        try out.appendSlice(x.a, s[i..][0..g.len]);
        i += g.len;
    }
    try out.appendSlice(x.a, reset);
    return out.items;
}

/// A blade lying on its side, `cells` + 7 wide including the percentage.
pub fn bar(x: Ctx, cells: usize, pct: usize, tick: usize) Error![]const u8 {
    const c = x.c;
    const num = try fmt(x.a, reset ++ "  {f}{d:>3}%" ++ reset, .{ if (pct < 100) c.text else c.accent, pct });
    if (x.px) |px| return fmt(x.a, " {s}{s}", .{ try px.bar(x.a, cells, pct), num });
    const n = cells * 2;
    const head = if (pct >= 100) n else pct * n / 100;
    const decay = @max(6.0, flt(n) * 0.30);
    var out: Buf = .empty;
    try out.append(x.a, ' ');
    for (0..cells) |cell| {
        var bits: u8 = 0;
        var near: f64 = 0;
        for (0..2) |k| {
            const at = cell * 2 + k;
            if (at >= head) {
                if (at % 2 == 0) bits |= dots[2][k];
                continue;
            }
            const d = flt(head - 1 - at);
            const glow = if (pct >= 100) 0 else @exp(-d / decay);
            near = @max(near, glow);
            bits |= dots[2][k];
            if (glow == 0 or d < 1) continue;
            // dust of light streaming towards the tip
            const dust = [3]struct { usize, f64 }{
                .{ 1, if (d < 5) 1 else glow }, .{ 0, if (d > 3) glow * 0.55 else 0 }, .{ 3, if (d > 2) glow * 0.4 else 0 },
            };
            for (dust) |s| {
                const col: usize = @intCast(@mod(@as(i64, @intCast(at)) - @as(i64, @intCast(tick)), 4));
                if ((kitty.bayer[s[0]][col] + 0.5) / 16 < s[1]) bits |= dots[s[0]][k];
            }
        }
        const col = if (cell * 2 >= head)
            c.bridge
        else if (pct >= 100)
            c.ramp(0.1 + 0.8 * flt(cell) / flt(@max(2, cells) - 1))
        else
            c.ramp(0.12 + 0.88 * near);
        try out.print(x.a, "{f}", .{col});
        try text.braille(x.a, &out, bits);
    }
    try out.appendSlice(x.a, num);
    return out.items;
}

/// Fine progress line. `frac` null: unknown, a point of light swings along the track.
pub fn hairline(x: Ctx, cells_raw: usize, frac: ?f64, acc: Rgb, t: f64) Error![]const u8 {
    const cells = @max(4, cells_raw);
    const track = x.k.tones.track;
    var out: Buf = .empty;
    if (frac) |f| {
        const done = if (f >= 1) cells else @min(cells - 1, text.idx(f * flt(cells)));
        const lo = text.shade(acc, 0.45);
        for (0..done) |i| try out.print(x.a, "{f}─", .{text.lerp(lo, acc, flt(i + 1) / flt(@max(1, done)))});
        if (done < cells) {
            try out.print(x.a, "{f}•{f}", .{ Rgb.white, track });
            for (done + 1..cells) |_| try out.appendSlice(x.a, "┈");
        }
    } else {
        const pos = int((0.5 - 0.5 * @cos(t * 2.4)) * flt(cells - 1));
        for (0..cells) |i| {
            const d = @abs(@as(i64, @intCast(i)) - pos);
            if (d == 0) {
                try out.print(x.a, "{f}•", .{Rgb.white});
            } else if (d <= 3) {
                try out.print(x.a, "{f}─", .{text.lerp(track, acc, 1 - flt(d) / 4)});
            } else {
                try out.print(x.a, "{f}┈", .{track});
            }
        }
    }
    try out.appendSlice(x.a, reset);
    return out.items;
}

// -- head of a run ----------------------------------------------------------

pub fn pulseLine(x: Ctx, days: []const u32, still: bool) Error![]const u8 {
    var top: u32 = 1;
    for (days) |d| top = @max(top, d);
    const high = try x.a.alloc(f64, days.len);
    for (high, days) |*h, d| h.* = @sqrt(flt(d)) / @sqrt(flt(top)); // small updates stay visible next to large ones
    if (x.px) |px| return px.pulse(x.a, high, still);
    var out: Buf = .empty;
    for (high, 0..) |v, i| {
        const h: usize = @max(1, text.idx(@round(v * 4)));
        var bits: u8 = 0;
        for (4 - h..4) |r| bits |= dots[r][0] | dots[r][1];
        try out.print(x.a, "{f}", .{if (v == 0) x.c.rail else x.c.ramp(0.3 + 0.7 * flt(i) / flt(high.len))});
        try text.braille(x.a, &out, bits);
    }
    try out.appendSlice(x.a, reset);
    return out.items;
}

/// "last 2 days ago, 14 packages"
pub fn lastUpdate(x: Ctx, p: sysinfo.Pulse) Error![]const u8 {
    const when = if (p.ago <= 0) x.t("today", "heute") else if (p.ago == 1) x.t("yesterday", "gestern") else if (x.l == .en)
        try fmt(x.a, "{d} days ago", .{p.ago})
    else
        try fmt(x.a, "vor {d} Tagen", .{p.ago});
    return fmt(x.a, "{s} {s}, {d} {s}", .{
        x.t("last", "zuletzt"), when, p.packages, text.plural(p.packages, x.t("package", "Paket"), x.t("packages", "Pakete")),
    });
}

/// Command, machine and the update pulse of the last 30 days. Mere queries only get the command.
pub fn opening(x: Ctx, cmd: []const u8, sys: ?*const sysinfo.Sys, still: bool) Error![]const u8 {
    const w = x.width();
    const c = x.c;
    const shown = try text.fit(x.a, cmd, @max(8, @min(44, w -| 4)));
    const mark = try fmt(x.a, "{f}Λ" ++ reset ++ "  ", .{c.accent});
    const s = sys orelse return fmt(x.a, "{s}{f}{s}" ++ reset ++ "\r\n", .{ mark, c.text_dim, shown });
    const packages = if (s.packages > 0) try fmt(x.a, "{d} {s}", .{ s.packages, x.t("packages", "Pakete") }) else "";
    const facts = [4][]const u8{ s.host, s.device, s.kernel, packages };
    var show: [4]bool = @splat(true);
    var rest: []const u8 = "";
    var gap: usize = 0;
    for ([_]?usize{ null, 3, 0, 2, 1 }) |drop| { // what goes first when space is short
        if (drop) |i| show[i] = false;
        var b: Buf = .empty;
        for (facts, show) |f, on| {
            if (!on or f.len == 0) continue;
            if (b.items.len > 0) try b.appendSlice(x.a, " · ");
            try b.appendSlice(x.a, f);
        }
        rest = b.items;
        gap = w -| 3 -| text.width(shown) -| text.width(rest);
        if (gap >= 3) break;
    }
    var out: Buf = .empty;
    try out.print(x.a, "\r\n{s}{f}{s}", .{ mark, c.text, shown });
    if (rest.len > 0 and gap >= 3) try out.print(x.a, "{s}{f}{s}", .{ try text.spaces(x.a, gap), c.text_dim, rest });
    try out.appendSlice(x.a, reset ++ "\r\n");
    const p = s.pulse orelse return out.items;
    const n = sysinfo.days_shown;
    if (w < n + 5) return out.items;
    const last = try lastUpdate(x, p);
    const long = try fmt(x.a, "{d} {s} · {s}", .{ n, x.t("days", "Tage"), last });
    const label = if (n + 5 + text.width(long) <= w) long else if (n + 5 + text.width(last) <= w) last else "";
    try out.print(x.a, "{s}  {s}  {s}" ++ reset ++ "\r\n", .{ try x.ridge(), try pulseLine(x, &p.days, still), try x.hl(label, c.faint(), c.text_dim) });
    return out.items;
}

// -- manifest before the question -------------------------------------------

pub fn groupLabel(x: Ctx, g: lines.Group) []const u8 {
    return switch (g) {
        .boot => x.t("Kernel & boot", "Kernel & Boot"),
        .base => x.t("Base system", "Systembasis"),
        .gfx => x.t("Graphics", "Grafik"),
        .desk => x.t("Hyprland & desktop", "Hyprland & Desktop"),
        .lib => x.t("Libraries", "Bibliotheken"),
        .app => x.t("Applications & tools", "Anwendungen & Werkzeuge"),
        .aur => x.t("AUR & local", "AUR & lokal"),
        .gone => x.t("Removed", "Entfernt"),
    };
}

pub fn names(a: Allocator, list: []const []const u8) Error![]const u8 {
    const s = try std.mem.join(a, ", ", list[0..@min(3, list.len)]);
    return if (list.len > 3) fmt(a, "{s} +{d}", .{ s, list.len - 3 }) else s;
}

fn byName(_: void, a: lines.Row, b: lines.Row) bool {
    return std.mem.lessThan(u8, a.name, b.name);
}

pub fn manifest(x: Ctx, rows: []const lines.Row, download: []const u8, net: []const u8, clock: []const u8) Error!List {
    const a = x.a;
    const c = x.c;
    const width = x.width();
    const g = try x.ridge();
    var out: List = .empty;
    var live: usize = 0;
    var nw: usize = 0;
    var ow: usize = 3;
    var vw: usize = 3;
    var top: f64 = 1;
    for (rows) |r| {
        if (r.new.len > 0) live += 1;
        nw = @max(nw, text.count(r.name));
        ow = @max(ow, text.count(r.old));
        vw = @max(vw, text.count(r.new));
        top = @max(top, text.sizeField(r.dl));
    }
    const narrow = width < 76;
    nw = @min(nw, @as(usize, if (narrow) 20 else 28));
    ow = @min(ow, @as(usize, if (narrow) 14 else 20));
    vw = @min(vw, @as(usize, if (narrow) 14 else 20));
    const lw: usize = @min(18, width -| (5 + nw + 2 + ow + 3 + vw + 2 + 13)); // weight bars only where there is room

    var head: Buf = .empty;
    if (live > 0) {
        try head.print(a, "{d} {s}", .{ live, text.plural(live, x.t("package", "Paket"), x.t("packages", "Pakete")) });
    } else {
        try head.print(a, "{s}{d}{s}", .{ x.t("remove ", ""), rows.len, x.t("", " entfernen") });
    }
    if (download.len > 0) try head.print(a, " · {s} {s}", .{ download, x.t("download", "Download") });
    if (net.len > 0) try head.print(a, " · {s} {s}", .{ x.t("net", "netto"), net });
    try out.append(a, g);
    try out.append(a, try phaseLine(x, .PLAN, head.items, .{ .clock = clock, .width = width }));

    const sorted = try a.dupe(lines.Row, rows);
    std.sort.insertion(lines.Row, sorted, {}, byName);
    const compact = rows.len > 40;
    var majors: List = .empty;
    for (std.enums.values(lines.Group)) |key| {
        var small: List = .empty;
        var titled = false;
        for (sorted) |r| {
            if (lines.group(r) != key) continue;
            if (!titled) {
                titled = true;
                try out.append(a, g);
                try out.append(a, try fmt(a, "{s}  {f}{s}" ++ reset, .{ g, c.muted, groupLabel(x, key) }));
            }
            const name = try text.fitPad(a, r.name, nw);
            if (key == .gone) {
                try out.append(a, try fmt(a, "{s}  {f}×" ++ reset ++ " {f}{s}  {s}" ++ reset, .{ g, c.signal, c.text_dim, name, try text.fitPad(a, r.old, ow) }));
                continue;
            }
            const j = lines.jump(r.old, r.new);
            if (j.size == .major) try majors.append(a, r.name);
            if (compact and (j.size == .patch or j.size == .rebuild)) {
                try small.append(a, r.name);
                continue;
            }
            const new = try text.fit(a, r.new, vw);
            const cut = text.offset(new, text.count(r.new[0..j.at]));
            const hot: Rgb = switch (j.size) {
                .major => c.signal,
                .minor => c.accent,
                .new => c.ok,
                else => c.text,
            };
            var line: Buf = .empty;
            try line.print(a, "{s}  ", .{g});
            if (j.size == .major) try line.print(a, "{f}◆", .{c.signal}) else try line.append(a, ' ');
            try line.print(a, " {f}{s}  ", .{ c.text, name });
            if (j.size == .new) {
                try line.print(a, "{f}{s}", .{ c.ok, try text.pad(a, x.t("new", "neu"), ow) });
            } else {
                try line.print(a, "{f}{s}", .{ c.faint(), try text.fitPad(a, r.old, ow) });
            }
            try line.print(a, " {f}→ {f}{s}{f}{s}{s}", .{ c.rail, c.text_dim, new[0..cut], hot, new[cut..], try text.spaces(a, vw -| text.count(new)) });
            if (r.dl.len > 0) {
                const bytes = text.sizeField(r.dl);
                try line.appendSlice(a, "  ");
                if (lw >= 6) {
                    const n = @max(1, text.idx(@round(@sqrt(bytes / top) * flt(lw * 2))));
                    var weight: Buf = .empty;
                    for (0..n / 2) |_| try weight.appendSlice(a, "─");
                    if (n % 2 == 1) try weight.appendSlice(a, "╴");
                    try line.print(a, "{s}{s}", .{
                        try gradient(x, weight.items, 0.1, 0.1 + 0.75 * flt(n) / flt(lw * 2)), try text.spaces(a, lw -| (n + 1) / 2),
                    });
                }
                try line.print(a, "{f}{s}", .{ c.size(bytes), try text.padLeft(a, r.dl, 11) });
            }
            try line.appendSlice(a, reset);
            try out.append(a, line.items);
        }
        if (small.items.len > 0) {
            const s = try fmt(a, "+ {d} {s}: {s}", .{ small.items.len, x.t("small", "kleine"), try std.mem.join(a, ", ", small.items) });
            for (try text.wrap(a, s, @max(20, width -| 6)), 0..) |part, i| {
                if (i < 3) try out.append(a, try fmt(a, "{s}    {f}{s}" ++ reset, .{ g, c.faint(), part }));
            }
        }
    }

    var kernel: List = .empty;
    var core: List = .empty;
    var hypr: List = .empty;
    for (rows) |r| {
        if (r.new.len == 0) continue;
        if (lines.isKernel(r.name)) try kernel.append(a, r.name);
        if (lines.isCore(r.name)) try core.append(a, r.name);
        if (lines.isHyprland(r.name)) try hypr.append(a, r.name);
    }
    const boot = if (kernel.items.len > 0) kernel.items else core.items;
    if (boot.len + hypr.items.len + majors.items.len > 0) try out.append(a, g);
    const Note = struct { Rgb, []const u8, []const u8, []const []const u8 };
    for ([_]Note{
        .{ c.signal, "⏻", x.t("Reboot afterwards", "Neustart danach"), boot },
        .{ c.accent, "↪", x.t("Re-login afterwards", "Neu anmelden danach"), hypr.items },
        .{ c.signal, "◆", if (majors.items.len == 1) x.t("Major update", "Großer Sprung") else try fmt(a, "{d} {s}", .{ majors.items.len, x.t("major updates", "große Sprünge") }), majors.items },
    }) |n| {
        if (n[3].len == 0) continue;
        try out.append(a, try fmt(a, "{s}  {f}{s}" ++ reset ++ " {f}{s}" ++ reset ++ "  {f}{s}" ++ reset, .{
            g, n[0], n[1], c.text, try text.pad(a, n[2], 19), c.text_dim, try names(a, n[3]),
        }));
    }
    return out;
}

// -- download horizon in Braille --------------------------------------------

/// Four lines of mountains, the horizon as overall progress, two lines of reflection.
pub fn horizon(x: Ctx, vals: []const f64, cells: usize, peak: f64, pct: usize, t: f64) Error![]const []const u8 {
    const a = x.a;
    const n = cells * 2;
    const hs = try a.alloc(f64, n);
    for (hs, 0..) |*h, i| {
        const v = (vals[i -| 1] + 2 * vals[i] + vals[@min(n - 1, i + 1)]) / 4;
        h.* = @min(16, @max(@as(f64, if (v > 0) 1 else 0), @round(v / (if (peak > 0) peak else 1) * 16)));
    }
    const out = try a.alloc([]const u8, 7);
    for (0..4) |row| {
        var line: Buf = .empty;
        for (0..cells) |cell| {
            var bits: u8 = 0;
            var crest = false;
            for (0..2) |k| for (0..4) |j| {
                const at = cell * 2 + k;
                const under = hs[at] - 1 - flt(15 - row * 4 - j); // depth below the ridge line
                if (under < 0) continue;
                if (under == 0) crest = true;
                if (under == 0 or (kitty.bayer[j][at % 4] + 0.5) / 16 < 0.62 - 0.035 * under) bits |= dots[j][k];
            };
            const high = (3.5 - flt(row)) / 4;
            if (bits == 0) {
                try line.append(a, ' ');
                continue;
            }
            try line.print(a, "{f}", .{x.c.ramp(if (crest) 0.35 + 0.65 * high else 0.12 + 0.5 * high)});
            try text.braille(a, &line, bits);
        }
        try line.appendSlice(a, reset);
        out[row] = line.items;
    }
    const head = if (pct >= 100) cells else pct * cells / 100;
    var line: Buf = .empty;
    for (0..cells) |i| {
        if (i < head) {
            try line.print(a, "{f}─", .{x.c.ramp(0.35 + 0.65 * flt(i) / flt(@max(1, head)))});
        } else if (i == head) {
            try line.print(a, "{f}●", .{x.c.text});
        } else {
            try line.print(a, "{f}─", .{x.c.rail});
        }
    }
    try line.appendSlice(a, reset);
    out[4] = line.items;
    for (0..2) |row| {
        line = .empty;
        for (0..cells) |cell| {
            var bits: u8 = 0;
            for (0..2) |k| for (0..4) |j| {
                const at = cell * 2 + k;
                const deep = flt(row * 4 + j);
                const wave = int(1.5 * @sin(deep * 1.3 + t * 2.0)); // the water never stands quite still
                const from: usize = @intCast(@max(0, @min(@as(i64, @intCast(n - 1)), @as(i64, @intCast(at)) + wave)));
                if (deep < hs[from] / 2 and (kitty.bayer[j][at % 4] + 0.5) / 16 < 0.52 - 0.055 * deep) bits |= dots[j][k];
            };
            if (bits == 0) {
                try line.append(a, ' ');
                continue;
            }
            try line.print(a, "{f}", .{text.lerp(x.c.rail, x.c.bridge, flt(row) * 0.7)});
            try text.braille(a, &line, bits);
        }
        try line.appendSlice(a, reset);
        out[5 + row] = line.items;
    }
    return out;
}

// -- blade and digits in Braille --------------------------------------------

const glyphs = [11][]const u8{
    "20 50 72 79 5B 2B 09 02 20",    "13 40 4B|1B 7B", "02 20 50 72 74 0B 7B",
    "00 70 34 54 76 79 5B 2B 09",    "5B 50 08 78",    "70 00 05 55 77 79 5B 2B 09",
    "60 20 02 09 2B 5B 79 77 55 05", "00 70 2B",       "20 50 72 73 55 25 03 02 20|25 07 09 2B 5B 79 77 55",
    "76 26 04 02 20 50 72 79 5B 1B", "70 0B",
};

fn hexDigit(ch: u8) f64 {
    return flt(std.fmt.charToDigit(ch, 16) catch 0);
}

/// Digits and slashes as hairlines, five cells and three lines each.
pub fn number(x: Ctx, s: []const u8, lo: f64, hi: f64) Error![]const []const u8 {
    if (x.px) |px| return px.number(x.a, s, lo, hi);
    const grid = try x.a.alloc(u8, 3 * s.len * 5);
    @memset(grid, 0);
    for (s, 0..) |ch, n| {
        const k = std.mem.indexOfScalar(u8, "0123456789/", ch) orelse continue;
        var strokes = std.mem.splitScalar(u8, glyphs[k], '|');
        while (strokes.next()) |stroke| {
            var pts = std.mem.tokenizeScalar(u8, stroke, ' ');
            var p = pts.next().?;
            while (pts.next()) |q| : (p = q) {
                const x0 = hexDigit(p[0]);
                const y0 = hexDigit(p[1]);
                const dx = hexDigit(q[0]) - x0;
                const dy = hexDigit(q[1]) - y0;
                const steps = @max(@abs(dx), @abs(dy), 1);
                for (0..text.idx(steps) + 1) |i| {
                    const px = n * 10 + text.idx(x0 + dx * flt(i) / steps + 0.5);
                    const py = text.idx(y0 + dy * flt(i) / steps + 0.5);
                    grid[py / 4 * s.len * 5 + px / 2] |= dots[py % 4][px % 2];
                }
            }
        }
    }
    const out = try x.a.alloc([]const u8, 3);
    for (out, 0..) |*row, r| {
        var b: Buf = .empty;
        for (grid[r * s.len * 5 ..][0 .. s.len * 5]) |bits| {
            if (bits == 0) try b.append(x.a, ' ') else try text.braille(x.a, &b, bits);
        }
        row.* = try gradient(x, b.items, lo, hi);
    }
    return out;
}

const outline = "M128,12 Q110,50 93,86 L114,104 L88,96 C67,140 44,186 14,244 Q48,220 84,206 L128,132 L172,206 " ++
    "Q208,220 242,244 C230,221 221,203 212,186 L182,168 L206,174 C178,118 152,64 128,12 Z";

const Dot = struct { row: usize, cell: usize, bit: u8, rise: f64, light: f64, edge: bool, fill: bool, slant: f64 };

/// The blade as dots, computed once per size.
pub const Forms = struct {
    gpa: Allocator,
    large: ?[]const Dot = null,
    small: ?[]const Dot = null,

    pub fn deinit(f: *Forms) void {
        if (f.large) |d| f.gpa.free(d);
        if (f.small) |d| f.gpa.free(d);
    }

    fn get(f: *Forms, a: Allocator, large: bool) Error![]const Dot {
        const slot = if (large) &f.large else &f.small;
        if (slot.* == null) slot.* = try form(f.gpa, a, if (large) 24 else 13, if (large) 11 else 6);
        return slot.*.?;
    }
};

/// Even noise 0..1.
fn noise(a: usize, b: usize) f64 {
    var h: u32 = @truncate(a *% 374761393 +% b *% 668265263);
    h = (h ^ (h >> 13)) *% 1274126177;
    return flt((h ^ (h >> 16)) & 0xFFFF) / 65535.0;
}

const Pt = [2]f64;

fn form(gpa: Allocator, a: Allocator, ew: usize, eh: usize) Error![]const Dot {
    var pts: std.ArrayList(Pt) = .empty;
    var it = std.mem.tokenizeScalar(u8, outline, ' ');
    var ctl: [4]Pt = undefined;
    var have: usize = 0;
    var need: usize = 1;
    while (it.next()) |tok| {
        if (tok[0] == 'Z') break;
        const letter = std.ascii.isAlphabetic(tok[0]);
        if (letter) need = switch (tok[0]) {
            'Q' => 2,
            'C' => 3,
            else => 1,
        };
        const xy = tok[@intFromBool(letter)..];
        const comma = std.mem.indexOfScalar(u8, xy, ',').?;
        have += 1;
        ctl[have] = .{ text.number(xy[0..comma]).?, text.number(xy[comma + 1 ..]).? };
        if (have < need) continue;
        have = 0;
        if (need == 1) {
            try pts.append(a, ctl[1]);
            continue;
        }
        ctl[0] = pts.items[pts.items.len - 1];
        for (1..9) |s| { // de Casteljau
            var q = ctl;
            var n = need;
            while (n > 0) : (n -= 1) for (0..n) |i| {
                for (0..2) |k| q[i][k] += (q[i + 1][k] - q[i][k]) * flt(s) / 8;
            };
            try pts.append(a, q[0]);
        }
    }
    const w = ew * 2;
    const h = eh * 4;
    const cov = try a.alloc(u8, w * h);
    @memset(cov, 0);
    for (0..h * 4) |sy| {
        const y = 8 + (flt(sy) + 0.5) * 240 / flt(h * 4);
        var xs: std.ArrayList(f64) = .empty;
        for (pts.items, 0..) |p, i| {
            const q = pts.items[(i + 1) % pts.items.len];
            if ((p[1] <= y) != (q[1] <= y)) try xs.append(a, p[0] + (y - p[1]) * (q[0] - p[0]) / (q[1] - p[1]));
        }
        std.sort.insertion(f64, xs.items, {}, std.sort.asc(f64));
        var i: usize = 0;
        while (i + 1 < xs.items.len) : (i += 2) {
            const lo = text.idx(@ceil((xs.items[i] - 8) * flt(w * 4) / 240 - 0.5));
            const hi = @min(w * 4, text.idx(@ceil((xs.items[i + 1] - 8) * flt(w * 4) / 240 - 0.5)));
            var sx = lo;
            while (sx < hi) : (sx += 1) cov[sy / 4 * w + sx / 4] += 1;
        }
    }
    var out: std.ArrayList(Dot) = .empty;
    errdefer out.deinit(gpa);
    for (0..h) |y| for (0..w) |x| {
        if (cov[y * w + x] < 7) continue;
        const v = flt(y) / flt(h);
        const left = x < w / 2;
        const edge = y == 0 or y + 1 == h or x == 0 or x + 1 == w or cov[(y - 1) * w + x] < 7 or
            cov[(y + 1) * w + x] < 7 or cov[y * w + x - 1] < 7 or cov[y * w + x + 1] < 7;
        const dens = if (left) 0.80 - 0.55 * v else 0.34 - 0.16 * v;
        try out.append(gpa, .{
            .row = y / 4,
            .cell = x / 2,
            .bit = dots[y % 4][x % 2],
            .rise = @max(0.004, @min(0.996, 1 - v + (noise(x, y) - 0.5) * 0.09)),
            .light = (if (left) 1.0 - 0.62 * v else 0.58 - 0.32 * v) + @as(f64, if (edge) 0.12 else 0),
            .edge = edge,
            .fill = (kitty.bayer[y % 4][x % 4] + 0.5) / 16 < dens,
            .slant = flt(x) * 0.55 / flt(w) + v,
        });
    };
    return out.toOwnedSlice(gpa);
}

/// The blade being forged: a ghost outline, metal growing from below with a glowing front, a wandering cut of light.
pub fn blade(x: Ctx, large: bool, frac: f64, now: f64, final: bool) Error![]const []const u8 {
    if (x.px) |px| return px.blade(x.a, large, frac, now, final);
    const ew: usize = if (large) 24 else 13;
    const eh: usize = if (large) 11 else 6;
    const Acc = struct { bits: u8 = 0, w: f64 = 0, sum: [3]f64 = @splat(0) };
    const acc = try x.a.alloc(Acc, ew * eh);
    @memset(acc, .{});
    const glint = if (final) 0.86 else 1.7 - @mod(now, 3.2) / 3.2 * 2.4;
    for (try x.forms.get(x.a, large)) |d| {
        const lit = d.rise <= frac;
        const cut = lit and d.cell < ew / 2 and @abs(d.slant - glint) < 0.3 / flt(eh);
        if (!(d.edge or cut or (lit and d.fill))) continue;
        var col = x.c.bridge;
        var w: f64 = 0.5;
        if (lit) {
            col = x.c.ramp(d.light);
            if (!final) col = text.lerp(col, .white, 0.8 * @max(0.0, 1 - (frac - d.rise) / 0.07));
            if (cut) col = text.lerp(col, x.c.text, 0.9);
            w = if (d.edge or cut) 3 else 1;
        }
        const c = &acc[d.row * ew + d.cell];
        c.bits |= d.bit;
        c.w += w;
        for (&c.sum, [3]u8{ col.r, col.g, col.b }) |*s, v| s.* += w * flt(v);
    }
    const out = try x.a.alloc([]const u8, eh);
    for (out, 0..) |*row, r| {
        var b: Buf = .empty;
        for (acc[r * ew ..][0..ew]) |c| {
            if (c.bits == 0) {
                try b.append(x.a, ' ');
                continue;
            }
            const col: Rgb = .{ .r = @intFromFloat(c.sum[0] / c.w), .g = @intFromFloat(c.sum[1] / c.w), .b = @intFromFloat(c.sum[2] / c.w) };
            try b.print(x.a, "{f}", .{col});
            try text.braille(x.a, &b, c.bits);
        }
        try b.appendSlice(x.a, reset);
        row.* = b.items;
    }
    return out;
}

const testing = std.testing;

test "bars keep pacman's width" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var forms: Forms = .{ .gpa = testing.allocator };
    defer forms.deinit();
    var kit: Kit = .{ .gpa = testing.allocator };
    const x: Ctx = .{ .a = arena.allocator(), .c = .{}, .l = .en, .greek = true, .px = null, .cols = 100, .rows = 40, .forms = &forms, .k = &kit };
    for (6..80) |w| for ([_]usize{ 0, 1, 33, 99, 100 }) |pct|
        try testing.expectEqual(w + 7, text.width(try bar(x, w, pct, pct)));
    for ([_]bool{ true, false }) |large| for (0..11) |i| {
        for (try blade(x, large, flt(i) / 10, flt(i), i == 10)) |row|
            try testing.expectEqual(@as(usize, if (large) 24 else 13), text.width(row));
    };
    for (try number(x, "0123456789/", 1, 0.3)) |row| try testing.expectEqual(@as(usize, 55), text.width(row));
}

test "the opening fits every window" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var forms: Forms = .{ .gpa = testing.allocator };
    defer forms.deinit();
    const sys: sysinfo.Sys = .{ .keep = arena.allocator(), .io = undefined, .host = "arch", .device = "Atlas 14 HX AI", .kernel = "7.3.9-arch1-1", .packages = 1700, .pulse = .{ .ago = 12, .packages = 9 } };
    for (20..160) |cols| for ([_][]const u8{ "yay -Syu", "yay -S a-very-long-package-name another-very-long-package-name" }) |cmd| {
        var kit: Kit = .{ .gpa = testing.allocator };
        const x: Ctx = .{ .a = arena.allocator(), .c = .{}, .l = .de, .greek = true, .px = null, .cols = cols, .rows = 40, .forms = &forms, .k = &kit };
        var it = std.mem.splitSequence(u8, try opening(x, cmd, &sys, true), "\r\n");
        while (it.next()) |line| try testing.expect(text.width(line) < cols);
    };
}
