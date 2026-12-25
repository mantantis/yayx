// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! `yayx --case [package|topic] [days]` holds crashes (systemd-coredump in the
//! journal) against the update history (pacman.log). Closeness in time is a lead,
//! not a proof: the case says what it knows and since when it has traces at all.
//!
//! The journal forgets after a while, so crashes are remembered in
//! `$XDG_STATE_HOME/yayx/crashes.json`. Rollbacks are only described, never
//! carried out.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const text = @import("text.zig");
const lines = @import("lines.zig");
const sysinfo = @import("sysinfo.zig");
const look = @import("look.zig");
const report = @import("report.zig");
const Look = look.Look;
const View = report.View;
const Error = text.Error;
const Rgb = text.Rgb;
const fmt = text.fmt;
const shade = text.shade;
const lerp = text.lerp;
const flt = text.flt;
const reset = text.reset;
const contains = report.contains;

const List = std.ArrayList([]const u8);
const day = 86400.0;
const lag_max = 14 * day; // an update counts as a trigger for this long
const quiet_after = 7 * day; // without a crash for this long, the case rests
const many_users = 4; // this many dependents: do not roll back on its own
const pacman_cache = "/var/cache/pacman/pkg";
const coredump_id = "MESSAGE_ID=fc2e22bc6ee647b6b90729ab34a250b1";
/// Can hit every program.
const everywhere = [_][]const u8{ "linux", "linux-lts", "linux-zen", "glibc", "systemd" };

const Topic = struct { words: []const []const u8, en: []const u8, de: []const u8, packages: []const []const u8 };

const boot = [_][]const u8{ "linux", "linux-*", "intel-ucode", "amd-ucode", "limine*", "dracut", "mkinitcpio*", "sbctl", "efibootmgr", "grub", "shim*", "systemd-ukify", "booster", "plymouth*" };

/// The first word names the topic in the overview. A trailing `*` stands for any
/// ending, a leading `~` includes the `lib32-` package.
const topics = [_]Topic{
    .{ .words = &.{ "sound", "audio", "ton" }, .en = "Sound", .de = "Sound", .packages = &.{
        "pipewire*", "libpipewire", "wireplumber", "libwireplumber", "alsa-*", "sof-firmware", "easyeffects", "libpulse", "rtkit", "lsp-plugins*", "calf", "linux", "linux-firmware*",
    } },
    .{ .words = &.{ "grafik", "gpu", "bild", "graphics" }, .en = "Graphics", .de = "Grafik", .packages = &.{
        "~mesa*",        "~vulkan-*", "~nvidia*",         "~libva*",       "~intel-media-driver", "~intel-compute-runtime", "~intel-graphics-compiler",
        "~level-zero-*", "~libdrm",   "~libglvnd",        "~xf86-video-*", "~opencl-*",           "~spirv-*",               "~egl-*",
        "~vpl-gpu-rt",   "~libvpl",   "~intel-gpu-tools", "linux",         "linux-firmware*",     "hyprland",               "aquamarine",
    } },
    .{ .words = &.{ "desktop", "hyprland" }, .en = "Desktop", .de = "Desktop", .packages = &.{
        "hypr*", "aquamarine", "quickshell*", "xdg-desktop-portal*", "~wayland*", "wlroots*", "pipewire*", "wireplumber", "libwireplumber", "kitty*", "sddm*", "uwsm", "swww", "matugen*", "xorg-xwayland", "qt6-*", "gtk3", "gtk4", "mesa",
    } },
    .{ .words = &.{ "wlan", "wifi", "netz", "network" }, .en = "Network", .de = "Netz", .packages = &.{
        "networkmanager*", "libnm", "iwd", "wpa_supplicant", "wireguard-tools", "openresolv", "nftables", "iproute2", "systemd", "linux", "linux-firmware*", "wireless-regdb",
    } },
    .{ .words = &.{ "bluetooth", "bt" }, .en = "Bluetooth", .de = "Bluetooth", .packages = &.{
        "bluez*", "blueman", "libldac", "libpipewire", "pipewire*", "linux", "linux-firmware*", "xpadneo*",
    } },
    .{ .words = &.{ "boot", "start" }, .en = "Boot", .de = "Boot", .packages = &(boot ++ .{ "systemd", "cryptsetup", "btrfs-progs", "snap-pac" }) },
    .{ .words = &.{ "strom", "akku", "standby", "power", "battery" }, .en = "Power", .de = "Strom", .packages = &.{
        "power-profiles-daemon", "tlp", "upower", "thermald", "powertop", "hypridle", "systemd", "linux", "linux-firmware*", "intel-ucode",
    } },
    .{ .words = &.{ "eingabe", "touchpad", "tastatur", "maus", "input", "keyboard", "mouse" }, .en = "Input", .de = "Eingabe", .packages = &.{
        "libinput", "libevdev", "xkeyboard-config", "libxkbcommon", "hyprland", "aquamarine", "linux", "fcitx5*",
    } },
};

fn matches(name: []const u8, patterns: []const []const u8) bool {
    for (patterns) |raw| {
        const both = raw[0] == '~';
        const p = if (both) raw[1..] else raw;
        const n = if (both and std.mem.startsWith(u8, name, "lib32-")) name[6..] else name;
        if (if (std.mem.endsWith(u8, p, "*")) std.mem.startsWith(u8, n, p[0 .. p.len - 1]) else std.mem.eql(u8, n, p)) return true;
    }
    return false;
}

// -- update history ----------------------------------------------------------

const What = enum { upgraded, downgraded, reinstalled, installed, removed };

pub const Event = struct {
    t: f64,
    what: What,
    name: []const u8,
    old: []const u8 = "",
    new: []const u8 = "",
    /// Number of the snapshot taken right before.
    snap: []const u8 = "",
};

fn history(a: Allocator, log: []const u8) Error![]const Event {
    var out: std.ArrayList(Event) = .empty;
    var pre = false;
    var next: []const u8 = "";
    var snap: []const u8 = "";
    var it = std.mem.splitScalar(u8, log, '\n');
    while (it.next()) |raw| {
        const line = std.mem.trimEnd(u8, raw, "\r ");
        if (std.mem.indexOf(u8, line, "[ALPM") == null) continue;
        if (event(line)) |e| {
            try out.append(a, e);
            out.items[out.items.len - 1].snap = snap;
        } else if (std.mem.indexOf(u8, line, "] running '") != null) {
            pre = std.mem.indexOf(u8, line, "snap-pac-pre") != null;
        } else if (pre and std.mem.indexOf(u8, line, "==> root: ") != null) {
            next = line[std.mem.lastIndexOfScalar(u8, line, ' ').? + 1 ..];
        } else if (std.mem.endsWith(u8, line, "transaction started")) {
            snap = next;
            next = "";
        }
    }
    return out.items;
}

/// "[2026-12-06T16:50:00+0100] [ALPM] upgraded linux (7.3.6-1 -> 7.3.7-1)"
fn event(line: []const u8) ?Event {
    const mark = "] [ALPM] ";
    const at = std.mem.indexOfScalar(u8, line, ']') orelse return null;
    if (!std.mem.startsWith(u8, line[at..], mark) or line[line.len - 1] != ')') return null;
    var it = std.mem.splitScalar(u8, line[at + mark.len ..], ' ');
    const what = std.meta.stringToEnum(What, it.next().?) orelse return null;
    const name = it.next() orelse return null;
    const rest = it.rest();
    if (rest.len < 2 or rest[0] != '(') return null;
    const v = rest[1 .. rest.len - 1];
    var e: Event = .{ .t = sysinfo.epochOf(line) orelse return null, .what = what, .name = name };
    switch (what) {
        .removed => e.old = v,
        .installed, .reinstalled => e.new = v,
        .upgraded, .downgraded => {
            const arrow = std.mem.indexOf(u8, v, " -> ") orelse return null;
            e.old = v[0..arrow];
            e.new = v[arrow + 4 ..];
        },
    }
    return e;
}

/// Same version, built again. Then the old build is no way back: it rarely fits the libraries it was rebuilt for.
fn rebuilt(e: Event) bool {
    return e.old.len > 0 and e.new.len > 0 and lines.jump(e.old, e.new).size == .rebuild;
}

// -- crashes -----------------------------------------------------------------

pub const Crash = struct { t: f64, exe: []const u8, pkg: []const u8, sig: []const u8 };

pub const Traces = struct {
    /// Complete since then, up to then.
    since: f64 = 0,
    until: f64 = 0,
    crashes: []const Crash = &.{},
};

fn number(v: ?std.json.Value) ?f64 {
    return switch (v orelse return null) {
        .float => |x| x,
        .integer => |x| @floatFromInt(x),
        else => null,
    };
}

fn string(a: Allocator, v: ?std.json.Value) Error!?[]const u8 {
    const x = v orelse return null;
    return if (x == .string) try text.plain(a, x.string) else null;
}

fn parseTraces(a: Allocator, raw: []const u8) Error!Traces {
    const doc = std.json.parseFromSliceLeaky(std.json.Value, a, raw, .{}) catch return .{};
    if (doc != .object) return .{};
    const o = doc.object;
    const list = o.get("crashes") orelse return .{};
    if (list != .array) return .{};
    var out: std.ArrayList(Crash) = .empty;
    for (list.array.items) |v| if (v == .object) try out.append(a, .{
        .t = number(v.object.get("t")) orelse continue,
        .exe = try string(a, v.object.get("exe")) orelse continue,
        .pkg = try string(a, v.object.get("pkg")) orelse continue,
        .sig = try string(a, v.object.get("sig")) orelse continue,
    });
    return .{ .since = number(o.get("since")) orelse return .{}, .until = number(o.get("until")) orelse return .{}, .crashes = out.items };
}

fn sooner(_: void, x: Crash, y: Crash) bool {
    return x.t < y.t;
}

/// Adds what the journal says to what is remembered. `start` is where the journal begins.
fn merge(a: Allocator, old: Traces, journal: []const Crash, start: f64, now: f64) Error!Traces {
    var all: std.ArrayList(Crash) = .empty;
    try all.appendSlice(a, old.crashes);
    for (journal) |c| {
        for (old.crashes) |o| {
            if (@abs(o.t - c.t) < 0.0005 and std.mem.eql(u8, o.exe, c.exe)) break;
        } else try all.append(a, c);
    }
    std.sort.insertion(Crash, all.items, {}, sooner);
    return .{
        // first visit, or the journal was already cut since the last one: a gap
        .since = if (old.until == 0 or start > old.until) start else old.since,
        .until = now,
        .crashes = all.items[all.items.len -| 500..],
    };
}

fn owner(k: Look, exe: []const u8) Error![]const u8 {
    if (std.mem.startsWith(u8, exe, "/")) {
        var it = std.mem.tokenizeAny(u8, try k.ask(&.{ "pacman", "-Qqo", "--", exe }, 5), " \r\n");
        if (it.next()) |name| return name;
    }
    return std.fs.path.basename(exe);
}

fn memoryPath(k: Look) Error![]const u8 {
    return fmt(k.a, "{s}/yayx/crashes.json", .{try k.base("XDG_STATE_HOME", ".local/state")});
}

/// What is remembered, without a look into the journal.
pub fn memory(k: Look) Error!Traces {
    return if (Io.Dir.cwd().readFileAlloc(k.h.io, try memoryPath(k), k.a, .limited(4 << 20))) |raw| parseTraces(k.a, raw) else |_| .{};
}

fn collect(k: Look, now: f64) Error!Traces {
    const a = k.a;
    const path = try memoryPath(k);
    const old = try memory(k);
    // system and user journal are cut separately: the traces are complete from the later beginning on
    var start: ?f64 = null;
    for ([_][]const u8{ "--system", "--user" }) |scope| {
        const first = try k.ask(&.{ "journalctl", "-q", scope, "-o", "short-unix", "--no-pager", "-n", "+1" }, 5);
        const t = std.fmt.parseFloat(f64, first[0 .. std.mem.indexOfScalar(u8, first, ' ') orelse first.len]) catch continue;
        start = @max(start orelse t, t);
    }
    var found: std.ArrayList(Crash) = .empty;
    var it = std.mem.tokenizeScalar(u8, try k.ask(&.{
        "journalctl", "-q", coredump_id, "-o", "json", "--no-pager", "--output-fields=COREDUMP_EXE,COREDUMP_COMM,COREDUMP_SIGNAL_NAME",
    }, 10), '\n');
    while (it.next()) |line| {
        const doc = std.json.parseFromSliceLeaky(std.json.Value, a, line, .{}) catch continue;
        if (doc != .object) continue;
        const o = doc.object;
        const stamp = try string(a, o.get("__REALTIME_TIMESTAMP")) orelse continue;
        const us = std.fmt.parseInt(u63, stamp, 10) catch continue;
        const exe = try string(a, o.get("COREDUMP_EXE")) orelse try string(a, o.get("COREDUMP_COMM")) orelse continue;
        const pkg = for (found.items) |c| {
            if (std.mem.eql(u8, c.exe, exe)) break c.pkg;
        } else for (old.crashes) |c| { // a remembered crash keeps its package, new ones ask again
            if (std.mem.eql(u8, c.exe, exe) and @abs(c.t - flt(us) / 1e6) < 0.001) break c.pkg;
        } else try owner(k, exe);
        try found.append(a, .{ .t = text.halfEven(flt(us) / 1e6, 1000), .exe = exe, .pkg = pkg, .sig = try string(a, o.get("COREDUMP_SIGNAL_NAME")) orelse "?" });
    }
    const out = try merge(a, old, found.items, start orelse now, now);
    k.replace(path, try fmt(a, "{f}\n", .{std.json.fmt(.{ .version = 1, .since = out.since, .until = out.until, .crashes = out.crashes }, .{ .whitespace = .indent_1 })})) catch {};
    return out;
}

/// Takes note of new crashes before the journal forgets them. Silent, whatever happens.
pub fn remember(a: Allocator, h: look.Host) void {
    _ = collect(.{ .a = a, .h = h, .l = .en }, sysinfo.epoch()) catch {};
}

// -- judging -----------------------------------------------------------------

/// `cleared`: it crashed before that update already.
const Grade = enum(i8) { cleared = -1, none = 0, unclear = 1, lead = 2, strong = 3 };

const Check = struct { grade: Grade, after: usize, lag: f64 };

fn check(e: Event, later: ?f64, crashes: []const f64, since: f64) Check {
    var r: Check = .{ .grade = .none, .after = 0, .lag = 0 };
    var before = false;
    for (crashes) |c| {
        if (c < e.t) before = true;
        if (c > e.t and (later == null or c < later.?)) {
            if (r.after == 0) r.lag = c - e.t;
            r.after += 1;
        }
    }
    if (r.after == 0 or r.lag > lag_max) return r;
    const silence = e.t - since; // demonstrably nothing recorded for this long before
    r.grade = if (before)
        .cleared
    else if (silence >= 7 * day and r.after >= 2 and r.lag <= 3 * day)
        (if (rebuilt(e)) .lead else .strong)
    else if (silence >= 2 * day)
        .lead
    else
        .unclear;
    return r;
}

/// `e` is the index of the event.
const Suspect = struct { e: usize, r: Check, own: bool, step: u8 };

fn worse(_: void, x: Suspect, y: Suspect) bool {
    if (x.r.grade != y.r.grade) return @backingInt(x.r.grade) > @backingInt(y.r.grade);
    if (x.own != y.own) return x.own;
    const a = text.halfEven(x.r.lag / 60, 1);
    const b = text.halfEven(y.r.lag / 60, 1);
    return if (a != b) a < b else x.step < y.step;
}

/// All updates of these packages that preceded a crash, the most suspicious first.
fn suspects(a: Allocator, events: []const Event, names: []const []const u8, own: []const u8, crashes: []const f64, since: f64) Error![]const Suspect {
    var out: std.ArrayList(Suspect) = .empty;
    for (events, 0..) |first, i| {
        if (first.what == .removed or !(std.mem.eql(u8, first.name, own) or contains(names, first.name) or contains(&everywhere, first.name))) continue;
        // one package after the other, in order of its first appearance
        for (events[0..i]) |e| {
            if (e.what != .removed and std.mem.eql(u8, e.name, first.name)) break;
        } else {
            var at: ?usize = i;
            while (at) |j| {
                const next = for (events[j + 1 ..], j + 1..) |e, n| {
                    if (e.what != .removed and std.mem.eql(u8, e.name, first.name)) break n;
                } else null;
                const e = events[j];
                const r = check(e, if (next) |n| events[n].t else null, crashes, since);
                if (r.grade != .none) try out.append(a, .{ .e = j, .r = r, .own = std.mem.eql(u8, e.name, own), .step = switch (lines.jump(e.old, e.new).size) {
                    .major, .new => 0,
                    .minor => 1,
                    .patch => 2,
                    .rebuild => 3,
                } });
                at = next;
            }
        }
    }
    std.sort.insertion(Suspect, out.items, {}, worse);
    return out.items;
}

/// Everything of the highest grade: equal suspects are named as such.
fn top(sorted: []const Suspect) []const Suspect {
    if (sorted.len == 0 or @backingInt(sorted[0].r.grade) <= 0) return &.{};
    for (sorted, 0..) |s, i| if (s.r.grade != sorted[0].r.grade) return sorted[0..i];
    return sorted;
}

fn namesOf(a: Allocator, events: []const Event, list: []const Suspect) Error![]const u8 {
    var names: List = .empty;
    for (list) |s| if (!contains(names.items, events[s.e].name)) try names.append(a, events[s.e].name);
    const n = names.items;
    const shown = if (n.len > 1) try fmt(a, "{s}, {s}", .{ n[0], n[1] }) else n[0];
    return if (n.len > 2) fmt(a, "{s} +{d}", .{ shown, n.len - 2 }) else shown;
}

/// Did another update of the same package follow, and no crash since?
fn healed(e: Event, events: []const Event, crashes: []const f64) ?Event {
    var last: ?Event = null;
    for (events) |x| if (x.what != .removed and x.t > e.t and std.mem.eql(u8, x.name, e.name)) {
        last = x;
    };
    if (crashes.len == 0) return null;
    for (crashes) |c| if (c > (last orelse return null).t) return null;
    return last;
}

// -- drawing -----------------------------------------------------------------

fn span(v: View, s: f64) Error![]const u8 {
    if (s < 5400) return fmt(v.a, "{d} min", .{@max(1, text.int(text.halfEven(s / 60, 1)))});
    if (s < 2 * day) return fmt(v.a, "{d} h", .{text.int(text.halfEven(s / 3600, 1))});
    return fmt(v.a, "{d} {s}", .{ text.int(text.halfEven(s / day, 1)), v.t("d", "T") });
}

const months = [12][]const u8{ "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" };

fn when(v: View, now: f64, t: f64, clock: bool) Error![]const u8 {
    const l = sysinfo.localAt(@intCast(text.int(t))) orelse return "?";
    const old = now - t >= 300 * day;
    const date = if (v.l == .de)
        (if (old) try fmt(v.a, "{d:0>2}.{d:0>2}.{d:0>2}", .{ l.day, l.month, l.year % 100 }) else try fmt(v.a, "{d:0>2}.{d:0>2}.", .{ l.day, l.month }))
    else
        (if (old) try fmt(v.a, "{s} {d:0>2} {d}", .{ months[(l.month - 1) % 12], l.day, l.year }) else try fmt(v.a, "{s} {d:0>2}", .{ months[(l.month - 1) % 12], l.day }));
    return if (clock) fmt(v.a, "{s} {d:0>2}:{d:0>2}", .{ date, l.hour, l.minute }) else date;
}

const Cell = struct {
    s: []const u8,
    base: Rgb,
    /// Color of numbers; null leaves them like the rest.
    val: ?Rgb = null,
};
const Line = struct { sym: []const u8, hue: Rgb, cells: [4]Cell };

fn head(v: View) Error![]const u8 {
    return report.heading(v, .CASE);
}

/// A table like the report, with the verdict in its lower edge.
fn table(v: View, title: []const u8, metas_in: []const []const u8, heads: [4][]const u8, rows: []const Line, foot_in: []const u8, foot_hue: Rgb) Error![]const []const u8 {
    const a = v.a;
    const c = v.c;
    var w: [4]usize = undefined;
    for (&w, heads, 0..) |*x, h, i| {
        x.* = h.len;
        for (rows) |r| x.* = @max(x.*, text.width(r.cells[i].s));
    }
    const sum = struct {
        fn of(x: [4]usize) usize {
            return x[0] + x[1] + x[2] + x[3];
        }
    }.of;
    while (sum(w) + 9 > v.width) {
        const widest = std.mem.findMax(usize, &w);
        if (w[widest] <= 8) break;
        w[widest] -= 1;
    }
    var inner = 7 + sum(w);
    var metas = metas_in;
    const name = try head(v);
    var tw: usize = undefined;
    while (true) {
        tw = text.width(name) + 3 + text.width(title);
        for (metas) |m| tw += 3 + text.width(m);
        if (metas.len == 0 or tw + 4 <= inner) break;
        metas = metas[0 .. metas.len - 1];
    }
    // narrow table, long title: stretch the last column as far as the window allows
    const need = @min(@max(tw, text.width(foot_in)) + 4, v.width -| 2);
    if (need > inner) {
        w[3] += need - inner;
        inner = need;
    }
    const shown_title = try text.fit(a, title, text.width(title) -| (tw + 3 -| inner));
    tw -= text.width(title) - text.width(shown_title);
    const run = inner -| (tw + 3);
    const edge = shade(c.accent, 0.62);
    const fade = @max(1, @min(run, 28));
    var first: text.Buf = .empty;
    try first.print(a, "{f}╭─ {s}{f} · {f}{s}", .{ edge, name, c.faint, c.ink, shown_title });
    for (metas) |m| try first.print(a, "{f} · {s}", .{ c.faint, try text.hl(a, m, c.dim, c.val) });
    try first.append(a, ' ');
    for (0..@min(run, fade)) |i| try first.print(a, "{f}─", .{lerp(edge, c.frame, flt(i) / flt(fade))});
    try first.print(a, "{f}{s}╮" ++ reset, .{ c.frame, try report.dashes(a, run -| fade) });

    var out: List = .empty;
    try out.append(a, first.items);
    var second: text.Buf = .empty;
    var third: text.Buf = .empty;
    try second.print(a, "{f}│" ++ reset ++ "   {f}", .{ c.frame, c.faint });
    try third.print(a, "{f}│   ", .{c.frame});
    for (heads, w) |h, x| {
        try second.print(a, "{s} ", .{try text.pad(a, h, x)});
        try third.print(a, "{s} ", .{try report.dashes(a, x)});
    }
    try second.print(a, "{f}│" ++ reset, .{c.frame});
    try third.appendSlice(a, "│" ++ reset);
    try out.append(a, second.items);
    try out.append(a, third.items);
    for (rows) |r| {
        var l: text.Buf = .empty;
        try l.print(a, "{f}│" ++ reset ++ " {f}{s}" ++ reset ++ " ", .{ c.frame, r.hue, r.sym });
        for (r.cells, w) |cell, x| {
            const s = try text.fit(a, cell.s, x);
            if (cell.val) |val| try l.appendSlice(a, try text.hl(a, s, cell.base, val)) else try l.print(a, "{f}{s}", .{ cell.base, s });
            try l.print(a, reset ++ "{s} ", .{try text.spaces(a, x -| text.width(s))});
        }
        try l.print(a, "{f}│" ++ reset, .{c.frame});
        try out.append(a, l.items);
    }
    const foot = try text.fit(a, foot_in, inner -| 4);
    try out.append(a, try fmt(a, "{f}╰─ {s} {f}{s}╯" ++ reset, .{ c.frame, try text.hl(a, foot, foot_hue, c.ink), c.frame, try report.dashes(a, inner -| (text.width(foot) + 3)) }));
    return out.items;
}

const Verdict = struct { sym: []const u8, hue: Rgb, word: []const u8 };

fn verdict(v: View, g: Grade) Verdict {
    return switch (g) {
        .strong => .{ .sym = "!", .hue = v.c.signal, .word = v.t("strong lead", "starkes Indiz") },
        .lead => .{ .sym = "○", .hue = v.c.time, .word = v.t("lead", "Indiz") },
        .unclear => .{ .sym = "·", .hue = v.c.info, .word = v.t("unclear", "unklar") },
        .cleared, .none => .{ .sym = "·", .hue = v.c.faint, .word = "" },
    };
}

fn soft(v: View, hue: Rgb) Rgb {
    return shade(lerp(v.c.ink, hue, 0.58), 0.84);
}

/// Everything a case is based on.
const Facts = struct {
    traces: Traces,
    events: []const Event,
    /// Name → version.
    installed: std.StringHashMapUnmanaged([]const u8),
    now: f64,
    /// Null in tests.
    k: ?Look,

    /// Direct dependencies, without library names.
    fn needs(f: Facts, a: Allocator, pkg: []const u8) Error![]const []const u8 {
        var out: List = .empty;
        const k = f.k orelse return &.{};
        if (!f.installed.contains(pkg)) return &.{};
        var it = std.mem.tokenizeAny(u8, try k.ask(&.{ "pactree", "-l", "-d", "1", pkg }, 5), " \r\n");
        while (it.next()) |x| if (std.mem.indexOf(u8, x, ".so") == null and !std.mem.eql(u8, x, pkg)) try out.append(a, x);
        return out.items;
    }
};

fn timesOf(a: Allocator, crashes: []const Crash, pkg: []const u8) Error![]const f64 {
    var out: std.ArrayList(f64) = .empty;
    for (crashes) |c| if (std.mem.eql(u8, c.pkg, pkg)) try out.append(a, c.t);
    return out.items;
}

const Ranked = struct { rank: u8, last: f64, line: Line };

fn ahead(_: void, x: Ranked, y: Ranked) bool {
    return if (x.rank != y.rank) x.rank < y.rank else x.last > y.last;
}

fn overview(v: View, f: Facts) Error![]const []const u8 {
    const a = v.a;
    const c = v.c;
    var rows: std.ArrayList(Ranked) = .empty;
    for (f.traces.crashes, 0..) |first, i| {
        for (f.traces.crashes[0..i]) |x| {
            if (std.mem.eql(u8, x.pkg, first.pkg)) break;
        } else {
            const pkg = first.pkg;
            const ts = try timesOf(a, f.traces.crashes, pkg);
            const best = top(try suspects(a, f.events, try f.needs(a, pkg), pkg, ts, f.traces.since));
            const grade: Grade = if (best.len > 0) best[0].r.grade else .unclear;
            var is = verdict(v, grade);
            var rank: u8 = switch (grade) {
                .strong => 0,
                .lead => 1,
                else => 2,
            };
            const last = ts[ts.len - 1];
            const removed = !f.installed.contains(pkg) and for (f.events) |e| {
                if (e.what == .removed and std.mem.eql(u8, e.name, pkg)) break true;
            } else false;
            if (removed or f.now - last > quiet_after) {
                rank = 3;
                is = .{ .sym = "✓", .hue = c.ok, .word = if (removed) v.t("package removed", "Paket entfernt") else try fmt(a, "{s} {s}", .{ v.t("quiet for", "ruht seit"), try span(v, f.now - last) }) };
            }
            try rows.append(a, .{ .rank = rank, .last = last, .line = .{ .sym = is.sym, .hue = is.hue, .cells = .{
                .{ .s = pkg, .base = c.ink },
                .{ .s = try fmt(a, "{d}×, {s} {s}", .{ ts.len, v.t("last", "zuletzt"), try when(v, f.now, last, false) }), .base = c.dim, .val = c.val },
                .{ .s = if (best.len > 0) try namesOf(a, f.events, best) else v.t("no update fits", "kein Update passt"), .base = if (best.len == 0 or rank == 3) c.dim else c.val },
                .{ .s = is.word, .base = soft(v, is.hue) },
            } } });
        }
    }
    std.sort.insertion(Ranked, rows.items, {}, ahead);
    const list = try a.alloc(Line, rows.items.len);
    for (rows.items, list) |r, *l| l.* = r.line;
    return table(
        v,
        try fmt(a, "{d} {s}", .{ list.len, if (list.len == 1) v.t("case", "Fall") else v.t("cases", "Fälle") }),
        &.{try fmt(a, "{s} {s}", .{ v.t("traces since", "Spuren seit"), try when(v, f.now, f.traces.since, false) })},
        .{ "PACKAGE", "CRASHES", "LEAD", "VERDICT" },
        list,
        v.t("Single case: yayx --case <package or topic>", "Einzelne Akte: yayx --akte <Paket oder Thema>"),
        c.dim,
    );
}

/// What a single case is about.
const Subject = union(enum) {
    package: []const u8,
    topic: []const []const u8,
    part: []const u8,

    fn covers(s: Subject, name: []const u8) bool {
        return switch (s) {
            .package => |p| std.mem.eql(u8, p, name),
            .topic => |t| matches(name, t),
            .part => |p| std.mem.indexOf(u8, name, p) != null,
        };
    }
};

const Detail = struct { table: []const []const u8, back: ?Event, crashes: []const f64 };
const Dated = struct { t: f64, line: Line };

fn older(_: void, x: Dated, y: Dated) bool {
    return x.t < y.t;
}

/// Timeline of a package or topic over the last `days`.
fn detail(v: View, f: Facts, title: []const u8, subject: Subject, days: u32, rows_shown: usize) Error!Detail {
    const a = v.a;
    const c = v.c;
    const events = f.events;
    const since = f.traces.since;
    const from = f.now - flt(days) * day;
    const own = if (subject == .package) subject.package else "";
    var crashes: std.ArrayList(Crash) = .empty;
    var ts: std.ArrayList(f64) = .empty;
    for (f.traces.crashes) |x| if (subject.covers(x.pkg)) {
        try crashes.append(a, x);
        try ts.append(a, x.t);
    };

    const marks = try a.alloc(?Check, events.len);
    @memset(marks, null);
    const picked = try a.alloc(bool, events.len);
    var order: std.ArrayList(usize) = .empty;
    var all: std.ArrayList(Suspect) = .empty;
    if (own.len > 0) {
        try all.appendSlice(a, try suspects(a, events, try f.needs(a, own), own, ts.items, since));
        const good = for (all.items) |s| {
            if (@backingInt(s.r.grade) >= 2) break true;
        } else false;
        for (all.items) |s| if (!good or s.r.grade != .unclear or s.own) {
            marks[s.e] = s.r;
        };
        var mine: usize = 0;
        for (events) |e| mine += @intFromBool(std.mem.eql(u8, e.name, own));
        for (events, picked, marks) |e, *p, s| {
            const is_own = std.mem.eql(u8, e.name, own);
            p.* = s != null or (is_own and (e.t >= from or mine <= 2));
            if (is_own) mine -= 1;
        }
    } else {
        var names: List = .empty;
        for (events, picked) |e, *p| {
            const in = subject.covers(e.name);
            p.* = in and e.t >= from;
            if (in and !contains(names.items, e.name)) try names.append(a, e.name);
        }
        // the crashes of each program against all updates of the topic
        for (crashes.items, 0..) |x, i| {
            for (crashes.items[0..i]) |y| {
                if (std.mem.eql(u8, x.pkg, y.pkg)) break;
            } else for (try suspects(a, events, names.items, x.pkg, try timesOf(a, crashes.items, x.pkg), since)) |s| {
                if (@backingInt(s.r.grade) < 2 or !subject.covers(events[s.e].name)) continue;
                // several programs may point at one update; the strongest lead counts
                if (marks[s.e]) |m| {
                    if (@backingInt(m.grade) > @backingInt(s.r.grade) or (m.grade == s.r.grade and m.lag <= s.r.lag)) continue;
                }
                marks[s.e] = s.r;
                picked[s.e] = true;
                try all.append(a, s);
            }
        }
        std.sort.insertion(Suspect, all.items, {}, worse);
    }
    for (picked, 0..) |p, i| if (p) try order.append(a, i);

    // split packages (linux-firmware-*, pipewire-*) share a line
    var rows: std.ArrayList(Dated) = .empty;
    const used = try a.alloc(bool, events.len);
    @memset(used, false);
    for (order.items) |i| {
        if (used[i]) continue;
        var best = i;
        var n: usize = 0;
        for (order.items) |j| {
            const x = events[i];
            const y = events[j];
            if (used[j] or (j != i and (std.mem.eql(u8, x.name, own) or std.mem.eql(u8, y.name, own)))) continue;
            if (x.what != y.what or @floor(x.t / 120) != @floor(y.t / 120) or !std.mem.eql(u8, x.old, y.old) or !std.mem.eql(u8, x.new, y.new)) continue;
            used[j] = true;
            n += 1;
            const jg = marks[j] != null;
            const bg = marks[best] != null;
            if (if (jg != bg) jg else y.name.len < events[best].name.len) best = j;
        }
        const e = events[best];
        const grade: Grade = if (marks[best]) |r| r.grade else .none;
        const is = verdict(v, grade);
        const hot = @backingInt(grade) > 0;
        const old_new = e.old.len > 0 and e.new.len > 0;
        try rows.append(a, .{ .t = e.t, .line = .{ .sym = if (e.what == .removed) "×" else "↑", .hue = if (hot) is.hue else c.dim, .cells = .{
            .{ .s = try when(v, f.now, e.t, true), .base = c.dim, .val = c.dim },
            .{ .s = if (n > 1) try fmt(a, "{s} +{d}", .{ e.name, n - 1 }) else e.name, .base = c.ink },
            .{ .s = try versions(v, e), .base = c.dim, .val = if (old_new and lines.jump(e.old, e.new).size == .major) c.signal else c.val },
            .{
                .s = if (hot)
                    try fmt(a, "{s}, {s} {s}", .{ is.word, try span(v, marks[best].?.lag), v.t("before crash", "vor Absturz") })
                else if (grade == .cleared)
                    v.t("cleared: crashed before that", "entlastet: stürzte vorher schon ab")
                else if (rebuilt(e))
                    v.t("rebuild only", "nur Neubau")
                else if (v.l == .en) try fmt(a, "{s} ago", .{try span(v, f.now - e.t)}) else try fmt(a, "vor {s}", .{try span(v, f.now - e.t)}),
                .base = if (hot) soft(v, is.hue) else c.dim,
                .val = if (hot) c.ink else c.dim,
            },
        } } });
    }
    for (crashes.items) |x| {
        const exe = std.fs.path.basename(x.exe);
        try rows.append(a, .{ .t = x.t, .line = .{ .sym = "✗", .hue = c.failure, .cells = .{
            .{ .s = try when(v, f.now, x.t, true), .base = c.val, .val = c.val },
            .{ .s = x.pkg, .base = c.ink },
            .{ .s = try fmt(a, "{s} {s}", .{ v.t("crash", "Absturz"), x.sig }), .base = shade(lerp(c.ink, c.failure, 0.6), 0.9) },
            .{ .s = if (std.mem.eql(u8, exe, x.pkg)) "" else exe, .base = c.dim },
        } } });
    }
    std.sort.insertion(Dated, rows.items, {}, older);
    const cut = rows.items.len -| @max(8, rows_shown -| 12);
    const list = try a.alloc(Line, rows.items.len - cut);
    for (rows.items[cut..], list) |r, *l| l.* = r.line;

    const best = top(all.items);
    var foot: []const u8 = undefined;
    var hue = c.ok;
    if (ts.items.len == 0) {
        foot = try fmt(a, "{s} {s}", .{ v.t("No crash since", "Kein Absturz seit"), try when(v, f.now, since, false) });
    } else if (f.now - ts.items[ts.items.len - 1] > quiet_after) {
        const s = try span(v, f.now - ts.items[ts.items.len - 1]);
        foot = if (v.l == .en) try fmt(a, "Quiet: no crash for {s}", .{s}) else try fmt(a, "Ruht: seit {s} kein Absturz mehr", .{s});
    } else if (best.len > 0) {
        const s = best[0];
        const e = events[s.e];
        hue = verdict(v, s.r.grade).hue;
        const word = switch (s.r.grade) {
            .strong => v.t("Strong lead", "Starkes Indiz"),
            .lead => v.t("Lead", "Indiz"),
            else => v.t("Unclear", "Unklar"),
        };
        foot = try fmt(a, "{s} {s} {s}: {d}{s}, {s}", .{
            word,                                                                                                                                                                                  v.t("against", "gegen"), try namesOf(a, events, best), s.r.after,
            v.t("× afterwards", "× danach"),
            if (e.t > since) try fmt(a, "{s} {s} {s}", .{ v.t("before that", "davor"), try span(v, e.t - since), v.t("quiet", "ruhig") }) else v.t("no traces before that", "davor keine Spuren"),
        });
    } else {
        const n = ts.items.len;
        hue = c.info;
        foot = if (v.l == .en) try fmt(a, "{d} crash{s}, but no update fits", .{ n, if (n == 1) "" else "es" }) else try fmt(a, "{d}× abgestürzt, aber kein Update passt dazu", .{n});
    }
    var metas: List = .empty;
    if (cut > 0) try metas.append(a, try fmt(a, "{d} {s}", .{ cut, v.t("older hidden", "ältere ausgeblendet") }));
    try metas.append(a, try fmt(a, "{s} {s}", .{ v.t("traces since", "Spuren seit"), try when(v, f.now, since, false) }));
    if (own.len == 0) try metas.append(a, if (v.l == .en) try fmt(a, "last {d} days", .{days}) else try fmt(a, "letzte {d} Tage", .{days}));

    // a way back: from the first suspect, or without one from the last real update
    var back: ?Event = if (best.len > 0) events[best[0].e] else null;
    if (best.len == 0 and own.len > 0) for (events) |e| if (e.what == .upgraded and std.mem.eql(u8, e.name, own)) {
        back = e;
    };
    if (back) |e| {
        const have = f.installed.get(e.name);
        if (e.old.len == 0 or have == null or std.mem.eql(u8, have.?, e.old)) back = null;
    }
    return .{ .table = try table(v, title, metas.items, .{ "DATE", "PACKAGE", "EVENT", "LEAD" }, list, foot, hue), .back = back, .crashes = ts.items };
}

fn versions(v: View, e: Event) Error![]const u8 {
    if (e.what == .removed) return fmt(v.a, "{s} {s}", .{ e.old, v.t("removed", "entfernt") });
    if (e.old.len > 0) return fmt(v.a, "{s} → {s}", .{ e.old, e.new });
    return fmt(v.a, "{s} {s}", .{ e.new, if (e.what == .installed) v.t("new", "neu") else v.t("again", "erneut") });
}

/// How to get behind an update, as a suggestion. Commands are never shortened, so that they can be copied.
fn wayBack(v: View, k: Look, e: Event, cured: ?Event, now: f64) Error![]const []const u8 {
    const a = v.a;
    const c = v.c;
    var out: List = .empty;
    if (cured) |x| {
        try out.append(a, try fmt(a, "  {f}{s}" ++ reset ++ " {f}{s}" ++ reset ++ "{f} {s} {f}{s}{f} {s} {f}{s}{f}, {s}" ++ reset, .{
            c.ok,
            v.t("No rollback needed:", "Kein Rückweg nötig:"),
            c.ink,
            e.name,
            c.dim,
            v.t("was updated on", "ist seit"),
            c.val,
            try when(v, now, x.t, false),
            c.dim,
            v.t("to", "schon auf"),
            c.val,
            x.new,
            c.dim,
            v.t("no crash since.", "seitdem kein Absturz mehr."),
        }));
        return out.items;
    }
    const again = rebuilt(e);
    try out.append(a, try fmt(a, "  {f}{s}" ++ reset ++ " {f}{s}" ++ reset ++ "{f} {s} {f}{s}" ++ reset ++ "{f}{s}" ++ reset, .{
        c.ok,
        v.t("Roll back", "Rückweg"),
        c.ink,
        e.name,
        c.dim,
        v.t("to", "auf"),
        c.val,
        e.old,
        c.dim,
        if (again) v.t(": not recommended", ": nicht empfohlen") else "",
    }));
    if (again) {
        try out.append(a, try fmt(a, "    {f}{s}" ++ reset, .{ c.dim, v.t(
            "That was only a rebuild of the same version. The old build usually no longer fits the libraries.",
            "Das war nur ein Neubau derselben Version. Der alte Bau passt meist nicht mehr zu den Bibliotheken.",
        ) }));
    } else {
        var users: usize = 0;
        var it = std.mem.tokenizeScalar(u8, try look.field(a, try k.askAbout(&.{ "pacman", "-Qi" }, &.{e.name}), e.name, "Required By"), ' ');
        while (it.next()) |u| users += @intFromBool(!std.mem.eql(u8, u, "None"));
        if (users >= many_users or matches(e.name, &boot) or lines.isCore(e.name)) {
            try out.append(a, try fmt(a, "    {f}{s}" ++ reset ++ " {f}{s}, {s}" ++ reset, .{
                c.time,
                v.t("Do not roll back on its own:", "Nicht einzeln zurückdrehen:"),
                c.dim,
                if (users >= many_users) try fmt(a, "{d} {s}", .{ users, v.t("packages depend on it", "Pakete hängen daran") }) else v.t("part of the base system", "gehört zur Systembasis"),
                v.t("restoring the whole state is safer.", "sicherer ist der ganze Stand."),
            }));
        } else if (try cached(k, e)) |path| {
            try out.append(a, try fmt(a, "    {f}sudo pacman -U {s}" ++ reset, .{ c.system, try quoted(a, path) }));
            try out.append(a, try fmt(a, "    {f}{s} {f}IgnorePkg = {s}{f} in /etc/pacman.conf" ++ reset, .{
                c.dim,
                v.t("Lasts until the next update. Longer:", "Hält bis zum nächsten Update. Länger:"),
                c.val,
                e.name,
                c.dim,
            }));
        } else if (text.trim(try k.ask(&.{ "pacman", "-Qmq", e.name }, 5)).len > 0) {
            try out.append(a, try fmt(a, "    {f}{s}" ++ reset, .{ c.dim, v.t(
                "AUR package, and the old build is gone. That leaves the snapshot or a rebuild from the old PKGBUILD.",
                "AUR-Paket, und der alte Bau ist nicht mehr da. Bleibt der Schnappschuss oder ein Neubau aus dem alten PKGBUILD.",
            ) }));
        } else {
            const url = try fmt(a, "https://archive.archlinux.org/packages/{s}/{s}/", .{ e.name[0..1], e.name });
            try out.append(a, try fmt(a, "    {f}{s} {f}{s}" ++ reset, .{
                c.dim, v.t("No longer cached, but in the Arch archive:", "Nicht mehr im Cache, aber im Arch-Archiv:"), c.system, try report.link(v, url, url),
            }));
        }
    }
    if (e.snap.len > 0) try out.append(a, try fmt(a, "    {f}{s} {f}#{s}{f} {s}" ++ reset, .{
        c.dim,                                                                                                                                 v.t("Snapshot", "Schnappschuss"), c.val, e.snap, c.dim,
        v.t("was taken right before this update (if snapper still has it)", "entstand direkt vor diesem Update (falls snapper ihn noch hat)"),
    }));
    return out.items;
}

/// The package file of the old version, if it still lies around.
fn cached(k: Look, e: Event) Error!?[]const u8 {
    const prefix = try fmt(k.a, "{s}-{s}-", .{ e.name, e.old });
    for ([_][]const u8{ pacman_cache, try fmt(k.a, "{s}/{s}", .{ try k.buildDir(), e.name }) }) |path| {
        var d = Io.Dir.cwd().openDir(k.h.io, try k.at(path), .{ .iterate = true }) catch continue;
        defer d.close(k.h.io);
        var it = d.iterate();
        var best: ?[]const u8 = null;
        while (it.next(k.h.io) catch null) |f| {
            if (!std.mem.startsWith(u8, f.name, prefix) or std.mem.indexOfPos(u8, f.name, prefix.len, ".pkg.tar.") == null or std.mem.endsWith(u8, f.name, ".sig")) continue;
            if (best == null or std.mem.order(u8, f.name, best.?) == .lt) best = try k.a.dupe(u8, f.name);
        }
        if (best) |name| return try fmt(k.a, "{s}/{s}", .{ path, name });
    }
    return null;
}

/// Safe to paste into a shell.
fn quoted(a: Allocator, s: []const u8) Error![]const u8 {
    for (s) |ch| {
        if (!std.ascii.isAlphanumeric(ch) and std.mem.indexOfScalar(u8, "@%+=:,./-_", ch) == null) break;
    } else return s;
    return fmt(a, "'{s}'", .{try std.mem.replaceOwned(u8, a, s, "'", "'\"'\"'")});
}

// -- entry point -------------------------------------------------------------

pub const Result = struct { lines: []const []const u8, code: u8 = 0 };

pub fn show(view: View, h: look.Host, query_raw: []const u8, days: u32, rows: usize) Error!Result {
    var v = view;
    v.width = @max(48, v.width);
    const a = v.a;
    const c = v.c;
    const k: Look = .{ .a = a, .h = h, .l = v.l };
    const now = sysinfo.epoch();
    var f: Facts = .{ .traces = try collect(k, now), .events = &.{}, .installed = .empty, .now = now, .k = k };
    f.events = try history(a, Io.Dir.cwd().readFileAlloc(h.io, try k.at(sysinfo.pacman_log), a, .limited(256 << 20)) catch "");
    if (f.events.len == 0) return say(v, 1, c.dim, try fmt(a, "{s} {s}", .{ sysinfo.pacman_log, v.t("is unreadable or empty.", "ist nicht lesbar oder leer.") }));
    var it = std.mem.tokenizeScalar(u8, try k.ask(&.{ "pacman", "-Q" }, 5), '\n');
    while (it.next()) |l| if (std.mem.indexOfScalar(u8, l, ' ')) |at| try f.installed.put(a, l[0..at], l[at + 1 ..]);

    var known: text.Buf = .empty;
    for (topics, 0..) |t, i| {
        if (i > 0) try known.appendSlice(a, ", ");
        try known.appendSlice(a, if (v.l == .en) try std.ascii.allocLowerString(a, t.en) else t.words[0]);
    }
    const query = try text.plain(a, text.trim(query_raw));
    const q = try std.ascii.allocLowerString(a, query);
    if (q.len == 0) {
        if (f.traces.crashes.len == 0) return say(v, 0, c.ok, try fmt(a, "{s}{f} {s} {s} · {s}: {s}", .{
            v.t("No cases.", "Keine Fälle."),
            c.dim,
            v.t("No crash since", "Kein Absturz seit"),
            try when(v, now, f.traces.since, false),
            v.t("topics", "Themen"),
            known.items,
        }));
        return .{ .lines = try report.clipped(v, try overview(v, f)) };
    }
    const Known = enum { no, part, yes };
    var hit: Known = if (f.installed.contains(q)) .yes else .no;
    for (f.events) |e| if (hit != .yes and std.mem.indexOf(u8, e.name, q) != null) {
        hit = if (e.name.len == q.len) .yes else .part;
    };
    for (f.traces.crashes) |x| if (hit != .yes and std.mem.indexOf(u8, x.pkg, q) != null) {
        hit = if (x.pkg.len == q.len) .yes else .part;
    };
    const topic = if (f.installed.contains(q)) null else for (topics) |t| {
        if (contains(t.words, q)) break t;
    } else null;
    const d = if (topic) |t|
        try detail(v, f, try fmt(a, "{s} {s}", .{ v.t("Topic", "Thema"), if (v.l == .en) t.en else t.de }), .{ .topic = t.packages }, days, rows)
    else switch (hit) {
        .yes => try detail(v, f, q, .{ .package = q }, days, rows),
        .part => try detail(v, f, try fmt(a, "{s}{s}{s}", .{ v.t("“", "„"), q, v.t("”", "“") }), .{ .part = q }, days, rows),
        .no => return say(v, 1, c.dim, if (v.l == .en)
            try fmt(a, "“{s}” is neither a package nor a topic. Topics: {s}", .{ query, known.items })
        else
            try fmt(a, "„{s}“ ist weder Paket noch Thema. Themen: {s}", .{ query, known.items })),
    };
    var out: List = .empty;
    try out.appendSlice(a, try report.clipped(v, d.table));
    if (d.back) |e| try out.appendSlice(a, try wayBack(v, k, e, healed(e, f.events, d.crashes), now));
    return .{ .lines = out.items };
}

fn say(v: View, code: u8, hue: Rgb, s: []const u8) Error!Result {
    const out = try v.a.alloc([]const u8, 1);
    out[0] = try fmt(v.a, "{s} {f}{s}" ++ reset, .{ try head(v), hue, s });
    return .{ .lines = out, .code = code };
}

// -- tests -------------------------------------------------------------------

const testing = std.testing;
const T0 = 1798000000.0;

fn ev(name: []const u8, old: []const u8, new: []const u8, ago: f64) Event {
    return .{ .t = T0 - ago * day, .what = .upgraded, .name = name, .old = old, .new = new };
}

fn gradeOf(e: Event, ago: []const f64, since: f64, later: ?f64) Grade {
    var ts: [8]f64 = undefined;
    for (ago, 0..) |x, i| ts[i] = T0 - x * day;
    return check(e, if (later) |x| T0 - x * day else null, ts[0..ago.len], T0 - since * day).grade;
}

test "grades" {
    const u = ev("foo", "1.0-1", "1.1-1", 5);
    try testing.expectEqual(Grade.strong, gradeOf(u, &.{ 4.5, 3 }, 30, null));
    try testing.expectEqual(Grade.lead, gradeOf(u, &.{4.5}, 30, null));
    try testing.expectEqual(Grade.lead, gradeOf(u, &.{ 0.9, 0.5 }, 30, null));
    try testing.expectEqual(Grade.unclear, gradeOf(u, &.{ 4.5, 3 }, 6, null));
    try testing.expectEqual(Grade.unclear, gradeOf(u, &.{ 3, 2 }, 4, null));
    try testing.expectEqual(Grade.cleared, gradeOf(u, &.{ 8, 4.5, 3 }, 30, null));
    try testing.expectEqual(Grade.none, gradeOf(u, &.{8}, 30, null));
    try testing.expectEqual(Grade.none, gradeOf(ev("foo", "1-1", "2-1", 40), &.{5}, 90, null));
    try testing.expectEqual(Grade.none, gradeOf(u, &.{2}, 30, 4));
    try testing.expectEqual(Grade.lead, gradeOf(ev("foo", "1.0-1", "1.0-1.1", 5), &.{ 4.5, 3 }, 30, null));
}

test "suspects: own package first, then the larger step, never strangers" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const events = [_]Event{ ev("gsl", "2.8-1", "2.9-1", 5), ev("kiri", "1.1.1-1", "1.1.2-1", 5), ev("other", "1-1", "2-1", 5), ev("foo", "1-1", "2-1", 5) };
    const s = try suspects(a, &events, &.{ "gsl", "kiri" }, "foo", &.{T0 - 4 * day}, T0 - 30 * day);
    try testing.expectEqual(3, s.len);
    try testing.expectEqualStrings("foo, gsl +1", try namesOf(a, &events, top(s)));
    const x = ev("foo", "2-1", "3-1", 2);
    try testing.expect(healed(events[3], &.{ events[3], x }, &.{T0 - 4 * day}) != null);
    try testing.expect(healed(events[3], &.{ events[3], x }, &.{ T0 - 4 * day, T0 - day }) == null);
}

test "history with the snapshot before, not after" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const got = try history(arena.allocator(),
        \\[2026-12-06T16:49:58+0100] [ALPM] running '05-snap-pac-pre.hook'...
        \\[2026-12-06T16:49:58+0100] [ALPM-SCRIPTLET] ==> root: 2378
        \\[2026-12-06T16:49:59+0100] [ALPM] transaction started
        \\[2026-12-06T16:50:00+0100] [ALPM] upgraded linux (7.3.6.arch1-2 -> 7.3.7.arch1-1)
        \\[2026-12-06T16:50:02+0100] [ALPM] running 'zz-snap-pac-post.hook'...
        \\[2026-12-06T16:50:02+0100] [ALPM-SCRIPTLET] ==> root: 2379
        \\broken [ALPM] upgraded
        \\[2026-12-07T10:00:00+0100] [ALPM] transaction started
        \\[2026-12-07T10:00:00+0100] [ALPM] removed foo (1.0-1)
        \\[2026-12-07T10:00:00+0100] [ALPM] installed bar (1:2.0-1)
    );
    try testing.expectEqual(3, got.len);
    try testing.expectEqualStrings("2378", got[0].snap);
    try testing.expectEqualStrings("7.3.6.arch1-2", got[0].old);
    try testing.expectEqualStrings("", got[1].snap);
    try testing.expectEqualStrings("1:2.0-1", got[2].new);
}

test "traces: once each, gaps start over, damage is no crash" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const crash: Crash = .{ .t = T0 - 3 * day, .exe = "/usr/bin/foo", .pkg = "foo", .sig = "SIGSEGV" };
    const one = try merge(a, .{}, &.{crash}, T0 - 10 * day, T0);
    const two = try merge(a, one, &.{crash}, T0 - 10 * day, T0 + 5);
    try testing.expectEqual(1, two.crashes.len);
    try testing.expectEqual(T0 - 10 * day, (try merge(a, two, &.{}, T0 - 0.5 * day, T0 + 9)).since);
    try testing.expectEqual(T0 + day, (try merge(a, two, &.{}, T0 + day, T0 + 2 * day)).since);
    for ([_][]const u8{ "", "{broken", "[]", "{\"crashes\":3}", "{\"crashes\":[1]}" }) |raw| try testing.expectEqual(0, (try parseTraces(a, raw)).crashes.len);
}

test "tables are straight in every width" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var events: std.ArrayList(Event) = .empty;
    try events.appendSlice(a, &.{ ev("gsl", "2.8-1", "2.9-1", 5), ev("foo", "1-1", "2-1", 5) });
    for (0..14) |i| try events.append(a, ev(try fmt(a, "linux-firmware-{d}", .{i}), "20261019-1", "20261124-1", 3));
    var f: Facts = .{ .traces = .{ .since = T0 - 30 * day, .until = T0, .crashes = &.{
        .{ .t = T0 - 4.5 * day, .exe = "/usr/bin/foo", .pkg = "foo", .sig = "SIGSEGV" },
        .{ .t = T0 - 3 * day, .exe = "/usr/bin/foo", .pkg = "foo", .sig = "SIGSEGV" },
    } }, .events = events.items, .installed = .empty, .now = T0, .k = null };
    try f.installed.put(a, "foo", "2-1");
    var w: usize = 48;
    while (w < 160) : (w += 3) {
        const v: View = .{ .a = a, .c = .from(.{}), .l = if (w % 2 == 0) .en else .de, .greek = true, .width = w, .links = false, .today = 0 };
        const whole = try detail(v, f, "a rather long title", .{ .part = "" }, 14, 40);
        for ([_][]const []const u8{ try overview(v, f), (try detail(v, f, "foo", .{ .package = "foo" }, 14, 40)).table, whole.table }) |t| for (t) |l| {
            try testing.expectEqual(text.width(t[0]), text.width(l));
            try testing.expect(text.width(l) <= w);
        };
        if (w > 100) try testing.expect(for (whole.table) |l| {
            if (std.mem.indexOf(u8, l, "linux-firmware-0 +13") != null) break true;
        } else false);
    }
}

test quoted {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectEqualStrings("/a/b-1:2.0-1.zst", try quoted(arena.allocator(), "/a/b-1:2.0-1.zst"));
    try testing.expectEqualStrings("'a b'\"'\"'c'", try quoted(arena.allocator(), "a b'c"));
}

test "an old AUR build is found where yay builds" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    const root = try fmt(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    for ([_][]const u8{ "config/yay", "builds/foo", "cache/yay/foo" }) |d| try tmp.dir.createDirPath(io, d);
    var env: std.process.Environ.Map = .init(a);
    try env.put("HOME", "/home/you");
    try env.put("XDG_CONFIG_HOME", try fmt(a, "{s}/config", .{root}));
    try env.put("XDG_CACHE_HOME", "/cache");
    const k: Look = .{ .a = a, .h = .{ .io = io, .env = &env, .root = root }, .l = .en };
    const e: Event = .{ .t = 0, .what = .upgraded, .name = "foo", .old = "1-1", .new = "2-1" };
    try testing.expect(try cached(k, e) == null);
    try tmp.dir.writeFile(io, .{ .sub_path = "cache/yay/foo/foo-1-1-any.pkg.tar.zst", .data = "" });
    try testing.expectEqualStrings("/cache/yay/foo/foo-1-1-any.pkg.tar.zst", (try cached(k, e)).?);
    try tmp.dir.writeFile(io, .{ .sub_path = "config/yay/config.json", .data = "{\"buildDir\":\"/builds\"}" });
    try tmp.dir.writeFile(io, .{ .sub_path = "builds/foo/foo-1-1-any.pkg.tar.zst", .data = "" });
    try testing.expectEqualStrings("/builds/foo/foo-1-1-any.pkg.tar.zst", (try cached(k, e)).?);
}
