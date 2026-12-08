//! Persistent 7-day uptime log (JSON lines) & 24h uptime summary calculator.
//! Pure data module — no UI dependencies.
const std = @import("std");
const builtin = @import("builtin");

pub const max_history_bars: usize = 20;
pub const retention_seconds: i64 = 7 * 24 * 3600;
pub const window_24h_seconds: i64 = 24 * 3600;
pub const slow_threshold_ms: u64 = 2000;

pub const ServiceId = enum(usize) {
    backend = 0,
    website = 1,
    n8n = 2,
    docker_n8n = 3,
    docker_postgres = 4,
    docker_adminer = 5,

    pub const count = 6;

    pub fn key(id: ServiceId) []const u8 {
        return switch (id) {
            .backend => "backend",
            .website => "website",
            .n8n => "n8n",
            .docker_n8n => "docker_n8n",
            .docker_postgres => "docker_postgres",
            .docker_adminer => "docker_adminer",
        };
    }

    pub fn displayName(id: ServiceId) []const u8 {
        return switch (id) {
            .backend => "Backend Render",
            .website => "Website bán hàng",
            .n8n => "n8n (thông báo đơn)",
            .docker_n8n => "Docker · cobi_n8n",
            .docker_postgres => "Docker · cobi_postgres",
            .docker_adminer => "Docker · cobi_adminer",
        };
    }

    pub const all = [_]ServiceId{
        .backend,
        .website,
        .n8n,
        .docker_n8n,
        .docker_postgres,
        .docker_adminer,
    };

    pub fn fromKey(s: []const u8) ?ServiceId {
        for (all) |id| {
            if (std.mem.eql(u8, id.key(), s)) return id;
        }
        return null;
    }
};

pub const CheckState = enum {
    unknown,
    ok,
    slow,
    down,
    off,

    pub fn key(st: CheckState) []const u8 {
        return switch (st) {
            .unknown => "unknown",
            .ok => "ok",
            .slow => "slow",
            .down => "down",
            .off => "off",
        };
    }

    pub fn fromKey(s: []const u8) CheckState {
        if (std.mem.eql(u8, s, "ok")) return .ok;
        if (std.mem.eql(u8, s, "slow")) return .slow;
        if (std.mem.eql(u8, s, "down")) return .down;
        if (std.mem.eql(u8, s, "off")) return .off;
        return .unknown;
    }

    pub fn label(st: CheckState) []const u8 {
        return switch (st) {
            .unknown => "Chờ kiểm tra",
            .ok => "Tốt",
            .slow => "Chậm",
            .down => "Sự cố",
            .off => "Chưa bật",
        };
    }
};

pub const LogEntry = struct {
    ts: i64,
    service: ServiceId,
    state: CheckState,
    ms: u64,
};

pub const ServiceSummary = struct {
    id: ServiceId,
    last_state: CheckState = .unknown,
    last_ms: u64 = 0,
    uptime_24h_pct: f32 = 100.0,
    samples_24h: u32 = 0,
    history: [max_history_bars]CheckState = @splat(.unknown),
    history_len: usize = 0,
};

pub const UptimeSummary = struct {
    services: [ServiceId.count]ServiceSummary = .{
        .{ .id = .backend },
        .{ .id = .website },
        .{ .id = .n8n },
        .{ .id = .docker_n8n },
        .{ .id = .docker_postgres },
        .{ .id = .docker_adminer },
    },
    overall_24h_pct: f32 = 100.0,
    has_incident: bool = false,
    has_any_data: bool = false,
};

/// Classifies an HTTP probe into ok (< 2000ms & 2xx), slow (>= 2000ms & 2xx, incl. cold start), or down.
pub fn classifyHttp(status: u16, elapsed_ms: u64) CheckState {
    if (status >= 200 and status < 300) {
        return if (elapsed_ms >= slow_threshold_ms) .slow else .ok;
    }
    return .down;
}

/// Parses a single JSONL line: `{"ts":1733630000,"svc":"backend","st":"ok","ms":420}`
pub fn parseLogLine(line: []const u8) ?LogEntry {
    const trimmed = std.mem.trim(u8, line, " \t\r\n");
    if (trimmed.len < 2 or trimmed[0] != '{') return null;

    var buf: [4096]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&buf);
    const val = std.json.parseFromSliceLeaky(std.json.Value, fba.allocator(), trimmed, .{}) catch return null;
    if (val != .object) return null;
    const obj = val.object;

    const ts_val = obj.get("ts") orelse return null;
    const ts: i64 = switch (ts_val) {
        .integer => |n| n,
        else => return null,
    };

    const svc_val = obj.get("svc") orelse return null;
    const svc = if (svc_val == .string) ServiceId.fromKey(svc_val.string) orelse return null else return null;

    const st_val = obj.get("st") orelse return null;
    const st = if (st_val == .string) CheckState.fromKey(st_val.string) else return null;

    const ms_val = obj.get("ms") orelse return null;
    const ms: u64 = switch (ms_val) {
        .integer => |n| if (n >= 0) @intCast(n) else 0,
        else => 0,
    };

    return .{ .ts = ts, .service = svc, .state = st, .ms = ms };
}

/// Formats one LogEntry as a single JSON line (without trailing newline).
pub fn formatLogLine(buf: []u8, entry: LogEntry) []const u8 {
    return std.fmt.bufPrint(buf, "{{\"ts\":{d},\"svc\":\"{s}\",\"st\":\"{s}\",\"ms\":{d}}}", .{
        entry.ts,
        entry.service.key(),
        entry.state.key(),
        entry.ms,
    }) catch "";
}

/// Computes per-service 24h uptime %, history bar strip, and overall status from JSONL text.
pub fn summarizeLog(jsonl: []const u8, now_ts: i64) UptimeSummary {
    var out: UptimeSummary = .{};
    const cutoff_24h = now_ts - window_24h_seconds;

    var ok_counts: [ServiceId.count]u32 = @splat(0);
    var total_counts: [ServiceId.count]u32 = @splat(0);

    var lines = std.mem.splitScalar(u8, jsonl, '\n');
    while (lines.next()) |line| {
        const e = parseLogLine(line) orelse continue;
        if (e.ts < now_ts - retention_seconds) continue;

        const idx = @backingInt(e.service);
        var svc = &out.services[idx];
        svc.last_state = e.state;
        svc.last_ms = e.ms;
        out.has_any_data = true;

        // Push into sliding history window (most recent at the right).
        if (svc.history_len < max_history_bars) {
            svc.history[svc.history_len] = e.state;
            svc.history_len += 1;
        } else {
            std.mem.copyForwards(CheckState, svc.history[0 .. max_history_bars - 1], svc.history[1..max_history_bars]);
            svc.history[max_history_bars - 1] = e.state;
        }

        if (e.ts >= cutoff_24h and e.state != .off and e.state != .unknown) {
            total_counts[idx] += 1;
            if (e.state == .ok or e.state == .slow) ok_counts[idx] += 1;
        }
    }

    var all_ok: u32 = 0;
    var all_total: u32 = 0;
    for (&out.services, 0..) |*svc, i| {
        svc.samples_24h = total_counts[i];
        if (total_counts[i] > 0) {
            svc.uptime_24h_pct = @as(f32, @floatFromInt(ok_counts[i])) * 100.0 / @as(f32, @floatFromInt(total_counts[i]));
            all_ok += ok_counts[i];
            all_total += total_counts[i];
        }
        if (svc.last_state == .down) out.has_incident = true;
    }

    if (all_total > 0) {
        out.overall_24h_pct = @as(f32, @floatFromInt(all_ok)) * 100.0 / @as(f32, @floatFromInt(all_total));
    }
    return out;
}

/// Returns current Unix epoch timestamp in seconds (Windows FILETIME -> Unix epoch).
pub fn unixTimestampNow() i64 {
    if (builtin.os.tag == .windows) {
        var ft: FILETIME = .{};
        GetSystemTimeAsFileTime(&ft);
        const ticks: u64 = (@as(u64, ft.dwHighDateTime) << 32) | @as(u64, ft.dwLowDateTime);
        const windows_to_unix_100ns: u64 = 11644473600 * 10_000_000;
        if (ticks <= windows_to_unix_100ns) return 0;
        return @intCast((ticks - windows_to_unix_100ns) / 10_000_000);
    }
    var ts: std.c.timespec = undefined;
    _ = std.c.clock_gettime(.REALTIME, &ts);
    return @intCast(ts.sec);
}

// --- Persistent %APPDATA%\CobiControl\uptime-log.jsonl storage ---

const FILETIME = extern struct {
    dwLowDateTime: u32 = 0,
    dwHighDateTime: u32 = 0,
};

extern "kernel32" fn GetSystemTimeAsFileTime(ft: *FILETIME) callconv(.winapi) void;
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

const invalid_handle: ?*anyopaque = @ptrFromInt(std.math.maxInt(usize));

fn getLogPathW(dir_buf: *[512]u16, file_buf: *[512]u16) ?struct { dir: [*:0]const u16, file: [*:0]const u16 } {
    if (builtin.os.tag != .windows) return null;
    const env_name = std.unicode.utf8ToUtf16LeStringLiteral("APPDATA");
    const n = GetEnvironmentVariableW(env_name, dir_buf, 440);
    if (n == 0 or n >= 440) return null;

    const sub = std.unicode.utf8ToUtf16LeStringLiteral("\\CobiControl");
    @memcpy(dir_buf[n .. n + sub.len], sub);
    const dir_len = n + sub.len;
    dir_buf[dir_len] = 0;

    @memcpy(file_buf[0..dir_len], dir_buf[0..dir_len]);
    const fname = std.unicode.utf8ToUtf16LeStringLiteral("\\uptime-log.jsonl");
    @memcpy(file_buf[dir_len .. dir_len + fname.len], fname);
    file_buf[dir_len + fname.len] = 0;

    return .{ .dir = @ptrCast(dir_buf), .file = @ptrCast(file_buf) };
}

fn readExistingLog(gpa: std.mem.Allocator, path: [*:0]const u16) []u8 {
    const GENERIC_READ: u32 = 0x80000000;
    const FILE_SHARE_READ: u32 = 0x00000001;
    const OPEN_EXISTING: u32 = 3;
    const FILE_ATTRIBUTE_NORMAL: u32 = 0x80;
    const h = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ, null, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, null);
    if (h == null or h == invalid_handle) return &.{};
    defer _ = CloseHandle(h);

    var data: std.ArrayList(u8) = .empty;
    var chunk: [4096]u8 = undefined;
    var bytes_read: u32 = 0;
    while (ReadFile(h, &chunk, chunk.len, &bytes_read, null) != 0 and bytes_read > 0) {
        data.appendSlice(gpa, chunk[0..bytes_read]) catch break;
        if (data.items.len >= 2 * 1024 * 1024) break;
    }
    return data.toOwnedSlice(gpa) catch &.{};
}

/// Loads persisted 7-day uptime log and returns current UptimeSummary.
pub fn loadSummary(gpa: std.mem.Allocator) UptimeSummary {
    if (builtin.os.tag != .windows) return .{};
    var dir_buf: [512]u16 = undefined;
    var file_buf: [512]u16 = undefined;
    const paths = getLogPathW(&dir_buf, &file_buf) orelse return .{};
    const existing = readExistingLog(gpa, paths.file);
    defer if (existing.len > 0) gpa.free(existing);
    return summarizeLog(existing, unixTimestampNow());
}

/// Appends new entries, prunes entries older than 7 days, rewrites file, and returns updated UptimeSummary.
pub fn appendAndSummarize(gpa: std.mem.Allocator, entries: []const LogEntry) UptimeSummary {
    const now_ts = unixTimestampNow();
    if (builtin.os.tag != .windows) return .{};
    var dir_buf: [512]u16 = undefined;
    var file_buf: [512]u16 = undefined;
    const paths = getLogPathW(&dir_buf, &file_buf) orelse return .{};
    _ = CreateDirectoryW(paths.dir, null);

    const existing = readExistingLog(gpa, paths.file);
    defer if (existing.len > 0) gpa.free(existing);

    const cutoff = now_ts - retention_seconds;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);

    // Keep only non-expired existing lines (<= 7 days).
    var lines = std.mem.splitScalar(u8, existing, '\n');
    while (lines.next()) |line| {
        const e = parseLogLine(line) orelse continue;
        if (e.ts < cutoff) continue;
        out.appendSlice(gpa, std.mem.trim(u8, line, " \t\r")) catch break;
        out.append(gpa, '\n') catch break;
    }

    // Append new entries.
    var line_buf: [160]u8 = undefined;
    for (entries) |e| {
        const formatted = formatLogLine(&line_buf, e);
        if (formatted.len > 0) {
            out.appendSlice(gpa, formatted) catch break;
            out.append(gpa, '\n') catch break;
        }
    }

    // Persist atomically-enough by overwriting cleanly.
    const GENERIC_WRITE: u32 = 0x40000000;
    const CREATE_ALWAYS: u32 = 2;
    const FILE_ATTRIBUTE_NORMAL: u32 = 0x80;
    const h = CreateFileW(paths.file, GENERIC_WRITE, 0, null, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, null);
    if (h != null and h != invalid_handle) {
        defer _ = CloseHandle(h);
        var written: u32 = 0;
        _ = WriteFile(h, out.items.ptr, @intCast(out.items.len), &written, null);
    }

    return summarizeLog(out.items, now_ts);
}
