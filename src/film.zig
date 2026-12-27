// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! `matrix` and `nachleuchten` make one film of a whole run: something before it,
//! the downloads, installation and hooks in the same picture, and a finale. This is
//! what the rest of the program needs to know about either of them.

const Theme = @import("config.zig").Theme;
const draw = @import("draw.zig");
const text = @import("text.zig");
const stages = @import("stages.zig");
const matrix = @import("matrix.zig");
const night = @import("night.zig");
const Ctx = draw.Ctx;
const List = draw.List;
const Error = text.Error;

pub const fps = 24;

/// What each of them does on top. In the configuration the keys are "theme_effect".
pub const Fx = struct {
    matrix: matrix.Fx = .{},
    nachleuchten: night.Fx = .{},
};

pub fn plays(t: Theme) bool {
    return t == .matrix or t == .nachleuchten;
}

fn isNight(x: Ctx) bool {
    return x.k.theme == .nachleuchten;
}

// -- before a run -----------------------------------------------------------------

/// How long the opening takes, 0 without one.
pub fn opens(x: Ctx) f64 {
    if (!plays(x.k.theme)) return 0;
    if (isNight(x)) return if (x.k.fx.nachleuchten.paint and night.paintFits(x)) night.paint_seconds else 0;
    return if (x.k.fx.matrix.burst and matrix.burstFits(x)) matrix.burst_seconds else 0;
}

pub fn opening(x: Ctx, t: f64) Error!List {
    return if (isNight(x)) night.opening(x, t) else matrix.burst(x, t);
}

// -- the run ------------------------------------------------------------------------

/// Rows of the picture that fit the window, null when there is no room for one.
pub fn rows(x: Ctx) ?usize {
    if (!plays(x.k.theme)) return null;
    return if (isNight(x)) night.pictureRows(x) else matrix.pictureRows(x);
}

pub fn transfers(s: *stages.Download, x: Ctx, run: *stages.Run, now: f64, final: bool) Error!List {
    return if (isNight(x)) night.transfers(s, x, run, now, final) else matrix.transfers(s, x, now, final);
}

/// `bow`: seconds since everything was done. Null while something still works.
pub fn forge(s: *stages.Forge, x: Ctx, run: *stages.Run, now: f64, bow: ?f64) Error!List {
    return if (isNight(x)) night.forge(s, x, run, now, bow) else matrix.forge(s, x, run, now, bow);
}

// -- after it -------------------------------------------------------------------------

/// How long the finale takes, 0 without one.
pub fn finale(x: Ctx) f64 {
    if (!plays(x.k.theme)) return 0;
    return if (!isNight(x)) matrix.finale(x.k.fx.matrix) else if (x.k.fx.nachleuchten.slide) night.slide_seconds else 0;
}

/// Until then a finale does not let itself be cut short.
pub fn landing(x: Ctx) f64 {
    return if (isNight(x)) 0 else matrix.landing(x.k.fx.matrix);
}
