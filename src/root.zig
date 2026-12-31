// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! Core modules of yayx. Everything here is self-contained and tested
//! independently of a live terminal or `yay` binary.

pub const lang = @import("lang.zig");
pub const config = @import("config.zig");
pub const cli = @import("cli.zig");
pub const pty = @import("pty.zig");
pub const setup = @import("setup.zig");
pub const pages = @import("pages.zig");
pub const facts = @import("facts.zig");
pub const text = @import("text.zig");
pub const ichor = @import("ichor.zig");
pub const lines = @import("lines.zig");
pub const kitty = @import("kitty.zig");
pub const sysinfo = @import("sysinfo.zig");
pub const theme = @import("theme.zig");
pub const atlas = @import("atlas.zig");
pub const sprites = @import("sprites.zig");
pub const bars = @import("bars.zig");
pub const classic = @import("classic.zig");
pub const matrix = @import("matrix.zig");
pub const light = @import("light.zig");
pub const film = @import("film.zig");
pub const exposure = @import("exposure.zig");
pub const night = @import("night.zig");
pub const reel = @import("reel.zig");
pub const serif = @import("serif.zig");
pub const arena = @import("arena.zig");
pub const boss = @import("boss.zig");
pub const range = @import("range.zig");
pub const rails = @import("rails.zig");
pub const haze = @import("haze.zig");
pub const thermo = @import("thermo.zig");
pub const rom = @import("rom.zig");
pub const floppy = @import("floppy.zig");
pub const crt = @import("crt.zig");

pub const rabbit = @import("rabbit.zig");
pub const tube = @import("tube.zig");
pub const draw = @import("draw.zig");
pub const stages = @import("stages.zig");
pub const look = @import("look.zig");
pub const case = @import("case.zig");
pub const report = @import("report.zig");
pub const stream = @import("stream.zig");
pub const demo = @import("demo.zig");
pub const runner = @import("runner.zig");
pub const scene = @import("scene.zig");

test {
    _ = lang;
    _ = config;
    _ = cli;
    _ = text;
    _ = ichor;
    _ = lines;
    _ = kitty;
    _ = sysinfo;
    _ = theme;
    _ = sprites;
    _ = bars;
    _ = rabbit;
    _ = classic;
    _ = matrix;
    _ = light;
    _ = film;
    _ = exposure;
    _ = night;
    _ = reel;
    _ = serif;
    _ = arena;
    _ = boss;
    _ = range;
    _ = rails;
    _ = haze;
    _ = thermo;
    _ = rom;
    _ = floppy;
    _ = crt;

    _ = tube;
    _ = draw;
    _ = stages;
    _ = look;
    _ = case;
    _ = report;
    _ = stream;
    _ = demo;
    _ = runner;
    _ = scene;
    _ = pty;
    _ = setup;
}
