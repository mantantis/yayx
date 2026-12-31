// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! Living blocks at the lower edge of the terminal. A stage receives every
//! segment of pacman's output and says whether it took it; anything it does not
//! recognize ends the stage and is printed normally.

const std = @import("std");
const Allocator = std.mem.Allocator;
const text = @import("text.zig");
const lines = @import("lines.zig");
const draw = @import("draw.zig");
const sysinfo = @import("sysinfo.zig");
const classic = @import("classic.zig");
const film = @import("film.zig");
const matrix = @import("matrix.zig");
const night = @import("night.zig");
const umbra = @import("umbra.zig");
const rails = @import("rails.zig");
const thermo = @import("thermo.zig");
const crt = @import("crt.zig");
const makepkg = @import("makepkg.zig");
const Ctx = draw.Ctx;
const List = draw.List;
const Rgb = text.Rgb;
const Error = text.Error;
const reset = text.reset;
const fmt = text.fmt;
const flt = text.flt;

pub const Seg = struct {
    raw: []const u8,
    plain: []const u8,
    delim: []const u8,

    pub fn eol(s: Seg) bool {
        return s.delim.len > 0 and s.delim[s.delim.len - 1] == '\n';
    }
};

/// `note`: print this line for good, above the block.
pub const Take = enum { no, yes, note };

/// What outlives a stage. `keep` holds strings until the end of the run.
pub const Run = struct {
    gpa: Allocator,
    keep: Allocator,
    /// Lines to print above the living block with the next frame.
    commit: List = .empty,
    changed: std.StringHashMapUnmanaged(void) = .empty,
    removed: std.StringHashMapUnmanaged(void) = .empty,
    /// Package names by operation, in the order they appeared.
    ops: std.EnumArray(lines.Kind, List) = .initFill(.empty),
    nothing: bool = false,
    /// Databases that had nothing new, and whether anything was downloaded at all.
    fresh: usize = 0,
    /// What the last error was about.
    trouble: lines.Trouble = .other,
    moved: bool = false,
    /// What the plan wanted to download, as yay puts it.
    download: []const u8 = "",
    peak: f64 = 0,
    versions: std.StringHashMapUnmanaged([2][]const u8) = .empty,
    sizes: std.StringHashMapUnmanaged(f64) = .empty,
    majors: std.StringHashMapUnmanaged(void) = .empty,
    sys: ?*sysinfo.Sys = null,
    /// The hooks may stay in the picture of the installation.
    hooks: bool = false,
    /// The AUR package in the works, and those whose sources have been checked.
    job: ?makepkg.Job = null,
    verified: std.StringHashMapUnmanaged(void) = .empty,
    /// What was installed before a build, for the one big picture at the end, and how long it took.
    earlier: ?struct { forge: Forge, took: f64, table: ?*@import("range.zig").Table } = null,
    /// When it began.
    t0: f64 = 0,
    den: ?*matrix.Den = null,
    /// What took how long, for `nachleuchten`.
    film: ?*@import("exposure.zig").Film = null,
    /// Whom it is about, for `umbra`.
    dossier: ?*umbra.Dossier = null,
    table: ?*@import("range.zig").Table = null,

    pub fn note(r: *Run, line: []const u8) Error!void {
        try r.commit.append(r.keep, try r.keep.dupe(u8, line));
    }

    pub fn count(r: *Run, op: lines.Op) Error!void {
        const kind = op.kind orelse return;
        const set = if (kind == .remove) &r.removed else &r.changed;
        const name = set.getKey(op.name) orelse new: {
            const copy = try r.keep.dupe(u8, op.name);
            try set.put(r.keep, copy, {});
            break :new copy;
        };
        const list = r.ops.getPtr(kind);
        for (list.items) |have| {
            if (have.ptr == name.ptr) break;
        } else try list.append(r.keep, name);
    }
};

pub const Stage = union(enum) {
    checks: Checks,
    download: Download,
    forge: Forge,
    hooks: Hooks,
    make: makepkg.Make,

    pub fn deinit(s: *Stage) void {
        switch (s.*) {
            .download => |*d| d.deinit(),
            else => {},
        }
    }

    pub fn feed(s: *Stage, x: Ctx, run: *Run, seg: Seg, now: f64) Error!Take {
        return switch (s.*) {
            inline else => |*v| v.feed(x, run, seg, now),
        };
    }

    pub fn frame(s: *Stage, x: Ctx, run: *Run, now: f64) Error!List {
        return switch (s.*) {
            inline else => |*v| v.frame(x, run, now),
        };
    }

    pub fn finish(s: *Stage, x: Ctx, run: *Run, now: f64) Error!List {
        defer if (run.film) |m| m.rest(now);
        return switch (s.*) {
            inline else => |*v| v.finish(x, run, now),
        };
    }

    pub fn animating(s: Stage) bool {
        return s != .checks or s.checks.haze.at != null or s.checks.scan.at != null;
    }
};

fn takeMessage(seg: Seg) Take {
    const t = text.trim(seg.plain);
    return if (seg.eol() and (lines.isError(t) or lines.isWarning(t))) .note else .no;
}

/// Color of whatever is being worked on right now.
pub fn pulse(c: Rgb, now: f64) Rgb {
    return text.lerp(c, .white, 0.5 + 0.5 * @sin(now * 7.0));
}

fn single(x: Ctx, line: []const u8) Error!List {
    var out: List = .empty;
    try out.append(x.a, line);
    return out;
}

// -- pacman's checks: one line instead of five bars -------------------------

pub const Checks = struct {
    names: [8][]const u8 = undefined,
    pcts: [8]usize = undefined,
    n: usize = 0,
    haze: thermo.Clock = .{},
    scan: crt.Clock = .{},

    fn feed(s: *Checks, x: Ctx, run: *Run, seg: Seg, now: f64) Error!Take {
        if (text.trim(seg.plain).len == 0) return .yes;
        const op = lines.op(seg.plain) orelse return takeMessage(seg);
        if (op.kind != null) return .no;
        const name = shortName(x, op.label) orelse try text.fit(run.keep, try run.keep.dupe(u8, op.label), 18);
        for (s.names[0..s.n], 0..) |have, i| {
            if (std.mem.eql(u8, have, name)) {
                s.pcts[i] = op.pct;
                return .yes;
            }
        }
        if (try night.filmOf(x, run)) |m| try m.begin(run.keep, .{ .kind = .check, .name = name, .from = now });
        if (s.n < s.names.len) {
            s.names[s.n] = name;
            s.pcts[s.n] = op.pct;
            s.n += 1;
        }
        return .yes;
    }

    fn shortName(x: Ctx, label: []const u8) ?[]const u8 {
        if (text.hasAny(label, &.{ "schlüssel", "key" })) return x.t("Keys", "Schlüssel");
        if (text.hasAny(label, &.{ "integrität", "integrity" })) return x.t("Integrity", "Integrität");
        if (text.hasAny(label, &.{ "dateien werden geladen", "loading" })) return x.t("Files", "Dateien");
        if (text.hasAny(label, &.{ "konflikt", "conflict" })) return x.t("Conflicts", "Konflikte");
        if (text.hasAny(label, &.{ "speicher", "disk" })) return x.t("Disk space", "Speicherplatz");
        return null;
    }

    fn frame(s: *Checks, x: Ctx, run: *Run, now: f64) Error!List {
        if (x.k.theme == .thermoptik) if (try thermo.lull(&s.haze, x, now, (try s.finish(x, run, now)).items[0])) |list| return list;
        if (x.k.theme == .crt84) if (try crt.lull(&s.scan, x, run, now, (try s.finish(x, run, now)).items[0])) |list| return list;
        return s.finish(x, run, now);
    }

    fn finish(s: *Checks, x: Ctx, _: *Run, _: f64) Error!List {
        if (x.k.theme == .matrix) return matrix.locks(x, s.names[0..s.n], s.pcts[0..s.n]);
        var out: []const u8 = "";
        for ([_][]const u8{ "   ", "  ", " " }) |gap| {
            var b: text.Buf = .empty;
            for (s.names[0..s.n], s.pcts[0..s.n], 0..) |name, pct, i| {
                try b.appendSlice(x.a, if (i == 0) "   " else gap);
                if (pct >= 100) {
                    try b.print(x.a, "{f}✓ {f}{s}", .{ x.c.ok, x.c.text_dim, name });
                } else {
                    try b.print(x.a, "{f}◌ {f}{s} {d} %", .{ x.c.accent, x.c.text, name, pct });
                }
            }
            out = b.items;
            if (text.width(out) < x.cols) break;
        }
        return single(x, out);
    }
};

// -- downloads --------------------------------------------------------------

/// Tiny terminal model for pacman's multi-line download area.
const Screen = struct {
    const max_rows = 8192;
    const Row = struct { s: text.Buf = .empty, seq: usize = 0 };

    gpa: Allocator,
    rows: std.ArrayList(Row) = .empty,
    r: usize = 0,
    c: usize = 0,
    seq: usize = 0,

    fn deinit(v: *Screen) void {
        for (v.rows.items) |*row| row.s.deinit(v.gpa);
        v.rows.deinit(v.gpa);
    }

    fn current(v: *Screen) Error!*Row {
        while (v.rows.items.len <= v.r) try v.rows.append(v.gpa, .{});
        return &v.rows.items[v.r];
    }

    fn write(v: *Screen, s: []const u8) Error!void {
        const line = try v.current();
        while (text.count(line.s.items) < v.c) try line.s.append(v.gpa, ' ');
        const n = text.count(s);
        const from = text.offset(line.s.items, v.c);
        const to = text.offset(line.s.items, v.c + n);
        try line.s.replaceRange(v.gpa, from, to - from, s);
        v.c = @min(4096, v.c + n);
        v.seq += 1;
        line.seq = v.seq;
    }

    fn control(v: *Screen, delim: []const u8) Error!void {
        if (delim.len == 0) return;
        const op = delim[delim.len - 1];
        if (op == '\n') {
            v.r = @min(max_rows, v.r + 1);
            v.c = 0;
            return;
        }
        if (op == '\r') v.c = 0;
        if (delim.len < 3 or delim[1] != '[' or delim[2] == '?') return;
        const arg = std.fmt.parseInt(u16, delim[2 .. delim.len - 1], 10) catch 0;
        const n = @max(1, arg);
        switch (op) {
            'A', 'F' => v.r -|= n,
            'B', 'E' => v.r = @min(max_rows, v.r + n),
            'C' => v.c = @min(4096, v.c + n),
            'D' => v.c -|= n,
            'G' => v.c = @min(4096, n - 1),
            'K', 'J' => {
                const line = try v.current();
                const at = text.offset(line.s.items, v.c);
                if (arg == 2) {
                    line.s.clearRetainingCapacity();
                } else if (arg == 1) {
                    @memset(line.s.items[0..at], ' ');
                } else {
                    line.s.shrinkRetainingCapacity(at);
                }
                if (op == 'J' and arg != 1) for (v.rows.items, 0..) |*other, i| {
                    if (arg == 2 or i > v.r) other.s.clearRetainingCapacity();
                };
            },
            else => {},
        }
        if (op == 'E' or op == 'F') v.c = 0;
    }
};

pub const Download = struct {
    screen: Screen,
    t0: f64,
    samples: std.ArrayList(f64) = .empty,
    /// Throughput over progress instead of over time: the ridge never moves again once drawn.
    marks: std.ArrayList(struct { pct: usize, v: f64 }) = .empty,
    peak: f64 = 0,
    sampled: f64 = 0,
    ticks: usize = 0,
    got: bool = false,
    rain: matrix.Rain = .{},
    ride: night.Ride = .{},
    wane: umbra.Wane = .{},
    shot: rails.Clock = .{},
    haze: thermo.Clock = .{},
    scan: crt.Clock = .{},

    pub fn init(gpa: Allocator, now: f64) Download {
        return .{ .screen = .{ .gpa = gpa }, .t0 = now };
    }

    fn deinit(s: *Download) void {
        s.samples.deinit(s.screen.gpa);
        s.marks.deinit(s.screen.gpa);
        s.screen.deinit();
    }

    fn feed(s: *Download, _: Ctx, _: *Run, seg: Seg, _: f64) Error!Take {
        if (text.trim(seg.plain).len > 0) {
            if (lines.transfer(seg.plain) != null) {
                s.got = true;
            } else if (lines.transferName(seg.plain) == null) return takeMessage(seg);
        }
        if (seg.plain.len > 0) try s.screen.write(seg.plain);
        try s.screen.control(seg.delim);
        return .yes;
    }

    pub const View = struct {
        items: []const lines.Transfer,
        xfer: f64 = 0,
        rate: f64 = 0,
        pct: usize = 0,
        eta: []const u8 = "--:--",
        done: usize = 0,
        all: usize = 0,
        /// pacman itself said how much there is.
        whole: bool = false,
    };

    pub fn view(s: *Download, a: Allocator) Error!View {
        var best: std.StringArrayHashMapUnmanaged(struct { seq: usize, t: lines.Transfer }) = .empty;
        var total: ?lines.Transfer = null;
        var total_seq: usize = 0;
        for (s.screen.rows.items) |row| {
            const line = row.s.items;
            const t: lines.Transfer = lines.transfer(line) orelse .{ .name = lines.transferName(line) orelse continue };
            if (lines.total(t.name) != null) {
                if (total == null or row.seq > total_seq) {
                    total = t;
                    total_seq = row.seq;
                }
                continue;
            }
            const e = try best.getOrPut(a, t.name);
            if (!e.found_existing or row.seq > e.value_ptr.seq) e.value_ptr.* = .{ .seq = row.seq, .t = t };
        }
        const items = try a.alloc(lines.Transfer, best.count());
        for (items, best.values()) |*to, from| to.* = from.t;
        var out: View = .{ .items = items, .all = items.len };
        for (items) |t| {
            out.xfer += t.xfer;
            out.pct += t.pct;
            if (t.pct >= 100) out.done += 1 else out.rate += t.rate;
            if (std.mem.order(u8, t.eta, out.eta) == .gt or std.mem.eql(u8, out.eta, "--:--")) out.eta = t.eta;
        }
        out.pct = out.pct / @max(1, items.len);
        if (total) |t| {
            const n = lines.total(t.name).?;
            const rate = if (t.pct < 100) t.rate else out.rate;
            out = .{ .items = items, .xfer = t.xfer, .rate = rate, .pct = t.pct, .eta = t.eta, .done = n.done, .all = n.all, .whole = true };
        }
        return out;
    }

    pub fn sample(s: *Download, now: f64, v: View) Error!void {
        if (now - s.sampled < 0.25 or !s.got) return;
        const gpa = s.screen.gpa;
        s.sampled = now;
        s.ticks += 1;
        s.peak = @max(s.peak, v.rate);
        if (s.samples.items.len >= 2400) s.samples.replaceRangeAssumeCapacity(0, 600, &.{});
        try s.samples.append(gpa, v.rate);
    }

    /// All that remains of the downloads in the films: one line.
    pub fn bill(s: *Download, x: Ctx, now: f64, ok: Rgb, ink: Rgb) Error!List {
        const a = x.a;
        if (!s.got) return .empty;
        const v = try s.view(a);
        const el = @max(0.1, now - s.t0);
        const complete = v.pct >= 100;
        const peak = if (s.peak > 0) try fmt(a, " · {s} {s}", .{ x.t("peak", "Spitze"), try x.rate(s.peak) }) else "";
        return single(x, try fmt(a, "   {f}{s}" ++ reset ++ " {f}{d} {s} · {s} in {s}" ++ reset ++ " {s}" ++ reset, .{
            if (complete) ok else x.k.tones.time,
            if (complete) "✓" else try fmt(a, "◌ {d} %", .{v.pct}),
            ink,
            v.all,
            text.plural(v.all, x.t("package", "Paket"), x.t("packages", "Pakete")),
            try x.size(v.xfer),
            try text.mmss(a, el),
            try x.hl(try fmt(a, "· Ø {s}{s}", .{ try x.rate(v.xfer / el), peak }), x.k.tones.dim, x.k.tones.val),
        }));
    }

    /// `n` heights, nothing to the right of the point of light yet.
    pub fn terrain(s: *Download, a: Allocator, pct: usize, n: usize) Error![]const f64 {
        const out = try a.alloc(f64, n);
        @memset(out, 0);
        const head = if (pct >= 100) n else pct * n / 100;
        const vals = s.samples.items;
        const m = s.marks.items;
        if (m.len < 2) { // a mere blink of a download
            if (vals.len == 0) return out;
            for (out[0..head], 0..) |*o, i| {
                const from = i * vals.len / head;
                const to = if (vals.len < head) from + 1 else @max(from + 1, (i + 1) * vals.len / head);
                for (vals[from..to]) |v| o.* += v / flt(to - from);
            }
            return out;
        }
        var k: usize = 0;
        for (out[0..head], 0..) |*o, i| {
            const at = flt(i) * 100 / flt(n);
            while (k + 2 < m.len and flt(m[k + 1].pct) < at) k += 1;
            var f = text.clamp01((at - flt(m[k].pct)) / flt(@max(1, m[k + 1].pct - m[k].pct)));
            f = f * f * (3 - 2 * f);
            o.* = m[k].v + (m[k + 1].v - m[k].v) * f;
        }
        return out;
    }

    pub fn mark(s: *Download, pct: usize) Error!void {
        if (s.samples.items.len == 0) return;
        const v = s.samples.items[s.samples.items.len - 1];
        const m = s.marks.items;
        if (m.len > 0 and m[m.len - 1].pct >= pct) {
            m[m.len - 1].v = @max(m[m.len - 1].v, v);
        } else if (m.len > 0 or pct < 60 or s.samples.items.len < 3) {
            try s.marks.append(s.screen.gpa, .{ .pct = pct, .v = v });
        }
    }

    fn frame(s: *Download, x: Ctx, run: *Run, now: f64) Error!List {
        if (film.plays(x.k.theme)) return film.transfers(s, x, run, now, false);
        if (x.k.theme != .mohawk_ii) return classic.transfers(s, x, now, false);
        return s.render(x, now, false);
    }

    fn finish(s: *Download, x: Ctx, run: *Run, now: f64) Error!List {
        if (film.plays(x.k.theme)) return film.transfers(s, x, run, now, true);
        if (x.k.theme != .mohawk_ii) return classic.transfers(s, x, now, true);
        return s.render(x, now, true);
    }

    fn render(s: *Download, x: Ctx, now: f64, final: bool) Error!List {
        const a = x.a;
        const c = x.c;
        const g = try x.ridge();
        const v = try s.view(a);
        try s.sample(if (final) now + 1 else now, v);
        if (!s.got) {
            if (final) return .empty;
            return single(x, try fmt(a, "{s}  {f}{s}" ++ reset, .{ g, c.faint(), x.t("Connecting to the mirrors …", "Verbindung zu den Spiegeln wird aufgebaut …") }));
        }
        const sw: usize = @max(12, @min(70, x.width() -| 32));
        const el = @max(0.1, now - s.t0);
        const peak = try x.hl(try fmt(a, "{s} {s}", .{ x.t("Peak", "Spitze"), try x.rate(s.peak) }), c.faint(), c.text_dim);
        const one = x.t("package", "Paket");
        const xfer = try x.size(v.xfer);
        var side: [7][]const u8 = @splat("");
        side[1] = peak;
        if (final) {
            const ok = v.pct >= 100;
            side[0] = try fmt(a, "{f}Ø {f}{s}", .{ c.faint(), c.text, try x.rate(v.xfer / el) });
            side[4] = try fmt(a, "{f}{s} {f}{s}", .{ if (ok) c.ok else c.time, if (ok) "✓" else try fmt(a, "◌ {d} %", .{v.pct}), c.text, xfer });
            side[5] = try x.hl(try fmt(a, "{d} {s} in {s}", .{ v.all, text.plural(v.all, one, x.t("packages", "Pakete")), try text.mmss(a, el) }), c.text_dim, c.val());
            if (s.peak <= 0) return single(x, try fmt(a, "{s}  {s}{f} · {s}" ++ reset, .{ g, side[4], c.faint(), side[5] }));
        } else {
            const cur = if (s.samples.items.len > 0) s.samples.items[s.samples.items.len - 1] else 0;
            side[0] = try fmt(a, "{f}{s}", .{ c.text, try x.rate(cur) });
            side[4] = if (x.l == .en)
                try fmt(a, "{f}{d:>3} %{f} · {f}{s}{f} left", .{ c.text, v.pct, c.faint(), c.time, v.eta, c.faint() })
            else
                try fmt(a, "{f}{d:>3} %{f} · noch {f}{s}", .{ c.text, v.pct, c.faint(), c.time, v.eta });
            const whole = if (v.pct > 0) v.xfer * 100 / flt(v.pct) else 0;
            side[5] = try x.hl(if (whole > 0) try fmt(a, "{s} {s} {s}", .{ xfer, x.t("of", "von"), try x.size(whole) }) else xfer, c.text_dim, c.val());
            side[6] = try x.hl(try fmt(a, "{d} {s} {d} {s}", .{ v.done, x.t("of", "von"), v.all, text.plural(v.all, one, x.t("packages", "Paketen")) }), c.text_dim, c.val());
        }
        try s.mark(v.pct);
        const picture = if (x.px) |px|
            try px.mountains(a, try s.terrain(a, v.pct, px.span(sw)), s.ticks, sw, s.peak, v.pct, final)
        else
            try draw.horizon(x, try s.terrain(a, v.pct, sw * 2), sw, s.peak, v.pct, if (final) 0.6 else now);
        var out: List = .empty;
        try out.append(a, g);
        for (picture, side) |p, r| try out.append(a, try fmt(a, "{s}  {s}  {s}" ++ reset, .{ g, p, r }));
        if (final) return out;

        if (x.rows < 15) return out; // the picture before the list
        const room: usize = @max(2, @min(6, x.rows -| 14));
        var active: usize = 0;
        var nw: usize = 8;
        for (v.items) |d| {
            if (d.pct >= 100) continue;
            active += 1;
            if (active <= room) nw = @max(nw, text.count(d.name));
        }
        nw = @min(30, nw);
        if (active > 0) try out.append(a, g);
        var shown: usize = 0;
        for (v.items) |d| {
            if (d.pct >= 100) continue;
            if (shown == room) break;
            shown += 1;
            try out.append(a, try fmt(a, "{s}  {f}{s}" ++ reset ++ " {s}", .{
                g, c.text_dim, try text.fitPad(a, d.name, nw), try draw.bar(x, @max(8, sw -| nw -| 2), d.pct, text.idx(now * 12)),
            }));
        }
        if (active > room) try out.append(a, try fmt(a, "{s}  {f}+ {d} {s}" ++ reset, .{ g, c.faint(), active - room, x.t("more", "weitere") }));
        return out;
    }
};

// -- installing: the blade is forged ----------------------------------------

pub const Forge = struct {
    const max = 100_000;
    pub const Item = struct { kind: lines.Kind, name: []const u8, label: []const u8, pct: usize, t1: ?f64 = null };

    t0: f64,
    n: usize = 0,
    cur: usize = 0,
    items: std.AutoArrayHashMapUnmanaged(usize, Item) = .empty,
    /// In the films the hooks belong to the same picture.
    after: ?Hooks = null,
    show: matrix.Show = .{},
    wane: umbra.Wane = .{},
    shot: rails.Clock = .{},
    haze: thermo.Clock = .{},
    scan: crt.Clock = .{},

    fn feed(s: *Forge, x: Ctx, run: *Run, seg: Seg, now: f64) Error!Take {
        const t = text.trim(seg.plain);
        if (s.after) |*hooks| return hooks.feed(x, run, seg, now);
        if (t.len == 0) return .yes;
        if (lines.makesPackage(t) and s.complete()) return .no; // no hooks, and yay goes on building
        if (lines.op(seg.plain)) |op| {
            if (op.i == 0 or op.i > op.n or op.n > max) return .no;
            try run.count(op);
            s.n = @max(s.n, op.n);
            if (op.i != s.cur) {
                for (s.items.keys(), s.items.values()) |k, *it| if (k < op.i and it.t1 == null) {
                    it.t1 = now;
                };
            }
            s.cur = op.i;
            const e = try s.items.getOrPut(run.keep, op.i);
            if (!e.found_existing) {
                e.value_ptr.* = .{
                    .kind = op.kind orelse .upgrade,
                    .name = try run.keep.dupe(u8, op.name),
                    .label = try run.keep.dupe(u8, op.label),
                    .pct = 0,
                };
                if (try night.filmOf(x, run)) |m| try m.begin(run.keep, .{ .kind = .package, .name = op.name, .from = now });
            }
            e.value_ptr.pct = op.pct;
            if (op.pct >= 100 and e.value_ptr.t1 == null) e.value_ptr.t1 = now;
            return .yes;
        }
        if (std.mem.startsWith(u8, t, "::")) {
            if (!run.hooks or !seg.eol() or film.rows(x) == null or !s.complete() or !lines.isHooks(text.trim(t[2..]))) return .no;
            s.after = .{ .t0 = now, .pre = false };
            return .note;
        }
        return if (seg.eol()) .note else .yes; // swallow a scriptlet's intermediate states
    }

    /// Every package is through.
    pub fn complete(s: *const Forge) bool {
        if (s.n == 0) return false;
        var done: usize = 0;
        for (s.items.values()) |it| done += @intFromBool(it.t1 != null);
        return done >= s.n;
    }

    pub fn label(x: Ctx, k: lines.Kind) []const u8 {
        return switch (k) {
            .upgrade => x.t("upgraded", "aktualisiert"),
            .install => x.t("new", "neu"),
            .reinstall => x.t("reinstalled", "neu installiert"),
            .downgrade => x.t("downgraded", "zurückgestuft"),
            .remove => x.t("removed", "entfernt"),
        };
    }

    fn entry(x: Ctx, run: *Run, it: Item, fade: f64, mark: []const u8, nw: usize, sw: usize) Error![]const u8 {
        const b = x.c.bridge;
        const major = it.kind != .remove and run.majors.contains(it.name);
        const v = run.versions.get(it.name) orelse .{ "", "" };
        const ver = if (v[0].len > 0 and v[1].len > 0) try fmt(x.a, "{s} → {s}", .{ v[0], v[1] }) else v[1];
        return fmt(x.a, "{f}{s} {f}{s}  {f}{s}" ++ reset, .{
            text.lerp(b, if (major) x.c.signal else x.c.accent, fade),
            mark,
            text.lerp(b, if (major) x.c.signal else x.c.text, fade),
            try text.fitPad(x.a, it.name, nw),
            text.lerp(b, x.c.text_dim, fade),
            if (it.kind == .remove) label(x, .remove) else try text.fit(x.a, ver, @max(1, sw -| nw -| 4)),
        });
    }

    fn frame(s: *Forge, x: Ctx, run: *Run, now: f64) Error!List {
        if (film.rows(x) != null) return film.forge(s, x, run, now, null);
        if (x.k.theme != .mohawk_ii) return classic.mosaic(s, x, run, now, false);
        return s.render(x, run, now, false);
    }

    fn finish(s: *Forge, x: Ctx, run: *Run, now: f64) Error!List {
        if (s.items.count() == 0) return .empty;
        if (s.after != null or film.rows(x) != null) {
            const failed = if (s.after) |*hooks| try hooks.finish(x, run, now) else List.empty;
            const lost = if (s.after) |hooks| hooks.failed else 0;
            try s.join(run);
            var out = try film.forge(s, x, run, now, 1e3);
            if (lost > 0) try out.appendSlice(x.a, failed.items);
            return out;
        }
        if (x.k.theme != .mohawk_ii) return classic.mosaic(s, x, run, now, true);
        return s.render(x, run, now, true);
    }

    /// Something is built after this, so one line has to do, and the big picture waits for the
    /// end. Null for whoever has no such line: then `finish` is next.
    pub fn brief(s: *Forge, x: Ctx, run: *Run, now: f64) Error!?List {
        if (!s.complete() or film.rows(x) == null) return null;
        if (run.film) |m| m.rest(now);
        var out = try single(x, try film.brief(s, x, now) orelse return null);
        if (s.after) |*hooks| {
            const said = try hooks.finish(x, run, now);
            if (hooks.failed > 0) try out.appendSlice(x.a, said.items);
        }
        try s.join(run);
        run.earlier = .{ .forge = s.*, .took = now - s.t0, .table = run.table };
        run.table = null;
        return out;
    }

    /// Takes in what was installed before the builds. One that broke off stands for itself.
    pub fn join(s: *Forge, run: *Run) Error!void {
        const e = run.earlier orelse return;
        if (!s.complete()) return;
        run.earlier = null;
        var items = e.forge.items;
        for (s.items.keys(), s.items.values()) |k, it| try items.put(run.keep, e.forge.n + k, it);
        s.items = items;
        s.n += e.forge.n;
        s.cur += e.forge.n;
        s.t0 -= e.took;
        if (e.table) |all| {
            if (run.table) |own| try all.follow(run.keep, own);
            run.table = all;
        }
        const was = e.forge.after orelse return;
        if (s.after) |*own| {
            var hooks = was.hooks;
            try hooks.appendSlice(run.keep, own.hooks.items);
            own.hooks = hooks;
            own.n += was.n;
            own.failed += was.failed;
        } else s.after = was;
    }

    fn render(s: *Forge, x: Ctx, run: *Run, now: f64, final: bool) Error!List {
        const a = x.a;
        const c = x.c;
        const n = @max(1, s.n);
        var done: usize = 0;
        var widest: usize = 8;
        var counts: std.EnumArray(lines.Kind, usize) = .initFill(0);
        for (s.items.values()) |it| {
            widest = @max(widest, text.count(it.name));
            if (it.t1 == null) continue;
            done += 1;
            counts.getPtr(it.kind).* += 1;
        }
        const cur = s.items.get(s.cur);
        const whole = final and done >= n;
        const part: f64 = if (cur) |it| (if (it.t1 != null) 0 else flt(it.pct) / 100) else 0;
        const frac = if (whole) 1 else @min(1.0, (flt(done) + part) / flt(n));

        var tally: text.Buf = .empty;
        for (std.enums.values(lines.Kind)) |k| {
            if (counts.get(k) == 0) continue;
            if (tally.items.len > 0) try tally.appendSlice(a, " · ");
            try tally.print(a, "{d} {s}", .{ counts.get(k), label(x, k) });
        }
        const verdict = try fmt(a, "{f}{s} {s}", .{
            if (whole) c.ok else c.time,
            if (whole) "✓" else "◌",
            try x.hl(try fmt(a, "{s} in {s}", .{ tally.items, try text.mmss(a, now - s.t0) }), c.text_dim, c.text),
        });
        const pct = if (cur) |it| it.pct else 0;
        const tick = text.idx(now * 14);
        if (x.cols < 49) { // no room for the blade
            if (final) return single(x, try fmt(a, "   {s}" ++ reset, .{verdict}));
            const name = try text.fit(a, if (cur) |it| it.name else "", @max(8, x.cols -| 30));
            return single(x, try fmt(a, "   {f}{d}/{d} {f}{s}{s}", .{ c.faint(), s.cur, n, c.text, name, try draw.bar(x, 10, pct, tick) }));
        }

        const width = x.width();
        const large = x.rows >= 16 and width >= 72 and n > 3;
        const ew: usize = if (large) 24 else 13;
        const eh: usize = if (large) 11 else 6;
        const sw = width - ew - 7;
        const nw: usize = @min(24, @max(8, sw / 2), widest);
        const all = try fmt(a, "{d}", .{n});
        const num = try fmt(a, "{s}/{s}", .{ try zeros(a, if (final) done else s.cur, all.len), all });
        var side: List = .empty;
        if (num.len * 5 <= sw) {
            try side.appendSlice(a, try draw.number(x, num, 1.0, 0.35));
        } else {
            try side.appendSlice(a, &.{ "", try fmt(a, "{f}{s}", .{ c.text, num }), "" });
        }
        try side.append(a, "");
        const slots = if (large) eh - 6 else 1;
        if (final) {
            try side.append(a, verdict);
            var left = slots - 1;
            for (s.items.values()) |it| {
                if (left == 0) break;
                if (it.kind == .remove or !run.majors.contains(it.name)) continue;
                try side.append(a, try entry(x, run, it, 1, "◆", nw, sw));
                left -= 1;
            }
        } else {
            var i: usize = 0;
            var k = s.cur;
            while (k > 0 and i < slots) : (k -= 1) {
                const it = s.items.get(k) orelse continue;
                try side.append(a, try entry(x, run, it, @max(0.25, 1 - 0.2 * flt(i)), if (k == s.cur) "▸" else "·", nw, sw));
                i += 1;
            }
        }
        while (side.items.len < eh) try side.append(a, "");
        if (!final) side.items[eh - 1] = (try draw.bar(x, @max(8, @min(40, sw -| 7)), pct, tick))[1..];
        const g = try x.ridge();
        var out: List = .empty;
        try out.append(a, g);
        for (try draw.blade(x, large, frac, now, final), side.items[0..eh]) |b, r| try out.append(a, try fmt(a, "{s}  {s}    {s}" ++ reset, .{ g, b, r }));
        return out;
    }

    fn zeros(a: Allocator, v: usize, w: usize) Error![]const u8 {
        const s = try fmt(a, "{d}", .{v});
        const out = try a.alloc(u8, @max(w, s.len));
        @memset(out, '0');
        @memcpy(out[out.len - s.len ..], s);
        return out;
    }
};

// -- hooks ------------------------------------------------------------------

pub const Hooks = struct {
    pub const Hook = struct {
        i: usize,
        desc: []const u8,
        icon: []const u8,
        t0: f64,
        t1: ?f64 = null,
        usual: ?f64,
        failed: bool = false,
        last: []const u8 = "",
        msgs: std.ArrayList(struct { col: Rgb, s: []const u8 }) = .empty,
        snaps: List = .empty,
        modules: List = .empty,
        removing: bool = false,
        kernel: []const u8 = "",
        image: []const u8 = "",
        image_t0: f64 = 0,
        image_done: bool = false,
        seals: usize = 0,
        sealed: []const u8 = "",
        enrolled: bool = false,
    };

    t0: f64,
    pre: bool,
    n: usize = 0,
    failed: usize = 0,
    hooks: std.ArrayList(Hook) = .empty,

    fn feed(s: *Hooks, x: Ctx, run: *Run, seg: Seg, now: f64) Error!Take {
        const t = text.trim(seg.plain);
        if (t.len == 0) return .yes;
        if (std.mem.startsWith(u8, t, "::")) return .no;
        if (lines.bar(t) == null) if (lines.counter(t)) |c| {
            try s.close(x, run, now);
            const desc = try run.keep.dupe(u8, c.rest);
            s.n = @min(10_000, @max(s.n, c.n));
            const usual = if (run.sys) |sys| sys.hookSeconds(desc) else null;
            try s.hooks.append(run.keep, .{ .i = c.i, .desc = desc, .icon = icon(desc), .t0 = now, .usual = usual });
            if (try night.filmOf(x, run)) |m| try m.begin(run.keep, .{ .kind = .hook, .name = desc, .from = now, .usual = usual });
            return .yes;
        };
        if (s.hooks.items.len == 0) return .no;
        const h = &s.hooks.items[s.hooks.items.len - 1];
        if (!seg.eol()) {
            h.last = try run.keep.dupe(u8, t); // intermediate state of a hook's program
            return .yes;
        }
        // yay goes on building: the hooks are over
        if (h.i >= s.n and lines.makesPackage(t)) return .no;
        try output(x, run, h, try run.keep.dupe(u8, t), now);
        return .yes;
    }

    /// A snapshot is being taken right now.
    pub fn snapping(s: *const Hooks) bool {
        if (s.hooks.items.len == 0) return false;
        const h = s.hooks.items[s.hooks.items.len - 1];
        return h.t1 == null and std.mem.eql(u8, h.icon, "◎");
    }

    /// How far the hooks are, as far as anybody can tell.
    pub fn part(s: *const Hooks, now: f64) f64 {
        const n = @max(1, s.n, s.hooks.items.len);
        var done: f64 = 0;
        for (s.hooks.items) |h| done += if (h.t1 != null) 1 else if (h.usual) |u| @min(0.9, (now - h.t0) / @max(0.1, u)) else 0;
        return done / flt(n);
    }

    fn output(x: Ctx, run: *Run, h: *Hook, t: []const u8, now: f64) Error!void {
        const k = run.keep;
        if (std.mem.startsWith(u8, t, "==> dkms ")) {
            var it = std.mem.tokenizeScalar(u8, t[9..], ' ');
            const op = it.next() orelse "";
            var before: []const u8 = "";
            while (it.next()) |w| : (before = w) {
                if (!std.mem.eql(u8, w, "-k")) continue;
                const slash = std.mem.indexOfScalar(u8, before, '/') orelse break;
                h.kernel = it.next() orelse break;
                h.removing = std.mem.eql(u8, op, "remove");
                const name = before[0..slash];
                for (h.modules.items) |m| {
                    if (std.mem.eql(u8, m, name)) break;
                } else try h.modules.append(k, name);
                return;
            }
        }
        if (std.mem.startsWith(u8, t, "==> ")) { // "==> root: 2432"
            if (std.mem.indexOf(u8, t, ": ")) |c| {
                const nr = t[c + 2 ..];
                if (std.mem.indexOfScalar(u8, t[4..c], ' ') == null and nr.len > 0 and std.mem.indexOfNone(u8, nr, "0123456789") == null) {
                    try h.snaps.append(k, try fmt(k, "#{s} {s}", .{ nr, t[4..c] }));
                    return;
                }
            }
        }
        for ([_][]const u8{ "Building initramfs for", "==> Building image from preset" }) |p| {
            if (!std.mem.startsWith(u8, t, p)) continue;
            var it = std.mem.tokenizeAny(u8, t[p.len..], " :()'");
            const what = it.next() orelse break;
            h.image = if (it.next()) |v| try fmt(k, "{s} {s}", .{ what, v }) else what;
            h.image_t0 = now;
            return;
        }
        for ([_][]const u8{ "✓ Signed ", "File has already been signed ", "Signing " }) |p| {
            if (!std.mem.startsWith(u8, t, p)) continue;
            var it = std.mem.tokenizeScalar(u8, t[p.len..], ' ');
            h.seals += 1;
            h.sealed = std.fs.path.basename(it.next() orelse "");
            return;
        }
        if (text.has(t, "successfully enrolled")) {
            h.enrolled = true;
            return;
        }
        if (noise(t)) {
            if (h.image.len > 0 and std.mem.indexOf(u8, t, "initramfs") != null) h.image_done = true;
            return;
        }
        const bad = std.mem.startsWith(u8, t, "✗") or for ([_][]const u8{ "error", "fehler", "failed", "fehlgeschlagen" }) |w| {
            if (lines.hasWord(t, w)) break true;
        } else false;
        if (bad) h.failed = true else h.last = t;
        const warn = lines.hasWord(t, "warning") or lines.hasWord(t, "warnung");
        try h.msgs.append(k, .{ .col = if (bad) x.k.tones.failure else if (warn) x.k.tones.time else x.k.tones.faint, .s = t });
    }

    fn noise(t: []const u8) bool {
        if (std.mem.startsWith(u8, t, "+")) {
            const rest = std.mem.trimStart(u8, t, "+");
            if (rest.len > 0 and rest[0] == ' ') return true;
        }
        for ([_][]const u8{
            "==> depmod",              "Generating EFI bundles",                   "Copied: ",               "Updated: ",
            "Removed: ",               "Kopiert: ",                                "Aktualisiert: ",         "Entfernt: ",
            "==> Using configuration", "==> Starting build",                       "==> Running build hook", "==> Generating module dependencies",
            "==> Creating ",           "==> Initcpio image generation successful", "-> Running build hook",  "-> Early uncompressed",
            "-> -k ",                  "-> Generating module",
        }) |p| if (std.mem.startsWith(u8, t, p)) return true;
        return false;
    }

    fn icon(d: []const u8) []const u8 {
        const has = text.hasAny;
        if (has(d, &.{ "snapper", "snapshot" })) return "◎";
        if (has(d, &.{ "initramfs", "initcpio", "dracut", "ukify" })) return "◈";
        if (text.starts(d, "sign") or has(d, &.{ " sign", "sbctl", "secureboot", "secure boot", "secure-boot" })) return "⊙";
        if (has(d, &.{ "dkms", "module" })) return "⊞";
        if (has(d, &.{ "limine", "bootloader", "boot entr" }) or lines.hasWord(d, "efi")) return "△";
        if (has(d, &.{ "systemd", "daemon", "reload", "restart", "service", "udev", "sysusers", "tmpfiles", "sysctl", "binfmt", "hwdb", "catalog", "conditionneedsupdate" })) return "⏻";
        if (has(d, &.{ "backup", "dna", "sicherung" })) return "⇪";
        if (has(d, &.{ "rechte", "capab", "setcap", "permission" })) return "◆";
        if (has(d, &.{ "cache", "database", "icon", "mime", "font", "schema", "desktop", "appstream", "man", "texinfo", "info", "locale", "ldconfig", "iconv", "gio", "gdk", "gtk", "dconf", "vim" })) return "≡";
        return "◇";
    }

    /// Safety net mint, seals amber, kernel and boot violet, services accent, routine steel.
    fn tone(x: Ctx, ic: []const u8) Rgb {
        if (text.hasAny(ic, &.{ "◎", "⇪" })) return x.k.tones.ok;
        if (text.has(ic, "⊙")) return x.k.tones.time;
        if (text.hasAny(ic, &.{ "◈", "⊞", "△" })) return x.k.tones.info;
        return if (text.has(ic, "⏻")) x.k.tones.second else x.k.tones.dim;
    }

    fn close(s: *Hooks, x: Ctx, run: *Run, now: f64) Error!void {
        if (s.hooks.items.len == 0) return;
        const h = &s.hooks.items[s.hooks.items.len - 1];
        if (h.t1 != null) return;
        h.t1 = now;
        if (h.failed) s.failed += 1;
        if (run.film) |m| {
            if (h.failed) m.fail();
            m.rest(now);
        }
        var line: text.Buf = .empty;
        try text.clip(&line, x.a, try hookLine(x, h, now), x.cols -| 1);
        try run.note(line.items);
        for (h.msgs.items) |m| try run.note(try fmt(x.a, "       {f}{s}" ++ reset, .{ m.col, m.s }));
    }

    pub fn detail(x: Ctx, h: *const Hook) Error![]const u8 {
        const a = x.a;
        const dim = x.k.tones.dim;
        const val = x.k.tones.val;
        var bits: List = .empty;
        if (h.failed) try bits.append(a, try fmt(a, "{f}✗ {s}{f}", .{ x.k.tones.failure, x.t("failed", "fehlgeschlagen"), dim }));
        if (h.snaps.items.len > 0) try bits.append(a, try snapshots(x, h));
        if (h.modules.items.len > 0) try bits.append(a, try fmt(a, "{s} {s} {f}{s}{f}", .{
            try std.mem.join(a, ", ", h.modules.items),
            if (h.removing) x.t("← removed from", "← entfernt aus") else "→",
            val,
            h.kernel,
            dim,
        }));
        if (h.image.len > 0) try bits.append(a, try x.hl(h.image, dim, val));
        if (h.seals > 0 or h.enrolled) {
            const files = if (h.seals > 1) try fmt(a, " · {d} {s}", .{ h.seals, x.t("files", "Dateien") }) else "";
            try bits.append(a, try fmt(a, "{f}◉{f} {s}{s}", .{ x.k.tones.accent, dim, x.t("sealed", "versiegelt"), files }));
        }
        return std.mem.join(a, " · ", bits.items);
    }

    fn snapshots(x: Ctx, h: *const Hook) Error![]const u8 {
        return x.hl(try fmt(x.a, "{s} {s}", .{ x.t("Snapshot", "Schnappschuss"), try std.mem.join(x.a, ", ", h.snaps.items) }), x.k.tones.dim, x.k.tones.val);
    }

    fn hookLine(x: Ctx, h: *const Hook, now: f64) Error![]const u8 {
        const a = x.a;
        const final = h.t1 != null;
        const col = if (h.failed) x.k.tones.failure else if (final) tone(x, h.icon) else pulse(x.k.tones.accent, now);
        var desc = h.desc;
        while (true) desc = if (std.mem.endsWith(u8, desc, "…")) desc[0 .. desc.len - 3] else if (std.mem.endsWith(u8, desc, ".") or std.mem.endsWith(u8, desc, " ")) desc[0 .. desc.len - 1] else break;
        const secs = (h.t1 orelse now) - h.t0;
        const slow = if (secs < 5) x.k.tones.dim else text.shade(x.k.tones.time, if (secs < 15) 0.78 else 1.0); // long hooks stand out
        const det = if (final) try detail(x, h) else "";
        const took = if (secs >= 1) try fmt(a, " {f}· {f}{d:.0} s" ++ reset, .{ x.k.tones.faint, slow, text.halfEven(secs, 1) }) else "";
        const usual = @max(16, @min(@as(usize, if (x.k.theme == .mohawk_ii) 46 else 36), x.cols -| 53));
        // a longer name takes what the rest of the line leaves
        const free = x.cols -| (6 + text.width(took) + if (det.len > 0) text.width(det) + 2 else 0);
        return fmt(a, "   {f}{s}" ++ reset ++ " {f}{s}" ++ reset ++ "{s}{s}", .{
            col,
            h.icon,
            if (final) x.k.tones.ink else Rgb.white,
            try text.fitPad(a, desc, @max(usual, @min(text.count(desc), free))),
            if (det.len > 0) try fmt(a, "  {f}{s}" ++ reset, .{ x.k.tones.dim, det }) else "",
            took,
        });
    }

    fn scene(x: Ctx, h: *const Hook, now: f64) Error!?[]const u8 {
        const a = x.a;
        const c = x.k.tones;
        const el = now - h.t0;
        const clock = try text.mmss(a, el);
        const bw: usize = @max(10, @min(36, x.cols -| 45));
        const guess: ?f64 = if (h.usual) |u| @min(0.97, el / u) else null;
        if (h.seals > 0 or h.enrolled or text.starts(h.desc, "sign") or text.has(h.desc, " sign")) {
            const phase: usize = if (h.seals > 0) @min(3, h.seals) else text.idx(now * 5) % 3;
            const what = if (h.sealed.len > 0) try fmt(a, "{s} {s}", .{ h.sealed, x.t("signed", "signiert") }) else x.t("checking signatures", "Signaturen werden geprüft");
            return try fmt(a, "     {f}{s}" ++ reset ++ " {f}Secure Boot" ++ reset ++ " {f}· {s}" ++ reset, .{
                c.accent,
                ([4][]const u8{ "◌", "◔", "◕", "●" })[phase],
                c.ink,
                c.dim,
                what,
            });
        }
        if (h.image.len > 0 or text.hasAny(h.desc, &.{ "initramfs", "initcpio" })) {
            const frac: ?f64 = if (h.image_done) 1 else guess;
            const pct = if (h.image_done) x.t("done", "fertig") else if (frac) |f| try fmt(a, "~{d:>2} %", .{text.idx(f * 100)}) else "";
            const t = now - (if (h.image.len > 0) h.image_t0 else h.t0);
            return try fmt(a, "     {f}initramfs" ++ reset ++ " {f}· {s}" ++ reset ++ "  {s}  {f}{s} {s}" ++ reset, .{
                c.ink,
                c.dim,
                if (h.image.len > 0) h.image else x.t("building", "wird gebaut"),
                try draw.hairline(x, bw, frac, c.accent, t),
                c.faint,
                pct,
                clock,
            });
        }
        if (h.modules.items.len > 0) return try fmt(a, "     {f}DKMS · {s} → {s}" ++ reset ++ "  {s}  {f}{s}" ++ reset, .{
            c.dim, try std.mem.join(a, ", ", h.modules.items), h.kernel, try draw.hairline(x, bw, guess, c.second, el), c.faint, clock,
        });
        if (h.snaps.items.len > 0) return try fmt(a, "     {f}◎" ++ reset ++ " {s}" ++ reset, .{ c.ok, try snapshots(x, h) });
        if (el >= 1) if (guess) |f| return try fmt(a, "     {s}  {f}~{d} % {s}" ++ reset, .{ try draw.hairline(x, bw, f, c.second, 0), c.faint, text.idx(f * 100), clock });
        if (h.last.len > 0) return try fmt(a, "     {f}{s}" ++ reset, .{ c.faint, try text.fit(a, h.last, @max(10, x.cols -| 9)) });
        return null;
    }

    /// A chain of light, one link per hook.
    fn chain(s: *Hooks, x: Ctx, now: f64) Error![]const u8 {
        const c = x.c;
        const n = @max(1, s.n, s.hooks.items.len);
        var done: usize = 0;
        var b: text.Buf = .empty;
        try b.appendSlice(x.a, "   ");
        for (1..n + 1) |k| {
            const h: ?*const Hook = for (s.hooks.items) |*h| {
                if (h.i == k) break h;
            } else null;
            if (h == null) {
                try b.print(x.a, "{f}──", .{c.bridge});
            } else if (h.?.t1 == null) {
                try b.print(x.a, "{f}─{f}●", .{ c.accent, pulse(c.accent, now) });
            } else {
                done += 1;
                try b.print(x.a, "{f}──", .{if (h.?.failed) c.signal else c.ramp(0.25 + 0.5 * flt(k) / flt(n))});
            }
        }
        try b.print(x.a, reset ++ "  {f}{d}/{d}" ++ reset, .{ c.faint(), done, n });
        return b.items;
    }

    fn frame(s: *Hooks, x: Ctx, _: *Run, now: f64) Error!List {
        var out = try single(x, if (x.k.theme == .mohawk_ii) try s.chain(x, now) else try classic.hookChain(s, x, now));
        if (s.hooks.items.len == 0) return out;
        const h = &s.hooks.items[s.hooks.items.len - 1];
        if (h.t1 != null) return out;
        try out.append(x.a, try hookLine(x, h, now));
        if (try scene(x, h, now)) |line| try out.append(x.a, line);
        return out;
    }

    pub fn finish(s: *Hooks, x: Ctx, run: *Run, now: f64) Error!List {
        try s.close(x, run, now);
        const n = s.hooks.items.len;
        if (n == 0) return .empty;
        const c = x.k.tones;
        const what = if (s.pre) text.plural(n, x.t("pre hook", "Pre-Hook"), x.t("pre hooks", "Pre-Hooks")) else text.plural(n, x.t("hook", "Hook"), x.t("hooks", "Hooks"));
        const took = try fmt(x.a, "{d:.0} s", .{text.halfEven(now - s.t0, 1)});
        if (s.failed > 0) return single(x, try fmt(x.a, "   {f}✗" ++ reset ++ " {f}{d} {s} {d} {s} {s}" ++ reset ++ " {f}· {s} · {s}: {s}" ++ reset, .{
            c.failure, c.ink, s.failed, x.t("of", "von"), n, what, x.t("failed", "fehlgeschlagen"), c.dim, took, x.t("log", "Protokoll"), sysinfo.pacman_log,
        }));
        return single(x, try fmt(x.a, "   {f}✓" ++ reset ++ " {f}{d} {s}" ++ reset ++ " {s}" ++ reset, .{
            c.ok, c.ink, n, what, try x.hl(try fmt(x.a, "in {s}", .{took}), c.dim, c.val),
        }));
    }
};
