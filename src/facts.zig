// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! What the setup tells about the system. Only reads; never starts yay.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const case = @import("case.zig");
const config = @import("config.zig");
const look = @import("look.zig");
const report = @import("report.zig");
const runner = @import("runner.zig");
const sysinfo = @import("sysinfo.zig");
const text = @import("text.zig");
const Error = text.Error;
const Lang = @import("lang.zig").Lang;

pub const window_font = "BlexMono Nerd Font Mono"; // IBM Plex Mono

pub const Facts = struct {
    arena: std.heap.ArenaAllocator,
    /// Empty: unknown.
    me: []const u8 = "",
    config: []const u8 = "",
    terminal: []const u8 = "",
    yay: []const u8 = "",
    alpm: []const u8 = "",
    plex: bool = false,
    pulse: ?sysinfo.Pulse = null,
    /// "host · device · kernel"
    machine: []const u8 = "",
    report: ?report.Standing = null,
    crashes: usize = 0,
    /// Start of what is known about crashes, 0: nothing.
    crashes_since: f64 = 0,
    /// Runs in which the drawing gave way to plain yay.
    failures: usize = 0,

    pub fn gather(app: runner.App, l: Lang) Error!Facts {
        var f: Facts = .{ .arena = .init(app.gpa) };
        errdefer f.arena.deinit();
        const a = f.arena.allocator();
        const k: look.Look = .{ .a = a, .h = .{ .io = app.io, .env = app.env }, .l = l };
        f.me = try home(k, std.process.executablePathAlloc(app.io, a) catch "");
        var buf: [Io.Dir.max_path_bytes]u8 = undefined;
        f.config = try home(k, try a.dupe(u8, config.configPath(app.env, &buf) orelse ""));
        switch (runner.terminal(app.env)) {
            .kitty => {
                var it = std.mem.tokenizeAny(u8, try k.ask(&.{ "kitty", "--version" }, 3), " \r\n");
                f.terminal = try text.fmt(a, "kitty {s}", .{if (it.next() != null) it.next() orelse "" else ""});
            },
            .ghostty => if (app.env.get("TERM_PROGRAM_VERSION")) |v| {
                f.terminal = try text.fmt(a, "ghostty {s}", .{v});
            } else {
                var it = std.mem.tokenizeAny(u8, try k.ask(&.{ "ghostty", "+version" }, 3), " \r\n");
                f.terminal = try text.fmt(a, "ghostty {s}", .{if (it.next() != null) it.next() orelse "" else ""});
            },
            .other => f.terminal = app.env.get("TERM_PROGRAM") orelse app.env.get("TERM") orelse "",
        }
        f.yay = installed(k, "yay") catch "";
        f.alpm = library(k) catch "";
        f.plex = text.has(try k.ask(&.{ "fc-list", window_font, "family" }, 3), window_font);
        const sys: sysinfo.Sys = .load(a, app.io);
        f.pulse = sys.pulse;
        var machine: text.Buf = .empty;
        for ([_][]const u8{ sys.host, sys.device, sys.kernel }) |s| if (s.len > 0) {
            if (machine.items.len > 0) try machine.appendSlice(a, " · ");
            try machine.appendSlice(a, s);
        };
        f.machine = machine.items;
        f.report = try report.standing(k);
        const traces = try case.memory(k);
        f.crashes = traces.crashes.len;
        f.crashes_since = traces.since;
        const log = try text.fmt(a, "{s}/yayx/error.log", .{try k.base("XDG_STATE_HOME", ".local/state")});
        if (Io.Dir.cwd().readFileAlloc(app.io, log, a, .limited(1 << 20))) |raw| f.failures = std.mem.count(u8, raw, "\n") else |_| {}
        return f;
    }

    pub fn deinit(f: *Facts) void {
        f.arena.deinit();
    }
};

fn home(k: look.Look, path: []const u8) Error![]const u8 {
    const h = k.h.env.get("HOME") orelse "";
    if (h.len < 2 or !std.mem.startsWith(u8, path, h)) return path;
    return text.fmt(k.a, "~{s}", .{path[h.len..]});
}

/// Version of a package, whichever way it was built: `name`, `name-bin` or `name-git`.
fn installed(k: look.Look, name: []const u8) ![]const u8 {
    var d = try Io.Dir.cwd().openDir(k.h.io, "/var/lib/pacman/local", .{ .iterate = true });
    defer d.close(k.h.io);
    var it = d.iterate();
    while (try it.next(k.h.io)) |e| {
        if (!std.mem.startsWith(u8, e.name, name)) continue;
        for ([_][]const u8{ "-bin-", "-git-", "-" }) |mid| {
            const rest = e.name[name.len..];
            if (std.mem.startsWith(u8, rest, mid) and rest.len > mid.len and std.ascii.isDigit(rest[mid.len])) return k.a.dupe(u8, rest[mid.len..]);
        }
    }
    return "";
}

/// `libalpm.so` → `libalpm.so.16` → `libalpm.so.16.0.1`
fn library(k: look.Look) ![]const u8 {
    var name: []const u8 = "libalpm.so";
    for (0..2) |_| {
        var buf: [Io.Dir.max_path_bytes]u8 = undefined;
        const n = try Io.Dir.cwd().readLink(k.h.io, try text.fmt(k.a, "/usr/lib/{s}", .{name}), &buf);
        name = try k.a.dupe(u8, std.fs.path.basename(buf[0..n]));
    }
    return name[@min(name.len, "libalpm.so.".len)..];
}
