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
const Fx = @import("film.zig").Fx;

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
    arcade,
    railgun,
    umbra,
    matrix,
    nachleuchten,
    thermoptik,
    crt84,
    random,

    pub const all = [_]Theme{
        .mohawk_ii,
        .arcade,
        .railgun,
        .umbra,
        .matrix,
        .nachleuchten,
        .thermoptik,
        .crt84,
        .random,
    };

    pub fn keyName(self: Theme) []const u8 {
        return switch (self) {
            .mohawk_ii => "mohawk-ii",
            .umbra => "umbra",
            else => @tagName(self),
        };
    }

    /// Downloads and installation are part of its drawing. The other themes are made of bars.
    pub fn paints(self: Theme) bool {
        return self == .mohawk_ii or @import("film.zig").plays(self);
    }

    pub fn parse(raw: []const u8) ?Theme {
        if (std.ascii.eqlIgnoreCase(raw, "mohawk_ii")) return .mohawk_ii;
        // its name in 0.2.0 and before
        if (std.ascii.eqlIgnoreCase(raw, "boss-hp") or std.ascii.eqlIgnoreCase(raw, "boss_hp")) return .umbra;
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
            .arcade => Text.in(.{ .en = "A pixel yak, four bugs, coffee & a combo", .de = "Ein Pixel-Yak, vier Bugs, Kaffee & Combo" }, l),
            .railgun => Text.in(.{ .en = "How large? Every package a shot onto its size, as computed in 1984", .de = "Wie groß? Jedes Paket ein Schuss auf seine Größe, gerechnet wie 1984" }, l),
            .umbra => Text.in(.{ .en = "What is the big one, and how much of it is left?", .de = "Was ist der dicke Brocken, und wie viel davon ist noch übrig?" }, l),
            .matrix => Text.in(.{ .en = "Rain that knows something, and a white rabbit", .de = "Regen, der etwas weiß, und ein weißes Kaninchen" }, l),
            .thermoptik => Text.in(.{ .en = "Heat is the cloak: your system melts and sets again", .de = "Hitze ist die Tarnung: Dein System schmilzt und erstarrt neu" }, l),
            .crt84 => Text.in(.{ .en = "An amber PC of 1984 writes your packages to a diskette", .de = "Ein Bernstein-PC von 1984 schreibt deine Pakete auf Diskette" }, l),
            .nachleuchten => Text.in(.{ .en = "How long? Every step an arc of light over the time it took", .de = "Wie lange? Jeder Schritt ein Lichtbogen über seine Dauer" }, l),
            .random => Text.in(.{ .en = "Pick a different theme every run", .de = "Bei jedem Lauf ein anderes Theme" }, l),
        };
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
    /// The tube before and after a run.
    tube: bool = false,
    // Effects of the films, named after the fields of `Fx`.
    matrix_rabbit: bool = true,
    matrix_burst: bool = true,
    matrix_wave: bool = true,
    matrix_bolts: bool = false,
    matrix_freeze: bool = false,
    matrix_rockets: bool = false,
    matrix_pills: bool = false,
    nachleuchten_usual: bool = true,
    nachleuchten_names: bool = true,
    umbra_history: bool = true,
    umbra_diamond: bool = true,
    umbra_exit: bool = true,
    railgun_rings: bool = true,
    railgun_mrsi: bool = false,
    railgun_mach: bool = false,
    thermoptik_cold: bool = true,
    thermoptik_flare: bool = true,
    thermoptik_snap: bool = true,
    thermoptik_sensor: bool = true,
    crt84_memory: bool = true,
    crt84_sector: bool = true,
    crt84_reboot: bool = true,
    crt84_logo: bool = true,

    /// Every effect: whose it is, its name there and its key here.
    const effects = blk: {
        var out: []const [3][]const u8 = &.{};
        for (std.meta.fieldNames(Fx)) |whose| for (std.meta.fieldNames(@FieldType(Fx, whose))) |name| {
            out = out ++ &[_][3][]const u8{.{ whose, name, whose ++ "_" ++ name }};
        };
        break :blk out;
    };

    pub fn fx(self: Config) Fx {
        var out: Fx = .{};
        inline for (effects) |e| @field(@field(out, e[0]), e[1]) = @field(self, e[2]);
        return out;
    }

    fn setFx(self: *Config, v: Fx) void {
        inline for (effects) |e| @field(self, e[2]) = @field(@field(v, e[0]), e[1]);
    }

    /// Takes over what cannot be seen because another theme is on.
    fn hideFx(self: *Config, from: Config) void {
        inline for (effects) |e| if (!std.mem.eql(u8, @tagName(self.theme), e[0])) {
            @field(self, e[2]) = @field(from, e[2]);
        };
    }

    /// The profile these switches add up to, null for a choice of one's own.
    pub fn profile(self: Config) ?Profile {
        for (std.enums.values(Profile)) |p| {
            var other = self;
            other.applyProfile(p);
            other.hideFx(self);
            if (self.eql(other)) return p;
        }
        return null;
    }

    pub fn applyProfile(self: *Config, p: Profile) void {
        self.setFx(switch (p) {
            .quiet => .{ .matrix = .{ .rabbit = false, .burst = false, .wave = false }, .nachleuchten = .{ .usual = false, .names = false }, .umbra = .{ .history = false, .diamond = false, .exit = false }, .railgun = .{ .rings = false }, .thermoptik = .{ .cold = false, .flare = false, .snap = false, .sensor = false }, .crt84 = .{ .memory = false, .sector = false, .reboot = false } },
            .standard => .{},
            .cinema => .{ .matrix = .{ .bolts = true, .freeze = true, .rockets = true, .pills = true }, .railgun = .{ .mrsi = true, .mach = true } },
        });
        switch (p) {
            .quiet => {
                self.manifest = false;
                self.download_graph = false;
                self.install_mosaic = false;
                self.hook_stage = false;
                self.report = false;
                self.tube = false;
            },
            .standard => {
                self.manifest = true;
                self.download_graph = self.theme.paints();
                self.install_mosaic = self.theme.paints();
                self.hook_stage = true;
                self.report = true;
                self.tube = false;
            },
            .cinema => {
                self.manifest = true;
                self.download_graph = true;
                self.install_mosaic = true;
                self.hook_stage = true;
                self.report = true;
                self.tube = true;
            },
        }
    }

    /// Puts on another theme. The standard profile goes along, a choice of one's own stays.
    pub fn wear(self: *Config, t: Theme) void {
        const before = self.profile();
        const chosen = self.fx();
        self.theme = t;
        if (before) |p| self.applyProfile(p);
        self.setFx(chosen);
    }

    /// Environment variables hold for one call; never save the result.
    pub fn applyEnv(self: *Config, env: *const std.process.Environ.Map) void {
        if (envBool(env, "YAYX_TUBE")) |v| self.tube = v;
    }

    pub fn eql(a: Config, b: Config) bool {
        return std.meta.eql(a, b);
    }

    const Entries = struct {
        lines: std.mem.SplitIterator(u8, .scalar),

        fn next(it: *Entries) ?[2][]const u8 {
            while (it.lines.next()) |line| if (entry(line)) |e| return e;
            return null;
        }
    };

    /// Key and value, null for comments and the like.
    fn entry(raw_line: []const u8) ?[2][]const u8 {
        const line = std.mem.trim(u8, raw_line, " \t\r");
        if (line.len == 0 or line[0] == '#') return null;
        const eq = std.mem.indexOfScalar(u8, line, '=') orelse return null;
        return .{ std.mem.trim(u8, line[0..eq], " \t"), std.mem.trim(u8, line[eq + 1 ..], " \t") };
    }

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
            } else if (std.mem.eql(u8, key, "tube") or std.mem.eql(u8, key, "cycles")) { // its name before 0.1.0
                if (parseBool(val)) |v| cfg.tube = v;
            } else inline for (effects) |x| {
                if (std.mem.eql(u8, key, x[2])) if (parseBool(val)) |v| {
                    @field(cfg, x[2]) = v;
                };
            }
        }
        return cfg;
    }

    const Key = enum {
        language,
        theme,
        profile,
        manifest,
        download_graph,
        install_mosaic,
        hook_stage,
        report,
        report_always_full,
        tube,
        matrix_rabbit,
        matrix_burst,
        matrix_wave,
        matrix_bolts,
        matrix_freeze,
        matrix_rockets,
        matrix_pills,
        nachleuchten_usual,
        nachleuchten_names,
        umbra_history,
        umbra_diamond,
        umbra_exit,
        railgun_rings,
        railgun_mrsi,
        railgun_mach,
        thermoptik_cold,
        thermoptik_flare,
        thermoptik_snap,
        thermoptik_sensor,
        crt84_memory,
        crt84_sector,
        crt84_reboot,
        crt84_logo,

        fn of(name: []const u8) ?Key {
            if (std.mem.eql(u8, name, "cycles")) return .tube; // its name before 0.1.0
            return std.meta.stringToEnum(Key, name);
        }
    };

    /// Once settings of yayx, now without effect. They leave with the next save.
    const retired: std.StaticStringMap(void) = .initComptime(.{ .{"icons"}, .{"greek_names"} });

    fn value(self: Config, key: Key) []const u8 {
        return switch (key) {
            .language => self.language.keyName(),
            .theme => self.theme.keyName(),
            .profile => if (self.profile()) |p| p.keyName() else "custom",
            inline else => |k| boolStr(@field(self, @tagName(k))),
        };
    }

    pub fn format(self: Config, gpa: Allocator) Allocator.Error![]u8 {
        return self.into(gpa, "# yayx configuration — edited by `yayx --setup` or by hand\n");
    }

    /// Effects of a theme only get a line where they differ from the profile.
    fn goesWithoutSaying(self: Config, key: Key) bool {
        inline for (effects) |e| if (std.mem.eql(u8, @tagName(key), e[2])) {
            var plain: Config = .{};
            // whoever wears another theme and never chose any reads nothing about them
            const worn = std.mem.eql(u8, @tagName(self.theme), e[0]);
            if (!worn and std.meta.eql(@field(self.fx(), e[0]), @field(plain.fx(), e[0]))) return true;
            if (self.profile()) |p| plain.applyProfile(p);
            return @field(self, e[2]) == @field(plain, e[2]);
        };
        return false;
    }

    /// `raw` with these settings in it. Comments and whatever else yayx does not know stay as they are.
    pub fn into(self: Config, gpa: Allocator, raw: []const u8) Allocator.Error![]u8 {
        var out: std.ArrayList(u8) = .empty;
        errdefer out.deinit(gpa);
        var written: std.EnumSet(Key) = .empty;
        var lines = std.mem.splitScalar(u8, raw, '\n');
        while (lines.next()) |line| {
            if (line.len == 0 and lines.peek() == null) break; // only the end of the last line
            const name = if (entry(line)) |e| e[0] else "";
            if (retired.has(name)) continue;
            const key = Key.of(name) orelse {
                try out.print(gpa, "{s}\n", .{line});
                continue;
            };
            if (written.contains(key)) continue;
            written.insert(key);
            try out.print(gpa, "{t} = {s}\n", .{ key, self.value(key) });
        }
        for (std.enums.values(Key)) |key| {
            if (!written.contains(key) and !self.goesWithoutSaying(key)) try out.print(gpa, "{t} = {s}\n", .{ key, self.value(key) });
        }
        return out.toOwnedSlice(gpa);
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

/// More than anybody writes into a configuration.
const max_size = 64 * 1024;

pub fn load(gpa: Allocator, io: Io, env: *const std.process.Environ.Map) Config {
    var buf: [Io.Dir.max_path_bytes]u8 = undefined;
    const path = configPath(env, &buf) orelse return .{};
    const raw = Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(max_size)) catch return .{};
    defer gpa.free(raw);
    return Config.parse(raw);
}

/// Changes the settings in the file and leaves the rest of it alone. If it is a link, so it stays.
pub fn save(gpa: Allocator, io: Io, env: *const std.process.Environ.Map, cfg: Config) !void {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    var buf: [Io.Dir.max_path_bytes]u8 = undefined;
    const known_as = configPath(env, &buf) orelse return error.NoConfigDir;
    const cwd = Io.Dir.cwd();
    if (std.fs.path.dirname(known_as)) |dir| try cwd.createDirPath(io, dir);
    const path = try endOfLinks(a, io, known_as);
    const bytes = if (cwd.readFileAlloc(io, path, a, .limited(max_size))) |raw| try cfg.into(a, raw) else |err| switch (err) {
        error.FileNotFound => try cfg.format(a),
        else => return err,
    };

    const tmp_path = try std.fmt.allocPrint(a, "{s}.tmp", .{path});
    errdefer cwd.deleteFile(io, tmp_path) catch {};
    {
        var f = try cwd.createFile(io, tmp_path, .{ .truncate = true });
        defer f.close(io);
        try f.writeStreamingAll(io, bytes);
        try f.sync(io);
    }
    try cwd.rename(tmp_path, cwd, path, io);
}

/// Where `path` leads in the end, even if nothing is there yet.
fn endOfLinks(a: Allocator, io: Io, path: []const u8) ![]const u8 {
    var at = path;
    for (0..40) |_| { // the kernel does not follow more, either
        var buf: [Io.Dir.max_path_bytes]u8 = undefined;
        const n = Io.Dir.cwd().readLink(io, at, &buf) catch |err| switch (err) {
            error.NotLink, error.FileNotFound => return at,
            else => return err,
        };
        const to = buf[0..n];
        at = if (std.fs.path.isAbsolute(to)) try a.dupe(u8, to) else try std.fmt.allocPrint(a, "{s}/{s}", .{ std.fs.path.dirname(at) orelse ".", to });
    }
    return error.SymLinkLoop;
}

const testing = std.testing;

test "config roundtrip preserves all fields" {
    var orig: Config = .{};
    orig.language = .de;
    orig.theme = .umbra;
    orig.applyProfile(.cinema);
    orig.report_always_full = true;

    const text = try orig.format(testing.allocator);
    defer testing.allocator.free(text);
    const parsed = Config.parse(text);
    try testing.expect(orig.eql(parsed));
}

test "the environment wins over the file" {
    var env: std.process.Environ.Map = .init(testing.allocator);
    defer env.deinit();
    var cfg: Config = .{ .theme = .thermoptik };
    cfg.applyEnv(&env);
    try testing.expect(cfg.eql(.{ .theme = .thermoptik }) and envTheme(&env) == null);
    try env.put("YAYX_THEME", "Railgun");
    try env.put("YAYX_TUBE", "1");
    cfg.applyEnv(&env);
    try testing.expectEqual(Theme.railgun, envTheme(&env).?);
    try testing.expect(cfg.eql(.{ .theme = .thermoptik, .tube = true }));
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

test "a theme that is gone gives way to the default, and the rest stays" {
    for ([_][]const u8{ "mohawk", "katana", "konsens", "synchro" }) |gone| {
        var b: [64]u8 = undefined;
        const cfg = Config.parse(try std.fmt.bufPrint(&b, "theme = {s}\nlanguage = de\nmanifest = off\n", .{gone}));
        try testing.expectEqual((Config{}).theme, cfg.theme);
        try testing.expectEqual(lang_mod.Setting.de, cfg.language);
        try testing.expect(!cfg.manifest);
    }
}

test "a theme that got another name is still found by the old one" {
    for ([_][]const u8{ "boss-hp", "boss_hp", "Boss-HP", "umbra" }) |name| {
        var b: [96]u8 = undefined;
        const cfg = Config.parse(try std.fmt.bufPrint(&b, "theme = {s}\nboss_hp_gate = false\ntube = true\n", .{name}));
        try testing.expectEqual(Theme.umbra, cfg.theme);
        try testing.expect(cfg.tube);
        const text = try cfg.format(testing.allocator);
        defer testing.allocator.free(text);
        try testing.expect(std.mem.indexOf(u8, text, "theme = umbra\n") != null and std.mem.indexOf(u8, text, "boss") == null);
    }
}

test "switches win over the profile, and the profile tells the truth" {
    var cfg = Config.parse("download_graph = false\nprofile = standard\n");
    try testing.expect(!cfg.download_graph and cfg.hook_stage and cfg.profile() == null);
    const text = try cfg.format(testing.allocator);
    defer testing.allocator.free(text);
    try testing.expect(std.mem.indexOf(u8, text, "profile = custom\n") != null);
    try testing.expect(cfg.eql(Config.parse(text)));
    cfg.applyProfile(.cinema);
    cfg.report_always_full = true;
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
    own.wear(.railgun);
    try testing.expect(own.download_graph and !own.install_mosaic and own.profile() == null);
    for ([_]Profile{ .quiet, .cinema }) |p| {
        var cfg: Config = .{};
        cfg.applyProfile(p);
        cfg.wear(.arcade);
        try testing.expect(cfg.profile() == p and cfg.download_graph == (p == .cinema));
    }
}

test "effects follow the profile, and a choice of one's own survives everything" {
    var cfg = Config.parse("theme = matrix\n");
    try testing.expect(cfg.download_graph and cfg.profile() == .standard and std.meta.eql(cfg.fx(), Fx{}));
    const short = try cfg.format(testing.allocator);
    defer testing.allocator.free(short);
    try testing.expect(std.mem.indexOf(u8, short, "matrix_") == null);

    cfg.matrix_bolts = true;
    try testing.expectEqual(null, cfg.profile());
    cfg.wear(.arcade);
    cfg.wear(.matrix);
    const own = try cfg.format(testing.allocator);
    defer testing.allocator.free(own);
    try testing.expect(std.mem.indexOf(u8, own, "matrix_bolts = true\n") != null);
    try testing.expect(cfg.eql(Config.parse(own)) and cfg.matrix_bolts and cfg.matrix_burst);

    for (std.enums.values(Profile)) |p| {
        cfg.applyProfile(p);
        try testing.expectEqual(p, cfg.profile().?);
        const text = try cfg.format(testing.allocator);
        defer testing.allocator.free(text);
        try testing.expect(cfg.eql(Config.parse(text)));
    }
    try testing.expect(cfg.matrix_rockets and cfg.matrix_pills);
}

/// A place for `save` to work in. The configuration is `yayx/config`.
const Home = struct {
    tmp: testing.TmpDir,
    env: std.process.Environ.Map,

    fn init() !Home {
        var h: Home = .{ .tmp = testing.tmpDir(.{}), .env = .init(testing.allocator) };
        const root = try h.tmp.dir.realPathFileAlloc(testing.io, ".", testing.allocator);
        defer testing.allocator.free(root);
        try h.env.put("XDG_CONFIG_HOME", root);
        try h.tmp.dir.createDirPath(testing.io, "yayx");
        return h;
    }

    fn deinit(h: *Home) void {
        h.env.deinit();
        h.tmp.cleanup();
    }

    fn put(h: *Home, name: []const u8, bytes: []const u8) !void {
        try h.tmp.dir.writeFile(testing.io, .{ .sub_path = name, .data = bytes });
    }

    fn expect(h: *Home, name: []const u8, bytes: []const u8) !void {
        const got = try h.tmp.dir.readFileAlloc(testing.io, name, testing.allocator, .limited(4096));
        defer testing.allocator.free(got);
        try testing.expectEqualStrings(bytes, got);
    }
};

test "saving goes where a link leads, and the link stays" {
    var h: Home = try .init();
    defer h.deinit();
    const d = h.tmp.dir;
    try d.createDirPath(testing.io, "dotfiles");
    try h.put("dotfiles/real", "theme = arcade\n");
    try d.symLink(testing.io, "real", "dotfiles/yayx", .{});
    try d.symLink(testing.io, "../dotfiles/yayx", "yayx/config", .{});
    // the second time round the end of the chain is missing
    for (0..2) |_| {
        try save(testing.allocator, testing.io, &h.env, .{ .theme = .railgun });
        var buf: [64]u8 = undefined;
        try testing.expectEqualStrings("../dotfiles/yayx", buf[0..try d.readLink(testing.io, "yayx/config", &buf)]);
        try testing.expectEqualStrings("real", buf[0..try d.readLink(testing.io, "dotfiles/yayx", &buf)]);
        try testing.expectError(error.NotLink, d.readLink(testing.io, "dotfiles/real", &buf));
        try testing.expect(load(testing.allocator, testing.io, &h.env).eql(.{ .theme = .railgun }));
        try d.deleteFile(testing.io, "dotfiles/real");
    }
    // a circle has no end to write to
    try d.symLink(testing.io, "yayx", "dotfiles/real", .{});
    try testing.expectError(error.SymLinkLoop, save(testing.allocator, testing.io, &h.env, .{}));
}

test "saving keeps what somebody else has written" {
    var h: Home = try .init();
    defer h.deinit();
    try h.put("yayx/config",
        \\# my own words
        \\theme = arcade
        \\  future_key=42
        \\
        \\not a setting
        \\icons = off
        \\# tube = never
        \\cycles = false
        \\tube = false
        \\report = off
    );
    try save(testing.allocator, testing.io, &h.env, .{ .theme = .arcade, .tube = true, .language = .de });
    try h.expect("yayx/config",
        \\# my own words
        \\theme = arcade
        \\  future_key=42
        \\
        \\not a setting
        \\# tube = never
        \\tube = true
        \\report = true
        \\language = de
        \\profile = cinema
        \\manifest = true
        \\download_graph = true
        \\install_mosaic = true
        \\hook_stage = true
        \\report_always_full = false
        \\
    );
}

test "saving does not replace what it cannot read" {
    var h: Home = try .init();
    defer h.deinit();
    const big = try testing.allocator.alloc(u8, max_size + 1);
    defer testing.allocator.free(big);
    @memset(big, '#');
    try h.put("yayx/config", big);
    try testing.expectError(error.StreamTooLong, save(testing.allocator, testing.io, &h.env, .{}));
    try testing.expectEqual(big.len, (try h.tmp.dir.statFile(testing.io, "yayx/config", .{})).size);
}
