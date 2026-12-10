const std = @import("std");
const sbpl = @import("sbpl.zig");
const store = @import("../env/store.zig");

const FileSystem = @import("../env/manifest.zig").FileSystem;
const Caller = @import("../caller.zig");
const Rule = sbpl.Rule;

pub fn buildProfile(arena: std.mem.Allocator, preset: sbpl.Profile, caller: Caller, fs: FileSystem, store_paths: []const store.StorePath) !sbpl.Profile {
    const fs_rules = try buildFilesystemRules(arena, caller, fs);
    const rules = try std.mem.concat(arena, sbpl.Rule, &.{ &base_allow, preset.rules, try storeRules(arena, store_paths), fs_rules, &base_deny });
    return .{ .rules = rules };
}

const Target = struct { operation: sbpl.Operation, filter: ?sbpl.Filter = null };
const Base = struct { allow: []const Target, deny: []const Target };
const base: Base = @import("base.zon");
const base_allow = rulesFrom(.allow, base.allow);
const base_deny = rulesFrom(.deny, base.deny);

fn rulesFrom(comptime action: sbpl.Action, comptime targets: []const Target) [targets.len]Rule {
    var rules: [targets.len]Rule = undefined;
    for (targets, &rules) |target, *rule| rule.* = .{ .action = action, .operation = target.operation, .filter = target.filter };
    return rules;
}

fn storeRules(arena: std.mem.Allocator, store_paths: []const store.StorePath) ![]Rule {
    const rules = try arena.alloc(Rule, store_paths.len * 2);
    for (store_paths, 0..) |p, i| {
        const filter: sbpl.Filter = .{ .subpath = .{ .literal = p.path } };
        rules[2 * i] = Rule.allow(.process_exec, filter);
        rules[2 * i + 1] = Rule.allow(.file_read_all, filter);
    }
    return rules;
}

fn resolvePath(arena: std.mem.Allocator, home: []const u8, cwd: []const u8, path: []const u8) ![]u8 {
    if (std.mem.startsWith(u8, path, "~/")) {
        return std.fs.path.join(arena, &.{ home, path[2..] });
    }
    if (std.fs.path.isAbsolute(path)) return arena.dupe(u8, path);
    return std.fs.path.join(arena, &.{ cwd, path });
}

fn buildFilesystemRules(arena: std.mem.Allocator, caller: Caller, fs: FileSystem) ![]Rule {
    const Entry = struct { action: sbpl.Action, op: sbpl.Operation, paths: []const []const u8 };
    const entries = [_]Entry{
        .{ .action = .allow, .op = .file_read_all, .paths = fs.allowRead },
        .{ .action = .deny, .op = .file_read_all, .paths = fs.denyRead },
        .{ .action = .allow, .op = .file_write_all, .paths = fs.allowWrite },
        .{ .action = .deny, .op = .file_write_all, .paths = fs.denyWrite },
    };

    var rules: std.ArrayList(Rule) = .empty;
    for (entries) |e| for (e.paths) |p| {
        const abs = try resolvePath(arena, caller.home, caller.cwd, p);
        try rules.append(arena, .{ .action = e.action, .operation = e.op, .filter = .{ .subpath = .{ .literal = abs } } });
    };
    return rules.toOwnedSlice(arena);
}

test "build filesystem rules from config" {
    const allocator = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(allocator);
    defer arena_state.deinit();

    var aw = std.Io.Writer.Allocating.init(allocator);
    defer aw.deinit();

    const allowRead = [_][]const u8{ "/abs/allow", "rel/allow", "~/tilde/allow" };
    const denyRead = [_][]const u8{"/abs/deny"};
    const allowWrite = [_][]const u8{"/abs/write"};
    const empty = [_][]const u8{};

    const cfg = FileSystem{
        .allowRead = &allowRead,
        .denyRead = &denyRead,
        .allowWrite = &allowWrite,
        .denyWrite = &empty,
    };

    const rules = try buildFilesystemRules(arena_state.allocator(), .{ .home = "/Users/test", .cwd = "/Users/test/cwd", .tmpdir = "/private/tmp" }, cfg);
    const profile = sbpl.Profile{ .rules = rules };
    try profile.write(&aw.writer);

    try std.testing.expect(std.mem.indexOf(u8, aw.written(), "(allow file-read* (subpath \"/abs/allow\"))") != null);
    try std.testing.expect(std.mem.indexOf(u8, aw.written(), "(allow file-read* (subpath \"/Users/test/cwd/rel/allow\"))") != null);
    try std.testing.expect(std.mem.indexOf(u8, aw.written(), "(allow file-read* (subpath \"/Users/test/tilde/allow\"))") != null);
    try std.testing.expect(std.mem.indexOf(u8, aw.written(), "(deny file-read* (subpath \"/abs/deny\"))") != null);
    try std.testing.expect(std.mem.indexOf(u8, aw.written(), "(allow file-write* (subpath \"/abs/write\"))") != null);
}

test "store paths may be executed and read, nothing else in the store" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const store_paths = [_]store.StorePath{
        try store.parse("/nix/store/lw5h7x6kxqdx6m8wnsqjjzj6fd1i9x2j-ripgrep-15.2.0"),
        try store.parse("/nix/store/7f0sryhgq9arkgzmv2pfzyxn40p7j69f-pcre2-10.48"),
    };

    const profile = try buildProfile(arena, .{ .rules = &.{} }, .{ .home = "/Users/acme", .cwd = "/Users/acme/widgets", .tmpdir = "/private/tmp" }, .{}, &store_paths);

    var aw = std.Io.Writer.Allocating.init(arena);
    try profile.write(&aw.writer);
    const written = aw.written();

    try std.testing.expect(std.mem.indexOf(u8, written, "(allow process-exec (subpath \"/nix/store/lw5h7x6kxqdx6m8wnsqjjzj6fd1i9x2j-ripgrep-15.2.0\"))") != null);
    try std.testing.expect(std.mem.indexOf(u8, written, "(allow file-read* (subpath \"/nix/store/lw5h7x6kxqdx6m8wnsqjjzj6fd1i9x2j-ripgrep-15.2.0\"))") != null);
    try std.testing.expect(std.mem.indexOf(u8, written, "(allow process-exec (subpath \"/nix/store/7f0sryhgq9arkgzmv2pfzyxn40p7j69f-pcre2-10.48\"))") != null);
    try std.testing.expect(std.mem.indexOf(u8, written, "(subpath \"/nix/store\")") == null);
}

test "flake.nix and flake.lock in the project stay read-only even when the user allows writing CWD" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const allowWrite = [_][]const u8{"."};
    const profile = try buildProfile(arena, .{ .rules = &.{} }, .{ .home = "/Users/acme", .cwd = "/Users/acme/widgets", .tmpdir = "/private/tmp" }, .{ .allowWrite = &allowWrite }, &.{});

    var aw = std.Io.Writer.Allocating.init(arena);
    try profile.write(&aw.writer);
    const written = aw.written();

    const allow = std.mem.indexOf(u8, written, "(allow file-write* (subpath \"/Users/acme/widgets/.\"))").?;
    const deny_flake = std.mem.indexOf(u8, written, "(deny file-write* (literal (string-append (param \"CWD\") \"/flake.nix\")))").?;
    try std.testing.expect(allow < deny_flake);
    const deny_lock = std.mem.indexOf(u8, written, "(deny file-write-create (literal (string-append (param \"CWD\") \"/flake.lock\")))").?;
    try std.testing.expect(allow < deny_lock);
}

test "confine's secrets and the keychain stay closed even when the user allows reading HOME" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const allowRead = [_][]const u8{"~/"};
    const profile = try buildProfile(arena, .{ .rules = &.{} }, .{ .home = "/Users/acme", .cwd = "/Users/acme/widgets", .tmpdir = "/private/tmp" }, .{ .allowRead = &allowRead }, &.{});

    var aw = std.Io.Writer.Allocating.init(arena);
    try profile.write(&aw.writer);
    const written = aw.written();

    const allow = std.mem.indexOf(u8, written, "(allow file-read* (subpath \"/Users/acme\"))").?;
    const deny_confine = std.mem.indexOf(u8, written, "(deny file-read-data (subpath (string-append (param \"HOME\") \"/.confine\")))").?;
    const deny_keychains = std.mem.indexOf(u8, written, "(deny file-read-data (subpath (string-append (param \"HOME\") \"/Library/Keychains\")))").?;
    try std.testing.expect(allow < deny_confine);
    try std.testing.expect(allow < deny_keychains);
    try std.testing.expect(std.mem.indexOf(u8, written, "(deny file-write* (subpath (string-append (param \"HOME\") \"/.confine\")))") != null);
}

test "a preset can't open the keychain services" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const preset = [_]Rule{Rule.allow(.mach_lookup, .{ .global_name = "com.apple.SecurityServer" })};
    const profile = try buildProfile(arena, .{ .rules = &preset }, .{ .home = "/Users/acme", .cwd = "/Users/acme/widgets", .tmpdir = "/private/tmp" }, .{}, &.{});

    var aw = std.Io.Writer.Allocating.init(arena);
    try profile.write(&aw.writer);
    const written = aw.written();

    const allow = std.mem.indexOf(u8, written, "(allow mach-lookup (global-name \"com.apple.SecurityServer\"))").?;
    const deny = std.mem.indexOf(u8, written, "(deny mach-lookup (global-name \"com.apple.SecurityServer\"))").?;
    try std.testing.expect(allow < deny);
    try std.testing.expect(std.mem.indexOf(u8, written, "(deny mach-lookup (global-name \"com.apple.securityd.xpc\"))") != null);
}

test "the broker socket is reachable without a preset rule" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const profile = try buildProfile(arena, .{}, .{ .home = "/Users/acme", .cwd = "/Users/acme/widgets", .tmpdir = "/private/tmp" }, .{}, &.{});

    var aw = std.Io.Writer.Allocating.init(arena);
    try profile.write(&aw.writer);

    try std.testing.expect(std.mem.indexOf(u8, aw.written(), "(allow network-outbound (remote unix-socket (path-literal (param \"BROKER_SOCK\"))))") != null);
}

test "base denies every write operation on each path it keeps read-only" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var denied: std.StringHashMapUnmanaged(void) = .empty;
    for (base.deny) |target| try denied.put(arena, try std.fmt.allocPrint(arena, "{t} {f}", .{ target.operation, std.fmt.alt(target.filter.?, .write) }), {});

    for (base.deny) |target| {
        if (!std.mem.startsWith(u8, @tagName(target.operation), "file_write")) continue;
        for (std.meta.tags(sbpl.Operation)) |operation| {
            if (!std.mem.startsWith(u8, @tagName(operation), "file_write")) continue;
            const key = try std.fmt.allocPrint(arena, "{t} {f}", .{ operation, std.fmt.alt(target.filter.?, .write) });
            if (!denied.contains(key)) {
                std.debug.print("missing deny: {s}\n", .{key});
                return error.TestUnexpectedResult;
            }
        }
    }
}
