const std = @import("std");
const builtin = @import("builtin");

comptime {
    if (builtin.os.tag != .macos or builtin.cpu.arch != .aarch64) {
        @compileError("confine runs on macOS on Apple Silicon only");
    }
}

/// /Library/Developer/CommandLineTools/SDKs/MacOSX.sdk/usr/include/sandbox.h
pub extern "c" fn sandbox_init(profile: [*c]const u8, flags: u64, errorbuf: [*c][*c]u8) c_int;

/// https://chromium.googlesource.com/chromium/src/+/main/sandbox/mac/seatbelt.cc
pub extern "c" fn sandbox_init_with_parameters(
    profile: [*:0]const u8,
    flags: u64,
    parameters: [*:null]const ?[*:0]const u8,
    errorbuf: *?[*:0]u8,
) c_int;

/// /Library/Developer/CommandLineTools/SDKs/MacOSX.sdk/usr/include/sandbox.h
pub extern fn sandbox_free_error(errorbuf: [*c]u8) void;

pub extern "c" fn mkfifo(path: [*:0]const u8, mode: std.c.mode_t) c_int;

const CFStringRef = ?*const anyopaque;
const CFAllocatorRef = ?*const anyopaque;
const CFOptionFlags = usize;
const cf_string_encoding_utf8: u32 = 0x08000100;
const cf_user_notification_caution_alert_level: CFOptionFlags = 2;

extern "c" fn CFStringCreateWithBytes(alloc: CFAllocatorRef, bytes: [*]const u8, len: isize, encoding: u32, external: u8) CFStringRef;
extern "c" fn CFRelease(cf: *const anyopaque) void;
extern "c" fn CFUserNotificationDisplayAlert(
    timeout: f64,
    flags: CFOptionFlags,
    icon_url: ?*const anyopaque,
    sound_url: ?*const anyopaque,
    localization_url: ?*const anyopaque,
    header: CFStringRef,
    message: CFStringRef,
    default_button: CFStringRef,
    alternate_button: CFStringRef,
    other_button: CFStringRef,
    response: *CFOptionFlags,
) i32;

pub const Alert = struct {
    header: []const u8,
    message: []const u8,
    default_button: []const u8,
    alternate_button: []const u8,
    other_button: ?[]const u8 = null,
    timeout_seconds: f64,
};

pub const Response = enum { default, alternate, other, none };

pub fn displayAlert(alert: Alert) Response {
    const header = cfString(alert.header) orelse return .none;
    defer CFRelease(header.?);
    const message = cfString(alert.message) orelse return .none;
    defer CFRelease(message.?);
    const default_button = cfString(alert.default_button) orelse return .none;
    defer CFRelease(default_button.?);
    const alternate_button = cfString(alert.alternate_button) orelse return .none;
    defer CFRelease(alternate_button.?);
    const other_button: CFStringRef = if (alert.other_button) |title| cfString(title) orelse return .none else null;
    defer if (other_button) |b| CFRelease(b);

    var response: CFOptionFlags = 0;
    const rc = CFUserNotificationDisplayAlert(alert.timeout_seconds, cf_user_notification_caution_alert_level, null, null, null, header, message, default_button, alternate_button, other_button, &response);
    if (rc != 0) return .none;
    return switch (response & 0x3) {
        0 => .default,
        1 => .alternate,
        2 => .other,
        else => .none,
    };
}

fn cfString(text: []const u8) ?CFStringRef {
    const string = CFStringCreateWithBytes(null, text.ptr, @intCast(text.len), cf_string_encoding_utf8, 0);
    if (string == null) return null;
    return string;
}

const cs_darwin_user_temp_dir = 65537;
extern "c" fn confstr(name: c_int, buf: ?[*]u8, len: usize) usize;

pub fn userTempDir(arena: std.mem.Allocator) ![]const u8 {
    var buf: [std.fs.max_path_bytes]u8 = undefined;
    const len = confstr(cs_darwin_user_temp_dir, &buf, buf.len);
    if (len == 0 or len > buf.len) return error.NoUserTempDir;
    return arena.dupe(u8, buf[0 .. len - 1]);
}

pub fn realPath(arena: std.mem.Allocator, path: []const u8) ![:0]const u8 {
    const path_z = try arena.dupeZ(u8, path);
    var buf: [std.fs.max_path_bytes]u8 = undefined;
    const resolved = std.c.realpath(path_z.ptr, &buf) orelse return error.InvalidPath;
    return arena.dupeZ(u8, std.mem.span(resolved));
}

test "realPath resolves /tmp to /private/tmp" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    try std.testing.expectEqualStrings("/private/tmp", try realPath(arena_state.allocator(), "/tmp"));
}

test "userTempDir resolves into /private/var/folders" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const dir = try realPath(arena, try userTempDir(arena));
    try std.testing.expect(std.mem.startsWith(u8, dir, "/private/var/folders/"));
}
