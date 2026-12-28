// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! `yayx --setup`: a BIOS setup in the terminal, with live previews.
//!
//! This file has the state, the keys and the main loop; `pages.zig` draws.
//! `Setup.key` and `Setup.render` never touch the terminal, so tests can drive them.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const posix = std.posix;
const linux = std.os.linux;
const config = @import("config.zig");
const demo = @import("demo.zig");
const draw = @import("draw.zig");
const facts = @import("facts.zig");
const ichor = @import("ichor.zig");
const kitty = @import("kitty.zig");
const lang = @import("lang.zig");
const look = @import("look.zig");
const Fx = @import("film.zig").Fx;
const pages = @import("pages.zig");
const pty = @import("pty.zig");
const runner = @import("runner.zig");
const scene = @import("scene.zig");
const sprites = @import("sprites.zig");
const text = @import("text.zig");
const theme = @import("theme.zig");
const Config = config.Config;
const Error = text.Error;
const Lang = lang.Lang;
const Text = lang.Text;
const Theme = config.Theme;

pub const fps = 20;
/// Seconds without a key until only a faint sign is left on the screen.
pub const rest_after = 180.0;

pub const Tab = enum { themes, effects, features, info, finish };

pub const Item = enum {
    quiet,
    standard,
    cinema,
    manifest,
    download_graph,
    install_mosaic,
    hook_stage,
    report,
    table,

    pub fn profile(i: Item) ?config.Profile {
        return switch (i) {
            .quiet => .quiet,
            .standard => .standard,
            .cinema => .cinema,
            else => null,
        };
    }

    /// The setting behind the entry; a profile stands for several.
    pub fn field(i: Item) ?Field {
        return switch (i) {
            .manifest => .manifest,
            .download_graph => .download_graph,
            .install_mosaic => .install_mosaic,
            .hook_stage => .hook_stage,
            .report => .report,
            .table => .report_always_full,
            .quiet, .standard, .cinema => null,
        };
    }

    /// The switch behind the entry, if it is one.
    pub fn flag(i: Item, c: *Config) ?*bool {
        return switch (i.field() orelse return null) {
            inline else => |f| if (@FieldType(Config, @tagName(f)) == bool) &@field(c, @tagName(f)) else null,
        };
    }
};

pub const Field = std.meta.FieldEnum(Config);

pub fn differs(a: Config, b: Config, f: Field) bool {
    return switch (f) {
        inline else => |t| @field(a, @tagName(t)) != @field(b, @tagName(t)),
    };
}

/// What a profile sets.
const profiled = [_]Field{ .manifest, .download_graph, .install_mosaic, .hook_stage, .report, .tube } ++ matrix_effects ++ night_effects ++ boss_effects ++ rail_effects ++ thermo_effects ++ crt_effects;

const matrix_effects = [_]Field{ .matrix_rabbit, .matrix_burst, .matrix_wave, .matrix_bolts, .matrix_freeze, .matrix_rockets, .matrix_pills };

const night_effects = [_]Field{ .nachleuchten_paint, .nachleuchten_tunnel, .nachleuchten_slide, .nachleuchten_rain, .nachleuchten_traffic };

const boss_effects = [_]Field{ .boss_hp_gate, .boss_hp_phase, .boss_hp_felled, .boss_hp_death, .boss_hp_phantoms, .boss_hp_messages };

const rail_effects = [_]Field{ .railgun_rings, .railgun_mrsi, .railgun_mach };

const thermo_effects = [_]Field{ .thermoptik_cold, .thermoptik_flare, .thermoptik_snap, .thermoptik_sensor };

const crt_effects = [_]Field{ .crt84_memory, .crt84_sector, .crt84_reboot, .crt84_logo };

/// What the tab "Effects" offers for a theme: its own ones first.
pub fn effectsOf(t: Theme) []const Field {
    return switch (t) {
        .matrix => &(matrix_effects ++ [_]Field{.tube}),
        .nachleuchten => &(night_effects ++ [_]Field{.tube}),
        .boss_hp => &(boss_effects ++ [_]Field{.tube}),
        .railgun => &(rail_effects ++ [_]Field{.tube}),
        .thermoptik => &(thermo_effects ++ [_]Field{.tube}),
        .crt84 => &(crt_effects ++ [_]Field{.tube}),
        else => &.{.tube},
    };
}

pub const Action = enum { save_exit, discard_exit, save, defaults };

/// What a click on a place means.
pub const Target = union(enum) { key: Key, tab: Tab, theme: usize, effect: usize, item: Item, paper: usize, action: Action, answer: bool };
pub const Hit = struct { y: usize, from: usize, to: usize, target: Target };

pub const Mouse = struct { button: usize, x: usize, y: usize };
pub const Key = union(enum) {
    up,
    down,
    left,
    right,
    tab,
    backtab,
    enter,
    back,
    page_up,
    page_down,
    home,
    end,
    esc,
    abort,
    f2,
    f5,
    f9,
    f10,
    char: u8,
    mouse: Mouse,
    other,
};

/// Takes the bytes of a terminal apart.
pub const Keys = struct {
    bytes: []const u8,
    at: usize = 0,

    pub fn next(k: *Keys) ?Key {
        const s = k.bytes[k.at..];
        if (s.len == 0) return null;
        if (s[0] != 0x1b) {
            const n = text.next(s).len;
            k.at += n;
            if (n > 1) return .other;
            return switch (s[0]) {
                '\r', '\n', ' ' => .enter,
                '\t' => .tab,
                3 => .abort,
                8, 0x7f => .back,
                else => if (s[0] > 0x20 and s[0] < 0x7f) .{ .char = std.ascii.toLower(s[0]) } else .other,
            };
        }
        const n = sequence(s);
        k.at += n;
        if (n == 1) return .esc;
        if (s[1] == '[' and n > 3 and s[2] == '<') return mouse(s[3..n]);
        const name = s[2..n];
        for (table) |t| if (std.mem.eql(u8, t[0], name)) return t[1];
        return .other;
    }

    const table = [_]struct { []const u8, Key }{
        .{ "A", .up },   .{ "B", .down },  .{ "C", .right },    .{ "D", .left },       .{ "Z", .backtab }, .{ "Q", .f2 },   .{ "12~", .f2 },  .{ "15~", .f5 },
        .{ "20~", .f9 }, .{ "21~", .f10 }, .{ "5~", .page_up }, .{ "6~", .page_down }, .{ "3~", .back },   .{ "H", .home }, .{ "1~", .home }, .{ "F", .end },
        .{ "4~", .end },
    };

    /// Length of the escape sequence at the start of `s`; a lone ESC is 1.
    fn sequence(s: []const u8) usize {
        if (s.len < 2 or s[1] == 0x1b) return 1;
        if (s[1] == 'O') return @min(s.len, 3);
        return text.escLen(s);
    }

    /// True when the rest of a sequence is still on its way.
    pub fn open(s: []const u8) bool {
        const at = std.mem.lastIndexOfScalar(u8, s, 0x1b) orelse return false;
        const t = s[at..];
        if (t.len < 2) return true;
        if (t[1] == 'O') return t.len < 3;
        return t[1] == '[' and (t.len == 2 or t[t.len - 1] < '@' or t[t.len - 1] > '~');
    }

    fn mouse(s: []const u8) Key {
        if (s[s.len - 1] != 'M') return .other; // released
        var it = std.mem.splitScalar(u8, s[0 .. s.len - 1], ';');
        var v: [3]usize = undefined;
        for (&v) |*n| n.* = std.fmt.parseInt(u16, it.next() orelse return .other, 10) catch return .other;
        return .{ .mouse = .{ .button = v[0], .x = v[1], .y = v[2] } };
    }
};

/// Lines are composed anew for every frame, but only changed ones are sent.
pub const Screen = struct {
    gpa: Allocator,
    now: std.ArrayList(text.Buf) = .empty,
    old: std.ArrayList(text.Buf) = .empty,
    cols: usize = 0,
    /// The next frame sends every line, the empty ones too.
    whole: bool = true,
    /// Images, sent once and before the lines that show them.
    uploads: text.Buf = .empty,
    out: text.Buf = .empty,

    pub fn deinit(s: *Screen) void {
        for ([_]*std.ArrayList(text.Buf){ &s.now, &s.old }) |list| {
            for (list.items) |*l| l.deinit(s.gpa);
            list.deinit(s.gpa);
        }
        s.uploads.deinit(s.gpa);
        s.out.deinit(s.gpa);
    }

    pub fn begin(s: *Screen, cols: usize, rows: usize) Error!void {
        s.out.clearRetainingCapacity();
        s.uploads.clearRetainingCapacity();
        if (cols != s.cols or rows != s.now.items.len) {
            for ([_]*std.ArrayList(text.Buf){ &s.now, &s.old }) |list| {
                while (list.items.len > rows) {
                    var l = list.pop().?;
                    l.deinit(s.gpa);
                }
                while (list.items.len < rows) try list.append(s.gpa, .empty);
            }
            s.whole = true;
            s.cols = cols;
        } else std.mem.swap(std.ArrayList(text.Buf), &s.now, &s.old);
        for (s.now.items) |*l| l.clearRetainingCapacity();
    }

    /// From row and column 1. What lies outside is not drawn, but its images still arrive.
    pub fn put(s: *Screen, row: usize, col: usize, line: []const u8) Error!void {
        const seen = row >= 1 and row <= s.now.items.len and col >= 1 and col <= s.cols;
        if (@import("builtin").is_test and seen) try fits(col + text.width(line) -| 1, s.cols, line);
        if (seen) try s.now.items[row - 1].print(s.gpa, "\x1b[{d};{d}H", .{ row, col });
        var i: usize = 0;
        while (std.mem.indexOfPos(u8, line, i, "\x1b_")) |at| {
            if (seen) try s.now.items[row - 1].appendSlice(s.gpa, line[i..at]);
            i = at + text.escLen(line[at..]);
            try s.uploads.appendSlice(s.gpa, line[at..i]);
        }
        if (seen) try s.now.items[row - 1].print(s.gpa, "{s}" ++ text.reset, .{line[i..]});
    }

    fn fits(end: usize, cols: usize, line: []const u8) Error!void {
        if (end <= cols) return;
        std.debug.print("{d} of {d} cells: {s}\n", .{ end, cols, line });
        return error.OutOfMemory;
    }

    /// What to write, empty when nothing has changed.
    pub fn finish(s: *Screen) Error![]const u8 {
        for (s.now.items, s.old.items, 1..) |l, o, row| if (s.whole or !std.mem.eql(u8, l.items, o.items)) {
            try s.out.print(s.gpa, "\x1b[{d};1H\x1b[2K{s}", .{ row, l.items });
        };
        s.whole = false;
        if (s.out.items.len + s.uploads.items.len == 0) return "";
        try s.out.insertSlice(s.gpa, 0, s.uploads.items);
        try s.out.insertSlice(s.gpa, 0, "\x1b[?2026h");
        try s.out.appendSlice(s.gpa, "\x1b[?2026l");
        return s.out.items;
    }
};

/// A scene and what it was set up for.
pub const Stage = struct {
    pub const For = struct { which: demo.Scene, cols: usize, rows: usize, lang: Lang, theme: Theme, fx: Fx };

    as: For,
    scene: scene.Scene,
};

/// The report or the case study, read in the setup.
pub const Paper = struct {
    pub const Kind = enum { report, case };

    kind: Kind,
    arena: std.heap.ArenaAllocator,
    /// Null while it is being gathered.
    lines: ?[]const []const u8 = null,
    top: usize = 0,
};

pub const Dialog = struct { action: Action, yes: bool = true };

pub const Setup = struct {
    gpa: Allocator,
    /// Lives until the next frame.
    tmp: std.heap.ArenaAllocator,
    /// Null in tests.
    app: ?runner.App = null,
    saved: Config,
    pend: Config,
    sys: Lang,
    /// `--lang` speaks for this call only, until F2.
    voice: ?Lang = null,
    c: ichor.Roles = .{},
    p: theme.Palette = .{},
    px: ?*kitty.Pixels = null,
    sheet: ?*sprites.Sheet = null,
    kits: std.EnumArray(Theme, theme.Kit),
    forms: draw.Forms,
    screen: Screen,
    tab: Tab = .themes,
    cursor: std.EnumArray(Tab, usize) = .initFill(0),
    scroll: usize = 0,
    dialog: ?Dialog = null,
    hits: std.ArrayList(Hit) = .empty,
    said: enum { saved, failed, defaults } = .saved,
    said_until: f64 = 0,
    t0: f64,
    now: f64,
    /// Frames since the start, at `fps`.
    frame: usize = 0,
    /// When everything was saved and the farewell began.
    cheer: ?f64 = null,
    known: ?facts.Facts = null,
    paper: ?Paper = null,
    /// The update pulse as a picture, drawn once.
    pulse: ?[]const u8 = null,
    /// Last sign of life; the display rests after a while without.
    awake: f64,
    /// A switch on its way to the other side.
    flipped: ?struct { field: Field, at: f64 } = null,
    /// Where the light under the tabs is: center and half width.
    light: ?[2]f64 = null,
    /// Seconds since the previous frame.
    dt: f64 = 0,
    /// How often the tube was switched on.
    lit: usize = 0,
    stage: ?Stage = null,

    pub const Act = enum { stay, quit, demo, read, save, save_exit };

    pub fn init(gpa: Allocator, saved: Config, sys: Lang, now: f64) Setup {
        var s: Setup = .{
            .gpa = gpa,
            .tmp = .init(gpa),
            .saved = saved,
            .pend = saved,
            .sys = sys,
            .kits = undefined,
            .forms = .{ .gpa = gpa },
            .screen = .{ .gpa = gpa },
            .t0 = now,
            .now = now,
            .awake = now,
        };
        s.dress();
        s.cursor.set(.themes, themeIndex(saved.theme));
        return s;
    }

    /// The kits of all themes, after colors or pictures have changed.
    pub fn dress(s: *Setup) void {
        for (Theme.all) |t| s.kits.set(t, .init(s.gpa, t, s.p, s.c, s.sheet));
    }

    pub fn deinit(s: *Setup) void {
        s.endStage();
        s.closePaper();
        for (&s.kits.values) |*k| k.deinit();
        s.forms.deinit();
        s.screen.deinit();
        s.hits.deinit(s.gpa);
        s.forgetFacts();
        s.tmp.deinit();
    }

    pub fn endStage(s: *Setup) void {
        if (s.stage) |*st| st.scene.deinit();
        s.stage = null;
    }

    pub fn closePaper(s: *Setup) void {
        if (s.paper) |*p| p.arena.deinit();
        s.paper = null;
    }

    /// They are told in one language.
    fn forgetFacts(s: *Setup) void {
        if (s.known) |*k| k.deinit();
        s.known = null;
        s.pulse = null;
    }

    /// Nothing burns in while nobody is there.
    pub fn resting(s: *const Setup) bool {
        return s.now - s.awake > rest_after;
    }

    pub fn themeIndex(t: Theme) usize {
        return std.mem.indexOfScalar(Theme, &Theme.all, t).?;
    }

    pub fn language(s: *const Setup) Lang {
        return s.voice orelse s.pend.language.resolve(s.sys);
    }

    pub fn dirty(s: *const Setup) bool {
        return !s.pend.eql(s.saved);
    }

    /// `random` shows another theme every three seconds.
    pub fn shown(s: *const Setup, t: Theme) Theme {
        return if (t == .random) Theme.all[s.frame / (fps * 3) % (Theme.all.len - 1)] else t;
    }

    pub fn say(s: *Setup, what: @TypeOf(s.said)) void {
        s.said = what;
        s.said_until = s.now + 4;
    }

    /// Answer to `Act.save` and `Act.save_exit`.
    pub fn kept(s: *Setup, ok: bool, leaving: bool) void {
        if (!ok) return s.say(.failed);
        s.saved = s.pend;
        if (leaving) s.cheer = s.now else s.say(.saved);
    }

    // -- frame ------------------------------------------------------------------

    /// One frame, ready to write; valid until the next call.
    pub fn render(s: *Setup, now: f64, cols: usize, rows: usize) Error![]const u8 {
        s.dt = now - s.now;
        s.now = now;
        s.frame = text.idx((now - s.t0) * fps);
        _ = s.tmp.reset(.{ .retain_with_limit = 8 << 20 });
        s.hits.clearRetainingCapacity();
        try s.screen.begin(cols, rows);
        try pages.all(s, cols, rows);
        return s.screen.finish();
    }

    // -- keys -------------------------------------------------------------------

    fn entries(s: *const Setup) usize {
        return switch (s.tab) {
            .themes => Theme.all.len,
            .effects => effectsOf(s.pend.theme).len,
            .info => std.enums.values(Paper.Kind).len,
            .features => std.enums.values(Item).len,
            .finish => std.enums.values(Action).len,
        };
    }

    fn move(s: *Setup, by: isize) void {
        const at = s.cursor.getPtr(s.tab);
        const last: isize = @intCast(s.entries() - 1);
        at.* = @intCast(std.math.clamp(@as(isize, @intCast(at.*)) + by, 0, last));
    }

    fn turn(s: *Setup, forward: bool) void {
        const n = std.enums.values(Tab).len;
        s.tab = @fromBackingInt(@intCast((@backingInt(s.tab) + if (forward) 1 else n - 1) % n));
    }

    pub fn item(s: *const Setup) Item {
        return @fromBackingInt(@intCast(s.cursor.get(.features)));
    }

    /// The effect under the cursor. Another theme may have fewer.
    pub fn effect(s: *const Setup) Field {
        const list = effectsOf(s.pend.theme);
        return list[@min(s.cursor.get(.effects), list.len - 1)];
    }

    pub fn action(s: *const Setup) Action {
        return @fromBackingInt(@intCast(s.cursor.get(.finish)));
    }

    fn activate(s: *Setup) void {
        switch (s.tab) {
            .themes => s.pend.wear(Theme.all[s.cursor.get(.themes)]),
            .effects => {
                const f = s.effect();
                switch (f) {
                    inline else => |t| if (@FieldType(Config, @tagName(t)) == bool) {
                        @field(s.pend, @tagName(t)) = !@field(s.pend, @tagName(t));
                    },
                }
                s.flipped = .{ .field = f, .at = s.now };
                if (f == .tube and s.pend.tube) s.lit += 1;
            },
            .features => {
                const i = s.item();
                if (i.profile()) |p| s.pend.applyProfile(p);
                if (i.flag(&s.pend)) |on| {
                    on.* = !on.*;
                    s.flipped = .{ .field = i.field().?, .at = s.now };
                }
            },
            .info => {
                s.closePaper();
                s.paper = .{ .kind = @fromBackingInt(@intCast(s.cursor.get(.info))), .arena = .init(s.gpa) };
            },
            .finish => s.dialog = .{ .action = s.action() },
        }
    }

    fn undo(s: *Setup, f: Field) void {
        if (differs(s.pend, s.saved, f)) s.flipped = .{ .field = f, .at = s.now };
        switch (f) {
            inline else => |t| @field(s.pend, @tagName(t)) = @field(s.saved, @tagName(t)),
        }
    }

    /// Whether the entry under the cursor can be taken back.
    pub fn undoable(s: *const Setup) bool {
        return switch (s.tab) {
            .themes => differs(s.pend, s.saved, .theme),
            .effects => differs(s.pend, s.saved, s.effect()),
            .features => if (s.item().field()) |f| differs(s.pend, s.saved, f) else if (s.saved.profile()) |p| s.pend.profile() != p else for (profiled) |f| {
                if (differs(s.pend, s.saved, f)) break true;
            } else false,
            .info, .finish => false,
        };
    }

    /// The entry under the cursor becomes what is saved.
    fn takeBack(s: *Setup) void {
        switch (s.tab) {
            .themes => {
                const standard = s.pend.profile() == .standard;
                s.undo(.theme);
                if (standard) s.pend.applyProfile(.standard);
                s.cursor.set(.themes, themeIndex(s.pend.theme));
            },
            .effects => s.undo(s.effect()),
            .features => if (s.item().field()) |f| s.undo(f) else if (s.saved.profile()) |p| s.pend.applyProfile(p) else for (profiled) |f| s.undo(f),
            .info, .finish => {},
        }
    }

    fn scrollPaper(s: *Setup, by: isize) void {
        const p = &s.paper.?;
        p.top = @intCast(@max(0, @as(isize, @intCast(p.top)) + by)); // the page stops it at the end
    }

    fn answer(s: *Setup, yes: bool) Act {
        const d = s.dialog.?;
        s.dialog = null;
        if (!yes) return .stay;
        switch (d.action) {
            .save_exit => return .save_exit,
            .discard_exit => return .quit,
            .save => return .save,
            .defaults => {
                s.pend = .{};
                s.voice = null;
                s.cursor.set(.themes, themeIndex(s.pend.theme));
                s.say(.defaults);
                return .stay;
            },
        }
    }

    pub fn key(s: *Setup, k: Key) Act {
        if (k == .abort or s.cheer != null) return .quit;
        const slept = s.resting();
        s.awake = s.now;
        if (slept) return .stay; // this one only woke it up
        if (k == .mouse) return s.click(k.mouse);
        if (s.paper != null) {
            switch (k) {
                .up => s.scrollPaper(-1),
                .down => s.scrollPaper(1),
                .page_up => s.scrollPaper(-8),
                .page_down => s.scrollPaper(8),
                .home => s.scrollPaper(-9999),
                .end => s.scrollPaper(9999),
                .char => |ch| if (ch == 'k') s.scrollPaper(-1) else if (ch == 'j') s.scrollPaper(1) else s.closePaper(),
                .other => {},
                else => s.closePaper(),
            }
            return .stay;
        }
        if (s.dialog) |*d| {
            switch (k) {
                .left, .right, .tab, .backtab => d.yes = !d.yes,
                .enter => return s.answer(d.yes),
                .esc => return s.answer(false),
                .char => |ch| switch (ch) {
                    'j', 'y' => return s.answer(true),
                    'n', 'q' => return s.answer(false),
                    'h', 'l' => d.yes = !d.yes,
                    else => {},
                },
                else => {},
            }
            return .stay;
        }
        switch (k) {
            .left, .backtab => s.turn(false),
            .right, .tab => s.turn(true),
            .up => s.move(-1),
            .down => s.move(1),
            .page_up => s.move(-5),
            .page_down => s.move(5),
            .home => s.move(-99),
            .end => s.move(99),
            .enter => {
                s.activate();
                if (s.paper != null) return .read;
            },
            .back => s.takeBack(),
            .esc => {
                if (!s.dirty()) return .quit;
                s.dialog = .{ .action = .discard_exit };
            },
            .f2 => {
                s.voice = null;
                s.pend.language = s.pend.language.next();
                s.said_until = 0;
                s.forgetFacts();
            },
            .f5 => return .demo,
            .f9 => s.dialog = .{ .action = .defaults },
            .f10 => s.dialog = .{ .action = .save_exit },
            .char => |ch| switch (ch) {
                'q' => return s.key(.esc),
                'h' => return s.key(.left),
                'l' => return s.key(.right),
                'k' => return s.key(.up),
                'j' => return s.key(.down),
                '+', '-' => switch (s.tab) {
                    .themes => {
                        s.move(if (ch == '+') 1 else -1);
                        s.activate();
                    },
                    .effects, .features => s.activate(),
                    else => {},
                },
                '1'...'5' => s.tab = @fromBackingInt(@intCast(ch - '1')),
                else => {},
            },
            .abort, .mouse, .other => {},
        }
        return .stay;
    }

    fn click(s: *Setup, m: Mouse) Act {
        if (m.button == 64 or m.button == 65) {
            const by: isize = if (m.button == 64) -1 else 1;
            if (s.paper != null) s.scrollPaper(3 * by) else if (s.dialog == null) s.move(by);
            return .stay;
        }
        if (m.button != 0) return .stay; // only the left button, no dragging
        s.closePaper();
        var i = s.hits.items.len;
        while (i > 0) {
            i -= 1;
            const h = s.hits.items[i];
            if (m.y != h.y or m.x < h.from or m.x > h.to) continue;
            if (s.dialog != null and h.target != .answer) return .stay;
            switch (h.target) {
                .answer => |yes| return s.answer(yes),
                .key => |k| return s.key(k),
                .tab => |t| s.tab = t,
                .theme => |n| {
                    s.cursor.set(.themes, n);
                    s.activate();
                },
                .effect => |n| {
                    s.cursor.set(.effects, n);
                    s.activate();
                },
                .item => |n| {
                    s.cursor.set(.features, @backingInt(n));
                    s.activate();
                },
                .paper => |n| {
                    s.cursor.set(.info, n);
                    return s.key(.enter);
                },
                .action => |n| {
                    s.cursor.set(.finish, @backingInt(n));
                    s.activate();
                },
            }
            break;
        }
        return .stay;
    }
};

// -- terminal -----------------------------------------------------------------

const window_font = facts.window_font;

/// The setup in a terminal window of its own, for launchers without a terminal.
/// Prefers the active terminal when inside Ghostty, otherwise kitty then Ghostty.
pub fn openWindow(k: look.Look) !void {
    const me = try std.process.executablePathAlloc(k.h.io, k.a);
    const plex = text.has(try k.ask(&.{ "fc-list", window_font, "family" }, 3), window_font);
    const order: [2]runner.Terminal = if (runner.terminal(k.h.env) == .ghostty) .{ .ghostty, .kitty } else .{ .kitty, .ghostty };
    for (order) |term| switch (term) {
        .kitty => {
            const head = [_][]const u8{ "kitty", "--class", "yayx-setup", "--title", "yayx Setup Utility" };
            const font = [_][]const u8{ "-o", "font_family=" ++ window_font };
            const argv = try std.mem.concat(k.a, []const u8, &.{ &head, if (plex) &font else &.{}, &.{ me, "--setup" } });
            std.process.replace(k.h.io, .{ .argv = argv }) catch {};
        },
        .ghostty => {
            const head = [_][]const u8{ "ghostty", "--class=yayx-setup", "--title=yayx Setup Utility" };
            const font = [_][]const u8{"--font-family=" ++ window_font};
            const argv = try std.mem.concat(k.a, []const u8, &.{ &head, if (plex) &font else &.{}, &.{ "-e", me, "--setup" } });
            std.process.replace(k.h.io, .{ .argv = argv }) catch {};
        },
        .other => {},
    };
    return error.FileNotFound;
}

const enter = "\x1b[?1049h\x1b[?25l\x1b[?1000h\x1b[?1006h\x1b[2J";
const leave = "\x1b[?1006l\x1b[?1000l\x1b[?2026l\x1b[0m\x1b[?25h\x1b[?1049l";

/// Images live on the screen they were sent to, so they start over with it.
const Pictures = struct {
    gpa: Allocator,
    px: kitty.Pixels,
    sheet: sprites.Sheet,

    fn open(app: runner.App, s: *Setup, gfx: runner.Graphics) !*Pictures {
        const out = try app.gpa.create(Pictures);
        errdefer app.gpa.destroy(out);
        var seed: [4]u8 = undefined;
        app.io.random(&seed);
        out.gpa = app.gpa;
        out.px = try .init(app.gpa, s.c, pty.Window.get().cell() orelse .{}, std.mem.readInt(u32, &seed, .little));
        out.px.animations = gfx.animations;
        out.px.bg = gfx.bg;
        errdefer out.px.deinit();
        out.sheet = try .init(app.gpa, s.p);
        s.px = &out.px;
        s.sheet = &out.sheet;
        s.dress();
        return out;
    }

    fn close(p: *Pictures, s: *Setup) void {
        s.endStage();
        s.px = null;
        s.sheet = null;
        s.pulse = null;
        p.px.deinit();
        p.sheet.deinit();
        p.gpa.destroy(p);
    }
};

fn drop(before: posix.termios) void {
    // clicks still on their way must not end up in the shell
    _ = linux.tcsetattr(posix.STDIN_FILENO, .FLUSH, &before);
}

const Input = struct {
    buf: [512]u8 = undefined,
    /// Used and filled part of the buffer.
    done: usize = 0,
    n: usize = 0,

    /// Whole keys only. Null at the end of the input.
    fn read(in: *Input) ?[]const u8 {
        std.mem.copyForwards(u8, &in.buf, in.buf[in.done..in.n]);
        in.n -= in.done;
        in.done = 0;
        while (in.n < in.buf.len) {
            const got = std.c.read(posix.STDIN_FILENO, in.buf[in.n..].ptr, in.buf.len - in.n);
            if (got <= 0) return null;
            in.n += @intCast(got);
            // a lone ESC is a key, unless the rest follows at once
            if (!Keys.open(in.buf[0..in.n]) or !pty.keyWithin(25)) {
                in.done = in.n;
                return in.buf[0..in.n];
            }
        }
        // torn by the end of the buffer: the last sequence waits for its rest
        in.done = std.mem.lastIndexOfScalar(u8, &in.buf, 0x1b).?;
        if (in.done == 0) in.done = in.n;
        return in.buf[0..in.done];
    }
};

pub fn run(app: runner.App, saved: Config, sys_lang: Lang, voice: ?Lang, gfx: runner.Graphics) !void {
    if (!pty.interactive()) {
        try Io.File.stderr().writeStreamingAll(app.io, Text.in(.{
            .en = "yayx: --setup requires an interactive terminal.\n",
            .de = "yayx: --setup braucht ein interaktives Terminal.\n",
        }, voice orelse saved.language.resolve(sys_lang)));
        return;
    }
    var s: Setup = .init(app.gpa, saved, sys_lang, pty.clock());
    defer s.deinit();
    s.app = app;
    s.voice = voice;
    s.c = ichor.load(app.gpa, app.io, app.env);
    s.p = .load(app.gpa, app.io, app.env);
    s.dress();
    var pictures: ?*Pictures = if (gfx.pictures) try .open(app, &s, gfx) else null;
    defer if (pictures) |p| p.close(&s);

    const before = try pty.getTermios(posix.STDIN_FILENO);
    pty.way_out = .{ .before = before, .bytes = leave };
    try pty.setTermios(posix.STDIN_FILENO, pty.rawFrom(before));
    defer {
        pty.way_out = null;
        runner.writeStdout(app.io, leave) catch {};
        drop(before);
    }
    try runner.writeStdout(app.io, enter);

    var in: Input = .{};
    while (true) {
        const w: pty.Window = .get();
        if (s.px) |px| px.cell = w.cell() orelse px.cell;
        const start = pty.clock();
        if (s.cheer) |t| if (start - t > pages.farewell) return;
        const frame = try s.render(start, w.ws.col, w.ws.row);
        if (frame.len > 0) try runner.writeStdout(app.io, frame);
        const left = if (s.resting()) 1.0 else 1.0 / @as(f64, fps) - (pty.clock() - start);
        if (!pty.keyWithin(@intFromFloat(@max(1, left * 1000)))) continue;
        var keys: Keys = .{ .bytes = in.read() orelse return };
        while (keys.next()) |k| {
            const act = s.key(k);
            switch (act) {
                .stay => {},
                .quit => return,
                .save, .save_exit => {
                    const ok = if (config.save(app.gpa, app.io, app.env, s.pend)) true else |_| false;
                    s.kept(ok, act == .save_exit);
                },
                .read => {
                    try runner.writeStdout(app.io, try s.render(pty.clock(), w.ws.col, w.ws.row));
                    try pages.read(app, &s, w.ws.col);
                },
                .demo => {
                    try show(app, &s, gfx);
                    if (pictures) |p| {
                        p.close(&s);
                        pictures = null;
                        pictures = try .open(app, &s, gfx);
                    }
                    s.screen.whole = true;
                    s.awake = pty.clock();
                    break;
                },
            }
        }
    }
}

/// The whole demo, on the ordinary screen. A key ends it.
fn show(app: runner.App, s: *Setup, gfx: runner.Graphics) !void {
    var arena: std.heap.ArenaAllocator = .init(app.gpa);
    defer arena.deinit();
    var cfg = s.pend;
    cfg.wear(runner.drawn(app.io, if (s.tab == .themes) Theme.all[s.cursor.get(.themes)] else cfg.theme));
    try runner.writeStdout(app.io, leave);
    const mine: runner.App = .{ .gpa = app.gpa, .arena = arena.allocator(), .io = app.io, .env = app.env };
    const whole = try runner.playDemo(mine, cfg, gfx, s.language(), true, true);
    if (whole) {
        try runner.writeStdout(app.io, try text.fmt(arena.allocator(), "\x1b[0m\r\n  {f}{s}" ++ text.reset ++ " ", .{
            s.c.text_dim,
            Text.in(.{ .en = "Press a key to return to the setup", .de = "Taste drücken: zurück ins Setup" }, s.language()),
        }));
        while (!pty.keyWithin(1000)) {}
    }
    drop(try pty.getTermios(posix.STDIN_FILENO));
    try runner.writeStdout(app.io, enter);
}

// -- tests --------------------------------------------------------------------

const testing = std.testing;

test "keys come apart, whatever the terminal sends" {
    var k: Keys = .{ .bytes = "\x1b[A\x1bOB\x1b[15~q\x1b[<0;12;7M\x1b[<0;12;7mä \x1b[1;5C\x03\x1b" };
    for ([_]Key{ .up, .down, .f5, .{ .char = 'q' }, .{ .mouse = .{ .button = 0, .x = 12, .y = 7 } }, .other, .other, .enter, .other, .abort, .esc }) |want|
        try testing.expectEqualDeep(want, k.next().?);
    try testing.expectEqual(null, k.next());
    for ([_][]const u8{ "\x1b", "\x1b[", "a\x1b[1", "\x1bO", "\x1b[<0;1" }) |s| try testing.expect(Keys.open(s));
    for ([_][]const u8{ "", "a", "\x1b[A", "\x1bOB", "\x1bx", "\x1b[<0;1;1M" }) |s| try testing.expect(!Keys.open(s));
}

test "only changed lines are sent, images once and first" {
    var s: Screen = .{ .gpa = testing.allocator };
    defer s.deinit();
    try s.begin(20, 3);
    try s.put(1, 1, "one");
    try s.put(2, 3, "\x1b_Ga;x\x1b\\two");
    try testing.expectEqualStrings("\x1b[?2026h\x1b_Ga;x\x1b\\\x1b[1;1H\x1b[2K\x1b[1;1Hone\x1b[0m\x1b[2;1H\x1b[2K\x1b[2;3Htwo\x1b[0m\x1b[3;1H\x1b[2K\x1b[?2026l", try s.finish());
    try s.begin(20, 3);
    try s.put(1, 1, "one");
    try s.put(2, 3, "two");
    try testing.expectEqualStrings("", try s.finish());
    try s.begin(20, 3);
    try s.put(1, 1, "one");
    try s.put(9, 1, "\x1b_Gb;y\x1b\\out of sight");
    try testing.expectEqualStrings("\x1b[?2026h\x1b_Gb;y\x1b\\\x1b[2;1H\x1b[2K\x1b[?2026l", try s.finish());
}

test "leaving asks only when something would be lost" {
    var s: Setup = .init(testing.allocator, .{}, .en, 0);
    defer s.deinit();
    try testing.expectEqual(.quit, s.key(.esc));
    _ = s.key(.down);
    _ = s.key(.enter);
    try testing.expect(s.dirty() and s.pend.theme == .arcade and !s.pend.download_graph and s.pend.profile() == .standard);
    try testing.expectEqual(.stay, s.key(.{ .char = 'q' }));
    try testing.expectEqual(Action.discard_exit, s.dialog.?.action);
    _ = s.key(.right);
    try testing.expectEqual(.stay, s.key(.enter));
    try testing.expect(s.dialog == null and s.dirty());
    _ = s.key(.f10);
    try testing.expectEqual(.save_exit, s.key(.{ .char = 'j' }));
    s.kept(false, true);
    try testing.expect(s.dirty() and s.cheer == null);
    s.kept(true, true);
    try testing.expect(!s.dirty() and s.cheer != null);
    try testing.expectEqual(.quit, s.key(.down));
}

test "a single entry can be taken back" {
    var s: Setup = .init(testing.allocator, Config.parse("theme = railgun\nreport_always_full = true\n"), .en, 0);
    defer s.deinit();
    try testing.expect(!s.undoable());
    _ = s.key(.home);
    _ = s.key(.enter);
    _ = s.key(.{ .char = '3' });
    _ = s.key(.end);
    _ = s.key(.enter);
    _ = s.key(.up);
    _ = s.key(.enter);
    try testing.expect(!s.pend.report and !s.pend.report_always_full and s.undoable());
    _ = s.key(.back);
    try testing.expect(s.pend.report and !s.pend.report_always_full and !s.undoable());
    _ = s.key(.home);
    _ = s.key(.enter);
    try testing.expectEqual(config.Profile.quiet, s.pend.profile().?);
    _ = s.key(.back);
    try testing.expectEqual(config.Profile.standard, s.pend.profile().?);
    _ = s.key(.{ .char = '1' });
    _ = s.key(.back);
    _ = s.key(.{ .char = '3' });
    _ = s.key(.end);
    _ = s.key(.back);
    try testing.expect(!s.dirty() and s.cursor.get(.themes) == Setup.themeIndex(.railgun));
}

test "the first key after a rest only wakes it up" {
    var s: Setup = .init(testing.allocator, .{}, .en, 0);
    defer s.deinit();
    _ = try s.render(rest_after + 1, 100, 30);
    try testing.expectEqual(.stay, s.key(.esc));
    try testing.expectEqual(.quit, s.key(.esc));
}

test "nobody gets lost, whatever is pressed in whatever window" {
    var rnd: std.Random.DefaultPrng = .init(11);
    const r = rnd.random();
    const sizes = [_][2]usize{ .{ 60, 18 }, .{ 89, 25 }, .{ 90, 18 }, .{ 116, 30 }, .{ 170, 55 }, .{ 59, 17 }, .{ 12, 3 }, .{ 1, 1 } };
    var s: Setup = .init(testing.allocator, .{}, .de, 0);
    defer s.deinit();
    var now: f64 = 0;
    for (0..1500) |i| {
        const z = sizes[i / 25 % sizes.len];
        _ = try s.render(now, z[0], z[1]);
        now += r.float(f64) * 0.4 + @as(f64, if (i % 200 == 199) rest_after else 0);
        const all = std.enums.values(std.meta.Tag(Key));
        const k: Key = switch (all[r.uintLessThan(usize, all.len)]) {
            .char => .{ .char = r.intRangeAtMost(u8, '!', '~') },
            .mouse => if (s.hits.items.len > 0 and r.boolean()) hit: {
                const h = s.hits.items[r.uintLessThan(usize, s.hits.items.len)];
                break :hit .{ .mouse = .{ .button = 0, .x = h.from, .y = h.y } };
            } else .{ .mouse = .{ .button = if (r.boolean()) 65 else 0, .x = r.uintLessThan(usize, 200), .y = r.uintLessThan(usize, 60) } },
            inline else => |t| @unionInit(Key, @tagName(t), {}),
        };
        switch (s.key(k)) {
            .save, .save_exit => |act| s.kept(r.boolean(), act == .save_exit),
            .read => s.paper.?.lines = &.{ "one", "two" },
            else => {},
        }
        if (s.cheer) |since| if (now - since > 2) {
            s.cheer = null;
        };
    }
}
