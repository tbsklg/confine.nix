const std = @import("std");
const template = @import("template");

pub const default_name = "dev";

pub const EnvName = struct {
    text: []const u8,

    pub fn parse(text: []const u8) error{InvalidEnvName}!EnvName {
        if (text.len == 0 or text[0] == '-') return error.InvalidEnvName;
        for (text) |c| switch (c) {
            'a'...'z', '0'...'9', '-' => {},
            else => return error.InvalidEnvName,
        };
        return .{ .text = text };
    }

    pub fn parseOrFail(text: []const u8) EnvName {
        return parse(text) catch fail("'{s}' is not an env name: use a-z, 0-9 and -", .{text});
    }
};

pub fn run(arena: std.mem.Allocator, io: std.Io, environ: *std.process.Environ.Map, env_name: EnvName) !void {
    const name = env_name.text;
    const home = environ.get("HOME") orelse return error.NoHome;
    const envs = try std.fs.path.join(arena, &.{ home, ".confine", "envs" });
    const path = try std.fs.path.join(arena, &.{ envs, name });
    const shown = try std.fmt.allocPrint(arena, "~/.confine/envs/{s}", .{name});

    try std.Io.Dir.cwd().createDirPath(io, envs);
    std.Io.Dir.createDirAbsolute(io, path, .default_dir) catch |err| switch (err) {
        error.PathAlreadyExists => fail("{s} exists; edit its confine.toml, or remove it to start over", .{shown}),
        else => return err,
    };
    var dir = try std.Io.Dir.openDirAbsolute(io, path, .{});
    defer dir.close(io);

    write(arena, io, dir, name) catch |err| return undo(io, path, err);
    nix(io, dir, &.{ "nix", "build", ".#schema", "-o", "confine.schema.json" }) catch |err| return undo(io, path, err);
    nix(io, dir, &.{ "nix", "profile", profileAdd(io), "." }) catch |err| return undo(io, path, err);

    std.debug.print(
        \\confine: installed confine-{s}
        \\
        \\  cd your-project && confine-{s}
        \\
        \\opens a shell in the sandbox. Add what your program needs to packages in
        \\{s}/confine.toml, then run `confine apply {s}`.
        \\
    , .{ name, name, shown, name });
}

fn write(arena: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, name: []const u8) !void {
    try dir.writeFile(io, .{ .sub_path = "flake.nix", .data = template.flake });
    try dir.writeFile(io, .{ .sub_path = "confine.toml", .data = try configFor(arena, name) });
}

pub fn nix(io: std.Io, dir: std.Io.Dir, argv: []const []const u8) !void {
    var child = std.process.spawn(io, .{ .argv = argv, .cwd = .{ .dir = dir }, .stdin = .ignore }) catch |err| switch (err) {
        error.FileNotFound => return error.NixNotFound,
        else => return err,
    };
    const term = try child.wait(io);
    if (term != .exited or term.exited != 0) return error.NixFailed;
}

pub fn profileAdd(io: std.Io) []const u8 {
    var child = std.process.spawn(io, .{ .argv = &.{ "nix", "profile", "add", "--help" }, .stdin = .ignore, .stdout = .ignore, .stderr = .ignore }) catch return "install";
    const term = child.wait(io) catch return "install";
    return if (term == .exited and term.exited == 0) "add" else "install";
}

fn undo(io: std.Io, path: []const u8, err: anyerror) !void {
    std.Io.Dir.cwd().deleteTree(io, path) catch {};
    switch (err) {
        error.NixNotFound => fail("nix not found; confine needs Nix with flakes: https://nixos.org/download", .{}),
        error.NixFailed => fail("nix failed; nothing was installed", .{}),
        else => return err,
    }
}

pub fn fail(comptime format: []const u8, args: anytype) noreturn {
    std.debug.print("confine: " ++ format ++ "\n", args);
    std.process.exit(1);
}

fn configFor(arena: std.mem.Allocator, name: []const u8) ![]const u8 {
    const line = "name = \"" ++ default_name ++ "\"";
    return std.mem.replaceOwned(u8, arena, template.config, line, try std.fmt.allocPrint(arena, "name = \"{s}\"", .{name}));
}

test "accepts lowercase names with digits and dashes" {
    try std.testing.expectEqualStrings("dev", (try EnvName.parse("dev")).text);
    try std.testing.expectEqualStrings("work-2", (try EnvName.parse("work-2")).text);
}

test "rejects names that are not a plain launcher suffix" {
    try std.testing.expectError(error.InvalidEnvName, EnvName.parse(""));
    try std.testing.expectError(error.InvalidEnvName, EnvName.parse("-dev"));
    try std.testing.expectError(error.InvalidEnvName, EnvName.parse("../dev"));
    try std.testing.expectError(error.InvalidEnvName, EnvName.parse("Dev"));
}

test "sets the env name in the template config" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    const config = try configFor(arena_state.allocator(), "work");

    try std.testing.expect(std.mem.indexOf(u8, config, "name = \"work\"\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, config, "name = \"dev\"") == null);
}

test "writes the template into the env directory" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try write(arena_state.allocator(), std.testing.io, tmp.dir, "work");

    const flake = try tmp.dir.readFileAlloc(std.testing.io, "flake.nix", arena_state.allocator(), .unlimited);
    try std.testing.expectEqualStrings(template.flake, flake);
    const config = try tmp.dir.readFileAlloc(std.testing.io, "confine.toml", arena_state.allocator(), .unlimited);
    try std.testing.expect(std.mem.indexOf(u8, config, "name = \"work\"") != null);
}
