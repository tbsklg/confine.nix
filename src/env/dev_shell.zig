//! The dev shell confine was started from: the Nix store directories on its
//! PATH, e.g. from `nix develop`, devenv or direnv, and their closure.
const std = @import("std");
const store = @import("store.zig");

const DevShell = @This();

/// The PATH entries in the store, in their order.
bin_dirs: []const []const u8,
/// Everything those entries need, as `nix-store --query --requisites` lists it.
closure: []const store.StorePath,

pub const empty: DevShell = .{ .bin_dirs = &.{}, .closure = &.{} };

/// A fixed path, not a lookup on PATH: PATH may name a directory in the
/// project, and nix-store runs outside the sandbox.
pub const nix_store = "/nix/var/nix/profiles/default/bin/nix-store";

pub fn load(arena: std.mem.Allocator, io: std.Io, path: ?[]const u8) !DevShell {
    const bin_dirs = try binDirs(arena, path orelse "");
    if (bin_dirs.len == 0) return empty;

    const roots = try owners(arena, bin_dirs);
    const argv = try std.mem.concat(arena, []const u8, &.{ &.{ nix_store, "--query", "--requisites" }, roots });
    const result = std.process.run(arena, io, .{ .argv = argv }) catch |err| switch (err) {
        error.FileNotFound => return error.NixStoreNotFound,
        else => return err,
    };
    if (result.term != .exited or result.term.exited != 0) {
        std.debug.print("{s}", .{result.stderr});
        return error.NixStoreFailed;
    }
    return .{ .bin_dirs = bin_dirs, .closure = try store.parseStorePaths(arena, result.stdout) };
}

/// The entries of PATH inside a store path, without duplicates. Other entries,
/// and symlinks into the store like a profile in the project, are left out.
pub fn binDirs(arena: std.mem.Allocator, path: []const u8) ![]const []const u8 {
    var dirs: std.ArrayList([]const u8) = .empty;
    var entries = std.mem.splitScalar(u8, path, ':');
    outer: while (entries.next()) |entry| {
        _ = store.owner(entry) catch continue;
        if (std.mem.indexOf(u8, entry, "/../") != null or std.mem.endsWith(u8, entry, "/..")) continue;
        for (dirs.items) |seen| if (std.mem.eql(u8, seen, entry)) continue :outer;
        try dirs.append(arena, entry);
    }
    return dirs.items;
}

fn owners(arena: std.mem.Allocator, bin_dirs: []const []const u8) ![]const []const u8 {
    var roots: std.ArrayList([]const u8) = .empty;
    outer: for (bin_dirs) |dir| {
        const root = (try store.owner(dir)).path;
        for (roots.items) |seen| if (std.mem.eql(u8, seen, root)) continue :outer;
        try roots.append(arena, root);
    }
    return roots.items;
}

test "keeps the store entries of PATH, in order and once" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    const dirs = try binDirs(arena_state.allocator(), "/Users/acme/widgets/bin:" ++
        "/nix/store/lw5h7x6kxqdx6m8wnsqjjzj6fd1i9x2j-devenv-profile/bin:" ++
        "/usr/bin:/opt/homebrew/bin::" ++
        "/nix/store/7f0sryhgq9arkgzmv2pfzyxn40p7j69f-zig-0.16.0/bin:" ++
        "/nix/store/lw5h7x6kxqdx6m8wnsqjjzj6fd1i9x2j-devenv-profile/bin");

    try std.testing.expectEqual(2, dirs.len);
    try std.testing.expectEqualStrings("/nix/store/lw5h7x6kxqdx6m8wnsqjjzj6fd1i9x2j-devenv-profile/bin", dirs[0]);
    try std.testing.expectEqualStrings("/nix/store/7f0sryhgq9arkgzmv2pfzyxn40p7j69f-zig-0.16.0/bin", dirs[1]);
}

test "leaves out a symlink into the store and a path that climbs out of it" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    const dirs = try binDirs(arena_state.allocator(), "/Users/acme/widgets/.devenv/profile/bin:" ++
        "/nix/store/lw5h7x6kxqdx6m8wnsqjjzj6fd1i9x2j-devenv-profile/../../../Users/acme/bin");

    try std.testing.expectEqual(0, dirs.len);
}

test "an empty PATH has no dev shell" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    try std.testing.expectEqual(0, (try binDirs(arena_state.allocator(), "")).len);
}

test "the roots are the store paths of the entries, once each" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    const roots = try owners(arena_state.allocator(), &.{
        "/nix/store/lw5h7x6kxqdx6m8wnsqjjzj6fd1i9x2j-devenv-profile/bin",
        "/nix/store/lw5h7x6kxqdx6m8wnsqjjzj6fd1i9x2j-devenv-profile/sbin",
    });

    try std.testing.expectEqual(1, roots.len);
    try std.testing.expectEqualStrings("/nix/store/lw5h7x6kxqdx6m8wnsqjjzj6fd1i9x2j-devenv-profile", roots[0]);
}
