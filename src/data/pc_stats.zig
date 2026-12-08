//! Local Windows machine metrics (CPU, RAM, C: disk), Docker container status,
//! and n8n Funnel health check. Pure data module — no UI dependencies.
const std = @import("std");
const builtin = @import("builtin");
const http = @import("nanoui").http;

pub const n8n_url = "https://yunpc.tail0842c0.ts.net";
pub const n8n_timeout_s: f64 = 10.0;
pub const docker_timeout_ms: u32 = 5000;
pub const refresh_interval_s: f64 = 5.0;

pub const expected_containers = [_][]const u8{
    "cobi_n8n",
    "cobi_postgres",
    "cobi_adminer",
};

pub const CpuSample = struct {
    idle: u64 = 0,
    kernel: u64 = 0,
    user: u64 = 0,
    valid: bool = false,
};

pub const ContainerInfo = struct {
    name: []const u8,
    running: bool = false,
    status_buf: [64]u8 = undefined,
    status_len: usize = 0,

    pub fn statusText(c: *const ContainerInfo) []const u8 {
        if (c.status_len == 0) return if (c.running) "Up" else "Không chạy";
        return c.status_buf[0..c.status_len];
    }

    pub fn setStatus(c: *ContainerInfo, s: []const u8) void {
        const n = @min(s.len, c.status_buf.len);
        @memcpy(c.status_buf[0..n], s[0..n]);
        c.status_len = n;
    }
};

pub const DockerStatus = struct {
    daemon_running: bool = false,
    containers: [expected_containers.len]ContainerInfo = .{
        .{ .name = expected_containers[0] },
        .{ .name = expected_containers[1] },
        .{ .name = expected_containers[2] },
    },
};

pub const PcSnapshot = struct {
    cpu_percent: f32 = 0,
    ram_used_bytes: u64 = 0,
    ram_total_bytes: u64 = 0,
    disk_free_bytes: u64 = 0,
    disk_total_bytes: u64 = 0,
    docker: DockerStatus = .{},
    n8n_online: bool = false,
    n8n_response_ms: u64 = 0,
    n8n_http_status: u16 = 0,
    cpu_sample: CpuSample = .{},

    pub fn ramPercent(s: *const PcSnapshot) f32 {
        if (s.ram_total_bytes == 0) return 0;
        return @floatCast(std.math.clamp(
            @as(f64, @floatFromInt(s.ram_used_bytes)) * 100.0 / @as(f64, @floatFromInt(s.ram_total_bytes)),
            0.0,
            100.0,
        ));
    }

    pub fn diskUsedPercent(s: *const PcSnapshot) f32 {
        if (s.disk_total_bytes == 0) return 0;
        const used = s.disk_total_bytes -| s.disk_free_bytes;
        return @floatCast(std.math.clamp(
            @as(f64, @floatFromInt(used)) * 100.0 / @as(f64, @floatFromInt(s.disk_total_bytes)),
            0.0,
            100.0,
        ));
    }
};

/// Computes CPU usage percentage (0..100) from two consecutive Windows GetSystemTimes samples.
/// Note: in Windows API, `kernel` includes `idle`.
pub fn computeCpuPercent(prev: CpuSample, curr: CpuSample) f32 {
    if (!prev.valid or !curr.valid) return 0;
    const idle_delta = curr.idle -| prev.idle;
    const kernel_delta = curr.kernel -| prev.kernel;
    const user_delta = curr.user -| prev.user;
    const total_delta = kernel_delta +| user_delta;
    if (total_delta == 0) return 0;
    const busy_delta = total_delta -| idle_delta;
    const pct = @as(f64, @floatFromInt(busy_delta)) * 100.0 / @as(f64, @floatFromInt(total_delta));
    return @floatCast(std.math.clamp(pct, 0.0, 100.0));
}

/// Parses output of `docker ps --format "{{.Names}}|{{.Status}}"` into DockerStatus.
pub fn parseDockerPs(output: []const u8) DockerStatus {
    var status: DockerStatus = .{ .daemon_running = true };
    var lines = std.mem.splitScalar(u8, output, '\n');
    while (lines.next()) |raw_line| {
        const line = std.mem.trim(u8, raw_line, " \t\r");
        if (line.len == 0) continue;
        const sep = std.mem.indexOfScalar(u8, line, '|') orelse continue;
        const name = std.mem.trim(u8, line[0..sep], " \t");
        const st = std.mem.trim(u8, line[sep + 1 ..], " \t");

        for (&status.containers) |*c| {
            if (std.mem.eql(u8, c.name, name)) {
                c.running = std.ascii.startsWithIgnoreCase(st, "up");
                c.setStatus(st);
                break;
            }
        }
    }
    return status;
}

/// Formats bytes into GiB with one decimal place (e.g. "16.0 GB").
pub fn formatGb(buf: []u8, bytes: u64) []const u8 {
    const gb = @as(f64, @floatFromInt(bytes)) / (1024.0 * 1024.0 * 1024.0);
    return std.fmt.bufPrint(buf, "{d:.1} GB", .{gb}) catch "0.0 GB";
}

/// Background non-blocking fetcher with race-free atomic handoff.
pub const Fetcher = struct {
    gpa: std.mem.Allocator,
    job: ?*Job = null,

    const state_running: u8 = 0;
    const state_ready: u8 = 1;
    const state_orphaned: u8 = 2;

    const Job = struct {
        gpa: std.mem.Allocator,
        prev_cpu: CpuSample,
        state: std.atomic.Value(u8) = .init(state_running),
        result: PcSnapshot = .{},
    };

    pub fn init(gpa: std.mem.Allocator) Fetcher {
        return .{ .gpa = gpa };
    }

    pub fn isBusy(f: *const Fetcher) bool {
        return f.job != null;
    }

    pub fn start(f: *Fetcher, prev_cpu: CpuSample) bool {
        if (f.job != null) return false;
        const job = f.gpa.create(Job) catch return false;
        job.* = .{
            .gpa = f.gpa,
            .prev_cpu = prev_cpu,
        };
        const thread = std.Thread.spawn(.{}, workerMain, .{job}) catch {
            f.gpa.destroy(job);
            return false;
        };
        thread.detach();
        f.job = job;
        return true;
    }

    pub fn poll(f: *Fetcher) ?PcSnapshot {
        const job = f.job orelse return null;
        if (job.state.load(.acquire) != state_ready) return null;
        const snap = job.result;
        f.gpa.destroy(job);
        f.job = null;
        return snap;
    }

    pub fn deinit(f: *Fetcher) void {
        const job = f.job orelse return;
        f.job = null;
        if (job.state.swap(state_orphaned, .acq_rel) == state_ready) {
            f.gpa.destroy(job);
        }
    }

    fn workerMain(job: *Job) void {
        job.result = collectSync(job.gpa, job.prev_cpu);
        if (job.state.cmpxchgStrong(state_running, state_ready, .acq_rel, .acquire)) |_| {
            job.gpa.destroy(job);
        }
    }
};

fn collectSync(gpa: std.mem.Allocator, prev_cpu: CpuSample) PcSnapshot {
    var snap: PcSnapshot = .{};

    // 1. CPU sample (if no previous sample yet, sample twice with a short sleep)
    var first = prev_cpu;
    if (!first.valid) {
        first = readCpuSample();
        if (builtin.os.tag == .windows) Sleep(120);
    }
    const curr = readCpuSample();
    snap.cpu_sample = curr;
    snap.cpu_percent = computeCpuPercent(first, curr);

    // 2. RAM
    const mem = readMemory();
    snap.ram_used_bytes = mem.used;
    snap.ram_total_bytes = mem.total;

    // 3. Disk C:
    const disk = readDiskC();
    snap.disk_free_bytes = disk.free;
    snap.disk_total_bytes = disk.total;

    // 4. Docker containers (5s timeout, hidden window)
    snap.docker = queryDocker(gpa);

    // 5. n8n health check (10s timeout)
    const t0 = monotonicSeconds();
    var res = http.send(gpa, .{ .url = n8n_url, .timeout = n8n_timeout_s });
    defer res.deinit();
    snap.n8n_http_status = res.status();
    snap.n8n_response_ms = @intFromFloat(@max(1.0, (monotonicSeconds() - t0) * 1000.0));
    snap.n8n_online = (res.status() == 200);

    return snap;
}

// --- Windows API bindings & helpers ---

const FILETIME = extern struct {
    dwLowDateTime: u32 = 0,
    dwHighDateTime: u32 = 0,

    fn toU64(ft: FILETIME) u64 {
        return (@as(u64, ft.dwHighDateTime) << 32) | @as(u64, ft.dwLowDateTime);
    }
};

const MEMORYSTATUSEX = extern struct {
    dwLength: u32 = @sizeOf(MEMORYSTATUSEX),
    dwMemoryLoad: u32 = 0,
    ullTotalPhys: u64 = 0,
    ullAvailPhys: u64 = 0,
    ullTotalPageFile: u64 = 0,
    ullAvailPageFile: u64 = 0,
    ullTotalVirtual: u64 = 0,
    ullAvailVirtual: u64 = 0,
    ullAvailExtendedVirtual: u64 = 0,
};

const SECURITY_ATTRIBUTES = extern struct {
    nLength: u32 = @sizeOf(SECURITY_ATTRIBUTES),
    lpSecurityDescriptor: ?*anyopaque = null,
    bInheritHandle: i32 = 1,
};

const STARTUPINFOW = extern struct {
    cb: u32 = @sizeOf(STARTUPINFOW),
    lpReserved: ?[*:0]u16 = null,
    lpDesktop: ?[*:0]u16 = null,
    lpTitle: ?[*:0]u16 = null,
    dwX: u32 = 0,
    dwY: u32 = 0,
    dwXSize: u32 = 0,
    dwYSize: u32 = 0,
    dwXCountChars: u32 = 0,
    dwYCountChars: u32 = 0,
    dwFillAttribute: u32 = 0,
    dwFlags: u32 = 0,
    wShowWindow: u16 = 0,
    cbReserved2: u16 = 0,
    lpReserved2: ?[*]u8 = null,
    hStdInput: ?*anyopaque = null,
    hStdOutput: ?*anyopaque = null,
    hStdError: ?*anyopaque = null,
};

const PROCESS_INFORMATION = extern struct {
    hProcess: ?*anyopaque = null,
    hThread: ?*anyopaque = null,
    dwProcessId: u32 = 0,
    dwThreadId: u32 = 0,
};

extern "kernel32" fn GetSystemTimes(idle: *FILETIME, kernel: *FILETIME, user: *FILETIME) callconv(.winapi) i32;
extern "kernel32" fn GlobalMemoryStatusEx(buf: *MEMORYSTATUSEX) callconv(.winapi) i32;
extern "kernel32" fn GetDiskFreeSpaceExW(
    dir: [*:0]const u16,
    free_avail: *u64,
    total_bytes: *u64,
    total_free: *u64,
) callconv(.winapi) i32;
extern "kernel32" fn Sleep(dwMilliseconds: u32) callconv(.winapi) void;
extern "kernel32" fn QueryPerformanceCounter(count: *i64) callconv(.winapi) i32;
extern "kernel32" fn QueryPerformanceFrequency(freq: *i64) callconv(.winapi) i32;
extern "kernel32" fn CreatePipe(read_h: *?*anyopaque, write_h: *?*anyopaque, sa: *SECURITY_ATTRIBUTES, size: u32) callconv(.winapi) i32;
extern "kernel32" fn SetHandleInformation(h: ?*anyopaque, mask: u32, flags: u32) callconv(.winapi) i32;
extern "kernel32" fn CreateProcessW(
    app: ?[*:0]const u16,
    cmd: [*:0]u16,
    pa: ?*anyopaque,
    ta: ?*anyopaque,
    inherit: i32,
    flags: u32,
    env: ?*anyopaque,
    cwd: ?[*:0]const u16,
    si: *STARTUPINFOW,
    pi: *PROCESS_INFORMATION,
) callconv(.winapi) i32;
extern "kernel32" fn WaitForSingleObject(h: ?*anyopaque, ms: u32) callconv(.winapi) u32;
extern "kernel32" fn TerminateProcess(h: ?*anyopaque, code: u32) callconv(.winapi) i32;
extern "kernel32" fn GetExitCodeProcess(h: ?*anyopaque, code: *u32) callconv(.winapi) i32;
extern "kernel32" fn ReadFile(h: ?*anyopaque, buf: [*]u8, to_read: u32, read: *u32, overlapped: ?*anyopaque) callconv(.winapi) i32;
extern "kernel32" fn CloseHandle(h: ?*anyopaque) callconv(.winapi) i32;

fn readCpuSample() CpuSample {
    if (builtin.os.tag != .windows) return .{};
    var idle: FILETIME = .{};
    var kernel: FILETIME = .{};
    var user: FILETIME = .{};
    if (GetSystemTimes(&idle, &kernel, &user) == 0) return .{};
    return .{
        .idle = idle.toU64(),
        .kernel = kernel.toU64(),
        .user = user.toU64(),
        .valid = true,
    };
}

fn readMemory() struct { used: u64, total: u64 } {
    if (builtin.os.tag != .windows) return .{ .used = 0, .total = 0 };
    var ms: MEMORYSTATUSEX = .{};
    if (GlobalMemoryStatusEx(&ms) == 0) return .{ .used = 0, .total = 0 };
    return .{
        .used = ms.ullTotalPhys -| ms.ullAvailPhys,
        .total = ms.ullTotalPhys,
    };
}

fn readDiskC() struct { free: u64, total: u64 } {
    if (builtin.os.tag != .windows) return .{ .free = 0, .total = 0 };
    const path = std.unicode.utf8ToUtf16LeStringLiteral("C:\\");
    var free_avail: u64 = 0;
    var total_bytes: u64 = 0;
    var total_free: u64 = 0;
    if (GetDiskFreeSpaceExW(path, &free_avail, &total_bytes, &total_free) == 0) {
        return .{ .free = 0, .total = 0 };
    }
    return .{ .free = free_avail, .total = total_bytes };
}

fn queryDocker(gpa: std.mem.Allocator) DockerStatus {
    if (builtin.os.tag != .windows) return .{ .daemon_running = false };

    const HANDLE_FLAG_INHERIT: u32 = 0x00000001;
    const STARTF_USESTDHANDLES: u32 = 0x00000100;
    const CREATE_NO_WINDOW: u32 = 0x08000000;
    const WAIT_OBJECT_0: u32 = 0x00000000;

    var sa: SECURITY_ATTRIBUTES = .{ .bInheritHandle = 1 };
    var read_pipe: ?*anyopaque = null;
    var write_pipe: ?*anyopaque = null;
    if (CreatePipe(&read_pipe, &write_pipe, &sa, 0) == 0) return .{ .daemon_running = false };
    defer _ = CloseHandle(read_pipe);

    _ = SetHandleInformation(read_pipe, HANDLE_FLAG_INHERIT, 0);

    var si: STARTUPINFOW = .{
        .dwFlags = STARTF_USESTDHANDLES,
        .hStdOutput = write_pipe,
        .hStdError = write_pipe,
    };
    var pi: PROCESS_INFORMATION = .{};

    // CreateProcessW requires a mutable UTF-16 command line buffer.
    const cmd_lit = std.unicode.utf8ToUtf16LeStringLiteral("docker ps --format \"{{.Names}}|{{.Status}}\"");
    var cmd_buf: [128]u16 = @splat(0);
    @memcpy(cmd_buf[0..cmd_lit.len], cmd_lit);

    const ok = CreateProcessW(
        null,
        @ptrCast(&cmd_buf),
        null,
        null,
        1,
        CREATE_NO_WINDOW,
        null,
        null,
        &si,
        &pi,
    );
    // Close our copy of write end immediately so ReadFile reaches EOF when child exits.
    _ = CloseHandle(write_pipe);

    if (ok == 0) return .{ .daemon_running = false };
    defer {
        _ = CloseHandle(pi.hProcess);
        _ = CloseHandle(pi.hThread);
    }

    const wait_res = WaitForSingleObject(pi.hProcess, docker_timeout_ms);
    if (wait_res != WAIT_OBJECT_0) {
        _ = TerminateProcess(pi.hProcess, 1);
        return .{ .daemon_running = false };
    }

    var exit_code: u32 = 1;
    if (GetExitCodeProcess(pi.hProcess, &exit_code) == 0 or exit_code != 0) {
        return .{ .daemon_running = false };
    }

    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    var chunk: [1024]u8 = undefined;
    var bytes_read: u32 = 0;
    while (ReadFile(read_pipe, &chunk, chunk.len, &bytes_read, null) != 0 and bytes_read > 0) {
        out.appendSlice(gpa, chunk[0..bytes_read]) catch break;
        if (out.items.len >= 32 * 1024) break;
    }

    return parseDockerPs(out.items);
}

fn monotonicSeconds() f64 {
    if (builtin.os.tag == .windows) {
        var count: i64 = 0;
        var freq: i64 = 1;
        _ = QueryPerformanceCounter(&count);
        _ = QueryPerformanceFrequency(&freq);
        return @as(f64, @floatFromInt(count)) / @as(f64, @floatFromInt(freq));
    }
    var ts: std.c.timespec = undefined;
    _ = std.c.clock_gettime(.MONOTONIC, &ts);
    return @as(f64, @floatFromInt(ts.sec)) + @as(f64, @floatFromInt(ts.nsec)) / 1e9;
}
