// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! Command-line parsing for yayx.
//!
//! yayx accepts its own flags in English (with German aliases) and passes every
//! remaining argument straight through to `/usr/bin/yay`.

const std = @import("std");
const Allocator = std.mem.Allocator;
const config = @import("config.zig");
const lang_mod = @import("lang.zig");

pub const Action = enum {
    run_yay,
    setup,
    setup_window,
    themes,
    /// Only saves what is in `Parsed.save`.
    save,
    icons,
    report,
    case_study,
    chronicle,
    demo,
    demo_all,
    help,
    version,
};

/// Settings to keep, null where nothing was said.
pub const Changes = struct {
    theme: ?config.Theme = null,
    language: ?lang_mod.Setting = null,
    cycles: ?bool = null,
    greek_names: ?bool = null,
    icons: ?config.Icons = null,

    pub fn any(c: Changes) bool {
        return !std.meta.eql(c, .{});
    }
};

pub const Parsed = struct {
    action: Action = .run_yay,
    save: Changes = .{},
    theme_override: ?config.Theme = null,
    lang_override: ?lang_mod.Setting = null,
    profile_override: ?config.Profile = null,
    /// Pictures even outside Kitty, or none inside.
    pixels_override: ?bool = null,
    cycles: bool = true,
    banner: bool = true,
    still: bool = false,
    case_query: []const u8 = "",
    case_days: u32 = 14,
    bad_arg: ?[]const u8 = null,
    yay_args: std.ArrayList([]const u8) = .empty,

    pub fn deinit(self: *Parsed, gpa: Allocator) void {
        self.yay_args.deinit(gpa);
    }
};

const Option = union(enum) {
    /// Happens instead of yay.
    action: Action,
    flag: enum { still, no_cycles, no_banner, sprites, no_sprites },
    /// Needs a value, as `--theme x` or `--theme=x`.
    value: enum { theme, lang, profile, set_theme, set_lang, cycles, pantheon },
};

/// Never add a name that yay or pacman knows: whatever is listed here does not reach them.
const options: std.StaticStringMap(Option) = .initComptime(.{
    .{ "--setup", Option{ .action = .setup } },
    .{ "--setup-window", Option{ .action = .setup_window } },
    .{ "--themes", Option{ .action = .themes } },
    .{ "--icons", Option{ .action = .icons } },
    .{ "--symbole", Option{ .action = .icons } },
    .{ "--report", Option{ .action = .report } },
    .{ "--lage", Option{ .action = .report } },
    .{ "--case", Option{ .action = .case_study } },
    .{ "--akte", Option{ .action = .case_study } },
    .{ "--chronicle", Option{ .action = .chronicle } },
    .{ "--chronik", Option{ .action = .chronicle } },
    .{ "--demo", Option{ .action = .demo } },
    .{ "--demo-all", Option{ .action = .demo_all } },
    .{ "--yayx-help", Option{ .action = .help } },
    .{ "--yayx-version", Option{ .action = .version } },
    .{ "--still", Option{ .flag = .still } },
    .{ "--no-cycles", Option{ .flag = .no_cycles } },
    .{ "--no-episode", Option{ .flag = .no_cycles } },
    .{ "--no-banner", Option{ .flag = .no_banner } },
    .{ "--sprites", Option{ .flag = .sprites } },
    .{ "--no-sprites", Option{ .flag = .no_sprites } },
    .{ "--theme", Option{ .value = .theme } },
    .{ "--lang", Option{ .value = .lang } },
    .{ "--profile", Option{ .value = .profile } },
    .{ "--set-theme", Option{ .value = .set_theme } },
    .{ "--set-lang", Option{ .value = .set_lang } },
    .{ "--cycles", Option{ .value = .cycles } },
    .{ "--episodes", Option{ .value = .cycles } },
    .{ "--pantheon", Option{ .value = .pantheon } },
});

/// What a call does to the system. A bare word starts yay's search, which may install.
pub const Run = enum { query, update, install, remove };

/// Does this call change the system? Mere queries only get a one-line head.
pub fn changesSystem(args: []const []const u8) bool {
    return runOf(args) != .query;
}

pub fn runOf(args: []const []const u8) Run {
    var op: ?u8 = null;
    var query = false;
    var update = false;
    var long = false;
    var names: usize = 0;
    for (args) |a| {
        if (std.mem.startsWith(u8, a, "--")) {
            long = true;
        } else if (a.len > 1 and a[0] == '-') {
            for (a[1..]) |ch| {
                if (op == null and std.ascii.isUpper(ch)) {
                    op = ch;
                } else {
                    query = query or std.mem.indexOfScalar(u8, "silgpcw", ch) != null;
                    update = update or ch == 'u';
                }
            }
        } else names += 1;
    }
    return switch (op orelse return if (args.len == 0) .update else if (names > 0 and !long) .install else .query) {
        'S' => if (query) .query else if (update) .update else if (names > 0) .install else .query,
        'U' => if (names > 0) .install else .query,
        'R' => if (names > 0) .remove else .query,
        else => .query,
    };
}

test changesSystem {
    const yes = [_][]const []const u8{ &.{}, &.{"-Syu"}, &.{ "-S", "zig" }, &.{ "-Rns", "zig" }, &.{ "-U", "x.zst" }, &.{"search"}, &.{ "-Syu", "--noconfirm" } };
    for (yes) |a| try testing.expect(changesSystem(a));
    const no = [_][]const []const u8{ &.{"-Qu"}, &.{ "-Ss", "zig" }, &.{ "-Si", "zig" }, &.{"-Sc"}, &.{"-Ps"}, &.{"-Sy"}, &.{ "--version", "x" } };
    for (no) |a| try testing.expect(!changesSystem(a));
}

test runOf {
    try testing.expectEqual(Run.update, runOf(&.{}));
    try testing.expectEqual(Run.update, runOf(&.{ "-Syu", "zig" }));
    try testing.expectEqual(Run.install, runOf(&.{ "-S", "zig" }));
    try testing.expectEqual(Run.remove, runOf(&.{ "-Rns", "zig" }));
}

/// A yayx option never reaches yay, not even when it is wrong: what would be left
/// over might be a bare `yay`, and that upgrades the system.
pub fn parse(gpa: Allocator, argv: []const []const u8) Allocator.Error!Parsed {
    var out: Parsed = .{};
    errdefer out.deinit(gpa);

    var i: usize = 0;
    while (i < argv.len) : (i += 1) {
        const a = argv[i];
        const eq = std.mem.indexOfScalar(u8, a, '=');
        const option = options.get(a[0 .. eq orelse a.len]) orelse {
            try out.yay_args.append(gpa, a);
            continue;
        };
        if (option != .value and eq != null) {
            out.bad_arg = a;
            return out;
        }
        switch (option) {
            .action => |action| {
                out.action = action;
                // the words behind these two belong to them
                while (i + 1 < argv.len and !std.mem.startsWith(u8, argv[i + 1], "-")) switch (action) {
                    .case_study => {
                        i += 1;
                        if (std.fmt.parseInt(u32, argv[i], 10)) |n| out.case_days = std.math.clamp(n, 1, 3650) else |_| out.case_query = argv[i];
                    },
                    .icons => {
                        i += 1;
                        if (!keep(&out.save.icons, config.Icons.parse(argv[i]))) {
                            out.bad_arg = argv[i];
                            return out;
                        }
                        break;
                    },
                    else => break,
                };
            },
            .flag => |flag| switch (flag) {
                .still => out.still = true,
                .no_cycles => out.cycles = false,
                .no_banner => out.banner = false,
                .sprites => out.pixels_override = true,
                .no_sprites => out.pixels_override = false,
            },
            .value => |value| {
                if (eq == null) i += 1;
                const v = if (eq) |n| a[n + 1 ..] else if (i < argv.len) argv[i] else a;
                if (!switch (value) {
                    .theme => keep(&out.theme_override, config.Theme.parse(v)),
                    .lang => keep(&out.lang_override, lang_mod.Setting.parse(v)),
                    .profile => keep(&out.profile_override, config.Profile.parse(v)),
                    .set_theme => keep(&out.save.theme, config.Theme.parse(v)),
                    .set_lang => keep(&out.save.language, lang_mod.Setting.parse(v)),
                    .cycles => keep(&out.save.cycles, config.parseBool(v)),
                    .pantheon => keep(&out.save.greek_names, config.parseBool(v)),
                }) {
                    out.bad_arg = if (v.len > 0) v else a;
                    return out;
                }
            },
        }
    }
    if (out.action == .run_yay and out.save.any()) out.action = .save;
    return out;
}

/// False when the value makes no sense.
fn keep(slot: anytype, value: @TypeOf(slot.*)) bool {
    slot.* = value;
    return value != null;
}

const testing = std.testing;

test "forwards yay flags untouched and strips yayx flags" {
    var p = try parse(testing.allocator, &.{ "--theme", "mohawk", "--lang", "en", "-Syu", "--noconfirm" });
    defer p.deinit(testing.allocator);
    try testing.expectEqual(Action.run_yay, p.action);
    try testing.expectEqual(config.Theme.mohawk, p.theme_override.?);
    try testing.expectEqual(lang_mod.Setting.en, p.lang_override.?);
    try testing.expectEqual(@as(usize, 2), p.yay_args.items.len);
    try testing.expectEqualStrings("-Syu", p.yay_args.items[0]);
    try testing.expectEqualStrings("--noconfirm", p.yay_args.items[1]);
}

test "recognizes English and German flag aliases" {
    var a = try parse(testing.allocator, &.{"--lage"});
    defer a.deinit(testing.allocator);
    try testing.expectEqual(Action.report, a.action);

    var b = try parse(testing.allocator, &.{ "--case", "sound", "30" });
    defer b.deinit(testing.allocator);
    try testing.expectEqual(Action.case_study, b.action);
    try testing.expectEqualStrings("sound", b.case_query);
    try testing.expectEqual(30, b.case_days);

    var c = try parse(testing.allocator, &.{"--still"});
    defer c.deinit(testing.allocator);
    try testing.expect(c.still);
}

test "reports invalid theme or missing value" {
    var a = try parse(testing.allocator, &.{ "--theme", "nope" });
    defer a.deinit(testing.allocator);
    try testing.expectEqualStrings("nope", a.bad_arg.?);

    var b = try parse(testing.allocator, &.{"--set-lang"});
    defer b.deinit(testing.allocator);
    try testing.expectEqualStrings("--set-lang", b.bad_arg.?);
}

test "no yayx option ends in a bare yay" {
    for (options.keys(), options.values()) |name, option| for ([_][]const []const u8{ &.{name}, &.{ name, "=" }, &.{ name, "=on" }, &.{ name, "nonsense" } }) |raw| {
        const joined = try std.mem.concat(testing.allocator, u8, raw);
        defer testing.allocator.free(joined);
        const spaced = raw.len == 2 and raw[1][0] != '=';
        var p = try parse(testing.allocator, if (spaced) raw else &.{joined});
        defer p.deinit(testing.allocator);
        // flags are the exception, they shape a run; a word behind them is a search
        if (option == .flag and p.bad_arg == null) continue;
        const only_this_run = option == .value and switch (option.value) {
            .theme, .lang, .profile => true,
            else => false,
        };
        try testing.expect(p.bad_arg != null or p.action != .run_yay or only_this_run);
        for (p.yay_args.items) |a| try testing.expect(!std.mem.startsWith(u8, a, name));
    };
}

test "options of yay and pacman pass through" {
    const all = [_][]const u8{ "-Qu", "--quiet", "--noconfirm", "--answerclean=None", "--color", "never" };
    var p = try parse(testing.allocator, &all);
    defer p.deinit(testing.allocator);
    try testing.expectEqual(Action.run_yay, p.action);
    try testing.expectEqual(all.len, p.yay_args.items.len);
}

test "several settings are saved at once, whatever else is asked for" {
    var a = try parse(testing.allocator, &.{ "--set-theme=konsens", "--episodes", "on", "--pantheon=aus", "--symbole", "klein" });
    defer a.deinit(testing.allocator);
    try testing.expectEqual(Changes{ .theme = .konsens, .cycles = true, .greek_names = false, .icons = .small }, a.save);
    try testing.expectEqual(Action.icons, a.action);

    var b = try parse(testing.allocator, &.{ "--set-lang", "de" });
    defer b.deinit(testing.allocator);
    try testing.expectEqual(Action.save, b.action);

    var c = try parse(testing.allocator, &.{ "--no-episode", "--no-banner", "--no-sprites", "--theme=katana", "-Syu" });
    defer c.deinit(testing.allocator);
    try testing.expect(!c.cycles and !c.banner and !c.pixels_override.?);
    try testing.expectEqual(config.Theme.katana, c.theme_override.?);
    try testing.expectEqual(Action.run_yay, c.action);
    try testing.expectEqual(1, c.yay_args.items.len);
}
