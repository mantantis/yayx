// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! The `nachleuchten` theme: the shutter stays open for the whole run, and what
//! remains is where the time went. No film and no opening: `exposure.zig` keeps the
//! light and draws it, this is what stands below.

const std = @import("std");
const text = @import("text.zig");
const lines = @import("lines.zig");
const theme = @import("theme.zig");
const draw = @import("draw.zig");
const stages = @import("stages.zig");
const reel = @import("reel.zig");
const exposure = @import("exposure.zig");
const Film = exposure.Film;
const Canvas = @import("light.zig").Canvas;
const Ctx = draw.Ctx;
const List = draw.List;
const Rgb = text.Rgb;
const Error = text.Error;
const fmt = text.fmt;
const flt = text.flt;
const lerp = text.lerp;
const rgb = theme.rgb;
const reset = text.reset;
const span = reel.span;
const both = reel.both;

const ruby = theme.night_red;
const glowing = theme.night_glow;
const ember = theme.amber;
const ink = rgb(236, 224, 222);
const dim = rgb(158, 132, 134);
const faint = rgb(98, 76, 80);
pub const look: reel.Look = .{ .hot = ruby, .glow = glowing, .done = ember, .ink = ink, .dim = dim, .faint = faint, .bar = &trail };

/// What the theme does on top of its picture.
pub const Fx = struct {
    /// Where a hook usually comes down, as pacman's log has it.
    usual: bool = true,
    /// What took longest gets its name below the picture.
    names: bool = true,
};

/// The film of this run, null in every other theme.
pub fn filmOf(x: Ctx, run: *stages.Run) Error!?*Film {
    if (x.k.theme != .nachleuchten) return null;
    return run.film orelse {
        const m = try run.keep.create(Film);
        m.* = .{};
        run.film = m;
        return m;
    };
}

/// What a download stage has to remember.
pub const Ride = struct {
    /// Where its downloads begin on the film.
    first: ?usize = null,
};

/// The same line the bars are made of.
fn trail(x: Ctx, cells: usize, part: f64) Error![]const u8 {
    var b: text.Buf = .empty;
    try @import("bars.zig").trail(&b, x.a, cells, part);
    return b.items;
}

/// "4,7 s", and minutes from a minute on.
fn secs(x: Ctx, v: f64) Error![]const u8 {
    if (v >= 59.95) return fmt(x.a, "{s} min", .{try text.mmss(x.a, @round(v))});
    const s = try std.fmt.allocPrint(x.a, "{d:.1} s", .{@max(0, v)});
    if (x.l == .de) std.mem.replaceScalar(u8, s, '.', ',');
    return s;
}

/// "linux-7.3.8.arch1-1-x86_64" → "linux"
fn packageName(file: []const u8) []const u8 {
    var end = file.len;
    for (0..3) |_| end = std.mem.lastIndexOfScalar(u8, file[0..end], '-') orelse return file;
    return file[0..end];
}

// -- the picture ------------------------------------------------------------------------

const State = struct { over: bool = false, still: bool = false, settled: f32 = 0, torn: bool = false, chosen: []const usize = &.{} };

fn picture(x: Ctx, run: *const stages.Run, m: *Film, l: Film.Layout, now: f64, o: State, out: *List) Error!void {
    const rows = @min(13, reel.pictureRows(x) orelse 8);
    m.follow(l, now, o.over, o.still);
    const pins = try x.a.alloc(exposure.Pin, l.spots.len);
    @memset(pins, .{});
    // as large as the plan said, or else as what came down the line
    var sizes: std.StringHashMapUnmanaged(f64) = .empty;
    for (l.spots) |s| if (s.e.kind == .load) try sizes.put(x.a, s.e.name, s.e.bytes);
    var known = run.sizes.iterator();
    while (known.next()) |e| try sizes.put(x.a, e.key_ptr.*, e.value_ptr.*);
    var largest: f64 = 1;
    for (l.spots) |s| if (s.e.kind == .package) {
        largest = @max(largest, sizes.get(s.e.name) orelse 0);
    };
    for (l.spots, pins) |s, *pin| if (s.e.kind == .package) {
        const gone = run.removed.contains(s.e.name);
        pin.* = .{ .high = @floatCast(std.math.pow(f64, @max(0, sizes.get(s.e.name) orelse 0) / largest, 0.4)), .major = !gone and run.majors.contains(s.e.name), .gone = gone };
    };
    // outside kitty everything is made of dots: blocks are too coarse for a line this thin
    const c: Canvas = try .init(x.a, span(x), rows, if (x.px) |px| px.cell else Canvas.dotted, true);
    exposure.draw(c, .{ .film = m, .layout = l, .now = now, .pins = pins, .chosen = o.chosen, .settled = o.settled, .usual = x.k.fx.nachleuchten.usual, .torn = o.torn });
    const list = if (x.px) |px| try px.film(x.a, .{ .w = c.w, .h = c.h, .px = try c.rgba() }, c.cols, c.rows, o.still) else try c.braille();
    for (list) |row| try out.append(x.a, try std.mem.concat(x.a, u8, &.{ "   ", row, reset }));
}

fn toneOf(k: exposure.Kind) Rgb {
    return switch (k) {
        .load => ruby,
        .hook, .build => ember,
        .check, .package => ink,
    };
}

const Label = struct { name: []const u8, said: []const u8, col: Rgb, w: usize, at: usize, d: f64 };

/// Names and times right below their arcs. They make room for each other, and if there is
/// none left, whatever took the least time goes without.
fn names(x: Ctx, m: *const Film, l: Film.Layout, chosen: []const usize, out: *List) Error!void {
    const a = x.a;
    const w = span(x);
    var list: std.ArrayList(Label) = .empty;
    for (chosen) |i| {
        const s = l.spots[i];
        const d = s.b - s.a;
        const name = try text.fit(a, std.mem.trimEnd(u8, s.e.name, ". …"), 30);
        var said = try fmt(a, "{s} · {d:.0} %", .{ try secs(x, d), d / @max(1e-3, l.total) * 100 });
        // the clock of the log has whole seconds only
        if (s.e.usual) |u| if (d > u * 1.2 + 1) {
            said = try fmt(a, "{s} · {s} {d:.0} s", .{ said, x.t("usually", "sonst"), u });
        };
        const wide = @max(text.width(name), text.width(said));
        const mid = text.idx(exposure.place(m, (s.a + s.b) / 2, @floatFromInt(w)));
        try list.append(a, .{ .name = name, .said = said, .col = if (s.e.failed) x.k.p.pink else toneOf(s.e.kind), .w = wide, .at = mid -| wide / 2, .d = d });
    }
    arrange(&list, w);
    var top: text.Buf = .empty;
    var low: text.Buf = .empty;
    var ends: [2]usize = @splat(0);
    for (list.items) |o| for ([_]*text.Buf{ &top, &low }, [_][]const u8{ o.name, o.said }, [_]Rgb{ ink, o.col }, &ends) |b, s, col, *end| {
        const at = o.at + (o.w - text.width(s)) / 2;
        try b.print(a, "{s}{f}{s}", .{ try text.spaces(a, at - end.*), col, s });
        end.* = at + text.width(s);
    };
    for ([_][]const u8{ top.items, low.items }) |s| try out.append(a, try fmt(a, "   {s}" ++ reset, .{s}));
}

/// Moves them apart, two cells at least, and none over the edge.
fn arrange(list: *std.ArrayList(Label), w: usize) void {
    const gap = 2;
    while (list.items.len > 0) {
        const all = list.items;
        var need: usize = gap * (all.len - 1);
        var least: usize = 0;
        for (all, 0..) |o, i| {
            need += o.w;
            if (o.d < all[least].d) least = i;
        }
        if (need > w) {
            _ = list.orderedRemove(least);
            continue;
        }
        var from: usize = 0;
        for (all) |*o| {
            o.at = @max(o.at, from);
            from = o.at + o.w + gap;
        }
        var to = w;
        var i = all.len;
        while (i > 0) {
            i -= 1;
            all[i].at = @min(all[i].at, to - all[i].w);
            to = all[i].at -| gap;
        }
        return;
    }
}

/// The whole time, and what it went into. Where that is too much, the least goes first.
fn shares(x: Ctx, l: Film.Layout) Error![]const u8 {
    var sums = l.sums;
    while (true) {
        var b: text.Buf = .empty;
        try b.print(x.a, "{f}{s}", .{ ink, try secs(x, l.total) });
        var least: ?exposure.Kind = null;
        for (std.enums.values(exposure.Kind)) |k| {
            const v = sums.get(k);
            if (v < 0.05) continue;
            if (least == null or v < sums.get(least.?)) least = k;
            try b.print(x.a, " {f}· {f}{s} {s}", .{ faint, if (k == .check) dim else toneOf(k), switch (k) {
                .load => x.t("download", "Laden"),
                .check => x.t("checks", "Prüfen"),
                .package => x.t("install", "Einspielen"),
                .hook => "Hooks",
                .build => x.t("build", "Bauen"),
            }, try secs(x, v) });
        }
        if (least == null or text.width(b.items) <= span(x)) return fmt(x.a, "   {s}" ++ reset, .{b.items});
        sums.set(least.?, 0);
    }
}

// -- downloads ----------------------------------------------------------------------------

pub fn transfers(s: *stages.Download, x: Ctx, run: *stages.Run, now: f64, final: bool) Error!List {
    const a = x.a;
    const m = (try filmOf(x, run)).?;
    const v = try s.view(a);
    try s.sample(if (final) now + 1 else now, v);
    const first = s.ride.first orelse m.events.items.len;
    s.ride.first = first;
    for (v.items) |d| try m.load(run.keep, first, packageName(d.name), flt(d.pct) / 100, d.xfer, now);
    if (final) m.loaded(now);
    if (reel.pictureRows(x) == null) return @import("classic.zig").transfers(s, x, now, final);
    if (final) return s.bill(x, now, x.k.tones.ok, x.k.tones.ink);
    const cur = if (s.samples.items.len > 0) s.samples.items[s.samples.items.len - 1] else 0;

    var out: List = .empty;
    try picture(x, run, m, try m.layout(a, now), now, .{}, &out);
    if (!s.got) {
        try out.append(a, try fmt(a, "   {f}{s}" ++ reset, .{ dim, x.t("Looking for a mirror …", "Verbindung zu den Spiegeln wird aufgebaut …") }));
        return out;
    }
    const all = if (v.pct > 0) v.xfer * 100 / flt(v.pct) else 0;
    const got = if (all > 0) try fmt(a, "{s} {s} {s}", .{ try x.size(v.xfer), x.t("of", "von"), try x.size(all) }) else try x.size(v.xfer);
    try out.append(a, try both(x, try fmt(a, "{f}{d} %  {f}{s}  {f}{s}", .{ ink, v.pct, dim, got, glowing, try x.rate(cur) }), try fmt(a, "{f}{d}/{d} {s} · {s}{s}{s}", .{
        dim, v.done, v.all, text.plural(v.all, x.t("package", "Paket"), x.t("packages", "Pakete")), x.t("", "noch "), v.eta, x.t(" left", ""),
    })));
    try reel.downloads(x, look, v.items, @min(6, x.rows -| (out.items.len + 5)), &out);
    return out;
}

// -- packages and hooks -----------------------------------------------------------------------

/// How long the last picture takes to come to rest.
pub const settle_seconds = 0.9;

/// How long it took, or how long it may still take.
fn hookLine(x: Ctx, h: *const stages.Hooks.Hook, now: f64, age: usize) Error![]const u8 {
    const a = x.a;
    const cool = 1 - 0.17 * flt(age);
    const busy = h.t1 == null;
    const el = (h.t1 orelse now) - h.t0;
    const usual = if (x.k.fx.nachleuchten.usual) h.usual else null;
    const said = if (busy) "" else try text.plain(a, try stages.Hooks.detail(x, h));
    const nw: usize = @min(44, span(x) / 2);
    const left = try fmt(a, "{f}{s} {f}{s}  {f}{s}", .{
        lerp(.black, if (h.failed) x.k.p.pink else if (busy) glowing else ember, cool),
        if (h.failed) "✗" else if (busy) "◌" else "●",
        lerp(.black, ink, cool),
        try text.fitPad(a, std.mem.trimEnd(u8, h.desc, ". …"), nw),
        lerp(.black, if (busy) ink else dim, cool),
        try text.padLeft(a, try secs(x, el), 7),
    });
    if (busy) if (usual) |u| {
        const rest = u - el;
        return both(x, try fmt(a, "{s} {f}{s} {d:.0} s", .{ left, dim, x.t("of the usual", "von sonst"), u }), if (rest >= 0.5) try fmt(a, "{f}{s}{d:.0} s{s}", .{ ember, x.t("about ", "noch rund "), @round(rest), x.t(" left", "") }) else try fmt(a, "{f}{s}", .{ glowing, x.t("longer than usual", "länger als sonst") }));
    };
    return fmt(a, "   {s}  {f}{s}" ++ reset, .{ left, lerp(.black, dim, cool), try text.fit(a, said, span(x) -| (nw + 13)) });
}

/// `bow`: seconds since everything was done. Null while something still works.
pub fn forge(s: *stages.Forge, x: Ctx, run: *stages.Run, now: f64, bow: ?f64) Error!List {
    const a = x.a;
    const m = (try filmOf(x, run)).?;
    if (bow != null) m.rest(now);
    const l = try m.layout(a, now);
    const n = @max(1, s.n);
    var done: usize = 0;
    var counts: std.EnumArray(lines.Kind, usize) = .initFill(0);
    for (s.items.values()) |it| if (it.t1 != null) {
        done += 1;
        counts.getPtr(it.kind).* += 1;
    };
    var out: List = .empty;
    if (bow) |t| {
        const torn = done < n;
        const still = t > 100;
        const chosen = if (x.k.fx.nachleuchten.names) try exposure.longest(a, l, if (span(x) >= 80) 3 else 2) else &.{};
        try picture(x, run, m, l, now, .{ .over = true, .still = still, .settled = if (still) 1 else @floatCast(text.clamp01(t / settle_seconds)), .torn = torn, .chosen = chosen }, &out);
        if (chosen.len > 0 and x.rows >= 20) try names(x, m, l, chosen, &out);
        try out.append(a, try shares(x, l));
        const what = if (torn) "" else (try @import("matrix.zig").headline(s, x, run))[1];
        try out.append(a, try reel.verdict(s, x, .{ .look = look, .done = done, .n = n, .torn = torn, .counts = &counts, .now = s.t0 + l.total, .what = what }));
        return out;
    }

    try picture(x, run, m, l, now, .{}, &out);
    if (s.n == 0 and s.after == null) return out;
    const room = std.math.clamp(x.rows -| (out.items.len + 6), 1, 5);
    const word = text.plural(n, x.t("package", "Paket"), x.t("packages", "Pakete"));
    const spent = try fmt(a, "{f}{s}", .{ ink, try secs(x, l.total) });
    if (s.after) |*k| {
        const all = k.hooks.items;
        var over: usize = 0;
        for (all) |h| over += @intFromBool(h.t1 != null);
        try out.append(a, try both(x, spent, try fmt(a, "{f}✓ {f}{d} {s} · {d}/{d} Hooks", .{ x.k.tones.ok, dim, done, word, over, @max(k.n, all.len) })));
        for (0..room) |i| try out.append(a, if (i < all.len) try hookLine(x, &all[all.len - 1 - i], now, i) else "");
    } else {
        try out.append(a, try both(x, spent, try fmt(a, "{f}{d}/{d} {s}", .{ dim, @max(1, s.cur), n, word })));
        const all = s.items.values();
        for (0..room) |i| try out.append(a, if (i < all.len) try reel.packageLine(x, look, run, all[all.len - 1 - i], i) else "");
    }
    return out;
}

test "a package is called by its name" {
    try std.testing.expectEqualStrings("linux", packageName("linux-7.3.8.arch1-1-x86_64"));
    try std.testing.expectEqualStrings("linux-firmware-nvidia", packageName("linux-firmware-nvidia-20261224-3-any"));
    try std.testing.expectEqualStrings("core", packageName("core"));
}

test "names make room for each other, and the longest one stays" {
    const a = std.testing.allocator;
    const o: Label = .{ .name = "", .said = "", .col = ink, .w = 20, .at = 0, .d = 1 };
    var list: std.ArrayList(Label) = .empty;
    defer list.deinit(a);
    for ([_]usize{ 0, 50, 52 }, [_]f64{ 2, 1, 9 }) |at, d| {
        var own = o;
        own.at = at;
        own.d = d;
        try list.append(a, own);
    }
    for ([_]usize{ 80, 64, 63, 41, 20 }, [_]usize{ 3, 3, 2, 1, 1 }) |w, left| {
        arrange(&list, w);
        try std.testing.expectEqual(left, list.items.len);
        var from: usize = 0;
        for (list.items) |l| {
            try std.testing.expect(l.at >= from and l.at + l.w <= w);
            from = l.at + l.w + 2;
        }
        try std.testing.expectEqual(9, list.items[list.items.len - 1].d);
    }
}
