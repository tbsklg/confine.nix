const std = @import("std");
const macos = @import("macos.zig");
const sbpl = @import("sandbox/sbpl.zig");
const broker = @import("broker/server.zig");
const rpc = @import("broker/rpc.zig");
const registry = @import("broker/registry.zig");
const gateway = @import("gateway.zig");
const proxy = @import("proxy/server.zig");
const Allowlist = @import("proxy/allowlist.zig");
const secret = @import("secret.zig");

const Caller = @import("caller.zig");
const SandboxEnv = @import("env/sandbox_env.zig");
const Manifest = @import("env/manifest.zig").Manifest;

const log = std.log.scoped(.confine);

const Argv = [:null]const ?[*:0]const u8;
const Parameters = [8:null]?[*:0]const u8;

pub fn launch(init: std.process.Init, sandbox_env: SandboxEnv, user_args: []const [:0]const u8, profile: sbpl.Profile, caller: Caller) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const environ = init.environ_map;
    const manifest = sandbox_env.manifest;
    const preset = manifest.preset;

    const session = std.c.getpid();
    const started = std.Io.Clock.awake.now(io);
    const tag = try std.fmt.allocPrint(arena, "confine-{d}", .{session});
    log.info("session {d}: env {s}, preset {s}, cwd {s}", .{ session, sandbox_env.root.path, preset.name, caller.cwd });

    const command = resolveCommand(arena, sandbox_env.bin, manifest.shell, user_args) catch |err| {
        log.err("command '{s}' is not a program of the env", .{user_args[0]});
        return err;
    };

    var dir_buf: [std.fs.max_name_bytes]u8 = undefined;
    const dir_path = try broker.sessionDirPath(&dir_buf, caller.home, session);
    try broker.createSocketDir(io, dir_path);
    defer broker.removeSessionDir(io, dir_path) catch |err| log.warn("session cleanup failed: {t}", .{err});

    const adapter_pipes = try materializeAdapters(arena, io, caller.home, dir_path, manifest.adapters);

    var running = try startGateway(arena, io, manifest.gateway, environ, caller.home, dir_path);
    defer if (running) |*r| r.stop(io);

    const allowlist = try arena.create(Allowlist);
    allowlist.* = try buildAllowlist(arena, io, init.gpa, manifest, caller);

    const proxy_server = try arena.create(std.Io.net.Server);
    proxy_server.* = try proxy.listen(io, 0);
    log.info("proxy listening on 127.0.0.1:{d}", .{proxy_server.socket.address.getPort()});

    var sock_buf: [std.fs.max_name_bytes]u8 = undefined;
    const sock_path = try std.fmt.bufPrintZ(&sock_buf, "{s}/broker.sock", .{dir_path});
    const server = try arena.create(std.Io.net.Server);
    server.* = try broker.listen(io, sock_path);
    const ticket = try arena.create([rpc.ticket_len]u8);
    ticket.* = broker.newTicket(io);

    const endpoints: Endpoints = .{
        .broker_sock = sock_path,
        .ticket = ticket,
        .proxy_port = proxy_server.socket.address.getPort(),
        .gateway = running,
    };
    const sandboxed: Sandboxed = .{
        .profile = try finalProfile(arena, profile, endpoints, tag),
        .parameters = profileParameters(caller, sock_path),
        .command = command,
        .envp = try sandboxEnviron(arena, environ, sandbox_env, endpoints),
    };

    const ctx = try arena.create(rpc.Context);
    ctx.* = .{ .ticket = ticket, .registry = .{ .capabilities = try registry.parseAdapters(arena, manifest.adapters, adapter_pipes, dir_path) }, .environ = environ };

    const pid = try sandboxed.spawn();

    const thread = try std.Thread.spawn(.{}, broker.serveLoop, .{ io, init.gpa, server, ctx });
    thread.detach();

    const proxy_thread = try std.Thread.spawn(.{}, serveProxy, .{ io, proxy_server, allowlist });
    proxy_thread.detach();

    const status = waitAgent(pid) catch |err| {
        log.err("waiting for agent failed: {t}", .{err});
        return err;
    };
    logExit(status, started.untilNow(io, .awake).toMilliseconds());
    return exitCode(status);
}

fn exitCode(status: u32) u8 {
    if (std.c.W.IFEXITED(status)) return std.c.W.EXITSTATUS(status);
    if (std.c.W.IFSIGNALED(status)) return 128 +| @as(u8, @truncate(@intFromEnum(std.c.W.TERMSIG(status))));
    return 1;
}

test "exitCode passes on the agent's exit code" {
    try std.testing.expectEqual(3, exitCode(3 << 8));
}

test "exitCode reports a signal as 128 plus its number" {
    try std.testing.expectEqual(137, exitCode(9));
}

fn waitAgent(pid: std.c.pid_t) !u32 {
    var status: c_int = 0;
    while (true) {
        switch (std.posix.errno(std.c.waitpid(pid, &status, 0))) {
            .SUCCESS => return @bitCast(status),
            .INTR => continue,
            else => return error.WaitFailed,
        }
    }
}

fn logExit(status: u32, duration_ms: i64) void {
    if (std.c.W.IFEXITED(status)) {
        log.info("agent exited with {d} after {d}ms", .{ std.c.W.EXITSTATUS(status), duration_ms });
    } else if (std.c.W.IFSIGNALED(status)) {
        log.info("agent killed by {t} after {d}ms", .{ std.c.W.TERMSIG(status), duration_ms });
    } else {
        log.info("agent ended with status {d} after {d}ms", .{ status, duration_ms });
    }
}

fn materializeAdapters(arena: std.mem.Allocator, io: std.Io, home: []const u8, dir_path: []const u8, adapters: []const registry.Adapter) ![]const []const secret.Pipe {
    const adapter_pipes = try arena.alloc([]const secret.Pipe, adapters.len);
    for (adapters, adapter_pipes) |adapter, *pipes| {
        log.info("adapter {s}: secrets {f}", .{ adapter.name, secretNames(adapter.secrets) });
        pipes.* = secret.materialize(arena, io, home, try registry.dirFor(arena, dir_path, adapter), adapter.secrets, adapter.files) catch |err| {
            log.err("adapter '{s}' could not get its secrets: {t}", .{ adapter.name, err });
            return err;
        };
    }
    return adapter_pipes;
}

fn startGateway(arena: std.mem.Allocator, io: std.Io, config: ?gateway.Gateway, environ: *const std.process.Environ.Map, home: []const u8, dir_path: []const u8) !?gateway.Running {
    const c = config orelse return null;
    log.info("gateway {s}: secrets {f}", .{ c.name, secretNames(c.secrets) });
    return gateway.start(arena, io, c, environ, home, try secret.dirFor(arena, dir_path, "gateway")) catch |err| {
        log.err("gateway '{s}' could not start: {t}", .{ c.name, err });
        return err;
    };
}

fn secretNames(sources: secret.Sources) std.fmt.Alt(secret.Sources, writeSecretNames) {
    return .{ .data = sources };
}

fn writeSecretNames(sources: secret.Sources, w: *std.Io.Writer) std.Io.Writer.Error!void {
    for (sources.map.keys(), 0..) |name, i| {
        if (i > 0) try w.writeAll(", ");
        try w.writeAll(name);
    }
}

fn serveProxy(io: std.Io, server: *std.Io.net.Server, allowlist: *Allowlist) void {
    proxy.serve(io, server, allowlist) catch |err| log.err("proxy stopped: {t}", .{err});
}

fn buildAllowlist(arena: std.mem.Allocator, io: std.Io, gpa: std.mem.Allocator, manifest: Manifest, caller: Caller) !Allowlist {
    const env_dir = try std.fs.path.join(arena, &.{ caller.home, ".confine", "envs", manifest.name });
    const allow_file: Allowlist.AllowFile = .{ .path = try std.fs.path.join(arena, &.{ env_dir, "network.allow" }) };

    var bad_line: usize = 0;
    const remembered = allow_file.read(arena, io, &bad_line) catch |err| {
        if (err == error.InvalidHost) {
            log.err("{s}:{d} is not a host", .{ allow_file.path, bad_line });
        } else {
            log.err("could not read {s}: {t}", .{ allow_file.path, err });
        }
        return err;
    };

    var allowlist = Allowlist.init(gpa, try std.mem.concat(arena, []const u8, &.{ manifest.network.allow, remembered }));
    if (try std.Io.File.stdin().isTty(io)) {
        allowlist.asker = .{
            .ask = askHost,
            .prompt = .{ .env = manifest.name, .cwd = caller.cwd },
            .allow_file = if (std.Io.Dir.cwd().access(io, env_dir, .{})) |_| allow_file else |_| null,
        };
    }
    return allowlist;
}

const ask_timeout_seconds = 60;

fn askHost(prompt: Allowlist.Prompt, host: []const u8, offer: Allowlist.Offer) Allowlist.Answer {
    var header_buf: [512]u8 = undefined;
    var message_buf: [std.fs.max_path_bytes + 512]u8 = undefined;
    const header = std.fmt.bufPrint(&header_buf, "confine-{s} wants to connect to {s}", .{ prompt.env, host }) catch return .none;
    const message = std.fmt.bufPrint(&message_buf, "The program in {s} asks to connect to {s} on port 443.", .{ prompt.cwd, host }) catch return .none;

    return switch (macos.displayAlert(.{
        .header = header,
        .message = message,
        .default_button = "Deny",
        .alternate_button = "Allow Once",
        .other_button = switch (offer) {
            .once => null,
            .once_or_always => "Always Allow",
        },
        .timeout_seconds = ask_timeout_seconds,
    })) {
        .default => .deny,
        .alternate => .once,
        .other => .always,
        .none => .none,
    };
}

const Endpoints = struct {
    broker_sock: [:0]const u8,
    ticket: *const [rpc.ticket_len]u8,
    proxy_port: u16,
    gateway: ?gateway.Running,
};

fn finalProfile(arena: std.mem.Allocator, profile: sbpl.Profile, endpoints: Endpoints, tag: []const u8) ![:0]u8 {
    const proxy_rules = try arena.dupe(sbpl.Rule, &.{
        sbpl.Rule.deny(.network_outbound, .{ .remote_ip = "*:*" }),
        sbpl.Rule.allow(.network_outbound, .{ .remote_tcp = try std.fmt.allocPrint(arena, "localhost:{d}", .{endpoints.proxy_port}) }),
    });
    const gateway_rules: []const sbpl.Rule = if (endpoints.gateway) |r| try arena.dupe(sbpl.Rule, &.{
        sbpl.Rule.allow(.network_outbound, .{ .remote_tcp = try std.fmt.allocPrint(arena, "localhost:{d}", .{r.port}) }),
    }) else &.{};

    const final: sbpl.Profile = .{
        .rules = try std.mem.concat(arena, sbpl.Rule, &.{ profile.rules, proxy_rules, gateway_rules }),
        .message = tag,
    };

    var aw = std.Io.Writer.Allocating.init(arena);
    try final.write(&aw.writer);

    return arena.dupeZ(u8, aw.written());
}

test "finalProfile lets the program reach the proxy and the gateway, and nothing else over IP" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    const preset: sbpl.Profile = .{ .rules = &.{sbpl.Rule.allow(.network_outbound, .{ .remote_tcp = "*:443" })} };
    const running: gateway.Running = .{ .name = "anthropic", .port = 4712, .url = "http://127.0.0.1:4712", .child = undefined };
    const endpoints: Endpoints = .{ .broker_sock = "/tmp/broker.sock", .ticket = "a" ** rpc.ticket_len, .proxy_port = 4711, .gateway = running };
    const written = try finalProfile(arena_state.allocator(), preset, endpoints, "confine-1");

    const preset_allow = std.mem.indexOf(u8, written, "(allow network-outbound (remote tcp \"*:443\"))").?;
    const deny = std.mem.indexOf(u8, written, "(deny network-outbound (remote ip \"*:*\")").?;
    const proxy_allow = std.mem.indexOf(u8, written, "(allow network-outbound (remote tcp \"localhost:4711\"))").?;
    const gateway_allow = std.mem.indexOf(u8, written, "(allow network-outbound (remote tcp \"localhost:4712\"))").?;
    try std.testing.expect(preset_allow < deny);
    try std.testing.expect(deny < proxy_allow);
    try std.testing.expect(deny < gateway_allow);
}

const Command = struct {
    path: [:0]const u8,
    argv: Argv,
};

fn resolveCommand(arena: std.mem.Allocator, bin_dir: []const u8, shell: [:0]const u8, user_args: []const [:0]const u8) !Command {
    if (user_args.len == 0) return .{ .path = shell, .argv = try buildArgv(arena, &.{shell}) };
    const name = user_args[0];
    if (name.len == 0 or std.mem.indexOfScalar(u8, name, '/') != null) return error.CommandNotInEnv;
    return .{ .path = try std.fs.path.joinZ(arena, &.{ bin_dir, name }), .argv = try buildArgv(arena, user_args) };
}

fn buildArgv(arena: std.mem.Allocator, args: []const [:0]const u8) !Argv {
    const argv = try arena.allocSentinel(?[*:0]const u8, args.len, null);
    for (args, argv) |arg, *slot| slot.* = arg.ptr;
    return argv;
}

test "resolveCommand runs the shell without a command" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    const command = try resolveCommand(arena_state.allocator(), "/env/sandbox/bin", "/nix/store/x-bash/bin/bash", &.{});

    try std.testing.expectEqualStrings("/nix/store/x-bash/bin/bash", command.path);
    try std.testing.expectEqual(1, command.argv.len);
}

test "resolveCommand runs the command from the env with its args" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    const command = try resolveCommand(arena_state.allocator(), "/env/sandbox/bin", "/bin/sh", &.{ "claude", "-p", "hi" });

    try std.testing.expectEqualStrings("/env/sandbox/bin/claude", command.path);
    try std.testing.expectEqualStrings("claude", std.mem.span(command.argv[0].?));
    try std.testing.expectEqualStrings("hi", std.mem.span(command.argv[2].?));
}

test "resolveCommand refuses a path or an empty name" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    try std.testing.expectError(error.CommandNotInEnv, resolveCommand(arena_state.allocator(), "/env/sandbox/bin", "/bin/sh", &.{"../../bin/sh"}));
    try std.testing.expectError(error.CommandNotInEnv, resolveCommand(arena_state.allocator(), "/env/sandbox/bin", "/bin/sh", &.{""}));
}

const gateway_hosts = "127.0.0.1,localhost";

fn sandboxEnviron(arena: std.mem.Allocator, environ: *const std.process.Environ.Map, sandbox_env: SandboxEnv, endpoints: Endpoints) !Argv {
    const preset = sandbox_env.manifest.preset;
    var map = std.process.Environ.Map.init(arena);
    for (preset.env) |name| {
        if (environ.get(name)) |value| try map.put(name, value);
    }
    for (preset.setEnv.map.keys(), preset.setEnv.map.values()) |name, value| try map.put(name, value);
    try map.put("PATH", sandbox_env.bin);
    try map.put("SHELL", sandbox_env.manifest.shell);
    try map.put("BROKER_SOCK", endpoints.broker_sock);
    try map.put("BROKER_TICKET", endpoints.ticket);
    const proxy_url = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}", .{endpoints.proxy_port});
    for ([_][]const u8{ "HTTPS_PROXY", "https_proxy" }) |name| try map.put(name, proxy_url);
    for ([_][]const u8{ "NO_PROXY", "no_proxy" }) |name| try map.put(name, gateway_hosts);
    if (endpoints.gateway) |r| for (try gateway.environFor(arena, preset.gatewayEnv, r)) |entry| try map.put(entry.name, entry.value);
    return (try map.createPosixBlock(arena, .{})).slice;
}

fn profileParameters(caller: Caller, sock_path: [:0]const u8) Parameters {
    return .{
        "CWD",         caller.cwd.ptr,
        "HOME",        caller.home.ptr,
        "TMPDIR",      caller.tmpdir.ptr,
        "BROKER_SOCK", sock_path.ptr,
    };
}

const Sandboxed = struct {
    profile: [:0]const u8,
    parameters: Parameters,
    command: Command,
    envp: Argv,

    fn spawn(self: *const Sandboxed) !std.c.pid_t {
        const pid = std.c.fork();
        if (pid == -1) return error.ForkFailed;
        if (pid != 0) return pid;

        var errbuf: ?[*:0]u8 = null;
        const rc = macos.sandbox_init_with_parameters(self.profile.ptr, 0, &self.parameters, &errbuf);
        defer if (errbuf) |buf| macos.sandbox_free_error(buf);

        if (rc != 0) {
            if (errbuf) |buf| {
                const msg = std.mem.span(buf);
                _ = std.c.write(2, "sandbox initialization failed: ", 31);
                _ = std.c.write(2, msg.ptr, msg.len);
                _ = std.c.write(2, "\n", 1);
            }
            std.c._exit(1);
        }

        _ = std.c.execve(self.command.path.ptr, self.command.argv.ptr, self.envp.ptr);
        std.c._exit(127);
    }
};
