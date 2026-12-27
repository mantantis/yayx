// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! Runs any program through the PTY runner and breaks the drawing on purpose.
//!
//! Usage: ptytest <none|raw|error|panic|segv|stack|loop|late> <word> <error log> <program> [args...]
//! The failure happens while the line containing <word> is being drawn, or with
//! "late" after the run, where crashes are noted and the preview is drawn. "the curtain"
//! as <word> means the closing line, "the start" the time before the program runs. With TUBE in the environment the picture tube is on.

const std = @import("std");
const yayx = @import("yayx");

pub const panic = std.debug.FullPanic(yayx.pty.onPanic);

const Kind = enum { none, raw, @"error", panic, segv, stack, loop, late };
var kind: Kind = .none;
var word: []const u8 = "";

fn sabotage(line: []const u8) error{OutOfMemory}!void {
    if (std.mem.indexOf(u8, line, word) == null) return;
    switch (kind) {
        .none, .raw, .late => {},
        .@"error" => return error.OutOfMemory,
        .panic => {
            var n: u8 = 255;
            std.mem.doNotOptimizeAway(&n);
            n += 1;
        },
        .segv => {
            var at: usize = 16;
            std.mem.doNotOptimizeAway(&at);
            @as(*volatile u8, @ptrFromInt(at)).* = 1;
        },
        .loop => {
            var on = true;
            while (on) std.mem.doNotOptimizeAway(&on);
        },
        .stack => std.mem.doNotOptimizeAway(dive(1)),
    }
}

fn dive(n: usize) usize {
    var pad: [4096]u8 = undefined;
    std.mem.doNotOptimizeAway(&pad);
    return if (n == 0) 0 else dive(n + 1) + pad[n % pad.len];
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    kind = std.meta.stringToEnum(Kind, args[1]).?;
    word = args[2];
    var rest: std.ArrayList([]const u8) = .empty;
    for (args[5..]) |a| try rest.append(init.arena.allocator(), a);
    try yayx.pty.standBy(init.arena.allocator(), args[4], rest.items, .{ .error_log = args[3] });
    try sabotage("the start");
    const w: yayx.pty.Window = .get();
    const tube = init.environ_map.get("TUBE") != null;
    var px: yayx.kitty.Pixels = try .init(init.gpa, .{}, .{ .w = 6, .h = 13 }, 1);
    const s: *yayx.stream.Stream = try .create(init.gpa, if (tube) &px else null, .{
        .tube = tube,
        .cols = w.ws.col,
        .rows = w.ws.row,
        .now = yayx.pty.clock(),
        .probe = &sabotage,
    });
    if (tube) yayx.pty.toScreen(try s.opening("yay -Syu", true, true, yayx.pty.clock()));
    const code = yayx.pty.run(init.gpa, args[4], rest.items, .{
        .stream = if (kind == .raw) null else s,
        .error_log = args[3],
    });
    if (kind == .late) @panic("too late to matter");
    std.process.exit(code);
}
