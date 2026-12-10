const std = @import("std");

const Allowlist = @This();

pub const allowed_port = 443;

pub const Answer = enum { deny, once, always, none };

pub const Verdict = enum { listed, once, always, denied, no_answer, unlisted };

pub const Prompt = struct {
    env: []const u8,
    cwd: []const u8,
};

pub const Offer = enum { once, once_or_always };

pub const AskFn = *const fn (prompt: Prompt, host: []const u8, offer: Offer) Answer;

pub const Asker = struct {
    ask: AskFn,
    prompt: Prompt,
    allow_file: ?AllowFile = null,

    fn verdictFor(self: Asker, io: std.Io, host: []const u8) Verdict {
        const offer: Offer = if (self.allow_file == null) .once else .once_or_always;
        return switch (self.ask(self.prompt, host, offer)) {
            .deny => .denied,
            .once => .once,
            .always => self.keep(io, host),
            .none => .no_answer,
        };
    }

    fn keep(self: Asker, io: std.Io, host: []const u8) Verdict {
        const file = self.allow_file orelse return .once;
        file.append(io, host) catch |err| {
            log.warn("could not add {s} to {s}: {t}", .{ host, file.path, err });
            return .once;
        };
        return .always;
    }
};

const Session = struct {
    arena: std.heap.ArenaAllocator,
    verdicts: std.StringHashMapUnmanaged(Verdict) = .empty,
    lock: std.Io.Mutex = .init,

    fn get(self: *Session, io: std.Io, host: []const u8) ?Verdict {
        self.lock.lockUncancelable(io);
        defer self.lock.unlock(io);
        return self.verdicts.get(host);
    }

    fn put(self: *Session, io: std.Io, host: []const u8, verdict: Verdict) void {
        self.lock.lockUncancelable(io);
        defer self.lock.unlock(io);
        const arena = self.arena.allocator();
        const key = arena.dupe(u8, host) catch return;
        self.verdicts.put(arena, key, verdict) catch {};
    }
};

allow: []const []const u8,
asker: ?Asker = null,
session: Session,
asking: std.Io.Mutex = .init,

const log = std.log.scoped(.proxy);

pub fn init(gpa: std.mem.Allocator, allow: []const []const u8) Allowlist {
    return .{ .allow = allow, .session = .{ .arena = .init(gpa) } };
}

pub fn deinit(self: *Allowlist) void {
    self.session.arena.deinit();
}

pub fn decide(self: *Allowlist, io: std.Io, host: []const u8, port: u16) Verdict {
    if (port != allowed_port) return .unlisted;
    if (allows(self.allow, host)) return .listed;
    const asker = self.asker orelse return .unlisted;

    var lower_buf: [max_host_len]u8 = undefined;
    const lower = plainHost(&lower_buf, host) orelse return .unlisted;

    if (self.session.get(io, lower)) |verdict| return verdict;
    self.asking.lockUncancelable(io);
    defer self.asking.unlock(io);
    if (self.session.get(io, lower)) |verdict| return verdict;

    const verdict = asker.verdictFor(io, lower);
    self.session.put(io, lower, verdict);
    return verdict;
}

fn allows(allow: []const []const u8, host: []const u8) bool {
    for (allow) |entry| {
        if (matches(entry, host)) return true;
    }
    return false;
}

fn matches(entry: []const u8, host: []const u8) bool {
    if (entry.len > 1 and entry[0] == '.') {
        if (std.ascii.eqlIgnoreCase(host, entry[1..])) return true;
        return host.len > entry.len and std.ascii.endsWithIgnoreCase(host, entry);
    }
    return std.ascii.eqlIgnoreCase(host, entry);
}

pub const max_host_len = 255;

fn plainHost(buf: *[max_host_len]u8, host: []const u8) ?[]const u8 {
    if (host.len == 0 or host.len > buf.len) return null;
    const lower = std.ascii.lowerString(buf, host);
    if (!isHost(lower)) return null;
    return lower;
}

fn isHost(text: []const u8) bool {
    if (text.len == 0) return false;
    var labels = std.mem.splitScalar(u8, text, '.');
    while (labels.next()) |label| {
        if (label.len == 0) return false;
        for (label) |c| {
            if (!std.ascii.isLower(c) and !std.ascii.isDigit(c) and c != '-') return false;
        }
    }
    return true;
}

fn isEntry(text: []const u8) bool {
    return isHost(if (std.mem.startsWith(u8, text, ".")) text[1..] else text);
}

pub const AllowFile = struct {
    path: []const u8,

    pub fn read(self: AllowFile, arena: std.mem.Allocator, io: std.Io, bad_line: *usize) ![]const []const u8 {
        const bytes = std.Io.Dir.cwd().readFileAlloc(io, self.path, arena, .limited(1024 * 1024)) catch |err| switch (err) {
            error.FileNotFound => return &.{},
            else => return err,
        };
        return parse(arena, bytes, bad_line);
    }

    pub fn parse(arena: std.mem.Allocator, bytes: []const u8, bad_line: *usize) ![]const []const u8 {
        var entries: std.ArrayList([]const u8) = .empty;
        var lines = std.mem.splitScalar(u8, bytes, '\n');
        var number: usize = 0;
        while (lines.next()) |raw| {
            number += 1;
            const line = std.mem.trim(u8, raw, " \t\r");
            if (line.len == 0 or line[0] == '#') continue;
            if (!isEntry(line)) {
                bad_line.* = number;
                return error.InvalidHost;
            }
            try entries.append(arena, line);
        }
        return entries.items;
    }

    pub fn append(self: AllowFile, io: std.Io, host: []const u8) !void {
        var file = try std.Io.Dir.cwd().createFile(io, self.path, .{ .read = true, .truncate = false, .lock = .exclusive });
        defer file.close(io);
        var end = try file.length(io);
        switch (try lastLine(file, io, end)) {
            .ended => {},
            .open => {
                try file.writePositionalAll(io, "\n", end);
                end += 1;
            },
        }
        var line_buf: [max_host_len + 1]u8 = undefined;
        try file.writePositionalAll(io, try std.fmt.bufPrint(&line_buf, "{s}\n", .{host}), end);
    }

    const LastLine = enum { ended, open };

    fn lastLine(file: std.Io.File, io: std.Io, len: u64) !LastLine {
        if (len == 0) return .ended;
        var last: [1]u8 = undefined;
        _ = try file.readPositionalAll(io, &last, len - 1);
        return if (last[0] == '\n') .ended else .open;
    }
};

test "allows a listed host on port 443" {
    const allow = [_][]const u8{"api.anthropic.com"};
    try std.testing.expect(allows(&allow, "api.anthropic.com"));
    try std.testing.expect(allows(&allow, "API.Anthropic.com"));
}

test "refuses a host that isn't listed" {
    const allow = [_][]const u8{"api.anthropic.com"};
    try std.testing.expect(!allows(&allow, "anthropic.com"));
    try std.testing.expect(!allows(&allow, "x.api.anthropic.com"));
    try std.testing.expect(!allows(&allow, "evilapi.anthropic.com"));
    try std.testing.expect(!allows(&.{}, "api.anthropic.com"));
}

test "a leading dot allows the domain and its subdomains" {
    const allow = [_][]const u8{".npmjs.org"};
    try std.testing.expect(allows(&allow, "npmjs.org"));
    try std.testing.expect(allows(&allow, "registry.npmjs.org"));
    try std.testing.expect(!allows(&allow, "evilnpmjs.org"));
    try std.testing.expect(!allows(&allow, "npmjs.org.evil.com"));
}

var asked: usize = 0;

fn answering(comptime answer: Answer, allow_file: ?AllowFile) Asker {
    return .{
        .ask = struct {
            fn ask(_: Prompt, _: []const u8, _: Offer) Answer {
                asked += 1;
                return answer;
            }
        }.ask,
        .prompt = .{ .env = "", .cwd = "" },
        .allow_file = allow_file,
    };
}

test "a listed host is never asked about, another port is refused" {
    var allowlist = init(std.testing.allocator, &.{"example.com"});
    defer allowlist.deinit();
    allowlist.asker = answering(.once, null);
    asked = 0;

    try std.testing.expectEqual(.listed, allowlist.decide(std.testing.io, "example.com", 443));
    try std.testing.expectEqual(.unlisted, allowlist.decide(std.testing.io, "example.org", 22));
    try std.testing.expectEqual(0, asked);
}

test "without asking, an unlisted host is refused" {
    var allowlist = init(std.testing.allocator, &.{});
    defer allowlist.deinit();

    try std.testing.expectEqual(.unlisted, allowlist.decide(std.testing.io, "example.org", 443));
}

test "a host is asked about once per session, whatever the answer" {
    inline for (.{ .{ Answer.once, Verdict.once }, .{ Answer.deny, Verdict.denied }, .{ Answer.none, Verdict.no_answer } }) |case| {
        var allowlist = init(std.testing.allocator, &.{});
        defer allowlist.deinit();
        allowlist.asker = answering(case[0], null);
        asked = 0;

        try std.testing.expectEqual(case[1], allowlist.decide(std.testing.io, "example.org", 443));
        try std.testing.expectEqual(case[1], allowlist.decide(std.testing.io, "Example.ORG", 443));
        try std.testing.expectEqual(1, asked);
    }
}

test "a name that isn't a plain host is refused without asking" {
    var allowlist = init(std.testing.allocator, &.{});
    defer allowlist.deinit();
    allowlist.asker = answering(.once, null);
    asked = 0;

    try std.testing.expectEqual(.unlisted, allowlist.decide(std.testing.io, "::1", 443));
    try std.testing.expectEqual(.unlisted, allowlist.decide(std.testing.io, "exa_mple.org", 443));
    try std.testing.expectEqual(.unlisted, allowlist.decide(std.testing.io, "example..org", 443));
    try std.testing.expectEqual(0, asked);
}

test "always allow appends the host to the allow file" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const dir = try tmp.dir.realPathFileAlloc(std.testing.io, ".", arena);
    const allow_file: AllowFile = .{ .path = try std.fs.path.join(arena, &.{ dir, "network.allow" }) };

    var allowlist = init(std.testing.allocator, &.{});
    defer allowlist.deinit();
    allowlist.asker = answering(.always, allow_file);

    try std.testing.expectEqual(.always, allowlist.decide(std.testing.io, "Example.org", 443));
    try std.testing.expectEqual(.always, allowlist.decide(std.testing.io, "registry.npmjs.org", 443));

    var bad_line: usize = 0;
    const allow = try allow_file.read(arena, std.testing.io, &bad_line);
    try std.testing.expectEqual(2, allow.len);
    try std.testing.expectEqualStrings("example.org", allow[0]);
    try std.testing.expectEqualStrings("registry.npmjs.org", allow[1]);
}

test "always allow starts a new line after a last line without one" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const dir = try tmp.dir.realPathFileAlloc(std.testing.io, ".", arena);
    const allow_file: AllowFile = .{ .path = try std.fs.path.join(arena, &.{ dir, "network.allow" }) };
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "network.allow", .data = "example.org" });

    try allow_file.append(std.testing.io, "registry.npmjs.org");

    var bad_line: usize = 0;
    const allow = try allow_file.read(arena, std.testing.io, &bad_line);
    try std.testing.expectEqual(2, allow.len);
    try std.testing.expectEqualStrings("example.org", allow[0]);
    try std.testing.expectEqualStrings("registry.npmjs.org", allow[1]);
}

test "always allow without an allow file allows once" {
    var allowlist = init(std.testing.allocator, &.{});
    defer allowlist.deinit();
    allowlist.asker = answering(.always, null);

    try std.testing.expectEqual(.once, allowlist.decide(std.testing.io, "example.org", 443));
}

test "a missing allow file is empty" {
    const allow_file: AllowFile = .{ .path = "/nonexistent/network.allow" };
    var bad_line: usize = 0;
    try std.testing.expectEqual(0, (try allow_file.read(std.testing.allocator, std.testing.io, &bad_line)).len);
}

test "the allow file holds one host per line, with comments" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    var bad_line: usize = 0;
    const allow = try AllowFile.parse(arena_state.allocator(),
        \\# added by confine
        \\example.org
        \\
        \\  .npmjs.org
        \\
    , &bad_line);
    try std.testing.expectEqual(2, allow.len);
    try std.testing.expectEqualStrings(".npmjs.org", allow[1]);
}

test "a line that isn't a host fails the allow file" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    var bad_line: usize = 0;
    try std.testing.expectError(error.InvalidHost, AllowFile.parse(arena_state.allocator(), "example.org\n*.evil.com\n", &bad_line));
    try std.testing.expectEqual(2, bad_line);
    try std.testing.expectError(error.InvalidHost, AllowFile.parse(arena_state.allocator(), "Example.org:443\n", &bad_line));
    try std.testing.expectEqual(1, bad_line);
}
