// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! Turns yay's output into the drawing of a theme while it runs.
//!
//! Input arrives in arbitrary pieces; output is a string to write to the
//! terminal. Lines nobody recognizes pass through byte for byte. The clock is a
//! parameter, so tests and the golden pictures run a whole update in milliseconds.

const std = @import("std");
const Allocator = std.mem.Allocator;
const text = @import("text.zig");
const lines = @import("lines.zig");
const draw = @import("draw.zig");
const stages = @import("stages.zig");
const kitty = @import("kitty.zig");
const sysinfo = @import("sysinfo.zig");
const report_mod = @import("report.zig");
const Roles = @import("ichor.zig").Roles;
const theme = @import("theme.zig");
const tube = @import("tube.zig");
const classic = @import("classic.zig");
const film = @import("film.zig");
const makepkg = @import("makepkg.zig");
const bars = @import("bars.zig");
const Sheet = @import("sprites.zig").Sheet;
const Lang = @import("lang.zig").Lang;
const Ctx = draw.Ctx;
const Seg = stages.Seg;
const Stage = stages.Stage;
const Error = text.Error;
const reset = text.reset;
const fmt = text.fmt;

pub const fps = 15;
/// How long a piece without line end may wait inside a stage before it counts as a question.
const prompt_grace = 0.35;
/// A line that is still without an end after this many bytes gets through as it comes.
const line_max = 64 * 1024;

pub const Features = struct {
    manifest: bool = true,
    download: bool = true,
    forge: bool = true,
    hooks: bool = true,

    pub fn any(f: Features) bool {
        return f.manifest or f.download or f.forge or f.hooks;
    }
};

pub const Options = struct {
    theme: theme.Theme = .mohawk_ii,
    roles: Roles = .{},
    palette: theme.Palette = .{},
    /// Pictures of the classic themes and the tube, in Kitty.
    sheet: ?*Sheet = null,
    /// The tube before and after a run.
    tube: bool = false,
    /// What the films do on top of their pictures.
    fx: film.Fx = .{},
    lang: Lang = .en,
    features: Features = .{},
    cols: usize = 100,
    rows: usize = 30,
    now: f64 = 0,
    sys: ?*sysinfo.Sys = null,
    /// Collects yay's side notes for a report at the end; null lets them pass.
    report: ?report_mod.End = null,
    /// Clickable names in the report.
    links: bool = false,
    /// Sees every segment before it is drawn. Tests use it to fail on purpose.
    probe: ?*const fn ([]const u8) Error!void = null,
};

const Plan = struct {
    head: lines.TableHead,
    raw: text.Buf = .empty,
    rows: std.ArrayList(lines.Row) = .empty,
    download: []const u8 = "",
    net: []const u8 = "",
    summed: bool = false,
};

/// A pager or an editor that yay has started: it says so when it comes and when it goes.
/// In between the terminal is its own, and what looks like a line of yay is the text of a file.
const Guest = struct {
    screen: bool = false,
    cursor_keys: bool = false,
    keypad: bool = false,

    fn here(g: Guest) bool {
        return g.screen or g.cursor_keys or g.keypad;
    }

    fn see(g: *Guest, seq: []const u8) void {
        if (std.mem.eql(u8, seq, "\x1b=")) g.keypad = true;
        if (std.mem.eql(u8, seq, "\x1b>")) g.keypad = false;
        if (seq.len < 5 or !std.mem.startsWith(u8, seq, "\x1b[?")) return;
        const on = switch (seq[seq.len - 1]) {
            'h' => true,
            'l' => false,
            else => return,
        };
        const mode = std.fmt.parseInt(u16, seq[3 .. seq.len - 1], 10) catch return;
        switch (mode) {
            1 => g.cursor_keys = on,
            47, 1047, 1049 => g.screen = on,
            else => {},
        }
    }

    fn comesWith(g: Guest, seq: []const u8) bool {
        var after = g;
        after.see(seq);
        return after.here();
    }

    /// Length of the sequence at the start of `s`, null while its end is missing.
    fn sequence(s: []const u8) ?usize {
        if (s.len < 2) return null;
        if (s[1] != '[') return if (s[1] == '=' or s[1] == '>') 2 else 1;
        for (s[2..], 3..) |ch, n| if (ch < 0x20 or ch > 0x3f) return n;
        return null;
    }
};

pub const Stream = struct {
    gpa: Allocator,
    /// Lives until the end of the run.
    keep: std.heap.ArenaAllocator,
    /// Lives until the next call.
    tmp: std.heap.ArenaAllocator,
    o: Options,
    px: ?*kitty.Pixels,
    forms: draw.Forms,
    kit: theme.Kit,
    run: stages.Run,
    out: text.Buf = .empty,
    pending: text.Buf = .empty,
    pending_at: f64 = 0,
    /// Beginning of a UTF-8 character whose rest has not arrived yet.
    carry: [4]u8 = undefined,
    carried: usize = 0,
    /// What earlier calls held back; valid even when the current one breaks off halfway.
    held_plan: []const u8 = "",
    held_notes: []const []const u8 = &.{},
    held_report: []const u8 = "",
    held_part: []const u8 = "",
    notes: report_mod.Notes = .{},
    plan: ?Plan = null,
    stage: ?Stage = null,
    drawn: usize = 0,
    last_draw: f64 = 0,
    dirty: bool = false,
    ticks: usize = 0,
    t0: f64,
    now: f64,
    phase: ?lines.Phase = null,
    detail: bool = false,
    blank: bool = false,
    /// Hooks are running, and what their programs print is no AUR build.
    hooking: bool = false,
    /// The cursor stands behind a question, sudo's for example, and its line has no end yet.
    asking: bool = false,
    /// Between "synchronizing" and the next phase: names of databases, and how far they are.
    syncing: bool = false,
    guest: Guest = .{},
    /// In the middle of a line that is too long to wait for its end.
    endless: bool = false,
    /// The tube lit up for this run, so it also goes dark.
    lit: bool = false,
    film: ?tube.Film = null,
    storm: ?Storm = null,
    bow: ?Bow = null,
    /// The next question is the one about the plan, and gets its pills.
    pills: bool = false,
    wiped: [48]u8 = undefined,
    /// Ctrl+C, or a no to yay's question: ending early is no failure then.
    called_off: bool = false,
    /// The run is one that can go wrong, and is allowed to say so.
    mortal: bool = false,
    pacnew: []const []const u8 = &.{},
    /// Drawing failed; whoever draws after the run should not.
    broken: bool = false,

    /// The opening of a film. What yay says meanwhile waits here.
    const Storm = struct { t0: f64, held: text.Buf = .empty, fed: f64, head: []const u8, drawn: usize = 0 };
    /// The finale, played over the last picture once yay is gone.
    const Bow = struct { forge: stages.Forge, t0: f64, end: f64, drawn: usize };

    pub fn create(gpa: Allocator, px: ?*kitty.Pixels, o: Options) Error!*Stream {
        const s = try gpa.create(Stream);
        s.* = .{
            .gpa = gpa,
            .keep = .init(gpa),
            .tmp = .init(gpa),
            .o = o,
            .px = px,
            .forms = .{ .gpa = gpa },
            .kit = .init(gpa, o.theme, o.palette, o.roles, o.sheet),
            .run = undefined,
            .t0 = o.now,
            .now = o.now,
        };
        s.run = .{ .t0 = o.now, .gpa = gpa, .keep = s.keep.allocator(), .sys = o.sys, .hooks = o.features.hooks };
        s.kit.fx = o.fx;
        if (o.sys) |sys| {
            s.kit.kernel = sys.kernel;
            s.kit.memory = sys.memory;
            s.kit.packages = sys.packages;
        }
        return s;
    }

    pub fn destroy(s: *Stream) void {
        if (s.stage) |*st| st.deinit();
        s.forms.deinit();
        s.kit.deinit();
        s.out.deinit(s.gpa);
        s.pending.deinit(s.gpa);
        s.keep.deinit();
        s.tmp.deinit();
        s.gpa.destroy(s);
    }

    pub fn resize(s: *Stream, cols: usize, rows: usize, cell: ?kitty.Cell) void {
        s.o.cols = @max(20, cols);
        s.o.rows = @max(4, rows);
        if (s.px) |px| px.cell = cell orelse px.cell;
        if (s.film) |*f| f.stop(); // it lies where nothing is any more
    }

    /// Milliseconds the caller may wait for new data before the next `tick`.
    pub fn patience(s: *const Stream) c_int {
        if (s.pending.items.len > 0 or s.film != null) return 15;
        if (s.storm != null) return 1000 / film.fps;
        return if (s.stage != null) @divTrunc(1000, s.pace()) else 100;
    }

    pub fn ctx(s: *Stream) Ctx {
        return .{
            .a = s.tmp.allocator(),
            .c = s.o.roles,
            .l = s.o.lang,
            .px = s.px,
            .cols = s.o.cols,
            .rows = s.o.rows,
            .forms = &s.forms,
            .k = &s.kit,
        };
    }

    /// Frames per second of a living block.
    fn pace(s: *const Stream) c_int {
        return if (film.plays(s.kit.theme)) film.fps else fps;
    }

    fn m2(s: *const Stream) bool {
        return s.kit.theme == .mohawk_ii;
    }

    fn begin(s: *Stream, now: f64) void {
        s.now = now;
        s.held_plan = if (s.plan) |p| p.raw.items else "";
        s.held_notes = s.run.commit.items;
        s.held_report = s.notes.raw.items;
        s.held_part = if (s.stage) |st| if (st == .make) st.make.part.items else "" else "";
        s.out.clearRetainingCapacity();
        _ = s.tmp.reset(.{ .retain_with_limit = 8 << 20 });
    }

    fn put(s: *Stream, bytes: []const u8) Error!void {
        try s.out.appendSlice(s.gpa, bytes);
    }

    // -- entry points; each returns what to write, valid until the next call --

    pub fn opening(s: *Stream, cmd: []const u8, full: bool, still: bool, now: f64) Error![]const u8 {
        s.begin(now);
        const x = s.ctx();
        const head = if (s.m2()) try draw.opening(x, cmd, if (full) s.o.sys else null, still) else try classic.banner(x, cmd);
        s.lit = full and s.o.tube;
        s.mortal = full;
        if (film.plays(s.kit.theme)) { // it has its own way to begin
            if (full and film.opens(x) > 0) {
                s.storm = .{ .t0 = now, .fed = now, .head = try s.keep.allocator().dupe(u8, head) };
                try s.pour();
            } else try s.put(head);
            return s.out.items;
        }
        const air: usize = if (std.mem.startsWith(u8, head, "\r\n")) 2 else 0;
        try s.put(head[0..air]);
        // the light ends up in the line of the last 30 days, or else in the sign in front
        const pulse = s.m2() and std.mem.count(u8, head[air..], "\r\n") > 1;
        if (s.lit) try s.play(.on, if (pulse) .{ .cols = s.o.cols, .line = 1.8, .from = 3, .to = 3 + sysinfo.days_shown } else .{ .cols = s.o.cols, .line = 0.5, .from = 0, .to = 3 });
        try s.put(head[air..]);
        return s.out.items;
    }

    /// Last line of a demo in a classic theme.
    pub fn demoDone(s: *Stream) Error![]const u8 {
        s.begin(s.now);
        if (!s.m2()) try s.put(try classic.demoDone(s.ctx()));
        return s.out.items;
    }

    pub fn feed(s: *Stream, bytes: []const u8, now: f64) Error![]const u8 {
        s.begin(now);
        if (s.storm) |*storm| {
            try storm.held.appendSlice(s.keep.allocator(), bytes);
            storm.fed = now;
            try s.pour();
        } else try s.take(bytes);
        return s.out.items;
    }

    /// The next picture of the storm, or its end: time is up, or somebody asks something.
    fn pour(s: *Stream) Error!void {
        const storm = &s.storm.?;
        const t = s.now - storm.t0;
        const open = storm.held.items.len > 0 and std.mem.indexOfScalar(u8, "\r\n", storm.held.items[storm.held.items.len - 1]) == null;
        if (t >= film.opens(s.ctx()) or open and s.now - storm.fed >= prompt_grace) return s.clearUp();
        const list = try film.opening(s.ctx(), t);
        try s.put("\x1b[?2026h\x1b[?25l");
        try s.wipe(storm.drawn);
        try s.block(list.items);
        try s.put("\x1b[?2026l");
        storm.drawn = list.items.len;
    }

    fn clearUp(s: *Stream) Error!void {
        const storm = s.storm orelse return;
        try s.wipe(storm.drawn);
        try s.put("\x1b[?25h");
        try s.put(storm.head);
        s.storm = null;
        try s.take(storm.held.items);
    }

    /// Up to the first of `n` lines, and everything from there on is gone.
    fn wipe(s: *Stream, n: usize) Error!void {
        try s.put("\r");
        if (n > 0) try s.put(try fmt(s.tmp.allocator(), "\x1b[{d}A", .{n}));
        try s.put("\x1b[J");
    }

    fn take(s: *Stream, bytes: []const u8) Error!void {
        const now = s.now;
        try s.pending.ensureUnusedCapacity(s.gpa, s.carried + bytes.len);
        s.pending.appendSliceAssumeCapacity(s.carry[0..s.carried]);
        s.pending.appendSliceAssumeCapacity(bytes);
        s.carried = openChar(s.pending.items);
        const whole = s.pending.items.len - s.carried;
        @memcpy(s.carry[0..s.carried], s.pending.items[whole..]);
        s.pending.shrinkRetainingCapacity(whole);
        const data = try s.tmp.allocator().dupe(u8, s.pending.items);
        var at: usize = 0;
        while (true) {
            if (s.guest.here()) {
                const esc = std.mem.indexOfScalarPos(u8, data, at, 0x1b) orelse data.len;
                try s.put(data[at..esc]);
                at = esc;
                const n = Guest.sequence(data[at..]) orelse break;
                try s.put(data[at..][0..n]);
                s.guest.see(data[at..][0..n]);
                at += n;
                continue;
            }
            if (s.endless) {
                const d = nextDelim(data, at) orelse {
                    const whole_part = at + settled(data[at..]);
                    try s.put(data[at..whole_part]);
                    at = whole_part;
                    break;
                };
                if (d.end == data.len and data[d.start] == '\r') { // may still become CRLF
                    try s.put(data[at..d.start]);
                    at = d.start;
                    break;
                }
                s.endless = false;
                const own = s.guest.comesWith(data[d.start..d.end]); // that is handled below
                try s.put(data[at..if (own) d.start else d.end]);
                at = if (own) d.start else d.end;
                continue;
            }
            const d = nextDelim(data, at) orelse break;
            const seq = data[d.start..d.end];
            if (s.guest.comesWith(seq)) {
                if (d.start > at) try s.route(data[at..d.start], "");
                try s.endPlan();
                try s.endStage();
                try s.put(s.hush()); // no frame may slip into what the guest draws
                try s.put(seq);
                s.guest.see(seq);
                at = d.end;
                continue;
            }
            // a lone CR at the very end may still become CRLF; progress must not wait for that
            if (d.end == data.len and std.mem.eql(u8, seq, "\r") and
                text.trim(data[at..d.start]).len > 0 and lines.bar(data[at..d.start]) == null) break;
            try s.route(data[at..d.start], seq);
            at = d.end;
        }
        var rest = data[at..];
        if (rest.len > 0 and s.plan == null and !s.guest.here() and lines.bar(try text.plain(s.tmp.allocator(), rest)) != null) {
            try s.route(rest, "");
            rest = "";
        }
        if (rest.len > line_max and !s.guest.here()) {
            try s.endPlan();
            try s.endStage();
            const n = settled(rest);
            try s.put(rest[0..n]);
            rest = rest[n..];
            s.endless = true;
            s.blank = false;
            s.detail = false;
        }
        if (s.stage != null) try s.show();
        try s.roll();
        // only now is everything drawn that `rescue` would otherwise have to show
        s.pending.clearRetainingCapacity();
        s.pending.appendSliceAssumeCapacity(rest);
        if (rest.len > 0) s.pending_at = now;
    }

    /// No new data: release a held piece if it is a question, and keep the stage moving.
    pub fn tick(s: *Stream, now: f64) Error![]const u8 {
        s.begin(now);
        if (s.storm != null) {
            try s.pour();
            return s.out.items;
        }
        if (try s.flushPending(false)) s.pending.clearRetainingCapacity();
        if (s.stage) |st| if (s.dirty or st.animating() or s.run.commit.items.len > 0) try s.show();
        try s.roll();
        return s.out.items;
    }

    pub fn finish(s: *Stream, now: f64) Error![]const u8 {
        s.begin(now);
        try s.clearUp();
        try s.pending.appendSlice(s.gpa, s.carry[0..s.carried]);
        s.carried = 0;
        if (try s.flushPending(true)) s.pending.clearRetainingCapacity();
        try s.endPlan();
        if (!try s.beginBow()) try s.endStage();
        return s.out.items;
    }

    /// Instead of the last picture of a stage the first one of its finale. `encore` has the rest.
    fn beginBow(s: *Stream) Error!bool {
        const st = s.stage orelse return false;
        if (st != .forge or !st.forge.complete()) return false;
        const x = s.ctx();
        const end = film.finale(x, &st.forge, &s.run);
        if (end == 0) return false;
        if ((film.rows(x) orelse return false) + 4 > s.o.rows) return false;
        var f = st.forge;
        if (f.after) |*hooks| {
            const said = try hooks.finish(x, &s.run, s.now);
            if (hooks.failed > 0) for (said.items) |l| try s.run.note(l);
        }
        try f.join(&s.run);
        s.stage = null;
        const list = try film.forge(&f, x, &s.run, s.now, 0);
        try s.put("\x1b[?2026h");
        try s.above();
        try s.block(list.items);
        try s.put("\x1b[?25h\x1b[?2026l");
        s.drawn = 0;
        s.bow = .{ .forge = f, .t0 = s.now, .end = end, .drawn = list.items.len };
        return true;
    }

    /// The next picture of the finale, null when it is over. After a failure the last one comes
    /// at once, and if somebody is in a hurry, as soon as the rabbit is in its hole.
    pub fn encore(s: *Stream, code: u8, now: f64, hurry: bool) Error!?[]const u8 {
        const b = if (s.bow) |*b| b else return null;
        s.begin(now);
        const t = now - b.t0;
        const over = code != 0 or t >= b.end or hurry and t >= film.landing(s.ctx());
        const taken = b.forge.t0;
        b.forge.t0 = taken + t; // the run is over, its clock stands
        const list = try film.forge(&b.forge, s.ctx(), &s.run, now, if (over) 1e3 else t);
        b.forge.t0 = taken;
        try s.put("\x1b[?2026h\x1b[?25l");
        try s.wipe(b.drawn);
        try s.block(list.items);
        try s.put(if (over) "\x1b[?25h\x1b[?2026l" else "\x1b[?2026l");
        b.drawn = list.items.len;
        if (over) s.bow = null;
        return s.out.items;
    }

    /// The closing line, once yay's exit status is known.
    pub fn close(s: *Stream, code: u8, now: f64) Error![]const u8 {
        s.begin(now);
        if (s.o.probe) |look| try look("the curtain");
        try s.closing(code);
        return s.out.items;
    }

    /// Comes after `finish`, on its own because looking at the system takes a moment.
    pub fn report(s: *Stream, now: f64) Error![]const u8 {
        s.begin(now);
        s.pacnew = s.notes.pacnew.items;
        const end = s.o.report orelse return "";
        const a = s.tmp.allocator();
        const list = try report_mod.atEnd(.{
            .a = a,
            .c = s.kit.tones,
            .l = s.o.lang,
            .width = @max(40, s.o.cols -| 1),
            .links = s.o.links,
            .today = sysinfo.today() orelse 0,
        }, &s.notes, end);
        for (list) |l| {
            try text.clip(&s.out, s.gpa, l, s.o.cols -| 1);
            try s.put(reset ++ "\r\n");
        }
        s.notes = .{};
        return s.out.items;
    }

    /// After a failure in any call: everything not shown yet, in the original.
    /// Nothing of the failed call has reached the terminal, so nothing appears twice.
    pub fn rescue(s: *Stream, write: *const fn ([]const u8) void) void {
        write(s.hush());
        write("\x1b[?2026l" ++ reset ++ "\x1b[?25h");
        if (s.stage != null or s.drawn > 0) write("\r\n");
        for (s.held_notes) |l| {
            write(l);
            write(reset ++ "\r\n");
        }
        if (s.storm) |storm| write(storm.held.items);
        write(s.held_plan);
        write(s.held_report);
        write(s.held_part);
        write(s.pending.items);
        write(s.carry[0..s.carried]);
    }

    // -- the tube -----------------------------------------------------------

    /// Starts a film at the cursor, if there are pictures and room for it.
    fn play(s: *Stream, kind: tube.Kind, place: tube.Film.Place) Error!void {
        const px = s.px orelse return;
        var c = s.o.roles;
        if (!s.m2()) {
            c.accent = s.kit.p.cyan;
            c.signal = s.kit.p.pink;
        }
        s.film = try .init(s.keep.allocator(), px, c, kind, place, s.o.rows, s.now);
        if (s.film) |*f| try s.put(try f.more(s.tmp.allocator(), px, s.now, if (kind == .on) 6 else 8));
    }

    /// Hands over the next frames, and clears up after the last one.
    fn roll(s: *Stream) Error!void {
        const f = if (s.film) |*f| f else return;
        if (s.asking) f.hurry();
        if (f.over(s.now)) return s.put(s.hush());
        try s.put(try f.more(s.tmp.allocator(), s.px.?, s.now, 2));
    }

    /// Takes the film off the screen at once. Leaves what the last call returned alone.
    pub fn hush(s: *Stream) []const u8 {
        const f = s.film orelse return "";
        s.film = null;
        return f.wipe(&s.wiped);
    }

    // -- splitting ----------------------------------------------------------

    /// Length of an unfinished UTF-8 character at the end.
    fn openChar(s: []const u8) usize {
        for (1..@min(4, s.len + 1)) |back| {
            const b = s[s.len - back];
            if (b & 0xC0 == 0x80) continue;
            const n = std.unicode.utf8ByteSequenceLength(b) catch return 0;
            return if (back < n) back else 0;
        }
        return 0;
    }

    /// How much of `s` can go without tearing a CRLF or a sequence at its end apart.
    fn settled(s: []const u8) usize {
        if (std.mem.endsWith(u8, s, "\r")) return s.len - 1;
        const from = s.len -| 32;
        const esc = from + (std.mem.lastIndexOfScalar(u8, s[from..], 0x1b) orelse return s.len);
        return if (Guest.sequence(s[esc..]) == null) esc else s.len;
    }

    const Span = struct { start: usize, end: usize };

    /// Line ends, CR, cursor movement, erasing and mode switches separate segments.
    fn nextDelim(s: []const u8, from: usize) ?Span {
        var i = from;
        while (i < s.len) : (i += 1) switch (s[i]) {
            '\n' => return .{ .start = i, .end = i + 1 },
            '\r' => return .{ .start = i, .end = if (i + 1 < s.len and s[i + 1] == '\n') i + 2 else i + 1 },
            0x1b => {
                if (i + 2 >= s.len or s[i + 1] != '[') continue;
                var k = i + 2;
                const mode = s[k] == '?';
                if (mode) k += 1;
                while (k < s.len and std.ascii.isDigit(s[k])) k += 1;
                if (k >= s.len) continue;
                if (if (mode) s[k] == 'h' or s[k] == 'l' else std.mem.indexOfScalar(u8, "ABCDEFGHJK", s[k]) != null) return .{ .start = i, .end = k + 1 };
            },
            else => {},
        };
        return null;
    }

    /// True when the held piece is done with. The caller drops it, so that a failure in here can still show it.
    fn flushPending(s: *Stream, force: bool) Error!bool {
        if (s.pending.items.len == 0) return false;
        if (s.guest.here() or s.endless) {
            if (std.mem.endsWith(u8, s.pending.items, "\r")) s.endless = false;
            try s.put(s.pending.items);
            return true;
        }
        const a = s.tmp.allocator();
        const seg = try a.dupe(u8, s.pending.items);
        const plain = try text.plain(a, seg);
        if (s.stage) |*st| if (st.* == .make and !force) {
            if (seg[seg.len - 1] == '\r') {
                try s.route(seg[0 .. seg.len - 1], "\r");
                return true;
            }
            if (lines.fetch(plain) != null or !lines.asks(plain)) { // a compiler takes its time, that is no question
                try st.make.look(s.ctx(), &s.run, plain);
                return false;
            }
        };
        if (s.plan != null or s.stage != null) {
            const hint = s.plan != null and (std.mem.indexOfScalar(u8, plain, '?') != null or lines.yesNo(plain) != null or std.mem.startsWith(u8, text.trim(plain), "::"));
            if (!force and !hint and s.now - s.pending_at < prompt_grace) return false;
            try s.endPlan();
            try s.endStage();
        }
        if (s.o.probe) |look| try look(seg);
        if (seg[seg.len - 1] == '\r') {
            try s.route(seg[0 .. seg.len - 1], "\r");
            return true;
        }
        if (lines.bar(plain)) |b| {
            try s.progress(plain, b);
            return true;
        }
        // a finished yes/no question becomes phase ASK, anything else stays raw
        const t = std.mem.trimStart(u8, plain, " ");
        if (std.mem.startsWith(u8, t, ":: ")) if (lines.yesNo(t)) |end| if (text.trim(t[end..]).len == 0 and s.m2()) {
            try s.header(.ASK, text.trim(t[2..end]));
            try s.put(t[end..]);
            s.asking = true;
            return true;
        };
        if (s.kit.theme == .crt84 and std.mem.startsWith(u8, t, ":: ")) if (lines.yesNo(t)) |end| if (text.trim(t[end..]).len == 0) {
            try s.put(try classic.asked(s.ctx(), text.trim(t[2..end])));
            try s.put(t[end..]);
            s.asking = true;
            return true;
        };
        if (s.pills and lines.yesNo(t) != null) {
            s.pills = false;
            try s.put(try @import("matrix.zig").pills(s.ctx()));
            try s.put("\r\n");
        }
        try s.put(seg);
        s.asking = true;
        return true;
    }

    // -- routing ------------------------------------------------------------

    fn route(s: *Stream, raw: []const u8, delim: []const u8) Error!void {
        if (s.o.probe) |look| try look(raw);
        const seg: Seg = .{ .raw = raw, .plain = try text.plain(s.tmp.allocator(), raw), .delim = delim };
        defer if (seg.eol()) {
            s.asking = false;
        };
        if (seg.eol() and (s.asking or lines.yesNo(seg.plain) != null)) s.called_off = lines.isNo(seg.plain);
        if (s.o.report != null and seg.eol()) try s.notes.see(s.keep.allocator(), text.trim(seg.plain));
        if (s.plan != null) {
            if (try s.planTakes(seg)) return;
            try s.endPlan();
        }
        if (s.stage) |*st| {
            switch (try st.feed(s.ctx(), &s.run, seg, s.now)) {
                .yes => {
                    s.dirty = true;
                    return;
                },
                .note => {
                    s.dirty = true;
                    return s.run.note(try s.captured(seg));
                },
                .no => if (!lines.makesPackage(text.trim(seg.plain)) or !try s.shelve()) try s.endStage(),
            }
        }
        try s.normal(seg);
    }

    /// The styled form of a line, taken back out of the output.
    fn captured(s: *Stream, seg: Seg) Error![]const u8 {
        const from = s.out.items.len;
        try s.line(seg);
        const copy = try s.tmp.allocator().dupe(u8, s.out.items[from..]);
        s.out.shrinkRetainingCapacity(from);
        return copy;
    }

    fn normal(s: *Stream, seg: Seg) Error!void {
        const t = text.trim(seg.plain);
        const f = s.o.features;
        if (s.o.report != null and seg.eol() and try s.notes.take(s.keep.allocator(), t, &.{ seg.raw, seg.delim })) return;
        if (seg.eol() and f.manifest) if (lines.tableHead(std.mem.trimEnd(u8, seg.plain, " "))) |h| {
            var p: Plan = .{ .head = h };
            try p.raw.appendSlice(s.keep.allocator(), seg.raw);
            try p.raw.appendSlice(s.keep.allocator(), seg.delim);
            s.plan = p;
            return;
        };
        if (f.download and s.kit.theme.paints()) if (lines.op(seg.plain)) |op| if (op.kind == null) {
            try s.header(.VERIFY, s.ctx().t("Checking packages …", "Pakete werden geprüft …"));
            try s.put("\r\n");
            s.enter(.{ .checks = .{} });
            _ = try s.stage.?.feed(s.ctx(), &s.run, seg, s.now);
            s.dirty = true;
            return;
        };
        if (seg.eol() and f.any()) if (lines.step(t)) |step| {
            const going = s.run.job != null and !s.hooking and std.mem.startsWith(u8, t, "==>");
            if (step.what == .making or going) {
                s.hooking = false;
                s.enter(.{ .make = if (step.what == .making) try .begin(&s.run, step.name, s.now) else .again(s.run.job.?) });
                if (s.m2()) {
                    s.phase = .AUR;
                    s.stage.?.make.air = !s.blank;
                    s.blank = false;
                }
                _ = try s.stage.?.feed(s.ctx(), &s.run, seg, s.now);
                return;
            }
        };
        try s.line(seg);
        try s.put(seg.delim);
        if (!seg.eol() or !std.mem.startsWith(u8, t, "::")) return;
        const body = text.trim(t[2..]);
        if (f.download and lines.isRetrieve(body)) {
            s.enter(.{ .download = .init(s.gpa, s.now) });
        } else if (f.forge and lines.isProcessing(body)) {
            s.enter(.{ .forge = .{ .t0 = s.now } });
        } else if (f.hooks and lines.isHooks(body)) {
            s.enter(.{ .hooks = .{ .t0 = s.now, .pre = text.has(body, "pre-transaction") } });
        }
    }

    fn enter(s: *Stream, st: Stage) void {
        s.stage = st;
        s.drawn = 0;
        s.last_draw = s.now - 1;
        s.dirty = true;
    }

    // -- single lines -------------------------------------------------------

    fn line(s: *Stream, seg: Seg) Error!void {
        if (lines.bar(seg.plain)) |b| {
            if (lines.op(seg.plain)) |op| try s.run.count(op);
            return s.progress(seg.plain, b);
        }
        // pacman ends " core is up to date" by erasing the rest of the line
        const fresh = lines.isFresh(seg.plain);
        if (fresh) s.run.fresh += 1;
        if (!seg.eol()) return if (fresh) s.margin(seg, text.trim(seg.plain)) else s.put(seg.raw);
        const t = text.trim(seg.plain);
        if (t.len == 0) {
            s.detail = false;
            if (s.phase == null or s.asking or !s.m2()) return s.put(seg.raw); // the end of an answer is no blank line
            s.blank = true;
            return s.put(try s.ctx().ridge());
        }
        if (lines.isNothing(t)) s.run.nothing = true;
        if (lines.trouble(seg.plain)) |why| s.run.trouble = why;
        if (std.mem.startsWith(u8, t, "::")) {
            const body = text.trim(t[2..]);
            const ask = std.mem.indexOfScalar(u8, body, '?') != null or lines.yesNo(body) != null;
            if (ask and !s.m2()) return s.put(try classic.asked(s.ctx(), body));
            return s.header(if (ask) .ASK else lines.phaseOf(body), body);
        }
        if (std.mem.startsWith(u8, t, "==>")) {
            const body = text.trim(t[3..]);
            if (text.hasAny(body, &.{ "fehler", "error" })) return s.header(.ERR, body);
            if (s.hooking and !lines.makesPackage(t)) return s.margin(seg, t); // snapper, DKMS, mkinitcpio
            return s.header(.AUR, body);
        }
        if (!s.m2() and (lines.isError(t) or lines.isWarning(t))) return s.put(try classic.alert(s.ctx(), if (lines.isError(t)) .ERR else .WARN, t));
        if (lines.isError(t)) return s.header(.ERR, t);
        if (lines.isWarning(t)) return s.header(.WARN, t);
        try s.margin(seg, t);
    }

    fn clock(s: *Stream) Error![]const u8 {
        const a = s.tmp.allocator();
        return fmt(a, "T+{s}", .{try text.mmss(a, s.now - s.t0)});
    }

    fn header(s: *Stream, p: lines.Phase, body: []const u8) Error!void {
        const x = s.ctx();
        if (p != .WARN and p != .ERR) {
            s.hooking = p == .HOOKS;
            s.syncing = p == .SYNC;
        }
        if (!s.m2()) return s.put(try classic.phaseLine(x, p, body));
        if (p == .WARN or p == .ERR) { // interjections do not interrupt the phase
            if (s.phase == null) s.phase = p;
            return s.put(try draw.phaseLine(x, p, body, .{}));
        }
        const again = s.phase == p;
        s.phase = p;
        const air = !s.blank and !again;
        s.blank = false;
        if (air) {
            try s.put(try x.ridge());
            try s.put("\r\n");
        }
        try s.put(try draw.phaseLine(x, p, body, if (again) .{ .again = true } else .{ .clock = if (p == .ASK) "" else try s.clock(), .width = x.width() }));
    }

    /// Hangs pacman's own side notes on the ridge. Everything unknown stays as it is.
    fn margin(s: *Stream, seg: Seg, t: []const u8) Error!void {
        const hangs = !s.m2() and classic.column(s.kit.theme) != null;
        if (!hangs and (s.phase == null or !s.m2())) return s.put(seg.raw);
        s.blank = false;
        const optional = text.startsAny(t, &.{ "optionale abhängigkeiten für", "optional dependencies for" });
        const head = optional or text.startsAny(t, &.{
            "abhängigkeiten werden aufgelöst",
            "nach in konflikt",
            "abhängigkeiten werden geprüft",
            "resolving dependencies",
            "looking for conflicting",
            "checking dependencies",
            "pakete werden geladen",
            "loading packages",
        }) or lines.isFresh(seg.plain) or lines.isNothing(t) or s.syncing and isName(seg.plain);
        if (!head and !(s.detail and std.mem.startsWith(u8, seg.plain, "    "))) {
            s.detail = false;
            return s.put(seg.raw);
        }
        if (optional) s.detail = true;
        if (hangs) return s.aside(seg, if (head) 0 else 2);
        const x = s.ctx();
        const out = try fmt(x.a, "{s}  {s}  {s}{f}{s}" ++ reset, .{
            try x.ridge(), try text.spaces(x.a, draw.pad), if (head) "" else "  ", if (head) x.c.text_dim else x.c.faint(), t,
        });
        try s.put(if (text.width(out) < x.cols) out else seg.raw);
    }

    /// " core": a database whose turn has not come yet.
    fn isName(plain: []const u8) bool {
        const t = std.mem.trimEnd(u8, plain, " ");
        return t.len > 1 and t[0] == ' ' and std.mem.indexOfScalar(u8, t[1..], ' ') == null;
    }

    /// The same below the words of the phases, for the themes that have a column for them.
    fn aside(s: *Stream, seg: Seg, deeper: usize) Error!void {
        const x = s.ctx();
        const t = text.trim(seg.plain);
        const at = classic.column(s.kit.theme).? + deeper;
        if (at + text.width(t) >= x.cols) return s.put(seg.raw);
        try s.put(try fmt(x.a, "{s}{f}{s}" ++ reset, .{ try text.spaces(x.a, at), if (deeper == 0) x.k.tones.dim else x.k.tones.faint, t }));
    }

    /// A single progress bar in place, exactly as wide as pacman's.
    fn progress(s: *Stream, plain: []const u8, b: lines.Bar) Error!void {
        const x = s.ctx();
        s.run.moved = true;
        const before = plain[0..b.start];
        if (!s.m2()) {
            // the bar pays for the way to the column, so that the line stays as wide as it was
            const way = if (s.syncing) (classic.column(x.k.theme) orelse 1) - 1 else 0;
            const cells = if (b.cells >= way + 10) b.cells - way else b.cells;
            try s.put(try text.spaces(x.a, b.cells - cells));
            try s.put(try classic.barPrefix(x, before));
            try s.put(try bars.bar(x.a, x.k, cells, b.pct, classic.itemKey(before)));
            return s.put(plain[b.end..]);
        }
        s.ticks += 1;
        // " core      142,1 KiB": two fill characters make room for the ridge
        const name = if (before.len > 1 and before[0] == ' ' and before[1] != ' ') std.mem.indexOfScalarPos(u8, before, 1, ' ') else null;
        if (s.phase != null and name != null and std.mem.startsWith(u8, before[name.?..], "   ")) {
            try s.put(try fmt(x.a, "{s}  {f}{s} {s}" ++ reset, .{ try x.ridge(), x.c.text, before[1..name.?], try x.hl(before[name.? + 3 ..], x.c.faint(), x.c.text_dim) }));
        } else {
            const split = if (lines.counter(before)) |c| @intFromPtr(c.rest.ptr) - @intFromPtr(before.ptr) else 0;
            try s.put(try fmt(x.a, "{f}{s}{f}{s}" ++ reset, .{ x.c.faint(), before[0..split], x.c.text, before[split..] }));
        }
        try s.put(try draw.bar(x, b.cells, b.pct, s.ticks));
        try s.put(plain[b.end..]);
    }

    // -- package table ------------------------------------------------------

    fn planTakes(s: *Stream, seg: Seg) Error!bool {
        const p = &s.plan.?;
        const t = text.trim(seg.plain);
        if (!seg.eol()) return t.len == 0;
        const k = s.keep.allocator();
        if (t.len > 0) {
            const plain = try k.dupe(u8, seg.plain);
            if (lines.summary(text.trim(plain))) |sum| {
                p.summed = true;
                switch (sum.kind) {
                    .download => p.download = sum.value,
                    .net => p.net = sum.value,
                    .other => {},
                }
            } else {
                if (p.summed) return false;
                try p.rows.append(k, lines.tableRow(std.mem.trimEnd(u8, plain, " "), p.head) orelse return false);
            }
        }
        try p.raw.appendSlice(k, seg.raw);
        try p.raw.appendSlice(k, seg.delim);
        return true;
    }

    fn endPlan(s: *Stream) Error!void {
        const p = s.plan orelse return;
        s.plan = null;
        if (p.rows.items.len == 0) return s.put(p.raw.items);
        s.run.download = p.download;
        s.pills = s.kit.theme == .matrix and s.kit.fx.matrix.pills;
        const k = s.keep.allocator();
        for (p.rows.items) |r| {
            try s.run.versions.put(k, r.name, .{ r.old, r.new });
            const bytes = text.sizeField(r.dl);
            if (bytes > 0) try s.run.sizes.put(k, r.name, bytes);
            if (r.new.len > 0 and lines.jump(r.old, r.new).size == .major) try s.run.majors.put(k, r.name, {});
        }
        if (!s.m2()) return s.block((try classic.manifest(s.ctx(), p.rows.items, p.download, p.net)).items);
        const list = try draw.manifest(s.ctx(), p.rows.items, p.download, p.net, try s.clock());
        try s.block(list.items[@intFromBool(s.blank)..]);
        s.phase = .PLAN;
        s.blank = false;
    }

    // -- drawing ------------------------------------------------------------

    /// Lines that must not wrap.
    fn block(s: *Stream, list: []const []const u8) Error!void {
        const x = s.ctx();
        for (list) |l| {
            try text.clip(&s.out, s.gpa, if (s.m2()) try draw.onRidge(x, l) else l, s.o.cols -| 1);
            try s.put(reset ++ "\r\n");
        }
    }

    /// Prints finished lines for good and clears the way for the block.
    fn above(s: *Stream) Error!void {
        const x = s.ctx();
        try s.put("\r");
        if (s.drawn > 0) try s.put(try fmt(x.a, "\x1b[{d}A", .{s.drawn}));
        try s.put("\x1b[J");
        for (s.run.commit.items) |l| {
            try s.put(if (s.m2()) try draw.onRidge(x, l) else l);
            try s.put(reset ++ "\r\n");
        }
        s.run.commit.clearRetainingCapacity();
    }

    fn show(s: *Stream) Error!void {
        const st = &(s.stage orelse return);
        // at the faster pace a poll that comes back a hair early must not cost a picture
        const least = if (film.plays(s.kit.theme)) 0.95 / @as(f64, film.fps) else 1.0 / @as(f64, fps);
        if (s.run.commit.items.len == 0 and s.now - s.last_draw < least) return;
        const list = try st.frame(s.ctx(), &s.run, s.now);
        const room = @max(3, s.o.rows -| 3);
        const cut = list.items.len -| room;
        try s.put("\x1b[?2026h\x1b[?25l");
        try s.above();
        for (list.items[0..cut]) |l| try text.clip(&s.out, s.gpa, try uploads(s.tmp.allocator(), l), 0); // images from hidden lines still have to arrive
        try s.block(list.items[cut..]);
        try s.put("\x1b[?2026l");
        s.drawn = list.items.len - cut;
        s.last_draw = s.now;
        s.dirty = false;
    }

    fn uploads(a: Allocator, l: []const u8) Error![]const u8 {
        var out: text.Buf = .empty;
        var i: usize = 0;
        while (std.mem.indexOfPos(u8, l, i, "\x1b_G")) |at| {
            i = at + text.escLen(l[at..]);
            try out.appendSlice(a, l[at..i]);
        }
        return out.items;
    }

    fn endStage(s: *Stream) Error!void {
        var st = s.stage orelse return;
        s.stage = null;
        defer st.deinit();
        try s.settle(try st.finish(s.ctx(), &s.run, s.now));
    }

    /// A build comes after an installation: false if that ends with its picture all the same.
    fn shelve(s: *Stream) Error!bool {
        var st = s.stage orelse return false;
        if (st != .forge) return false;
        const list = try st.forge.brief(s.ctx(), &s.run, s.now) orelse return false;
        s.stage = null;
        try s.settle(list);
        return true;
    }

    /// The last picture of a stage, which stays.
    fn settle(s: *Stream, list: draw.List) Error!void {
        try s.put("\x1b[?2026h");
        try s.above();
        try s.block(list.items);
        try s.put("\x1b[?25h\x1b[?2026l");
        s.drawn = 0;
    }

    /// The kernel, or else what the base system cannot swap while it runs.
    fn rebootFor(s: *const Stream) ?[]const u8 {
        for ([_]*const fn ([]const u8) bool{ &lines.isKernel, &lines.isCore }) |wanted|
            for ([_]lines.Kind{ .upgrade, .install, .reinstall, .downgrade }) |k|
                for (s.run.ops.get(k).items) |name| if (wanted(name)) return name;
        return null;
    }

    fn closing(s: *Stream, code: u8) Error!void {
        const lit = s.lit;
        const x = s.ctx();
        const why = tube.alarm(s.run.trouble);
        const grave = if (s.mortal and code != 0 and !s.called_off) try film.grave(x, try fmt(x.a, "{s} · {s}", .{ why.head, why.line })) else null;
        s.mortal = false;
        if (s.phase == null and !lit and grave == null) return;
        s.phase = null;
        s.lit = false;
        const c = s.kit.tones;
        const ridge = if (s.m2()) try x.ridge() else "";
        const n = s.run.changed.count();
        const gone = s.run.removed.count();
        const idle = s.run.nothing and n + gone == 0;
        const lost = lit and code != 0 and !s.called_off and grave == null;
        var b: text.Buf = .empty;
        try b.appendSlice(x.a, try text.mmss(x.a, s.now - s.t0));
        if (lost) {
            b = .fromOwnedSlice(@constCast(try x.hl(b.items, c.dim, c.val)));
            try b.print(x.a, " · {f}SIGNAL LOST" ++ reset ++ "{s}", .{ c.signal, try x.hl(try fmt(x.a, " · exit {d}", .{code}), c.dim, c.val) });
        } else {
            if (n > 0) try b.print(x.a, " · {d} {s}", .{ n, text.plural(n, x.t("package", "Paket"), x.t("packages", "Pakete")) });
            if (gone > 0) try b.print(x.a, " · {d} {s}", .{ gone, x.t("removed", "entfernt") });
            if (lit and n > 0 and s.run.download.len > 0) try b.print(x.a, " · {s}", .{s.run.download});
            if (lit) if (s.rebootFor()) |name| try b.print(x.a, " · {s}: {s}", .{ x.t("reboot", "Neustart"), name });
            if ((lit or grave != null) and code != 0) try b.print(x.a, " · exit {d}", .{code});
        }
        if (s.m2()) try s.put(try fmt(x.a, "{s}\r\n", .{ridge}));
        if (grave) |list| for (list.items) |l| try s.put(try fmt(x.a, "{s}\r\n", .{l}));
        const card = lit and (lost or idle and code == 0) and s.px != null;
        if (card) {
            const q = if (lost) tube.alarm(s.run.trouble) else try tube.quip(x.a, s.run.fresh > 0 and !s.run.moved, if (s.o.sys) |sys| sys.packages else 0, if (sysinfo.localTime()) |t| @intCast(t.hour) else null);
            const from: usize = if (s.m2()) 2 else 3;
            // the big picture collapses into the closing line and hides the card until then
            if (lost) try s.play(.lost, .{ .cols = s.o.cols, .line = tube.card_rows + 0.5, .from = 3.5, .to = 3.5, .hides = from + tube.card_cols + 5 + @max(q.head.len, q.line.len) });
            for (try tube.card(x.a, s.px.?, s.o.roles, if (!lost) .idle else if (s.film != null) .after else .lost), [tube.card_rows][]const u8{ "", q.head, q.line, "" }, 0..) |pic, said, row| try s.put(try fmt(x.a, "{s}{s}{s}   {f}{s}" ++ reset ++ "\r\n", .{
                ridge, try text.spaces(x.a, from), pic, if (row == 1) c.ink else c.dim, said,
            }));
        } else if (idle) try b.print(x.a, " · {s}", .{x.t("nothing to do", "nichts zu tun")});
        if (lit and !card and (lost or !film.plays(s.kit.theme))) try s.play(if (lost) .lost else .off, .{ .cols = s.o.cols, .line = 0.5, .from = 3.5, .to = 3.5 });
        try s.put(try fmt(x.a, "{f}╰──" ++ reset ++ "{f}●" ++ reset ++ " {s}" ++ reset, .{ c.frame, c.accent, if (lost) b.items else try x.hl(b.items, c.dim, c.val) }));
        const rest = x.width() -| 6 -| text.width(b.items);
        if (lit and rest > 3) if (!lost) {
            try s.put(try fmt(x.a, " {f}{s}" ++ reset, .{ c.frame, try text.repeat(x.a, "─", rest) }));
        } else {
            try s.put(" ");
            try s.put(if (s.px) |px| try tube.crack(x.a, px, s.o.roles, rest) else try tube.brokenLine(x.a, c.signal, rest));
            try s.put(reset);
        };
        try s.put("\r\n\r\n");
    }
};

const testing = std.testing;
const demo = @import("demo.zig");

/// Plays a tape with an artificial clock; the caller owns the result.
fn play(pieces: []const demo.Piece, px: ?*kitty.Pixels, o: Options) ![]const u8 {
    const s: *Stream = try .create(testing.allocator, px, o);
    defer s.destroy();
    var out: text.Buf = .empty;
    errdefer out.deinit(testing.allocator);
    var now = o.now;
    if (film.plays(o.theme)) try out.appendSlice(testing.allocator, try s.opening("yay -Syu", true, false, now));
    for (pieces) |p| {
        try out.appendSlice(testing.allocator, try s.feed(p.bytes, now));
        const end = now + p.pause;
        while (now < end) : (now += 1.0 / 15.0) try out.appendSlice(testing.allocator, try s.tick(now));
    }
    try out.appendSlice(testing.allocator, try s.finish(now));
    while (try s.encore(0, now, false)) |bytes| : (now += 0.2) try out.appendSlice(testing.allocator, bytes);
    try out.appendSlice(testing.allocator, try s.close(0, now));
    return out.toOwnedSlice(testing.allocator);
}

fn expectShows(out: []const u8, words: []const []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const plain = try text.plain(arena.allocator(), out);
    for (words) |w| if (std.mem.indexOf(u8, plain, w) == null) {
        std.debug.print("missing: {s}\n", .{w});
        return error.TestUnexpectedResult;
    };
}

test "a whole upgrade in both languages" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]Lang{ .en, .de }) |l| {
        const out = try play(try demo.tape(arena.allocator(), l, 100, .mohawk_ii), null, .{ .lang = l });
        defer testing.allocator.free(out);
        try expectShows(out, if (l == .en)
            &.{ "PLAN     11 packages · 305.01 MiB download", "Reboot afterwards", "8 packages in", "✓ Disk space", "2 pre hooks", "✓ 11 upgraded in", "/etc/pacman.conf.pacnew", "7 hooks", " · 11 packages" }
        else
            &.{ "PLAN     11 Pakete · 305,01 MiB Download", "Neustart danach", "8 Pakete in", "✓ Speicherplatz", "2 Pre-Hooks", "✓ 11 aktualisiert in", "/etc/pacman.conf.pacnew", "7 Hooks", " · 11 Pakete" });
    }
}

test "every theme shows the whole upgrade" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const tape = try demo.tape(arena.allocator(), .en, 100, .mohawk_ii);
    for (theme.Theme.all) |t| {
        if (t == .random or t == .mohawk_ii) continue;
        const out = try play(tape, null, .{ .theme = t, .tube = true });
        defer testing.allocator.free(out);
        try expectShows(out, &.{ "MANIFEST · 11 packages · 305.01 MiB download", "Reboot recommended", "✓ 11 of 11 packages in", "11 upgraded", "7 hooks", "/etc/pacman.conf.pacnew" });
    }
}

/// A whole run with the tube, from the head to the last frame of the film.
fn withTube(px: ?*kitty.Pixels, t: theme.Theme, bytes: []const u8, ctrl_c: bool, code: u8) ![]const u8 {
    var sys: sysinfo.Sys = .{ .keep = testing.allocator, .io = testing.io, .packages = 1287 };
    const s: *Stream = try .create(testing.allocator, px, .{ .theme = t, .tube = true, .cols = 110, .sys = &sys });
    defer s.destroy();
    var out: text.Buf = .empty;
    errdefer out.deinit(testing.allocator);
    const add = struct {
        fn f(to: *text.Buf, more: []const u8) !void {
            try to.appendSlice(testing.allocator, more);
        }
    }.f;
    try add(&out, try s.opening("yay -Syu", true, true, 0));
    try testing.expectEqual(px != null, s.film != null);
    try add(&out, try s.feed(bytes, 0.1));
    s.called_off = s.called_off or ctrl_c;
    var now: f64 = 0.1;
    while (s.film != null) : (now += 0.02) try add(&out, try s.tick(now));
    try testing.expect(now < 2.5);
    try add(&out, try s.finish(now));
    try add(&out, try s.close(code, now));
    while (s.film != null) : (now += 0.02) try add(&out, try s.tick(now));
    try testing.expect(now < 5);
    // what has begun is taken away again
    const films = std.mem.count(u8, out.items, "C=1,z=10,");
    try testing.expectEqual(films, std.mem.count(u8, out.items, "a=d,d=I"));
    return out.toOwnedSlice(testing.allocator);
}

test "the tube goes dark the way the run went" {
    var px: kitty.Pixels = try .init(testing.allocator, .{}, .{ .w = 5, .h = 11 }, 1);
    defer px.deinit();
    const start = ":: Synchronizing package databases...\r\n";
    const Case = struct { bytes: []const u8, ctrl_c: bool = false, code: u8, shows: []const u8, not: []const u8 = "SIGNAL" };
    for ([_]?*kitty.Pixels{ null, &px }) |p| for ([_]theme.Theme{ .mohawk_ii, .arcade }) |t| for ([_]Case{
        .{ .bytes = start, .code = 0, .shows = "●", .not = "exit" },
        .{ .bytes = start ++ "error: failed to commit transaction\r\n", .code = 1, .shows = "SIGNAL LOST · exit 1", .not = "nothing" },
        .{ .bytes = start ++ "error: failed to commit transaction\r\n", .code = 1, .shows = if (p == null) "SIGNAL LOST" else "yay said no.", .not = "404" },
        .{ .bytes = " -> No AUR package found for x\r\n -> no package found for targets\r\n", .code = 1, .shows = if (p == null) "SIGNAL LOST" else "404 Not Found", .not = "NAK" },
        .{ .bytes = start ++ "Fehler: Vorgang konnte nicht durchgeführt werden (In Konflikt stehende Dateien)\r\n", .code = 1, .shows = if (p == null) "SIGNAL LOST" else "409 Conflict", .not = "NAK" },
        .{ .bytes = start ++ "error: failed to synchronize all databases (unable to lock database)\r\n", .code = 1, .shows = if (p == null) "SIGNAL LOST" else "423 Locked", .not = "503" },
        .{ .bytes = start ++ "error: target not found: x\r\n", .ctrl_c = true, .code = 130, .shows = "exit 130", .not = "404" },
        .{ .bytes = start, .ctrl_c = true, .code = 130, .shows = "exit 130" },
        .{ .bytes = start ++ ":: Proceed with installation? [Y/n] n\r\n", .code = 1, .shows = " · exit 1" },
        .{ .bytes = start ++ ":: Proceed with installation? [Y/n] y\r\n", .code = 1, .shows = "SIGNAL LOST", .not = "nothing" },
        .{ .bytes = start ++ " there is nothing to do\r\n", .code = 0, .shows = if (p == null) "nothing to do" else "1287 packages, 0 changes." },
        .{ .bytes = start ++ " core is up to date\r\n extra is up to date\r\n there is nothing to do\r\n", .code = 0, .shows = if (p == null) "nothing to do" else "The mirrors shrug." },
    }) |c| {
        sysinfo.stopped = 1797791400; // in the evening the card says something else
        defer sysinfo.stopped = null;
        const out = try withTube(p, t, c.bytes, c.ctrl_c, c.code);
        defer testing.allocator.free(out);
        errdefer std.debug.print("{t}, pictures {}, {s}\n", .{ t, p != null, c.bytes });
        try expectShows(out, &.{ "╰──●", c.shows });
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        try testing.expect(std.mem.indexOf(u8, try text.plain(arena.allocator(), out), c.not) == null);
    };
}

test "what a hook prints is no AUR build" {
    const off: Features = .{ .manifest = false, .download = false, .forge = false, .hooks = false };
    for ([_]theme.Theme{ .mohawk_ii, .nachleuchten, .arcade }) |t| {
        const out = try play(&.{.{ .bytes = ":: Running post-transaction hooks...\r\n(1/2) Install DKMS modules\r\n==> dkms install --no-depmod foo/1.0 -k 7.3.8\r\n" ++
            "(2/2) Performing snapper post snapshots for the following configurations...\r\n==> root: 2432\r\n==> Making package: bar 1-1 (2026)\r\n==> Retrieving sources...\r\n", .pause = 0 }}, null, .{ .theme = t, .features = off });
        defer testing.allocator.free(out);
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        const plain = try text.plain(arena.allocator(), out);
        errdefer std.debug.print("{t}:\n{s}\n", .{ t, plain });
        const built = std.mem.indexOf(u8, plain, "Making package").?;
        for ([_][]const u8{ "==> dkms install --no-depmod foo/1.0 -k 7.3.8", "==> root: 2432" }) |raw| try testing.expect(std.mem.indexOf(u8, plain[0..built], raw) != null);
        try testing.expect(std.mem.indexOf(u8, plain, "==> Retrieving") == null);
    }
}

test "makepkg in its own colors is an AUR build, after hooks as well" {
    const off = "\x1b(B\x1b[m";
    const head = "\x1b[1m\x1b[32m==>" ++ off ++ "\x1b[1m ";
    for ([_]theme.Theme{ .mohawk_ii, .crt84, .arcade }) |t| {
        const out = try play(&.{.{ .bytes = ":: Running post-transaction hooks...\r\n(1/1) Arming ConditionNeedsUpdate\r\n" ++
            head ++ "Making package: bar 1-1 (2026)" ++ off ++ "\r\n" ++ head ++ "Retrieving sources..." ++ off ++ "\r\n", .pause = 0 }}, null, .{ .theme = t, .features = .{ .manifest = false, .download = false, .forge = false, .hooks = false } });
        defer testing.allocator.free(out);
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        const plain = try text.plain(arena.allocator(), out);
        errdefer std.debug.print("{t}:\n{s}\n", .{ t, plain });
        try testing.expect(std.mem.indexOf(u8, plain, "==>") == null);
        try testing.expect(std.mem.indexOf(u8, plain, "B Making") == null);
        try testing.expect(std.mem.indexOf(u8, plain, "sources...B") == null);
    }
}

test "a build shrinks to a few lines, and the compiler keeps every byte" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_]Lang{ .en, .de }) |l| for ([_]usize{ 100, 44 }) |cols| for ([_]bool{ false, true }) |torn| {
        var tape = try demo.making(a, l, cols);
        if (torn) { // every byte on its own
            var bytes: std.ArrayList(demo.Piece) = .empty;
            for (tape) |p| for (0..p.bytes.len) |i| try bytes.append(a, .{ .bytes = p.bytes[i..][0..1], .pause = 0 });
            tape = bytes.items;
        }
        const out = try play(tape, null, .{ .theme = .crt84, .lang = l, .cols = cols });
        defer testing.allocator.free(out);
        errdefer std.debug.print("{t} {d} torn {}:\n{s}\n", .{ l, cols, torn, out });
        try expectShows(out, &.{ "LOAD ", "UNPACK ", "PACK ", ".MTREE", "BUILD   build()", "checking for a razor... yes", "[9/9] Shaving yak_9.c", "libwool.so" });
        if (cols == 100) try expectShows(out, if (l == .en)
            &.{ "✓ 110.0 MiB · 83.0 MiB/s", "✓ 38.1 MiB · 9.4 MiB/s", "2 sources · sha256 OK · PGP skipped", "✓ built in", "✓ yak-shaver built in" }
        else
            &.{ "✓ 110,0 MiB · 83,0 MiB/s", "2 Quellen · sha256 OK · PGP übersprungen", "✓ gebaut in", "✓ yak-shaver gebaut in" });
        try testing.expect(std.mem.indexOf(u8, out, "yak.c:41:7: \x1b[01;35m\x1b[Kwarning: \x1b[m\x1b[Kstill hairy") != null);
        const plain = try text.plain(a, out);
        for ([_][]const u8{ "==>", "NOTICE", "% Total", "srcdir", "gid " }) |gone| try testing.expect(std.mem.indexOf(u8, plain, gone) == null);
    };
}

test "one finale for everything, and only after the last build" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const tape = try demo.making(a, .en, 100);
    for ([_]Options{
        office,
        blk: { // without its restart the last picture comes at once
            var o = office;
            o.fx.crt84.reboot = false;
            break :blk o;
        },
        bright,
        boss_fight,
        rail_shot,
        meltdown,
        night_ride,
    }) |o| {
        errdefer std.debug.print("{t}\n", .{o.theme});
        const s: *Stream = try .create(testing.allocator, null, o);
        defer s.destroy();
        var out: text.Buf = .empty;
        var now: f64 = 0;
        for (tape) |p| {
            const building = s.run.earlier != null;
            try out.appendSlice(a, try s.feed(p.bytes, now));
            // the line stands there for good, and nothing as high as a picture with it
            if (!building and s.run.earlier != null) {
                const said = try text.plain(a, s.out.items);
                try expectShows(said, &.{"✓ 11 of 11 packages"});
                try testing.expect(std.mem.count(u8, said, "\r\n") < 6);
            }
            now += p.pause;
            try out.appendSlice(a, try s.tick(now));
        }
        try testing.expect(s.run.earlier != null);
        const end = try a.dupe(u8, try s.finish(now));
        try testing.expectEqual(o.fx.crt84.reboot, s.bow != null);
        try testing.expect(s.run.earlier == null);
        const last = if (s.bow != null) (try s.encore(0, now + 60, false)).? else end;
        try expectShows(last, &.{
            "✓ 13 of 13 packages",
            "11 upgraded · 2 new",
            "8 hooks",
            switch (o.theme) {
                .boss_hp, .railgun, .nachleuchten => "linux · new kernel", // and then there may be no room for more
                else => "reboot recommended",
            },
        });
        if (s.run.table) |t| { // and every shot is still that of its package
            try testing.expectEqual(13, t.shots.items.len);
            try testing.expect(t.shots.items[0].bytes > t.shots.items[1].bytes and t.shots.items[12].bytes == 0);
        }
        // names in full, side notes below the words of the phases, and whose question it is
        try expectShows(out.items, &.{
            "snapper post snapshots for the following configurations",
            if (o.theme == .crt84) "           core is up to date" else "         core is up to date",
            if (o.theme == .crt84) "           resolving dependencies..." else "         resolving dependencies...",
            if (o.theme == .crt84) "A> Proceed with installation? [Y/n]" else ":: Proceed with installation? [Y/n]",
        });
        // no ridge between them, and the names wait in the column already
        try testing.expect(std.mem.indexOf(u8, out.items, "\r\n           ") != null);
        try testing.expect(std.mem.indexOf(u8, out.items, "│" ++ reset ++ "\r\n") == null);
    }
}

test "every theme shrinks a build, and none touches what a compiler says" {
    const said = "    int yak = 1;\r\n      ^~~\r\n";
    for (theme.Theme.all) |t| {
        if (t == .random) continue;
        // `arcade` leaves the installation to its bars
        const out = try play(&.{.{ .bytes = "==> Making package: bar 1-1 (2026)\r\n==> Starting build()...\r\n" ++ said ++ "==> Finished making: bar 1-1 (2026)\r\n", .pause = 1 }}, null, .{ .theme = t, .features = .{ .forge = t != .arcade } });
        defer testing.allocator.free(out);
        errdefer std.debug.print("{t}:\n{s}\n", .{ t, out });
        try expectShows(out, &.{ "bar 1-1", "BUILD ", "✓ bar built in" });
        for ([_][]const u8{ "    int yak = 1;", "      ^~~" }) |l| try testing.expect(std.mem.indexOf(u8, out, l) != null);
        try testing.expect(std.mem.indexOf(u8, out, "==>") == null);
    }
}

test "an installation that breaks off after a build stands for itself" {
    const done = ":: Processing package changes...\r\n(1/1) upgrading foo [####################] 100%\r\n";
    const build = "==> Making package: bar 1-1 (2026)\r\n==> Finished making: bar 1-1 (2026)\r\n";
    // no hooks in between, and yay goes on building all the same
    const out = try play(&.{
        .{ .bytes = done, .pause = 0.5 },
        .{ .bytes = build, .pause = 0.5 },
        .{ .bytes = ":: Processing package changes...\r\n(1/2) installing bar [####################] 100%\r\n(2/2) installing baz [##########----------]  50%\r", .pause = 0.5 },
    }, null, office);
    defer testing.allocator.free(out);
    try expectShows(out, &.{ "✓ 1 of 1 package", "✓ built in", "✗ 1 of 2 packages" });
}

test "a build that fails says everything, and one that asks gets its answer" {
    const mark = "\x1b[1m\x1b[32m==>\x1b(B\x1b[m\x1b[1m ";
    const off = "\x1b(B\x1b[m\r\n";
    const start = mark ++ "Making package: bar 1-1 (2026)" ++ off;
    const check = start ++ mark ++ "Validating source files with sha256sums..." ++ off ++ "    bar.sh ... FAILED\r\n==> ERROR: One or more files did not pass the validity check!\r\n -> error making: bar\r\n";
    const build = start ++ mark ++ "Starting build()..." ++ off;
    const twice = start ++ mark ++ "Retrieving sources..." ++ off ++ "  -> Found bar.sh\r\n" ++ mark ++ "Validating source files with sha256sums..." ++ off ++ "    bar.sh ... Passed\r\n";
    const Case = struct { bytes: []const u8, shows: []const []const u8, not: []const u8 = "\x00" };
    for ([_]Case{
        .{ .bytes = check, .shows = &.{ "==> Making package: bar", "bar.sh ... FAILED", "CHECKSUM ERROR", "One or more files did not", "-> error making: bar" } },
        .{ .bytes = build ++ "bar.c:1: error: no\r\n==> ERROR: A failure occurred in build().\r\n    Aborting...\r\n", .shows = &.{ "bar.c:1: error: no", "A failure occurred in build()", "    Aborting..." }, .not = "==> Making" },
        .{ .bytes = twice ++ twice, .shows = &.{"1 source · sha256 OK"} },
        .{ .bytes = build ++ "[sudo] password for you: ", .shows = &.{"[sudo] password for you: "} },
        .{ .bytes = build ++ "Really? [Y/n] y\r\n" ++ mark ++ "Finished making: bar 1-1 (2026)" ++ off, .shows = &.{ "Really? [Y/n]", "✓ bar built in" } },
        .{ .bytes = start ++ mark ++ "Retrieving sources..." ++ off ++ "  -> Downloading bar.zip...\r\ncurl: (22) The requested URL returned error: 404\r\n==> ERROR: Failure while downloading bar.zip\r\n", .shows = &.{ "curl: (22)", "bar.zip  ✗", "Failure while downloading" } },
        .{ .bytes = start ++ mark ++ "Applying the patch of the author..." ++ off, .shows = &.{"Applying the patch of the author..."} },
        .{ .bytes = start ++ " -> could not find all required packages:\r\n", .shows = &.{" -> could not find all required packages:"} },
    }) |c| {
        const out = try play(&.{.{ .bytes = c.bytes, .pause = 1 }}, null, .{ .theme = .crt84 });
        defer testing.allocator.free(out);
        errdefer std.debug.print("{s}\n", .{out});
        try expectShows(out, c.shows);
        try testing.expect(std.mem.indexOf(u8, out, c.not) == null);
    }
}

test "unknown lines keep every byte" {
    const odd = "gcc -O2 -o x x.c\r\n+pkgrel=2\r\n\x1b[1mbold\x1b[0m \xff\xfe broken\r\n    indented\r\n";
    const out = try play(&.{.{ .bytes = odd, .pause = 0 }}, null, .{});
    defer testing.allocator.free(out);
    try testing.expectEqualStrings(odd, out);
}

test "a line without end gets through as it comes" {
    const long = @as([3 * line_max / 2]u8, @splat('x')) ++ "\x1b[1mbold\x1b[0m";
    for ([_][]const u8{ "\r\n", "\r\nnext\r\n", "\r50%\r\n", "", "\r", "\x1b[", "\x1b[?1049h==> text\r\n\x1b[?1049l", "\x1b[Kmore\r\n" }) |tail| for ([_]usize{ 1000, 4095, line_max - 1, 2 * line_max }) |size| {
        const all = try std.mem.concat(testing.allocator, u8, &.{ "short\r\n", long, tail });
        defer testing.allocator.free(all);
        const s: *Stream = try .create(testing.allocator, null, .{});
        defer s.destroy();
        var out: text.Buf = .empty;
        defer out.deinit(testing.allocator);
        var it = std.mem.window(u8, all, size, size);
        while (it.next()) |w| {
            try out.appendSlice(testing.allocator, try s.feed(w, 0));
            try testing.expect(s.pending.items.len <= line_max);
        }
        try out.appendSlice(testing.allocator, try s.finish(0));
        try testing.expectEqualStrings(all, out.items);
    };
    // what follows is drawn again
    const out = try play(&.{.{ .bytes = long ++ "\r\n:: Synchronizing package databases...\r\n", .pause = 0 }}, null, .{});
    defer testing.allocator.free(out);
    try testing.expect(std.mem.indexOf(u8, out, ":: Sync") == null);
}

test "a pager or an editor has the terminal to itself" {
    const page = "\r# Maintainer\r\n\r\n==> no build\r\n:: no phase\r\n\r\nerror: no error\r\n(1/2) upgrading linux [####----]  50%\r\n";
    // as recorded from git with less and delta, from less and from vim
    const guests = [_][]const u8{
        "\x1b[?1h\x1b=" ++ page ++ "\r\x1b[K\x1b[?1l\x1b>",
        "\x1b[?1h" ++ page ++ ":\x1b[K\r\x1b[K\x1b[?1l",
        "\x1b[?1049h\x1b[22;0;0t\x1b[30;1H\x1b[?1h\x1b=" ++ page ++ "\x1b[?1l\x1b>\x1b[?1049l",
        "\x1b[?1049h\x1b[>4;2m\x1b[?1h\x1b=\x1b[?2004h\x1b[1;30r" ++ page ++ "\x1b[?2004l\x1b[?1l\x1b>" ++ page ++ "\x1b[?1049l",
    };
    for ([_]theme.Theme{ .mohawk_ii, .nachleuchten, .arcade }) |t| for (guests) |guest| {
        const tape = ":: Synchronizing package databases...\r\n" ++ " core is up to date\r\n";
        const all = try std.mem.concat(testing.allocator, u8, &.{ tape, guest, ":: Starting full system upgrade...\r\n" });
        defer testing.allocator.free(all);
        for (1..guest.len + 2) |size| { // sequences may arrive in pieces
            var pieces: std.ArrayList(demo.Piece) = .empty;
            defer pieces.deinit(testing.allocator);
            var it = std.mem.window(u8, all, size, size);
            while (it.next()) |w| try pieces.append(testing.allocator, .{ .bytes = w, .pause = 0 });
            const out = try play(pieces.items, null, .{ .theme = t });
            defer testing.allocator.free(out);
            errdefer std.debug.print("{t}, {d} bytes at a time:\n{s}\n", .{ t, size, out });
            const at = std.mem.indexOf(u8, out, guest) orelse return error.TestUnexpectedResult;
            try testing.expect(std.mem.indexOf(u8, out[0..at], ":: Sync") == null); // drawn before
            try testing.expect(std.mem.indexOf(u8, out[at..], "Starting full") != null);
            try testing.expect(std.mem.indexOf(u8, out[at..], ":: Starting") == null); // and after
        }
    };
}

test "what was held back comes before the pager" {
    const table = "Package (1)  Old Version  New Version  Net Change  Download Size\r\n\r\ncore/alpha   1-1          2-1            0.1 MiB        1.0 MiB\r\n";
    const pager = "\x1b[?1049h\r\n==> text\r\n\x1b[?1049l";
    const hooks = ":: Running post-transaction hooks...\r\n(1/1) Reloading system manager configuration\r\n";
    for ([_][]const u8{ table, hooks }, [_][]const u8{ "alpha", "Reloading" }) |held, word| {
        const s: *Stream = try .create(testing.allocator, null, .{});
        defer s.destroy();
        _ = try s.feed(held, 0);
        const out = try s.feed(pager, 0.01);
        const at = std.mem.indexOf(u8, out, pager) orelse return error.TestUnexpectedResult;
        try testing.expect(std.mem.indexOf(u8, out[0..at], word) != null);
        try testing.expectEqualStrings("", try s.tick(1)); // nothing is drawn over what follows
    }
}

test "the tube makes way for a pager" {
    var px: kitty.Pixels = try .init(testing.allocator, .{}, .{ .w = 5, .h = 11 }, 1);
    defer px.deinit();
    const s: *Stream = try .create(testing.allocator, &px, .{ .tube = true });
    defer s.destroy();
    _ = try s.opening("yay -Syu", true, true, 0);
    try testing.expect(s.film != null);
    const out = try s.feed("\x1b[?1049h", 0.1);
    const wiped = std.mem.indexOf(u8, out, "a=d,d=I") orelse return error.TestUnexpectedResult;
    try testing.expect(wiped < std.mem.indexOf(u8, out, "\x1b[?1049h").?);
    try testing.expectEqualStrings("", try s.tick(0.2));
}

test "characters may arrive in halves" {
    const line = "Schluß äöü ✓\r\n";
    var pieces: [line.len]demo.Piece = undefined;
    for (&pieces, 0..) |*p, i| p.* = .{ .bytes = line[i..][0..1], .pause = 0.05 };
    const out = try play(&pieces, null, .{});
    defer testing.allocator.free(out);
    try testing.expectEqualStrings(line, out);
}

test "nothing slips in behind a password prompt" {
    for ([_]theme.Theme{ .mohawk_ii, .nachleuchten, .arcade }) |t| for ([_][2][]const u8{ .{ "[sudo] password for maus: ", "maus:" }, .{ ":: Proceed with installation? [Y/n] ", "[Y/n]" } }) |question| {
        const out = try play(&.{
            .{ .bytes = ":: Synchronizing package databases...\r\n extra is up to date\r\n", .pause = 0.5 },
            .{ .bytes = question[0], .pause = 1 },
            .{ .bytes = "\r\n", .pause = 0.5 },
            .{ .bytes = ":: Searching databases for updates...\r\n", .pause = 0 },
        }, null, .{ .theme = t });
        defer testing.allocator.free(out);
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var rows = std.mem.splitScalar(u8, out, '\n');
        const row = while (rows.next()) |r| {
            const plain = text.trim(try text.plain(arena.allocator(), r));
            if (std.mem.indexOf(u8, plain, question[1]) != null) break plain;
        } else return error.TestUnexpectedResult;
        errdefer std.debug.print("{t}: {s}\n", .{ t, row });
        try testing.expect(std.mem.endsWith(u8, row, question[1]));
    };
}

test "rescue shows what was held back, once" {
    const Sink = struct {
        var got: text.Buf = .empty;
        fn write(b: []const u8) void {
            got.appendSlice(testing.allocator, b) catch {};
        }
        fn fail(l: []const u8) Error!void {
            if (std.mem.indexOf(u8, l, "beta") != null) return error.OutOfMemory;
        }
    };
    defer Sink.got.deinit(testing.allocator);
    const s: *Stream = try .create(testing.allocator, null, .{ .probe = &Sink.fail });
    defer s.destroy();
    const head = "Package (2)  Old Version  New Version  Net Change  Download Size\r\n\r\ncore/alpha   1-1          2-1            0.1 MiB        1.0 MiB\r\n";
    const last = "core/beta    1-1          2-1            0.1 MiB        1.0 MiB\r\ntail \xc3";
    try testing.expectEqualStrings("", try s.feed(head, 0));
    try testing.expectError(error.OutOfMemory, s.feed(last, 0));
    s.rescue(&Sink.write);
    try testing.expect(std.mem.endsWith(u8, Sink.got.items, head ++ last));
}

const bright: Options = .{ .theme = .matrix, .cols = 120, .rows = 40, .features = .{ .manifest = true, .download = true, .forge = true, .hooks = true }, .fx = .{ .matrix = .{ .rockets = true, .bolts = true, .freeze = true, .pills = true }, .nachleuchten = .{ .rain = true, .traffic = true }, .boss_hp = .{ .phantoms = true, .messages = true }, .railgun = .{ .mrsi = true, .mach = true } } };
const boss_fight: Options = blk: {
    var o = bright;
    o.theme = .boss_hp;
    break :blk o;
};
const rail_shot: Options = blk: {
    var o = bright;
    o.theme = .railgun;
    break :blk o;
};
const meltdown: Options = blk: {
    var o = bright;
    o.theme = .thermoptik;
    break :blk o;
};
const office: Options = blk: {
    var o = bright;
    o.theme = .crt84;
    break :blk o;
};
const night_ride: Options = blk: {
    var o = bright;
    o.theme = .nachleuchten;
    break :blk o;
};

test "a cloudburst ends by itself, and at once for a question" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_]struct { said: []const u8, by: f64 }{
        .{ .said = ":: Synchronizing package databases...\r\n", .by = @import("matrix.zig").burst_seconds + 0.2 },
        .{ .said = "[sudo] password for maus: ", .by = 1 },
        .{ .said = "", .by = @import("matrix.zig").burst_seconds + 0.2 },
    }) |way| {
        const s: *Stream = try .create(testing.allocator, null, bright);
        defer s.destroy();
        _ = try s.opening("yay -Syu", true, false, 0);
        try testing.expect(s.storm != null);
        var out: text.Buf = .empty;
        try out.appendSlice(a, try s.feed(way.said, 0.1));
        var now: f64 = 0.1;
        while (s.storm != null) : (now += 0.04) {
            try testing.expect(now < way.by);
            try out.appendSlice(a, try s.tick(now));
        }
        try out.appendSlice(a, try s.tick(now + 1));
        try expectShows(out.items, &.{"yay -Syu"});
        if (way.by == 1) try expectShows(out.items, &.{"[sudo] password for maus: "});
    }
}

test "whoever fails is told so, whoever says no is not" {
    for ([_]struct { said: []const u8, code: u8 = 1, dead: bool = true, on: bool = true, full: bool = true, reason: []const u8 = "0x15 NAK" }{
        .{ .said = "error: target not found: foo\r\n", .reason = "404 Not Found" },
        .{ .said = "" },
        .{ .said = "", .code = 0, .dead = false },
        .{ .said = "", .on = false, .dead = false },
        .{ .said = "", .full = false, .dead = false },
        .{ .said = ":: Proceed with installation? [Y/n] n\r\n", .dead = false },
    }) |way| for ([_]bool{ false, true }) |lit| {
        var o = boss_fight;
        o.fx.boss_hp.death = way.on;
        o.fx.boss_hp.gate = false;
        o.tube = lit;
        const s: *Stream = try .create(testing.allocator, null, o);
        defer s.destroy();
        _ = try s.opening("yay -S foo", way.full, false, 0);
        _ = try s.feed(way.said, 0.1);
        _ = try s.finish(0.2);
        const out = try s.close(way.code, 0.3);
        try testing.expectEqual(way.dead, std.mem.indexOf(u8, out, way.reason) != null and std.mem.indexOf(u8, out, "SIGNAL LOST") == null);
        try testing.expectEqual(way.dead, std.mem.count(u8, out, "\r\n") > 8);
    };
}

test "rescue has what came during the cloudburst" {
    const Sink = struct {
        var got: text.Buf = .empty;
        fn write(b: []const u8) void {
            got.appendSlice(testing.allocator, b) catch {};
        }
    };
    defer Sink.got.deinit(testing.allocator);
    const s: *Stream = try .create(testing.allocator, null, bright);
    defer s.destroy();
    _ = try s.opening("yay -Syu", true, false, 0);
    _ = try s.feed("strange \xc3", 0.1);
    _ = try s.feed("\xa4 line\r\n", 0.2);
    s.rescue(&Sink.write);
    try testing.expectEqual(1, std.mem.count(u8, Sink.got.items, "strange \xc3\xa4 line\r\n"));
}

test "the finale comes after a good run, and nobody has to wait for it" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const tape = try demo.tape(a, .en, 120, .matrix);
    const Way = struct { o: Options = bright, code: u8 = 0, hurry: bool = false, bow: bool = true, pictures: usize = 1 };
    var no_fx = bright;
    no_fx.fx.matrix = .{ .rabbit = false, .burst = false, .wave = false };
    var no_slide = night_ride;
    no_slide.fx.nachleuchten.slide = false;
    var not_felled = boss_fight;
    not_felled.fx.boss_hp.felled = false;
    var no_mrsi = rail_shot;
    no_mrsi.fx.railgun.mrsi = false;
    var no_snap = meltdown;
    no_snap.fx.thermoptik.snap = false;
    var no_reboot = office;
    no_reboot.fx.crt84.reboot = false;
    var no_rabbit = bright;
    no_rabbit.fx.matrix.rabbit = false;
    var small = bright;
    small.rows = 12;
    var other = bright;
    other.theme = .arcade;
    for ([_]Way{
        .{ .pictures = 60 },
        .{ .o = no_rabbit, .pictures = 60 },
        .{ .code = 1 },
        .{ .hurry = true, .pictures = 20 },
        .{ .o = no_rabbit, .hurry = true },
        .{ .o = night_ride, .pictures = 60 },
        .{ .o = night_ride, .code = 1 },
        .{ .o = night_ride, .hurry = true },
        .{ .o = no_slide, .bow = false },
        .{ .o = boss_fight, .pictures = 80 },
        .{ .o = boss_fight, .code = 1 },
        .{ .o = boss_fight, .hurry = true },
        .{ .o = not_felled, .bow = false },
        .{ .o = rail_shot, .pictures = 60 },
        .{ .o = rail_shot, .code = 1 },
        .{ .o = rail_shot, .hurry = true },
        .{ .o = no_mrsi, .bow = false },
        .{ .o = meltdown, .pictures = 30 },
        .{ .o = meltdown, .code = 1 },
        .{ .o = meltdown, .hurry = true },
        .{ .o = no_snap, .bow = false },
        .{ .o = office, .pictures = 40 },
        .{ .o = office, .code = 1 },
        .{ .o = office, .hurry = true },
        .{ .o = no_reboot, .bow = false },
        .{ .o = no_fx, .bow = false },
        .{ .o = small, .bow = false },
        .{ .o = other, .bow = false },
    }) |way| {
        const s: *Stream = try .create(testing.allocator, null, way.o);
        defer s.destroy();
        var now: f64 = 0;
        _ = try s.opening("yay -Syu", true, false, now);
        for (tape) |p| {
            _ = try s.feed(p.bytes, now);
            const end = now + p.pause;
            while (now < end) : (now += 1.0 / 15.0) _ = try s.tick(now);
        }
        while (s.storm != null) : (now += 0.05) _ = try s.tick(now);
        _ = try s.finish(now);
        try testing.expectEqual(way.bow, s.bow != null);
        var pictures: usize = 0;
        var last: []const u8 = "";
        while (try s.encore(way.code, now, way.hurry)) |bytes| : (now += 0.05) {
            pictures += 1;
            last = try a.dupe(u8, bytes);
            try testing.expect(pictures < 400);
        }
        if (way.bow) {
            try testing.expect(if (way.pictures == 1) pictures == 1 else pictures >= way.pictures and (!way.hurry or pictures < 30));
            try testing.expect(std.mem.indexOf(u8, last, "\x1b[?25h") != null);
        } else try testing.expectEqual(0, pictures);
        try testing.expectEqual(null, try s.encore(0, now, false));
        _ = try s.close(way.code, now);
    }
}

test "damaged input in any size of window" {
    var rnd_state: std.Random.DefaultPrng = .init(2026);
    const rnd = rnd_state.random();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const themes = theme.Theme.all[0 .. theme.Theme.all.len - 1]; // the last one is `random`
    for (0..themes.len * 11) |round| {
        _ = arena.reset(.retain_capacity);
        const a = arena.allocator();
        const cols = rnd.intRangeAtMost(usize, 20, 230);
        const l: Lang = if (round % 2 == 0) .en else .de;
        var all: text.Buf = .empty;
        for (try demo.tape(a, l, rnd.intRangeAtMost(usize, 20, 230), .mohawk_ii)) |p| try all.appendSlice(a, p.bytes);
        const bytes = all.items;
        for (0..round * 4) |_| { // overwrite, repeat and drop pieces
            const at = rnd.uintLessThan(usize, bytes.len - 40);
            switch (rnd.uintLessThan(u8, 3)) {
                0 => bytes[at] = rnd.int(u8),
                1 => std.mem.copyForwards(u8, bytes[at..][0..20], bytes[rnd.uintLessThan(usize, bytes.len - 20)..][0..20]),
                else => bytes[at] = "0123456789%[]()/\r\n\x1b"[rnd.uintLessThan(usize, 19)],
            }
        }
        var pieces: std.ArrayList(demo.Piece) = .empty;
        var at: usize = 0;
        while (at < bytes.len) {
            const n = @min(bytes.len - at, rnd.intRangeAtMost(usize, 1, 900));
            try pieces.append(a, .{ .bytes = bytes[at..][0..n], .pause = if (rnd.uintLessThan(u8, 4) == 0) 0.4 else 0.01 });
            at += n;
        }
        var px: kitty.Pixels = try .init(testing.allocator, .{}, .{ .w = rnd.intRangeAtMost(usize, 5, 20), .h = rnd.intRangeAtMost(usize, 9, 40) }, 1);
        defer px.deinit();
        var sheet: Sheet = try .init(testing.allocator, .{});
        defer sheet.deinit();
        const pixels = round % 3 == 1;
        const on = round % 5 != 0;
        const out = try play(pieces.items, if (pixels) &px else null, .{
            .theme = themes[round / 11],
            .sheet = if (pixels) &sheet else null,
            .tube = round % 4 < 2,
            .lang = l,
            .cols = cols,
            .rows = rnd.intRangeAtMost(usize, 4, 60),
            .fx = if (round % 2 == 0) .{} else .{
                .matrix = .{ .rabbit = round % 4 == 1, .bolts = true, .freeze = true, .rockets = true, .pills = true },
                .nachleuchten = .{ .tunnel = round % 4 == 1, .rain = true, .traffic = true },
                .boss_hp = .{ .phase = round % 4 == 1, .phantoms = true, .messages = true },
                .railgun = .{ .rings = round % 4 == 1, .mrsi = true, .mach = true },
            },
            .features = .{ .manifest = on, .download = on, .forge = on, .hooks = on },
        });
        testing.allocator.free(out);
    }
}
