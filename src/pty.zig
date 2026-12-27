// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! Golden-rule PTY runner for `/usr/bin/yay`.
//!
//! If stdin/stdout is not a terminal, or if PTY setup fails, yayx replaces
//! itself directly with `/usr/bin/yay` so an update is never blocked.
//! Inside a terminal, `yay` runs in a pseudo-terminal and its output goes
//! through a `Stream`. What the shell has sent elsewhere with `2>` goes there
//! directly. Should drawing ever fail, by error, panic or a fatal
//! signal, or by not coming to an end, the same loop carries on without the
//! stream: closing the pseudo-terminal would hit pacman with SIGHUP in the
//! middle of an update. If it fails before yay has started, yay starts bare.

const std = @import("std");
const Allocator = std.mem.Allocator;
const posix = std.posix;
const linux = std.os.linux;
const Stream = @import("stream.zig").Stream;
const Cell = @import("kitty.zig").Cell;
const text = @import("text.zig");
const Lang = @import("lang.zig").Lang;
const Text = @import("lang.zig").Text;

extern "c" fn forkpty(amaster: *c_int, name: ?[*:0]u8, termp: ?*const anyopaque, winp: ?*const posix.winsize) c_int;
extern "c" fn execvp(file: [*:0]const u8, argv: [*:null]const ?[*:0]u8) c_int;
extern "c" fn access(path: [*:0]const u8, mode: c_int) c_int;
extern "c" fn isatty(fd: c_int) c_int;
extern "c" fn setitimer(which: c_int, new: *const [2]linux.timeval, old: ?*[2]linux.timeval) c_int;

var winch_flag: std.atomic.Value(bool) = .init(false);
/// Signal to hand on to yay, 0 = none.
var pass_on: std.atomic.Value(c_int) = .init(0);

fn onWinch(_: posix.SIG) callconv(.c) void {
    winch_flag.store(true, .release);
}

fn onEnd(sig: posix.SIG) callconv(.c) void {
    pass_on.store(@intCast(@backingInt(sig)), .release);
}

/// Root, or on somebody else's rights by a setuid bit. yayx needs neither.
pub fn privileged() bool {
    return linux.geteuid() == 0 or linux.geteuid() != linux.getuid();
}

/// The yay to start: the one in its usual place, or else the first in `path`. A link that
/// leads back to yayx is none, or yayx would start itself over and over.
pub fn findYay(gpa: Allocator, path: []const u8) Allocator.Error!?[:0]const u8 {
    const me = fileAt("/proc/self/exe");
    if (isYay("/usr/bin/yay", me)) return "/usr/bin/yay";
    var it = std.mem.tokenizeScalar(u8, path, ':');
    while (it.next()) |dir| {
        const file = try std.fmt.allocPrintSentinel(gpa, "{s}/yay", .{dir}, 0);
        if (isYay(file, me)) return file;
        gpa.free(file);
    }
    return null;
}

fn isYay(path: [:0]const u8, me: ?linux.Statx) bool {
    if (access(path, 1) != 0) return false; // X_OK = 1
    const st = fileAt(path) orelse return false;
    if (!linux.S.ISREG(st.mode)) return false; // a directory passes for executable, too
    const self = me orelse return true;
    return st.ino != self.ino or st.dev_major != self.dev_major or st.dev_minor != self.dev_minor;
}

/// What `path` leads to, links followed.
fn fileAt(path: [:0]const u8) ?linux.Statx {
    var st: linux.Statx = undefined;
    return if (linux.errno(linux.statx(linux.AT.FDCWD, path, 0, .{ .TYPE = true, .INO = true }, &st)) == .SUCCESS) st else null;
}

fn buildArgv(gpa: Allocator, args: []const []const u8) Allocator.Error![:null]?[*:0]u8 {
    const argv = try gpa.allocSentinel(?[*:0]u8, args.len + 1, null);
    argv[0] = @constCast("yay");
    for (args, 0..) |a, i| argv[i + 1] = (try gpa.dupeSentinel(u8, a, 0)).ptr;
    return argv;
}

pub fn getTermios(fd: posix.fd_t) !posix.termios {
    while (true) {
        var term: posix.termios = undefined;
        switch (linux.errno(linux.tcgetattr(fd, &term))) {
            .SUCCESS => return term,
            .INTR => continue,
            else => return error.TermiosFailed,
        }
    }
}

pub fn setTermios(fd: posix.fd_t, term: posix.termios) !void {
    while (true) {
        switch (linux.errno(linux.tcsetattr(fd, .NOW, &term))) {
            .SUCCESS => return,
            .INTR => continue,
            else => return error.TermiosFailed,
        }
    }
}

pub fn rawFrom(orig: posix.termios) posix.termios {
    var raw = orig;
    raw.iflag.IGNBRK = false;
    raw.iflag.BRKINT = false;
    raw.iflag.PARMRK = false;
    raw.iflag.ISTRIP = false;
    raw.iflag.INLCR = false;
    raw.iflag.IGNCR = false;
    raw.iflag.ICRNL = false;
    raw.iflag.IXON = false;
    raw.oflag.OPOST = false;
    raw.lflag.ECHO = false;
    raw.lflag.ECHONL = false;
    raw.lflag.ICANON = false;
    raw.lflag.ISIG = false;
    raw.lflag.IEXTEN = false;
    raw.cflag.CSIZE = .CS8;
    raw.cflag.PARENB = false;
    raw.cc[@backingInt(posix.V.MIN)] = 1;
    raw.cc[@backingInt(posix.V.TIME)] = 0;
    return raw;
}

/// Replaces the current process with the raw `yay` (never returns on success).
pub fn execRaw(gpa: Allocator, yay: [:0]const u8, args: []const []const u8) u8 {
    const argv = buildArgv(gpa, args) catch return 1;
    _ = execvp(yay, argv.ptr);
    return 127;
}

pub fn interactive() bool {
    return isatty(posix.STDIN_FILENO) != 0 and isatty(posix.STDOUT_FILENO) != 0;
}

pub const Window = struct {
    ws: posix.winsize = .{ .row = 24, .col = 80, .xpixel = 0, .ypixel = 0 },

    pub fn get() Window {
        var w: Window = .{};
        var ws = w.ws;
        if (posix.system.ioctl(posix.STDOUT_FILENO, posix.T.IOCGWINSZ, @intFromPtr(&ws)) == 0 and ws.row > 0 and ws.col > 0) w.ws = ws;
        return w;
    }

    /// Pixels per cell, null when the terminal does not say or says nonsense.
    pub fn cell(w: Window) ?Cell {
        const c: Cell = .{ .w = w.ws.xpixel / w.ws.col, .h = w.ws.ypixel / w.ws.row };
        return if (c.w >= 5 and c.w <= 48 and c.h >= 9 and c.h <= 100) c else null;
    }
};

/// Waits up to `ms` for a key.
pub fn keyWithin(ms: c_int) bool {
    var fd = [_]posix.pollfd{.{ .fd = posix.STDIN_FILENO, .events = posix.POLL.IN, .revents = 0 }};
    return std.c.poll(&fd, fd.len, ms) > 0;
}

/// Asks the terminal for its background color via OSC 11. Null when it does not answer
/// in time or is not interactive. Kitty and Ghostty answer in well under a millisecond.
pub fn background() ?text.Rgb {
    if (!interactive()) return null;
    const before = getTermios(posix.STDIN_FILENO) catch return null;
    var raw = rawFrom(before);
    raw.cc[@backingInt(posix.V.MIN)] = 0;
    raw.cc[@backingInt(posix.V.TIME)] = 0;
    setTermios(posix.STDIN_FILENO, raw) catch return null;
    defer setTermios(posix.STDIN_FILENO, before) catch {};

    const query = "\x1b]11;?\x1b\\";
    _ = std.c.write(posix.STDOUT_FILENO, query.ptr, query.len);

    var buf: [128]u8 = undefined;
    var n: usize = 0;
    const deadline = clock() + 0.045;
    while (n < buf.len) {
        const left = deadline - clock();
        if (left <= 0) break;
        const ms: c_int = @max(1, @as(c_int, @intFromFloat(left * 1000)));
        if (!keyWithin(ms)) break;
        const got = std.c.read(posix.STDIN_FILENO, buf[n..].ptr, buf.len - n);
        if (got <= 0) break;
        n += @intCast(got);
        const s = buf[0..n];
        if (std.mem.indexOf(u8, s, "\x1b\\") != null or std.mem.indexOfScalar(u8, s, 0x07) != null) break;
    }
    return parseOsc11(buf[0..n]);
}

/// Parses `\x1b]11;rgb:RRRR/GGGG/BBBB\x1b\\` (1 to 4 hex digits per channel, ST or BEL).
pub fn parseOsc11(s: []const u8) ?text.Rgb {
    const start = std.mem.indexOf(u8, s, "]11;rgb:") orelse return null;
    const rest = s[start + 8 ..];
    const end = std.mem.indexOfAny(u8, rest, "\x1b\x07") orelse rest.len;
    var it = std.mem.splitScalar(u8, rest[0..end], '/');
    const r = hexChannel(it.next() orelse return null) orelse return null;
    const g = hexChannel(it.next() orelse return null) orelse return null;
    const b = hexChannel(it.next() orelse return null) orelse return null;
    if (it.next() != null) return null;
    return .{ .r = r, .g = g, .b = b };
}

fn hexChannel(s: []const u8) ?u8 {
    if (s.len == 0 or s.len > 4) return null;
    const v = std.fmt.parseInt(u16, s, 16) catch return null;
    return switch (s.len) {
        1 => @intCast(v * 17),
        2 => @intCast(v),
        3 => @intCast(v >> 4),
        4 => @intCast(v >> 8),
        else => null,
    };
}

test "parseOsc11 reads 16-bit and 8-bit terminal background replies" {
    try std.testing.expectEqual(text.Rgb{ .r = 0x28, .g = 0x2c, .b = 0x34 }, parseOsc11("\x1b]11;rgb:2828/2c2c/3434\x1b\\").?);
    try std.testing.expectEqual(text.Rgb.black, parseOsc11("\x1b]11;rgb:0000/0000/0000\x07").?);
    try std.testing.expectEqual(text.Rgb{ .r = 0xff, .g = 0x80, .b = 0x00 }, parseOsc11("\x1b]11;rgb:ff/80/00\x1b\\").?);
    try std.testing.expectEqual(text.Rgb{ .r = 0xff, .g = 0x00, .b = 0x55 }, parseOsc11("\x1b]11;rgb:f/0/5\x07").?);
    try std.testing.expect(parseOsc11("") == null);
    try std.testing.expect(parseOsc11("\x1b]11;rgb:zzzz/0000/0000\x1b\\") == null);
}

/// Seconds on the monotonic clock.
pub fn clock() f64 {
    var ts: linux.timespec = undefined;
    if (linux.errno(linux.clock_gettime(.MONOTONIC, &ts)) != .SUCCESS) return 0;
    return @as(f64, @floatFromInt(ts.sec)) + @as(f64, @floatFromInt(ts.nsec)) / 1e9;
}

pub const Options = struct {
    /// Draws yay's output; null passes it through untouched.
    stream: ?*Stream = null,
    lang: Lang = .en,
    /// Where a failure is recorded.
    error_log: ?[:0]const u8 = null,
};

/// The running session. Global because panics and fatal signals have to find it.
const Session = struct {
    master: posix.fd_t,
    pid: posix.pid_t,
    before: ?posix.termios,
    o: Options,
    state: enum { drawing, rescuing, raw } = .drawing,
    /// Raw wait status, as soon as yay is gone.
    status: ?u32 = null,
    failed: bool = false,
    /// Sudo passwords come through here. `owed` is the part yay has not taken yet.
    typed: [1024]u8 = undefined,
    owed: []u8 = &.{},
    /// Nothing more to read there.
    stdin_closed: bool = false,
};
var session: ?Session = null;
/// Exit status of a run that is over. Nothing that comes later may change it.
var ended: ?u8 = null;

/// How to start yay should yayx fail before `run`.
var standby: ?struct { yay: [:0]const u8, argv: [:null]?[*:0]u8, o: Options } = null;

/// From here on a failure starts yay without yayx. Call it before anything is drawn.
pub fn standBy(gpa: Allocator, yay: [:0]const u8, args: []const []const u8, o: Options) Allocator.Error!void {
    standby = .{ .yay = yay, .argv = try buildArgv(gpa, args), .o = o };
    catchFatal();
    timeLimit(drawing_max);
}

/// Seconds of processor time that one step of the drawing may take. Usually it is milliseconds.
const drawing_max = 3;
/// The same for everything after yay, which also adds up directories.
const curtain_max = 30;

/// Processor time, because a slow disk or a suspended computer is no endless loop. 0 = no limit.
/// It would outlive an exec, so it has to be off by then.
fn timeLimit(seconds: isize) void {
    const never: linux.timeval = .{ .sec = 0, .usec = 0 };
    _ = setitimer(@backingInt(linux.ITIMER.PROF), &.{ never, .{ .sec = seconds, .usec = 0 } }, null);
}

/// Runs `yay` attached to a PTY, returning its exact exit status.
pub fn run(gpa: Allocator, yay: [:0]const u8, args: []const []const u8, o: Options) u8 {
    timeLimit(0);
    if (!interactive()) return execRaw(gpa, yay, args);

    // everything the child needs is ready before the fork
    const argv = buildArgv(gpa, args) catch return 1;
    const ws = Window.get().ws;
    const before: ?posix.termios = getTermios(posix.STDIN_FILENO) catch null;

    // forkpty puts the pseudo-terminal on stderr, too, even if the shell has sent that elsewhere
    const aside: c_int = if (isatty(posix.STDERR_FILENO) == 0) std.c.fcntl(posix.STDERR_FILENO, linux.F.DUPFD_CLOEXEC, @as(c_int, 3)) else -1;
    defer if (aside >= 0) {
        _ = std.c.close(aside);
    };

    var master: c_int = -1;
    const pid = forkpty(&master, null, null, &ws);
    if (pid < 0) return execRaw(gpa, yay, args);
    if (pid == 0) {
        if (aside >= 0) _ = std.c.dup2(aside, posix.STDERR_FILENO);
        _ = execvp(yay, argv.ptr);
        std.c._exit(127);
    }

    session = .{ .master = master, .pid = pid, .before = before, .o = o };
    standby = null;
    // yay may not read for a while, and what it prints has to get through all the same
    const flags = linux.fcntl(master, linux.F.GETFL, 0);
    _ = linux.fcntl(master, linux.F.SETFL, flags | @as(u32, @bitCast(linux.O{ .NONBLOCK = true })));
    _ = linux.fcntl(master, linux.F.SETFD, linux.FD_CLOEXEC); // the report's helpers have no business in yay's terminal
    _ = linux.prctl(@backingInt(linux.PR.SET_DUMPABLE), 0, 0, 0, 0); // typed passwords pass through this process
    if (before) |t| setTermios(posix.STDIN_FILENO, rawFrom(t)) catch {};
    watch(&.{.WINCH}, onWinch, 0);
    watch(&.{ .TERM, .HUP, .INT, .QUIT }, onEnd, 0);
    catchFatal();
    return pump();
}

fn catchFatal() void {
    // a stack overflow leaves no stack for its own handler
    var alt: linux.stack_t = .{ .sp = &alt_stack, .flags = 0, .size = alt_stack.len };
    _ = linux.sigaltstack(&alt, null);
    watch(&.{ .SEGV, .BUS, .ILL, .FPE }, onFatal, linux.SA.ONSTACK | linux.SA.NODEFER);
    watch(&.{.PROF}, onEndless, linux.SA.ONSTACK | linux.SA.NODEFER);
}

var alt_stack: [128 * 1024]u8 align(16) = undefined;

fn watch(sigs: []const posix.SIG, handler: *const fn (posix.SIG) callconv(.c) void, flags: c_uint) void {
    const act: posix.Sigaction = .{ .handler = .{ .handler = handler }, .mask = posix.sigemptyset(), .flags = flags };
    for (sigs) |sig| posix.sigaction(sig, &act, null);
}

/// Carries bytes both ways until yay is gone, then puts the terminal back.
fn pump() u8 {
    const s = &session.?;
    var fds = [_]posix.pollfd{
        .{ .fd = s.master, .events = posix.POLL.IN, .revents = 0 },
        .{ .fd = posix.STDIN_FILENO, .events = posix.POLL.IN, .revents = 0 },
    };
    var buf: [8192]u8 = undefined;
    while (true) {
        if (winch_flag.swap(false, .acq_rel)) {
            const w: Window = .get();
            _ = posix.system.ioctl(s.master, posix.T.IOCSWINSZ, @intFromPtr(&w.ws));
            if (s.o.stream) |st| st.resize(w.ws.col, w.ws.row, w.cell());
        }
        const sig = pass_on.swap(0, .acq_rel);
        if (sig != 0) _ = std.c.kill(s.pid, @fromBackingInt(@intCast(sig)));

        fds[0].events = if (s.owed.len > 0) posix.POLL.IN | posix.POLL.OUT else posix.POLL.IN;
        fds[1].fd = if (s.stdin_closed or s.owed.len > 0) -1 else posix.STDIN_FILENO;
        const wait: c_int = if (s.status != null) 0 else if (s.o.stream) |st| st.patience() else 100;
        const n = std.c.poll(&fds, fds.len, wait);
        if (n < 0) {
            if (posix.errno(n) == .INTR) continue;
            break;
        }
        if (n == 0) {
            if (s.status != null) break; // gone, and nothing left to read
            draw(.tick, "");
            // a leftover background process may keep the terminal open for good
            s.status = reap(s.pid, std.c.W.NOHANG);
            continue;
        }
        if (fds[1].revents != 0) {
            const got = if (fds[1].revents & posix.POLL.IN != 0) posix.system.read(posix.STDIN_FILENO, &s.typed, s.typed.len) else 0;
            if (got > 0) {
                s.owed = s.typed[0..@intCast(got)];
                if (s.o.stream) |st| {
                    if (std.mem.indexOfScalar(u8, s.owed, 0x03) != null) st.called_off = true;
                    toScreen(st.hush()); // whoever types wants to see what is there
                }
            } else if (got == 0 or !later(got)) {
                s.stdin_closed = true; // poll would report that forever
            }
        }
        if (s.owed.len > 0) handOver(s);
        if (fds[0].revents & ~@as(c_short, posix.POLL.OUT) != 0) {
            const got = posix.system.read(s.master, &buf, buf.len);
            if (got < 0 and later(got)) continue;
            if (got <= 0) break; // EIO: yay has closed its side
            draw(.feed, buf[0..@intCast(got)]);
        }
    }
    draw(.finish, "");
    // before anything else is drawn, so that a crash there still ends with yay's own status
    if (s.status == null) s.status = reap(s.pid, 0) orelse 1 << 8;
    const code = exitCode(s.status.?);
    if (s.o.stream) |st| {
        timeLimit(curtain_max);
        curtain(st, code, &toScreen) catch |err| fallBack(@errorName(err));
        timeLimit(0);
    }
    if (s.o.stream != null or s.failed) toScreen("\x1b[0m\x1b[?25h");
    if (s.failed) say(s.o, .{
        .en = "yayx: drawing failed, the rest ran unadorned. yay itself was never affected.",
        .de = "yayx: Anzeigefehler, der Rest lief ungeschminkt durch. yay selbst war nie betroffen.",
    });
    if (s.before) |t| setTermios(posix.STDIN_FILENO, t) catch {};
    _ = posix.system.close(s.master);
    session = null;
    ended = code;
    return code;
}

/// Passes on what was typed, as far as yay takes it right now.
fn handOver(s: *Session) void {
    const w = posix.system.write(s.master, s.owed.ptr, s.owed.len);
    if (w < 0 and later(w)) return;
    const done = if (w < 0) s.owed.len else @as(usize, @intCast(w)); // on failure nobody is left to read it
    std.crypto.secureZero(u8, s.owed[0..done]);
    s.owed = s.owed[done..];
}

/// Not a failure of `read` or `write`, just not now.
fn later(result: isize) bool {
    return switch (posix.errno(result)) {
        .INTR, .AGAIN => true,
        else => false,
    };
}

/// What went wrong, and where to read more.
fn say(o: Options, what: Text) void {
    toScreen(what.in(o.lang));
    if (o.error_log) |path| {
        toScreen(" Details: ");
        toScreen(path);
    }
    toScreen("\r\n");
}

fn exitCode(status: u32) u8 {
    return if (status & 0x7f == 0) @intCast(status >> 8 & 0xff) else @intCast(128 + (status & 0x7f));
}

/// What comes after yay: the closing line, the tube going dark, the report.
/// A key ends the film but not the rest, and stays for whoever reads next.
pub fn curtain(st: *Stream, code: u8, write: *const fn ([]const u8) void) error{OutOfMemory}!void {
    try runOut(st, write); // yay was quicker than the tube
    if (st.bow) |*b| b.t0 = clock();
    var hurry = false;
    var none: [0]posix.pollfd = .{};
    while (try st.encore(code, clock(), hurry)) |picture| {
        write(picture);
        const pause = 1000 / @import("film.zig").fps;
        if (hurry) _ = std.c.poll(&none, 0, pause) else hurry = keyWithin(pause); // a key stays, and would not wait
    }
    write(try st.close(code, clock()));
    if (st.film) |*f| f.t0 = clock(); // it plays from here on
    while (if (st.film) |f| !f.handedOver() else false) write(if (keyWithin(0)) st.hush() else try st.tick(clock()));
    const list = try st.report(clock());
    // the report would push the picture up the screen, so it waits
    while (st.film) |f| if (keyWithin(8) or f.over(clock())) write(st.hush());
    write(list);
}

fn runOut(st: *Stream, write: *const fn ([]const u8) void) error{OutOfMemory}!void {
    while (st.film != null) write(if (keyWithin(8)) st.hush() else try st.tick(clock()));
}

fn reap(pid: posix.pid_t, flags: c_int) ?u32 {
    var status: c_int = 0;
    while (true) {
        const w = std.c.waitpid(pid, &status, flags);
        if (w == pid) return @bitCast(status);
        if (w < 0 and posix.errno(w) == .INTR) continue;
        return if (w < 0) 1 << 8 else null;
    }
}

fn draw(what: enum { feed, tick, finish }, bytes: []const u8) void {
    const st = session.?.o.stream orelse return toScreen(bytes);
    const now = clock();
    timeLimit(drawing_max);
    const drawn = switch (what) {
        .feed => st.feed(bytes, now),
        .tick => st.tick(now),
        .finish => st.finish(now),
    };
    timeLimit(0);
    toScreen(drawn catch |err| return fallBack(@errorName(err)));
}

/// From here on without drawing; shows what was still held back.
fn fallBack(why: []const u8) void {
    const s = &session.?;
    s.failed = true;
    if (s.state == .drawing) {
        s.state = .rescuing;
        note(s.o, why);
        if (s.o.stream) |st| {
            st.broken = true;
            st.rescue(&toScreen);
        }
    }
    s.state = .raw;
    s.o.stream = null;
}

/// How a full-screen program finds its terminal again should it fall over.
pub var way_out: ?struct { before: posix.termios, bytes: []const u8 } = null;

/// Called when the program cannot continue where it is. Returns only if there is nothing to save.
fn emergency(why: []const u8) void {
    timeLimit(0);
    if (way_out) |w| {
        way_out = null;
        toScreen(w.bytes);
        setTermios(posix.STDIN_FILENO, w.before) catch {};
    }
    const s = if (session) |*x| x else if (ended) |code| std.c._exit(code) else return startBare(why);
    if (s.state == .raw) { // even the plain loop failed: at least leave a usable terminal
        if (s.before) |t| setTermios(posix.STDIN_FILENO, t) catch {};
        session = null;
        return;
    }
    fallBack(why);
    std.c._exit(pump());
}

/// yay has not started yet: it takes the place of yayx. Returns only if there is no yay to start.
fn startBare(why: []const u8) void {
    const b = standby orelse return;
    standby = null;
    note(b.o, why);
    toScreen("\x1b[0m\x1b[?25h");
    say(b.o, .{ .en = "yayx: drawing failed, yay runs unadorned.", .de = "yayx: Anzeigefehler, yay läuft ungeschminkt." });
    _ = execvp(b.yay, b.argv.ptr);
    std.c._exit(127);
}

/// For `std.debug.FullPanic` in the main file.
pub fn onPanic(msg: []const u8, first: ?usize) noreturn {
    @branchHint(.cold);
    emergency(msg);
    std.debug.defaultPanic(msg, first);
}

fn onFatal(sig: posix.SIG) callconv(.c) void {
    emergency(@tagName(sig));
    posix.sigaction(sig, &.{ .handler = .{ .handler = posix.SIG.DFL }, .mask = posix.sigemptyset(), .flags = 0 }, null);
}

fn onEndless(_: posix.SIG) callconv(.c) void {
    emergency("no end in sight");
}

/// Room for well over a thousand failures. After that the log starts over.
const log_max = 64 * 1024;

fn note(o: Options, why: []const u8) void {
    const path = o.error_log orelse return;
    const fd = std.c.open(path.ptr, .{ .ACCMODE = .WRONLY, .CREAT = true, .APPEND = true, .CLOEXEC = true, .NOFOLLOW = true }, @as(c_uint, 0o600));
    if (fd < 0) return;
    defer _ = std.c.close(fd);
    if (std.c.lseek(fd, 0, std.c.SEEK.END) > log_max) _ = std.c.ftruncate(fd, 0);
    var line: [512]u8 = undefined;
    var ts: linux.timespec = undefined;
    _ = linux.clock_gettime(.REALTIME, &ts);
    writeAllFd(fd, std.fmt.bufPrint(&line, "{d} drawing failed: {s}\n", .{ ts.sec, why[0..@min(why.len, 400)] }) catch return);
}

pub fn toScreen(bytes: []const u8) void {
    writeAllFd(posix.STDOUT_FILENO, bytes);
}

fn writeAllFd(fd: posix.fd_t, data: []const u8) void {
    var off: usize = 0;
    while (off < data.len) {
        const w = posix.system.write(fd, data.ptr + off, data.len - off);
        if (w < 0) {
            if (!later(w)) return;
            // somebody else has made the terminal non-blocking, and it is full
            var full = [_]posix.pollfd{.{ .fd = fd, .events = posix.POLL.OUT, .revents = 0 }};
            _ = std.c.poll(&full, full.len, 1000);
            continue;
        }
        if (w == 0) return;
        off += @intCast(w);
    }
}
