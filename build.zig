const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const sdk = b.option([]const u8, "sdk", "macOS SDK root, for os/log.h and CoreFoundation (default: $SDKROOT)") orelse sdkFromEnv(b);

    const template = b.createModule(.{ .root_source_file = b.path("templates/template.zig") });

    const exe = b.addExecutable(.{
        .name = "confine",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    addOsLog(b, sdk, exe.root_module);
    exe.root_module.addImport("template", template);
    b.installArtifact(exe);

    const client_exe = b.addExecutable(.{
        .name = "confine-client",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/client.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    b.installArtifact(client_exe);

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    run_cmd.addPassthruArgs();
    b.step("run", "Run the app").dependOn(&run_cmd.step);

    const tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/tests.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    tests.root_module.addImport("template", template);
    linkCoreFoundation(b, sdk, tests.root_module);
    b.step("test", "Run tests").dependOn(&b.addRunArtifact(tests).step);

    const exe_check = b.addExecutable(.{
        .name = "confine",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    addOsLog(b, sdk, exe_check.root_module);
    exe_check.root_module.addImport("template", template);
    b.step("check", "Check if confine compiles").dependOn(&exe_check.step);
}

fn sdkFromEnv(b: *std.Build) ?[]const u8 {
    b.graph.poisonCache();
    return b.graph.environ_map.get("SDKROOT");
}

fn addOsLog(b: *std.Build, sdk: ?[]const u8, module: *std.Build.Module) void {
    if (sdk) |root| module.addSystemIncludePath(.{ .cwd_relative = b.pathJoin(&.{ root, "usr/include" }) });
    module.addCSourceFile(.{ .file = b.path("src/os_log.c") });
    linkCoreFoundation(b, sdk, module);
}

fn linkCoreFoundation(b: *std.Build, sdk: ?[]const u8, module: *std.Build.Module) void {
    if (sdk) |root| module.addSystemFrameworkPath(.{ .cwd_relative = b.pathJoin(&.{ root, "System/Library/Frameworks" }) });
    module.linkFramework("CoreFoundation", .{});
}
