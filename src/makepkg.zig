// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! Building an AUR package as one living block instead of forty lines. Only what
//! makepkg itself is known to say disappears into it. What a compiler prints goes
//! through above the block, warnings stay in it, and when something fails before the
//! compiler had its say, everything that was swallowed comes back ahead of the error.

const std = @import("std");
const text = @import("text.zig");
const lines = @import("lines.zig");
const draw = @import("draw.zig");
const bars = @import("bars.zig");
const classic = @import("classic.zig");
const theme = @import("theme.zig");
const stages = @import("stages.zig");
const Ctx = draw.Ctx;
const List = draw.List;
const Error = text.Error;
const Run = stages.Run;
const Rgb = text.Rgb;
const reset = text.reset;
const bold = "\x1b[1m";
const fmt = text.fmt;

/// The same block in every theme: its colors, its bar, and as far in as the words of its phases.
const Style = struct {
    hot: Rgb,
    /// Whatever is going on right now.
    glow: Rgb,
    /// Where the name of a step stands, and where what is said about it.
    lead: usize,
    column: usize,

    fn of(x: Ctx) Style {
        const hot = x.k.tones.accent;
        const column = classic.column(x.k.theme) orelse @as(usize, if (x.k.theme == .mohawk_ii) 12 else 11);
        return .{
            .hot = hot,
            .glow = switch (x.k.theme) {
                .crt84 => theme.crt_glow,
                .railgun => theme.rail_glow,
                .nachleuchten => theme.night_glow,
                .thermoptik => theme.haze_pale,
                else => text.lerp(hot, .white, 0.5),
            },
            .lead = if (x.k.theme == .mohawk_ii) 3 else column - 8,
            .column = column,
        };
    }
};

/// The package in the works, for a build that goes on after a question.
pub const Job = struct { name: []const u8, version: []const u8, t0: f64 };

pub const Make = struct {
    const Load = struct { name: []const u8, pct: ?usize = null, size: f64 = 0, rate: f64 = 0, done: bool = false };
    /// More files than this share one line.
    const few = 3;
    const log_max = 4096;

    job: Job,
    /// When the whole run did.
    began: f64 = 0,
    /// What is going on right now. Between two steps nothing is, and an unknown line ends the block.
    at: enum { idle, load, check, unpack, run, pack } = .idle,
    loads: std.ArrayList(Load) = .empty,
    /// Every source makepkg has looked at, true once a checksum of it was right.
    checked: std.StringArrayHashMapUnmanaged(bool) = .empty,
    sums: List = .empty,
    unsigned: bool = false,
    unpacked: List = .empty,
    ran: List = .empty,
    since: f64 = 0,
    files: List = .empty,
    warned: List = .empty,
    built: ?f64 = null,
    failed: bool = false,
    /// A file is not the one the PKGBUILD means.
    wrong: bool = false,
    /// The head is already printed, because something had to go below it.
    headed: bool = false,
    /// `mohawk-ii` leaves a line free in front of a phase.
    air: bool = true,
    /// What was swallowed, in the original.
    log: List = .empty,
    /// A line in pieces, and one a CR has left standing.
    part: text.Buf = .empty,
    over: text.Buf = .empty,
    /// The state a program keeps overwriting.
    glance: text.Buf = .empty,

    pub fn begin(run: *Run, name: []const u8, now: f64) Error!Make {
        const k = run.keep;
        const whole = try k.dupe(u8, name[0 .. std.mem.indexOf(u8, name, " (") orelse name.len]);
        const sp = std.mem.indexOfScalar(u8, whole, ' ') orelse whole.len;
        run.job = .{ .name = whole[0..sp], .version = text.trim(whole[sp..]), .t0 = now };
        return .{ .job = run.job.?, .began = run.t0 };
    }

    /// Goes on where a question or an unknown line has interrupted.
    pub fn again(job: Job) Make {
        return .{ .job = job, .headed = true };
    }

    // -- what comes in ----------------------------------------------------------

    pub fn feed(s: *Make, x: Ctx, run: *Run, seg: stages.Seg, now: f64) Error!stages.Take {
        const k = run.keep;
        if (try @import("night.zig").filmOf(x, run)) |m| if (!m.doing(.build, s.job.name)) try m.begin(k, .{ .kind = .build, .name = s.job.name, .from = now });
        if (!seg.eol()) {
            if (std.mem.endsWith(u8, seg.delim, "K")) { // GCC erases to the end of the line after every color
                try s.part.appendSlice(k, seg.raw);
                try s.part.appendSlice(k, seg.delim);
                return .yes;
            }
            if (seg.raw.len == 0 and s.part.items.len == 0) return .yes; // one CR more changes nothing
            s.over.clearRetainingCapacity();
            try s.over.appendSlice(k, s.part.items);
            try s.over.appendSlice(k, seg.raw);
            s.part.clearRetainingCapacity();
            try s.look(x, run, try text.plain(x.a, s.over.items));
            return .yes;
        }
        const left = seg.raw.len == 0 and s.part.items.len == 0; // only the end of a line that stands there already
        const raw = try fmt(x.a, "{s}{s}", .{ if (left) s.over.items else s.part.items, seg.raw });
        s.part.clearRetainingCapacity();
        s.over.clearRetainingCapacity();
        return s.line(x, run, raw, try text.plain(x.a, raw), now);
    }

    /// An unfinished line: progress, or what a compiler is at.
    pub fn look(s: *Make, x: Ctx, run: *Run, plain: []const u8) Error!void {
        const t = text.trim(plain);
        if (t.len == 0) return;
        if (s.at == .load) if (lines.fetch(t)) |f| return s.progress(f);
        s.glance.clearRetainingCapacity();
        try s.glance.appendSlice(run.keep, try text.fit(x.a, t, 200));
    }

    fn progress(s: *Make, f: lines.Fetch) void {
        if (s.loads.items.len == 0) return;
        const l = &s.loads.items[s.loads.items.len - 1];
        l.pct = f.pct orelse l.pct;
        if (f.size > 0) l.size = f.size;
        if (f.rate > 0) l.rate = f.rate;
    }

    fn line(s: *Make, x: Ctx, run: *Run, raw: []const u8, plain: []const u8, now: f64) Error!stages.Take {
        const k = run.keep;
        const t = text.trim(plain);
        if (std.mem.startsWith(u8, t, "::")) return .no;
        if (std.mem.startsWith(u8, t, "==>") and lines.isError(text.trim(t[3..]))) {
            try s.confess(x, run);
            return .no;
        }
        if (lines.step(t)) |st| if (st.what != .found or s.at == .load) {
            if (st.what == .making) try s.next(x, run, st.name, now);
            try s.swallow(run, raw);
            try s.step(x, run, st, now);
            return .yes;
        };
        if (std.mem.startsWith(u8, t, "==>") and lines.isWarning(text.trim(t[3..]))) {
            try s.swallow(run, raw);
            try s.warned.append(k, try k.dupe(u8, text.trim(t[3..])));
            return .yes;
        }
        switch (s.at) {
            .idle => return .no,
            .load => if (lines.fetch(t)) |f| {
                s.progress(f);
                try s.swallow(run, raw);
                return .yes;
            } else if (lines.fetchTalk(t)) {
                if (lines.fetched(t)) |rate| if (s.loads.items.len > 0) {
                    s.loads.items[s.loads.items.len - 1].rate = rate;
                };
                try s.swallow(run, raw);
                return .yes;
            },
            .check => {
                const v = lines.verdict(plain) orelse return .no;
                if (v.is == .failed) s.wrong = true; // the error that follows brings the line back
                const e = s.checked.getEntry(v.name) orelse new: {
                    try s.checked.put(k, try k.dupe(u8, v.name), false);
                    break :new s.checked.getEntry(v.name).?;
                };
                if (v.is == .passed) e.value_ptr.* = true;
                try s.swallow(run, raw);
                return .yes;
            },
            else => {},
        }
        try s.say(x, run, raw);
        return .yes;
    }

    fn step(s: *Make, x: Ctx, run: *Run, st: lines.Step, now: f64) Error!void {
        const k = run.keep;
        s.glance.clearRetainingCapacity();
        for (s.loads.items) |*l| l.done = true;
        switch (st.what) {
            .making, .ready => s.at = .idle,
            .retrieve => s.at = .load,
            .load => {
                s.at = .load;
                try s.loads.append(k, .{ .name = try k.dupe(u8, st.name) });
            },
            .unsigned => s.unsigned = true,
            .check => {
                s.at = .check;
                const from = if (std.mem.lastIndexOfScalar(u8, st.name, ' ')) |i| i + 1 else 0;
                const sum = st.name[from..];
                try add(run, &s.sums, if (std.mem.endsWith(u8, sum, "sums")) sum[0 .. sum.len - 4] else sum);
            },
            .unpack => {
                s.at = .unpack;
                const with = std.mem.lastIndexOf(u8, st.name, x.t(" with ", " mit ")) orelse st.name.len;
                try add(run, &s.unpacked, st.name[0..with]);
            },
            .version => s.job.version = try k.dupe(u8, st.name),
            .run => {
                s.at = .run;
                s.since = now;
                try add(run, &s.ran, st.name);
            },
            .pack => {
                s.at = .pack;
                s.since = now;
            },
            .file => try add(run, &s.files, st.name),
            .made => {
                s.at = .idle;
                s.built = now - s.job.t0;
                run.job = null;
            },
            .found, .quiet => {},
        }
    }

    fn add(run: *Run, to: *List, name: []const u8) Error!void {
        for (to.items) |have| if (std.mem.eql(u8, have, name)) return;
        try to.append(run.keep, try run.keep.dupe(u8, name));
    }

    /// yay runs makepkg twice for one package, and that is still one build.
    fn next(s: *Make, x: Ctx, run: *Run, name: []const u8, now: f64) Error!void {
        const had = s.job;
        const new = try begin(run, name, now);
        if (s.built == null and std.mem.eql(u8, had.name, new.job.name)) {
            run.job = had;
            return;
        }
        for ((try s.finish(x, run, now)).items) |l| {
            var cut: text.Buf = .empty;
            try text.clip(&cut, x.a, l, x.cols -| 1);
            try run.note(cut.items);
        }
        s.* = new;
    }

    fn swallow(s: *Make, run: *Run, raw: []const u8) Error!void {
        if (s.log.items.len < log_max) try s.log.append(run.keep, try run.keep.dupe(u8, raw));
    }

    /// Prints a line for good. It lives as long as this frame, and so does the need for it:
    /// a big build says more than anybody wants to keep.
    fn say(s: *Make, x: Ctx, run: *Run, raw: []const u8) Error!void {
        s.glance.clearRetainingCapacity();
        if (!s.headed) {
            s.headed = true;
            for ((try s.head(x)).items) |l| try run.note(l);
        }
        // erases nothing, but tells the ridge that this indent is not one of ours
        const own = if (x.k.theme == .mohawk_ii) "\x1b[K" else "";
        try run.commit.append(run.keep, try std.mem.concat(x.a, u8, &.{ own, raw }));
    }

    fn confess(s: *Make, x: Ctx, run: *Run) Error!void {
        s.failed = true;
        run.job = null;
        // what a function printed is all there, and its reason should stay next to the error
        if (s.at != .run) for (s.log.items) |l| try s.say(x, run, l);
        s.log.clearRetainingCapacity();
    }

    // -- what it looks like -----------------------------------------------------

    pub fn frame(s: *Make, x: Ctx, run: *Run, now: f64) Error!List {
        return s.show(x, run, now, false);
    }

    pub fn finish(s: *Make, x: Ctx, run: *Run, now: f64) Error!List {
        if (s.part.items.len > 0) {
            try s.say(x, run, s.part.items);
            s.part.clearRetainingCapacity();
        }
        const out = try s.show(x, run, now, true);
        if (s.checked.count() > 0 and !s.wrong) try run.verified.put(run.keep, s.job.name, {});
        return out;
    }

    fn head(s: *const Make, x: Ctx) Error!List {
        const what = try fmt(x.a, "{s} {f}{s}", .{ s.job.name, x.k.tones.dim, s.job.version });
        var out: List = .empty;
        if (x.k.theme != .mohawk_ii) {
            try out.append(x.a, try classic.phaseLine(x, .AUR, what));
            return out;
        }
        if (s.air) try out.append(x.a, try x.ridge());
        try out.append(x.a, try draw.phaseLine(x, .AUR, what, .{ .clock = try fmt(x.a, "T+{s}", .{try text.mmss(x.a, s.job.t0 - s.began)}), .width = x.width() }));
        return out;
    }

    fn row(x: Ctx, live: bool, tag: []const u8, body: []const u8) Error![]const u8 {
        const o: Style = .of(x);
        const hue = if (live) o.glow else text.shade(o.hot, 0.72);
        return fmt(x.a, "{s}" ++ bold ++ "{f}{s}" ++ reset ++ "{f}{s}" ++ reset, .{ try text.spaces(x.a, o.lead), hue, try text.pad(x.a, tag, o.column - o.lead), x.k.tones.dim, body });
    }

    /// Somebody is busy: a cursor, or a point of light.
    fn cursor(x: Ctx, now: f64) Error![]const u8 {
        const o: Style = .of(x);
        if (x.k.theme != .crt84) return fmt(x.a, " {f}•", .{text.lerp(text.shade(o.hot, 0.35), o.glow, 0.5 + 0.5 * @sin(now * 7))});
        return if (@mod(now, 1) < 0.5) fmt(x.a, " {f}_", .{o.glow}) else " ";
    }

    /// The bar of the theme, seven cells wider than asked for: it says how much, too.
    fn gauge(x: Ctx, cells: usize, pct: usize, name: []const u8, now: f64) Error![]const u8 {
        return if (x.k.theme == .mohawk_ii) draw.bar(x, cells, pct, text.idx(now * 12)) else bars.bar(x.a, x.k, cells, pct, name);
    }

    fn show(s: *Make, x: Ctx, run: *Run, now: f64, final: bool) Error!List {
        const a = x.a;
        const c = x.k.tones;
        const o: Style = .of(x);
        const room = @max(12, x.width() -| o.column);
        const wait = if (final) "" else try cursor(x, now);
        var out: List = .empty;
        if (!s.headed) try out.appendSlice(a, (try s.head(x)).items);
        try s.sources(x, &out, room, now, final);
        // the second round looks at the same files once more
        if (s.sums.items.len > 0 and (s.at == .check and !final or s.loads.items.len > 0 or !run.verified.contains(s.job.name))) {
            const n = s.checked.count();
            var skipped: usize = 0;
            for (s.checked.values()) |ok| skipped += @intFromBool(!ok);
            var b: text.Buf = .empty;
            try b.print(a, "{d} {s}", .{ n, text.plural(n, x.t("source", "Quelle"), x.t("sources", "Quellen")) });
            if (s.wrong) try b.print(a, " · {f}{s}{f}", .{ c.failure, x.t("CHECKSUM ERROR", "PRÜFSUMMENFEHLER"), c.dim }) else {
                if (skipped < s.checked.count()) try b.print(a, " · {s} {f}OK{f}", .{ try std.mem.join(a, "+", s.sums.items), c.ok, c.dim });
                if (skipped > 0) try b.print(a, " · {d} {s}", .{ skipped, x.t("without checksum", "ohne Prüfsumme") });
                if (s.unsigned) try b.print(a, " · {s}", .{x.t("PGP skipped", "PGP übersprungen")});
            }
            try out.append(a, try row(x, s.at == .check and !final, "CHECK", try fmt(a, "{s}{s}", .{ b.items, if (s.at == .check) wait else "" })));
        }
        if (s.unpacked.items.len > 0) try out.append(a, try row(x, s.at == .unpack and !final, "UNPACK", try fmt(a, "{s}{s}", .{ try listed(x, s.unpacked.items, " · ", room -| 2), if (s.at == .unpack) wait else "" })));
        try s.works(x, &out, room, now, final, wait);
        for (s.warned.items) |w| for (try text.wrap(a, w, room), 0..) |l, i|
            try out.append(a, try fmt(a, "{s}{f}{s}{s}" ++ reset, .{ try text.spaces(a, o.lead), c.time, try text.pad(a, if (i == 0) "▲" else "", o.column - o.lead), l }));
        if (s.built) |secs| {
            const took = if (secs < 60) try fmt(a, "{d} s", .{text.idx(@max(1, @round(secs)))}) else try text.mmss(a, secs);
            const what = if (s.headed) try fmt(a, "{s} {s}", .{ s.job.name, x.t("built in", "gebaut in") }) else x.t("built in", "gebaut in");
            try out.append(a, try fmt(a, "{s}{f}✓ {s}" ++ reset, .{ try text.spaces(a, o.lead), c.ok, try x.hl(try fmt(a, "{s} {s}", .{ what, took }), c.dim, c.val) }));
        }
        return out;
    }

    fn sources(s: *const Make, x: Ctx, out: *List, room: usize, now: f64, final: bool) Error!void {
        const a = x.a;
        const c = x.k.tones;
        const all = s.loads.items;
        var done: usize = 0;
        var size: f64 = 0;
        for (all) |l| {
            done += @intFromBool(l.done or final);
            size += l.size;
        }
        if (all.len > few) try out.append(a, try row(x, false, "LOAD", try x.hl(try fmt(a, "{d} {s}{s}", .{
            done, text.plural(done, x.t("file", "Datei"), x.t("files", "Dateien")),
            if (size > 0) try fmt(a, " · {s}", .{try x.size(size)}) else "",
        }), c.dim, c.val)));
        for (all) |l| {
            const live = !l.done and !final;
            if (all.len > few and !live) continue;
            const rate = if (l.rate > 0) try x.rate(l.rate) else "";
            if (s.failed and s.at == .load and !l.done) {
                try out.append(a, try row(x, false, "LOAD", try fmt(a, "{f}{s}  {f}✗", .{ c.val, try text.fit(a, l.name, @max(8, room -| 3)), c.failure })));
                continue;
            }
            if (!live) {
                const said = try fmt(a, "{f}✓ {s}", .{ c.ok, try x.hl(try fmt(a, "{s}{s}{s}", .{ if (l.size > 0) try x.size(l.size) else "", if (l.size > 0 and l.rate > 0) " · " else "", rate }), c.dim, c.val) });
                const n = room -| text.width(said) -| 2;
                try out.append(a, try row(x, false, "LOAD", try fmt(a, "{f}{s}  {s}", .{ c.val, try text.fit(a, l.name, @max(8, n)), said })));
                continue;
            }
            const pct = l.pct orelse {
                try out.append(a, try row(x, true, "LOAD", try fmt(a, "{f}{s}  {f}{s}", .{ c.ink, try text.fit(a, l.name, @max(8, room -| 14)), c.dim, rate })));
                continue;
            };
            const free = room -| 21; // bar, percent and rate
            const cells: usize = std.math.clamp(free -| text.count(l.name), 8, 36); // the name goes first
            const n = @max(8, free -| cells);
            try out.append(a, try row(x, true, "LOAD", try fmt(a, "{f}{s} {s}  {f}{s}", .{ c.ink, try text.fit(a, l.name, n), try gauge(x, cells, pct, l.name, now), c.dim, try text.padLeft(a, rate, 11) })));
        }
    }

    /// The functions of the PKGBUILD, and the package itself.
    fn works(s: *const Make, x: Ctx, out: *List, room: usize, now: f64, final: bool, wait: []const u8) Error!void {
        const a = x.a;
        const c = x.k.tones;
        const cur = if (s.at == .run and !final) s.ran.items[s.ran.items.len - 1] else "";
        const packing = std.mem.startsWith(u8, cur, "package");
        var own: List = .empty;
        for (s.ran.items) |f| if (!std.mem.startsWith(u8, f, "package") and !std.mem.eql(u8, f, cur)) try own.append(a, try fmt(a, "{s}()", .{f}));
        if (cur.len > 0 and !packing) {
            const clock = try fmt(a, "{s}() · {s}", .{ cur, try text.mmss(a, now - s.since) });
            const said = try text.fit(a, s.glance.items, @max(1, room -| text.width(clock) -| 6));
            try out.append(a, try row(x, true, "BUILD", try fmt(a, "{s}{s}{f}{s}{s}", .{ try x.hl(clock, c.ink, c.val), if (said.len > 0) "  " else "", c.faint, said, wait })));
        } else if (own.items.len > 0) try out.append(a, try row(x, false, "BUILD", try listed(x, own.items, " · ", room)));
        const live = !final and (packing or s.at == .pack);
        if (s.files.items.len > 0 or live) {
            const said = if (s.files.items.len > 0) try listed(x, s.files.items, "  ", room -| 2) else try fmt(a, "package() · {s}", .{try text.mmss(a, now - s.since)});
            try out.append(a, try row(x, live, "PACK", try fmt(a, "{s}{s}", .{ said, if (live) wait else "" })));
        }
    }

    /// As many names as fit, and how many more there are.
    fn listed(x: Ctx, names: []const []const u8, between: []const u8, room: usize) Error![]const u8 {
        var b: text.Buf = .empty;
        for (names, 0..) |n, i| {
            const gap = if (i == 0) "" else between;
            const more = try fmt(x.a, "{s}+{d}", .{ between, names.len - i });
            if (i > 0 and text.width(b.items) + text.width(gap) + text.width(n) + (if (i + 1 < names.len) text.width(more) else 0) > room) {
                try b.appendSlice(x.a, more);
                break;
            }
            try b.print(x.a, "{s}{s}", .{ gap, try text.fit(x.a, n, room) });
        }
        return b.items;
    }
};
