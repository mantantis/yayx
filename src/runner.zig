// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! From the configuration to something that draws: streams, tables, the demo.
//! Shared by the command line and the setup.

const std = @import("std");
const Io = std.Io;
const config = @import("config.zig");
const cycle = @import("cycle.zig");
const demo = @import("demo.zig");
const ichor = @import("ichor.zig");
const kitty = @import("kitty.zig");
const lang = @import("lang.zig");
const pty = @import("pty.zig");
const report = @import("report.zig");
const sprites = @import("sprites.zig");
const stream = @import("stream.zig");
const sysinfo = @import("sysinfo.zig");
const theme = @import("theme.zig");
const Lang = lang.Lang;

pub const version = "0.1.0-dev";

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

pub fn inKitty(env: *const std.process.Environ.Map) bool {
    if (env.get("TMUX") != null) return false;
    return env.get("KITTY_WINDOW_ID") != null or std.mem.indexOf(u8, env.get("TERM") orelse "", "kitty") != null;
}

pub fn tableView(app: App, cfg: config.Config, l: Lang) report.View {
    const env = app.env;
    const t = cfg.theme;
    return .{
        .a = app.arena,
        .c = .of(t, .load(app.gpa, app.io, env), ichor.load(app.gpa, app.io, env)),
        .kanji = theme.kanji(t),
        .l = l,
        .greek = cfg.greek_names,
        .width = @max(40, pty.Window.get().ws.col -| 1),
        .cols = if (Io.File.stdout().isTty(app.io) catch false) pty.Window.get().ws.col else std.math.maxInt(usize),
        .links = (Io.File.stdout().isTty(app.io) catch false) and linksWork(env),
        .today = sysinfo.today() orelse 0,
    };
}

pub fn withOwl(app: App, cfg: config.Config, pixels: bool, view: report.View) !report.View {
    if (cfg.theme != .mohawk or cfg.icons == .off or !pixels) return view;
    const arena = app.arena;
    const palette: theme.Palette = .load(app.gpa, app.io, app.env);
    const sheet = try arena.create(sprites.Sheet);
    sheet.* = try .init(arena, palette);
    const kit = try arena.create(theme.Kit);
    kit.* = .init(arena, cfg.theme, palette, .{}, sheet, cfg.greek_names, cfg.icons);
    var out = view;
    out.owl = kit;
    return out;
}

/// The Linux console shows links as garbage.
pub fn linksWork(env: *const std.process.Environ.Map) bool {
    const term = env.get("TERM") orelse "";
    return !std.mem.eql(u8, term, "linux") and !std.mem.eql(u8, term, "dumb");
}

pub fn newStream(app: App, cfg: config.Config, pixels: bool, l: Lang, with_facts: bool) !*stream.Stream {
    const arena = app.arena;
    const roles = ichor.load(app.gpa, app.io, app.env);
    const window: pty.Window = .get();
    var px: ?*kitty.Pixels = null;
    if (pixels) {
        var seed: [4]u8 = undefined;
        app.io.random(&seed);
        px = try arena.create(kitty.Pixels);
        px.?.* = try .init(app.gpa, roles, window.cell() orelse .{}, std.mem.readInt(u32, &seed, .little));
    }
    const palette: theme.Palette = .load(app.gpa, app.io, app.env);
    var sheet: ?*sprites.Sheet = null;
    if (px != null and (cfg.theme != .mohawk_ii or cfg.cycles)) {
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
        .icons = cfg.icons,
        .cycles = cfg.cycles,
        .lang = l,
        .greek = cfg.greek_names,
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
pub fn playDemo(app: App, cfg: config.Config, pixels: bool, l: Lang, banner: bool, skippable: bool) !bool {
    const s = try newStream(app, cfg, pixels, l, true);
    defer closeStream(s);
    const io = app.io;
    if (s.o.report) |*r| r.extra = try report.sample(app.arena, l, sysinfo.today() orelse 0);
    if (banner) try writeStdout(io, if (cfg.cycles)
        try s.title((try cycle.cardFor(app.arena, &.{"-Syu"})).?, cycle.count(app.gpa, io, app.env, false), "yay -Syu", true)
    else
        try s.opening(demo.command(l), true, pulseRests(app.env)));
    for (try demo.tape(app.arena, l, s.o.cols)) |piece| {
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
    try writeStdout(io, try s.report(pty.clock()));
    try writeStdout(io, if (cfg.cycles) try s.forecast(0, pty.clock()) else try s.demoDone());
    return true;
}
