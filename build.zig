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

    const web = b.createModule(.{
        .root_source_file = b.path("web/server.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "mecari", .module = lib }},
    });
    const server = b.addExecutable(.{ .name = "mecari-web", .root_module = web });
    b.installArtifact(server);
    const serve = b.addRunArtifact(server);
    serve.addPassthruArgs();
    b.step("web", "Serve the local web UI and JSON API").dependOn(&serve.step);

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
    const checks = b.step("integration", "Test the public API and HTTP server with released models");
    checks.dependOn(&b.addRunArtifact(integration).step);
    checks.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = web })).step);
}
