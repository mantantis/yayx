// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! From the configuration to something that draws: streams, tables, the demo.
//! Shared by the command line and the setup.

const std = @import("std");
const Io = std.Io;
const config = @import("config.zig");
const demo = @import("demo.zig");
const episode = @import("episode.zig");
const ichor = @import("ichor.zig");
const kitty = @import("kitty.zig");
const lang = @import("lang.zig");
const pty = @import("pty.zig");
const report = @import("report.zig");
const sprites = @import("sprites.zig");
const stream = @import("stream.zig");
const sysinfo = @import("sysinfo.zig");
const text = @import("text.zig");
const theme = @import("theme.zig");
const Lang = lang.Lang;

pub const version = "0.1.0";

/// What the process was given. `arena` lives as long as whatever is built from it.
pub const App = struct {
    gpa: std.mem.Allocator,
    arena: std.mem.Allocator,
    io: Io,
    env: *const std.process.Environ.Map,
};

pub fn writeStdout(io: Io, bytes: []const u8) !void {
    Io.File.stdout().writeStreamingAll(io, bytes) catch |err| switch (err) {
        error.BrokenPipe => {},
        else => return err,
    };
}

/// `random` becomes one of the others.
pub fn drawn(io: Io, t: config.Theme) config.Theme {
    if (t != .random) return t;
    var seed: [8]u8 = undefined;
    io.random(&seed);
    return config.Theme.all[std.mem.readInt(u64, &seed, .little) % (config.Theme.all.len - 1)];
}

pub const Terminal = enum { other, kitty, ghostty };

pub const Graphics = struct {
    pictures: bool = false,
    animations: bool = false,
    bg: text.Rgb = .black,
};

/// Which graphics-capable terminal we are directly inside. Inside tmux graphics stay off.
/// Ghostty is checked before `KITTY_WINDOW_ID` because launching Ghostty from a kitty shell
/// inherits `KITTY_WINDOW_ID`.
pub fn terminal(env: *const std.process.Environ.Map) Terminal {
    if (env.get("TMUX") != null) return .other;
    const prog = env.get("TERM_PROGRAM") orelse "";
    const term = env.get("TERM") orelse "";
    if (std.mem.eql(u8, prog, "ghostty") or std.mem.indexOf(u8, term, "ghostty") != null) return .ghostty;
    if (env.get("KITTY_WINDOW_ID") != null or std.mem.indexOf(u8, term, "kitty") != null) return .kitty;
    return .other;
}

pub fn versionAtLeast(raw: []const u8, min_major: u32, min_minor: u32) bool {
    var it = std.mem.splitScalar(u8, raw, '.');
    const maj = parseLead(it.next() orelse return false) orelse return false;
    if (maj != min_major) return maj > min_major;
    const min = parseLead(it.next() orelse return false) orelse return false;
    return min >= min_minor;
}

fn parseLead(s: []const u8) ?u32 {
    var end: usize = 0;
    while (end < s.len and std.ascii.isDigit(s[end])) end += 1;
    if (end == 0) return null;
    return std.fmt.parseInt(u32, s[0..end], 10) catch null;
}

pub fn graphics(env: *const std.process.Environ.Map) Graphics {
    return switch (terminal(env)) {
        .kitty => .{ .pictures = true, .animations = true },
        .ghostty => .{
            .pictures = true,
            .animations = if (env.get("TERM_PROGRAM_VERSION")) |v| versionAtLeast(v, 1, 4) else false,
        },
        .other => .{},
    };
}

pub fn inKitty(env: *const std.process.Environ.Map) bool {
    return terminal(env) == .kitty;
}

pub fn tableView(app: App, cfg: config.Config, l: Lang) report.View {
    const env = app.env;
    const t = cfg.theme;
    return .{
        .a = app.arena,
        .c = .of(t, .load(app.gpa, app.io, env), ichor.load(app.gpa, app.io, env)),
        .kanji = theme.kanji(t),
        .l = l,
        .width = @max(40, pty.Window.get().ws.col -| 1),
        .cols = if (Io.File.stdout().isTty(app.io) catch false) pty.Window.get().ws.col else std.math.maxInt(usize),
        .links = (Io.File.stdout().isTty(app.io) catch false) and linksWork(env),
        .today = sysinfo.today() orelse 0,
    };
}

/// The Linux console shows links as garbage.
pub fn linksWork(env: *const std.process.Environ.Map) bool {
    const term = env.get("TERM") orelse "";
    return !std.mem.eql(u8, term, "linux") and !std.mem.eql(u8, term, "dumb");
}

pub fn newStream(app: App, cfg: config.Config, gfx: Graphics, l: Lang, with_facts: bool) !*stream.Stream {
    const arena = app.arena;
    const roles = ichor.load(app.gpa, app.io, app.env);
    const window: pty.Window = .get();
    var px: ?*kitty.Pixels = null;
    if (gfx.pictures) {
        var seed: [4]u8 = undefined;
        app.io.random(&seed);
        px = try arena.create(kitty.Pixels);
        px.?.* = try .init(app.gpa, roles, window.cell() orelse .{}, std.mem.readInt(u32, &seed, .little));
        px.?.animations = gfx.animations;
        px.?.bg = gfx.bg;
    }
    const palette: theme.Palette = .load(app.gpa, app.io, app.env);
    var sheet: ?*sprites.Sheet = null;
    if (px != null and cfg.theme != .mohawk_ii) {
        sheet = try arena.create(sprites.Sheet);
        sheet.?.* = try .init(app.gpa, palette);
    }
    const sys = try arena.create(sysinfo.Sys);
    sys.* = if (with_facts) .load(arena, app.io) else .{ .keep = arena, .io = app.io };
    return .create(app.gpa, px, .{
        .theme = cfg.theme,
        .roles = roles,
        .palette = palette,
        .sheet = sheet,
        .tube = cfg.tube,
        .fx = cfg.fx(),
        .lang = l,
        .features = .{ .manifest = cfg.manifest, .download = cfg.download_graph, .forge = cfg.install_mosaic, .hooks = cfg.hook_stage },
        .cols = @max(20, window.ws.col),
        .rows = @max(4, window.ws.row),
        .now = pty.clock(),
        .sys = sys,
        .links = pty.interactive() and linksWork(app.env),
        .report = if (cfg.report) .{ .host = .{ .io = app.io, .env = app.env }, .always_full = cfg.report_always_full } else null,
    });
}

pub fn closeStream(s: *stream.Stream) void {
    if (s.px) |px| px.deinit();
    if (s.o.sheet) |sheet| sheet.deinit();
    s.destroy();
}

/// `YAYX_PULSE=still` keeps the update pulse from moving.
pub fn pulseRests(env: *const std.process.Environ.Map) bool {
    const v = env.get("YAYX_PULSE") orelse return false;
    for ([_][]const u8{ "starr", "still", "aus", "off" }) |w| if (std.ascii.eqlIgnoreCase(v, w)) return true;
    return false;
}

/// Plays the sample upgrade. With `skippable`, a key ends it early; false if one did.
pub fn playDemo(app: App, cfg: config.Config, gfx: Graphics, l: Lang, banner: bool, skippable: bool) !bool {
    const s = try newStream(app, cfg, gfx, l, true);
    defer closeStream(s);
    const io = app.io;
    if (s.o.report) |*r| r.extra = try report.sample(app.arena, l, sysinfo.today() orelse 0);
    const framed = cfg.tube and theme.kanji(s.kit.theme);
    if (banner) try writeStdout(io, if (framed)
        try s.title((try episode.cardFor(app.arena, &.{"-Syu"})).?, episode.count(app.gpa, io, app.env, false), "yay -Syu", true)
    else
        try s.opening(demo.command(l), true, pulseRests(app.env), pty.clock()));
    while (s.storm != null) { // nothing to show underneath, unlike in a real run
        if (skippable) {
            if (pty.keyWithin(s.patience())) return false;
        } else try io.sleep(.fromMilliseconds(s.patience()), .awake);
        try writeStdout(io, try s.tick(pty.clock()));
    }
    for (try demo.tape(app.arena, l, s.o.cols, cfg.theme)) |piece| {
        if (piece.bytes.len > 0) try writeStdout(io, try s.feed(piece.bytes, pty.clock()));
        const end = pty.clock() + piece.pause;
        while (true) {
            const left = end - pty.clock();
            if (left <= 0) break;
            const ms: c_int = @intFromFloat(@min(left * 1000, @as(f64, @floatFromInt(s.patience()))) + 1);
            if (skippable) {
                if (pty.keyWithin(ms)) return false;
            } else try io.sleep(.fromMilliseconds(ms), .awake);
            try writeStdout(io, try s.tick(pty.clock()));
        }
    }
    try writeStdout(io, try s.finish(pty.clock()));
    try pty.curtain(s, 0, &pty.toScreen);
    try writeStdout(io, if (framed) try s.forecast(0, pty.clock()) else try s.demoDone());
    return true;
}

test "terminal and graphics detection for kitty, ghostty and tmux" {
    const testing = std.testing;
    try testing.expect(versionAtLeast("1.4.0-arch2", 1, 4));
    try testing.expect(versionAtLeast("1.4.0", 1, 4));
    try testing.expect(versionAtLeast("1.5.2", 1, 4));
    try testing.expect(versionAtLeast("2.0.0", 1, 4));
    try testing.expect(!versionAtLeast("1.3.9", 1, 4));
    try testing.expect(!versionAtLeast("1.1.0", 1, 4));
    try testing.expect(!versionAtLeast("", 1, 4));

    var env: std.process.Environ.Map = .init(testing.allocator);
    defer env.deinit();
    try testing.expectEqual(Terminal.other, terminal(&env));
    try testing.expectEqual(Graphics{}, graphics(&env));

    try env.put("KITTY_WINDOW_ID", "12");
    try testing.expectEqual(Terminal.kitty, terminal(&env));
    try testing.expectEqual(Graphics{ .pictures = true, .animations = true }, graphics(&env));

    // Ghostty launched from kitty inherits KITTY_WINDOW_ID; Ghostty must win.
    try env.put("TERM_PROGRAM", "ghostty");
    try env.put("TERM", "xterm-ghostty");
    try env.put("TERM_PROGRAM_VERSION", "1.3.1");
    try testing.expectEqual(Terminal.ghostty, terminal(&env));
    try testing.expectEqual(Graphics{ .pictures = true, .animations = false }, graphics(&env));

    try env.put("TERM_PROGRAM_VERSION", "1.4.0-arch2");
    try testing.expectEqual(Graphics{ .pictures = true, .animations = true }, graphics(&env));

    try env.put("TMUX", "/tmp/tmux-1000/default,123,0");
    try testing.expectEqual(Terminal.other, terminal(&env));
    try testing.expectEqual(Graphics{}, graphics(&env));
}
