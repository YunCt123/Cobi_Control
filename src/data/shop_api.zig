//! Cobi Bread online store data layer: HTTP fetching, JSON parsing, VND formatting.
//! Pure data module — no UI dependencies.
const std = @import("std");
const builtin = @import("builtin");
const http = @import("nanoui").http;

extern "kernel32" fn QueryPerformanceCounter(count: *i64) callconv(.winapi) i32;
extern "kernel32" fn QueryPerformanceFrequency(freq: *i64) callconv(.winapi) i32;

pub const base_url = "https://cobi-bread-be.onrender.com";
pub const products_url = base_url ++ "/products";
pub const categories_url = base_url ++ "/categories";
pub const branches_url = base_url ++ "/branches";

pub const cold_start_timeout_s: f64 = 90.0;
pub const normal_timeout_s: f64 = 15.0;
pub const refresh_interval_s: f64 = 30.0;

pub const Product = struct {
    id: []const u8,
    name: []const u8,
    price: i64,
    category: []const u8,
    is_active: bool,
};

pub const ShopSnapshot = struct {
    arena: std.heap.ArenaAllocator,
    products: []Product = &.{},
    active_product_count: usize = 0,
    category_count: usize = 0,
    branch_count: usize = 0,
    response_ms: u64 = 0,

    pub fn deinit(s: *ShopSnapshot) void {
        s.arena.deinit();
        s.products = &.{};
    }
};

pub const ErrorMsg = struct {
    buf: [160]u8 = undefined,
    len: usize = 0,

    pub fn fromSlice(msg: []const u8) ErrorMsg {
        var out: ErrorMsg = .{};
        const n = @min(msg.len, out.buf.len);
        @memcpy(out.buf[0..n], msg[0..n]);
        out.len = n;
        return out;
    }

    pub fn slice(e: *const ErrorMsg) []const u8 {
        return e.buf[0..e.len];
    }
};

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

/// Formats an integer VND amount with dot thousand separators and ₫ suffix.
/// Example: 25000 -> "25.000₫", 1250000 -> "1.250.000₫".
pub fn formatVnd(buf: []u8, amount: i64) []const u8 {
    var digits_buf: [32]u8 = undefined;
    const neg = amount < 0;
    const abs_val: u64 = @abs(amount);
    const digits = std.fmt.bufPrint(&digits_buf, "{d}", .{abs_val}) catch return "0₫";

    var out_idx: usize = 0;
    if (neg and out_idx < buf.len) {
        buf[out_idx] = '-';
        out_idx += 1;
    }

    for (digits, 0..) |ch, i| {
        const remaining = digits.len - i;
        if (i > 0 and remaining % 3 == 0) {
            if (out_idx < buf.len) {
                buf[out_idx] = '.';
                out_idx += 1;
            }
        }
        if (out_idx < buf.len) {
            buf[out_idx] = ch;
            out_idx += 1;
        }
    }

    const suffix = "₫";
    if (out_idx + suffix.len <= buf.len) {
        @memcpy(buf[out_idx .. out_idx + suffix.len], suffix);
        out_idx += suffix.len;
    }
    return buf[0..out_idx];
}

/// Parses products, categories, and branches JSON payloads into an owned ShopSnapshot.
pub fn parseSnapshot(
    gpa: std.mem.Allocator,
    products_json: []const u8,
    categories_json: []const u8,
    branches_json: []const u8,
    response_ms: u64,
) !ShopSnapshot {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    errdefer arena.deinit();
    const alloc = arena.allocator();

    var scratch_arena: std.heap.ArenaAllocator = .init(gpa);
    defer scratch_arena.deinit();
    const scratch = scratch_arena.allocator();

    // 1. Parse categories -> map id -> name
    const cat_root = try std.json.parseFromSliceLeaky(std.json.Value, scratch, categories_json, .{});
    const cat_items = extractArray(cat_root) orelse return error.InvalidCategoriesJson;

    var cat_map: std.StringHashMapUnmanaged([]const u8) = .empty;
    for (cat_items) |item| {
        if (item != .object) continue;
        const id = getString(item.object, "id") orelse continue;
        const name = getString(item.object, "name") orelse getString(item.object, "displayName") orelse "Khác";
        try cat_map.put(scratch, id, name);
    }

    // 2. Parse branches -> count branches
    const branch_root = try std.json.parseFromSliceLeaky(std.json.Value, scratch, branches_json, .{});
    const branch_items = extractArray(branch_root) orelse return error.InvalidBranchesJson;
    var branch_count: usize = 0;
    for (branch_items) |item| {
        if (item != .object) continue;
        if (getBool(item.object, "isActive") orelse true) {
            branch_count += 1;
        }
    }

    // 3. Parse products
    const prod_root = try std.json.parseFromSliceLeaky(std.json.Value, scratch, products_json, .{});
    const prod_items = extractArray(prod_root) orelse return error.InvalidProductsJson;

    var products: std.ArrayList(Product) = .empty;
    var active_count: usize = 0;
    for (prod_items, 0..) |item, idx| {
        if (item != .object) continue;
        const obj = item.object;
        const is_active = getBool(obj, "isActive") orelse true;
        if (is_active) active_count += 1;

        const raw_id = getString(obj, "id") orelse getString(obj, "sku");
        const id = if (raw_id) |s| try alloc.dupe(u8, s) else try std.fmt.allocPrint(alloc, "p-{d}", .{idx});
        const name = try alloc.dupe(u8, getString(obj, "name") orelse getString(obj, "displayName") orelse "Sản phẩm");
        const price = getInt(obj, "price") orelse 0;

        var cat_name: []const u8 = "Khác";
        if (obj.get("category")) |cat_val| {
            if (cat_val == .object) {
                if (getString(cat_val.object, "name") orelse getString(cat_val.object, "displayName")) |cn| {
                    cat_name = cn;
                }
            }
        }
        if (std.mem.eql(u8, cat_name, "Khác")) {
            if (getString(obj, "categoryId")) |cid| {
                if (cat_map.get(cid)) |cn| cat_name = cn;
            }
        }

        try products.append(alloc, .{
            .id = id,
            .name = name,
            .price = price,
            .category = try alloc.dupe(u8, cat_name),
            .is_active = is_active,
        });
    }

    return .{
        .arena = arena,
        .products = try products.toOwnedSlice(alloc),
        .active_product_count = active_count,
        .category_count = cat_items.len,
        .branch_count = branch_count,
        .response_ms = response_ms,
    };
}

fn extractArray(val: std.json.Value) ?[]const std.json.Value {
    return switch (val) {
        .array => |arr| arr.items,
        .object => |obj| blk: {
            const data = obj.get("data") orelse break :blk null;
            break :blk if (data == .array) data.array.items else null;
        },
        else => null,
    };
}

fn getString(obj: std.json.ObjectMap, key: []const u8) ?[]const u8 {
    const val = obj.get(key) orelse return null;
    return if (val == .string) val.string else null;
}

fn getBool(obj: std.json.ObjectMap, key: []const u8) ?bool {
    const val = obj.get(key) orelse return null;
    return if (val == .bool) val.bool else null;
}

fn getInt(obj: std.json.ObjectMap, key: []const u8) ?i64 {
    const val = obj.get(key) orelse return null;
    return switch (val) {
        .integer => |n| n,
        .float => |f| @intFromFloat(@round(f)),
        .number_string => |s| std.fmt.parseInt(i64, s, 10) catch null,
        else => null,
    };
}

pub const WakeFn = *const fn (?*anyopaque) void;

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
        wake_fn: ?WakeFn,
        wake_ctx: ?*anyopaque,
        state: std.atomic.Value(u8) = .init(state_running),
        result: FetchResult = .{ .err = .{} },
    };

    pub fn init(gpa: std.mem.Allocator) Fetcher {
        return .{ .gpa = gpa };
    }

    pub fn isBusy(f: *const Fetcher) bool {
        return f.job != null;
    }

    pub fn start(f: *Fetcher, is_cold_start: bool, wake_fn: ?WakeFn, wake_ctx: ?*anyopaque) bool {
        if (f.job != null) return false;
        const job = f.gpa.create(Job) catch return false;
        job.* = .{
            .gpa = f.gpa,
            .timeout_s = if (is_cold_start) cold_start_timeout_s else normal_timeout_s,
            .wake_fn = wake_fn,
            .wake_ctx = wake_ctx,
        };
        const thread = std.Thread.spawn(.{}, workerMain, .{job}) catch {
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
            f.gpa.destroy(job);
        }
    }

    fn workerMain(job: *Job) void {
        job.result = fetchSync(job.gpa, job.timeout_s);
        if (job.state.cmpxchgStrong(state_running, state_ready, .acq_rel, .acquire)) |_| {
            // App already deinitialized while worker was running.
            var res = job.result;
            res.deinit();
            job.gpa.destroy(job);
            return;
        }
        if (job.wake_fn) |wake| wake(job.wake_ctx);
    }
};

fn fetchSync(gpa: std.mem.Allocator, timeout_s: f64) FetchResult {
    const t0 = monotonicSeconds();

    var prod_res = http.send(gpa, .{ .url = products_url, .timeout = timeout_s });
    defer prod_res.deinit();
    if (prod_res.status() != 200) {
        return .{ .err = formatHttpError("Không tải được sản phẩm", prod_res.status(), prod_res.err()) };
    }

    // Once the first request wakes the backend, remaining calls use normal timeout.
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
    const snap = parseSnapshot(gpa, prod_res.body(), cat_res.body(), branch_res.body(), elapsed_ms) catch {
        return .{ .err = ErrorMsg.fromSlice("Dữ liệu phản hồi từ server không hợp lệ") };
    };
    return .{ .ok = snap };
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
