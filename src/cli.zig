// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! Command-line parsing for yayx.
//!
//! yayx accepts its own flags in English (with German aliases) and passes every
//! remaining argument straight through to `/usr/bin/yay`, as well as everything behind `--`.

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
    tube: ?bool = null,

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
    tube: bool = true,
    banner: bool = true,
    still: bool = false,
    case_query: []const u8 = "",
    case_days: u32 = 14,
    bad_arg: ?[]const u8 = null,
    /// The option `bad_arg` was probably meant to be.
    meant: ?[]const u8 = null,
    yay_args: std.ArrayList([]const u8) = .empty,

    pub fn deinit(self: *Parsed, gpa: Allocator) void {
        self.yay_args.deinit(gpa);
    }
};

const Option = union(enum) {
    /// Happens instead of yay.
    action: Action,
    flag: enum { still, no_tube, no_banner, sprites, no_sprites },
    /// Needs a value, as `--theme x` or `--theme=x`.
    value: enum { theme, lang, profile, set_theme, set_lang, tube },
};

/// Never add a name that yay or pacman knows: whatever is listed here does not reach them.
const options: std.StaticStringMap(Option) = .initComptime(.{
    .{ "--setup", Option{ .action = .setup } },
    .{ "--setup-window", Option{ .action = .setup_window } },
    .{ "--themes", Option{ .action = .themes } },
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
    .{ "--no-tube", Option{ .flag = .no_tube } },
    .{ "--no-banner", Option{ .flag = .no_banner } },
    .{ "--sprites", Option{ .flag = .sprites } },
    .{ "--no-sprites", Option{ .flag = .no_sprites } },
    .{ "--theme", Option{ .value = .theme } },
    .{ "--lang", Option{ .value = .lang } },
    .{ "--profile", Option{ .value = .profile } },
    .{ "--set-theme", Option{ .value = .set_theme } },
    .{ "--set-lang", Option{ .value = .set_lang } },
    .{ "--tube", Option{ .value = .tube } },
});

/// The yayx option a name misses by one letter. Two would already hit `--repo`.
/// `-setup` counts too: yay reads single letters there and ends up upgrading.
fn nearMiss(name: []const u8) ?[]const u8 {
    if (name.len < 2 or name[0] != '-') return null;
    for (options.keys()) |known| if (oneOff(name, known)) return known;
    return null;
}

/// One letter wrong, missing or too many, or two swapped.
fn oneOff(a: []const u8, b: []const u8) bool {
    const short, const long = if (a.len <= b.len) .{ a, b } else .{ b, a };
    if (long.len - short.len > 1) return false;
    const eql = std.mem.eql;
    const i = std.mem.indexOfDiff(u8, short, long) orelse return false;
    if (short.len < long.len) return eql(u8, short[i..], long[i + 1 ..]);
    if (eql(u8, short[i + 1 ..], long[i + 1 ..])) return true;
    return short[i] == long[i + 1] and short[i + 1] == long[i] and eql(u8, short[i + 2 ..], long[i + 2 ..]);
}

/// The letters behind the long names that decide what a call does.
const letters: std.StaticStringMap(u8) = .initComptime(.{
    .{ "--sync", 'S' },        .{ "--upgrade", 'U' },      .{ "--remove", 'R' },     .{ "--yay", 'Y' },
    .{ "--query", 'Q' },       .{ "--files", 'F' },        .{ "--database", 'D' },   .{ "--deptest", 'T' },
    .{ "--version", 'V' },     .{ "--show", 'P' },         .{ "--web", 'W' },        .{ "--build", 'B' },
    .{ "--getpkgbuild", 'G' }, .{ "--help", 'h' },         .{ "--sysupgrade", 'u' }, .{ "--search", 's' },
    .{ "--info", 'i' },        .{ "--list", 'l' },         .{ "--groups", 'g' },     .{ "--print", 'p' },
    .{ "--clean", 'c' },       .{ "--downloadonly", 'w' },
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
    var clean = false;
    var help = false;
    var long = false;
    var names: usize = 0;
    var only_names = false;
    for (args) |a| {
        if (only_names or a.len < 2 or a[0] != '-') {
            names += 1;
            continue;
        }
        if (std.mem.eql(u8, a, "--")) {
            only_names = true;
            continue;
        }
        const is_long = a[1] == '-';
        long = long or is_long;
        for (if (!is_long) a[1..] else if (letters.getIndex(a)) |n| letters.values()[n..][0..1] else "") |ch| {
            if (op == null and std.ascii.isUpper(ch)) {
                op = ch;
            } else {
                query = query or std.mem.indexOfScalar(u8, "silgpcw", ch) != null;
                update = update or ch == 'u';
                clean = clean or ch == 'c';
                help = help or ch == 'h';
            }
        }
    }
    // without an operation yay searches for the names, and without names it upgrades. A name
    // may also be the value of a long option
    const what = op orelse return if (names > 0) (if (long) .query else .install) else if (help or clean) .query else .update;
    return switch (what) {
        'S' => if (query) .query else if (update) .update else if (names > 0) .install else .query,
        'U' => if (names > 0) .install else .query,
        'R' => if (names > 0) .remove else .query,
        'Y' => if (clean) .remove else if (names > 0 and !long) .install else .query,
        else => .query,
    };
}

test changesSystem {
    const yes = [_][]const []const u8{ &.{}, &.{"-Syu"}, &.{ "-S", "zig" }, &.{ "-Rns", "zig" }, &.{ "-U", "x.zst" }, &.{"search"}, &.{ "-Syu", "--noconfirm" }, &.{"-Yc"}, &.{ "-Y", "--clean" }, &.{ "-Y", "search" } };
    for (yes) |a| try testing.expect(changesSystem(a));
    const no = [_][]const []const u8{ &.{"-Qu"}, &.{ "-Ss", "zig" }, &.{ "-Si", "zig" }, &.{"-Sc"}, &.{"-Ps"}, &.{"-Sy"}, &.{ "--version", "x" }, &.{ "-Y", "--gendb" }, &.{ "-Y", "--editor", "iro", "--save" } };
    for (no) |a| try testing.expect(!changesSystem(a));
}

test runOf {
    try testing.expectEqual(Run.update, runOf(&.{}));
    try testing.expectEqual(Run.update, runOf(&.{ "-Syu", "zig" }));
    try testing.expectEqual(Run.install, runOf(&.{ "-S", "zig" }));
    try testing.expectEqual(Run.remove, runOf(&.{ "-Rns", "zig" }));
    try testing.expectEqual(Run.remove, runOf(&.{"-Yc"}));
}

test "long names count like the letters" {
    const cases = [_]struct { Run, []const []const u8 }{
        .{ .update, &.{ "--sync", "--refresh", "--sysupgrade" } },
        .{ .update, &.{ "--sync", "-yu", "--noconfirm" } },
        .{ .update, &.{ "-Sy", "--sysupgrade" } },
        .{ .install, &.{ "--sync", "zig" } },
        .{ .install, &.{ "--upgrade", "x.zst" } },
        .{ .remove, &.{ "--remove", "--recursive", "zig" } },
        .{ .remove, &.{ "--yay", "--clean" } },
        .{ .query, &.{ "--sync", "--search", "zig" } },
        .{ .query, &.{ "--sync", "--info", "zig" } },
        .{ .query, &.{ "-S", "--print", "zig" } },
        .{ .query, &.{ "--sync", "--clean" } },
        .{ .query, &.{ "--query", "--upgrades" } },
        .{ .query, &.{ "--show", "--stats" } },
        // no operation and no name: yay upgrades
        .{ .update, &.{"--noconfirm"} },
        .{ .update, &.{ "--devel", "--answerclean=None" } },
        .{ .query, &.{"--help"} },
        .{ .query, &.{"-h"} },
        .{ .query, &.{"--clean"} },
        .{ .query, &.{"--version"} },
        // these may be the value of the option in front of them
        .{ .query, &.{ "--editor", "iro" } },
    };
    for (cases) |c| {
        errdefer std.debug.print("{any}\n", .{c[1]});
        try testing.expectEqual(c[0], runOf(c[1]));
    }
}

/// A yayx option never reaches yay, not even when it is wrong: what would be left
/// over might be a bare `yay`, and that upgrades the system.
pub fn parse(gpa: Allocator, argv: []const []const u8) Allocator.Error!Parsed {
    var out: Parsed = .{};
    errdefer out.deinit(gpa);

    var i: usize = 0;
    while (i < argv.len) : (i += 1) {
        const a = argv[i];
        if (std.mem.eql(u8, a, "--")) { // from here on there are only names, whatever they look like
            try out.yay_args.appendSlice(gpa, argv[i..]);
            break;
        }
        const eq = std.mem.indexOfScalar(u8, a, '=');
        const name = a[0 .. eq orelse a.len];
        const option = options.get(name) orelse {
            if (nearMiss(name)) |known| {
                out.bad_arg = name;
                out.meant = known;
                return out;
            }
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
                // the words behind it belong to it
                if (action == .case_study) while (i + 1 < argv.len and !std.mem.startsWith(u8, argv[i + 1], "-")) {
                    i += 1;
                    if (std.fmt.parseInt(u32, argv[i], 10)) |n| out.case_days = std.math.clamp(n, 1, 3650) else |_| out.case_query = argv[i];
                };
            },
            .flag => |flag| switch (flag) {
                .still => out.still = true,
                .no_tube => out.tube = false,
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
                    .tube => keep(&out.save.tube, config.parseBool(v)),
                }) {
                    out.bad_arg = if (v.len > 0) v else a;
                    return out;
                }
            },
        }
    }
    if (out.action == .run_yay and out.save.any() and !asksForMore(out.yay_args.items)) out.action = .save;
    return out;
}

/// Is there anything for yay to do besides its upgrade?
fn asksForMore(yay_args: []const []const u8) bool {
    return yay_args.len > 1 or yay_args.len == 1 and !std.mem.eql(u8, yay_args[0], "--");
}

/// False when the value makes no sense.
fn keep(slot: anytype, value: @TypeOf(slot.*)) bool {
    slot.* = value;
    return value != null;
}

const testing = std.testing;

test "forwards yay flags untouched and strips yayx flags" {
    var p = try parse(testing.allocator, &.{ "--theme", "arcade", "--lang", "en", "-Syu", "--noconfirm" });
    defer p.deinit(testing.allocator);
    try testing.expectEqual(Action.run_yay, p.action);
    try testing.expectEqual(config.Theme.arcade, p.theme_override.?);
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

test "a slip of the finger does not reach yay" {
    const slips = [_][2][]const u8{
        .{ "--setpu", "--setup" },    .{ "--raport", "--report" },       .{ "--them=railgun", "--theme" }, .{ "--sett-theme", "--set-theme" },
        .{ "-setup", "--setup" },     .{ "-demo", "--demo" },            .{ "--stil", "--still" },         .{ "--no-sprite", "--no-sprites" },
        .{ "---report", "--report" }, .{ "--yayx-hlep", "--yayx-help" },
    };
    for (slips) |s| {
        var p = try parse(testing.allocator, &.{ s[0], "arcade" });
        defer p.deinit(testing.allocator);
        try testing.expectEqualStrings(s[1], p.meant.?);
        try testing.expect(std.mem.startsWith(u8, s[0], p.bad_arg.?));
    }
}

/// From yay 13.1.1 (pkg/settings/parser) and the manual of pacman 7.
const of_yay_and_pacman =
    \\add afterclean allsource answerclean answerdiff answeredit answerupgrade arch asdeps asexplicit ask askremovemake askyesremovemake
    \\assume-installed aur aurrpcurl aururl batchinstall bottomup build builddir cachedir cascade changelog check clean cleanafter
    \\cleanbuild cleanmenu color combinedupgrade complete completioninterval config confirm currentconfig database dbonly dbpath debug
    \\defaultconfig delete deps deptest devel diffmenu disable-download-timeout disable-sandbox disable-sandbox-filesystem
    \\disable-sandbox-syscalls doublelineresults downloadonly edit-key editmenu editor editorflags explicit export file files finger
    \\force foreign gendb geninteg getpkgbuild git gitflags gpg gpgdir gpgflags group groups help holdver hookdir ignore ignorearch
    \\ignoregroup import import-tb info init install keepsrc key keyserver list list-keys list-sigs log logfile lsign-key
    \\machinereadable makepkg makepkgconf mflags native needed news noanswerclean noanswerdiff noansweredit noanswerupgrade noarchive
    \\nobuild nocheck nocolor noconfirm nodeps noextract nomakepkgconf noprepare noprogressbar norebuild noredownload noremovemake
    \\nosave noscriptlet nosign numberupgrades overwrite owns packagelist pacman pgpfetch populate print print-format printsrcinfo
    \\provides query quiet rebuild rebuildall rebuildtree recursive recv-keys redownload redownloadall refresh refresh-keys regex remove
    \\removemake repackage repo repo-list requestsplitn rmdeps root rootdir save search searchby separatesources show sign
    \\singlelineresults skipchecksums skipinteg skippgpcheck sortby source stats sudo sudoflags sudoloop sync syncdeps sysroot
    \\sysupgrade topdown unneeded unrequired unvote updatedb upgrade upgrades useask verbose verify verifysource version vote web yay
;

test "every option of yay and pacman gets through" {
    var it = std.mem.tokenizeAny(u8, of_yay_and_pacman, " \n");
    var n: usize = 0;
    while (it.next()) |name| : (n += 1) {
        const long = try std.mem.concat(testing.allocator, u8, &.{ "--", name });
        defer testing.allocator.free(long);
        errdefer std.debug.print("held back: {s}\n", .{long});
        try testing.expect(options.get(long) == null and nearMiss(long) == null);
    }
    try testing.expect(n > 150);
    for ([_][]const u8{ "-", "--", "-S", "-Syu", "-Yc", "-Qdtq", "-Rns", "-Ss", "-Sca", "-h" }) |short| try testing.expect(nearMiss(short) == null);
}

test "options of yay and pacman pass through" {
    const all = [_][]const u8{ "-Qu", "--quiet", "--noconfirm", "--answerclean=None", "--color", "never" };
    var p = try parse(testing.allocator, &all);
    defer p.deinit(testing.allocator);
    try testing.expectEqual(Action.run_yay, p.action);
    try testing.expectEqual(all.len, p.yay_args.items.len);
}

test "several settings are saved at once, whatever else is asked for" {
    var a = try parse(testing.allocator, &.{ "--set-theme=thermoptik", "--tube", "on", "--set-lang", "de", "--themes" });
    defer a.deinit(testing.allocator);
    try testing.expectEqual(Changes{ .theme = .thermoptik, .tube = true, .language = .de }, a.save);
    try testing.expectEqual(Action.themes, a.action);

    var b = try parse(testing.allocator, &.{ "--set-lang", "de" });
    defer b.deinit(testing.allocator);
    try testing.expectEqual(Action.save, b.action);

    var c = try parse(testing.allocator, &.{ "--no-tube", "--no-banner", "--no-sprites", "--theme=railgun", "-Syu" });
    defer c.deinit(testing.allocator);
    try testing.expect(!c.tube and !c.banner and !c.pixels_override.?);
    try testing.expectEqual(config.Theme.railgun, c.theme_override.?);
    try testing.expectEqual(Action.run_yay, c.action);
    try testing.expectEqual(1, c.yay_args.items.len);
}

test "a setting in front of a command does not swallow it" {
    var a = try parse(testing.allocator, &.{ "--tube", "on", "-Syu" });
    defer a.deinit(testing.allocator);
    try testing.expectEqual(Action.run_yay, a.action);
    try testing.expectEqual(true, a.save.tube.?);
    try testing.expectEqualStrings("-Syu", a.yay_args.items[0]);

    // nothing for yay to do: a bare yay would upgrade the system
    for ([_][]const []const u8{ &.{"--tube=on"}, &.{ "--tube=on", "--still" }, &.{ "--tube=on", "--" } }) |argv| {
        var b = try parse(testing.allocator, argv);
        defer b.deinit(testing.allocator);
        try testing.expectEqual(Action.save, b.action);
    }
}

test "behind -- everything belongs to yay" {
    const argv = [_][]const u8{ "--theme=railgun", "-S", "--", "--setup", "--tube", "--raport", "--", "--still" };
    var p = try parse(testing.allocator, &argv);
    defer p.deinit(testing.allocator);
    try testing.expectEqual(Action.run_yay, p.action);
    try testing.expect(p.bad_arg == null and !p.still and !p.save.any());
    try testing.expectEqual(argv.len - 1, p.yay_args.items.len);
    for (argv[1..], p.yay_args.items) |want, got| try testing.expectEqualStrings(want, got);

    try testing.expectEqual(Run.install, runOf(&.{ "--", "zig" }));
    try testing.expectEqual(Run.install, runOf(&.{ "-S", "--", "-u" }));
    try testing.expectEqual(Run.remove, runOf(&.{ "-R", "--", "--clean" }));
}
