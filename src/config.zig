// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! Plain key = value configuration stored at `$XDG_CONFIG_HOME/yayx/config`.
//! Designed to stay readable by hand and editable live from the Text-BIOS setup.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const lang_mod = @import("lang.zig");
const Lang = lang_mod.Lang;
const Text = lang_mod.Text;

pub const Profile = enum {
    quiet,
    standard,
    cinema,

    pub fn keyName(self: Profile) []const u8 {
        return @tagName(self);
    }

    pub fn label(self: Profile, l: Lang) []const u8 {
        return switch (self) {
            .quiet => Text.in(.{ .en = "Quiet", .de = "Still" }, l),
            .standard => Text.in(.{ .en = "Standard", .de = "Standard" }, l),
            .cinema => Text.in(.{ .en = "Cinema", .de = "Kino" }, l),
        };
    }

    pub fn next(self: Profile) Profile {
        return switch (self) {
            .quiet => .standard,
            .standard => .cinema,
            .cinema => .quiet,
        };
    }

    pub fn prev(self: Profile) Profile {
        return switch (self) {
            .quiet => .cinema,
            .standard => .quiet,
            .cinema => .standard,
        };
    }

    pub fn parse(raw: []const u8) ?Profile {
        if (std.ascii.eqlIgnoreCase(raw, "quiet") or std.ascii.eqlIgnoreCase(raw, "still")) return .quiet;
        if (std.ascii.eqlIgnoreCase(raw, "standard")) return .standard;
        if (std.ascii.eqlIgnoreCase(raw, "cinema") or std.ascii.eqlIgnoreCase(raw, "kino")) return .cinema;
        return null;
    }
};

pub const Theme = enum {
    mohawk_ii,
    mohawk,
    arcade,
    railgun,
    katana,
    boss_hp,
    matrix,
    synchro,
    thermoptik,
    konsens,
    nachleuchten,
    random,

    pub const all = [_]Theme{
        .mohawk_ii,
        .mohawk,
        .arcade,
        .railgun,
        .katana,
        .boss_hp,
        .matrix,
        .synchro,
        .thermoptik,
        .konsens,
        .nachleuchten,
        .random,
    };

    pub fn keyName(self: Theme) []const u8 {
        return switch (self) {
            .mohawk_ii => "mohawk-ii",
            .boss_hp => "boss-hp",
            else => @tagName(self),
        };
    }

    /// Downloads and installation are part of its drawing. The other themes are made of bars.
    pub fn paints(self: Theme) bool {
        return self == .mohawk_ii;
    }

    pub fn parse(raw: []const u8) ?Theme {
        if (std.ascii.eqlIgnoreCase(raw, "mohawk_ii")) return .mohawk_ii;
        if (std.ascii.eqlIgnoreCase(raw, "boss-hp") or std.ascii.eqlIgnoreCase(raw, "boss_hp")) return .boss_hp;
        inline for (all) |t| {
            if (std.ascii.eqlIgnoreCase(raw, t.keyName())) return t;
        }
        return null;
    }

    pub fn next(self: Theme) Theme {
        for (all, 0..) |t, i| {
            if (t == self) return all[(i + 1) % all.len];
        }
        return .mohawk_ii;
    }

    pub fn prev(self: Theme) Theme {
        for (all, 0..) |t, i| {
            if (t == self) return all[(i + all.len - 1) % all.len];
        }
        return .mohawk_ii;
    }

    pub fn summary(self: Theme, l: Lang) []const u8 {
        return switch (self) {
            .mohawk_ii => Text.in(.{ .en = "One run, one drawing: mountains of light, the Λ blade", .de = "Ein Lauf, eine Zeichnung: Lichtgebirge, Λ-Klinge" }, l),
            .mohawk => Text.in(.{ .en = "Hairline cyan/pink light needle (OLED)", .de = "Filigrane Cyan/Pink-Lichtnadel (OLED)" }, l),
            .arcade => Text.in(.{ .en = "A pixel yak, four bugs, coffee & a combo", .de = "Ein Pixel-Yak, vier Bugs, Kaffee & Combo" }, l),
            .railgun => Text.in(.{ .en = "Plasma railgun & target lock", .de = "Plasma-Railgun mit Zielkreuz" }, l),
            .katana => Text.in(.{ .en = "Neon blade slicing a data crystal", .de = "Neon-Klinge zerteilt Datenkristall" }, l),
            .boss_hp => Text.in(.{ .en = "Boss health bar melting down", .de = "Boss-Lebensbalken schmilzt herunter" }, l),
            .matrix => Text.in(.{ .en = "Katakana stream into a cyber core", .de = "Katakana-Datenstrom zum Kern" }, l),
            .synchro => Text.in(.{ .en = "Dual Braille oscilloscope waves", .de = "Doppel-Braille-Oszilloskop-Wellen" }, l),
            .thermoptik => Text.in(.{ .en = "Cloaked stealth bar revealing at 85%", .de = "Getarnter Balken, enttarnt ab 85 %" }, l),
            .konsens => Text.in(.{ .en = "Three Fates (K / L / A) voting bar", .de = "Drei Moiren (K / L / A) am Faden" }, l),
            .nachleuchten => Text.in(.{ .en = "Red tail-light trails & speedlines", .de = "Rote Lichtspur mit Nachglühen" }, l),
            .random => Text.in(.{ .en = "Pick a different theme every run", .de = "Bei jedem Lauf ein anderes Theme" }, l),
        };
    }
};

pub const Icons = enum {
    off,
    owl,
    small,
    large,

    pub fn keyName(self: Icons) []const u8 {
        return @tagName(self);
    }

    pub fn label(self: Icons, l: Lang) []const u8 {
        return switch (self) {
            .off => Text.in(.{ .en = "Off", .de = "Aus" }, l),
            .owl => Text.in(.{ .en = "Owl only", .de = "Nur Eule" }, l),
            .small => Text.in(.{ .en = "Small (inline)", .de = "Klein (in der Zeile)" }, l),
            .large => Text.in(.{ .en = "Large (2 rows)", .de = "Groß (2 Zeilen)" }, l),
        };
    }

    pub fn next(self: Icons) Icons {
        return switch (self) {
            .off => .owl,
            .owl => .small,
            .small => .large,
            .large => .off,
        };
    }

    pub fn prev(self: Icons) Icons {
        return switch (self) {
            .off => .large,
            .owl => .off,
            .small => .owl,
            .large => .small,
        };
    }

    pub fn parse(raw: []const u8) ?Icons {
        if (std.ascii.eqlIgnoreCase(raw, "off") or std.ascii.eqlIgnoreCase(raw, "aus")) return .off;
        if (std.ascii.eqlIgnoreCase(raw, "owl") or std.ascii.eqlIgnoreCase(raw, "eule")) return .owl;
        if (std.ascii.eqlIgnoreCase(raw, "small") or std.ascii.eqlIgnoreCase(raw, "klein")) return .small;
        if (std.ascii.eqlIgnoreCase(raw, "large") or std.ascii.eqlIgnoreCase(raw, "gross") or std.mem.eql(u8, raw, "groß")) return .large;
        return null;
    }
};

pub const Config = struct {
    language: lang_mod.Setting = .auto,
    theme: Theme = .mohawk_ii,
    manifest: bool = true,
    download_graph: bool = true,
    install_mosaic: bool = true,
    hook_stage: bool = true,
    report: bool = true,
    report_always_full: bool = false,
    cycles: bool = false,
    icons: Icons = .small,
    greek_names: bool = false,

    /// The profile these switches add up to, null for a choice of one's own.
    pub fn profile(self: Config) ?Profile {
        for (std.enums.values(Profile)) |p| {
            var other = self;
            other.applyProfile(p);
            if (self.eql(other)) return p;
        }
        return null;
    }

    pub fn applyProfile(self: *Config, p: Profile) void {
        switch (p) {
            .quiet => {
                self.manifest = false;
                self.download_graph = false;
                self.install_mosaic = false;
                self.hook_stage = false;
                self.report = false;
                self.cycles = false;
            },
            .standard => {
                self.manifest = true;
                self.download_graph = self.theme.paints();
                self.install_mosaic = self.theme.paints();
                self.hook_stage = true;
                self.report = true;
                self.cycles = false;
            },
            .cinema => {
                self.manifest = true;
                self.download_graph = true;
                self.install_mosaic = true;
                self.hook_stage = true;
                self.report = true;
                self.cycles = true;
            },
        }
    }

    /// Puts on another theme. The standard profile goes along, a choice of one's own stays.
    pub fn wear(self: *Config, t: Theme) void {
        const before = self.profile();
        self.theme = t;
        if (before) |p| self.applyProfile(p);
    }

    /// Environment variables hold for one call; never save the result.
    pub fn applyEnv(self: *Config, env: *const std.process.Environ.Map) void {
        if (envBool(env, "YAYX_CYCLES")) |v| self.cycles = v;
        if (envBool(env, "YAYX_PANTHEON")) |v| self.greek_names = v;
        if (Icons.parse(env.get("YAYX_ICONS") orelse "")) |v| self.icons = v;
    }

    pub fn eql(a: Config, b: Config) bool {
        return std.meta.eql(a, b);
    }

    const Entries = struct {
        lines: std.mem.SplitIterator(u8, .scalar),

        fn next(it: *Entries) ?[2][]const u8 {
            while (it.lines.next()) |raw_line| {
                const line = std.mem.trim(u8, raw_line, " \t\r");
                if (line.len == 0 or line[0] == '#') continue;
                const eq = std.mem.indexOfScalar(u8, line, '=') orelse continue;
                return .{ std.mem.trim(u8, line[0..eq], " \t"), std.mem.trim(u8, line[eq + 1 ..], " \t") };
            }
            return null;
        }
    };

    pub fn parse(raw: []const u8) Config {
        var cfg: Config = .{};
        // theme and profile are the ground the single switches stand on, wherever they are written
        var first: Entries = .{ .lines = std.mem.splitScalar(u8, raw, '\n') };
        while (first.next()) |e| {
            if (std.mem.eql(u8, e[0], "profile")) {
                if (Profile.parse(e[1])) |p| cfg.applyProfile(p);
            } else if (std.mem.eql(u8, e[0], "theme")) {
                if (Theme.parse(e[1])) |t| cfg.wear(t);
            }
        }
        var entries: Entries = .{ .lines = std.mem.splitScalar(u8, raw, '\n') };
        while (entries.next()) |e| {
            const key, const val = e;
            if (std.mem.eql(u8, key, "language")) {
                if (lang_mod.Setting.parse(val)) |v| cfg.language = v;
            } else if (std.mem.eql(u8, key, "manifest")) {
                if (parseBool(val)) |v| cfg.manifest = v;
            } else if (std.mem.eql(u8, key, "download_graph")) {
                if (parseBool(val)) |v| cfg.download_graph = v;
            } else if (std.mem.eql(u8, key, "install_mosaic")) {
                if (parseBool(val)) |v| cfg.install_mosaic = v;
            } else if (std.mem.eql(u8, key, "hook_stage")) {
                if (parseBool(val)) |v| cfg.hook_stage = v;
            } else if (std.mem.eql(u8, key, "report")) {
                if (parseBool(val)) |v| cfg.report = v;
            } else if (std.mem.eql(u8, key, "report_always_full")) {
                if (parseBool(val)) |v| cfg.report_always_full = v;
            } else if (std.mem.eql(u8, key, "cycles")) {
                if (parseBool(val)) |v| cfg.cycles = v;
            } else if (std.mem.eql(u8, key, "icons")) {
                if (Icons.parse(val)) |v| cfg.icons = v;
            } else if (std.mem.eql(u8, key, "greek_names")) {
                if (parseBool(val)) |v| cfg.greek_names = v;
            }
        }
        return cfg;
    }

    pub fn format(self: Config, gpa: Allocator) Allocator.Error![]u8 {
        return std.fmt.allocPrint(gpa,
            \\# yayx configuration — edited by `yayx --setup` or by hand
            \\language = {s}
            \\theme = {s}
            \\profile = {s}
            \\manifest = {s}
            \\download_graph = {s}
            \\install_mosaic = {s}
            \\hook_stage = {s}
            \\report = {s}
            \\report_always_full = {s}
            \\cycles = {s}
            \\icons = {s}
            \\greek_names = {s}
            \\
        , .{
            self.language.keyName(),
            self.theme.keyName(),
            if (self.profile()) |p| p.keyName() else "custom",
            boolStr(self.manifest),
            boolStr(self.download_graph),
            boolStr(self.install_mosaic),
            boolStr(self.hook_stage),
            boolStr(self.report),
            boolStr(self.report_always_full),
            boolStr(self.cycles),
            self.icons.keyName(),
            boolStr(self.greek_names),
        });
    }
};

pub fn parseBool(s: []const u8) ?bool {
    if (std.ascii.eqlIgnoreCase(s, "true") or std.ascii.eqlIgnoreCase(s, "on") or
        std.ascii.eqlIgnoreCase(s, "yes") or std.ascii.eqlIgnoreCase(s, "an") or std.ascii.eqlIgnoreCase(s, "ja") or std.mem.eql(u8, s, "1")) return true;
    if (std.ascii.eqlIgnoreCase(s, "false") or std.ascii.eqlIgnoreCase(s, "off") or
        std.ascii.eqlIgnoreCase(s, "no") or std.ascii.eqlIgnoreCase(s, "aus") or std.ascii.eqlIgnoreCase(s, "nein") or std.mem.eql(u8, s, "0")) return false;
    return null;
}

pub fn envBool(env: *const std.process.Environ.Map, name: []const u8) ?bool {
    return parseBool(std.mem.trim(u8, env.get(name) orelse return null, " "));
}

fn boolStr(v: bool) []const u8 {
    return if (v) "true" else "false";
}

/// The theme `YAYX_THEME` asks for.
pub fn envTheme(env: *const std.process.Environ.Map) ?Theme {
    return Theme.parse(env.get("YAYX_THEME") orelse "");
}

/// Resolves `$XDG_CONFIG_HOME/yayx/config` or `$HOME/.config/yayx/config`.
pub fn configPath(env: *const std.process.Environ.Map, buf: []u8) ?[]const u8 {
    if (env.get("XDG_CONFIG_HOME")) |xdg| {
        if (xdg.len > 0) return std.fmt.bufPrint(buf, "{s}/yayx/config", .{xdg}) catch null;
    }
    if (env.get("HOME")) |home| {
        if (home.len > 0) return std.fmt.bufPrint(buf, "{s}/.config/yayx/config", .{home}) catch null;
    }
    return null;
}

pub fn load(gpa: Allocator, io: Io, env: *const std.process.Environ.Map) Config {
    var buf: [Io.Dir.max_path_bytes]u8 = undefined;
    const path = configPath(env, &buf) orelse return .{};
    const raw = Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(64 * 1024)) catch return .{};
    defer gpa.free(raw);
    return Config.parse(raw);
}

pub fn save(gpa: Allocator, io: Io, env: *const std.process.Environ.Map, cfg: Config) !void {
    var buf: [Io.Dir.max_path_bytes]u8 = undefined;
    const path = configPath(env, &buf) orelse return error.NoConfigDir;
    const cwd = Io.Dir.cwd();
    if (std.fs.path.dirname(path)) |dir| try cwd.createDirPath(io, dir);
    const bytes = try cfg.format(gpa);
    defer gpa.free(bytes);

    var tmp_buf: [Io.Dir.max_path_bytes]u8 = undefined;
    const tmp_path = try std.fmt.bufPrint(&tmp_buf, "{s}.tmp", .{path});
    {
        var f = try cwd.createFile(io, tmp_path, .{ .truncate = true });
        defer f.close(io);
        try f.writeStreamingAll(io, bytes);
        try f.sync(io);
    }
    try cwd.rename(tmp_path, cwd, path, io);
}

const testing = std.testing;

test "config roundtrip preserves all fields" {
    var orig: Config = .{};
    orig.language = .de;
    orig.theme = .boss_hp;
    orig.applyProfile(.cinema);
    orig.report_always_full = true;
    orig.icons = .large;
    orig.greek_names = false;

    const text = try orig.format(testing.allocator);
    defer testing.allocator.free(text);
    const parsed = Config.parse(text);
    try testing.expect(orig.eql(parsed));
}

test "the environment wins over the file" {
    var env: std.process.Environ.Map = .init(testing.allocator);
    defer env.deinit();
    var cfg: Config = .{ .theme = .konsens };
    cfg.applyEnv(&env);
    try testing.expect(cfg.eql(.{ .theme = .konsens }) and envTheme(&env) == null);
    try env.put("YAYX_THEME", "Katana");
    try env.put("YAYX_CYCLES", "1");
    try env.put("YAYX_PANTHEON", "nein");
    try env.put("YAYX_ICONS", "groß");
    cfg.applyEnv(&env);
    try testing.expectEqual(Theme.katana, envTheme(&env).?);
    try testing.expect(cfg.eql(.{ .theme = .konsens, .cycles = true, .greek_names = false, .icons = .large }));
}

test "config ignores unknown keys and comments" {
    const raw =
        \\# comment
        \\language = deutsch
        \\unknown_future_key = 42
        \\theme = arcade
        \\profile = still
        \\manifest = aus
    ;
    const cfg = Config.parse(raw);
    try testing.expectEqual(lang_mod.Setting.de, cfg.language);
    try testing.expectEqual(Theme.arcade, cfg.theme);
    try testing.expect(!cfg.manifest and !cfg.hook_stage and !cfg.report);
    try testing.expectEqual(Profile.quiet, cfg.profile().?);
}

test "switches win over the profile, and the profile tells the truth" {
    var cfg = Config.parse("download_graph = false\nprofile = standard\n");
    try testing.expect(!cfg.download_graph and cfg.hook_stage and cfg.profile() == null);
    const text = try cfg.format(testing.allocator);
    defer testing.allocator.free(text);
    try testing.expect(std.mem.indexOf(u8, text, "profile = custom\n") != null);
    try testing.expect(cfg.eql(Config.parse(text)));
    cfg.applyProfile(.cinema);
    cfg.icons = .owl;
    try testing.expectEqual(Profile.cinema, cfg.profile().?);
}

test "standard is the picture a theme is made for" {
    try testing.expectEqual(Profile.standard, (Config{}).profile().?);
    for ([_][]const u8{ "theme = arcade\n", "theme = arcade\nprofile = standard\n", "profile = standard\ntheme = arcade\n", "theme = random\n" }) |raw| {
        var cfg = Config.parse(raw);
        try testing.expect(cfg.manifest and !cfg.download_graph and !cfg.install_mosaic and cfg.profile() == .standard);
        cfg.wear(.mohawk_ii);
        try testing.expect(cfg.eql(.{}));
    }
    // whoever has chosen for himself keeps it, and the other profiles are the same everywhere
    var own = Config.parse("theme = arcade\ndownload_graph = true\n");
    own.wear(.katana);
    try testing.expect(own.download_graph and !own.install_mosaic and own.profile() == null);
    for ([_]Profile{ .quiet, .cinema }) |p| {
        var cfg: Config = .{};
        cfg.applyProfile(p);
        cfg.wear(.arcade);
        try testing.expect(cfg.profile() == p and cfg.download_graph == (p == .cinema));
    }
}
