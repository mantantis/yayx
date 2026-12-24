// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! Colors of the `mohawk-ii` theme. ARKHE's palette engine ICHOR writes them to
//! `$XDG_CONFIG_HOME/arkhe/ichor/ThemeTokens.json`; without that file, or with a
//! broken one, the built-in `obsidian` values apply.

const std = @import("std");
const text = @import("text.zig");
const Rgb = text.Rgb;
const Io = std.Io;

/// Meaning is the same everywhere: `signal` = your turn or careful,
/// `accent` = system, `time` = duration, `ok` = done and harmless.
pub const Roles = struct {
    text: Rgb = .hex("#D6E4E7"),
    text_dim: Rgb = .hex("#57969E"),
    accent: Rgb = .hex("#00E5FF"),
    muted: Rgb = .hex("#00788A"),
    rail: Rgb = .hex("#004650"),
    bridge: Rgb = .hex("#00282E"),
    signal: Rgb = .hex("#FF0087"),
    time: Rgb = .hex("#FFB000"),
    ok: Rgb = .hex("#2EE6A6"),
    info: Rgb = .hex("#A494F4"),

    pub fn val(c: Roles) Rgb {
        return text.shade(c.text, 0.88);
    }

    pub fn faint(c: Roles) Rgb {
        return text.lerp(c.muted, c.text_dim, 0.35);
    }

    /// 0 = rail, middle = accent, 1 = cold silver.
    pub fn ramp(c: Roles, raw: f64) Rgb {
        const v = text.clamp01(raw);
        if (v < 0.35) return text.lerp(c.rail, c.muted, v / 0.35);
        if (v < 0.75) return text.lerp(c.muted, c.accent, (v - 0.35) / 0.4);
        return text.lerp(c.accent, c.text, (v - 0.75) / 0.25);
    }

    /// The larger the download, the brighter (logarithmic, 0.1 to 100 MiB).
    pub fn size(c: Roles, bytes: f64) Rgb {
        const mib = bytes / (1024 * 1024);
        return text.lerp(c.faint(), c.val(), (std.math.log10(@max(mib, 0.1)) + 1) / 3);
    }
};

pub fn parse(gpa: std.mem.Allocator, raw: []const u8) Roles {
    var out: Roles = .{};
    const doc = std.json.parseFromSlice(std.json.Value, gpa, raw, .{}) catch return out;
    defer doc.deinit();
    if (doc.value != .object) return out;
    const roles = doc.value.object.get("roles") orelse return out;
    if (roles != .object) return out;
    inline for (@typeInfo(Roles).@"struct".field_names) |name| {
        if (roles.object.get(name)) |v| {
            if (v == .string) if (Rgb.parseHex(v.string)) |c| {
                @field(out, name) = c;
            };
        }
    }
    return out;
}

pub fn load(gpa: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map) Roles {
    var buf: [Io.Dir.max_path_bytes]u8 = undefined;
    const tail = "arkhe/ichor/ThemeTokens.json";
    const xdg = env.get("XDG_CONFIG_HOME") orelse "";
    const path = if (xdg.len > 0)
        std.fmt.bufPrint(&buf, "{s}/{s}", .{ xdg, tail }) catch return .{}
    else
        std.fmt.bufPrint(&buf, "{s}/.config/{s}", .{ env.get("HOME") orelse return .{}, tail }) catch return .{};
    const raw = Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(256 * 1024)) catch return .{};
    defer gpa.free(raw);
    return parse(gpa, raw);
}

const testing = std.testing;

test "tokens override only valid roles" {
    const a = testing.allocator;
    const std_accent: Rgb = .hex("#00E5FF");
    for ([_][]const u8{ "", "{broken", "[]", "{\"roles\":[]}", "{\"roles\":{\"accent\":5}}", "{\"roles\":{\"accent\":\"#12345\"}}" }) |raw|
        try testing.expectEqual(std_accent, parse(a, raw).accent);
    const c = parse(a, "{\"roles\":{\"accent\":\"#112233\",\"unknown\":\"x\"}}");
    try testing.expectEqual(Rgb{ .r = 0x11, .g = 0x22, .b = 0x33 }, c.accent);
    try testing.expectEqual(@as(Roles, .{}).signal, c.signal);
}
