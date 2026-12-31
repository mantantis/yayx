// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! What the films drawn with light have in common: the size of their picture, how
//! it gets into the terminal, and the lines of text below it.

const std = @import("std");
const text = @import("text.zig");
const lines = @import("lines.zig");
const draw = @import("draw.zig");
const stages = @import("stages.zig");
const Canvas = @import("light.zig").Canvas;
const Ctx = draw.Ctx;
const List = draw.List;
const Rgb = text.Rgb;
const Error = text.Error;
const fmt = text.fmt;
const flt = text.flt;
const lerp = text.lerp;
const reset = text.reset;

/// The colors of the text, and the line that shows how far something has come.
pub const Look = struct {
    hot: Rgb,
    glow: Rgb,
    /// A hook that is through.
    done: Rgb,
    ink: Rgb,
    dim: Rgb,
    faint: Rgb,
    /// Major updates and whatever failed. Null: pink, as everywhere.
    loud: ?Rgb = null,
    bar: *const fn (Ctx, usize, f64) Error![]const u8 = &none,

    fn none(_: Ctx, _: usize, _: f64) Error![]const u8 {
        return "";
    }
};

/// Cells a picture may be wide, without its margin.
pub fn span(x: Ctx) usize {
    return @min(100, x.cols -| 5);
}

/// Rows of the picture that fit the window, null when there is no room for one.
pub fn pictureRows(x: Ctx) ?usize {
    if (span(x) < 44) return null;
    if (x.rows >= 32) return 15;
    if (x.rows >= 26) return 13;
    if (x.rows >= 20) return 11;
    return if (x.rows >= 16) 8 else null;
}

pub fn canvas(x: Ctx, rows: usize, sharp: bool) Error!Canvas {
    return .init(x.a, span(x), rows, if (x.px) |px| px.cell else null, sharp);
}

pub fn develop(c: Canvas, x: Ctx, out: *List, final: bool) Error!void {
    const list = if (x.px) |px| try px.film(x.a, .{ .w = c.w, .h = c.h, .px = try c.rgba() }, c.cols, c.rows, final) else try c.blocks();
    for (list) |l| try out.append(x.a, try std.mem.concat(x.a, u8, &.{ "   ", l }));
}

/// `left`, and `right` at the end of the line if there is room for both.
pub fn both(x: Ctx, left: []const u8, right: []const u8) Error![]const u8 {
    const used = text.width(left) + text.width(right);
    const w = span(x);
    if (right.len == 0 or used + 2 > w) return fmt(x.a, "   {s}" ++ reset, .{left});
    return fmt(x.a, "   {s}{s}{s}" ++ reset, .{ left, try text.spaces(x.a, w - used), right });
}

/// What is on its way, and how far it is. At most `room` lines.
pub fn downloads(x: Ctx, o: Look, items: []const lines.Transfer, room: usize, out: *List) Error!void {
    var left = room;
    const nw: usize = @min(34, span(x) -| 30);
    // unfinished ones first, so that the list never stands still
    for ([_]bool{ false, true }) |ready| for (items) |d| {
        if ((d.pct >= 100) != ready or left == 0) continue;
        left -= 1;
        try out.append(x.a, try fmt(x.a, "   {f}{s}  {f}{s}  {s} {f}{s}" ++ reset, .{
            if (ready) o.faint else o.ink,                     try text.fitPad(x.a, d.name, nw),
            o.faint,                                           try text.padLeft(x.a, try x.size(d.xfer), 10),
            try o.bar(x, span(x) - nw - 19, flt(d.pct) / 100), if (ready) x.k.tones.ok else o.dim,
            if (ready) "  ✓" else try fmt(x.a, "{d:>3}", .{d.pct}),
        }));
    };
}

/// The newest one on top, the others cool down.
pub fn packageLine(x: Ctx, o: Look, run: *stages.Run, it: stages.Forge.Item, age: usize) Error![]const u8 {
    const major = it.kind != .remove and run.majors.contains(it.name);
    const hot = if (major) o.loud orelse x.k.p.pink else o.hot;
    const cool = 1 - 0.17 * flt(age);
    const v = run.versions.get(it.name) orelse .{ "", "" };
    const nw: usize = @min(28, span(x) / 3);
    const left = try fmt(x.a, "{f}{s} {f}{s}", .{ lerp(.black, hot, cool), if (it.kind == .remove) "◦" else if (major) "◆" else "●", lerp(.black, if (major) hot else o.ink, cool), try text.fitPad(x.a, it.name, nw) });
    if (it.t1 == null) return both(x, try fmt(x.a, "{s}  {s}", .{ left, try o.bar(x, @min(40, span(x) -| (nw + 14)), flt(it.pct) / 100) }), try fmt(x.a, "{f}{d} %", .{ o.dim, it.pct }));
    const said = if (it.kind == .remove or v[1].len == 0) stages.Forge.label(x, it.kind) else if (v[0].len == 0) v[1] else try fmt(x.a, "{s} → {s}", .{ v[0], v[1] });
    return fmt(x.a, "   {s}  {f}{s}" ++ reset, .{ left, lerp(.black, o.dim, cool), try text.fit(x.a, said, span(x) -| (nw + 4)) });
}

pub fn hookLine(x: Ctx, o: Look, h: *const stages.Hooks.Hook, now: f64, age: usize) Error![]const u8 {
    const busy = h.t1 == null;
    const cool = 1 - 0.17 * flt(age);
    const hot = if (h.failed) o.loud orelse x.k.p.pink else if (busy) o.glow else o.done;
    const desc = std.mem.trimEnd(u8, h.desc, ". …");
    const said = if (busy) "" else try text.plain(x.a, try stages.Hooks.detail(x, h));
    // a longer name takes what the rest of the line leaves
    const nw = @max(@min(44, span(x) / 2), @min(text.count(desc), span(x) -| @max(4 + text.width(said), if (busy) @as(usize, 28) else 0)));
    const left = try fmt(x.a, "{f}{s} {f}{s}", .{ lerp(.black, hot, cool), if (h.failed) "✗" else if (busy) "◌" else "●", lerp(.black, o.ink, cool), try text.fitPad(x.a, desc, nw) });
    const el = now - h.t0;
    if (busy) {
        // nobody knows how long: the light runs to and fro
        const part = if (h.usual) |u| @min(0.97, el / @max(0.1, u)) else 0.5 - 0.5 * @cos(el * 2.4);
        return both(x, try fmt(x.a, "{s}  {s}", .{ left, try o.bar(x, @min(30, span(x) -| (nw + 12)), part) }), if (el >= 1) try fmt(x.a, "{f}{s}", .{ o.dim, try text.mmss(x.a, el) }) else "");
    }
    return fmt(x.a, "   {s}  {f}{s}" ++ reset, .{ left, lerp(.black, o.dim, cool), try text.fit(x.a, said, span(x) -| (nw + 4)) });
}

/// All that remains of an installation when a build comes after it.
pub fn brief(s: *stages.Forge, x: Ctx, o: Look, now: f64) Error![]const u8 {
    var counts: std.EnumArray(lines.Kind, usize) = .initFill(0);
    for (s.items.values()) |it| counts.getPtr(it.kind).* += 1;
    return verdict(s, x, .{ .look = o, .done = s.n, .n = s.n, .torn = false, .counts = &counts, .now = now, .what = "" });
}

pub const Verdict = struct { look: Look, done: usize, n: usize, torn: bool, counts: *const std.EnumArray(lines.Kind, usize), now: f64, what: []const u8, reboot: bool = true };

/// The line under the last picture. What finds no room in it is left out.
pub fn verdict(s: *stages.Forge, x: Ctx, o: Verdict) Error![]const u8 {
    const a = x.a;
    var b: text.Buf = .empty;
    try b.print(a, "{f}{s} {f}{d} {s} {d} {s}", .{
        if (o.torn) o.look.loud orelse x.k.p.pink else x.k.tones.ok,
        if (o.torn) "✗" else "✓",
        o.look.ink,
        o.done,
        x.t("of", "von"),
        o.n,
        text.plural(o.n, x.t("package", "Paket"), x.t("packages", "Paketen")),
    });
    if (o.now - s.t0 >= 1) try b.print(a, " in {s}", .{try text.mmss(a, o.now - s.t0)});
    var more: List = .empty;
    if (std.mem.indexOf(u8, o.what, " · ") != null) try more.append(a, try fmt(a, "{f}{s}", .{ o.look.glow, o.what })); // what stands in the sky
    for (std.enums.values(lines.Kind)) |k| if (o.counts.get(k) > 0) try more.append(a, try fmt(a, "{f}{d} {s}", .{ o.look.dim, o.counts.get(k), stages.Forge.label(x, k) }));
    if (s.after) |k| try more.append(a, try fmt(a, "{f}{d} {s}", .{ o.look.dim, k.hooks.items.len, text.plural(k.hooks.items.len, x.t("hook", "Hook"), x.t("hooks", "Hooks")) }));
    if (!o.torn and o.reboot) for (s.items.values()) |it| if (it.kind != .remove and lines.isKernel(it.name)) {
        try more.append(a, try fmt(a, "{f}{s}", .{ o.look.loud orelse x.k.p.pink, x.t("reboot recommended", "Neustart empfohlen") }));
        break;
    };
    for (more.items) |m| {
        if (text.width(b.items) + text.width(m) + 3 <= span(x)) try b.print(a, " {f}· {s}", .{ o.look.faint, m });
    }
    return fmt(a, "   {s}" ++ reset, .{b.items});
}
