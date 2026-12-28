// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! What tells the themes apart: colors, language of the phase names and the
//! state their bars carry from one frame to the next.
//!
//! `mohawk-ii` gets its colors from ICHOR (`ichor.zig`). All others bring their
//! own; where the illogical-impulse dotfiles are installed, they follow the
//! terminal colors generated there, and the pink and cyan of the MOHAWK shell.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const text = @import("text.zig");
const lines = @import("lines.zig");
const config = @import("config.zig");
const Roles = @import("ichor.zig").Roles;
const Sheet = @import("sprites.zig").Sheet;
const Rgb = text.Rgb;
const lerp = text.lerp;
const shade = text.shade;

pub const Theme = config.Theme;

pub fn rgb(r: u8, g: u8, b: u8) Rgb {
    return .{ .r = r, .g = g, .b = b };
}

pub const amber = rgb(255, 190, 80);
pub const paper = rgb(245, 240, 230);
pub const body_ink = rgb(225, 222, 232);
pub const alarm = rgb(255, 60, 60);

pub const Palette = struct {
    primary: Rgb = rgb(101, 219, 179),
    secondary: Rgb = rgb(135, 209, 234),
    accent: Rgb = rgb(193, 245, 142),
    gold: Rgb = rgb(255, 224, 48),
    warn: Rgb = rgb(255, 170, 50),
    danger: Rgb = rgb(255, 42, 85),
    magenta: Rgb = rgb(255, 92, 198),
    neon: Rgb = rgb(34, 238, 255),
    white: Rgb = rgb(248, 255, 242),
    track: Rgb = rgb(56, 82, 92),
    text: Rgb = rgb(212, 219, 200),
    pink: Rgb = rgb(255, 0, 135),
    cyan: Rgb = rgb(0, 229, 255),

    pub fn load(gpa: Allocator, io: Io, env: *const std.process.Environ.Map) Palette {
        var out: Palette = .{};
        const home = env.get("HOME") orelse return out;
        for ([_][]const u8{
            ".local/state/quickshell/user/generated/terminal/kitty-theme.conf", ".config/quickshell/ii/modules/mohawk/Mohawk.qml",
        }, [_]*const fn (*Palette, []const u8) void{ &terminal, &shell }) |tail, apply| {
            var buf: [Io.Dir.max_path_bytes]u8 = undefined;
            const path = std.fmt.bufPrint(&buf, "{s}/{s}", .{ home, tail }) catch continue;
            const raw = Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(1 << 20)) catch continue;
            defer gpa.free(raw);
            apply(&out, raw);
        }
        return out;
    }

    /// The color file illogical-impulse generates for Kitty.
    fn terminal(p: *Palette, raw: []const u8) void {
        const Set = struct { key: []const u8, to: *Rgb };
        // a later entry wins over an earlier one, whatever the order in the file
        for ([_]Set{
            .{ .key = "color2", .to = &p.primary },   .{ .key = "color255", .to = &p.primary },
            .{ .key = "color6", .to = &p.secondary }, .{ .key = "color251", .to = &p.secondary },
            .{ .key = "color3", .to = &p.accent },    .{ .key = "color10", .to = &p.white },
            .{ .key = "color245", .to = &p.track },   .{ .key = "foreground", .to = &p.text },
        }) |set| {
            var it = std.mem.splitScalar(u8, raw, '\n');
            while (it.next()) |line| {
                var words = std.mem.tokenizeAny(u8, line, " \t\r");
                if (!std.mem.eql(u8, words.next() orelse continue, set.key)) continue;
                if (Rgb.parseHex(words.next() orelse continue)) |c| set.to.* = c;
            }
        }
    }

    /// `property color pink: "#FF0087"` in the shell's QML.
    fn shell(p: *Palette, raw: []const u8) void {
        for ([_][]const u8{ "pink", "accent" }, [_]*Rgb{ &p.pink, &p.cyan }) |key, to| {
            var it = std.mem.splitScalar(u8, raw, '\n');
            while (it.next()) |line| {
                var words = std.mem.tokenizeAny(u8, line, " \t\r:");
                while (words.next()) |w| {
                    if (std.mem.eql(u8, w, "property")) break;
                } else continue;
                if (!std.mem.eql(u8, words.next() orelse continue, "color")) continue;
                if (!std.mem.eql(u8, words.next() orelse continue, key)) continue;
                const value = std.mem.trim(u8, words.next() orelse continue, "\"");
                if (Rgb.parseHex(value)) |c| {
                    to.* = c;
                    break;
                }
            }
        }
    }
};

/// The one color of `matrix` that no wallpaper changes.
pub const matrix_green = rgb(72, 224, 150);
/// And of `nachleuchten`.
pub const night_red = rgb(235, 22, 44);
/// Of `boss-hp`: its light, and what flows in its veins.
pub const boss_gold = rgb(226, 184, 118);
pub const boss_red = rgb(206, 32, 40);
/// Where a line of light is being drawn right now.
pub const night_glow = rgb(255, 150, 130);
/// Of `railgun`: phosphor amber, and where the beam is fresh.
pub const rail_amber = rgb(255, 148, 28);
pub const rail_glow = rgb(255, 214, 118);
/// Of `thermoptik`: cold, thawing and hot.
pub const haze_blue = rgb(44, 166, 226);
pub const haze_pale = rgb(168, 214, 236);
pub const haze_pink = rgb(255, 84, 160);

/// Colors by meaning. `signal` = your turn, `system` = commands, `time` = wait,
/// `ok` = done, `info` = good to know.
pub const Tones = struct {
    accent: Rgb,
    second: Rgb,
    track: Rgb,
    ink: Rgb,
    val: Rgb,
    dim: Rgb,
    faint: Rgb,
    frame: Rgb,
    signal: Rgb,
    system: Rgb,
    time: Rgb,
    ok: Rgb,
    info: Rgb,
    failure: Rgb,

    /// `mohawk-ii`.
    pub fn from(c: Roles) Tones {
        return .{
            .accent = c.accent,
            .second = c.accent,
            .track = c.rail,
            .ink = c.text,
            .val = c.val(),
            .dim = c.text_dim,
            .faint = c.faint(),
            .frame = c.rail,
            .signal = c.signal,
            .system = c.accent,
            .time = c.time,
            .ok = c.ok,
            .info = c.info,
            .failure = c.signal,
        };
    }

    pub fn of(t: Theme, p: Palette, c: Roles) Tones {
        if (t == .mohawk_ii) return .from(c);
        const second = switch (t) {
            .matrix => matrix_green,
            .nachleuchten => rgb(214, 128, 118),
            .boss_hp => rgb(206, 176, 128),
            .railgun => rgb(214, 162, 84),
            .thermoptik => rgb(110, 176, 210),
            else => p.secondary,
        };
        const hue = vivid(second);
        const steel = lerp(body_ink, hue, 0.38);
        return .{
            .accent = switch (t) {
                .synchro => rgb(255, 112, 0),
                .thermoptik => haze_blue,
                .nachleuchten => night_red,
                .boss_hp => boss_gold,
                .railgun => rail_amber,
                .matrix => matrix_green,
                else => p.accent,
            },
            .second = second,
            .track = shade(second, 0.30),
            .ink = body_ink,
            .val = shade(lerp(body_ink, hue, 0.22), 0.90),
            .dim = shade(steel, 0.66),
            .faint = shade(steel, 0.50),
            .frame = shade(lerp(body_ink, hue, 0.60), 0.30),
            .signal = p.pink,
            .system = p.cyan,
            .time = amber,
            .ok = rgb(94, 226, 168),
            .info = rgb(164, 148, 244),
            .failure = rgb(255, 95, 95),
        };
    }

    /// The larger the download, the brighter (logarithmic, 0.1 to 100 MiB).
    pub fn size(c: Tones, bytes: f64) Rgb {
        return lerp(c.faint, c.val, (std.math.log10(@max(bytes / (1024 * 1024), 0.1)) + 1) / 3);
    }
};

/// Same hue, at least this saturated: pastel wallpaper colors would only tint gray.
fn vivid(c: Rgb) Rgb {
    const sat = 0.65;
    const hi = text.flt(@max(c.r, c.g, c.b));
    const lo = text.flt(@min(c.r, c.g, c.b));
    if (hi == lo or (hi - lo) / hi >= sat) return c;
    var out: [3]u8 = undefined;
    for (&out, [3]u8{ c.r, c.g, c.b }) |*o, v| o.* = @intFromFloat(@max(0.0, hi - (hi - text.flt(v)) * sat * hi / (hi - lo)));
    return rgb(out[0], out[1], out[2]);
}

/// Phase names of the theme that bows to Japan are kanji.
pub fn kanji(t: Theme) bool {
    return t == .synchro;
}

/// Themes with their own phase lines instead of `[TAG]`.
pub fn quietHeads(t: Theme) bool {
    return kanji(t) or @import("film.zig").plays(t);
}

/// Everything about the theme of a run. Lives as long as the run does.
pub const Kit = struct {
    gpa: Allocator,
    theme: Theme = .mohawk_ii,
    p: Palette = .{},
    /// The one that is running, "" if nobody asked.
    kernel: []const u8 = "",
    roles: Roles = .{},
    tones: Tones = .from(.{}),
    /// Null outside Kitty.
    sheet: ?*Sheet = null,
    /// What the films do on top.
    fx: @import("film.zig").Fx = .{},
    ticks: usize = 0,
    /// `arcade` awards more for every further package.
    scores: std.AutoHashMapUnmanaged(u64, u8) = .empty,

    pub fn init(gpa: Allocator, t: Theme, p: Palette, c: Roles, sheet: ?*Sheet) Kit {
        return .{
            .gpa = gpa,
            .theme = t,
            .p = p,
            .roles = c,
            .tones = .of(t, p, c),
            .sheet = sheet,
        };
    }

    pub fn deinit(k: *Kit) void {
        k.scores.deinit(k.gpa);
    }

    /// The second name of a phase, empty where the theme has none.
    pub fn word(k: *const Kit, w: lines.Word) []const u8 {
        return if (kanji(k.theme)) w.kanji() else "";
    }

    pub fn score(k: *Kit, key: []const u8) text.Error!usize {
        const n = k.scores.count();
        const e = try k.scores.getOrPut(k.gpa, std.hash.Wyhash.hash(0, key));
        if (!e.found_existing) e.value_ptr.* = @intCast(@min(4, n));
        return @as(usize, 200) << @intCast(e.value_ptr.*);
    }
};

const testing = std.testing;

test "colors come from the terminal and the shell" {
    var p: Palette = .{};
    Palette.terminal(&p, "# x\ncolor255 #010203\ncolor2 #ffffff\ncolor6   #040506\ncolor3 nonsense\nforeground #12345\n");
    try testing.expectEqual(rgb(1, 2, 3), p.primary);
    try testing.expectEqual(rgb(4, 5, 6), p.secondary);
    try testing.expectEqual((Palette{}).accent, p.accent);
    try testing.expectEqual((Palette{}).text, p.text);
    Palette.shell(&p, "    readonly property color pink: \"#0A0B0C\"\n  property color accent : \"#112233\"\n property color accent: \"#ffffff\"");
    try testing.expectEqual(rgb(10, 11, 12), p.pink);
    try testing.expectEqual(rgb(0x11, 0x22, 0x33), p.cyan);
}
