const std = @import("std");
const Allowlist = @import("allowlist.zig");

pub fn listen(io: std.Io, port: u16) !std.Io.net.Server {
    const address = try std.Io.net.IpAddress.parseIp4("127.0.0.1", port);

    var server = try address.listen(io, .{});
    errdefer server.deinit(io);

    return server;
}

const log = std.log.scoped(.proxy);

const accept_retry_delay: std.Io.Duration = .fromMilliseconds(100);

pub fn serve(io: std.Io, server: *std.Io.net.Server, allowlist: *Allowlist) !void {
    var tunnels: std.Io.Group = .init;
    defer tunnels.cancel(io);

    while (true) {
        const conn = server.accept(io) catch |err| switch (err) {
            error.Canceled, error.SocketNotListening => return err,
            else => {
                log.warn("accept: {t}", .{err});
                try io.sleep(accept_retry_delay, .awake);
                continue;
            },
        };
        tunnels.concurrent(io, tunnel, .{ io, conn, allowlist }) catch |err| {
            log.warn("{t}", .{err});
            conn.close(io);
        };
    }
}

const max_head_len = 8 * 1024;
const head_timeout: std.Io.Duration = .fromSeconds(10);

fn tunnel(io: std.Io, conn: std.Io.net.Stream, allowlist: *Allowlist) void {
    defer conn.close(io);

    var reader_buf: [max_head_len]u8 = undefined;
    var writer_buf: [1024]u8 = undefined;
    var reader = conn.reader(io, &reader_buf);
    var writer = conn.writer(io, &writer_buf);
    const client: Client = .{
        .io = io,
        .conn = conn,
        .reader = &reader.interface,
        .writer = &writer.interface,
        .started = std.Io.Clock.awake.now(io),
    };

    var host_buf: [max_host_len]u8 = undefined;
    const target = client.receiveConnect(&host_buf) orelse return;

    const allowed = switch (Admission.of(allowlist.decide(io, target.host, target.port))) {
        .refused => |reason| return client.answer(.forbidden, "CONNECT {f} 403 {s}", .{ target, reason }),
        .allowed => |how| how,
    };

    const upstream = dial(io, target) catch |err|
        return client.answer(.bad_gateway, "CONNECT {f} 502 {t}", .{ target, err });
    defer upstream.close(io);
    client.answer(.ok, "CONNECT {f} 200{s}", .{ target, allowed });

    const bytes = client.relay(upstream) orelse return;
    client.note("CONNECT {f} closed, sent {d}, received {d} bytes", .{ target, bytes.sent, bytes.received });
}

const Client = struct {
    io: std.Io,
    conn: std.Io.net.Stream,
    reader: *std.Io.Reader,
    writer: *std.Io.Writer,
    started: std.Io.Timestamp,

    fn receiveConnect(self: Client, host_buf: *[max_host_len]u8) ?Target {
        var watchdog = self.io.concurrent(hangUpAfter, .{ self.io, self.conn, head_timeout }) catch |err| {
            log.warn("{t}", .{err});
            return null;
        };
        var http = std.http.Server.init(self.reader, self.writer);
        const request = http.receiveHead();
        watchdog.cancel(self.io);

        const head = (request catch |err| {
            if (err == error.HttpHeadersOversize) reply(self.writer, .request_header_fields_too_large);
            self.note("no head: {t}", .{err});
            return null;
        }).head;

        if (head.method != .CONNECT) {
            self.answer(.method_not_allowed, "{t} 405", .{head.method});
            return null;
        }

        const target = parseTarget(head.target) catch |err| {
            self.answer(.bad_request, "CONNECT 400 {t}", .{err});
            return null;
        };
        return target.copyTo(host_buf);
    }

    fn relay(self: Client, upstream: std.Io.net.Stream) ?Bytes {
        var reader_buf: [16 * 1024]u8 = undefined;
        var writer_buf: [16 * 1024]u8 = undefined;
        var upstream_reader = upstream.reader(self.io, &reader_buf);
        var upstream_writer = upstream.writer(self.io, &writer_buf);

        var sending = self.io.concurrent(pipe, .{ self.io, self.reader, &upstream_writer.interface, upstream }) catch |err| {
            log.warn("{t}", .{err});
            return null;
        };
        const received = pipe(self.io, &upstream_reader.interface, self.writer, self.conn);
        const sent = sending.await(self.io);
        return .{ .sent = sent, .received = received };
    }

    fn answer(self: Client, status: std.http.Status, comptime fmt: []const u8, args: anytype) void {
        reply(self.writer, status);
        self.note(fmt, args);
    }

    fn note(self: Client, comptime fmt: []const u8, args: anytype) void {
        log.info(fmt ++ ", {d}ms", args ++ .{self.started.untilNow(self.io, .awake).toMilliseconds()});
    }
};

const Admission = union(enum) {
    allowed: []const u8,
    refused: []const u8,

    fn of(verdict: Allowlist.Verdict) Admission {
        return switch (verdict) {
            .listed => .{ .allowed = "" },
            .once => .{ .allowed = " allowed once" },
            .always => .{ .allowed = " allowed always" },
            .denied => .{ .refused = "denied" },
            .no_answer => .{ .refused = "no answer" },
            .unlisted => .{ .refused = "not in [network] allow" },
        };
    }
};

const Bytes = struct { sent: usize, received: usize };

fn hangUpAfter(io: std.Io, conn: std.Io.net.Stream, duration: std.Io.Duration) void {
    io.sleep(duration, .awake) catch return;
    conn.shutdown(io, .both) catch {};
}

fn reply(w: *std.Io.Writer, status: std.http.Status) void {
    const written = if (status == .ok)
        w.writeAll("HTTP/1.1 200 Connection Established\r\n\r\n")
    else
        w.print("HTTP/1.1 {d} {s}\r\nconnection: close\r\ncontent-length: 0\r\n\r\n", .{ @backingInt(status), status.phrase() orelse "" });
    written catch return;
    w.flush() catch {};
}

fn pipe(io: std.Io, from: *std.Io.Reader, to: *std.Io.Writer, to_stream: std.Io.net.Stream) usize {
    defer to_stream.shutdown(io, .send) catch {};

    var total: usize = 0;
    while (true) {
        total += from.stream(to, .unlimited) catch return total;
        to.flush() catch return total;
    }
}

fn dial(io: std.Io, target: Target) !std.Io.net.Stream {
    if (std.Io.net.IpAddress.parse(target.host, target.port)) |address| {
        return address.connect(io, .{ .mode = .stream });
    } else |_| {}
    const host = try std.Io.net.HostName.init(target.host);
    return host.connect(io, target.port, .{ .mode = .stream });
}

const max_host_len = Allowlist.max_host_len;

pub const Target = struct {
    host: []const u8,
    port: u16,

    fn copyTo(self: Target, host_buf: *[max_host_len]u8) Target {
        const host = host_buf[0..self.host.len];
        @memcpy(host, self.host);
        return .{ .host = host, .port = self.port };
    }

    pub fn format(self: Target, w: *std.Io.Writer) std.Io.Writer.Error!void {
        try w.print("{s}:{d}", .{ self.host, self.port });
    }
};

pub fn parseTarget(target: []const u8) !Target {
    const colon = std.mem.lastIndexOfScalar(u8, target, ':') orelse return error.MissingPort;
    const host = try parseHost(target[0..colon]);
    const port = std.fmt.parseInt(u16, target[colon + 1 ..], 10) catch return error.InvalidPort;
    if (port == 0) return error.InvalidPort;
    return .{ .host = host, .port = port };
}

fn parseHost(text: []const u8) ![]const u8 {
    if (std.mem.startsWith(u8, text, "[")) {
        if (text.len < 3 or text.len > max_host_len + 2 or !std.mem.endsWith(u8, text, "]")) return error.InvalidHost;
        return text[1 .. text.len - 1];
    }
    if (text.len == 0 or text.len > max_host_len or std.mem.indexOfScalar(u8, text, ':') != null) return error.InvalidHost;
    return text;
}

test "parseTarget splits host and port" {
    const target = try parseTarget("example.com:443");
    try std.testing.expectEqualStrings("example.com", target.host);
    try std.testing.expectEqual(443, target.port);
}

test "parseTarget takes an IPv6 host out of its brackets" {
    const target = try parseTarget("[::1]:443");
    try std.testing.expectEqualStrings("::1", target.host);
    try std.testing.expectEqual(443, target.port);
}

test "parseTarget refuses a missing or invalid port" {
    try std.testing.expectError(error.MissingPort, parseTarget("example.com"));
    try std.testing.expectError(error.InvalidPort, parseTarget("example.com:"));
    try std.testing.expectError(error.InvalidPort, parseTarget("example.com:https"));
    try std.testing.expectError(error.InvalidPort, parseTarget("example.com:65536"));
    try std.testing.expectError(error.InvalidPort, parseTarget("example.com:-1"));
    try std.testing.expectError(error.InvalidPort, parseTarget("example.com:0"));
}

test "parseTarget refuses an empty or malformed host" {
    try std.testing.expectError(error.InvalidHost, parseTarget(":443"));
    try std.testing.expectError(error.InvalidHost, parseTarget("[]:443"));
    try std.testing.expectError(error.InvalidHost, parseTarget("[::1:443"));
    try std.testing.expectError(error.InvalidHost, parseTarget("::1:443"));
    try std.testing.expectError(error.InvalidHost, parseTarget("[::1]"));
    try std.testing.expectError(error.InvalidHost, parseTarget(&@as([256]u8, @splat('a')) ++ ":443"));
}
