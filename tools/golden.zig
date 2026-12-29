// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! Draws everything yayx can draw and compares it with tests/golden.
//!
//! Usage: zig build golden [-- [update] [part of a name ...]]
//! "update" keeps what it sees now; `git diff tests/golden` then shows what has changed.
//!
//! The clock stands still, and tests/machine takes the place of the system: a
//! pacman.log, a package cache, hooks, and commands.txt with what the programs
//! would answer. Every shot has a line of short digests, one per step on the way
//! there, and the final screen, each line behind a digest of its colors and pictures.

const std = @import("std");
const yayx = @import("yayx");
const text = yayx.text;
const Allocator = std.mem.Allocator;
const Io = std.Io;
const Lang = yayx.lang.Lang;
const Theme = yayx.config.Theme;
const Error = error{ OutOfMemory, Strange };

extern "c" fn setenv(name: [*:0]const u8, value: [*:0]const u8, overwrite: c_int) c_int;
extern "c" fn tzset() void;

/// 2026-12-20 18:30 UTC
const stopped = 1797791400;

// -- terminal ----------------------------------------------------------------

/// Strict about everything it does not know, so that nothing slips through.
const Term = struct {
    a: Allocator,
    cols: usize,
    rows: usize,
    cells: []Cell,
    /// Lines that have left the screen at the top.
    past: std.ArrayList([]Cell) = .empty,
    x: usize = 0,
    y: usize = 0,
    style: Style = .{},
    images: std.AutoHashMapUnmanaged(u32, u64) = .empty,
    /// The picture that is arriving in pieces.
    head: []const u8 = "",
    data: std.ArrayList(u8) = .empty,
    wraps: usize = 0,
    strange: ?[]const u8 = null,

    const Style = struct { fg: u32 = 0, bg: u32 = 0, flags: u32 = 0, link: u64 = 0 };
    const Cell = struct {
        s: [16]u8 = " ".* ++ @as([15]u8, @splat(0)),
        n: u8 = 1,
        look: u64 = 0,

        fn blank(c: Cell) bool {
            return c.look == 0 and c.n == 1 and c.s[0] == ' ';
        }
    };

    fn init(a: Allocator, cols: usize, rows: usize) !Term {
        const cells = try a.alloc(Cell, cols * rows);
        @memset(cells, .{});
        return .{ .a = a, .cols = cols, .rows = rows, .cells = cells };
    }

    fn row(t: *const Term, y: usize) []Cell {
        return t.cells[y * t.cols ..][0..t.cols];
    }

    fn feed(t: *Term, bytes: []const u8) !void {
        var i: usize = 0;
        while (i < bytes.len) {
            const rest = bytes[i..];
            const n = if (rest[0] == 0x1b) text.escLen(rest) else text.next(rest).len;
            i += n;
            switch (rest[0]) {
                0x1b => try t.escape(rest[0..n]),
                '\r' => t.x = 0,
                '\n' => try t.down(),
                else => if (rest[0] < 0x20) t.oddity(rest[0..n]) else try t.put(rest[0..n]),
            }
        }
    }

    fn oddity(t: *Term, s: []const u8) void {
        if (t.strange == null) t.strange = t.a.dupe(u8, s) catch "?";
    }

    fn down(t: *Term) !void {
        if (t.y + 1 < t.rows) {
            t.y += 1;
            return;
        }
        try t.past.append(t.a, try t.a.dupe(Cell, t.row(0)));
        std.mem.copyForwards(Cell, t.cells[0 .. t.cells.len - t.cols], t.cells[t.cols..]);
        @memset(t.row(t.rows - 1), .{});
    }

    fn put(t: *Term, s: []const u8) !void {
        const w = text.width(s);
        if (w == 0) {
            if (t.x == 0) return t.oddity(s);
            const c = &t.row(t.y)[t.x - 1];
            if (c.n + s.len > c.s.len) return t.oddity(s);
            @memcpy(c.s[c.n..][0..s.len], s);
            c.n += @intCast(s.len);
            return;
        }
        if (t.x + w > t.cols) {
            t.wraps += 1;
            t.x = 0;
            try t.down();
        }
        var c: Cell = .{ .n = @intCast(s.len) };
        @memcpy(c.s[0..s.len], s);
        var style = t.style;
        if (s.len == 1 and s[0] == ' ') {
            style.fg = 0; // nobody sees it
            style.flags &= 0b1001_0000; // underline, reverse
        } else if (std.mem.eql(u8, s, "\u{10eeee}")) {
            style.link = t.images.get(style.fg & 0xffffff) orelse blk: {
                t.oddity("a placeholder without its picture");
                break :blk 1;
            };
            style.fg = 0;
        }
        c.look = if (std.meta.eql(style, Style{})) 0 else std.hash.Wyhash.hash(0, std.mem.asBytes(&style));
        t.row(t.y)[t.x] = c;
        if (w == 2) t.row(t.y)[t.x + 1] = .{ .n = 0 };
        t.x += w;
    }

    fn escape(t: *Term, s: []const u8) !void {
        if (s.len < 3) return t.oddity(s);
        if (s[1] == '_') return t.picture(s[2 .. s.len - 2]);
        if (s[1] == ']') {
            if (!std.mem.startsWith(u8, s, "\x1b]8;;")) return t.oddity(s);
            const url = std.mem.trimEnd(u8, s[5..], "\x1b\\\x07");
            t.style.link = if (url.len == 0) 0 else std.hash.Wyhash.hash(8, url);
            return;
        }
        if (s[1] != '[') return t.oddity(s);
        const args = s[2 .. s.len - 1];
        if (args.len > 0 and args[0] == '?') return; // modes: cursor, synchronized output
        var v: [32]u32 = @splat(0);
        var n: usize = 0;
        var it = std.mem.splitScalar(u8, args, ';');
        while (it.next()) |x| : (n += 1) {
            if (n == v.len) return t.oddity(s);
            v[n] = if (x.len == 0) 0 else std.fmt.parseInt(u32, x, 10) catch return t.oddity(s);
        }
        switch (s[s.len - 1]) {
            'm' => if (!t.dye(v[0..n])) t.oddity(s),
            'A' => t.y -|= @max(1, v[0]),
            'B' => t.y = @min(t.rows - 1, t.y + @max(1, v[0])),
            'E', 'F' => { // pacman, between the names of its databases
                t.y = if (s[s.len - 1] == 'F') t.y -| @max(1, v[0]) else @min(t.rows - 1, t.y + @max(1, v[0]));
                t.x = 0;
            },
            'H' => {
                t.y = @min(t.rows, @max(1, v[0])) - 1;
                t.x = @min(t.cols, @max(1, v[1])) - 1;
            },
            'K' => @memset(t.row(t.y)[if (v[0] == 2) 0 else @min(t.x, t.cols - 1)..], .{}),
            'J' => @memset(t.cells[if (v[0] == 2) 0 else t.y * t.cols + @min(t.x, t.cols - 1)..], .{}),
            else => t.oddity(s),
        }
    }

    fn dye(t: *Term, v: []const u32) bool {
        const direct = 1 << 24;
        const named = 2 << 24;
        var i: usize = 0;
        while (i < v.len) : (i += 1) switch (v[i]) {
            0 => t.style = .{ .link = t.style.link },
            1...9 => t.style.flags |= @as(u32, 1) << @intCast(v[i]),
            22 => t.style.flags &= ~@as(u32, 0b110),
            23...29 => t.style.flags &= ~(@as(u32, 1) << @intCast(v[i] - 20)),
            38, 48 => {
                if (i + 4 >= v.len or v[i + 1] != 2) return false;
                const c = direct | v[i + 2] << 16 | v[i + 3] << 8 | v[i + 4];
                if (v[i] == 38) t.style.fg = c else t.style.bg = c;
                i += 4;
            },
            30...37, 90...97 => t.style.fg = named | v[i],
            40...47, 100...107 => t.style.bg = named | v[i],
            39 => t.style.fg = 0,
            49 => t.style.bg = 0,
            else => return false,
        };
        return true;
    }

    fn key(head: []const u8, name: u8) []const u8 {
        var it = std.mem.splitScalar(u8, head, ',');
        while (it.next()) |p| if (p.len > 2 and p[0] == name and p[1] == '=') return p[2..];
        return "";
    }

    /// Kitty graphics: remembers what each number shows.
    fn picture(t: *Term, apc: []const u8) !void {
        const semi = std.mem.indexOfScalar(u8, apc, ';') orelse apc.len;
        const head = apc[1..semi];
        const id = std.fmt.parseInt(u32, key(head, 'i'), 10) catch 0;
        const action = key(head, 'a');
        if (std.mem.eql(u8, action, "a")) return; // starts an animation
        if (std.mem.eql(u8, action, "d")) {
            _ = t.images.remove(id);
            return;
        }
        if (t.head.len == 0) t.head = try t.a.dupe(u8, head);
        if (semi < apc.len) try t.data.appendSlice(t.a, apc[semi + 1 ..]);
        if (std.mem.eql(u8, key(head, 'm'), "1")) return;
        const whole = t.head;
        defer {
            t.head = "";
            t.data.clearRetainingCapacity();
        }
        const dec = std.base64.standard.Decoder;
        const raw = try t.a.alloc(u8, dec.calcSizeForSlice(t.data.items) catch return t.oddity("base64"));
        defer t.a.free(raw);
        dec.decode(raw, t.data.items) catch return t.oddity("base64");
        var h: std.hash.Wyhash = .init(0);
        var it = std.mem.splitScalar(u8, whole, ',');
        while (it.next()) |p| if (std.mem.indexOfScalar(u8, "imq", p[0]) == null) h.update(p);
        if (std.mem.eql(u8, key(whole, 'f'), "100")) {
            var at: usize = 8;
            var body: std.ArrayList(u8) = .empty;
            defer body.deinit(t.a);
            while (at + 12 <= raw.len) {
                const n = std.mem.readInt(u32, raw[at..][0..4], .big);
                const chunk = raw[at + 8 ..][0..n];
                if (std.mem.eql(u8, raw[at + 4 ..][0..4], "IDAT")) try body.appendSlice(t.a, chunk) else h.update(chunk);
                at += 12 + n;
            }
            try t.inflate(&h, body.items);
        } else if (std.mem.eql(u8, key(whole, 'o'), "z")) try t.inflate(&h, raw) else h.update(raw);
        const nr = std.fmt.parseInt(u32, key(whole, 'i'), 10) catch return t.oddity(whole);
        if (std.mem.eql(u8, key(whole, 'a'), "f")) h.update(std.mem.asBytes(&(t.images.get(nr) orelse @as(u64, 0))));
        try t.images.put(t.a, nr, h.final());
    }

    /// What was drawn counts, not how well it was packed.
    fn inflate(t: *Term, h: *std.hash.Wyhash, packed_: []const u8) !void {
        const window = try t.a.alloc(u8, std.compress.flate.max_window_len);
        defer t.a.free(window);
        var in: Io.Reader = .fixed(packed_);
        var d: std.compress.flate.Decompress = .init(&in, .zlib, window);
        var out: Io.Writer.Allocating = .init(t.a);
        defer out.deinit();
        _ = d.reader.streamRemaining(&out.writer) catch return t.oddity("zlib");
        h.update(out.written());
    }

    fn digest(cells: []const Cell) u64 {
        var h: std.hash.Wyhash = .init(0);
        for (cells) |c| {
            h.update(c.s[0..c.n]);
            h.update(std.mem.asBytes(&c.look));
        }
        return h.final();
    }

    fn state(t: *const Term) u64 {
        return digest(t.cells) +% t.past.items.len;
    }
};

// -- shots ---------------------------------------------------------------------

/// What ends up in one file.
const Shots = struct {
    a: Allocator,
    out: text.Buf = .empty,
    steps: std.ArrayList(u16) = .empty,
    step: std.hash.Wyhash = .init(0),

    fn see(s: *Shots, t: *Term, bytes: []const u8) !void {
        try t.feed(bytes);
        s.step.update(std.mem.asBytes(&t.state()));
    }

    fn next(s: *Shots) !void {
        try s.steps.append(s.a, @truncate(s.step.final()));
        s.step = .init(0);
    }

    fn take(s: *Shots, title: []const u8, t: *const Term) !void {
        try s.out.print(s.a, "== {s} · {d}x{d}, {d} wraps{s}{s}\n", .{ title, t.cols, t.rows, t.wraps, if (t.strange != null) ", STRANGE: " else "", if (t.strange) |x| try std.fmt.allocPrint(s.a, "{f}", .{std.zig.fmtString(x)}) else "" });
        for (s.steps.items, 1..) |d, i| try s.out.print(s.a, "{x:0>4}{s}", .{ d, if (i % 24 == 0 or i == s.steps.items.len) "\n" else " " });
        s.steps.clearRetainingCapacity();
        var end = t.rows;
        while (end > 0 and for (t.row(end - 1)) |c| {
            if (!c.blank()) break false;
        } else true) end -= 1;
        for (0..t.past.items.len + end) |i| {
            const all = if (i < t.past.items.len) t.past.items[i] else t.row(i - t.past.items.len);
            var n = all.len;
            while (n > 0 and all[n - 1].blank()) n -= 1;
            try s.out.print(s.a, "{x:0>8}{s}", .{ @as(u32, @truncate(Term.digest(all[0..n]))), if (n > 0) " " else "" });
            for (all[0..n]) |c| try s.out.appendSlice(s.a, if (std.mem.startsWith(u8, c.s[0..c.n], "\u{10eeee}")) "▒" else c.s[0..c.n]);
            while (s.out.items[s.out.items.len - 1] == ' ') _ = s.out.pop();
            try s.out.append(s.a, '\n');
        }
        try s.out.append(s.a, '\n');
    }

    fn lines(s: *Shots, title: []const u8, cols: usize, list: []const []const u8) !void {
        var t: Term = try .init(s.a, cols, @max(1, list.len));
        for (list, 0..) |l, i| {
            if (i > 0) try t.feed("\r\n");
            try t.feed(l);
        }
        try s.take(title, &t);
    }
};

// -- machine -------------------------------------------------------------------

/// "$ command" lines, each followed by its output.
var commands: std.StringHashMapUnmanaged([]const u8) = .empty;

fn answer(argv: []const []const u8) []const u8 {
    var buf: [1024]u8 = undefined;
    var w: Io.Writer = .fixed(&buf);
    for (argv, 0..) |x, i| w.print("{s}{s}", .{ if (i > 0) " " else "", x }) catch return "";
    return commands.get(w.buffered()) orelse {
        if (talk) std.debug.print("no answer for: {s}\n", .{w.buffered()});
        return "";
    };
}
var talk = false;

const World = struct {
    a: Allocator,
    io: Io,
    dir: []const u8,
    root: []const u8,
    env: std.process.Environ.Map,

    fn init(a: Allocator, io: Io, dir: []const u8, name: []const u8) !World {
        var w: World = .{ .a = a, .io = io, .dir = dir, .root = try text.fmt(a, "{s}/tests/machine", .{dir}), .env = .init(a) };
        const state = try text.fmt(a, "{s}/.zig-cache/golden/{s}", .{ dir, name });
        Io.Dir.cwd().deleteTree(io, state) catch {};
        try w.env.put("HOME", "/home/you");
        try w.env.put("XDG_STATE_HOME", state);
        return w;
    }

    fn host(w: *const World) yayx.look.Host {
        return .{ .io = w.io, .env = &w.env, .root = w.root, .stand_in = answer };
    }

    fn sys(w: *const World) yayx.sysinfo.Sys {
        var s: yayx.sysinfo.Sys = .{ .keep = w.a, .io = w.io, .root = w.root, .host = "arch", .device = "Atlas 14 HX AI", .kernel = "7.3.7-arch1-1", .packages = 1700, .memory = 32_348_692 };
        s.pulse = yayx.sysinfo.pulse(s.tail(yayx.sysinfo.pacman_log, 1 << 20).?, yayx.sysinfo.today().?);
        return s;
    }

    fn view(w: *const World, l: Lang, th: Theme, cols: usize) yayx.report.View {
        return .{ .a = w.a, .c = .of(th, .{}, .{}), .l = l, .width = cols - 1, .cols = cols, .links = true, .today = yayx.sysinfo.today().? };
    }
};

// -- jobs ------------------------------------------------------------------------

const Run = struct {
    theme: Theme,
    lang: Lang = .de,
    cols: usize = 100,
    rows: usize = 40,
    pixels: bool = true,
    tube: bool = false,
    still: bool = false,
    /// every effect of the theme
    all: bool = false,
    rabbit: bool = true,
};

const Job = union(enum) { run: Run, make: struct { theme: Theme, lang: Lang = .de, cols: usize = 100 }, signal: Theme, race: bool, case: Lang, report: Lang, setup: struct { lang: Lang, cols: usize, rows: usize, pixels: bool = false } };

fn nameOf(a: Allocator, j: Job) ![]const u8 {
    return switch (j) {
        .run => |r| text.fmt(a, "run-{s}-{t}-{d}{s}{s}{s}{s}{s}", .{
            r.theme.keyName(),             r.lang,                             r.cols,
            if (r.pixels) "" else "-text", if (!r.tube) "" else "-tube",       if (r.still) "-still" else "",
            if (r.all) "-effects" else "", if (r.rabbit) "" else "-no-rabbit",
        }),
        .make => |m| text.fmt(a, "make-{s}-{t}-{d}", .{ m.theme.keyName(), m.lang, m.cols }),
        .signal => |t| text.fmt(a, "signal-{s}", .{t.keyName()}),
        .race => |pixels| if (pixels) "race" else "race-text",
        .case => |l| text.fmt(a, "case-{t}", .{l}),
        .report => |l| text.fmt(a, "report-{t}", .{l}),
        .setup => |s| text.fmt(a, "setup-{t}-{d}{s}", .{ s.lang, s.cols, if (s.pixels) "" else "-text" }),
    };
}

fn upgrade(s: *Shots, w: *const World, r: Run) !void {
    const a = s.a;
    var px: yayx.kitty.Pixels = try .init(a, .{}, .{}, 1);
    var sheet: yayx.sprites.Sheet = try .init(a, .{});
    var sys = w.sys();
    var now: f64 = 1000;
    const on = !r.still;
    const st: *yayx.stream.Stream = try .create(a, if (r.pixels) &px else null, .{
        .lang = r.lang,
        .theme = r.theme,
        .sheet = if (r.pixels) &sheet else null,
        .tube = r.tube,
        .fx = .{
            .matrix = if (r.all) .{ .rabbit = r.rabbit, .bolts = true, .freeze = true, .rockets = true, .pills = true } else .{ .rabbit = r.rabbit },
            .boss_hp = if (r.all) .{ .phantoms = true, .messages = true } else .{},
            .nachleuchten = if (r.all) .{ .rain = true, .traffic = true } else .{},
            .railgun = if (r.all) .{ .mrsi = true, .mach = true } else .{},
            .crt84 = .{ .logo = !r.all },
        },
        .features = .{ .manifest = on, .download = on, .forge = on, .hooks = on },
        .cols = r.cols,
        .rows = r.rows,
        .now = now,
        .sys = &sys,
        .report = if (r.still) null else .{ .host = w.host(), .extra = try yayx.report.sample(a, r.lang, yayx.sysinfo.today().?) },
        .links = true,
    });
    var t: Term = try .init(a, r.cols, r.rows);
    try s.see(&t, try st.opening("yay -Syu", on, r.still, now));
    while (st.storm != null) : (now += 1.0 / 15.0) try s.see(&t, try st.tick(now));
    try s.next();
    for (try yayx.demo.tape(a, r.lang, r.cols, r.theme)) |p| {
        if (p.bytes.len > 0) try s.see(&t, try st.feed(p.bytes, now));
        const end = now + p.pause;
        while (now < end) : (now += 1.0 / 15.0) try s.see(&t, try st.tick(now));
        try s.next();
    }
    try t.feed(try st.finish(now));
    if (st.bow != null) try s.next();
    while (try st.encore(0, now, false)) |bytes| : (now += 1.0 / 15.0) try s.see(&t, bytes);
    try s.see(&t, try st.close(0, now));
    try s.see(&t, try st.report(now));
    while (st.film != null) : (now += 1.0 / 15.0) try s.see(&t, try st.tick(now));
    try s.next();
    try s.take("yay -Syu", &t);
}

/// AUR packages, from their sources to the one finale after them.
fn making(s: *Shots, th: Theme, l: Lang, cols: usize) !void {
    var now: f64 = 1000;
    const st: *yayx.stream.Stream = try .create(s.a, null, .{ .theme = th, .lang = l, .cols = cols, .rows = 40, .now = now });
    var t: Term = try .init(s.a, cols, 40);
    for (try yayx.demo.making(s.a, l, cols)) |p| {
        if (p.bytes.len > 0) try s.see(&t, try st.feed(p.bytes, now));
        const end = now + p.pause;
        while (now < end) : (now += 1.0 / 15.0) try s.see(&t, try st.tick(now));
        try s.next();
    }
    try s.see(&t, try st.finish(now));
    while (try st.encore(0, now, false)) |bytes| : (now += 1.0 / 15.0) try s.see(&t, bytes);
    try s.see(&t, try st.close(0, now));
    try s.next();
    try s.take("makepkg", &t);
}

/// The tube when a run did not go the usual way.
fn signal(s: *Shots, w: *const World, th: Theme) !void {
    const a = s.a;
    const start = ":: Synchronizing package databases...\r\n core is up to date\r\n";
    const Way = struct { what: []const u8, bytes: []const u8, code: u8 = 0 };
    for ([_]Way{
        .{ .what = "nothing to do", .bytes = start ++ " there is nothing to do\r\n" },
        .{ .what = "failed", .bytes = start ++ "error: failed to commit transaction (conflicting files)\r\n", .code = 1 },
        .{ .what = "not found", .bytes = " -> No AUR package found for x\r\n -> no package found for targets\r\n", .code = 1 },
        .{ .what = "called off", .bytes = start ++ ":: Proceed with installation? [Y/n] n\r\n", .code = 1 },
    }) |way| for ([_]bool{ true, false }) |pixels| {
        var px: yayx.kitty.Pixels = try .init(a, .{}, .{}, 1);
        var sys = w.sys();
        var now: f64 = 1000;
        const st: *yayx.stream.Stream = try .create(a, if (pixels) &px else null, .{ .theme = th, .tube = true, .cols = 90, .rows = 24, .now = now, .sys = &sys });
        var t: Term = try .init(a, 90, 24);
        try s.see(&t, try st.opening("yay -Syu", true, true, now));
        try s.see(&t, try st.feed(way.bytes, now));
        while (st.film != null) : (now += 0.05) try s.see(&t, try st.tick(now));
        try s.next();
        try s.see(&t, try st.finish(now));
        try s.see(&t, try st.close(way.code, now));
        while (st.film != null) : (now += 0.05) try s.see(&t, try st.tick(now));
        try s.next();
        try s.take(try text.fmt(a, "{s}{s}", .{ way.what, if (pixels) "" else ", without pictures" }), &t);
    };
}

fn race(s: *Shots, pixels: bool) !void {
    const a = s.a;
    var sheet: yayx.sprites.Sheet = try .init(a, .{});
    var kit: yayx.theme.Kit = .init(a, .mohawk_ii, .{}, .{}, if (pixels) &sheet else null);
    var forms: yayx.draw.Forms = .{ .gpa = a };
    var r: yayx.demo.Race = .init(kit);
    var t: Term = try .init(a, 100, 20);
    for (0..yayx.demo.Race.frames) |n| {
        try s.see(&t, try r.frame(.{ .a = a, .c = .{}, .l = .en, .px = null, .cols = 100, .rows = 20, .forms = &forms, .k = &kit }, n));
        if (n % 5 == 4) try s.next();
        if (n == 60) try s.take("halfway", &t);
    }
    try s.take("finish", &t);
}

fn caseStudy(s: *Shots, w: *const World, l: Lang) !void {
    const cols: usize = if (l == .de) 120 else 84;
    for ([_][]const u8{ "", "sound", "gpu", "desktop", "wifi", "boot", "easyeffects", "quickshell", "hyprland", "tmux", "linux", "gimp", "pipe", "tool", "no such thing" }) |q| {
        const r = try yayx.case.show(w.view(l, .mohawk_ii, cols), w.host(), q, 30, 45);
        try s.lines(try text.fmt(s.a, "--case {s} → {d}", .{ q, r.code }), cols, r.lines);
    }
    try s.lines("--case in 50 cells", 50, (try yayx.case.show(w.view(l, .arcade, 50), w.host(), "", 30, 14)).lines);
}

/// A run that finds known, resolved and changed notes, then `--report`.
fn reports(s: *Shots, w: *const World, l: Lang) !void {
    const a = s.a;
    try s.lines("--report before the first run", 100, try yayx.report.fromMemory(w.view(l, .mohawk_ii, 100), w.host()));
    const k: yayx.look.Look = .{ .a = a, .h = w.host(), .l = l };
    try k.replace(try text.fmt(a, "{s}/yayx/report.json", .{w.env.get("XDG_STATE_HOME").?}), try Io.Dir.cwd().readFileAlloc(w.io, try text.fmt(a, "{s}/report.json", .{w.root}), a, .unlimited));
    for ([_]yayx.report.Kind{ .update, .query, .update }, [_][]const u8{ "an upgrade with news", "a query", "an upgrade without news" }) |kind, what| {
        const st: *yayx.stream.Stream = try .create(a, null, .{ .lang = l, .cols = 100, .rows = 60, .now = 1000, .report = .{ .host = w.host(), .kind = kind } });
        for (try yayx.demo.tape(a, l, 100, .mohawk_ii)) |p| _ = try st.feed(p.bytes, 1000);
        _ = try st.finish(1000);
        _ = try st.close(0, 1000);
        var t: Term = try .init(a, 100, 40);
        try s.see(&t, try st.report(1000));
        s.step = .init(0);
        try s.take(what, &t);
    }
    for ([_]usize{ 50, 78, 140 }) |cols| for ([_]Theme{ .mohawk_ii, .arcade }) |th|
        try s.lines(try text.fmt(a, "--report, {s}", .{th.keyName()}), cols, try yayx.report.fromMemory(w.view(l, th, cols), w.host()));
}

fn menu(s: *Shots, l: Lang, cols: usize, rows: usize, pixels: bool) !void {
    const a = s.a;
    var px: yayx.kitty.Pixels = try .init(a, .{}, .{}, 1);
    var sheet: yayx.sprites.Sheet = try .init(a, .{});
    var now: f64 = 1000;
    var m: yayx.setup.Setup = .init(a, .{}, l, now);
    if (pixels) {
        m.px = &px;
        m.sheet = &sheet;
        m.dress();
    }
    var t: Term = try .init(a, cols, rows);
    const Step = struct { what: []const u8, keys: []const yayx.setup.Key = &.{}, seconds: f64 = 1 };
    var steps: std.ArrayList(Step) = .empty;
    try steps.append(a, .{ .what = "themes", .seconds = 30 });
    try steps.append(a, .{ .what = "arcade marked", .keys = &.{.down}, .seconds = 12 });
    try steps.append(a, .{ .what = "arcade chosen", .keys = &.{.enter} });
    try steps.append(a, .{ .what = "effects", .keys = &.{.right}, .seconds = 2 });
    try steps.append(a, .{ .what = "tube on", .keys = &.{.enter}, .seconds = 2 });
    try steps.append(a, .{ .what = "tube off", .keys = &.{.enter} });
    try steps.append(a, .{ .what = "matrix chosen", .keys = &.{ .left, .down, .down, .down, .enter }, .seconds = 4 });
    try steps.append(a, .{ .what = "effects of matrix", .keys = &.{ .right, .home }, .seconds = 4 });
    for (1..yayx.setup.effectsOf(.matrix).len) |_| try steps.append(a, .{ .what = "next effect", .keys = &.{.down}, .seconds = 8 });
    try steps.append(a, .{ .what = "last effect switched", .keys = &.{.enter} });
    try steps.append(a, .{ .what = "arcade again", .keys = &.{ .left, .up, .up, .up, .enter, .right } });
    try steps.append(a, .{ .what = "features", .keys = &.{ .right, .home } });
    for (std.enums.values(yayx.setup.Item)[1..]) |i| try steps.append(a, .{ .what = try text.fmt(a, "features: {t}", .{i}), .keys = &.{.down}, .seconds = 4 });
    try steps.append(a, .{ .what = "table always full", .keys = &.{.enter} });
    try steps.append(a, .{ .what = "quiet", .keys = &.{ .home, .enter } });
    try steps.append(a, .{ .what = "info", .keys = &.{.right} });
    try steps.append(a, .{ .what = "save and exit", .keys = &.{.right} });
    try steps.append(a, .{ .what = "question", .keys = &.{.f10} });
    try steps.append(a, .{ .what = "defaults?", .keys = &.{ .esc, .f9 } });
    for (steps.items) |step| {
        for (step.keys) |k| {
            _ = m.key(k);
            now += 0.05;
            try s.see(&t, try m.render(now, cols, rows));
        }
        const end = now + step.seconds;
        var n: usize = 0;
        while (now < end) : (n += 1) {
            now += 1.0 / @as(f64, yayx.setup.fps);
            try s.see(&t, try m.render(now, cols, rows));
            if (n % yayx.setup.fps == yayx.setup.fps - 1) try s.next();
        }
        s.step = .init(0);
        try s.take(step.what, &t);
    }
    _ = m.key(.esc);
    m.kept(true, true);
    for (0..yayx.setup.fps * 2) |n| {
        now += 1.0 / @as(f64, yayx.setup.fps);
        try s.see(&t, try m.render(now, cols, rows));
        if (n % 5 == 4) try s.next();
        if (n == 10) try s.take("saved, half a second later", &t);
    }
    try s.take("saved", &t);
}

fn shoot(a: Allocator, io: Io, dir: []const u8, job: Job, name: []const u8) ![]const u8 {
    var s: Shots = .{ .a = a };
    const w: World = try .init(a, io, dir, name);
    switch (job) {
        .run => |r| try upgrade(&s, &w, r),
        .make => |m| try making(&s, m.theme, m.lang, m.cols),
        .signal => |t| try signal(&s, &w, t),
        .race => |pixels| try race(&s, pixels),
        .case => |l| try caseStudy(&s, &w, l),
        .report => |l| try reports(&s, &w, l),
        .setup => |m| try menu(&s, m.lang, m.cols, m.rows, m.pixels),
    }
    _ = s.out.pop(); // the last empty line
    return s.out.items;
}

// -- comparison --------------------------------------------------------------------

/// Tells in a few lines what differs.
fn explain(a: Allocator, old: []const u8, new: []const u8) ![]const u8 {
    var out: text.Buf = .empty;
    var x = std.mem.splitScalar(u8, old, '\n');
    var y = std.mem.splitScalar(u8, new, '\n');
    var title: []const u8 = "";
    var told: usize = 0;
    while (told < 12) {
        const p = x.next();
        const q = y.next();
        if (p == null and q == null) break;
        if (q) |l| if (std.mem.startsWith(u8, l, "== ")) {
            title = l;
        };
        if (p != null and q != null and std.mem.eql(u8, p.?, q.?)) continue;
        if (title.len > 0) try out.print(a, "  {s}\n", .{title});
        title = "";
        told += 1;
        const was = p orelse "(end)";
        const is = q orelse "(end)";
        const colors = was.len > 9 and is.len > 9 and was[8] == ' ' and std.mem.eql(u8, was[8..], is[8..]);
        if (colors) try out.print(a, "  ~ {s}   (colors or pictures)\n", .{is[9..]}) else try out.print(a, "  - {s}\n  + {s}\n", .{ was, is });
    }
    return out.items;
}

const Pool = struct {
    io: Io,
    dir: []const u8,
    jobs: []const Job,
    names: []const []const u8,
    update: bool,
    next: std.atomic.Value(usize) = .init(0),
    bad: std.atomic.Value(usize) = .init(0),

    fn work(p: *Pool) void {
        while (true) {
            const i = p.next.fetchAdd(1, .monotonic);
            if (i >= p.jobs.len) return;
            var arena: std.heap.ArenaAllocator = .init(std.heap.smp_allocator);
            defer arena.deinit();
            p.one(arena.allocator(), p.jobs[i], p.names[i]) catch |e| {
                _ = p.bad.fetchAdd(1, .monotonic);
                std.debug.print("{s}: {t}\n", .{ p.names[i], e });
            };
        }
    }

    fn one(p: *Pool, a: Allocator, job: Job, name: []const u8) !void {
        const got = try shoot(a, p.io, p.dir, job, name);
        if (std.mem.indexOf(u8, got, "STRANGE")) |at| {
            std.debug.print("{s}: {s}\n", .{ name, got[at .. std.mem.indexOfScalarPos(u8, got, at, '\n') orelse got.len] });
            return error.Strange;
        }
        const path = try text.fmt(a, "{s}/tests/golden/{s}.txt", .{ p.dir, name });
        const old = Io.Dir.cwd().readFileAlloc(p.io, path, a, .unlimited) catch "";
        if (std.mem.eql(u8, old, got)) return;
        if (p.update) {
            try Io.Dir.cwd().writeFile(p.io, .{ .sub_path = path, .data = got });
            std.debug.print("{s}: {s}\n", .{ name, if (old.len == 0) "new" else "changed" });
            return;
        }
        _ = p.bad.fetchAdd(1, .monotonic);
        std.debug.print("{s}: DIFFERENT\n{s}", .{ name, try explain(a, old, got) });
    }
};

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const args = try init.minimal.args.toSlice(a);
    const dir = args[1];
    var only: std.ArrayList([]const u8) = .empty;
    var update = false;
    for (args[2..]) |x| if (std.mem.eql(u8, x, "update")) {
        update = true;
    } else if (std.mem.eql(u8, x, "talk")) {
        talk = true;
    } else try only.append(a, x);

    _ = setenv("TZ", "UTC", 1);
    tzset();
    yayx.sysinfo.stopped = stopped;
    const raw = try Io.Dir.cwd().readFileAlloc(init.io, try text.fmt(a, "{s}/tests/machine/commands.txt", .{dir}), a, .unlimited);
    var it = std.mem.splitSequence(u8, raw, "\n$ ");
    _ = it.next(); // what the file is about
    while (it.next()) |x| {
        const nl = std.mem.indexOfScalar(u8, x, '\n') orelse x.len;
        try commands.put(a, x[0..nl], if (nl < x.len) try std.mem.concat(a, u8, &.{ x[nl + 1 ..], "\n" }) else "");
    }

    var all: std.ArrayList(Job) = .empty;
    for (Theme.all[0 .. Theme.all.len - 1]) |t| {
        try all.append(a, .{ .run = .{ .theme = t, .tube = true } });
        try all.append(a, .{ .run = .{ .theme = t, .lang = .en, .cols = 80, .rows = 24, .pixels = false } });
        try all.append(a, .{ .make = .{ .theme = t } });
    }
    try all.appendSlice(a, &.{
        .{ .run = .{ .theme = .mohawk_ii, .lang = .en } },
        .{ .run = .{ .theme = .mohawk_ii, .cols = 60, .rows = 20, .pixels = false, .still = true } },
        .{ .run = .{ .theme = .arcade, .lang = .en, .cols = 60, .rows = 20, .still = true } },
        .{ .run = .{ .theme = .matrix, .cols = 120, .all = true } },
        .{ .run = .{ .theme = .nachleuchten, .cols = 120, .all = true } },
        .{ .run = .{ .theme = .nachleuchten, .lang = .en, .cols = 60, .rows = 20, .still = true } },
        .{ .run = .{ .theme = .boss_hp, .cols = 120, .all = true } },
        .{ .run = .{ .theme = .boss_hp, .lang = .en, .cols = 60, .rows = 20, .still = true } },
        .{ .run = .{ .theme = .thermoptik, .lang = .en, .cols = 60, .rows = 20, .still = true } },
        .{ .run = .{ .theme = .crt84, .cols = 120, .all = true } },
        .{ .run = .{ .theme = .crt84, .lang = .en, .cols = 60, .rows = 20, .still = true } },
        .{ .run = .{ .theme = .railgun, .cols = 120, .all = true } },
        .{ .run = .{ .theme = .railgun, .lang = .en, .cols = 60, .rows = 20, .still = true } },
        .{ .run = .{ .theme = .matrix, .cols = 120, .rabbit = false } },
        .{ .run = .{ .theme = .matrix, .lang = .en, .cols = 60, .rows = 20, .still = true } },
        .{ .make = .{ .theme = .mohawk_ii, .lang = .en, .cols = 60 } },
        .{ .make = .{ .theme = .crt84, .lang = .en, .cols = 60 } },
        .{ .signal = .mohawk_ii },
        .{ .signal = .arcade },
        .{ .race = true },
        .{ .race = false },
        .{ .case = .de },
        .{ .case = .en },
        .{ .report = .de },
        .{ .report = .en },
        .{ .setup = .{ .lang = .de, .cols = 116, .rows = 30, .pixels = true } },
        .{ .setup = .{ .lang = .en, .cols = 100, .rows = 40 } },
        .{ .setup = .{ .lang = .de, .cols = 60, .rows = 18 } },
    });
    var jobs: std.ArrayList(Job) = .empty;
    var names: std.ArrayList([]const u8) = .empty;
    for (all.items) |j| {
        const n = try nameOf(a, j);
        const wanted = only.items.len == 0 or for (only.items) |x| {
            if (std.mem.indexOf(u8, n, x) != null) break true;
        } else false;
        if (!wanted) continue;
        try jobs.append(a, j);
        try names.append(a, n);
    }
    try Io.Dir.cwd().createDirPath(init.io, try text.fmt(a, "{s}/tests/golden", .{dir}));
    var pool: Pool = .{ .io = init.io, .dir = dir, .jobs = jobs.items, .names = names.items, .update = update };
    const threads = try a.alloc(std.Thread, @min(jobs.items.len, @max(1, (std.Thread.getCpuCount() catch 2) / 2)));
    for (threads) |*t| t.* = try .spawn(.{}, Pool.work, .{&pool});
    for (threads) |t| t.join();
    const bad = pool.bad.load(.monotonic);
    if (bad > 0) {
        std.debug.print("golden: {d} of {d} differ. Meant to? zig build golden -- update\n", .{ bad, jobs.items.len });
        std.process.exit(1);
    }
    std.debug.print("golden: {d} files, all the same\n", .{jobs.items.len});
}
