// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! UI language: English or German.
//!
//! Every user-facing text in yayx is a `.{ .en = ..., .de = ... }` pair so a
//! missing translation fails to compile. The active language follows the user's
//! config (`language = auto | en | de`), falling back to the system locale
//! (`LC_ALL`, `LC_MESSAGES`, `LANG`).

const std = @import("std");

pub const Lang = enum { en, de };

pub const Setting = enum {
    auto,
    en,
    de,

    pub fn resolve(self: Setting, sys: Lang) Lang {
        return switch (self) {
            .auto => sys,
            .en => .en,
            .de => .de,
        };
    }

    pub fn next(self: Setting) Setting {
        return switch (self) {
            .auto => .en,
            .en => .de,
            .de => .auto,
        };
    }

    pub fn prev(self: Setting) Setting {
        return switch (self) {
            .auto => .de,
            .en => .auto,
            .de => .en,
        };
    }

    pub fn keyName(self: Setting) []const u8 {
        return switch (self) {
            .auto => "auto",
            .en => "en",
            .de => "de",
        };
    }

    pub fn parse(raw: []const u8) ?Setting {
        if (std.ascii.eqlIgnoreCase(raw, "auto")) return .auto;
        if (std.ascii.eqlIgnoreCase(raw, "en") or std.ascii.eqlIgnoreCase(raw, "english")) return .en;
        if (std.ascii.eqlIgnoreCase(raw, "de") or std.ascii.eqlIgnoreCase(raw, "deutsch") or std.ascii.eqlIgnoreCase(raw, "german")) return .de;
        return null;
    }

    pub fn label(self: Setting, l: Lang) []const u8 {
        return switch (self) {
            .auto => Text.in(.{ .en = "Auto (system)", .de = "Automatisch (System)" }, l),
            .en => "English",
            .de => "Deutsch",
        };
    }
};

/// A string present in both English and German.
pub const Text = struct {
    en: []const u8,
    de: []const u8,

    pub fn in(self: Text, l: Lang) []const u8 {
        return switch (l) {
            .en => self.en,
            .de => self.de,
        };
    }
};

/// Determines the system language from locale environment variables.
pub fn fromLocale(lc_all: ?[]const u8, lc_messages: ?[]const u8, lang: ?[]const u8) Lang {
    for ([_]?[]const u8{ lc_all, lc_messages, lang }) |v| {
        const s = v orelse continue;
        if (s.len == 0) continue;
        return if (std.ascii.startsWithIgnoreCase(s, "de")) .de else .en;
    }
    return .en;
}

const testing = std.testing;

test "locale detection follows LC_ALL > LC_MESSAGES > LANG" {
    try testing.expectEqual(Lang.de, fromLocale(null, null, "de_DE.UTF-8"));
    try testing.expectEqual(Lang.en, fromLocale(null, null, "en_US.UTF-8"));
    try testing.expectEqual(Lang.en, fromLocale("C", null, "de_DE.UTF-8"));
    try testing.expectEqual(Lang.de, fromLocale("", "de_AT.UTF-8", "en_GB.UTF-8"));
    try testing.expectEqual(Lang.en, fromLocale(null, null, null));
}

test "language setting cycles and resolves" {
    try testing.expectEqual(Lang.de, Setting.auto.resolve(.de));
    try testing.expectEqual(Lang.en, Setting.en.resolve(.de));
    try testing.expectEqual(Lang.de, Setting.de.resolve(.en));
    try testing.expectEqual(Setting.en, Setting.auto.next());
    try testing.expectEqual(Setting.de, Setting.en.next());
    try testing.expectEqual(Setting.auto, Setting.de.next());
    try testing.expectEqual(Setting.de, Setting.auto.prev());
    try testing.expectEqual(Setting.de, Setting.parse("deutsch").?);
    try testing.expect(Setting.parse("fr") == null);
}
