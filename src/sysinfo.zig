// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! Read-only facts about this machine: name, model, kernel, package count, the
//! update history and typical hook run times. Everything is optional; whatever
//! cannot be read is simply not shown.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const text = @import("text.zig");
const lines = @import("lines.zig");

pub const pacman_log = "/var/log/pacman.log";
pub const days_shown = 30;

const Tm = extern struct {
    sec: c_int,
    min: c_int,
    hour: c_int,
    mday: c_int,
    mon: c_int,
    year: c_int,
    wday: c_int,
    yday: c_int,
    isdst: c_int,
    gmtoff: c_long,
    zone: ?[*:0]const u8,
};
extern "c" fn time(t: ?*c_long) c_long;
extern "c" fn localtime_r(t: *const c_long, out: *Tm) ?*Tm;

pub fn dayNumber(y_raw: i64, m: i64, d: i64) i64 {
    const y = if (m <= 2) y_raw - 1 else y_raw;
    const era = @divFloor(y, 400);
    const yoe = y - era * 400;
    const doy = @divFloor(153 * (if (m > 2) m - 3 else m + 9) + 2, 5) + d - 1;
    return era * 146097 + yoe * 365 + @divFloor(yoe, 4) - @divFloor(yoe, 100) + doy;
}

/// Stands still in the golden pictures; null in the program.
pub var stopped: ?c_long = null;

/// Seconds since 1970.
pub fn epoch() f64 {
    if (stopped) |t| return @floatFromInt(t);
    var ts: std.os.linux.timespec = undefined;
    if (std.os.linux.errno(std.os.linux.clock_gettime(.REALTIME, &ts)) != .SUCCESS) return 0;
    return text.flt(ts.sec) + text.flt(ts.nsec) / 1e9;
}

pub const Local = struct { year: u32, month: u32, day: u32, hour: u32, minute: u32 };

pub fn localTime() ?Local {
    return localAt(stopped orelse time(null));
}

pub fn localAt(now: c_long) ?Local {
    var tm: Tm = undefined;
    if (localtime_r(&now, &tm) == null or tm.year < 0) return null;
    return .{ .year = @intCast(tm.year + 1900), .month = @intCast(tm.mon + 1), .day = @intCast(tm.mday), .hour = @intCast(tm.hour), .minute = @intCast(tm.min) };
}

pub fn today() ?i64 {
    const t = localTime() orelse return null;
    return dayNumber(t.year, t.month, t.day);
}

/// Day number of a text beginning with "2026-12-24".
pub fn isoDay(s: []const u8) ?i64 {
    if (s.len < 10 or s[4] != '-' or s[7] != '-') return null;
    const m = num(s[5..7]) orelse return null;
    const d = num(s[8..10]) orelse return null;
    if (m < 1 or m > 12 or d < 1 or d > 31) return null;
    return dayNumber(num(s[0..4]) orelse return null, m, d);
}

/// The inverse of `isoDay`.
pub fn isoDate(a: Allocator, day: i64) Allocator.Error![]const u8 {
    const z = day;
    const era = @divFloor(z, 146097);
    const doe = z - era * 146097;
    const yoe = @divFloor(doe - @divFloor(doe, 1460) + @divFloor(doe, 36524) - @divFloor(doe, 146096), 365);
    const doy = doe - (365 * yoe + @divFloor(yoe, 4) - @divFloor(yoe, 100));
    const mp = @divFloor(5 * doy + 2, 153);
    const m = if (mp < 10) mp + 3 else mp - 9;
    const y = yoe + era * 400 + @as(i64, if (m <= 2) 1 else 0);
    return text.fmt(a, "{d:0>4}-{d:0>2}-{d:0>2}", .{ @as(u32, @intCast(y)), @as(u32, @intCast(m)), @as(u32, @intCast(doy - @divFloor(153 * mp + 2, 5) + 1)) });
}

fn num(s: []const u8) ?i64 {
    return std.fmt.parseInt(u16, s, 10) catch null;
}

/// Day number of "[2026-12-23T…".
fn dayOf(line: []const u8) ?i64 {
    if (line.len < 20 or line[0] != '[' or line[11] != 'T') return null;
    return isoDay(line[1..]);
}

/// Seconds since 1970 of "[2026-12-23T10:00:00+0100…".
pub fn epochOf(line: []const u8) ?f64 {
    const s = secondOf(line) orelse return null;
    if (line.len < 25 or (line[20] != '+' and line[20] != '-')) return null;
    const off = (num(line[21..23]) orelse return null) * 3600 + (num(line[23..25]) orelse return null) * 60;
    return text.flt((s - comptime dayNumber(1970, 1, 1) * 86400) - if (line[20] == '-') -off else off);
}

fn secondOf(line: []const u8) ?i64 {
    const day = dayOf(line) orelse return null;
    const h = num(line[12..14]) orelse return null;
    const m = num(line[15..17]) orelse return null;
    return day * 86400 + h * 3600 + m * 60 + (num(line[18..20]) orelse return null);
}

pub const Pulse = struct {
    /// Updated packages per day, oldest first, the last one is today.
    days: [days_shown]u32 = @splat(0),
    /// Days since the last update and the number of packages in it.
    ago: i64 = 0,
    packages: u32 = 0,
};

pub fn pulse(log: []const u8, now: i64) ?Pulse {
    var out: Pulse = .{};
    var last: ?i64 = null;
    var it = std.mem.splitScalar(u8, log, '\n');
    while (it.next()) |line| {
        const day = dayOf(line) orelse continue;
        const end = std.mem.indexOfScalar(u8, line, ']') orelse continue;
        if (!std.mem.startsWith(u8, line[end..], "] [ALPM] upgraded ")) continue;
        if (last == null or day > last.?) {
            last = day;
            out.packages = 0;
        }
        if (day == last.?) out.packages += 1;
        const back = now - day;
        if (back >= 0 and back < days_shown) out.days[days_shown - 1 - @as(usize, @intCast(back))] += 1;
    }
    out.ago = now - (last orelse return null);
    return out;
}

/// What the log knows about one package.
pub const Past = struct {
    pub const Update = struct { at: f64, step: lines.Jump.Size };

    /// Where the log begins.
    from: f64 = 0,
    updates: []const Update = &.{},

    /// Days from one update to the next, null when there were too few to say.
    pub fn rhythm(p: Past) ?f64 {
        const n = p.updates.len;
        if (n < 3) return null;
        return (p.updates[n - 1].at - p.updates[0].at) / 86400 / text.flt(n - 1);
    }
};

/// Every update of a package before `end`, oldest first.
pub fn past(a: Allocator, log: []const u8, name: []const u8, end: f64) Allocator.Error!Past {
    var out: Past = .{ .from = end };
    var list: std.ArrayList(Past.Update) = .empty;
    const mark = "] [ALPM] upgraded ";
    var it = std.mem.splitScalar(u8, log, '\n');
    while (it.next()) |line| {
        if (out.from == end) out.from = @min(end, epochOf(line) orelse end);
        const i = std.mem.indexOf(u8, line[0..@min(line.len, 48)], mark) orelse continue;
        const rest = line[i + mark.len ..];
        if (!std.mem.startsWith(u8, rest, name) or !std.mem.startsWith(u8, rest[name.len..], " (")) continue;
        const both = std.mem.trimEnd(u8, rest[name.len + 2 ..], ") ");
        const arrow = std.mem.indexOf(u8, both, " -> ") orelse continue;
        const at_ = epochOf(line) orelse continue;
        if (at_ < end) try list.append(a, .{ .at = at_, .step = lines.jump(both[0..arrow], both[arrow + 4 ..]).size });
    }
    out.updates = list.items;
    return out;
}

/// "MemTotal:       32348692 kB" → 32348692
fn total(meminfo: []const u8) u64 {
    var it = std.mem.tokenizeAny(u8, meminfo, " \n");
    while (it.next()) |w| if (std.mem.eql(u8, w, "MemTotal:")) return std.fmt.parseInt(u64, it.next() orelse "", 10) catch 0;
    return 0;
}

pub const Sys = struct {
    keep: Allocator,
    io: Io,
    /// Where the system starts; another place in the golden pictures.
    root: []const u8 = "",
    host: []const u8 = "",
    device: []const u8 = "",
    kernel: []const u8 = "",
    packages: usize = 0,
    /// In KiB, as the kernel says it.
    memory: u64 = 0,
    pulse: ?Pulse = null,
    hooks: ?std.StringHashMapUnmanaged(f64) = null,
    /// The end of pacman's log, once somebody has asked for it.
    log: ?[]const u8 = null,
    /// Where the processor says how hot it is, "" if it does not.
    probe: ?[]const u8 = null,
    warm: struct { at: f64 = -1, v: ?f64 = null } = .{},
    line: [64]u8 = undefined,

    pub fn load(keep: Allocator, io: Io) Sys {
        var s: Sys = .{ .keep = keep, .io = io };
        var u: std.c.utsname = undefined;
        if (std.c.uname(&u) == 0) {
            s.host = keep.dupe(u8, std.mem.sliceTo(&u.nodename, 0)) catch "";
            s.kernel = keep.dupe(u8, std.mem.sliceTo(&u.release, 0)) catch "";
        }
        const name = s.read("/sys/class/dmi/id/product_name", 4096) orelse "";
        s.device = model(keep, name) catch "";
        s.packages = s.countPackages() catch 0;
        s.memory = total(s.glance("/proc/meminfo") orelse ""); // it is in the first line
        if (today()) |now| s.pulse = pulse(s.tail(pacman_log, 6 << 20) orelse "", now);
        return s;
    }

    fn read(s: *Sys, path: []const u8, max: usize) ?[]const u8 {
        return Io.Dir.cwd().readFileAlloc(s.io, path, s.keep, .limited(max)) catch null;
    }

    pub fn tail(s: *Sys, path: []const u8, max: usize) ?[]const u8 {
        const f = Io.Dir.cwd().openFile(s.io, s.at(path) catch return null, .{}) catch return null;
        defer f.close(s.io);
        const size = f.length(s.io) catch return null;
        const n: usize = @intCast(@min(size, max));
        const buf = s.keep.alloc(u8, n) catch return null;
        const got = f.readPositionalAll(s.io, buf, size - n) catch return null;
        return buf[0..got];
    }

    /// The updates of a package before `end`, as far back as the log goes.
    pub fn pastOf(s: *Sys, name: []const u8, end: f64) Allocator.Error!Past {
        if (s.log == null) s.log = s.tail(pacman_log, 6 << 20) orelse "";
        return past(s.keep, s.log.?, name, end);
    }

    fn at(s: *Sys, path: []const u8) Allocator.Error![]const u8 {
        return std.mem.concat(s.keep, u8, &.{ s.root, path });
    }

    /// Degrees of the processor, asked at most once a second.
    pub fn warmth(s: *Sys, now: f64) ?f64 {
        if (now - s.warm.at < 1 and now >= s.warm.at) return s.warm.v;
        const path = s.probe orelse found: {
            s.probe = s.findProbe() catch "";
            break :found s.probe.?;
        };
        s.warm = .{ .at = now, .v = null };
        if (path.len == 0) return null;
        const v = std.fmt.parseFloat(f64, s.glance(path) orelse return null) catch return null;
        if (v > 0 and v < 150_000) s.warm.v = v / 1000;
        return s.warm.v;
    }

    fn findProbe(s: *Sys) Allocator.Error![]const u8 {
        for (0..24) |i| {
            const dir = try s.at(try std.fmt.allocPrint(s.keep, "/sys/class/hwmon/hwmon{d}", .{i}));
            const name = s.glance(try std.mem.concat(s.keep, u8, &.{ dir, "/name" })) orelse continue;
            for ([_][]const u8{ "coretemp", "k10temp", "zenpower" }) |known| {
                if (std.mem.eql(u8, name, known)) return std.mem.concat(s.keep, u8, &.{ dir, "/temp1_input" });
            }
        }
        return "";
    }

    /// A file of one short line, read without keeping anything of it.
    fn glance(s: *Sys, path: []const u8) ?[]const u8 {
        const got = Io.Dir.cwd().readFile(s.io, path, &s.line) catch return null;
        return std.mem.trim(u8, got, " \n");
    }

    fn countPackages(s: *Sys) !usize {
        var d = try Io.Dir.cwd().openDir(s.io, "/var/lib/pacman/local", .{ .iterate = true });
        defer d.close(s.io);
        var it = d.iterate();
        var n: usize = 0;
        while (try it.next(s.io)) |e| {
            if (e.kind == .directory) n += 1;
        }
        return n;
    }

    /// How long a hook usually takes: the median of its last five runs. Null for quick ones.
    pub fn hookSeconds(s: *Sys, desc: []const u8) ?f64 {
        if (s.hooks == null) s.hooks = s.loadHooks() catch .empty;
        const v = s.hooks.?.get(desc) orelse return null;
        return if (v >= 2) v else null;
    }

    fn loadHooks(s: *Sys) !std.StringHashMapUnmanaged(f64) {
        var out: std.StringHashMapUnmanaged(f64) = .empty;
        const runs = try hookRuns(s.keep, s.tail(pacman_log, 3_000_000) orelse "");
        for ([_][]const u8{ "/usr/share/libalpm/hooks", "/etc/pacman.d/hooks" }) |path| {
            var d = Io.Dir.cwd().openDir(s.io, try s.at(path), .{ .iterate = true }) catch continue;
            defer d.close(s.io);
            var it = d.iterate();
            while (it.next(s.io) catch null) |e| {
                const secs = runs.get(e.name) orelse continue;
                const raw = d.readFileAlloc(s.io, e.name, s.keep, .limited(64 * 1024)) catch continue;
                try out.put(s.keep, description(raw) orelse continue, secs);
            }
        }
        return out;
    }
};

fn description(raw: []const u8) ?[]const u8 {
    var it = std.mem.splitScalar(u8, raw, '\n');
    while (it.next()) |line| {
        const eq = std.mem.indexOfScalar(u8, line, '=') orelse continue;
        if (std.mem.eql(u8, text.trim(line[0..eq]), "Description")) return text.trim(line[eq + 1 ..]);
    }
    return null;
}

/// Hook file name → median duration in seconds.
fn hookRuns(a: Allocator, log: []const u8) !std.StringHashMapUnmanaged(f64) {
    var all: std.StringHashMapUnmanaged(std.ArrayList(i64)) = .empty;
    var it = std.mem.splitScalar(u8, log, '\n');
    var cur: ?struct { name: []const u8, at: i64 } = null;
    while (it.next()) |line| {
        if (std.mem.indexOf(u8, line, "[ALPM-SCRIPTLET]") != null) continue;
        const at = secondOf(line) orelse continue;
        if (cur) |c| {
            const e = try all.getOrPutValue(a, c.name, .empty);
            try e.value_ptr.append(a, at - c.at);
            cur = null;
        }
        const mark = "] [ALPM] running '";
        const i = std.mem.indexOf(u8, line, mark) orelse continue;
        const name = line[i + mark.len ..];
        cur = .{ .name = name[0 .. std.mem.indexOfScalar(u8, name, '\'') orelse continue], .at = at };
    }
    var out: std.StringHashMapUnmanaged(f64) = .empty;
    var e = all.iterator();
    while (e.next()) |kv| {
        const v = kv.value_ptr.items;
        const last = v[v.len -| 5..];
        std.sort.insertion(i64, last, {}, std.sort.asc(i64));
        try out.put(a, kv.key_ptr.*, @floatFromInt(last[last.len / 2]));
    }
    return out;
}

/// Firmware model name without the type code at its end; placeholders of self-built machines are dropped.
fn model(a: Allocator, raw: []const u8) ![]const u8 {
    if (text.hasAny(raw, &.{ "to be filled", "system product", "default string", "not specified" })) return "";
    var out: text.Buf = .empty;
    var it = std.mem.tokenizeAny(u8, try text.plain(a, raw), " \t\r\n");
    while (it.next()) |w| {
        if (it.peek() == null and out.items.len > 0 and typeCode(w)) break;
        if (out.items.len > 0) try out.append(a, ' ');
        try out.appendSlice(a, w);
    }
    if (std.ascii.eqlIgnoreCase(out.items, "none")) return "";
    return text.fit(a, out.items, 32);
}

fn typeCode(w: []const u8) bool {
    var digit = false;
    var upper = false;
    for (w) |ch| switch (ch) {
        '0'...'9' => digit = true,
        'A'...'Z' => upper = true,
        '-' => {},
        else => return false,
    };
    return w.len >= 4 and digit and upper;
}

const testing = std.testing;

test "update pulse from the log" {
    const now = dayNumber(2026, 12, 23);
    try testing.expect(pulse("", now) == null);
    try testing.expect(pulse("broken\n[2026-99-99T10:00:00+0100] [ALPM] upgraded x (1 -> 2)\n", now) == null);
    const line = "[2026-12-22T10:00:00+0100] [ALPM] upgraded p (1-1 -> 2-1)\n";
    const p = pulse("[2026-11-24T10:00:00+0100] [ALPM] upgraded p (1 -> 2)\n[2026-10-01T10:00:00+0200] [ALPM] upgraded p (1 -> 2)\n" ++ line ++ line ++
        "[2026-12-23T10:00:00+0100] [ALPM] installed p (1)\n", now).?;
    try testing.expectEqual(@as(i64, 1), p.ago);
    try testing.expectEqual(@as(u32, 2), p.packages);
    try testing.expectEqual(@as(u32, 2), p.days[28]);
    try testing.expectEqual(@as(u32, 1), p.days[0]);
}

test "what the log knows about a package" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const log =
        \\[2026-12-01T10:00:00+0100] [PACMAN] starting full system upgrade
        \\[2026-12-02T10:00:00+0100] [ALPM] upgraded linux (7.2.9.arch1-1 -> 7.3.1.arch1-1)
        \\[2026-12-02T10:00:00+0100] [ALPM] upgraded linux-headers (7.2.9.arch1-1 -> 7.3.1.arch1-1)
        \\broken
        \\[2026-12-06T10:00:00+0100] [ALPM] upgraded linux (7.3.1.arch1-1 -> 7.3.1.arch1-2)
        \\[2026-12-12T10:00:00+0100] [ALPM] upgraded linux (7.3.1.arch1-2 -> 7.3.2.arch1-1)
        \\[2026-12-13T10:00:00+0100] [ALPM] upgraded linux (7.3.2.arch1-1 -> 7.3.3.arch1-1)
    ;
    const end = epochOf("[2026-12-13T09:59:00+0100]").?;
    const p = try past(arena.allocator(), log, "linux", end);
    try testing.expectEqual(3, p.updates.len);
    try testing.expectEqual(epochOf("[2026-12-01T10:00:00+0100]").?, p.from);
    for ([_]lines.Jump.Size{ .minor, .rebuild, .patch }, p.updates) |want, u| try testing.expectEqual(want, u.step);
    try testing.expectApproxEqAbs(5, p.rhythm().?, 1e-9);
    const none = try past(arena.allocator(), "", "linux", end);
    try testing.expect(none.updates.len == 0 and none.from == end and none.rhythm() == null);
}

test epochOf {
    try testing.expectEqual(1797933600, epochOf("[2026-12-22T11:00:00+0100] x").?);
    try testing.expectEqual(1797933600, epochOf("[2026-12-22T04:30:00-0530]").?);
}

test "dates there and back" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var day = dayNumber(2023, 12, 1);
    while (day < dayNumber(2029, 1, 5)) : (day += 1) try testing.expectEqual(day, isoDay(try isoDate(arena.allocator(), day)).?);
    try testing.expectEqualStrings("2028-02-29", try isoDate(arena.allocator(), dayNumber(2028, 2, 29)));
}

test "hook durations use the median" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const runs = try hookRuns(arena.allocator(),
        \\[2026-12-22T23:59:58+0100] [ALPM] running '90-dracut.hook'...
        \\[2026-12-22T23:59:59+0100] [ALPM-SCRIPTLET] noise
        \\[2026-12-23T00:00:07+0100] [ALPM] transaction completed
    );
    try testing.expectEqual(@as(f64, 9), runs.get("90-dracut.hook").?);
}

test "model names" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try testing.expectEqualStrings("Atlas 14 HX AI", try model(a, "Atlas 14 HX AI B1XYZG\n"));
    try testing.expectEqualStrings("", try model(a, "To Be Filled By O.E.M."));
}

test "how much memory there is" {
    try testing.expectEqual(32348692, total("MemTotal:       32348692 kB\nMemFree:         2498000 kB\n"));
    try testing.expectEqual(0, total("MemTotal:"));
    try testing.expectEqual(0, total(""));
}
