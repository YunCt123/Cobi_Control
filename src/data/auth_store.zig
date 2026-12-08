//! Admin authentication & Windows DPAPI encrypted credential storage.
//! Stores email, password, and latest JWT in %APPDATA%\CobiControl\auth.dat
//! encrypted with CryptProtectData (user-scoped). Never stores plaintext.
//! Pure data module — no UI dependencies.
const std = @import("std");
const builtin = @import("builtin");
const http = @import("nanoui").http;

pub const login_url = "https://cobi-bread-be.onrender.com/auth/login";

pub const SavedCreds = struct {
    email: []u8,
    password: []u8,
    token: []u8,

    pub fn clone(c: *const SavedCreds, gpa: std.mem.Allocator) !SavedCreds {
        const email = try gpa.dupe(u8, c.email);
        errdefer gpa.free(email);
        const password = try gpa.dupe(u8, c.password);
        errdefer gpa.free(password);
        const token = try gpa.dupe(u8, c.token);
        return .{ .email = email, .password = password, .token = token };
    }

    pub fn deinit(c: *SavedCreds, gpa: std.mem.Allocator) void {
        @memset(c.password, 0);
        @memset(c.token, 0);
        gpa.free(c.email);
        gpa.free(c.password);
        gpa.free(c.token);
        c.* = .{ .email = &.{}, .password = &.{}, .token = &.{} };
    }
};

pub const LoginError = error{
    InvalidCredentials,
    NetworkError,
    InvalidResponse,
    OutOfMemory,
};

/// Calls POST /auth/login with email & password, returns owned JWT token.
pub fn login(gpa: std.mem.Allocator, email: []const u8, password: []const u8, timeout_s: f64) LoginError![]u8 {
    var body_list: std.ArrayList(u8) = .empty;
    defer body_list.deinit(gpa);
    try appendJsonObject(gpa, &body_list, email, password, null);

    const headers = [_]http.Header{
        .{ .name = "Content-Type", .value = "application/json" },
        .{ .name = "Accept", .value = "application/json" },
    };
    var res = http.send(gpa, .{
        .url = login_url,
        .method = "POST",
        .headers = &headers,
        .body = body_list.items,
        .timeout = timeout_s,
    });
    defer res.deinit();

    if (res.status() == 400 or res.status() == 401 or res.status() == 403) {
        return error.InvalidCredentials;
    }
    if (res.status() < 200 or res.status() >= 300) {
        return error.NetworkError;
    }

    return parseLoginToken(gpa, res.body()) catch error.InvalidResponse;
}

/// Extracts JWT token from login JSON response (handles accessToken / access_token / token / data.*).
pub fn parseLoginToken(gpa: std.mem.Allocator, json_bytes: []const u8) ![]u8 {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const root = try std.json.parseFromSliceLeaky(std.json.Value, arena.allocator(), json_bytes, .{});
    if (root != .object) return error.InvalidResponse;

    if (findTokenField(root.object)) |tok| {
        if (tok.len > 0) return try gpa.dupe(u8, tok);
    }
    if (root.object.get("data")) |data_val| {
        if (data_val == .object) {
            if (findTokenField(data_val.object)) |tok| {
                if (tok.len > 0) return try gpa.dupe(u8, tok);
            }
        }
    }
    return error.InvalidResponse;
}

fn findTokenField(obj: std.json.ObjectMap) ?[]const u8 {
    const keys = [_][]const u8{ "accessToken", "access_token", "token", "jwt" };
    for (keys) |k| {
        if (obj.get(k)) |v| {
            if (v == .string and v.string.len > 0) return v.string;
        }
    }
    return null;
}

/// Serializes credentials into JSON bytes (caller must encrypt with DPAPI before storing).
pub fn serializeCreds(gpa: std.mem.Allocator, email: []const u8, password: []const u8, token: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    try appendJsonObject(gpa, &out, email, password, token);
    return out.toOwnedSlice(gpa);
}

/// Parses decrypted credential JSON bytes into owned SavedCreds.
pub fn parseCreds(gpa: std.mem.Allocator, json_bytes: []const u8) !SavedCreds {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const root = try std.json.parseFromSliceLeaky(std.json.Value, arena.allocator(), json_bytes, .{});
    if (root != .object) return error.InvalidCreds;

    const email_val = root.object.get("email") orelse return error.InvalidCreds;
    const pass_val = root.object.get("password") orelse return error.InvalidCreds;
    if (email_val != .string or pass_val != .string) return error.InvalidCreds;
    const tok_str = if (root.object.get("token")) |tv| (if (tv == .string) tv.string else "") else "";

    const email = try gpa.dupe(u8, email_val.string);
    errdefer gpa.free(email);
    const password = try gpa.dupe(u8, pass_val.string);
    errdefer gpa.free(password);
    const token = try gpa.dupe(u8, tok_str);
    return .{ .email = email, .password = password, .token = token };
}

fn appendJsonObject(gpa: std.mem.Allocator, out: *std.ArrayList(u8), email: []const u8, password: []const u8, token: ?[]const u8) !void {
    try out.appendSlice(gpa, "{\"email\":");
    try appendJsonString(gpa, out, email);
    try out.appendSlice(gpa, ",\"password\":");
    try appendJsonString(gpa, out, password);
    if (token) |tok| {
        try out.appendSlice(gpa, ",\"token\":");
        try appendJsonString(gpa, out, tok);
    }
    try out.append(gpa, '}');
}

fn appendJsonString(gpa: std.mem.Allocator, out: *std.ArrayList(u8), s: []const u8) !void {
    try out.append(gpa, '"');
    for (s) |ch| {
        switch (ch) {
            '"' => try out.appendSlice(gpa, "\\\""),
            '\\' => try out.appendSlice(gpa, "\\\\"),
            '\n' => try out.appendSlice(gpa, "\\n"),
            '\r' => try out.appendSlice(gpa, "\\r"),
            '\t' => try out.appendSlice(gpa, "\\t"),
            else => {
                if (ch < 0x20) {
                    var esc: [6]u8 = undefined;
                    const txt = std.fmt.bufPrint(&esc, "\\u{x:0>4}", .{ch}) catch continue;
                    try out.appendSlice(gpa, txt);
                } else {
                    try out.append(gpa, ch);
                }
            },
        }
    }
    try out.append(gpa, '"');
}

// --- Windows DPAPI & %APPDATA%\CobiControl\auth.dat storage ---

const DATA_BLOB = extern struct {
    cbData: u32 = 0,
    pbData: ?[*]u8 = null,
};

extern "crypt32" fn CryptProtectData(
    pDataIn: *const DATA_BLOB,
    szDataDescr: ?[*:0]const u16,
    pOptionalEntropy: ?*const DATA_BLOB,
    pvReserved: ?*anyopaque,
    pPromptStruct: ?*anyopaque,
    dwFlags: u32,
    pDataOut: *DATA_BLOB,
) callconv(.winapi) i32;

extern "crypt32" fn CryptUnprotectData(
    pDataIn: *const DATA_BLOB,
    ppszDataDescr: ?*?[*:0]u16,
    pOptionalEntropy: ?*const DATA_BLOB,
    pvReserved: ?*anyopaque,
    pPromptStruct: ?*anyopaque,
    dwFlags: u32,
    pDataOut: *DATA_BLOB,
) callconv(.winapi) i32;

extern "kernel32" fn LocalFree(hMem: ?*anyopaque) callconv(.winapi) ?*anyopaque;
extern "kernel32" fn GetEnvironmentVariableW(name: [*:0]const u16, buf: [*]u16, size: u32) callconv(.winapi) u32;
extern "kernel32" fn CreateDirectoryW(path: [*:0]const u16, sa: ?*anyopaque) callconv(.winapi) i32;
extern "kernel32" fn CreateFileW(
    name: [*:0]const u16,
    access: u32,
    share: u32,
    sa: ?*anyopaque,
    disp: u32,
    flags: u32,
    tmpl: ?*anyopaque,
) callconv(.winapi) ?*anyopaque;
extern "kernel32" fn ReadFile(h: ?*anyopaque, buf: [*]u8, to_read: u32, read: *u32, ov: ?*anyopaque) callconv(.winapi) i32;
extern "kernel32" fn WriteFile(h: ?*anyopaque, buf: [*]const u8, to_write: u32, written: *u32, ov: ?*anyopaque) callconv(.winapi) i32;
extern "kernel32" fn CloseHandle(h: ?*anyopaque) callconv(.winapi) i32;
extern "kernel32" fn DeleteFileW(path: [*:0]const u16) callconv(.winapi) i32;

const invalid_handle: ?*anyopaque = @ptrFromInt(std.math.maxInt(usize));

pub fn dpapiProtect(gpa: std.mem.Allocator, plain: []const u8) ![]u8 {
    if (builtin.os.tag != .windows) return error.UnsupportedPlatform;
    const in_blob: DATA_BLOB = .{
        .cbData = @intCast(plain.len),
        .pbData = @constCast(plain.ptr),
    };
    var out_blob: DATA_BLOB = .{};
    const CRYPTPROTECT_UI_FORBIDDEN: u32 = 0x1;
    if (CryptProtectData(&in_blob, null, null, null, null, CRYPTPROTECT_UI_FORBIDDEN, &out_blob) == 0) {
        return error.DpapiProtectFailed;
    }
    defer _ = LocalFree(@ptrCast(out_blob.pbData));
    const ptr = out_blob.pbData orelse return error.DpapiProtectFailed;
    return try gpa.dupe(u8, ptr[0..out_blob.cbData]);
}

pub fn dpapiUnprotect(gpa: std.mem.Allocator, cipher: []const u8) ![]u8 {
    if (builtin.os.tag != .windows) return error.UnsupportedPlatform;
    const in_blob: DATA_BLOB = .{
        .cbData = @intCast(cipher.len),
        .pbData = @constCast(cipher.ptr),
    };
    var out_blob: DATA_BLOB = .{};
    const CRYPTPROTECT_UI_FORBIDDEN: u32 = 0x1;
    if (CryptUnprotectData(&in_blob, null, null, null, null, CRYPTPROTECT_UI_FORBIDDEN, &out_blob) == 0) {
        return error.DpapiUnprotectFailed;
    }
    defer _ = LocalFree(@ptrCast(out_blob.pbData));
    const ptr = out_blob.pbData orelse return error.DpapiUnprotectFailed;
    const result = try gpa.dupe(u8, ptr[0..out_blob.cbData]);
    @memset(ptr[0..out_blob.cbData], 0);
    return result;
}

fn getAuthPathW(dir_buf: *[512]u16, file_buf: *[512]u16) ?struct { dir: [*:0]const u16, file: [*:0]const u16 } {
    if (builtin.os.tag != .windows) return null;
    const env_name = std.unicode.utf8ToUtf16LeStringLiteral("APPDATA");
    const n = GetEnvironmentVariableW(env_name, dir_buf, 460);
    if (n == 0 or n >= 460) return null;

    const sub = std.unicode.utf8ToUtf16LeStringLiteral("\\CobiControl");
    @memcpy(dir_buf[n .. n + sub.len], sub);
    const dir_len = n + sub.len;
    dir_buf[dir_len] = 0;

    @memcpy(file_buf[0..dir_len], dir_buf[0..dir_len]);
    const fname = std.unicode.utf8ToUtf16LeStringLiteral("\\auth.dat");
    @memcpy(file_buf[dir_len .. dir_len + fname.len], fname);
    file_buf[dir_len + fname.len] = 0;

    return .{
        .dir = @ptrCast(dir_buf),
        .file = @ptrCast(file_buf),
    };
}

/// Encrypts and saves admin credentials to %APPDATA%\CobiControl\auth.dat using Windows DPAPI.
pub fn save(gpa: std.mem.Allocator, email: []const u8, password: []const u8, token: []const u8) !void {
    if (builtin.os.tag != .windows) return;
    var dir_buf: [512]u16 = undefined;
    var file_buf: [512]u16 = undefined;
    const paths = getAuthPathW(&dir_buf, &file_buf) orelse return error.AppDataNotFound;
    _ = CreateDirectoryW(paths.dir, null);

    const plain = try serializeCreds(gpa, email, password, token);
    defer {
        @memset(plain, 0);
        gpa.free(plain);
    }
    const cipher = try dpapiProtect(gpa, plain);
    defer gpa.free(cipher);

    const GENERIC_WRITE: u32 = 0x40000000;
    const CREATE_ALWAYS: u32 = 2;
    const FILE_ATTRIBUTE_NORMAL: u32 = 0x80;
    const h = CreateFileW(paths.file, GENERIC_WRITE, 0, null, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, null);
    if (h == null or h == invalid_handle) return error.WriteFailed;
    defer _ = CloseHandle(h);

    var written: u32 = 0;
    if (WriteFile(h, cipher.ptr, @intCast(cipher.len), &written, null) == 0 or written != cipher.len) {
        return error.WriteFailed;
    }
}

/// Loads and decrypts saved admin credentials from %APPDATA%\CobiControl\auth.dat.
pub fn load(gpa: std.mem.Allocator) ?SavedCreds {
    if (builtin.os.tag != .windows) return null;
    var dir_buf: [512]u16 = undefined;
    var file_buf: [512]u16 = undefined;
    const paths = getAuthPathW(&dir_buf, &file_buf) orelse return null;

    const GENERIC_READ: u32 = 0x80000000;
    const FILE_SHARE_READ: u32 = 0x00000001;
    const OPEN_EXISTING: u32 = 3;
    const FILE_ATTRIBUTE_NORMAL: u32 = 0x80;
    const h = CreateFileW(paths.file, GENERIC_READ, FILE_SHARE_READ, null, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, null);
    if (h == null or h == invalid_handle) return null;
    defer _ = CloseHandle(h);

    var cipher: std.ArrayList(u8) = .empty;
    defer cipher.deinit(gpa);
    var chunk: [2048]u8 = undefined;
    var bytes_read: u32 = 0;
    while (ReadFile(h, &chunk, chunk.len, &bytes_read, null) != 0 and bytes_read > 0) {
        cipher.appendSlice(gpa, chunk[0..bytes_read]) catch return null;
        if (cipher.items.len > 64 * 1024) return null;
    }
    if (cipher.items.len == 0) return null;

    const plain = dpapiUnprotect(gpa, cipher.items) catch return null;
    defer {
        @memset(plain, 0);
        gpa.free(plain);
    }
    return parseCreds(gpa, plain) catch null;
}

/// Deletes %APPDATA%\CobiControl\auth.dat (used on logout / clear saved account).
pub fn clear() void {
    if (builtin.os.tag != .windows) return;
    var dir_buf: [512]u16 = undefined;
    var file_buf: [512]u16 = undefined;
    const paths = getAuthPathW(&dir_buf, &file_buf) orelse return;
    _ = DeleteFileW(paths.file);
}
