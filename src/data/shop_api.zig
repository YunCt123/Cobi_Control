//! Cobi Bread online store HTTP fetcher with cold-start handling and silent JWT auto-relogin.
//! Pure data module — no UI dependencies. Re-exports types & parsers from shop_parse.zig.
const std = @import("std");
const builtin = @import("builtin");
const http = @import("nanoui").http;
const auth_store = @import("auth_store.zig");
const parse = @import("shop_parse.zig");

pub const AuthState = parse.AuthState;
pub const Product = parse.Product;
pub const Kpis = parse.Kpis;
pub const DailyRevenue = parse.DailyRevenue;
pub const TopProduct = parse.TopProduct;
pub const BranchRev = parse.BranchRev;
pub const CategoryRev = parse.CategoryRev;
pub const RecentOrder = parse.RecentOrder;
pub const AdminOverview = parse.AdminOverview;
pub const ShopSnapshot = parse.ShopSnapshot;
pub const ErrorMsg = parse.ErrorMsg;

pub const formatVnd = parse.formatVnd;
pub const formatGrowth = parse.formatGrowth;
pub const localHhMm = parse.localHhMm;
pub const extractTimeHhMm = parse.extractTimeHhMm;
pub const parseSnapshot = parse.parseSnapshot;
pub const parseAdminOverview = parse.parseAdminOverview;
pub const parseRecentOrders = parse.parseRecentOrders;

extern "kernel32" fn QueryPerformanceCounter(count: *i64) callconv(.winapi) i32;
extern "kernel32" fn QueryPerformanceFrequency(freq: *i64) callconv(.winapi) i32;

pub const base_url = "https://cobi-bread-be.onrender.com";
pub const products_url = base_url ++ "/products";
pub const categories_url = base_url ++ "/categories";
pub const branches_url = base_url ++ "/branches";
pub const orders_url = base_url ++ "/orders?limit=5";

pub const cold_start_timeout_s: f64 = 90.0;
pub const normal_timeout_s: f64 = 15.0;
pub const refresh_interval_s: f64 = 60.0;

pub const FetchResult = union(enum) {
    ok: ShopSnapshot,
    err: ErrorMsg,

    pub fn deinit(r: *FetchResult) void {
        switch (r.*) {
            .ok => |*snap| snap.deinit(),
            .err => {},
        }
    }
};

pub const LoginSubmit = struct {
    email: []const u8,
    password: []const u8,
};

/// Background non-blocking fetcher with race-free atomic handoff.
pub const Fetcher = struct {
    gpa: std.mem.Allocator,
    job: ?*Job = null,

    const state_running: u8 = 0;
    const state_ready: u8 = 1;
    const state_orphaned: u8 = 2;

    const Job = struct {
        gpa: std.mem.Allocator,
        timeout_s: f64,
        days: u16,
        login_email: ?[]u8 = null,
        login_password: ?[]u8 = null,
        state: std.atomic.Value(u8) = .init(state_running),
        result: FetchResult = .{ .err = .{} },

        fn freeLogin(j: *Job) void {
            if (j.login_email) |e| j.gpa.free(e);
            if (j.login_password) |p| {
                @memset(p, 0);
                j.gpa.free(p);
            }
            j.login_email = null;
            j.login_password = null;
        }
    };

    pub fn init(gpa: std.mem.Allocator) Fetcher {
        return .{ .gpa = gpa };
    }

    pub fn isBusy(f: *const Fetcher) bool {
        return f.job != null;
    }

    pub fn start(f: *Fetcher, is_cold_start: bool, days: u16, login_submit: ?LoginSubmit) bool {
        if (f.job != null) return false;
        const job = f.gpa.create(Job) catch return false;
        job.* = .{
            .gpa = f.gpa,
            .timeout_s = if (is_cold_start) cold_start_timeout_s else normal_timeout_s,
            .days = days,
        };
        if (login_submit) |sub| {
            job.login_email = f.gpa.dupe(u8, sub.email) catch {
                f.gpa.destroy(job);
                return false;
            };
            job.login_password = f.gpa.dupe(u8, sub.password) catch {
                job.freeLogin();
                f.gpa.destroy(job);
                return false;
            };
        }
        const thread = std.Thread.spawn(.{}, workerMain, .{job}) catch {
            job.freeLogin();
            f.gpa.destroy(job);
            return false;
        };
        thread.detach();
        f.job = job;
        return true;
    }

    pub fn poll(f: *Fetcher) ?FetchResult {
        const job = f.job orelse return null;
        if (job.state.load(.acquire) != state_ready) return null;
        const res = job.result;
        job.freeLogin();
        f.gpa.destroy(job);
        f.job = null;
        return res;
    }

    pub fn deinit(f: *Fetcher) void {
        const job = f.job orelse return;
        f.job = null;
        if (job.state.swap(state_orphaned, .acq_rel) == state_ready) {
            var res = job.result;
            res.deinit();
            job.freeLogin();
            f.gpa.destroy(job);
        }
    }

    fn workerMain(job: *Job) void {
        job.result = fetchSync(job.gpa, job.timeout_s, job.days, job.login_email, job.login_password);
        if (job.state.cmpxchgStrong(state_running, state_ready, .acq_rel, .acquire)) |_| {
            var res = job.result;
            res.deinit();
            job.freeLogin();
            job.gpa.destroy(job);
        }
    }
};

fn fetchSync(
    gpa: std.mem.Allocator,
    timeout_s: f64,
    days: u16,
    login_email: ?[]const u8,
    login_password: ?[]const u8,
) FetchResult {
    const t0 = monotonicSeconds();

    var prod_res = http.send(gpa, .{ .url = products_url, .timeout = timeout_s });
    defer prod_res.deinit();
    if (prod_res.status() != 200) {
        return .{ .err = formatHttpError("Không tải được sản phẩm", prod_res.status(), prod_res.err()) };
    }

    const rest_timeout = @min(timeout_s, normal_timeout_s);
    var cat_res = http.send(gpa, .{ .url = categories_url, .timeout = rest_timeout });
    defer cat_res.deinit();
    if (cat_res.status() != 200) {
        return .{ .err = formatHttpError("Không tải được danh mục", cat_res.status(), cat_res.err()) };
    }

    var branch_res = http.send(gpa, .{ .url = branches_url, .timeout = rest_timeout });
    defer branch_res.deinit();
    if (branch_res.status() != 200) {
        return .{ .err = formatHttpError("Không tải được chi nhánh", branch_res.status(), branch_res.err()) };
    }

    const elapsed_ms: u64 = @intFromFloat(@max(1.0, (monotonicSeconds() - t0) * 1000.0));
    var snap = parseSnapshot(gpa, prod_res.body(), cat_res.body(), branch_res.body(), elapsed_ms) catch {
        return .{ .err = ErrorMsg.fromSlice("Dữ liệu phản hồi từ server không hợp lệ") };
    };
    snap.days = days;

    var creds: ?auth_store.SavedCreds = null;
    defer if (creds) |*cr| cr.deinit(gpa);

    if (login_email != null and login_password != null) {
        const tok = auth_store.login(gpa, login_email.?, login_password.?, rest_timeout) catch |e| {
            snap.auth_state = if (e == error.InvalidCredentials) .invalid_credentials else .logged_out;
            return .{ .ok = snap };
        };
        auth_store.save(gpa, login_email.?, login_password.?, tok) catch {};
        creds = .{
            .email = gpa.dupe(u8, login_email.?) catch {
                gpa.free(tok);
                return .{ .ok = snap };
            },
            .password = gpa.dupe(u8, login_password.?) catch {
                gpa.free(tok);
                return .{ .ok = snap };
            },
            .token = tok,
        };
    } else {
        creds = auth_store.load(gpa);
    }

    if (creds) |*cr| {
        fetchAdminIntoSnapshot(gpa, &snap, cr, days, rest_timeout);
    }
    return .{ .ok = snap };
}

fn fetchAdminIntoSnapshot(
    gpa: std.mem.Allocator,
    snap: *ShopSnapshot,
    cr: *auth_store.SavedCreds,
    days: u16,
    timeout_s: f64,
) void {
    var url_buf: [128]u8 = undefined;
    // Backend reads ?range=7d|30d|90d (parseRangeDays) — a "days" param is ignored.
    const overview_url = std.fmt.bufPrint(&url_buf, "{s}/analytics/admin-overview?range={d}d", .{ base_url, days }) catch return;

    var attempt: u8 = 0;
    while (attempt < 2) : (attempt += 1) {
        if (cr.token.len == 0) {
            const new_tok = auth_store.login(gpa, cr.email, cr.password, timeout_s) catch |e| {
                if (e == error.InvalidCredentials) snap.auth_state = .invalid_credentials;
                return;
            };
            @memset(cr.token, 0);
            gpa.free(cr.token);
            cr.token = new_tok;
            auth_store.save(gpa, cr.email, cr.password, cr.token) catch {};
        }

        const auth_header = std.fmt.allocPrint(gpa, "Bearer {s}", .{cr.token}) catch return;
        defer gpa.free(auth_header);
        const headers = [_]http.Header{.{ .name = "Authorization", .value = auth_header }};

        var ov_res = http.send(gpa, .{ .url = overview_url, .headers = &headers, .timeout = timeout_s });
        defer ov_res.deinit();

        if (ov_res.status() == 401 and attempt == 0) {
            @memset(cr.token, 0);
            gpa.free(cr.token);
            cr.token = gpa.dupe(u8, "") catch return;
            continue;
        }
        if (ov_res.status() == 401 or ov_res.status() == 403) {
            snap.auth_state = .invalid_credentials;
            return;
        }
        if (ov_res.status() != 200) {
            snap.auth_state = .authenticated;
            return;
        }

        var ord_res = http.send(gpa, .{ .url = orders_url, .headers = &headers, .timeout = timeout_s });
        defer ord_res.deinit();
        const ord_body: ?[]const u8 = if (ord_res.status() == 200) ord_res.body() else null;

        if (parseAdminOverview(snap.arena.allocator(), ov_res.body(), ord_body)) |admin| {
            snap.admin = admin;
            snap.auth_state = .authenticated;
        } else |_| {
            snap.auth_state = .authenticated;
        }
        return;
    }
}

fn formatHttpError(prefix: []const u8, status: u16, err_text: []const u8) ErrorMsg {
    var msg: ErrorMsg = .{};
    const formatted = if (status > 0)
        std.fmt.bufPrint(&msg.buf, "{s} (HTTP {d})", .{ prefix, status })
    else if (err_text.len > 0)
        std.fmt.bufPrint(&msg.buf, "{s} ({s})", .{ prefix, err_text })
    else
        std.fmt.bufPrint(&msg.buf, "{s}", .{prefix});
    msg.len = if (formatted) |s| s.len else |_| 0;
    return msg;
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
