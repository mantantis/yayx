// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! `boss-hp`, `matrix` and `nachleuchten` make one film of a whole run: something
//! before it, the downloads, installation and hooks in the same picture, and a
//! finale. `railgun` draws in the same place, but tells no story, and `thermoptik` is
//! one picture that melts and sets again. `crt84` is a computer that writes a diskette
//! and starts from it. This is what the rest of the program needs to know about any of them.

const Theme = @import("config.zig").Theme;
const draw = @import("draw.zig");
const text = @import("text.zig");
const stages = @import("stages.zig");
const matrix = @import("matrix.zig");
const night = @import("night.zig");
const boss = @import("boss.zig");
const rails = @import("rails.zig");
const thermo = @import("thermo.zig");
const crt = @import("crt.zig");
const Ctx = draw.Ctx;
const List = draw.List;
const Error = text.Error;

pub const fps = 24;

/// What each of them does on top. In the configuration the keys are "theme_effect".
pub const Fx = struct {
    matrix: matrix.Fx = .{},
    nachleuchten: night.Fx = .{},
    boss_hp: boss.Fx = .{},
    railgun: rails.Fx = .{},
    thermoptik: thermo.Fx = .{},
    crt84: crt.Fx = .{},
};

pub fn plays(t: Theme) bool {
    return which(t) != null;
}

const Reel = enum { matrix, night, boss, rails, thermo, crt };

fn which(t: Theme) ?Reel {
    return switch (t) {
        .matrix => .matrix,
        .nachleuchten => .night,
        .boss_hp => .boss,
        .railgun => .rails,
        .thermoptik => .thermo,
        .crt84 => .crt,
        else => null,
    };
}

// -- before a run -----------------------------------------------------------------

/// How long the opening takes, 0 without one.
pub fn opens(x: Ctx) f64 {
    const fx = x.k.fx;
    return switch (which(x.k.theme) orelse return 0) {
        .matrix => if (fx.matrix.burst and matrix.burstFits(x)) matrix.burst_seconds else 0,
        .night => if (fx.nachleuchten.paint and night.paintFits(x)) night.paint_seconds else 0,
        .boss => if (fx.boss_hp.gate and boss.gateFits(x)) @import("arena.zig").gate_seconds else 0,
        .rails => 0,
        .crt => if (fx.crt84.memory and crt.memoryFits(x)) crt.memory_seconds else 0,
        .thermo => if (fx.thermoptik.cold and thermo.coldFits(x)) thermo.cold_seconds else 0,
    };
}

pub fn opening(x: Ctx, t: f64) Error!List {
    return switch (which(x.k.theme) orelse return .empty) {
        .matrix => matrix.burst(x, t),
        .night => night.opening(x, t),
        .boss => boss.opening(x, t),
        .rails => .empty,
        .crt => crt.opening(x, t),
        .thermo => thermo.opening(x, t),
    };
}

// -- the run ------------------------------------------------------------------------

/// Rows of the picture that fit the window, null when there is no room for one.
pub fn rows(x: Ctx) ?usize {
    return switch (which(x.k.theme) orelse return null) {
        .matrix => matrix.pictureRows(x),
        .night, .boss, .rails, .thermo, .crt => @import("reel.zig").pictureRows(x),
    };
}

pub fn transfers(s: *stages.Download, x: Ctx, run: *stages.Run, now: f64, final: bool) Error!List {
    return switch (which(x.k.theme) orelse return .empty) {
        .matrix => matrix.transfers(s, x, now, final),
        .night => night.transfers(s, x, run, now, final),
        .boss => boss.transfers(s, x, run, now, final),
        .rails => rails.transfers(s, x, run, now, final),
        .thermo => thermo.transfers(s, x, run, now, final),
        .crt => crt.transfers(s, x, run, now, final),
    };
}

/// `bow`: seconds since everything was done. Null while something still works.
pub fn forge(s: *stages.Forge, x: Ctx, run: *stages.Run, now: f64, bow: ?f64) Error!List {
    return switch (which(x.k.theme) orelse return .empty) {
        .matrix => matrix.forge(s, x, run, now, bow),
        .night => night.forge(s, x, run, now, bow),
        .boss => boss.forge(s, x, run, now, bow),
        .rails => rails.forge(s, x, run, now, bow),
        .thermo => thermo.forge(s, x, run, now, bow),
        .crt => crt.forge(s, x, run, now, bow),
    };
}

// -- after it -------------------------------------------------------------------------

/// How long the finale takes, 0 without one.
pub fn finale(x: Ctx, s: *const stages.Forge, run: *const stages.Run) f64 {
    const fx = x.k.fx;
    return switch (which(x.k.theme) orelse return 0) {
        .matrix => matrix.finale(fx.matrix),
        .night => if (fx.nachleuchten.slide) night.slide_seconds else 0,
        .boss => if (fx.boss_hp.felled) boss.felled_seconds else 0,
        .rails => rails.finale(x, s, run),
        .thermo => if (fx.thermoptik.snap) thermo.snap_seconds else 0,
        .crt => if (fx.crt84.reboot) crt.reboot_seconds else 0,
    };
}

/// One line instead of the last picture, null for whoever has no finale to save.
pub fn brief(s: *stages.Forge, x: Ctx, now: f64) Error!?[]const u8 {
    return try @import("reel.zig").brief(s, x, switch (which(x.k.theme) orelse return null) {
        .matrix => matrix.look,
        .night => night.look,
        .boss => boss.look,
        .rails => rails.look,
        .thermo => thermo.look,
        .crt => crt.look,
    }, now);
}

/// Until then a finale does not let itself be cut short.
pub fn landing(x: Ctx) f64 {
    return if (x.k.theme == .matrix) matrix.landing(x.k.fx.matrix) else 0;
}

/// The end of a run that failed, null for whoever takes it quietly.
pub fn grave(x: Ctx, why: []const u8) Error!?List {
    return if (x.k.theme == .boss_hp and x.k.fx.boss_hp.death) boss.died(x, why) else null;
}
