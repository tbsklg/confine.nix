const std = @import("std");
const macos = @import("macos.zig");

const Caller = @This();

home: [:0]const u8,
cwd: [:0]const u8,
tmpdir: [:0]const u8,

pub fn init(arena: std.mem.Allocator, io: std.Io, envMap: *std.process.Environ.Map) !Caller {
    const cwd = try std.process.currentPathAlloc(io, arena);
    const home = envMap.get("HOME") orelse return error.NoHome;
    const tmpdir = envMap.get("TMPDIR") orelse try macos.userTempDir(arena);

    return .{
        .home = try macos.realPath(arena, home),
        .cwd = try arena.dupeSentinel(u8, cwd, 0),
        .tmpdir = try macos.realPath(arena, tmpdir),
    };
}
