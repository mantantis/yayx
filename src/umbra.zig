// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! The `umbra` theme: what is the big one today, and how much of it is left?
//! The most important package gets a file of its own: how often it was here, when it
//! last came, what has to follow. The strip below its name is what is left to do. `corona.zig` has
//! the picture beside it.

const std = @import("std");
const Allocator = std.mem.Allocator;
const text = @import("text.zig");
const lines = @import("lines.zig");
const theme = @import("theme.zig");
const draw = @import("draw.zig");
const stages = @import("stages.zig");
const reel = @import("reel.zig");
const corona = @import("corona.zig");
const sysinfo = @import("sysinfo.zig");
const Canvas = @import("light.zig").Canvas;
const Past = sysinfo.Past;
const Ctx = draw.Ctx;
const List = draw.List;
const Rgb = text.Rgb;
const Error = text.Error;
const fmt = text.fmt;
const flt = text.flt;
const lerp = text.lerp;
const rgb = theme.rgb;
const reset = text.reset;
const bold = "\x1b[1m";
const span = reel.span;

const gold = theme.umbra_gold;
const red = theme.umbra_red;
const glow = rgb(255, 226, 170);
const ink = rgb(232, 224, 210);
const dim = rgb(152, 140, 122);
const faint = rgb(100, 90, 78);
pub const look: reel.Look = .{ .hot = gold, .glow = glow, .done = gold, .ink = ink, .dim = dim, .faint = faint };

/// What the theme does on top of its picture.
pub const Fx = struct {
    /// Earlier updates of the package, as pacman's log has them.
    history: bool = true,
    /// The last light, less than a second.
    diamond: bool = true,
    /// What a failed run leaves behind.
    exit: bool = true,
};

// -- who it is ------------------------------------------------------------------------

const Pack = struct {
    kind: lines.Kind = .upgrade,
    old: []const u8 = "",
    new: []const u8 = "",
    bytes: f64 = 0,
    /// How much of it is here, and how much is in the system, 0 to 1.
    got: f64 = 0,
    on: f64 = 0,
    /// When it was through.
    at: f64 = 0,
};

/// What this theme knows about a run.
pub const Dossier = struct {
    packs: std.StringArrayHashMapUnmanaged(Pack) = .empty,
    /// How much of the plan is in there, and how much was known when the lead was chosen.
    planned: usize = 0,
    chosen: usize = 0,
    lead: []const u8 = "",
    past: Past = .{},
    still: corona.Still = .{},
    /// The picture of a run that broke off already stands there.
    torn: bool = false,

    fn of(run: *stages.Run) Error!*Dossier {
        const d = run.dossier orelse new: {
            const d = try run.keep.create(Dossier);
            d.* = .{};
            run.dossier = d;
            break :new d;
        };
        if (d.planned == run.versions.count()) return d;
        d.planned = run.versions.count();
        var it = run.versions.iterator();
        while (it.next()) |e| {
            const v = e.value_ptr.*;
            const p = try d.pack(run, e.key_ptr.*);
            p.old = v[0];
            p.new = v[1];
            p.kind = if (v[1].len == 0) .remove else if (v[0].len == 0) .install else if (std.mem.eql(u8, v[0], v[1])) .reinstall else .upgrade;
            p.bytes = @max(p.bytes, run.sizes.get(e.key_ptr.*) orelse 0);
        }
        return d;
    }

    fn pack(d: *Dossier, run: *stages.Run, name: []const u8) Error!*Pack {
        const e = try d.packs.getOrPut(run.keep, name);
        if (!e.found_existing) {
            e.key_ptr.* = try run.keep.dupe(u8, name);
            e.value_ptr.* = .{};
        }
        return e.value_ptr;
    }

    fn main(d: *const Dossier) Pack {
        return d.packs.get(d.lead) orelse .{};
    }

    /// The most important one of all that are known by now.
    fn choose(d: *Dossier, run: *stages.Run, now: f64) Error!void {
        const n = d.planned + d.packs.count();
        if (d.chosen == n) return;
        d.chosen = n;
        var best: []const u8 = "";
        for (d.packs.keys(), d.packs.values()) |name, p| {
            if (best.len == 0 or before(run, name, p, best, d.packs.get(best).?)) best = name;
        }
        if (std.mem.eql(u8, best, d.lead)) return;
        d.lead = best;
        const day = sysinfo.epoch();
        // the log may already have this one
        d.past = if (run.sys) |sys| try sys.pastOf(best, day - @max(0, now - run.t0)) else try sample(run.keep, day);
    }

    fn before(run: *const stages.Run, name: []const u8, p: Pack, other: []const u8, o: Pack) bool {
        const a = rank(name, run.majors.contains(name)) + @as(usize, if (p.kind == .remove) 1000 else 0);
        const b = rank(other, run.majors.contains(other)) + @as(usize, if (o.kind == .remove) 1000 else 0);
        if (a != b) return a < b;
        if (p.bytes != o.bytes) return p.bytes > o.bytes;
        return std.mem.lessThan(u8, name, other);
    }

    /// How often it was here, this time included.
    fn nth(d: *const Dossier) usize {
        return d.past.updates.len + 1;
    }
};

/// What much else stands on. A name that ends in `*` stands for all that begin like it.
const pillars = [_][]const u8{ "systemd", "glibc", "nvidia*", "mesa", "hyprland", "pacman", "qt6-base", "python" };

fn rank(name: []const u8, major: bool) usize {
    if (lines.isKernel(name)) return 0;
    for (pillars, 1..) |full, i| {
        const key = std.mem.trimEnd(u8, full, "*");
        if (if (key.len < full.len) std.mem.startsWith(u8, name, key) else std.mem.eql(u8, name, key)) return if (major) i else i + 20;
    }
    return if (major) 50 else 99;
}

/// For the previews of the setup, which know nothing about this system.
fn sample(a: Allocator, day: f64) Error!Past {
    const ago = [_]u16{ 171, 164, 160, 158, 149, 143, 138, 131, 127, 121, 112, 108, 101, 97, 88, 84, 79, 72, 66, 61, 57, 49, 45, 38, 33, 27, 22, 14, 9, 5 };
    const list = try a.alloc(Past.Update, ago.len);
    for (list, ago, 0..) |*u, d, i| u.* = .{ .at = day - flt(d) * 86400, .step = if (i % 11 == 6) .minor else if (i % 4 == 1) .rebuild else .patch };
    return .{ .from = day - 180 * 86400, .updates = list };
}

/// "linux-7.3.8.arch1-1-x86_64" → "linux" and "7.3.8.arch1-1"
fn split(file: []const u8) [2][]const u8 {
    var end = file.len;
    var last = file.len;
    for (0..3) |i| {
        end = std.mem.lastIndexOfScalar(u8, file[0..end], '-') orelse return .{ file, "" };
        if (i == 0) last = end;
    }
    return .{ file[0..end], file[end + 1 .. last] };
}

// -- the file ---------------------------------------------------------------------------

/// What is left is red, what was just done still shows.
pub fn strip(out: *text.Buf, a: Allocator, cells: usize, left: f64, was: f64) Allocator.Error!void {
    const at = if (left <= 0) 0 else @max(1, text.idx(text.halfEven(text.clamp01(left) * flt(cells), 1)));
    const lost = @max(at, text.idx(text.halfEven(text.clamp01(was) * flt(cells), 1)));
    for (0..cells) |i| {
        if (i < at) {
            try out.print(a, "{f}━", .{lerp(rgb(104, 10, 22), red, flt(i + 1) / flt(at))});
        } else if (i < lost) {
            try out.print(a, "{f}━", .{lerp(glow, rgb(120, 88, 52), flt(i - at) / flt(lost - at))});
        } else {
            if (i == lost) try out.print(a, "{f}", .{rgb(48, 36, 34)});
            try out.appendSlice(a, "─");
        }
    }
    try out.appendSlice(a, reset);
}

/// `left`, and `right` at the end of the line if there is room for both.
fn pair(x: Ctx, w: usize, left: []const u8, right: []const u8) Error![]const u8 {
    const used = text.width(left) + text.width(right);
    if (right.len == 0 or used + 2 > w) return left;
    return fmt(x.a, "{s}{s}{s}", .{ left, try text.spaces(x.a, w - used), right });
}

/// A name takes what the end of the line leaves.
fn named(x: Ctx, w: usize, mark: []const u8, hot: Rgb, name: []const u8, col: Rgb, right: []const u8) Error![]const u8 {
    return pair(x, w, try fmt(x.a, "{f}{s} {f}{s}", .{ hot, mark, col, try text.fit(x.a, name, w -| (text.width(right) + 4)) }), right);
}

/// Words with a dot between them, as many as fit.
fn dotted(x: Ctx, w: usize, words: []const []const u8) Error![]const u8 {
    var b: text.Buf = .empty;
    for (words) |s| {
        if (s.len == 0) continue;
        const far = text.width(b.items);
        if (far > 0 and far + 3 + text.width(s) > w) break;
        if (far > 0) try b.print(x.a, " {f}· ", .{faint});
        try b.appendSlice(x.a, s);
    }
    return b.items;
}

fn entry(x: Ctx, w: usize, key: []const u8, words: []const []const u8) Error![]const u8 {
    return fmt(x.a, "{f}{s}{s}", .{ faint, try text.pad(x.a, key, 9), try dotted(x, w -| 9, words) });
}

fn ordinal(x: Ctx, n: usize) Error![]const u8 {
    if (x.l == .de) return fmt(x.a, "{d}.", .{n});
    const teen = n % 100 >= 11 and n % 100 <= 13;
    return fmt(x.a, "{d}{s}", .{ n, if (teen) "th" else switch (n % 10) {
        1 => "st",
        2 => "nd",
        3 => "rd",
        else => "th",
    } });
}

/// The how manieth update it is. Nothing about a package that is new, or that goes.
fn nthUpdate(x: Ctx, d: *const Dossier) Error![]const u8 {
    const kind = d.main().kind;
    if (kind != .upgrade) return stages.Forge.label(x, kind);
    if (!x.k.fx.umbra.history or d.lead.len == 0) return "";
    return fmt(x.a, "{s} {s}", .{ try ordinal(x, d.nth()), x.t("update", "Update") });
}

fn days(at: f64) ?i64 {
    const t = sysinfo.localAt(@intFromFloat(at)) orelse return null;
    return sysinfo.dayNumber(t.year, t.month, t.day);
}

fn lately(x: Ctx, d: *const Dossier) Error![]const u8 {
    const all = d.past.updates;
    if (all.len == 0 or !x.k.fx.umbra.history) return "";
    const ago = @max(0, (days(sysinfo.epoch()) orelse return "") - (days(all[all.len - 1].at) orelse return ""));
    const said = switch (ago) {
        0 => x.t("today", "heute"),
        1 => x.t("yesterday", "gestern"),
        else => if (x.l == .de) try fmt(x.a, "vor {d} Tagen", .{ago}) else try fmt(x.a, "{d} days ago", .{ago}),
    };
    return fmt(x.a, "{f}{s} {f}{s}", .{ faint, x.t("last", "zuletzt"), dim, said });
}

/// Whole days between two updates, null when nobody can say.
fn rhythm(x: Ctx, d: *const Dossier) ?usize {
    if (!x.k.fx.umbra.history) return null;
    return @max(1, text.idx(@round(d.past.rhythm() orelse return null)));
}

fn often(x: Ctx, d: *const Dossier) Error![]const u8 {
    const n = rhythm(x, d) orelse return "";
    if (n == 1) return fmt(x.a, "{f}{s} {f}{s}", .{ faint, x.t("usually", "sonst"), dim, x.t("daily", "täglich") });
    return fmt(x.a, "{f}{s} {f}{d} {s}", .{ faint, x.t("usually every", "sonst alle"), dim, n, x.t("days", "Tage") });
}

fn step(x: Ctx, p: Pack) Error![]const u8 {
    if (p.kind != .upgrade or p.old.len == 0) return "";
    const size = lines.jump(p.old, p.new).size;
    return fmt(x.a, "{f}{s}", .{ if (size == .major) x.k.p.pink else dim, switch (size) {
        .major => "Major-Release",
        .minor => "Minor-Release",
        .patch => "Patch-Release",
        .rebuild, .new => "Rebuild",
    } });
}

/// What has to follow, before it has happened.
fn follows(x: Ctx, d: *const Dossier) Error![]const u8 {
    if (d.main().kind == .remove) return "";
    const s = if (lines.isKernel(d.lead))
        x.t("reboot due afterwards", "danach Reboot nötig")
    else if (lines.isCore(d.lead))
        x.t("reboot recommended", "danach Reboot empfohlen")
    else if (lines.isHyprland(d.lead))
        x.t("log in again afterwards", "danach neu anmelden")
    else
        return "";
    return fmt(x.a, "{f}{s}", .{ gold, s });
}

/// The two lines that stay the same for the whole run.
fn facts(x: Ctx, w: usize, d: *const Dossier, loading: bool) Error![2][]const u8 {
    const p = d.main();
    return .{
        try dotted(x, w, &.{ if (!loading and p.kind == .upgrade and x.k.fx.umbra.history) try fmt(x.a, "{f}{s}", .{ dim, try nthUpdate(x, d) }) else "", try lately(x, d), try often(x, d) }),
        try dotted(x, w, &.{ if (p.bytes > 0) try fmt(x.a, "{f}{s}", .{ dim, try x.size(p.bytes) }) else "", try step(x, p), try follows(x, d) }),
    };
}

fn versions(x: Ctx, w: usize, p: Pack) Error![]const u8 {
    if (p.old.len == 0 or p.new.len == 0 or p.kind == .reinstall) return fmt(x.a, "{f}{s}", .{ gold, try text.fit(x.a, if (p.new.len > 0) p.new else p.old, w) });
    const half = (w -| 3) / 2;
    const old = try text.fit(x.a, p.old, @max(half, w -| (3 + text.count(p.new))));
    return fmt(x.a, "{f}{s} → {f}{s}", .{ faint, old, gold, try text.fit(x.a, p.new, w -| (3 + text.count(old))) });
}

/// Where picture and text go.
const Plan = struct {
    high: usize,
    cols: usize,
    w: usize,
    /// Lines for whatever is being worked on.
    slots: usize,

    const least = 8;

    fn of(x: Ctx) Plan {
        var high = @min(13, reel.pictureRows(x) orelse least);
        const tall = Canvas.aspect(if (x.px) |px| px.cell else Canvas.dotted);
        while (true) : (high -= 1) {
            const cols: usize = @intFromFloat(@ceil(flt(high) * tall));
            const w = span(x) -| (cols + 2);
            if (w >= 42 or high == least) return .{ .high = high, .cols = cols, .w = w, .slots = @min(4, high - 6) };
        }
    }
};

/// `head` is four lines, `body` two or more, `more` as many as there is room for.
fn compose(x: Ctx, o: Plan, p: corona.Picture, d: *Dossier, keep: Allocator, still: bool, head: [4][]const u8, body: []const []const u8, more: []const []const u8) Error!List {
    const a = x.a;
    const c: Canvas = try .init(a, o.cols, o.high, if (x.px) |px| px.cell else Canvas.dotted, true);
    try corona.draw(c, keep, &d.still, @intFromPtr(d.lead.ptr), p);
    const pic = if (x.px) |px| try px.film(a, .{ .w = c.w, .h = c.h, .px = try c.rgba() }, c.cols, c.rows, still) else try c.braille();
    const side = try a.alloc([]const u8, o.high);
    @memset(side, "");
    // room between the blocks, the most important one first
    const slots = if (more.len > 0) o.slots else 0;
    const spare = o.high -| (4 + body.len + slots);
    var at: usize = @intFromBool(spare >= 3 or slots == 0 and spare >= 2);
    for (head) |l| {
        side[at] = l;
        at += 1;
    }
    at += @intFromBool(spare >= 1);
    for (body) |l| if (at < side.len) {
        side[at] = l;
        at += 1;
    };
    at += @intFromBool(spare >= 2);
    for (more) |l| if (at < side.len) {
        side[at] = l;
        at += 1;
    };
    var out: List = .empty;
    for (pic, side) |l, r| try out.append(a, try std.mem.concat(a, u8, &.{ "   ", l, reset, "  ", r, reset }));
    return out;
}

fn title(x: Ctx, w: usize, name: []const u8, said: []const u8, right: []const u8) Error![]const u8 {
    const room = w -| (text.width(said) + text.width(right) + 3);
    return pair(x, w, try fmt(x.a, bold ++ "{f}{s}" ++ reset ++ "{s}", .{ ink, try text.fit(x.a, name, @max(8, room)), said }), right);
}

fn rest(x: Ctx, w: usize, left: f64, was: f64) Error![]const u8 {
    var b: text.Buf = .empty;
    try strip(&b, x.a, w, left, was);
    return b.items;
}

// -- the run ----------------------------------------------------------------------------------

/// What a stage remembers from one frame to the next.
pub const Wane = struct {
    at: ?f64 = null,
    /// What was left a moment ago.
    was: f64 = 1,

    fn go(s: *Wane, now: f64, left: f64) void {
        const dt = std.math.clamp(now - (s.at orelse now), 0, 0.25);
        s.at = now;
        s.was = if (left > s.was) left else s.was + (left - s.was) * @min(1, dt * 1.6);
    }
};

/// The large ones first.
fn sorted(x: Ctx, d: *const Dossier) Error![]const usize {
    const out = try x.a.alloc(usize, d.packs.count());
    for (out, 0..) |*to, i| to.* = i;
    std.sort.pdq(usize, out, d, struct {
        fn less(o: *const Dossier, a: usize, b: usize) bool {
            const l = o.packs.values()[a].bytes;
            const r = o.packs.values()[b].bytes;
            return if (l != r) l > r else a < b;
        }
    }.less);
    return out;
}

/// `n`: how many there are at least. Without a plan their names come one by one.
fn pieces(x: Ctx, run: *const stages.Run, d: *const Dossier, loading: bool, n: usize) Error![]corona.Piece {
    const order = try sorted(x, d);
    const out = try x.a.alloc(corona.Piece, @max(order.len, @min(n, 1000)));
    for (out[order.len..]) |*to| to.* = .{ .state = if (loading) .waiting else .loaded };
    for (out[0..order.len], order) |*to, i| {
        const p = d.packs.values()[i];
        const name = d.packs.keys()[i];
        const part: f32 = @floatCast(if (loading) p.got else p.on);
        to.* = .{
            .size = @floatCast(p.bytes),
            .left = 1 - part,
            .state = if (p.on >= 1) .gone else if (!loading or part >= 1) .loaded else .waiting,
            .loud = p.kind != .remove and run.majors.contains(name),
            .busy = part > 0 and part < 1,
        };
    }
    return out;
}

fn seen(x: Ctx, d: *const Dossier) Past {
    return if (x.k.fx.umbra.history) d.past else .{ .from = d.past.from };
}

pub fn transfers(s: *stages.Download, x: Ctx, run: *stages.Run, now: f64, final: bool) Error!List {
    const a = x.a;
    if (reel.pictureRows(x) == null) return @import("classic.zig").transfers(s, x, now, final);
    const v = try s.view(a);
    try s.sample(if (final) now + 1 else now, v);
    const d: *Dossier = try .of(run);
    for (v.items) |t| {
        const file = split(t.name);
        const p = try d.pack(run, file[0]);
        p.got = flt(t.pct) / 100;
        // a few percent only let guess how large it is
        if (!run.sizes.contains(file[0]) and t.pct > 0 and (p.bytes == 0 or t.pct == 100)) p.bytes = t.xfer / p.got;
        if (p.new.len == 0) p.new = try run.keep.dupe(u8, file[1]);
    }
    try d.choose(run, now);
    if (final) return s.bill(x, now, x.k.tones.ok, x.k.tones.ink);
    const cur = if (s.samples.items.len > 0) s.samples.items[s.samples.items.len - 1] else 0;
    const wane = &s.wane;
    // what the plan said is better than what a few percent let guess
    const plan = if (v.whole) 0 else text.sizeField(run.download);
    const all = if (plan >= v.xfer and plan > 0) plan else if (v.pct > 0) v.xfer * 100 / flt(v.pct) else 0;
    const left = if (all > 0 and v.pct < 100) 1 - v.xfer / all else 1 - flt(v.pct) / 100;
    wane.go(now, left);

    const o: Plan = .of(x);
    const w = o.w;
    const eta = try fmt(a, "{f}{s}{s}{s}", .{ dim, x.t("", "noch "), v.eta, x.t(" left", "") });
    const count = if (!s.got)
        try fmt(a, "{f}{s}", .{ dim, try text.fit(a, x.t("Looking for a mirror …", "Verbindung zu den Spiegeln …"), w) })
    else
        try pair(x, w, try pair(x, w, if (all > 0) try fmt(a, "{f}{s} {f}{s} {s} {s}", .{ ink, try x.size(@max(0, all - v.xfer)), dim, x.t("of", "von"), try x.size(all), x.t("left", "übrig") }) else try fmt(a, "{f}{s}", .{ ink, try x.size(v.xfer) }), try fmt(a, "{f}{s} {f}· {s}", .{ gold, try x.rate(cur), faint, eta })), eta);

    // the large ones on top: they are what you wait for
    var more: List = .empty;
    const order = try sorted(x, d);
    for (order) |i| {
        const p = d.packs.values()[i];
        const name = d.packs.keys()[i];
        if (more.items.len == o.slots) break;
        for (v.items) |t| {
            if (t.pct < 100 and std.mem.eql(u8, split(t.name)[0], name)) break;
        } else continue;
        const first = more.items.len == 0;
        try more.append(a, try named(x, w, "◌", gold, name, if (first) ink else dim, if (p.bytes > 0) try fmt(a, "{f}{s}", .{ if (first) dim else faint, try x.size(p.bytes * (1 - p.got)) }) else ""));
    }
    if (more.items.len == 0) try more.append(a, "");
    const lead = d.main();
    return compose(x, o, .{ .past = seen(x, d), .now = sysinfo.epoch(), .ring = try pieces(x, run, d, true, v.all) }, d, run.keep, false, .{
        try title(x, w, d.lead, "", try fmt(a, "{f}{s}", .{ dim, try nthUpdate(x, d) })),
        try versions(x, w, lead),
        try rest(x, w, left, wane.was),
        count,
    }, &try facts(x, w, d, true), more.items);
}

/// How long the last picture takes to come to rest.
pub const diamond_seconds = 0.9;

fn secs(x: Ctx, v: f64) Error![]const u8 {
    return if (v >= 59.5) text.mmss(x.a, @round(v)) else fmt(x.a, "{d:.0} s", .{v});
}

fn hookLine(x: Ctx, w: usize, h: *const stages.Hooks.Hook, now: f64, age: usize) Error![]const u8 {
    const a = x.a;
    const busy = h.t1 == null;
    const el = (h.t1 orelse now) - h.t0;
    const col = if (busy) ink else lerp(.black, dim, 1 - 0.18 * flt(age));
    const right = if (busy) (if (h.usual) |u|
        try fmt(a, "{f}{s} {f}{s} {s}", .{ ink, try secs(x, el), dim, x.t("of the usual", "von sonst"), try secs(x, u) })
    else if (el >= 1) try fmt(a, "{f}{s}", .{ dim, try secs(x, el) }) else "") else if (el >= 1) try fmt(a, "{f}{s}", .{ faint, try secs(x, el) }) else "";
    return named(x, w, if (h.failed) "✗" else if (busy) "◌" else "·", if (h.failed) x.k.p.pink else if (busy) gold else faint, std.mem.trimEnd(u8, h.desc, ". …"), col, right);
}

/// `bow`: seconds since everything was done. Null while something still works.
pub fn forge(s: *stages.Forge, x: Ctx, run: *stages.Run, now: f64, bow: ?f64) Error!List {
    const a = x.a;
    const d: *Dossier = try .of(run);
    const n = @max(1, s.n);
    const hooks: ?*stages.Hooks = if (s.after) |*k| k else null;
    const wane = &s.wane;
    var done: usize = 0;
    var counts: std.EnumArray(lines.Kind, usize) = .initFill(0);
    for (s.items.values()) |it| {
        const p = try d.pack(run, it.name);
        if (d.planned == 0) p.kind = it.kind;
        const on: f64 = if (it.t1 != null) 1 else flt(it.pct) / 100;
        if (on >= 1 and p.on < 1) p.at = it.t1.?;
        p.on = @max(p.on, on);
        if (it.t1 == null) continue;
        done += 1;
        counts.getPtr(it.kind).* += 1;
    }
    try d.choose(run, now);
    const o: Plan = .of(x);
    const w = o.w;
    const lead = d.main();
    const today: ?lines.Jump.Size = if (lead.on < 1 or lead.kind == .remove) null else if (lead.old.len == 0) .new else lines.jump(lead.old, lead.new).size;
    var pic: corona.Picture = .{ .past = seen(x, d), .now = sysinfo.epoch(), .today = today, .grown = @floatCast(text.clamp01((now - lead.at) / 0.6)) };

    if (bow) |t| {
        if (done < n) {
            d.torn = true;
            return broken(x, run, d, o, .{ done, n }, null, try fmt(a, "{f}{s}", .{ x.k.p.pink, x.t("aborted", "abgebrochen") }));
        }
        const b: f32 = @floatCast(if (t > 100) 1 else text.clamp01(t / diamond_seconds));
        pic.grown = 1;
        pic.diamond = if (b < 0.3) b / 0.3 * 2.2 else 1 + 1.2 * (1 - @import("light.zig").smooth(0.3, 1, b));
        var y = x; // the line under the pictures of the others stands in the file here
        y.cols = w + 5;
        const verdict = (try reel.verdict(s, y, .{ .look = look, .done = done, .n = n, .torn = false, .counts = &counts, .now = now, .what = "", .reboot = false }))[3..];
        const what = switch (lead.kind) {
            .upgrade => x.t("updated", "aktualisiert"),
            else => stages.Forge.label(x, lead.kind),
        };
        return compose(x, o, pic, d, run.keep, t > 100, .{
            try title(x, w, d.lead, try fmt(a, " {f}{s}", .{ gold, what }), if (lead.kind == .upgrade and x.k.fx.umbra.history) (if (x.l == .de) try fmt(a, "{f}zum {d}. Mal", .{ dim, d.nth() }) else try fmt(a, "{f}for the {s} time", .{ dim, try ordinal(x, d.nth()) })) else ""),
            try versions(x, w, lead),
            try rest(x, w, 0, 0),
            verdict,
        }, try outcome(x, w, d, hooks, true), &.{});
    }

    if (hooks) |k| {
        const list = k.hooks.items;
        const all = @max(k.n, list.len);
        const left = 1 - k.part(now);
        wane.go(now, left);
        const marks = try a.alloc(corona.Piece, @min(60, @max(1, all)));
        var over: usize = 0;
        for (list) |h| over += @intFromBool(h.t1 != null);
        for (marks, 0..) |*to, i| to.* = if (i >= list.len) .{} else done: {
            const h = list[i];
            if (h.failed) break :done .{ .state = .failed };
            if (h.t1 != null) break :done .{ .state = .gone, .left = 0 };
            const el = now - h.t0;
            // nobody knows how long: it slows down and never arrives
            const part = if (h.usual) |u| @min(0.95, el / @max(0.1, u)) else 0.8 * (1 - @exp(-el / 3));
            break :done .{ .left = @floatCast(1 - part), .busy = true };
        };
        pic.ring = marks;
        var more: List = .empty;
        for (0..@min(o.slots, list.len)) |i| try more.append(a, try hookLine(x, w, &list[list.len - 1 - i], now, i));
        if (more.items.len == 0) try more.append(a, "");
        return compose(x, o, pic, d, run.keep, false, .{
            try title(x, w, d.lead, "", try fmt(a, "{f}Hooks", .{gold})),
            try versions(x, w, lead),
            try rest(x, w, @max(0.01, left), wane.was),
            try pair(x, w, if (all == 0) "" else try fmt(a, "{f}{d} {f}{s} {d} {s}", .{ ink, all - over, dim, x.t("of", "von"), all, x.t("hooks left", "Hooks übrig") }), try fmt(a, "{f}✓ {f}{d} {s}", .{ x.k.tones.ok, dim, done, text.plural(done, x.t("package", "Paket"), x.t("packages", "Pakete")) })),
        }, &try facts(x, w, d, false), more.items);
    }

    const cur = s.items.get(s.cur);
    const part: f64 = if (cur) |it| (if (it.t1 != null) 0 else flt(it.pct) / 100) else 0;
    const left = 1 - @min(1.0, (flt(done) + part) / flt(n));
    wane.go(now, left);
    pic.ring = try pieces(x, run, d, false, n);
    var more: List = .empty;
    const all = s.items.values();
    for (0..@min(o.slots, all.len)) |i| {
        const it = all[all.len - 1 - i];
        const p = d.packs.get(it.name) orelse Pack{};
        const loud = it.kind != .remove and run.majors.contains(it.name);
        const cool = 1 - 0.18 * flt(i);
        const said = if (it.t1 == null) try fmt(a, "{d} %", .{it.pct}) else if (p.new.len == 0) stages.Forge.label(x, it.kind) else p.new;
        try more.append(a, try named(x, w, if (it.t1 == null) "◌" else "·", if (loud) x.k.p.pink else gold, it.name, lerp(.black, if (i == 0) ink else dim, cool), try fmt(a, "{f}{s}", .{ lerp(.black, dim, cool), try text.fit(a, said, w / 2) })));
    }
    if (more.items.len == 0) try more.append(a, "");
    return compose(x, o, pic, d, run.keep, false, .{
        try title(x, w, d.lead, "", try fmt(a, "{f}{s}", .{ gold, if (lead.kind == .upgrade) x.t("Installing", "Einspielen") else stages.Forge.label(x, lead.kind) })),
        try versions(x, w, lead),
        try rest(x, w, left, wane.was),
        if (s.n == 0) "" else try fmt(a, "{f}{d} {f}{s} {d} {s} {s}", .{ ink, n - @min(n, done), dim, x.t("of", "von"), n, text.plural(n, x.t("package", "Paket"), x.t("packages", "Paketen")), x.t("left", "übrig") }),
    }, &try facts(x, w, d, false), more.items);
}

/// As `du -h` says it: "99M"
fn brief(x: Ctx, bytes: f64) Error![]const u8 {
    const g = bytes / (1 << 30);
    return if (g >= 1) fmt(x.a, "{d:.1}G", .{g}) else fmt(x.a, "{d:.0}M", .{bytes / (1 << 20)});
}

/// What it leaves behind: what else was large, what has to follow, and when it comes `again`.
fn outcome(x: Ctx, w: usize, d: *const Dossier, hooks: ?*const stages.Hooks, again: bool) Error![]const []const u8 {
    const a = x.a;
    var out: List = .empty;
    if (hooks) |k| if (k.failed > 0) try out.append(a, try entry(x, w, "Hooks", &.{try fmt(a, "{f}{d} {s}", .{ x.k.p.pink, k.failed, x.t("failed", "fehlgeschlagen") })}));
    var words: List = .empty;
    for (try sorted(x, d)) |i| {
        const p = d.packs.values()[i];
        const name = d.packs.keys()[i];
        if (p.bytes < 1 << 20 or words.items.len == 3) break;
        if (p.on >= 1 and !std.mem.eql(u8, name, d.lead)) try words.append(a, try fmt(a, "{f}{s} {f}{s}", .{ dim, name, gold, try brief(x, p.bytes) }));
    }
    if (words.items.len > 0) try out.append(a, try entry(x, w, "Payload", words.items));

    var need: enum { none, login, better, must } = .none;
    var why: []const u8 = "";
    for (d.packs.keys(), d.packs.values()) |name, p| {
        if (p.on < 1 or p.kind == .remove) continue;
        const own: @TypeOf(need) = if (lines.isKernel(name)) .must else if (lines.isCore(name)) .better else if (lines.isHyprland(name)) .login else continue;
        if (@backingInt(own) < @backingInt(need) or own == need and !std.mem.eql(u8, name, d.lead)) continue;
        need = own;
        why = name;
    }
    why = try text.fit(a, why, w -| 23);
    switch (need) {
        .none => {},
        .login => try out.append(a, try entry(x, w, "Login", &.{try fmt(a, "{f}{s} {f}{s}", .{ dim, x.t("log in again:", "neu anmelden:"), gold, why })})),
        .better => try out.append(a, try entry(x, w, "Reboot", &.{try fmt(a, "{f}{s} {f}{s}", .{ dim, x.t("recommended:", "empfohlen:"), gold, why })})),
        .must => try out.append(a, try entry(x, w, "Reboot", &.{
            if (x.k.kernel.len == 0) try fmt(a, "{f}{s}", .{ dim, x.t("due", "nötig") }) else try fmt(a, "{f}{s} {f}{s}", .{ dim, x.t("due, uname -r still says", "nötig, uname -r meldet noch"), gold, x.k.kernel }),
        })),
    }
    if (again and d.main().kind == .upgrade) if (rhythm(x, d)) |n| try out.append(a, try entry(x, w, "ETA", &.{try fmt(a, "{f}{s} {f}{d} {s}", .{
        dim,
        x.t("next update in about", "nächstes Update in rund"),
        gold,
        n,
        text.plural(n, x.t("day", "Tag"), x.t("days", "Tagen")),
    })}));
    return out.items;
}

// -- and if it goes wrong ------------------------------------------------------------------------

/// Nothing moves any more: a crack in the ring, and what is still the case. `far`: how many
/// packages are through, and of how many. `reason`: why, as far as anybody knows by now.
fn broken(x: Ctx, run: *stages.Run, d: *Dossier, o: Plan, far: ?[2]usize, reason: ?[]const []const u8, right: []const u8) Error!List {
    const a = x.a;
    const w = o.w;
    const lead = d.main();
    const on, const all = far orelse .{ 0, d.packs.count() };
    const state = if (d.lead.len == 0)
        x.t("no transaction started", "keine Transaktion gestartet")
    else if (lead.on >= 1)
        std.mem.trimStart(u8, try fmt(a, "{s} {s}", .{ lead.new, if (lead.kind == .remove) x.t("removed", "entfernt") else x.t("installed", "installiert") }), " ")
    else if (lead.old.len > 0)
        try fmt(a, "{s} {s}", .{ lead.old, x.t("stays installed", "bleibt installiert") })
    else if (lead.kind == .install)
        x.t("not installed", "nicht installiert")
    else
        x.t("unchanged", "unverändert");
    const untouched = run.changed.count() + run.removed.count() == 0;
    const left = if (all == 0) 0 else 1 - flt(on) / flt(all);
    const ring = if (all == 0) &[_]corona.Piece{.{}} else try pieces(x, run, d, on == 0, all);
    return compose(x, o, .{ .past = seen(x, d), .now = sysinfo.epoch(), .ring = ring, .torn = true }, d, run.keep, true, .{
        try title(x, w, if (d.lead.len > 0) d.lead else "yay", "", right),
        try fmt(a, "{f}{s}", .{ gold, try text.fit(a, state, w) }),
        try rest(x, w, left, left),
        if (untouched) try fmt(a, "{f}{s}", .{ dim, x.t("no package changed", "kein Paket verändert") }) else try fmt(a, "{f}{d} {f}{s} {d} {s}", .{ ink, on, dim, x.t("of", "von"), all, x.t("packages installed", "Paketen eingespielt") }),
    }, reason orelse try outcome(x, w, d, null, false), &.{});
}

fn reasonOf(x: Ctx, run: *const stages.Run, code: u8) []const u8 {
    return switch (code) {
        130 => x.t("interrupted", "unterbrochen"),
        137, 143 => x.t("terminated from outside", "von außen beendet"),
        else => switch (run.trouble) {
            .missing => x.t("package not found", "Paket nicht gefunden"),
            .conflict => x.t("file conflict", "Dateikonflikt"),
            .locked => x.t("database is locked", "Datenbank ist gesperrt"),
            .offline => x.t("mirrors out of reach", "Spiegel nicht erreichbar"),
            .other => x.t("see the output above", "siehe Ausgabe oben"),
        },
    };
}

/// The end of a run that failed. Null when there is no room for it.
pub fn exit(x: Ctx, run: *stages.Run, code: u8) Error!?List {
    if (reel.pictureRows(x) == null) return null;
    const a = x.a;
    const d: *Dossier = try .of(run);
    try d.choose(run, 0);
    const o: Plan = .of(x);
    const status = switch (code) {
        130 => "SIGINT",
        137 => "SIGKILL",
        143 => "SIGTERM",
        else => @import("tube.zig").alarm(run.trouble).head,
    };
    const said = try fmt(a, "{f}{s}", .{ dim, reasonOf(x, run, code) });
    if (d.torn) { // its picture is there already
        var out: List = .empty;
        try out.append(a, try fmt(a, "   {s}" ++ reset, .{try dotted(x, span(x), &.{ try fmt(a, "{f}✗ {f}{s}", .{ x.k.p.pink, ink, status }), said })}));
        return out;
    }
    const reason = [_][]const u8{
        try entry(x, o.w, "Status", &.{ try fmt(a, "{f}{s}", .{ ink, status }), said }),
        try entry(x, o.w, "Log", &.{try fmt(a, "{f}{s}", .{ dim, sysinfo.pacman_log })}),
    };
    // pacman only writes down what it has begun
    return try broken(x, run, d, o, null, if (d.lead.len > 0) &reason else reason[0..1], try fmt(a, "{f}exit {d}", .{ x.k.p.pink, code }));
}

const testing = std.testing;

test "the kernel always comes first" {
    try testing.expect(rank("linux-zen", false) < rank("systemd", true));
    try testing.expect(rank("systemd", true) < rank("glibc", true));
    try testing.expect(rank("glibc", true) < rank("systemd", false));
    try testing.expect(rank("nvidia-open", false) < rank("foo", true));
    try testing.expect(rank("foo", true) < rank("foo", false));
}

test "a file is a package and its version" {
    for ([_][3][]const u8{
        .{ "linux-7.3.8.arch1-1-x86_64", "linux", "7.3.8.arch1-1" },
        .{ "linux-firmware-nvidia-20261224-3-any", "linux-firmware-nvidia", "20261224-3" },
        .{ "core", "core", "" },
    }) |c| {
        const got = split(c[0]);
        try testing.expectEqualStrings(c[1], got[0]);
        try testing.expectEqualStrings(c[2], got[1]);
    }
}

test "the strip is as wide as it should be and never looks empty too early" {
    var a: std.heap.ArenaAllocator = .init(testing.allocator);
    defer a.deinit();
    for ([_][2]f64{ .{ 0, 0 }, .{ 0.001, 0.5 }, .{ 0.5, 0.2 }, .{ 1, 1 } }) |v| {
        var b: text.Buf = .empty;
        try strip(&b, a.allocator(), 40, v[0], v[1]);
        try testing.expectEqual(40, text.width(b.items));
        try testing.expectEqual(v[0] > 0, std.mem.indexOf(u8, b.items, "━") != null);
    }
}
