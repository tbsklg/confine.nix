const std = @import("std");
const init = @import("init.zig");

pub fn run(arena: std.mem.Allocator, io: std.Io, environ: *std.process.Environ.Map, env_name: init.EnvName) !void {
    const name = env_name.text;
    const home = environ.get("HOME") orelse return error.NoHome;
    const path = try std.fs.path.join(arena, &.{ home, ".confine", "envs", name, "confine.toml" });

    const before = std.Io.Dir.cwd().readFileAlloc(io, path, arena, .unlimited) catch |err| switch (err) {
        error.FileNotFound => init.fail("no env ~/.confine/envs/{s}; create it with `confine init {s}`", .{ name, name }),
        else => return err,
    };

    var argv: std.ArrayList([]const u8) = .empty;
    var words = std.mem.tokenizeScalar(u8, editor(environ), ' ');
    while (words.next()) |word| try argv.append(arena, word);
    try argv.append(arena, path);

    var child = std.process.spawn(io, .{ .argv = argv.items }) catch |err| switch (err) {
        error.FileNotFound => init.fail("editor '{s}' not found; set $EDITOR", .{argv.items[0]}),
        else => return err,
    };
    const term = try child.wait(io);
    if (term != .exited or term.exited != 0) init.fail("the editor exited with an error; confine-{s} is unchanged", .{name});

    const after = try std.Io.Dir.cwd().readFileAlloc(io, path, arena, .unlimited);
    if (std.mem.eql(u8, before, after)) {
        std.debug.print("confine: ~/.confine/envs/{s}/confine.toml unchanged\n", .{name});
    } else {
        std.debug.print("confine: run `confine apply {s}` to install the change\n", .{name});
    }
}

fn editor(environ: *std.process.Environ.Map) []const u8 {
    for ([_][]const u8{ "VISUAL", "EDITOR" }) |variable| {
        if (environ.get(variable)) |value| if (std.mem.trim(u8, value, " ").len > 0) return value;
    }
    return "vi";
}
