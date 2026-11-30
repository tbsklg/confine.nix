const std = @import("std");
const sbpl = @import("../sandbox/sbpl.zig");
const registry = @import("../broker/registry.zig");
const gateway = @import("../gateway.zig");

pub const Preset = struct {
    name: []const u8,
    env: []const []const u8 = &.{},
    setEnv: std.json.ArrayHashMap([]const u8) = .{},
    gatewayEnv: []const gateway.Env = &.{},
    profile: sbpl.Profile,
};

pub const FileSystem = struct {
    allowRead: []const []const u8 = &.{},
    denyRead: []const []const u8 = &.{},
    allowWrite: []const []const u8 = &.{},
    denyWrite: []const []const u8 = &.{},
};

pub const Network = struct {
    allow: []const []const u8 = &.{},
};

pub const Manifest = struct {
    name: []const u8,
    preset: Preset,
    adapters: []const registry.Adapter = &.{},
    gateway: ?gateway.Gateway = null,
    filesystem: FileSystem = .{},
    network: Network = .{},
    shell: [:0]const u8,
};

pub fn parse(arena: std.mem.Allocator, bytes: []const u8) !Manifest {
    return std.json.parseFromSliceLeaky(Manifest, arena, bytes, .{ .allocate = .alloc_always });
}

test "parses a manifest and defaults filesystem" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    const manifest = try parse(arena_state.allocator(),
        \\{"name":"dev","shell":"/nix/store/lw5h7x6kxqdx6m8wnsqjjzj6fd1i9x2j-bash-5.3/bin/bash","preset":{"name":"claude","env":["HOME"],"setEnv":{"SSL_CERT_FILE":"/nix/store/x-cacert/ca-bundle.crt"},
        \\  "profile":{"rules":[
        \\    {"action":"allow","operation":"file_all","filter":{"subpath":{"param_append":{"param":"HOME","suffix":"/.claude"}}}},
        \\    {"action":"allow","operation":"process_fork"}
        \\  ]}},
        \\ "adapters":[{"name":"gitlab","binary":"/nix/store/lw5h7x6kxqdx6m8wnsqjjzj6fd1i9x2j-glab-1.0/bin/glab","env":["GITLAB_TOKEN"],
        \\   "capabilities":[{"name":"cli","description":"Run glab","params":[{"name":"args","kind":"list"}],"argv":["{args}"]}]}]}
    );

    try std.testing.expectEqualStrings("dev", manifest.name);
    try std.testing.expectEqualStrings("/nix/store/lw5h7x6kxqdx6m8wnsqjjzj6fd1i9x2j-bash-5.3/bin/bash", manifest.shell);
    try std.testing.expectEqualStrings("/nix/store/x-cacert/ca-bundle.crt", manifest.preset.setEnv.map.get("SSL_CERT_FILE").?);
    try std.testing.expectEqualStrings("/.claude", manifest.preset.profile.rules[0].filter.?.subpath.param_append.suffix);
    try std.testing.expectEqual(null, manifest.preset.profile.rules[1].filter);
    try std.testing.expectEqualStrings("gitlab", manifest.adapters[0].name);
    try std.testing.expectEqual(0, manifest.filesystem.allowWrite.len);
    try std.testing.expectEqual(null, manifest.gateway);
    try std.testing.expectEqual(0, manifest.network.allow.len);
}

test "parses the hosts the network allows" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    const manifest = try parse(arena_state.allocator(),
        \\{"name":"dev","shell":"/bin/sh","preset":{"name":"claude","profile":{}},"network":{"allow":["api.anthropic.com",".npmjs.org"]}}
    );

    try std.testing.expectEqualStrings(".npmjs.org", manifest.network.allow[1]);
}

test "parses a gateway with its command and env" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    const manifest = try parse(arena_state.allocator(),
        \\{"name":"dev","shell":"/bin/sh","preset":{"name":"claude","profile":{}},
        \\ "gateway":{"name":"bedrock",
        \\   "argv":["/nix/store/lw5h7x6kxqdx6m8wnsqjjzj6fd1i9x2j-aws-sigv4-proxy-1.13/bin/aws-sigv4-proxy","--port","127.0.0.1:{port}"],
        \\   "env":{"AWS_PROFILE":"acme-bedrock"}}}
    );

    const bedrock = manifest.gateway.?;
    try std.testing.expectEqualStrings("127.0.0.1:{port}", bedrock.argv[2]);
    try std.testing.expectEqualStrings("acme-bedrock", bedrock.env.map.get("AWS_PROFILE").?);
}

test "a gateway without env gets an empty one" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    const manifest = try parse(arena_state.allocator(),
        \\{"name":"dev","shell":"/bin/sh","preset":{"name":"claude","profile":{}},
        \\ "gateway":{"name":"anthropic","argv":["/nix/store/lw5h7x6kxqdx6m8wnsqjjzj6fd1i9x2j-caddy-2.11.7/bin/caddy","run"]}}
    );

    try std.testing.expectEqual(0, manifest.gateway.?.env.map.count());
}

test "rejects a gateway with a secret inline" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    try std.testing.expectError(error.UnknownField, parse(arena_state.allocator(),
        \\{"name":"dev","shell":"/bin/sh","preset":{"name":"claude","profile":{}},
        \\ "gateway":{"name":"x","argv":[],"apiKey":"sk-x"}}
    ));
}

test "rejects unknown fields" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    try std.testing.expectError(error.UnknownField, parse(arena_state.allocator(),
        \\{"name":"dev","shell":"/bin/sh","preset":{"name":"claude","profile":{}},"secrets":{"GITLAB_TOKEN":"glpat-x"}}
    ));
}

test "rejects an unknown sbpl operation" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    try std.testing.expectError(error.InvalidEnumTag, parse(arena_state.allocator(),
        \\{"name":"dev","shell":"/bin/sh","preset":{"name":"claude","profile":{"rules":[{"action":"allow","operation":"process_everything"}]}}}
    ));
}

test "a preset can't turn off deny default" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    try std.testing.expectError(error.UnknownField, parse(arena_state.allocator(),
        \\{"name":"dev","shell":"/bin/sh","preset":{"name":"x","profile":{"deny_default":false,"rules":[]}}}
    ));
}

test "parses a rule that allows the project except dot paths" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    const manifest = try parse(arena_state.allocator(),
        \\{"name":"dev","shell":"/bin/sh","preset":{"name":"x","profile":{"rules":[
        \\  {"action":"allow","operation":"file_all","filter":{"require_all":[{"subpath":{"param":"CWD"}},{"require_not":{"regex":"/\\."}}]}}
        \\]}}}
    );

    const filter = manifest.preset.profile.rules[0].filter.?;
    try std.testing.expectEqualStrings("CWD", filter.require_all[0].subpath.param);
    try std.testing.expectEqualStrings("/\\.", filter.require_all[1].require_not.regex);
}
