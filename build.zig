const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const lib = b.addModule("smithers_cargo", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const toml = b.dependency("smol_toml", .{ .target = target, .optimize = optimize });
    lib.addImport("smol_toml", toml.module("smol_toml"));
    const tests = b.addTest(.{ .root_module = lib });
    b.step("test", "Check Cargo manifests and plans").dependOn(&b.addRunArtifact(tests).step);

    const example = b.addExecutable(.{
        .name = "cargo-plan",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/inspect.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "smithers_cargo", .module = lib }},
        }),
    });
    b.step("run", "Print an example plan without running Cargo").dependOn(&b.addRunArtifact(example).step);
}
