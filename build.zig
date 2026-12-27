// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

const std = @import("std");
const builtin = @import("builtin");
const atlas = @import("src/atlas.zig");

comptime {
    const v = builtin.zig_version;
    if (v.major != 0 or v.minor != 17) {
        @compileError("yayx requires Zig 0.17.x (found: " ++ builtin.zig_version_string ++ ")");
    }
}

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});

    // Always build in safe mode so runtime safety checks stay active.
    const optimize = b.option(
        std.lang.Optimize,
        "optimize",
        "Build mode (default: safe)",
    ) orelse .safe;

    const core = b.addModule("yayx", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    core.link_libc = true;

    // The pictures in art/ are packed here and embedded by src/sprites.zig.
    const pack = b.addExecutable(.{
        .name = "pack",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/pack.zig"),
            .target = b.graph.host,
            .optimize = .debug,
            .imports = &.{.{ .name = "atlas", .module = b.createModule(.{ .root_source_file = b.path("src/atlas.zig") }) }},
        }),
    });
    for (std.enums.values(atlas.Pack)) |p| {
        const run = b.addRunArtifact(pack);
        run.addArg(@tagName(p));
        run.addFileArg(b.path(b.fmt("art/{s}", .{p.file()})));
        core.addAnonymousImport(@tagName(p), .{ .root_source_file = run.addOutputFileArg(b.fmt("{t}.z", .{p})) });
    }

    const exe = b.addExecutable(.{
        .name = "yayx",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "yayx", .module = core },
            },
        }),
    });
    exe.root_module.link_libc = true;
    exe.pie = true;
    b.installArtifact(exe);

    const tools = b.step("tools", "Build the test tools (fault injection)");
    for ([_][]const u8{"ptytest"}) |name| {
        const tool = b.addExecutable(.{
            .name = name,
            .root_module = b.createModule(.{
                .root_source_file = b.path(b.fmt("tools/{s}.zig", .{name})),
                .target = target,
                .optimize = optimize,
                .imports = &.{.{ .name = "yayx", .module = core }},
            }),
        });
        tool.root_module.link_libc = true;
        tools.dependOn(&b.addInstallArtifact(tool, .{}).step);
    }

    const golden = b.addExecutable(.{
        .name = "golden",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/golden.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "yayx", .module = core }},
        }),
    });
    golden.root_module.link_libc = true;
    const run_golden = b.addRunArtifact(golden);
    run_golden.addDirectoryArg(b.path("."));
    run_golden.addPassthruArgs();
    run_golden.has_side_effects = true;
    b.step("golden", "Compare everything yayx draws with tests/golden").dependOn(&run_golden.step);

    const run_step = b.step("run", "Run yayx");
    const run_cmd = b.addRunArtifact(exe);
    run_step.dependOn(&run_cmd.step);
    run_cmd.step.dependOn(b.getInstallStep());
    run_cmd.addPassthruArgs();

    const core_tests = b.addTest(.{ .root_module = core });
    const run_core_tests = b.addRunArtifact(core_tests);
    const test_step = b.step("test", "Run unit tests");
    test_step.dependOn(&run_core_tests.step);
}
