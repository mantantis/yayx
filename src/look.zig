// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! Read-only questions to the system: helper programs, directories, usual paths.
//! Whatever fails simply answers with nothing.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const linux = std.os.linux;
const text = @import("text.zig");
const Lang = @import("lang.zig").Lang;
const Error = text.Error;
const fmt = text.fmt;

/// Access to the system.
pub const Host = struct {
    io: Io,
    env: *const std.process.Environ.Map,
    /// Where the system starts, and who answers for its programs; both only differ in the golden pictures.
    root: []const u8 = "",
    stand_in: ?*const fn (argv: []const []const u8) []const u8 = null,
};

pub const Look = struct {
    a: Allocator,
    h: Host,
    l: Lang,

    pub fn t(k: Look, en: []const u8, de: []const u8) []const u8 {
        return if (k.l == .en) en else de;
    }

    /// Output of a read-only helper program, empty if anything goes wrong.
    pub fn ask(k: Look, argv: []const []const u8, seconds: i64) Error![]const u8 {
        if (k.h.stand_in) |answer| return answer(argv);
        var env = try k.h.env.clone(k.a);
        try env.put("LC_ALL", "C");
        const limit: Io.Timeout = .{ .duration = .{ .raw = .fromSeconds(seconds), .clock = .awake } };
        const r = std.process.run(k.a, k.h.io, .{
            .argv = argv,
            .environ_map = &env,
            .stdout_limit = .limited(16 << 20),
            .stderr_limit = .limited(1 << 20),
            .timeout = limit.toDeadline(k.h.io),
        }) catch return "";
        return r.stdout;
    }

    /// `ask` with names at the end, which never count as options.
    pub fn askAbout(k: Look, head: []const []const u8, names: []const []const u8) Error![]const u8 {
        if (names.len == 0) return "";
        return k.ask(try std.mem.concat(k.a, []const u8, &.{ head, &.{"--"}, names }), 5);
    }

    /// `$XDG_…` or its usual place below the home directory.
    pub fn base(k: Look, variable: []const u8, fallback: []const u8) Error![]const u8 {
        const v = k.h.env.get(variable) orelse "";
        if (v.len > 0) return v;
        return fmt(k.a, "{s}/{s}", .{ k.h.env.get("HOME") orelse "", fallback });
    }

    pub fn buildDir(k: Look) Error![]const u8 {
        const path = try fmt(k.a, "{s}/yay/config.json", .{try k.base("XDG_CONFIG_HOME", ".config")});
        if (Io.Dir.cwd().readFileAlloc(k.h.io, path, k.a, .limited(1 << 20))) |raw| {
            if (std.json.parseFromSliceLeaky(std.json.Value, k.a, raw, .{})) |doc| {
                if (doc == .object) if (doc.object.get("buildDir")) |v| if (v == .string and v.string.len > 0) {
                    if (!std.mem.startsWith(u8, v.string, "~/")) return v.string;
                    return fmt(k.a, "{s}{s}", .{ k.h.env.get("HOME") orelse "", v.string[1..] });
                };
            } else |_| {}
        } else |_| {}
        return fmt(k.a, "{s}/yay", .{try k.base("XDG_CACHE_HOME", ".cache")});
    }

    /// `path` as it is to be opened.
    pub fn at(k: Look, path: []const u8) Error![]const u8 {
        return std.mem.concat(k.a, u8, &.{ k.h.root, path });
    }

    pub fn isDir(k: Look, path: []const u8) bool {
        var d = Io.Dir.cwd().openDir(k.h.io, k.at(path) catch return false, .{}) catch return false;
        d.close(k.h.io);
        return true;
    }

    /// Space taken by the files below `path`, in blocks like `du`.
    pub fn dirSize(k: Look, path: []const u8) f64 {
        var d = Io.Dir.cwd().openDir(k.h.io, k.at(path) catch return 0, .{ .iterate = true }) catch return 0;
        defer d.close(k.h.io);
        var it = d.walk(k.a) catch return 0;
        defer it.deinit();
        var blocks: u64 = 0;
        var files: usize = 0;
        while (files < 300_000) {
            const e = (it.next(k.h.io) catch continue) orelse break;
            if (e.kind == .directory) continue;
            files += 1;
            var st: linux.Statx = undefined;
            if (linux.errno(linux.statx(e.dir.handle, e.basename, linux.AT.SYMLINK_NOFOLLOW, .{ .BLOCKS = true }, &st)) == .SUCCESS) blocks += st.blocks;
        }
        return text.flt(blocks) * 512;
    }

    /// Writes next to the old file and swaps them, so that a crash never leaves half a file.
    /// What runs and crashes on a computer is nobody else's business, so only its owner may read it.
    pub fn replace(k: Look, path: []const u8, data: []const u8) !void {
        const cwd = Io.Dir.cwd();
        try cwd.createDirPath(k.h.io, std.fs.path.dirname(path).?);
        const tmp = try fmt(k.a, "{s}.tmp", .{path});
        cwd.deleteFile(k.h.io, tmp) catch {}; // a leftover would keep its permissions
        try cwd.writeFile(k.h.io, .{ .sub_path = tmp, .data = data, .flags = .{ .exclusive = true, .permissions = .fromMode(0o600) } });
        try cwd.rename(tmp, cwd, path, k.h.io);
    }
};

/// One field of `pacman -Qi`, for the package `name`; wrapped lists come back in one line.
pub fn field(a: Allocator, info: []const u8, name: []const u8, key: []const u8) Error![]const u8 {
    var out: text.Buf = .empty;
    var here = false;
    var open = false;
    var it = std.mem.splitScalar(u8, info, '\n');
    while (it.next()) |line| {
        if (std.mem.indexOf(u8, line, " : ")) |at| {
            const k = text.trim(line[0..at]);
            if (std.mem.eql(u8, k, "Name")) here = std.mem.eql(u8, text.trim(line[at + 3 ..]), name);
            open = here and std.mem.eql(u8, k, key);
            if (open) try out.appendSlice(a, text.trim(line[at + 3 ..]));
        } else if (open and line.len > 0 and line[0] == ' ') {
            try out.append(a, ' ');
            try out.appendSlice(a, text.trim(line));
        } else open = false;
    }
    return out.items;
}

pub fn fileUrl(a: Allocator, path: []const u8) Error![]const u8 {
    var out: text.Buf = .empty;
    try out.appendSlice(a, "file://");
    for (path) |ch| {
        if (std.ascii.isAlphanumeric(ch) or std.mem.indexOfScalar(u8, "_.-~/", ch) != null) try out.append(a, ch) else try out.print(a, "%{X:0>2}", .{ch});
    }
    return out.items;
}

pub fn join(a: Allocator, x: []const u8, y: []const u8) Error![]const u8 {
    return fmt(a, "{s}{s}", .{ x, y });
}
