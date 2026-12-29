// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! The `boss-hp` theme: an upgrade is a fight. The most important package gives the
//! boss its name, and its health is what is left to do: one bar for the downloads,
//! one for the packages, one for the hooks. `arena.zig` has the pictures.

const std = @import("std");
const Allocator = std.mem.Allocator;
const text = @import("text.zig");
const lines = @import("lines.zig");
const theme = @import("theme.zig");
const draw = @import("draw.zig");
const stages = @import("stages.zig");
const reel = @import("reel.zig");
const arena = @import("arena.zig");
const serif = @import("serif.zig");
const smooth = @import("light.zig").smooth;
const Lang = @import("lang.zig").Lang;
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

const gold = theme.boss_gold;
const red = theme.boss_red;
const glow = rgb(255, 226, 170);
const ink = rgb(232, 224, 210);
const dim = rgb(152, 140, 122);
const faint = rgb(92, 82, 70);
pub const look: reel.Look = .{ .hot = gold, .glow = glow, .done = rgb(232, 104, 44), .ink = ink, .dim = dim, .faint = faint, .bar = &charge };

/// What the theme does on top of its picture. The first four are there from the start.
pub const Fx = struct {
    /// A door full of fog before a run.
    gate: bool = true,
    /// The hooks wake its second form.
    phase: bool = true,
    /// The last blow, ash, and large words.
    felled: bool = true,
    /// Larger words, should it go wrong.
    death: bool = true,
    /// Others who help.
    phantoms: bool = false,
    /// What they left written on the floor.
    messages: bool = false,
};

// -- who it is ------------------------------------------------------------------------

pub const Foe = struct {
    /// Name and title, in capitals.
    name: []const u8,
    /// What the large words call it, and its new version.
    word: []const u8,
    version: []const u8,
};

const Title = struct { []const u8, []const u8, []const u8 };
/// By rank. A name that ends in `*` stands for all that begin like it.
const titles = [_]Title{
    .{ "systemd", "DEVOURER OF INIT", "VERSCHLINGER DES INIT" },
    .{ "nvidia*", "THE PROPRIETARY", "DER PROPRIETÄRE" },
    .{ "glibc", "ON WHOM ALL STANDS", "AUF DEM ALLES RUHT" },
    .{ "hyprland", "WEAVER OF TILES", "WEBER DER KACHELN" },
    .{ "mesa", "PAINTER OF TRIANGLES", "MALER DER DREIECKE" },
    .{ "pacman", "THE EVER-HUNGRY", "DER EWIG HUNGRIGE" },
    .{ "yay", "THE ONE WHO CALLS", "DER RUFENDE" },
    .{ "gcc", "THE OPTIMIZED-OUT", "DER WEGOPTIMIERTE" },
    .{ "llvm*", "FATHER OF COMPILERS", "VATER DER COMPILER" },
    .{ "rust", "KEEPER OF LIFETIMES", "HÜTER DER LEBENSZEITEN" },
    .{ "zig", "THE UNRELEASED", "DER UNVOLLENDETE" },
    .{ "python", "THE INDENTED", "DIE EINGERÜCKTE" },
    .{ "qt6-base", "THE MANY-HEADED", "DER VIELKÖPFIGE" },
    .{ "electron*", "BEARER OF CHROMIUM", "TRÄGER DES CHROMIUM" },
    .{ "chromium", "EATER OF MEMORY", "FRESSER DES SPEICHERS" },
    .{ "firefox", "FOX OF CINDER", "FUCHS DER ASCHE" },
    .{ "pipewire", "THE FALLEN SILENT", "DER VERSTUMMTE" },
    .{ "bluez", "THE UNPAIRED", "DER UNGEPAARTE" },
    .{ "cups", "PAPER JAM UNENDING", "STAU OHNE ENDE" },
    .{ "neovim", "WHOM NONE MAY LEAVE", "DEN NIEMAND VERLÄSST" },
    .{ "vim", "WHOM NONE MAY LEAVE", "DEN NIEMAND VERLÄSST" },
    .{ "emacs", "KINGDOM WITHOUT EDITOR", "KÖNIGREICH OHNE EDITOR" },
    .{ "limine", "KEEPER OF THE GATE", "HÜTER DES TORES" },
    .{ "grub", "KEEPER OF THE OLD GATE", "HÜTER DES ALTEN TORES" },
    .{ "kitty", "THE NINE-LIVED", "DIE NEUNLEBIGE" },
};

fn rank(name: []const u8, major: bool) usize {
    if (lines.isKernel(name)) return 0;
    for (titles, 1..) |t, i| {
        const key = std.mem.trimEnd(u8, t[0], "*");
        if (if (key.len < t[0].len) std.mem.startsWith(u8, name, key) else std.mem.eql(u8, name, key)) return if (major) i else i + 100;
    }
    return if (major) 99 else 999;
}

fn titleOf(name: []const u8, v: [2][]const u8, l: Lang) []const u8 {
    const de = l == .de;
    if (v[1].len == 0) return if (de) "DER ENTBEHRLICHE" else "THE UNNEEDED";
    if (v[0].len == 0) return if (de) "DER NEULING" else "THE NEWCOMER";
    if (std.mem.eql(u8, v[0], v[1])) return if (de) "DER WIEDERGÄNGER" else "THE REVENANT";
    const r = rank(name, false);
    if (r == 0) return if (de) "DER UNGEPATCHTE" else "THE UNPATCHED";
    if (r <= 100 + titles.len) return if (de) titles[r - 101][2] else titles[r - 101][1];
    return if (de) "DER VERALTETE" else "THE OUTDATED";
}

/// Chosen once and kept for the whole run.
fn foe(x: Ctx, run: *stages.Run, items: ?*const stages.Forge) Error!Foe {
    if (run.foe) |have| return have;
    var best: ?struct { usize, []const u8, [2][]const u8 } = null;
    var n: usize = 0;
    var it = run.versions.iterator();
    while (it.next()) |e| {
        n += 1;
        const name = e.key_ptr.*;
        const r = rank(name, run.majors.contains(name));
        if (best == null or r < best.?[0] or r == best.?[0] and std.mem.lessThan(u8, name, best.?[1])) best = .{ r, name, e.value_ptr.* };
    }
    if (best == null) if (items) |f| if (f.items.count() > 0) { // the plan was not to be had
        const first = f.items.values()[0];
        best = .{ 999, first.name, .{ "", if (first.kind == .remove) "" else "?" } };
        if (first.kind != .remove) best.?[2][0] = "-";
    };
    const a = run.keep;
    const chosen = best orelse return .{ .name = x.t("THE BACKLOG", "DER RÜCKSTAND"), .word = "BACKLOG", .version = "" };
    if (chosen[0] >= 999 and n > 24) {
        run.foe = .{ .name = x.t("THE BACKLOG, GROWN IN SILENCE", "DER RÜCKSTAND, IM STILLEN GEWACHSEN"), .word = "BACKLOG", .version = "" };
        return run.foe.?;
    }
    const caps = try std.ascii.allocUpperString(a, chosen[1]);
    run.foe = .{
        .name = try fmt(a, "{s}, {s}", .{ caps, titleOf(chosen[1], chosen[2], x.l) }),
        .word = if (chosen[0] == 0) "KERNEL" else if (caps.len <= 12 and serif.knows(caps)) caps else "GREAT ENEMY",
        .version = try a.dupe(u8, @import("matrix.zig").bare(chosen[2][1])),
    };
    return run.foe.?;
}

// -- the bars ---------------------------------------------------------------------------

/// Health: what is left is red, what was just lost still shows.
pub fn health(out: *text.Buf, a: Allocator, cells: usize, left: f64, was: f64) Allocator.Error!void {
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

/// A spear being made, from left to right.
fn charge(x: Ctx, cells: usize, part: f64) Error![]const u8 {
    var b: text.Buf = .empty;
    const at = text.idx(text.halfEven(text.clamp01(part) * flt(cells), 1));
    for (0..cells) |i| {
        if (i < at) {
            const near = @exp(-flt(at - (i + 1)) / @max(3, flt(cells) * 0.25));
            try b.print(x.a, "{f}{s}", .{ if (i + 1 == at and part < 1) glow else lerp(rgb(84, 62, 36), gold, if (part >= 1) 0.35 else near), if (part < 1 and near > 0.6) "━" else "─" });
        } else {
            if (i == at) try b.print(x.a, "{f}", .{rgb(44, 38, 32)});
            try b.appendSlice(x.a, "─");
        }
    }
    try b.appendSlice(x.a, reset);
    return b.items;
}

/// Its name with the bars it has left, and the last damage.
fn plate(x: Ctx, name: []const u8, bars: usize, right: []const u8) Error![]const u8 {
    var b: text.Buf = .empty;
    for (0..3) |i| try b.print(x.a, "{f}{s}", .{ if (i < bars) red else rgb(62, 46, 44), if (i < bars) "◆" else "◇" });
    const room = span(x) -| (5 + @min(16, text.width(right) + 2));
    try b.print(x.a, "  {f}{s}", .{ ink, try text.fit(x.a, name, room) });
    return both(x, b.items, right);
}

fn life(x: Ctx, left: f64, was: f64) Error![]const u8 {
    var b: text.Buf = .empty;
    try b.appendSlice(x.a, "   ");
    try health(&b, x.a, span(x), left, was);
    return b.items;
}

/// Written on the floor by those who were here before.
const messages = [_][2][]const u8{
    .{ "Be wary of .pacnew", "Vorsicht vor .pacnew" },
    .{ "Amazing dependency ahead", "Herrliche Abhängigkeit voraus" },
    .{ "Try --noconfirm, but hole", "Versuche --noconfirm, aber Loch" },
    .{ "Praise the snapshot!", "Preiset den Schnappschuss!" },
    .{ "Hidden path ahead, therefore try wiki", "Verborgener Pfad voraus, versuche also Wiki" },
    .{ "If only I had a changelog …", "Hätte ich doch nur ein Changelog …" },
    .{ "Liar ahead: \"stable\"", "Lügner voraus: „stabil“" },
    .{ "Why is it always DKMS?", "Warum ist es immer DKMS?" },
    .{ "You don't have the right, O you don't have the right. Try sudo", "Du hast nicht das Recht, oh, du hast nicht das Recht. Versuche sudo" },
    .{ "Time for coffee", "Zeit für Kaffee" },
    .{ "Partial upgrade ahead, be wary of regret", "Teil-Update voraus, Vorsicht vor Reue" },
    .{ "Visions of reboot …", "Visionen von Neustart …" },
};

fn message(x: Ctx, t: f64, from: usize) Error![]const u8 {
    const every = 5.0;
    const age = t - @floor(t / every) * every;
    const m = messages[(from + text.idx(@floor(t / every)) * 5) % messages.len]; // 5 and 12 have nothing in common
    const v = text.clamp01(age * 2) * text.clamp01((every - age) * 2);
    return fmt(x.a, "   {f}{s}" ++ reset, .{ lerp(.black, rgb(232, 140, 72), v * (0.80 + 0.12 * @sin(t * 3))), try text.fit(x.a, try fmt(x.a, "« {s} »", .{x.t(m[0], m[1])}), span(x)) });
}

// -- the fight ---------------------------------------------------------------------------------

/// What a stage remembers from one frame to the next.
pub const Fight = struct {
    at: ?f64 = null,
    t: f64 = 0,
    /// Health as it was a moment ago.
    was: f64 = 1,
    /// Downloads that have been thrown, and the latest of them.
    thrown: std.StaticBitSet(4096) = .empty,
    last: [8]struct { slot: usize = 0, at: f64 = -99 } = @splat(.{}),
    n: usize = 0,
    /// Damage in one go, in bytes.
    dealt: f64 = 0,
    dealt_at: f64 = -99,

    fn go(s: *Fight, now: f64, left: f64) void {
        const dt = std.math.clamp(now - (s.at orelse now), 0, 0.25);
        s.at = now;
        s.t += dt;
        s.was = if (left > s.was) left else s.was + (left - s.was) * @min(1, dt * 1.6);
    }

    fn throw(s: *Fight, slot: usize, bytes: f64, now: f64) void {
        if (slot >= 4096 or s.thrown.isSet(slot)) return;
        s.thrown.set(slot);
        s.last[s.n % s.last.len] = .{ .slot = slot, .at = now };
        s.n += 1;
        s.dealt = if (now - s.dealt_at < 1.2) s.dealt + bytes else bytes;
        s.dealt_at = now;
    }
};

pub fn gateFits(x: Ctx) bool {
    return x.cols >= 56 and x.rows >= gate_rows + 4;
}

const gate_rows = 9;

pub fn opening(x: Ctx, t: f64) Error!List {
    const c = try reel.canvas(x, gate_rows, false);
    arena.gate(c, @floatCast(t));
    var out: List = .empty;
    try reel.develop(c, x, &out, false);
    return out;
}

pub fn transfers(s: *stages.Download, x: Ctx, run: *stages.Run, now: f64, final: bool) Error!List {
    const a = x.a;
    const high = reel.pictureRows(x) orelse return @import("classic.zig").transfers(s, x, now, final);
    const v = try s.view(a);
    try s.sample(if (final) now + 1 else now, v);
    if (final) return s.bill(x, now, x.k.tones.ok, x.k.tones.ink);
    const cur = if (s.samples.items.len > 0) s.samples.items[s.samples.items.len - 1] else 0;
    const fight = &s.fight;
    const left = 1 - flt(v.pct) / 100;
    fight.go(now, left);

    var spears: [16]arena.Spear = undefined;
    var n: usize = 0;
    var busy: usize = 0;
    for (v.items, 0..) |d, i| {
        if (d.pct >= 100) {
            fight.throw(i, d.xfer, now);
        } else if (n < 8) {
            spears[n] = .{ .slot = i, .part = @floatCast(flt(d.pct) / 100) };
            n += 1;
            busy += @intFromBool(d.xfer > 0);
        }
    }
    for (fight.last) |h| if (now - h.at < 1.2) {
        spears[n] = .{ .slot = h.slot, .thrown = @floatCast(@max(0, now - h.at)) };
        n += 1;
    };
    const fx = x.k.fx.boss_hp;
    const c = try reel.canvas(x, high, false);
    arena.arena(c, .{ .t = @floatCast(fight.t), .spears = spears[0..n], .phantoms = if (fx.phantoms) std.math.clamp(busy, 1, 3) else 0 });

    var out: List = .empty;
    try reel.develop(c, x, &out, false);
    const who = try foe(x, run, null);
    const since = now - fight.dealt_at;
    const damage = if (since < 2.2 and fight.dealt > 0) try fmt(a, "{f}−{s}", .{ lerp(.black, glow, text.clamp01((2.2 - since) * 1.6)), try x.size(fight.dealt) }) else "";
    try out.append(a, try plate(x, who.name, 3, damage));
    try out.append(a, try life(x, left, fight.was));
    if (!s.got) {
        try out.append(a, try fmt(a, "   {f}{s}" ++ reset, .{ dim, x.t("Looking for a mirror …", "Verbindung zu den Spiegeln wird aufgebaut …") }));
        return out;
    }
    const all = if (v.pct > 0) v.xfer * 100 / flt(v.pct) else 0;
    const got = if (all > 0) try fmt(a, "{s} {s} {s}", .{ try x.size(v.xfer), x.t("of", "von"), try x.size(all) }) else try x.size(v.xfer);
    try out.append(a, try both(x, try fmt(a, "{f}{s}  {f}{s}", .{ dim, got, gold, try x.rate(cur) }), try fmt(a, "{f}{d}/{d} {s} · {s}{s}{s}", .{
        dim, v.done, v.all, text.plural(v.all, x.t("package", "Paket"), x.t("packages", "Pakete")), x.t("", "noch "), v.eta, x.t(" left", ""),
    })));
    const spare = x.rows -| (high + 7);
    const says = fx.messages and spare > 1;
    // unfinished ones first, so that the list never stands still
    var room = @min(6, spare - @intFromBool(says));
    const nw: usize = @min(34, span(x) -| 30);
    for ([_]bool{ false, true }) |ready| for (v.items) |d| {
        if ((d.pct >= 100) != ready or room == 0) continue;
        room -= 1;
        try out.append(a, try fmt(a, "   {f}{s}  {f}{s}  {s} {f}{s}" ++ reset, .{
            if (ready) faint else ink,                          try text.fitPad(a, d.name, nw),
            faint,                                              try text.padLeft(a, try x.size(d.xfer), 10),
            try charge(x, span(x) - nw - 19, flt(d.pct) / 100), if (ready) x.k.tones.ok else dim,
            if (ready) "  ✓" else try fmt(a, "{d:>3}", .{d.pct}),
        }));
    };
    if (says) try out.append(a, try message(x, fight.t, v.all));
    return out;
}

/// Everything has come to rest from here on.
pub const felled_seconds = 4.6;

/// `bow`: seconds since everything was done. Null while something still works.
pub fn forge(s: *stages.Forge, x: Ctx, run: *stages.Run, now: f64, bow: ?f64) Error!List {
    const a = x.a;
    const fx = x.k.fx.boss_hp;
    const high = reel.pictureRows(x) orelse 8;
    const n = @max(1, s.n);
    const hooks: ?*stages.Hooks = if (s.after) |*k| k else null;
    const fight = &s.fight;

    // the latest packages are the latest strikes
    var cuts: [5]arena.Cut = undefined;
    var on: usize = 0;
    var done: usize = 0;
    var counts: std.EnumArray(lines.Kind, usize) = .initFill(0);
    for (s.items.keys(), s.items.values()) |nr, it| {
        const t1 = it.t1 orelse continue;
        done += 1;
        counts.getPtr(it.kind).* += 1;
        const since: f32 = @floatCast(std.math.clamp(now - t1, 0, 99));
        if (since > 0.9 or bow != null) continue;
        if (on == cuts.len) { // a flurry: the oldest makes room
            std.mem.copyForwards(arena.Cut, cuts[0 .. cuts.len - 1], cuts[1..]);
            on -= 1;
        }
        cuts[on] = .{ .nr = nr, .since = since, .major = it.kind != .remove and run.majors.contains(it.name) };
        on += 1;
    }
    const cur = s.items.get(s.cur);
    const part: f64 = if (cur) |it| (if (it.t1 != null) 0 else flt(it.pct) / 100) else 0;
    const share = @min(1.0, (flt(done) + part) / flt(n));
    const torn = bow != null and done < n;
    // a new bar fills up before it can be emptied
    var left = @min(1 - share, fight.t / 0.5);
    if (hooks) |k| left = @min(@max(0.02, 1 - k.part(now)), (now - k.t0) / 0.7);
    fight.go(now, left);

    const t: f32 = @floatCast(fight.t);
    const rage: f32 = if (hooks != null and fx.phase and !torn) @floatCast(text.clamp01((now - hooks.?.t0) / 1.3)) else 0;
    var marks: []arena.Rune = &.{};
    if (hooks) |k| {
        const list = k.hooks.items;
        marks = try a.alloc(arena.Rune, @min(48, @max(1, k.n, list.len)));
        for (marks, 0..) |*to, i| to.* = if (i >= list.len) .waiting else if (list[i].failed) .failed else if (list[i].t1 == null) .busy else .done;
    }
    const wins = bow != null and !torn;
    const c = try reel.canvas(x, high, wins);
    const who = try foe(x, run, s);
    if (wins) {
        // without the finale only what it leaves behind
        const b: f32 = if (fx.felled) @floatCast(@min(99, bow.?)) else 99;
        arena.arena(c, .{
            .t = t,
            .rage = rage * (1 - smooth(1.2, 2.8, b)),
            .runes = marks,
            .phantoms = if (fx.phantoms) 3 else 0,
            .last = b,
            .ash = smooth(0.3, 2.4, b),
            .dawn = smooth(1.7, 4.4, b),
        });
        if (fx.felled) arena.banner(c, try fmt(a, "{s} FELLED", .{who.word}), who.version, false, smooth(2.1, 3.1, b));
    } else arena.arena(c, .{
        .t = t,
        .rage = rage,
        .cuts = cuts[0..on],
        .runes = marks,
        .phantoms = if (fx.phantoms and !torn) 3 else 0,
        .hero = !torn,
        .stays = true,
    });
    var out: List = .empty;
    try reel.develop(c, x, &out, bow != null and bow.? > 100);
    if (bow != null) {
        const what = if (torn) "" else (try @import("matrix.zig").headline(s, x, run))[1];
        try out.append(a, try reel.verdict(s, x, .{ .look = look, .done = done, .n = n, .torn = torn, .counts = &counts, .now = now, .what = what }));
        return out;
    }

    const word = text.plural(n, x.t("package", "Paket"), x.t("packages", "Pakete"));
    if (s.n == 0 and hooks == null) return out;
    const spare = x.rows -| (high + 7);
    const says = fx.messages and spare > 2;
    const room = std.math.clamp(spare - @intFromBool(says), 1, 5);
    if (hooks) |k| {
        const all = k.hooks.items;
        var over: usize = 0;
        for (all) |h| over += @intFromBool(h.t1 != null);
        try out.append(a, try plate(x, who.name, 1, if (all.len == 0) "" else try fmt(a, "{f}{d}/{d} Hooks", .{ dim, over, @max(k.n, all.len) })));
        try out.append(a, try life(x, left, fight.was));
        for (0..room) |i| try out.append(a, if (i < all.len) try reel.hookLine(x, look, &all[all.len - 1 - i], now, i) else "");
    } else {
        try out.append(a, try plate(x, who.name, 2, try fmt(a, "{f}{d}/{d} {s}", .{ dim, @max(1, s.cur), n, word })));
        try out.append(a, try life(x, left, fight.was));
        const all = s.items.values();
        for (0..room) |i| try out.append(a, if (i < all.len) try reel.packageLine(x, look, run, all[all.len - 1 - i], i) else "");
    }
    if (says) try out.append(a, try message(x, fight.t, n));
    return out;
}

// -- and if it goes wrong ------------------------------------------------------------------------

const grave_rows = 7;

/// Null when there is no room for so large a word.
pub fn died(x: Ctx, why: []const u8) Error!?List {
    if (span(x) < 40 or x.rows < grave_rows + 5) return null;
    const c = try reel.canvas(x, grave_rows, true);
    arena.banner(c, "YOU DIED", "", true, 1);
    var out: List = .empty;
    try reel.develop(c, x, &out, true);
    const said = try text.fit(x.a, why, span(x));
    try out.append(x.a, try fmt(x.a, "   {s}{f}{s}" ++ reset, .{ try text.spaces(x.a, (span(x) - text.width(said)) / 2), dim, said }));
    try out.append(x.a, "");
    return out;
}

const testing = std.testing;

test "the kernel is always the boss" {
    try testing.expect(rank("linux-zen", false) < rank("systemd", true));
    try testing.expect(rank("systemd", true) < rank("foo", true));
    try testing.expect(rank("foo", true) < rank("systemd", false));
    try testing.expect(rank("kitty", false) < rank("foo", false));
    try testing.expect(rank("nvidia-open", false) < rank("foo", false));
    try testing.expectEqualStrings("THE UNPATCHED", titleOf("linux", .{ "1", "2" }, .en));
    try testing.expectEqualStrings("DIE NEUNLEBIGE", titleOf("kitty", .{ "1", "2" }, .de));
    try testing.expectEqualStrings("DER WIEDERGÄNGER", titleOf("kitty", .{ "2", "2" }, .de));
    try testing.expectEqualStrings("THE NEWCOMER", titleOf("linux", .{ "", "2" }, .en));
    try testing.expectEqualStrings("THE UNNEEDED", titleOf("foo", .{ "1", "" }, .en));
    try testing.expectEqualStrings("THE OUTDATED", titleOf("foo", .{ "1", "2" }, .en));
}

test "health is as wide as it should be and never looks empty too early" {
    var a: std.heap.ArenaAllocator = .init(testing.allocator);
    defer a.deinit();
    for ([_][2]f64{ .{ 0, 0 }, .{ 0.001, 0.5 }, .{ 0.5, 0.2 }, .{ 1, 1 } }) |v| {
        var b: text.Buf = .empty;
        try health(&b, a.allocator(), 40, v[0], v[1]);
        try testing.expectEqual(40, text.width(b.items));
        try testing.expectEqual(v[0] > 0, std.mem.indexOf(u8, b.items, "━") != null);
    }
}
