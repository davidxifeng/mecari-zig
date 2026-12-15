const std = @import("std");
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const lib = b.addModule("mecari", .{ .root_source_file = b.path("src/root.zig"), .target = target, .optimize = optimize });
    lib.link_libc = true;
    lib.linkSystemLibrary("unibreak", .{});
    const exe = b.addExecutable(.{ .name = "mecari", .root_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "mecari", .module = lib }},
    }) });
    b.installArtifact(exe);
    const run = b.addRunArtifact(exe);
    run.addPassthruArgs();
    b.step("run", "Analyze Japanese text").dependOn(&run.step);
    b.step("test", "Run unit tests").dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = lib })).step);
    const integration = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("test/integration.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "mecari", .module = lib }},
    }) });
    b.step("integration", "Test the public API with released models").dependOn(&b.addRunArtifact(integration).step);
}
