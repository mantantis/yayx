// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! The end-of-run report. yay's side notes (`->` lines) are collected instead of
//! printed and shown at the end as one table: PACKAGE, STATUS, ACTION, AGE. After
//! upgrades and removals the system is looked at as well: unneeded packages,
//! pending .pacnew files, full caches.
//!
//! The memory in `$XDG_STATE_HOME/yayx/report.json` knows the previous state: what
//! is new says so, what is resolved appears once more, struck through, and without
//! any change the table shrinks to one line. The table suggests, it never acts.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const text = @import("text.zig");
const lines = @import("lines.zig");
const sysinfo = @import("sysinfo.zig");
const look = @import("look.zig");
const Look = look.Look;
const Host = look.Host;
const field = look.field;
const fileUrl = look.fileUrl;
const join = look.join;
const theme = @import("theme.zig");
const sprites = @import("sprites.zig");
const Tones = theme.Tones;
const Lang = @import("lang.zig").Lang;
const Error = text.Error;
const Rgb = text.Rgb;
const fmt = text.fmt;
const shade = text.shade;
const lerp = text.lerp;
const reset = text.reset;

const List = std.ArrayList([]const u8);

/// What a run did, as far as the report is concerned.
pub const Kind = enum { query, update, remove };

pub const Sym = enum {
    check,
    clean,
    wait,
    info,
    done,

    fn glyph(s: Sym) []const u8 {
        return switch (s) {
            .check => "!",
            .clean => "↓",
            .wait => "○",
            .info => "·",
            .done => "✓",
        };
    }

    fn parse(s: []const u8) Sym {
        for (std.enums.values(Sym)) |v| if (std.mem.eql(u8, v.glyph(), s)) return v;
        return .info;
    }

    fn label(s: Sym, l: Lang) []const u8 {
        const de = l == .de;
        return switch (s) {
            .check => if (de) "prüfen" else "check",
            .clean => if (de) "aufräumen" else "clean up",
            .wait => if (de) "abwarten" else "wait",
            .info => if (de) "Info" else "info",
            .done => if (de) "erledigt" else "resolved",
        };
    }
};

pub const Row = struct {
    sym: Sym,
    name: []const u8,
    status: []const u8,
    action: []const u8,
    /// "category:name"
    key: []const u8,
    url: []const u8 = "",
    ids: []const []const u8 = &.{},
    bytes: f64 = 0,
    /// First day this was seen, "2026-12-24".
    since: []const u8 = "",
    fresh: bool = false,
};

fn hueOf(c: Tones, s: Sym) Rgb {
    return switch (s) {
        .check => c.signal,
        .clean => c.system,
        .wait => c.time,
        .info => c.info,
        .done => c.ok,
    };
}

pub const View = struct {
    a: Allocator,
    c: Tones,
    l: Lang,
    greek: bool,
    width: usize,
    /// Where lines are cut in a window narrower than the smallest table.
    cols: usize = std.math.maxInt(usize),
    links: bool,
    /// Day number, for the AGE column.
    today: i64,
    /// Kanji instead of Greek names.
    kanji: bool = false,
    /// Lets the owl of the pantheon icons sit at the report.
    owl: ?*theme.Kit = null,

    pub fn word(v: View, w: lines.Word) []const u8 {
        return if (v.kanji) w.kanji() else if (v.greek) w.greek() else "";
    }

    pub fn t(v: View, en: []const u8, de: []const u8) []const u8 {
        return if (v.l == .en) en else de;
    }

    fn head(v: View) Error![]const u8 {
        return heading(v, .REPORT);
    }
};

/// "REPORT ΑΡΓΟΣ"
pub fn heading(v: View, w: lines.Word) Error![]const u8 {
    const name = v.word(w);
    if (name.len == 0) return fmt(v.a, "{f}{s}", .{ v.c.accent, @tagName(w) });
    return fmt(v.a, "{f}{s} {f}{s}", .{ v.c.accent, @tagName(w), shade(v.c.system, 0.85), name });
}

fn owl(k: *theme.Kit, a: Allocator, awake: bool) Error!?[]const []const u8 {
    if (k.icons == .off) return null;
    const sheet = k.sheet orelse return null;
    return try sheet.block(a, .{ .symbol = .{ .large = k.icons != .small, .name = if (awake) sprites.owl_awake else sprites.owl_dozing } });
}

/// The full table, below an owl if there is one: awake when something is new.
fn board(v: View, rows: []const Row, meta: []const u8) Error![]const []const u8 {
    const list = try table(v, rows, meta);
    const k = v.owl orelse return list;
    const a = v.a;
    const c = v.c;
    var new: usize = 0;
    var done: usize = 0;
    var check: usize = 0;
    var dated = false;
    for (rows) |r| {
        new += @intFromBool(r.fresh);
        done += @intFromBool(r.sym == .done);
        check += @intFromBool(r.sym == .check);
        dated = dated or r.fresh or r.sym == .done or r.since.len > 0;
    }
    const open = rows.len - done;
    var said: []const u8 = undefined;
    var rest: []const u8 = undefined;
    if (dated) {
        said = if (new > 0)
            try fmt(a, "{f}{d} {s}", .{ c.signal, new, text.plural(new, v.t("new finding", "neuer Befund"), v.t("new findings", "neue Befunde")) })
        else if (done > 0)
            try fmt(a, "{f}{d} {s}", .{ c.ok, done, Sym.done.label(v.l) })
        else
            try fmt(a, "{f}{s}", .{ c.ok, v.t("nothing new", "nichts Neues") });
        rest = try fmt(a, "{d} {s}", .{ open, v.t("open", "offen") });
        if (done > 0 and new > 0) rest = try fmt(a, "{s} · {d} {s}", .{ rest, done, Sym.done.label(v.l) });
    } else {
        said = try fmt(a, "{f}{d} {s}", .{ c.ink, open, text.plural(open, v.t("note", "Hinweis"), v.t("notes", "Hinweise")) });
        rest = if (check > 0) try fmt(a, "{d} {s}", .{ check, v.t("to check", "prüfen") }) else v.t("nothing urgent", "nichts Dringendes");
    }
    rest = try text.hl(a, rest, c.dim, c.val);
    const e = try owl(k, a, if (dated) new > 0 else check > 0) orelse return list;
    const above: []const []const u8 = if (e.len == 2)
        &.{ try fmt(a, " {s}  {s}" ++ reset, .{ e[0], said }), try fmt(a, " {s}  {s}" ++ reset, .{ e[1], rest }) }
    else
        &.{try fmt(a, " {s} {s}{f} · {s}" ++ reset, .{ e[0], said, c.faint, rest })};
    return std.mem.concat(a, []const u8, &.{ above, list });
}

// -- collecting --------------------------------------------------------------

pub const Newer = struct { name: []const u8, local: []const u8, repo: []const u8, remote: []const u8 };

/// "quickshell: local (0.3.2-1.1) is newer than extra (0.3.2-1)", behind "->" or "warning:".
fn newerLine(raw: []const u8) ?Newer {
    const s = for ([_][]const u8{ "->", "warning:", "warnung:" }) |p| {
        if (text.starts(raw, p)) break text.trim(raw[p.len..]);
    } else return null;
    const colon = std.mem.indexOf(u8, s, ": ") orelse return null;
    var rest = s[colon + 2 ..];
    rest = for ([_][]const u8{ "local (", "lokales (", "lokale version (" }) |p| {
        if (text.starts(rest, p)) break rest[p.len..];
    } else return null;
    const close = std.mem.indexOfScalar(u8, rest, ')') orelse return null;
    const tail = for ([_][]const u8{ ") is newer than ", ") ist neuer als das ", ") ist neuer als " }) |p| {
        if (text.starts(rest[close..], p)) break rest[close + p.len ..];
    } else return null;
    const open = std.mem.indexOf(u8, tail, " (") orelse return null;
    if (tail[tail.len - 1] != ')') return null;
    const out: Newer = .{ .name = s[0..colon], .local = rest[0..close], .repo = tail[0..open], .remote = tail[open + 2 .. tail.len - 1] };
    for ([_][]const u8{ out.name, out.local, out.repo, out.remote }) |x| {
        if (x.len == 0 or std.mem.indexOfAny(u8, x, " ()") != null) return null;
    }
    return out;
}

const Bucket = enum { gone, orphan, flagged };
const listed = [_]struct { []const u8, Bucket }{
    .{ "Pakete nicht im AUR:", .gone },
    .{ "Packages not in AUR:", .gone },
    .{ "Verwaiste (nicht gepflegte) AUR-Pakete:", .orphan },
    .{ "Orphan (unmaintained) AUR Packages:", .orphan },
    .{ "Als nicht aktuell markierte AUR-Pakete:", .flagged },
    .{ "Flagged Out Of Date AUR Packages:", .flagged },
};

pub fn contains(list: []const []const u8, s: []const u8) bool {
    for (list) |x| if (std.mem.eql(u8, x, s)) return true;
    return false;
}

/// "… /etc/x.conf installed as /etc/x.conf.pacnew" → "/etc/x.conf"
fn pacnewPath(s: []const u8) ?[]const u8 {
    for ([_][]const u8{ " wurde als ", " installed as " }) |mark| {
        const at = std.ascii.findIgnoreCase(s, mark) orelse continue;
        const target = s[at + mark.len ..];
        const end = std.mem.indexOfScalar(u8, target, ' ') orelse target.len;
        if (!std.mem.endsWith(u8, target[0..end], ".pacnew")) continue;
        const from = if (std.mem.lastIndexOfScalar(u8, s[0..at], ' ')) |i| i + 1 else 0;
        if (from < at) return s[from..at];
    }
    return null;
}

/// Everything noticed during the run. Strings live in the allocator given to each call.
pub const Notes = struct {
    newer: std.ArrayList(Newer) = .empty,
    names: std.EnumArray(Bucket, List) = .initFill(.empty),
    pacnew: List = .empty,
    /// The collected lines in the original.
    raw: text.Buf = .empty,
    searched: bool = false,
    complete: bool = false,
    failed: bool = false,

    /// Looks at any finished line, also inside a stage.
    pub fn see(n: *Notes, keep: Allocator, line: []const u8) Error!void {
        const path = pacnewPath(line) orelse return;
        if (!contains(n.pacnew.items, path)) try n.pacnew.append(keep, try keep.dupe(u8, path));
    }

    /// Takes one of yay's side notes; false means the line is something else.
    pub fn take(n: *Notes, keep: Allocator, line: []const u8, original: []const []const u8) Error!bool {
        n.watch(line);
        if (newerLine(line)) |x| {
            for (n.newer.items) |y| {
                if (std.mem.eql(u8, x.name, y.name)) break;
            } else try n.newer.append(keep, .{
                .name = try keep.dupe(u8, x.name),
                .local = try keep.dupe(u8, x.local),
                .repo = try keep.dupe(u8, x.repo),
                .remote = try keep.dupe(u8, x.remote),
            });
        } else {
            if (!std.mem.startsWith(u8, line, "->")) return false;
            const body = text.trim(line[2..]);
            const hit = for (listed) |x| {
                if (text.starts(body, x[0])) break x;
            } else return false;
            const list = n.names.getPtr(hit[1]);
            var it = std.mem.tokenizeScalar(u8, body[hit[0].len..], ' ');
            while (it.next()) |name| if (!contains(list.items, name)) try list.append(keep, try keep.dupe(u8, name));
        }
        for (original) |o| try n.raw.appendSlice(keep, o);
        return true;
    }

    /// Only a check that really went through may declare something resolved.
    fn watch(n: *Notes, s: []const u8) void {
        if (text.hasAny(s, &.{ "durchsuche aur nach updates", "searching aur for updates" })) {
            n.searched = true;
        } else if (lines.isError(s) or text.hasAny(s, &.{ "fehler während aur-suche", "error during aur search" })) {
            n.failed = true;
        } else if (n.searched and (lines.isNothing(s) or lines.isRetrieve(s) or lines.isProcessing(s) or lines.tableHead(s) != null)) {
            n.complete = true;
        }
    }

    /// Did this run look at everything of this category?
    fn checked(n: *const Notes, kind: Kind, category: []const u8) bool {
        if (contains(&.{ "pacnew", "waste", "yaycache", "paccache" }, category)) return true;
        if (kind != .update) return false;
        const all = n.complete and !n.failed;
        if (std.mem.eql(u8, category, "newer")) return all or n.newer.items.len > 0;
        const b: Bucket = if (contains(&.{ "gone", "local" }, category)) .gone else std.meta.stringToEnum(Bucket, category) orelse return false;
        return all or n.names.get(b).items.len > 0;
    }
};

// -- looking at the system ---------------------------------------------------

const gib = 1024.0 * 1024 * 1024;
const yay_cache_min = gib;
const pacman_cache_min = 4 * gib; // only without paccache.timer
const pacman_cache = "/var/cache/pacman/pkg";
const aur_url = "https://aur.archlinux.org/packages/";
const repo_url = "https://archlinux.org/packages/?name=";

/// illogical-impulse-microtex-git → microtex-git
fn shortName(name: []const u8) []const u8 {
    var s = name;
    while (s.len > 16 and std.mem.countScalar(u8, s, '-') >= 2) s = s[std.mem.indexOfScalar(u8, s, '-').? + 1 ..];
    return s;
}

/// "rust, spdlog +3"
fn someNames(a: Allocator, names: []const []const u8) Error![]const u8 {
    var out: []const u8 = "";
    for (names, 0..) |n, i| {
        const cand = if (i > 0) try fmt(a, "{s}, {s}", .{ out, n }) else n;
        const rest = names.len - i - 1;
        const more = if (rest > 0) std.fmt.count(" +{d}", .{rest}) else 0;
        if (i > 0 and cand.len + more > 26) return fmt(a, "{s} +{d}", .{ out, rest + 1 });
        out = cand;
    }
    return out;
}

const Group = struct { label: []const u8, members: List };

fn firstPart(s: []const u8) []const u8 {
    return s[0 .. std.mem.indexOfScalar(u8, s, '-') orelse s.len];
}

/// Families of three and more share a line: illogical-impulse-*
fn families(a: Allocator, names: []const []const u8) Error![]const Group {
    var fam: std.ArrayList(Group) = .empty;
    for (names) |n| {
        const g = for (fam.items) |*g| {
            if (std.mem.eql(u8, g.label, firstPart(n))) break g;
        } else blk: {
            try fam.append(a, .{ .label = firstPart(n), .members = .empty });
            break :blk &fam.items[fam.items.len - 1];
        };
        try g.members.append(a, n);
    }
    var out: std.ArrayList(Group) = .empty;
    for (fam.items) |g| {
        const m = g.members.items;
        if (m.len < 3) {
            for (m) |n| {
                var single: List = .empty;
                try single.append(a, n);
                try out.append(a, .{ .label = n, .members = single });
            }
            continue;
        }
        var end: usize = 0; // common beginning, whole parts only, and something must remain
        var from: usize = 0;
        grow: while (std.mem.indexOfScalarPos(u8, m[0], from, '-')) |dash| {
            for (m) |n| if (!std.mem.startsWith(u8, n, m[0][0 .. dash + 1])) break :grow;
            end = dash;
            from = dash + 1;
        }
        // members like "foo" next to "foo-bar" and "foo-baz" share no dash
        try out.append(a, .{ .label = if (end > 0) try fmt(a, "{s}-*", .{m[0][0..end]}) else "-*", .members = g.members });
    }
    return out.items;
}

/// Turns notes into rows; `scan` also looks at the system (about 0.3 s).
fn gather(k: Look, n: *const Notes, scan: bool) Error![]Row {
    const a = k.a;
    var rows: std.ArrayList(Row) = .empty;
    for (n.newer.items) |x| {
        // own build with pkgrel x.y: the next build of the repository takes over
        const ld = std.mem.lastIndexOfScalar(u8, x.local, '-') orelse 0;
        const rd = std.mem.lastIndexOfScalar(u8, x.remote, '-') orelse 0;
        const own = std.mem.eql(u8, x.local[0..ld], x.remote[0..rd]) and std.mem.indexOfScalar(u8, x.local[ld..], '.') != null;
        try rows.append(a, .{
            .sym = if (own) .info else .check,
            .name = x.name,
            .status = try fmt(a, "{s} {s} > {s} {s}", .{ k.t("local", "lokal"), x.local, x.repo, x.remote }),
            .action = if (own) k.t("resolves itself", "erledigt sich") else k.t("maybe yay -Syuu", "ggf. yay -Syuu"),
            .key = try join(a, "newer:", x.name),
            .url = try join(a, if (std.ascii.eqlIgnoreCase(x.repo, "AUR")) aur_url else repo_url, x.name),
        });
    }
    const build = try k.buildDir();
    var local: List = .empty;
    for (n.names.get(.gone).items) |name| {
        // came through yay once → vanished from the AUR
        if (!k.isDir(try fmt(a, "{s}/{s}", .{ build, name }))) {
            try local.append(a, name);
            continue;
        }
        try rows.append(a, .{
            .sym = .check,
            .name = name,
            .status = k.t("gone from the AUR", "aus dem AUR verschwunden"),
            .action = k.t("find replacement", "Ersatz suchen"),
            .key = try join(a, "gone:", name),
            .url = try join(a, aur_url, name),
        });
    }
    for (try families(a, local.items)) |g| {
        const m = g.members.items;
        try rows.append(a, .{
            .sym = .info,
            .name = if (m.len > 1) try fmt(a, "{s} ({d})", .{ g.label, m.len }) else g.label,
            .status = k.t("local packages", "lokale Pakete"),
            .action = "normal",
            .key = try join(a, "local:", g.label),
            .ids = m,
        });
    }
    const orphans = n.names.get(.orphan).items;
    const about = try k.askAbout(&.{ "pacman", "-Qi" }, orphans);
    for (orphans) |name| {
        var users: List = .empty;
        var it = std.mem.tokenizeScalar(u8, try field(a, about, name, "Required By"), ' ');
        while (it.next()) |u| if (!std.mem.eql(u8, u, "None")) try users.append(a, u);
        const m = users.items;
        try rows.append(a, .{
            .sym = .check,
            .name = name,
            .status = k.t("AUR, no maintainer", "AUR, ohne Betreuer"),
            .action = if (m.len == 0)
                k.t("check replacement", "Ersatz prüfen")
            else if (m.len == 1)
                try fmt(a, "{s} {s}", .{ k.t("for", "für"), shortName(m[0]) })
            else
                try fmt(a, "{s} {s} +{d}", .{ k.t("for", "für"), shortName(m[0]), m.len - 1 }),
            .key = try join(a, "orphan:", name),
            .url = try join(a, aur_url, name),
        });
    }
    for (n.names.get(.flagged).items) |name| {
        const vcs = for ([_][]const u8{ "-git", "-svn", "-hg", "-bzr", "-darcs", "-fossil" }) |s| {
            if (std.mem.endsWith(u8, name, s)) break true;
        } else false;
        try rows.append(a, .{
            .sym = if (vcs) .info else .wait,
            .name = name,
            .status = k.t("flagged out of date", "als veraltet markiert"),
            .action = if (vcs) k.t("fine for -git", "bei -git egal") else k.t("wait", "abwarten"),
            .key = try join(a, "flagged:", name),
            .url = try join(a, aur_url, name),
        });
    }
    var seen: List = .empty;
    for (n.pacnew.items) |path| try pending(k, &rows, &seen, path, ".pacnew");
    if (!scan) return rows.items;

    var it = std.mem.tokenizeAny(u8, try k.ask(&.{ "pacdiff", "-o" }, 8), " \r\n");
    while (it.next()) |path| for ([_][]const u8{ ".pacnew", ".pacsave", ".pacorig" }) |suffix|
        if (std.mem.endsWith(u8, path, suffix)) try pending(k, &rows, &seen, try text.plain(a, path[0 .. path.len - suffix.len]), suffix);

    var unneeded: List = .empty;
    it = std.mem.tokenizeAny(u8, try k.ask(&.{ "pacman", "-Qdtq" }, 5), " \r\n");
    while (it.next()) |name| try unneeded.append(a, name);
    if (unneeded.items.len > 0) {
        const info = try k.askAbout(&.{ "pacman", "-Qi" }, unneeded.items);
        var size: f64 = 0;
        for (unneeded.items) |name| size += text.sizeField(try field(a, info, name, "Installed Size"));
        try rows.append(a, .{
            .sym = .clean,
            .name = try someNames(a, unneeded.items),
            .status = try fmt(a, "{s}, {s}", .{ k.t("unneeded", "überflüssig"), try text.humanSize(a, size, k.l) }),
            .action = "yay -Yc",
            .key = "waste",
            .ids = unneeded.items,
            .bytes = size,
        });
    }
    const builds = k.dirSize(build);
    if (builds >= yay_cache_min) {
        const home = k.h.env.get("HOME") orelse "";
        const size = try text.humanSize(a, builds, k.l);
        try rows.append(a, .{
            .sym = .clean,
            .name = if (home.len > 0 and std.mem.startsWith(u8, build, home)) try join(a, "~", build[home.len..]) else build,
            .status = try fmt(a, "{s} {s}", .{ size, k.t("of builds", "Bauten") }),
            .action = "yay -Sca",
            .key = "yaycache",
            .url = try fileUrl(a, build),
            .bytes = builds,
        });
    }
    if (!std.mem.eql(u8, text.trim(try k.ask(&.{ "systemctl", "is-enabled", "paccache.timer" }, 5)), "enabled")) {
        const size = k.dirSize(pacman_cache);
        if (size >= pacman_cache_min) try rows.append(a, .{
            .sym = .clean,
            .name = k.t("pacman cache", "pacman-Cache"),
            .status = try fmt(a, "{s}, {s}", .{ try text.humanSize(a, size, k.l), k.t("no timer", "ohne Timer") }),
            .action = "sudo paccache -rk2",
            .key = "paccache",
            .url = "file://" ++ pacman_cache,
            .bytes = savedBy(try k.ask(&.{ "paccache", "-dk2" }, 20)),
        });
    }
    return rows.items;
}

/// "… (disk space saved: 1.23 GiB)"
fn savedBy(out: []const u8) f64 {
    const mark = "disk space saved: ";
    const at = std.mem.indexOf(u8, out, mark) orelse return 0;
    const rest = out[at + mark.len ..];
    return text.sizeField(rest[0 .. std.mem.indexOfScalar(u8, rest, ')') orelse return 0]);
}

fn pending(k: Look, rows: *std.ArrayList(Row), seen: *List, path: []const u8, suffix: []const u8) Error!void {
    if (contains(seen.items, path)) return;
    try seen.append(k.a, path);
    try rows.append(k.a, .{
        .sym = .check,
        .name = path,
        .status = try fmt(k.a, "{s} {s}", .{ suffix, k.t("pending", "wartet") }),
        .action = "sudo pacdiff",
        .key = try join(k.a, "pacnew:", path),
        .url = try fileUrl(k.a, try join(k.a, path, suffix)),
    });
}

// -- memory ------------------------------------------------------------------

/// The memory holds finished texts. After a change of language they are translated on loading.
const pairs = [_][2][]const u8{
    .{ "local packages", "lokale Pakete" },          .{ "gone from the AUR", "aus dem AUR verschwunden" },
    .{ "AUR, no maintainer", "AUR, ohne Betreuer" }, .{ "flagged out of date", "als veraltet markiert" },
    .{ "resolves itself", "erledigt sich" },         .{ "maybe yay -Syuu", "ggf. yay -Syuu" },
    .{ "find replacement", "Ersatz suchen" },
    .{ "check replacement", "Ersatz prüfen" },
    .{ "fine for -git", "bei -git egal" },           .{ "wait", "abwarten" },
    .{ "resolved", "erledigt" },                     .{ "pacman cache", "pacman-Cache" },
    .{ "local *", "lokal *" },
    .{ "unneeded, *", "überflüssig, *" },
    .{ "* pending", "* wartet" },                    .{ "* of builds", "* Bauten" },
    .{ "*, no timer", "*, ohne Timer" },
    .{ "for *", "für *" },
};

fn translate(a: Allocator, s: []const u8, l: Lang) Error![]const u8 {
    const to = @intFromBool(l == .de);
    for (pairs) |p| {
        const from = p[1 - to];
        const star = std.mem.indexOfScalar(u8, from, '*') orelse {
            if (std.mem.eql(u8, from, s)) return p[to];
            continue;
        };
        const tail = from[star + 1 ..];
        if (s.len <= star + tail.len or !std.mem.startsWith(u8, s, from[0..star]) or !std.mem.endsWith(u8, s, tail)) continue;
        const value = try a.dupe(u8, s[star .. s.len - tail.len]);
        if (text.sizeField(value) > 0 and std.mem.endsWith(u8, value, "iB")) std.mem.replaceScalar(u8, value, if (l == .de) '.' else ',', if (l == .de) ',' else '.');
        const into = p[to];
        const at = std.mem.indexOfScalar(u8, into, '*').?;
        return fmt(a, "{s}{s}{s}", .{ into[0..at], value, into[at + 1 ..] });
    }
    return s;
}

const Memory = struct { stamp: []const u8, rows: []const Row };

/// How a row is written down.
const Saved = struct {
    sym: []const u8,
    name: []const u8,
    status: []const u8,
    action: []const u8,
    key: []const u8,
    url: []const u8,
    ids: []const []const u8,
    bytes: f64,
    since: ?[]const u8,
};

fn statePath(k: Look) Error![]const u8 {
    return fmt(k.a, "{s}/yayx/report.json", .{try k.base("XDG_STATE_HOME", ".local/state")});
}

fn str(a: Allocator, o: std.json.ObjectMap, key: []const u8) Error![]const u8 {
    const v = o.get(key) orelse return "";
    return if (v == .string) text.plain(a, v.string) else "";
}

fn parseMemory(a: Allocator, raw: []const u8, l: Lang) Error!?Memory {
    const doc = std.json.parseFromSliceLeaky(std.json.Value, a, raw, .{}) catch return null;
    if (doc != .object) return null;
    const list = doc.object.get("rows") orelse return null;
    if (list != .array) return null;
    var rows: std.ArrayList(Row) = .empty;
    for (list.array.items) |v| {
        if (v != .object) continue;
        const o = v.object;
        var r: Row = .{
            .sym = .parse(try str(a, o, "sym")),
            .name = try str(a, o, "name"),
            .status = try translate(a, try str(a, o, "status"), l),
            .action = try translate(a, try str(a, o, "action"), l),
            .key = try str(a, o, "key"),
            .url = try str(a, o, "url"),
            .since = try str(a, o, "since"),
        };
        if (r.key.len == 0 or r.name.len == 0) continue;
        if (std.mem.eql(u8, r.key, "paccache")) r.name = try translate(a, r.name, l);
        if (o.get("bytes")) |b| r.bytes = switch (b) {
            .float => |x| x,
            .integer => |x| @floatFromInt(x),
            else => 0,
        };
        if (o.get("ids")) |ids| if (ids == .array) {
            var got: List = .empty;
            for (ids.array.items) |x| if (x == .string) try got.append(a, x.string);
            r.ids = got.items;
        };
        try rows.append(a, r);
    }
    return .{ .stamp = try str(a, doc.object, "stamp"), .rows = rows.items };
}

fn load(k: Look) Error!?Memory {
    const raw = Io.Dir.cwd().readFileAlloc(k.h.io, try statePath(k), k.a, .limited(4 << 20)) catch return null;
    return parseMemory(k.a, raw, k.l);
}

fn formatMemory(a: Allocator, rows: []const Row, stamp: []const u8) Error![]const u8 {
    const out = try a.alloc(Saved, rows.len);
    for (rows, out) |r, *o| o.* = .{
        .sym = r.sym.glyph(),
        .name = r.name,
        .status = r.status,
        .action = r.action,
        .key = r.key,
        .url = r.url,
        .ids = r.ids,
        .bytes = r.bytes,
        .since = if (r.since.len > 0) r.since else null,
    };
    return fmt(a, "{f}\n", .{std.json.fmt(.{ .version = 1, .stamp = stamp, .rows = out }, .{ .whitespace = .indent_1 })});
}

const Compared = struct {
    /// To show: current rows, then what is resolved.
    rows: []Row,
    /// Remembered, but not checked by this run.
    kept: []const Row,
    quiet: bool,
};

fn compare(a: Allocator, now: []Row, before: ?Memory, n: *const Notes, kind: Kind, today: []const u8, l: Lang) Error!Compared {
    var rows: std.ArrayList(Row) = .empty;
    var kept: std.ArrayList(Row) = .empty;
    var quiet = before != null; // on the first run everything is known, nothing is new
    const old = if (before) |m| m.rows else &.{};
    for (now) |*r| {
        const was = for (old) |*o| {
            if (std.mem.eql(u8, o.key, r.key)) break o;
        } else null;
        r.since = if (was != null and was.?.since.len > 0) was.?.since else today;
        r.fresh = before != null and (if (was) |o| for (r.ids) |id| {
            if (!contains(o.ids, id)) break true;
        } else false else true);
        if (r.fresh) quiet = false;
        try rows.append(a, r.*);
    }
    for (old) |o| {
        for (now) |r| {
            if (std.mem.eql(u8, o.key, r.key)) break;
        } else {
            const category = o.key[0 .. std.mem.indexOfScalar(u8, o.key, ':') orelse o.key.len];
            if (!n.checked(kind, category)) {
                try kept.append(a, o);
                continue;
            }
            var r = o;
            r.sym = .done;
            r.action = Sym.done.label(l);
            r.bytes = 0;
            quiet = false;
            try rows.append(a, r);
        }
    }
    return .{ .rows = rows.items, .kept = kept.items, .quiet = quiet };
}

// -- drawing -----------------------------------------------------------------

fn daysSince(v: View, since: []const u8) ?i64 {
    return v.today - (sysinfo.isoDay(since) orelse return null);
}

/// How long yayx has known something: today, 5 d, 3 wk, 4 mo, 1 y.
fn age(v: View, r: Row) Error![]const u8 {
    if (r.fresh) return v.t("new", "neu");
    const d = daysSince(v, r.since) orelse return "";
    if (d <= 0) return v.t("today", "heute");
    if (d < 14) return fmt(v.a, "{d} {s}", .{ d, v.t("d", "T") });
    if (d < 60) return fmt(v.a, "{d} {s}", .{ @divFloor(d, 7), v.t("wk", "Wo") });
    if (d < 365) return fmt(v.a, "{d} {s}", .{ @divFloor(d, 30), v.t("mo", "Mon") });
    return fmt(v.a, "{d} {s}", .{ @divFloor(d, 365), v.t("y", "J") });
}

/// Open points turn amber after two weeks, fully after 60 days. Steps, because a mix would go through gray-green.
fn ageColor(v: View, r: Row) Rgb {
    if (r.fresh) return v.c.signal;
    if (r.sym == .info or r.sym == .done) return v.c.faint;
    const d = daysSince(v, r.since) orelse return v.c.faint;
    return if (d < 14) v.c.dim else shade(v.c.time, if (d < 60) 0.78 else 1.0);
}

/// OSC 8: a click on the name opens its page or file. Takes no cell.
pub fn link(v: View, s: []const u8, url: []const u8) Error![]const u8 {
    if (!v.links or url.len == 0) return s;
    return fmt(v.a, "\x1b]8;;{s}\x1b\\{s}\x1b]8;;\x1b\\", .{ url, s });
}

fn reclaimable(rows: []const Row) f64 {
    var sum: f64 = 0;
    for (rows) |r| if (r.sym == .clean) {
        sum += r.bytes;
    };
    return sum;
}

fn earlier(_: void, x: Row, y: Row) bool {
    if (x.sym != y.sym) return @backingInt(x.sym) < @backingInt(y.sym);
    if (x.fresh != y.fresh) return x.fresh;
    const a = if (x.since.len > 0) x.since else "~";
    const b = if (y.since.len > 0) y.since else "~";
    return std.mem.order(u8, a, b) == .lt;
}

pub fn dashes(a: Allocator, n: usize) Error![]const u8 {
    var out: text.Buf = .empty;
    for (0..n) |_| try out.appendSlice(a, "─");
    return out.items;
}

const headings = [3][]const u8{ "PACKAGE", "STATUS", "ACTION" };

/// The full table. `meta` stands in the title.
fn table(v: View, unsorted: []const Row, meta: []const u8) Error![]const []const u8 {
    const a = v.a;
    const c = v.c;
    const rows = try a.dupe(Row, unsorted);
    std.sort.insertion(Row, rows, {}, earlier);

    var w = [3]usize{ headings[0].len, headings[1].len, headings[2].len };
    var aw: usize = 0; // AGE only appears when there is something to say
    for (rows) |r| {
        for (&w, [_][]const u8{ r.name, r.status, r.action }) |*x, s| x.* = @max(x.*, text.width(s));
        aw = @max(aw, text.width(try age(v, r)));
    }
    if (aw > 0) aw = @max(aw, 3);
    for (&w, [_]usize{ 28, 32, 22 }) |*x, most| x.* = @min(x.*, most);
    const extra = if (aw > 0) aw + 1 else 0;
    const room = v.width -| (8 + extra);
    while (w[0] + w[1] + w[2] > room and @max(w[0], w[1], w[2]) > 8) {
        const widest: usize = if (w[0] >= w[1] and w[0] >= w[2]) 0 else if (w[1] >= w[2]) 1 else 2;
        w[widest] -= 1;
    }
    const inner = 6 + w[0] + w[1] + w[2] + extra;

    // title with an edge of light running out to the right
    const free = reclaimable(rows);
    var metas: [2][]const u8 = .{ meta, if (free > 0) try fmt(a, "{s} {s}", .{ try text.humanSize(a, free, v.l), v.t("reclaimable", "frei machbar") }) else "" };
    var title = try v.head();
    var tw = text.width(title);
    if (metas[1].len > 0 and tw + 3 + text.width(metas[1]) + (if (meta.len > 0) 3 + text.width(meta) else 0) + 4 > inner) metas[1] = "";
    if (meta.len > 0 and tw + 3 + text.width(meta) + 4 > inner) metas[0] = "";
    for (metas, [_]Rgb{ c.val, c.system }) |m, col| if (m.len > 0) {
        title = try fmt(a, "{s}{f} · {s}", .{ title, c.faint, try text.hl(a, m, c.dim, col) });
    };
    tw = text.width(title);
    const edge = shade(c.accent, 0.62);
    const run = inner -| (tw + 3);
    const fade = @max(1, @min(run, 28));
    var top: text.Buf = .empty;
    try top.print(a, "{f}╭─ {s} ", .{ edge, title });
    for (0..@min(run, fade)) |i| try top.print(a, "{f}─", .{lerp(edge, c.frame, text.flt(i) / text.flt(fade))});
    try top.print(a, "{f}{s}╮" ++ reset, .{ c.frame, try dashes(a, run -| fade) });

    var out: List = .empty;
    try out.append(a, top.items);
    try out.append(a, try fmt(a, "{f}│" ++ reset ++ "   {f}{s} {s} {s}{s} {f}│" ++ reset, .{
        c.frame,                                                              c.faint, try text.pad(a, headings[0], w[0]), try text.pad(a, headings[1], w[1]), try text.pad(a, headings[2], w[2]),
        if (aw > 0) try text.pad(a, " AGE", aw + 1) else @as([]const u8, ""), c.frame,
    }));
    try out.append(a, try fmt(a, "{f}│   {s} {s} {s}{s}{s} │" ++ reset, .{
        c.frame, try dashes(a, w[0]), try dashes(a, w[1]), try dashes(a, w[2]), if (aw > 0) " " else "", try dashes(a, aw),
    }));
    for (rows) |r| {
        const hue = hueOf(c, r.sym);
        const name = try text.fit(a, r.name, w[0]);
        const status = try text.fit(a, r.status, w[1]);
        const action = try text.fit(a, r.action, w[2]);
        const gap = [3][]const u8{ try text.spaces(a, w[0] -| text.width(name)), try text.spaces(a, w[1] -| text.width(status)), try text.spaces(a, w[2] -| text.width(action)) };
        var l: text.Buf = .empty;
        try l.print(a, "{f}│" ++ reset ++ " {f}{s}" ++ reset ++ " ", .{ c.frame, hue, r.sym.glyph() });
        if (r.sym == .done) {
            try l.print(a, "{f}\x1b[9m{s}\x1b[29m{s}" ++ reset ++ " {f}\x1b[9m{s}\x1b[29m{s}" ++ reset ++ " {f}{s}", .{
                c.faint, try link(v, name, r.url), gap[0], c.faint, status, gap[1], shade(hue, 0.8), action,
            });
        } else {
            // the count of a family in the color of its category
            const cut = familyCount(name);
            const shown = if (cut < name.len) try fmt(a, "{s}{f}{s}", .{ name[0..cut], shade(hue, 0.85), name[cut..] }) else name;
            try l.print(a, "{f}{s}{s}" ++ reset ++ " {s}{s}" ++ reset ++ " ", .{
                c.ink, try link(v, shown, r.url), gap[0], try text.hl(a, status, shade(lerp(c.ink, hue, 0.58), 0.84), lerp(c.ink, hue, 0.25)), gap[1],
            });
            const preposition = v.t("for ", "für ");
            if (isCommand(action)) {
                try l.print(a, "{f}{s}", .{ c.system, action });
            } else if (std.mem.startsWith(u8, action, preposition)) {
                try l.print(a, "{f}{s}{f}{s}", .{ c.dim, preposition, c.val, action[preposition.len..] });
            } else try l.print(a, "{f}{s}", .{ c.dim, action });
        }
        try l.print(a, "{s}" ++ reset, .{gap[2]});
        if (aw > 0) try l.print(a, " {f}{s}" ++ reset, .{ ageColor(v, r), try text.pad(a, try age(v, r), aw) });
        try l.print(a, " {f}│" ++ reset, .{c.frame});
        try out.append(a, l.items);
    }

    // legend, only for symbols in use
    var legend: text.Buf = .empty;
    for (std.enums.values(Sym)) |s| {
        for (rows) |r| {
            if (r.sym == s) break;
        } else continue;
        if (legend.items.len > 0) try legend.appendSlice(a, "  ");
        try legend.print(a, "{f}{s} {f}{s}", .{ hueOf(c, s), s.glyph(), shade(lerp(c.ink, hueOf(c, s), 0.60), 0.68), s.label(v.l) });
    }
    const used = text.width(legend.items) + 3;
    try out.append(a, if (used <= inner)
        try fmt(a, "{f}╰─ {s} {f}{s}╯" ++ reset, .{ c.frame, legend.items, c.frame, try dashes(a, inner - used) })
    else
        try fmt(a, "{f}╰{s}╯" ++ reset, .{ c.frame, try dashes(a, inner) }));
    return out.items;
}

/// Where " (13)" begins at the end of a name.
fn familyCount(s: []const u8) usize {
    if (!std.mem.endsWith(u8, s, ")")) return s.len;
    const at = std.mem.lastIndexOf(u8, s, " (") orelse return s.len;
    const digits = s[at + 2 .. s.len - 1];
    for (digits) |ch| if (!std.ascii.isDigit(ch)) return s.len;
    return if (digits.len > 0) at else s.len;
}

fn isCommand(s: []const u8) bool {
    return contains(&.{ "sudo", "yay", "pacman", "paccache", "pacdiff" }, s[0 .. std.mem.indexOfScalar(u8, s, ' ') orelse s.len]);
}

/// Nothing new, nothing resolved: one line instead of the table, two beside the large owl.
fn calm(v: View, rows: []const Row) Error![]const []const u8 {
    const a = v.a;
    const c = v.c;
    var check: usize = 0;
    var clean: usize = 0;
    for (rows) |r| {
        if (r.sym == .check) check += 1;
        if (r.sym == .clean) clean += 1;
    }
    const dot = try fmt(a, "{f} · ", .{c.faint});
    const lead = try fmt(a, "{s} {f}─ {f}{s}", .{ try v.head(), c.frame, c.ok, v.t("quiet", "ruhig") });
    var out: text.Buf = .empty;
    try out.appendSlice(a, try text.hl(a, try fmt(a, "{d} {s}", .{ rows.len, if (rows.len == 1) v.t("known note", "bekannter Hinweis") else v.t("known notes", "bekannte Hinweise") }), c.dim, c.val));
    if (check > 0) try out.print(a, "{s}{f}! {s}", .{ dot, c.signal, try text.hl(a, try fmt(a, "{d} {s}", .{ check, v.t("to check", "prüfen") }), c.dim, c.val) });
    if (clean > 0) {
        const free = reclaimable(rows);
        const size = if (free > 0) try fmt(a, " ({s})", .{try text.humanSize(a, free, v.l)}) else "";
        try out.print(a, "{s}{f}↓ {s}", .{ dot, c.system, try text.hl(a, try fmt(a, "{d} {s}{s}", .{ clean, v.t("to clean up", "aufräumen"), size }), c.dim, c.val) });
    }
    try out.print(a, "{s}{f}{s}{f}yayx {s}" ++ reset, .{ dot, c.dim, v.t("table: ", "Tafel: "), c.system, v.t("--report", "--lage") });
    if (v.owl) |k| if (try owl(k, a, false)) |e| return a.dupe([]const u8, if (e.len == 2)
        &.{ try fmt(a, " {s}  {s}" ++ reset, .{ e[0], lead }), try fmt(a, " {s}  {s}", .{ e[1], out.items }) }
    else
        &.{try fmt(a, " {s} {s}{s}{s}", .{ e[0], lead, dot, out.items })});
    return a.dupe([]const u8, &.{try fmt(a, "{f}╶─ {s}{s}{s}", .{ shade(c.accent, 0.62), lead, dot, out.items })});
}

// -- entry points ------------------------------------------------------------

pub const End = struct { host: Host, kind: Kind = .query, always_full: bool = false, extra: []const Row = &.{} };

/// The report after a run, ready to print line by line. Empty when there is nothing to say.
pub fn atEnd(v: View, n: *const Notes, e: End) Error![]const []const u8 {
    const k: Look = .{ .a = v.a, .h = e.host, .l = v.l };
    var rows = try std.mem.concat(v.a, Row, &.{ try gather(k, n, e.kind != .query), e.extra });
    var kept: []const Row = &.{};
    if (e.kind != .query) {
        const now = sysinfo.localTime() orelse return &.{};
        const today = try fmt(v.a, "{d:0>4}-{d:0>2}-{d:0>2}", .{ now.year, now.month, now.day });
        const r = try compare(v.a, rows, try load(k), n, e.kind, today, v.l);
        // a full disk must not cost the report
        k.replace(try statePath(k), try formatMemory(v.a, try std.mem.concat(v.a, Row, &.{ rows, r.kept }), try fmt(v.a, "{s} {d:0>2}:{d:0>2}", .{ today, now.hour, now.minute }))) catch {};
        rows = r.rows;
        kept = r.kept;
        if (rows.len > 0 and r.quiet and !e.always_full) {
            return calm(v, try std.mem.concat(v.a, Row, &.{ rows, kept }));
        }
    }
    return if (rows.len == 0) &.{} else board(v, rows, "");
}

/// "as of 12/23 21:04", empty when the stamp is none.
fn asOf(a: Allocator, l: Lang, s: []const u8) Error![]const u8 {
    if (sysinfo.isoDay(s) == null or s.len != 16) return "";
    if (l == .en) return fmt(a, "as of {s}/{s} {s}", .{ s[5..7], s[8..10], s[11..] });
    return fmt(a, "Stand {s}.{s}. {s}", .{ s[8..10], s[5..7], s[11..] });
}

/// `yayx --report`: the full table from memory, without starting yay.
pub fn fromMemory(v: View, h: Host) Error![]const []const u8 {
    const k: Look = .{ .a = v.a, .h = h, .l = v.l };
    const m = try load(k) orelse return one(v, v.t("No report saved yet. The next upgrade creates one.", "Noch kein Lagebericht gespeichert. Er entsteht beim nächsten Update."));
    const meta = try asOf(v.a, v.l, m.stamp);
    if (m.rows.len > 0) return clipped(v, try board(v, m.rows, meta));
    const open = v.t("No open notes", "Keine offenen Hinweise");
    return one(v, if (meta.len > 0) try fmt(v.a, "{s} ({s}).", .{ open, meta }) else try fmt(v.a, "{s}.", .{open}));
}

/// How the end of a run looks, for the setup: the table, or the single line of a quiet day.
pub fn preview(v: View, rows: []const Row, quiet: bool) Error![]const []const u8 {
    if (!quiet) return board(v, rows, "");
    const known = try v.a.dupe(Row, rows);
    for (known) |*r| r.fresh = false;
    return calm(v, known);
}

pub const Standing = struct { open: usize, check: usize, as_of: []const u8 };

/// What is remembered in short, null before the first report.
pub fn standing(k: Look) Error!?Standing {
    const m = try load(k) orelse return null;
    var out: Standing = .{ .open = 0, .check = 0, .as_of = try asOf(k.a, k.l, m.stamp) };
    for (m.rows) |r| {
        out.open += @intFromBool(r.sym != .done);
        out.check += @intFromBool(r.sym == .check);
    }
    return out;
}

pub fn clipped(v: View, list: []const []const u8) Error![]const []const u8 {
    const out = try v.a.alloc([]const u8, list.len);
    for (list, out) |l, *o| {
        var b: text.Buf = .empty;
        try text.clip(&b, v.a, l, v.cols);
        try b.appendSlice(v.a, reset);
        o.* = b.items;
    }
    return out;
}

fn one(v: View, s: []const u8) Error![]const []const u8 {
    const out = try v.a.alloc([]const u8, 1);
    out[0] = try fmt(v.a, "{s} {f}{s}" ++ reset, .{ try v.head(), v.c.dim, s });
    return out;
}

/// What the demonstration shows instead of looking at the system.
pub fn sample(a: Allocator, l: Lang, today: i64) Error![]const Row {
    const de = l == .de;
    const rows = try a.dupe(Row, &.{
        .{ .sym = .clean, .name = "rust, spdlog, chrpath", .status = if (de) "überflüssig, 439,0 MiB" else "unneeded, 439.0 MiB", .action = "yay -Yc", .key = "waste", .bytes = 439 << 20, .fresh = true },
        .{ .sym = .clean, .name = "~/.cache/yay", .status = if (de) "1,3 GiB Bauten" else "1.3 GiB of builds", .action = "yay -Sca", .key = "yaycache", .bytes = 1.3 * gib },
        .{ .sym = .done, .name = "antigravity-cli", .status = if (de) "als veraltet markiert" else "flagged out of date", .action = Sym.done.label(l), .key = "flagged:antigravity-cli", .url = aur_url ++ "antigravity-cli" },
    });
    for (rows, [_]i64{ 0, 5, 4 }) |*r, back| r.since = try sysinfo.isoDate(a, today - back);
    return rows;
}

// -- tests -------------------------------------------------------------------

const testing = std.testing;

fn testView(a: Allocator, l: Lang, width: usize) View {
    return .{ .a = a, .c = .from(.{}), .l = l, .greek = true, .width = width, .links = true, .today = sysinfo.dayNumber(2026, 12, 24) };
}

test "recognizes yay's side notes in both languages" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var n: Notes = .{};
    for ([_][]const u8{
        "-> quickshell: local (0.3.2-1.1) is newer than extra (0.3.2-1)",
        "Warnung: foo: Lokale Version (2-1) ist neuer als extra (1-1)",
        "warning: bar: local (1:2-1) is newer than core (1-1)",
        "-> Packages not in AUR: a b",
        "-> Pakete nicht im AUR: b c",
        "-> Verwaiste (nicht gepflegte) AUR-Pakete: d",
        "-> Flagged Out Of Date AUR Packages: e  f-git",
    }) |l| try testing.expect(try n.take(a, l, &.{ l, "\n" }));
    for ([_][]const u8{ "-> something else", "warning: linux is up to date -- skipping", "-> x: local () is newer than extra (1)", "" }) |l|
        try testing.expect(!try n.take(a, l, &.{l}));
    try testing.expectEqual(3, n.newer.items.len);
    try testing.expectEqualStrings("1:2-1", n.newer.items[2].local);
    try testing.expectEqual(3, n.names.get(.gone).items.len);
    try testing.expectEqualStrings("f-git", n.names.get(.flagged).items[1]);
    try n.see(a, "Warnung: /etc/a b wurde als /etc/pacman.conf.pacnew installiert");
    try n.see(a, "warning: /etc/pacman.conf installed as /etc/pacman.conf.pacnew");
    try testing.expectEqualStrings("/etc/pacman.conf", n.pacnew.items[1]);
}

test "only a complete check resolves something" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const before: Memory = .{ .stamp = "", .rows = &.{
        .{ .sym = .wait, .name = "x", .status = "s", .action = "a", .key = "flagged:x", .since = "2026-12-01" },
        .{ .sym = .clean, .name = "y", .status = "s", .action = "a", .key = "waste", .ids = &.{"y"}, .since = "2026-12-02" },
    } };
    var n: Notes = .{};
    _ = try n.take(a, ":: Searching AUR for updates...", &.{});
    try testing.expect(!n.checked(.update, "flagged"));
    _ = try n.take(a, "there is nothing to do", &.{});
    try testing.expect(n.checked(.update, "flagged") and !n.checked(.remove, "flagged") and n.checked(.remove, "waste"));

    var now = [_]Row{.{ .sym = .clean, .name = "y", .status = "s", .action = "a", .key = "waste", .ids = &.{"y"} }};
    const done = try compare(a, &now, before, &n, .update, "2026-12-24", .en);
    try testing.expect(!done.quiet and done.rows.len == 2 and done.rows[1].sym == .done);
    try testing.expectEqualStrings("2026-12-02", done.rows[0].since);
    const kept = try compare(a, &now, before, &n, .remove, "2026-12-24", .en);
    try testing.expect(kept.quiet and kept.kept.len == 1);
    now[0].ids = &.{ "y", "z" };
    try testing.expect((try compare(a, &now, before, &n, .remove, "2026-12-24", .en)).rows[0].fresh);
    try testing.expect(!(try compare(a, &now, null, &n, .remove, "2026-12-24", .en)).rows[0].fresh);
    _ = try n.take(a, "error: failed to synchronize all databases", &.{});
    try testing.expect(!n.checked(.update, "flagged"));
}

test "memory survives writing, damage and a change of language" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const rows = [_]Row{
        .{ .sym = .clean, .name = "pacman-Cache", .status = "5,2 GiB, ohne Timer", .action = "sudo paccache -rk2", .key = "paccache", .bytes = 1.5e9, .since = "2026-12-01" },
        .{ .sym = .check, .name = "g", .status = "AUR, ohne Betreuer", .action = "für microtex-git +2", .key = "orphan:g", .ids = &.{ "a", "b" } },
        .{ .sym = .info, .name = "q", .status = "lokal 0.3,2-1.1 > extra 0.3-1", .action = "erledigt sich", .key = "newer:q" },
    };
    const raw = try formatMemory(a, &rows, "2026-12-24 10:00");
    const m = (try parseMemory(a, raw, .en)).?;
    try testing.expectEqualStrings("pacman cache", m.rows[0].name);
    try testing.expectEqualStrings("5.2 GiB, no timer", m.rows[0].status);
    try testing.expectEqual(1.5e9, m.rows[0].bytes);
    try testing.expectEqualStrings("for microtex-git +2", m.rows[1].action);
    try testing.expectEqualStrings("b", m.rows[1].ids[1]);
    try testing.expectEqualStrings("local 0.3,2-1.1 > extra 0.3-1", m.rows[2].status);
    try testing.expectEqualDeep(@as([]const Row, &rows), (try parseMemory(a, raw, .de)).?.rows);
    for ([_][]const u8{ "", "[]", "{}", "{\"rows\":5}", raw[0 .. raw.len / 2] }) |bad| try testing.expect(try parseMemory(a, bad, .en) == null);
    try testing.expectEqual(0, (try parseMemory(a, "{\"rows\":[5,{},{\"key\":7,\"name\":\"x\"}]}", .en)).?.rows.len);
}

test "families, names and sizes" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const f = try families(a, &.{ "ii-x-audio", "solo", "ii-x-kde", "two-a", "ii-x-fonts-themes", "two-b" });
    try testing.expectEqual(4, f.len);
    try testing.expectEqualStrings("ii-x-*", f[0].label);
    try testing.expectEqual(3, f[0].members.items.len);
    try testing.expectEqualStrings("microtex-git", shortName("illogical-impulse-microtex-git"));
    try testing.expectEqualStrings("rust, spdlog, chrpath", try someNames(a, &.{ "rust", "spdlog", "chrpath" }));
    try testing.expectEqualStrings("aaaaaaaaaa, bbbbbbbbbb +2", try someNames(a, &.{ "aaaaaaaaaa", "bbbbbbbbbb", "cccccccccc", "d" }));
    try testing.expectEqual(1.5 * gib, savedBy("==> finished: 3 candidates (disk space saved: 1.50 GiB)\n"));
    try testing.expectEqualStrings("file:///etc/a%20b", try fileUrl(a, "/etc/a b"));
    const info = "Name            : x\nRequired By     : a  b\n                  c\nInstalled Size  : 2.00 MiB\n\nName            : y\nRequired By     : None\n";
    try testing.expectEqualStrings("a  b c", try field(a, info, "x", "Required By"));
    try testing.expectEqualStrings("None", try field(a, info, "y", "Required By"));
}

test "the table is straight in every width" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_]Lang{ .en, .de }) |l| for (40..130) |w| {
        const v = testView(a, l, w);
        const out = try table(v, try sample(a, l, v.today), "as of 12/24 10:00");
        for (out) |line| {
            try testing.expectEqual(text.width(out[0]), text.width(line));
            try testing.expect(text.width(line) <= w);
        }
    };
}
