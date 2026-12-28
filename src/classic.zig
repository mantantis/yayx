// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! The look shared by the classic themes: phase heads, manifest, download
//! curve, mosaic of packages. Their bars live in `bars.zig`; reading pacman's
//! output is the same for all themes and lives in `stages.zig`.

const std = @import("std");
const Allocator = std.mem.Allocator;
const text = @import("text.zig");
const lines = @import("lines.zig");
const theme = @import("theme.zig");
const sprites = @import("sprites.zig");
const bars = @import("bars.zig");
const draw = @import("draw.zig");
const stages = @import("stages.zig");
const Ctx = draw.Ctx;
const List = draw.List;
const Rgb = text.Rgb;
const Error = text.Error;
const Phase = lines.Phase;
const Word = lines.Word;
const rgb = theme.rgb;
const lerp = text.lerp;
const shade = text.shade;
const fmt = text.fmt;
const flt = text.flt;
const reset = text.reset;
const bold = "\x1b[1m";
const paper = theme.paper;

/// Cells a living block may take.
pub fn width(x: Ctx) usize {
    return @max(20, x.cols -| 1);
}

// -- heads of phases -----------------------------------------------------------

fn panel(a: Allocator, c: Rgb) Error![]const u8 {
    return fmt(a, "\x1b[48;2;{d};{d};{d}m", .{ c.r, c.g, c.b });
}

/// The name of a phase as rendered lettering, in Kitty, or as plain text.
pub fn lettering(x: Ctx, w: Word, dark: bool, c: Rgb) Error![]const u8 {
    const s = x.k.word(w);
    if (s.len == 0) return "";
    if (x.k.sheet) |sheet| pictures: {
        var out: text.Buf = .empty;
        var i: usize = 0;
        while (i < s.len) {
            const g = text.next(s[i..]);
            const n = sprites.Sprite.smallKanji(g.cp) orelse break :pictures;
            try out.appendSlice(x.a, try sheet.cell(x.a, if (dark) .{ .ink = n } else .{ .lit = n }));
            i += g.len;
        }
        return out.items;
    }
    return fmt(x.a, "{f}{s}", .{ c, s });
}

pub fn phaseLine(x: Ctx, p: Phase, body: []const u8) Error![]const u8 {
    const a = x.a;
    const tag = @tagName(p);
    const w: Word = .of(p);
    const err = p == .ERR;
    switch (x.k.theme) {
        .synchro => {
            const hot = if (err) rgb(235, 20, 40) else rgb(255, 112, 0);
            const ink = if (err) paper else rgb(14, 8, 4);
            const bg = try panel(a, hot);
            return fmt(a, "{s}" ++ bold ++ " {s}{s}" ++ bold ++ "{f} {s} " ++ reset ++ "{f}▶" ++ reset ++ " " ++ bold ++ "{f}{s}" ++ reset, .{
                bg, try lettering(x, w, !err, ink), bg, ink, tag, hot, paper, body,
            });
        },
        .thermoptik => { // it sets while you read it
            const cold = if (err) x.k.p.pink else if (p == .WARN) theme.amber else theme.haze_blue;
            const hot = if (p == .WARN) theme.amber else theme.haze_pink;
            return fmt(a, "{f}░{f}▒{f}█ " ++ bold ++ "{s}" ++ reset ++ " {f}{s}" ++ reset, .{ shade(hot, 0.6), hot, cold, try text.pad(a, tag, 7), x.k.tones.ink, body });
        },
        .nachleuchten => { // a tail light in front of every phase
            const hot = if (err) x.k.p.pink else if (p == .WARN) theme.amber else theme.night_red;
            return fmt(a, "{f}━{f}━{f}╸" ++ reset ++ bold ++ "{f}{s}" ++ reset ++ " {f}{s}" ++ reset, .{ shade(hot, 0.35), shade(hot, 0.7), lerp(hot, .white, 0.45), hot, try text.pad(a, tag, 7), x.k.tones.ink, body });
        },
        .boss_hp => {
            const hot = if (err) x.k.p.pink else if (p == .WARN) theme.amber else theme.boss_gold;
            return fmt(a, "{f}† " ++ bold ++ "{s}" ++ reset ++ " {f}{s}" ++ reset, .{ hot, try text.pad(a, tag, 7), x.k.tones.ink, body });
        },
        .railgun => { // crosshair on amber phosphor
            const hot = if (err) x.k.p.pink else if (p == .WARN) theme.amber else theme.rail_amber;
            return fmt(a, "{f}─{f}┼{f}─ " ++ reset ++ bold ++ "{f}{s}" ++ reset ++ " {f}{s}" ++ reset, .{ shade(hot, 0.5), lerp(hot, .white, 0.45), shade(hot, 0.5), hot, try text.pad(a, tag, 7), x.k.tones.ink, body });
        },
        .matrix => {
            const hot = if (err) x.k.p.pink else if (p == .WARN) theme.amber else theme.matrix_green;
            return fmt(a, "{f}▍{s}" ++ reset ++ " {f}{s}" ++ reset, .{ hot, try text.pad(a, tag, 7), x.k.tones.ink, body });
        },
        else => {
            const c = x.k.p;
            const icon: []const u8, const hue = switch (p) {
                .SYNC, .PLAN => .{ "◈", c.secondary },
                .UPGRADE => .{ "⚡", c.accent },
                .FETCH => .{ "⬇", c.secondary },
                .INSTALL => .{ "⚙", c.primary },
                .HOOKS => .{ "🔒", c.gold },
                .VERIFY => .{ "🛡", c.primary },
                .CLEAN => .{ "✦", c.magenta },
                .AUR => return fmt(a, bold ++ "{f}⚡ [AUR]" ++ reset ++ " {f}{s}" ++ reset, .{ c.magenta, c.text, body }),
                .ERR => return fmt(a, bold ++ "{f}✖ [BUILD-ERR]" ++ reset ++ " {f}{s}" ++ reset, .{ c.danger, c.danger, body }),
                .WARN => return fmt(a, bold ++ "{f}▲ WARN" ++ reset ++ " {f}{s}" ++ reset, .{ c.warn, c.gold, body }),
                .STAGE, .ASK => .{ "◈", c.primary },
            };
            return fmt(a, bold ++ "{f}{s} [{s}]" ++ reset ++ " " ++ bold ++ "{f}{s}" ++ reset, .{ hue, icon, tag, c.white, body });
        },
    }
}

/// Lines of pacman beginning with "error:" or "warning:".
pub fn alert(x: Ctx, p: Phase, body: []const u8) Error![]const u8 {
    const c = x.k.p;
    if (p == .ERR and !theme.quietHeads(x.k.theme)) return fmt(x.a, bold ++ "{s}{f} ✖ ERR " ++ reset ++ " " ++ bold ++ "{f}{s}" ++ reset, .{
        try panel(x.a, rgb(75, 12, 26)), c.white, c.danger, body,
    });
    return phaseLine(x, p, body);
}

/// A question that came with a line end, so the answer is already on its way.
pub fn asked(x: Ctx, body: []const u8) Error![]const u8 {
    return fmt(x.a, bold ++ "{f}▸" ++ reset ++ " " ++ bold ++ "{f}{s}" ++ reset, .{ x.k.p.gold, x.k.p.white, body });
}

/// Last line of a demo without a frame.
pub fn demoDone(x: Ctx) Error![]const u8 {
    const c = x.k.p;
    return fmt(x.a, bold ++ "{f}{s} [DONE]" ++ reset ++ " {f}{s}" ++ reset ++ "\r\n\r\n", .{
        c.accent, try bars.trophy(x.a, x.k), c.primary,
        x.t("Demo finished — no real packages were touched.", "Demo abgeschlossen — echte Pakete wurden nicht angefasst."),
    });
}

/// Command and theme, before yay starts.
pub fn banner(x: Ctx, cmd: []const u8) Error![]const u8 {
    const c = x.k.p;
    if (x.k.theme == .matrix) return fmt(x.a, bold ++ "{f}YAY{f}X" ++ reset ++ "  {f}matrix · {s}" ++ reset ++ "\r\n", .{ theme.matrix_green, c.pink, x.k.tones.dim, try text.fit(x.a, cmd, @max(10, x.cols -| 18)) });
    if (x.k.theme == .nachleuchten) return fmt(x.a, "{f}━{f}━{f}╸" ++ bold ++ "{f}YAY{f}X" ++ reset ++ "  {f}nachleuchten · {s}" ++ reset ++ "\r\n", .{ shade(theme.night_red, 0.35), shade(theme.night_red, 0.7), lerp(theme.night_red, .white, 0.45), theme.night_red, c.pink, x.k.tones.dim, try text.fit(x.a, cmd, @max(10, x.cols -| 27)) });
    if (x.k.theme == .railgun) return fmt(x.a, "{f}─{f}┼{f}─ " ++ bold ++ "{f}YAY{f}X" ++ reset ++ "  {f}railgun · {s}" ++ reset ++ "\r\n", .{ shade(theme.rail_amber, 0.5), lerp(theme.rail_amber, .white, 0.45), shade(theme.rail_amber, 0.5), theme.rail_amber, c.pink, x.k.tones.dim, try text.fit(x.a, cmd, @max(10, x.cols -| 23)) });
    if (x.k.theme == .thermoptik) return fmt(x.a, "{f}░{f}▒{f}█ " ++ bold ++ "{f}YAY{f}X" ++ reset ++ "  {f}thermoptik · {s}" ++ reset ++ "\r\n", .{ shade(theme.haze_pink, 0.6), theme.haze_pink, theme.haze_blue, theme.haze_blue, c.pink, x.k.tones.dim, try text.fit(x.a, cmd, @max(10, x.cols -| 26)) });
    if (x.k.theme == .boss_hp) return fmt(x.a, "{f}† " ++ bold ++ "{f}YAY{f}X" ++ reset ++ "  {f}boss-hp · {s}" ++ reset ++ "\r\n", .{ theme.boss_red, theme.boss_gold, c.pink, x.k.tones.dim, try text.fit(x.a, cmd, @max(10, x.cols -| 21)) });
    const shown = if (text.count(cmd) > 44) try fmt(x.a, "{s}...", .{cmd[0..text.offset(cmd, 41)]}) else cmd;
    const bar = try fmt(x.a, "{f}│" ++ reset, .{c.track});
    return fmt(x.a, "{f}╭─" ++ reset ++ " {s} " ++ bold ++ "{f}Λ YAYX" ++ reset ++ " {s} {f}{s}" ++ reset ++ " {s} {s} {s} \x1b[2m{f}{s}" ++ reset ++ "\r\n", .{
        c.track,
        try bars.badge(x.a, x.k),
        c.accent,
        bar,
        c.secondary,
        x.k.theme.keyName(),
        bar,
        if (x.k.sheet != null) try fmt(x.a, "{f}16px-KITTY" ++ reset, .{c.neon}) else "\x1b[2municode" ++ reset,
        bar,
        c.text,
        shown,
    });
}

/// Package name and numbers in front of a bar, without adding a single cell.
pub fn barPrefix(x: Ctx, s: []const u8) Error![]const u8 {
    const c = x.k.p;
    var at: usize = 0;
    const lead = s.len - std.mem.trimStart(u8, s, " ").len;
    if (lead < s.len and s[lead] == '(') if (std.mem.indexOfScalarPos(u8, s, lead, ')')) |end| {
        const rest = std.mem.trimStart(u8, s[end + 1 ..], " ");
        if (end > lead + 1 and rest.len > 0) at = s.len - rest.len;
    };
    const name_end = std.mem.indexOfScalarPos(u8, s, at, ' ') orelse s.len;
    if (name_end == at) return fmt(x.a, "{f}{s}" ++ reset, .{ c.text, s });
    const name = s[at..name_end];
    const sum = std.ascii.eqlIgnoreCase(name, "gesamt") or std.ascii.eqlIgnoreCase(name, "total");
    return fmt(x.a, "{f}{s}" ++ bold ++ "{f}{s}" ++ reset ++ "{f}{s}" ++ reset, .{ c.secondary, s[0..at], if (sum) c.accent else c.white, name, c.text, s[name_end..] });
}

/// What a bar belongs to: the first word after the counter.
pub fn itemKey(s: []const u8) []const u8 {
    var rest = std.mem.trimStart(u8, s, " ");
    if (std.mem.startsWith(u8, rest, "(")) if (std.mem.indexOfScalar(u8, rest, ')')) |end| {
        const after = std.mem.trimStart(u8, rest[end + 1 ..], " ");
        if (end > 1 and after.len > 0) rest = after;
    };
    return rest[0 .. std.mem.indexOfScalar(u8, rest, ' ') orelse rest.len];
}

// -- manifest before the question ----------------------------------------------

fn byName(_: void, a: lines.Row, b: lines.Row) bool {
    return std.mem.lessThan(u8, a.name, b.name);
}

pub fn manifest(x: Ctx, rows: []const lines.Row, download: []const u8, net: []const u8) Error!List {
    const a = x.a;
    const c = x.k.tones;
    const w = x.cols -| 1;
    var live: usize = 0;
    var nw: usize = 6;
    var ow: usize = 3;
    var vw: usize = 3;
    for (rows) |r| {
        if (r.new.len > 0) live += 1;
        nw = @max(nw, text.count(r.name));
        ow = @max(ow, text.count(r.old));
        vw = @max(vw, text.count(r.new));
    }
    const narrow = w < 76;
    nw = @min(nw, @as(usize, if (narrow) 22 else 26));
    ow = @min(ow, @as(usize, if (narrow) 14 else 18));
    vw = @min(vw, @as(usize, if (narrow) 14 else 18));

    var title: text.Buf = .empty;
    try title.print(a, "MANIFEST · {d} {s}", .{ live, text.plural(live, x.t("package", "Paket"), x.t("packages", "Pakete")) });
    if (download.len > 0) try title.print(a, " · {s} {s}", .{ download, x.t("download", "Download") });
    if (net.len > 0) try title.print(a, " · {s} {s}", .{ x.t("net", "netto"), net });
    var out: List = .empty;
    var heads = std.mem.splitSequence(u8, try phaseLine(x, .PLAN, title.items), "\r\n");
    while (heads.next()) |l| try out.append(a, l);

    const sorted = try a.dupe(lines.Row, rows);
    std.sort.insertion(lines.Row, sorted, {}, byName);
    const compact = rows.len > 40;
    var majors: usize = 0;
    for (std.enums.values(lines.Group)) |key| {
        var n: usize = 0;
        for (sorted) |r| n += @intFromBool(lines.group(r) == key);
        if (n == 0) continue;
        const hue = switch (key) { // pink: reboot, cyan: log in again
            .boot => c.signal,
            .desk => c.system,
            .aur => c.info,
            .gone => c.failure,
            else => c.dim,
        };
        const guide = shade(hue, 0.45);
        try out.append(a, try fmt(a, "   {f}◇" ++ reset ++ " {f}{s}" ++ reset ++ " {f}· {f}{d}" ++ reset, .{ hue, lerp(c.ink, hue, 0.45), draw.groupLabel(x, key), c.faint, c.dim, n }));
        var small: List = .empty;
        for (sorted) |r| {
            if (lines.group(r) != key) continue;
            const name = try text.fitPad(a, r.name, nw);
            const old = try text.fitPad(a, r.old, ow);
            if (key == .gone) {
                try out.append(a, try fmt(a, "   {f}│" ++ reset ++ " {f}×" ++ reset ++ " {f}{s}  {s}  {f}{s}" ++ reset, .{ guide, c.failure, c.dim, name, old, c.failure, x.t("removed", "entfernt") }));
                continue;
            }
            const j = lines.jump(r.old, r.new);
            if (j.size == .major) majors += 1;
            if (compact and (j.size == .patch or j.size == .rebuild)) {
                try small.append(a, r.name);
                continue;
            }
            const new = try text.fit(a, r.new, vw);
            const cut = text.offset(new, @min(text.count(r.new[0..j.at]), if (text.count(r.new) > vw) vw - 1 else vw));
            const hot = switch (j.size) {
                .major => c.signal,
                .minor => c.time,
                .patch => shade(c.ok, 0.85),
                .new => c.system,
                .rebuild => c.dim,
            };
            var line: text.Buf = .empty;
            try line.print(a, "   {f}│" ++ reset ++ " ", .{guide});
            if (j.size == .major) try line.print(a, "{f}•" ++ reset, .{c.signal}) else try line.append(a, ' ');
            try line.print(a, " {f}{s}" ++ reset ++ "  ", .{ c.ink, name });
            if (j.size == .new) try line.print(a, "{f}{s}", .{ c.system, try text.pad(a, x.t("new", "neu"), ow) }) else try line.print(a, "{f}{s}", .{ c.faint, old });
            try line.print(a, reset ++ " {f}→" ++ reset ++ " {f}{s}{f}{s}" ++ reset ++ "{s}", .{ shade(hot, 0.6), c.dim, new[0..cut], hot, new[cut..], try text.spaces(a, vw -| text.count(new)) });
            if (r.dl.len > 0) try line.print(a, "  {f}{s}" ++ reset, .{ c.size(text.sizeField(r.dl)), try text.padLeft(a, r.dl, 11) });
            try out.append(a, line.items);
        }
        if (small.items.len == 0) continue;
        const s = try fmt(a, "+ {d} {s}: {s}", .{ small.items.len, x.t("small updates", "kleine Updates"), try std.mem.join(a, ", ", small.items) });
        for (try text.wrap(a, s, @max(20, w -| 10)), 0..) |part, i| {
            if (i < 3) try out.append(a, try fmt(a, "   {f}{s}" ++ reset ++ "   {f}{s}" ++ reset, .{ guide, if (i == 0) "╰" else " ", c.faint, part }));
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
    const Note = struct { hue: Rgb, icon: []const u8, s: []const u8, names: []const []const u8 = &.{} };
    var notes: std.ArrayList(Note) = .empty;
    if (kernel.items.len > 0) {
        try notes.append(a, .{ .hue = c.signal, .icon = "⏻", .s = x.t("Reboot recommended afterwards: new kernel ", "Danach Neustart empfohlen: neuer Kernel "), .names = kernel.items });
    } else if (core.items.len > 0) {
        const s = try draw.names(a, core.items);
        try notes.append(a, .{ .hue = c.signal, .icon = "⏻", .s = if (x.l == .en)
            try fmt(a, "Reboot recommended afterwards: {s} takes effect only then", .{s})
        else
            try fmt(a, "Danach Neustart empfohlen: {s} wirkt erst dann", .{s}) });
    }
    if (hypr.items.len > 0) try notes.append(a, .{ .hue = c.system, .icon = "↪", .s = x.t("Log in again afterwards: Hyprland stack ", "Danach neu anmelden: Hyprland-Stack "), .names = hypr.items });
    if (majors == 1) try notes.append(a, .{ .hue = c.signal, .icon = "•", .s = x.t("1 major update", "1 großer Versionssprung") });
    if (majors > 1) try notes.append(a, .{ .hue = c.signal, .icon = "•", .s = try fmt(a, "{d} {s}", .{ majors, x.t("major updates", "große Versionssprünge") }) });
    if (notes.items.len > 0) try out.append(a, try fmt(a, "   {f}{s}" ++ reset, .{ c.frame, try text.repeat(a, "─", @max(10, @min(48, w -| 6))) }));
    for (notes.items) |n| {
        const list = if (n.names.len > 0) try fmt(a, "{f}({f}{s}{f})", .{ c.dim, lerp(c.ink, n.hue, 0.55), try draw.names(a, n.names), c.dim }) else "";
        try out.append(a, try fmt(a, "   {f}▍" ++ reset ++ " {f}{s}" ++ reset ++ " {f}{s}{s}" ++ reset, .{ n.hue, n.hue, n.icon, c.ink, n.s, list }));
    }
    try out.append(a, "");
    return out;
}

// -- download ------------------------------------------------------------------

/// Two lines of Braille, newest values on the right; color shows the speed.
fn curve(x: Ctx, vals: []const f64, cells: usize, peak_raw: f64) Error![2][]const u8 {
    const c = x.k.tones;
    const peak = if (peak_raw > 0) peak_raw else 1;
    const need = cells * 2;
    const shown = vals[vals.len -| need..];
    const empty = need - shown.len;
    var top: text.Buf = .empty;
    var low: text.Buf = .empty;
    for (0..cells) |cell| {
        var bits: [2]u8 = @splat(0);
        var most: f64 = 0;
        for (0..2) |k| {
            const i = cell * 2 + k;
            const v = if (i < empty) 0 else shown[i - empty];
            most = @max(most, v);
            const h: usize = if (v > 0) @max(1, @min(8, text.idx(text.halfEven(v / peak * 8, 1)))) else 0;
            for (0..h) |up| bits[@intFromBool(up < 4)] |= draw.dots[3 - up % 4][k];
        }
        const hue = shade(lerp(c.second, c.accent, most / peak), 0.88);
        try top.print(x.a, "{f}", .{hue});
        try text.braille(x.a, &top, bits[0]);
        if (bits[1] == 0) {
            try low.print(x.a, "{f}⣀", .{c.track});
        } else {
            try low.print(x.a, "{f}", .{hue});
            try text.braille(x.a, &low, bits[1]);
        }
    }
    try top.appendSlice(x.a, reset);
    try low.appendSlice(x.a, reset);
    return .{ top.items, low.items };
}

/// The whole history on exactly `n` values.
fn resample(a: Allocator, vals: []const f64, n: usize) Error![]const f64 {
    if (vals.len == 0) return vals;
    const out = try a.alloc(f64, n);
    for (out, 0..) |*o, i| {
        const from = i * vals.len / n;
        const to = if (vals.len < n) from + 1 else @max(from + 1, (i + 1) * vals.len / n);
        o.* = 0;
        for (vals[from..to]) |v| o.* += v;
        o.* /= flt(to - from);
    }
    return out;
}

pub fn transfers(s: *stages.Download, x: Ctx, now: f64, final: bool) Error!List {
    const a = x.a;
    const c = x.k.tones;
    const v = try s.view(a);
    var out: List = .empty;
    try s.sample(if (final) now + 1 else now, v);
    if (!s.got) {
        if (!final) try out.append(a, try fmt(a, "   {f}{s}" ++ reset, .{ c.faint, x.t("Connecting to the mirrors …", "Verbindung zu den Spiegeln wird aufgebaut …") }));
        return out;
    }
    const sw: usize = @max(12, @min(58, width(x) -| 32));
    const all = s.samples.items;
    const spark = try curve(x, if (final) try resample(a, all, sw * 2) else all, sw, s.peak);
    const edge = [2][]const u8{ try fmt(a, "   {f}╭" ++ reset ++ "{s}", .{ c.frame, spark[0] }), try fmt(a, "   {f}╰" ++ reset ++ "{s}", .{ c.frame, spark[1] }) };
    const xfer = try x.size(v.xfer);
    if (final) {
        const el = @max(0.1, now - s.t0);
        if (s.peak > 0) try out.appendSlice(a, &edge);
        const peak = if (s.peak > 0) try fmt(a, " · {s} {s}", .{ x.t("peak", "Spitze"), try x.rate(s.peak) }) else "";
        const took = try text.mmss(a, el);
        const head = if (v.pct >= 100)
            try fmt(a, "{f}✓" ++ reset ++ " {f}{d} {s} · {s} in {s}", .{ c.ok, c.ink, v.all, text.plural(v.all, x.t("package", "Paket"), x.t("packages", "Pakete")), xfer, took })
        else
            try fmt(a, "{f}◌" ++ reset ++ " {f}{s} {d} % · {s} {s} {s}", .{ c.time, c.ink, x.t("Download at", "Download-Stand"), v.pct, xfer, x.t("after", "nach"), took });
        try out.append(a, try fmt(a, "   {s}" ++ reset ++ " {s}" ++ reset, .{ head, try x.hl(try fmt(a, "· Ø {s}{s}", .{ try x.rate(v.xfer / el), peak }), c.dim, c.val) }));
        return out;
    }
    const cur = if (all.len > 0) all[all.len - 1] else 0;
    const whole = if (v.pct > 0) v.xfer * 100 / flt(v.pct) else 0;
    const size = if (whole > 0) try fmt(a, "{s} {s} {s}", .{ xfer, x.t("of", "von"), try x.size(whole) }) else xfer;
    try out.appendSlice(a, &.{
        try fmt(a, "{s}  {f}{s}" ++ reset, .{ edge[0], c.ink, try x.rate(cur) }),
        try fmt(a, "{s}  {s}" ++ reset, .{ edge[1], try x.hl(try fmt(a, "{s} {s}", .{ x.t("Peak", "Spitze"), try x.rate(s.peak) }), c.faint, c.dim) }),
        try fmt(a, "   {s}  {f}{d:>3} %" ++ reset, .{ try draw.hairline(x, sw + 1, flt(v.pct) / 100, c.accent, 0), c.ink, v.pct }),
        try fmt(a, "   {s} · {s}{f}{s}{s}" ++ reset, .{
            try x.hl(try fmt(a, "{s} · {d}/{d} {s}", .{ size, v.done, v.all, x.t("packages", "Pakete") }), c.dim, c.val),
            x.t("", "noch "),
            c.time,
            v.eta,
            x.t(" left", ""),
        }),
    });
    var active: List = .empty;
    var nw: usize = 8;
    for (v.items) |d| {
        if (d.pct >= 100) continue;
        if (active.items.len == @min(10, x.rows -| 7)) break; // the curve before the list
        try active.append(a, d.name);
        nw = @max(nw, text.count(d.name));
    }
    nw = @min(24, nw);
    var left = active.items.len;
    for (v.items) |d| {
        if (d.pct >= 100) continue;
        if (left == 0) break;
        left -= 1;
        try out.append(a, try fmt(a, "   {f}{s}" ++ reset ++ " {s}  {f}{d:>3} %" ++ reset, .{
            c.dim, try text.fitPad(a, d.name, nw), try draw.hairline(x, @max(8, sw -| nw -| 1), flt(d.pct) / 100, c.second, 0), c.faint, d.pct,
        }));
    }
    return out;
}

// -- installation: every package a point of the mosaic -------------------------

fn kindHue(x: Ctx, k: lines.Kind) Rgb {
    const c = x.k.tones;
    return switch (k) {
        .upgrade => c.accent,
        .install => c.second,
        .reinstall => c.info,
        .downgrade => c.time,
        .remove => c.failure,
    };
}

/// Lights up while being processed, then glows on for a while.
fn point(s: *stages.Forge, x: Ctx, run: *stages.Run, from: usize, to: usize, now: f64, final: bool) Error![]const u8 {
    const none = try fmt(x.a, "{f}·", .{x.k.tones.track});
    var latest: ?stages.Forge.Item = null;
    var major = false;
    for (from..to + 1) |i| {
        const it = s.items.get(i) orelse continue;
        const big = it.kind != .remove and run.majors.contains(it.name);
        const t1 = it.t1 orelse {
            if (final or i != s.cur) continue;
            return fmt(x.a, "{f}{s}", .{ stages.pulse(kindHue(x, it.kind), now), if (big) "◆" else "•" });
        };
        major = major or big;
        if (latest == null or t1 > latest.?.t1.?) latest = it;
    }
    const it = latest orelse return none;
    const hue = if (major) x.k.tones.signal else kindHue(x, it.kind);
    const glow = if (final) 0 else @max(0.0, 1 - (now - it.t1.?) / 1.8);
    const col = lerp(shade(hue, if (major) 0.78 else 0.62), lerp(hue, .white, 0.5), glow);
    return fmt(x.a, "{f}{s}", .{ col, if (it.kind == .remove) "◦" else if (major) "◆" else "•" });
}

pub fn mosaic(s: *stages.Forge, x: Ctx, run: *stages.Run, now: f64, final: bool) Error!List {
    const a = x.a;
    const c = x.k.tones;
    const w = width(x);
    const n = @max(1, s.n);
    const avail = @max(8, w -| 4);
    const most = @max(3, x.rows -| 10);
    var per = @max(8, avail / 2);
    var gap: []const u8 = " ";
    if (std.math.divCeil(usize, n, per) catch unreachable > most) {
        per = avail;
        gap = "";
    }
    const each = @max(1, std.math.divCeil(usize, n, per * most) catch unreachable); // packages per point, only in huge runs above 1
    var out: List = .empty;
    var row: text.Buf = .empty;
    var i: usize = 0;
    while (i * each < n) : (i += 1) {
        if (i % per == 0) {
            if (i > 0) try out.append(a, row.items);
            row = .empty;
            try row.appendSlice(a, "   ");
        }
        try row.print(a, "{s}{s}", .{ try point(s, x, run, i * each + 1, @min(n, (i + 1) * each), now, final), gap });
    }
    try out.append(a, row.items);
    for (out.items) |*l| l.* = try fmt(a, "{s}" ++ reset, .{l.*});
    if (!final) {
        const it = s.items.get(s.cur) orelse return out;
        const label = try text.fit(a, try fmt(a, "({d}/{d}) {s}", .{ s.cur, n, it.label }), @max(12, w -| 30));
        const cells = @max(10, @min(36, w -| text.count(label) -| 16));
        try out.append(a, try fmt(a, "   {f}▸" ++ reset ++ " {f}{s}" ++ reset ++ "  {s}", .{ c.second, c.ink, label, try bars.bar(a, x.k, cells, it.pct, it.name) }));
        return out;
    }
    var counts: std.EnumArray(lines.Kind, usize) = .initFill(0);
    var done: usize = 0;
    for (s.items.values()) |it| {
        if (it.t1 == null) continue;
        counts.getPtr(it.kind).* += 1;
        done += 1;
    }
    var parts: List = .empty;
    for (std.enums.values(lines.Kind)) |k| if (counts.get(k) > 0) {
        try parts.append(a, try fmt(a, "{f}{d} {f}{s}", .{ kindHue(x, k), counts.get(k), c.dim, stages.Forge.label(x, k) }));
    };
    const whole = done >= s.n;
    try out.append(a, try fmt(a, "   {f}{s}" ++ reset ++ " {f}{d} {s} {d} {s} in {s}" ++ reset ++ " {f}· {s}" ++ reset, .{
        if (whole) c.ok else c.time,
        if (whole) "✓" else "◌",
        c.ink,
        done,
        x.t("of", "von"),
        s.n,
        x.t("packages", "Paketen"),
        try text.mmss(a, now - s.t0),
        c.dim,
        try std.mem.join(a, " · ", parts.items),
    }));
    return out;
}

// -- hooks ---------------------------------------------------------------------

/// One point per hook.
pub fn hookChain(s: *stages.Hooks, x: Ctx, now: f64) Error![]const u8 {
    const c = x.k.tones;
    const n = @max(1, s.n, s.hooks.items.len);
    var done: usize = 0;
    var b: text.Buf = .empty;
    try b.appendSlice(x.a, "  ");
    for (1..n + 1) |k| {
        var hue = c.track;
        var dot: []const u8 = "·";
        var i = s.hooks.items.len;
        while (i > 0) : (i -= 1) {
            const h = &s.hooks.items[i - 1];
            if (h.i != k) continue;
            dot = "•";
            hue = if (h.t1 == null) stages.pulse(c.accent, now) else if (h.failed) c.failure else shade(c.second, 0.7);
            break;
        }
        try b.print(x.a, " {f}{s}", .{ hue, dot });
    }
    for (s.hooks.items) |h| done += @intFromBool(h.t1 != null);
    try b.print(x.a, reset ++ "  {f}{d}/{d}" ++ reset, .{ c.faint, done, n });
    return b.items;
}
