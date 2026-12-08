//! Pure data types, JSON parsers, and VND/growth formatters for Cobi Bread Shop.
//! Zero network or UI dependencies.
const std = @import("std");
const builtin = @import("builtin");

const SYSTEMTIME = extern struct {
    wYear: u16 = 0,
    wMonth: u16 = 0,
    wDayOfWeek: u16 = 0,
    wDay: u16 = 0,
    wHour: u16 = 0,
    wMinute: u16 = 0,
    wSecond: u16 = 0,
    wMilliseconds: u16 = 0,
};

extern "kernel32" fn GetLocalTime(st: *SYSTEMTIME) callconv(.winapi) void;

pub const AuthState = enum {
    logged_out,
    authenticated,
    invalid_credentials,
};

pub const Product = struct {
    id: []const u8,
    name: []const u8,
    price: i64,
    category: []const u8,
    is_active: bool,
};

pub const Kpis = struct {
    total_revenue: i64 = 0,
    revenue_growth: f64 = 0,
    total_orders: i64 = 0,
    orders_growth: f64 = 0,
    aov: i64 = 0,
    conversion_rate: f64 = 0,
    total_visitors: i64 = 0,
    expiring_batches_count: i64 = 0,
    expired_batches_count: i64 = 0,
    pending_orders_count: i64 = 0,
    has_growth: bool = false,
};

pub const DailyRevenue = struct {
    date: []const u8,
    revenue: i64,
    orders: i64,
};

pub const TopProduct = struct {
    name: []const u8,
    sku: []const u8,
    units_sold: i64,
    revenue: i64,
};

pub const BranchRev = struct {
    name: []const u8,
    revenue: i64,
    orders: i64,
};

pub const CategoryRev = struct {
    name: []const u8,
    revenue: i64,
    percentage: f64,
};

pub const RecentOrder = struct {
    id: []const u8,
    code: []const u8,
    status: []const u8,
    total_amount: i64,
    time_hhmm: []const u8,
};

pub const AdminOverview = struct {
    kpis: Kpis = .{},
    daily_revenue: []DailyRevenue = &.{},
    top_products: []TopProduct = &.{},
    branch_comparison: []BranchRev = &.{},
    category_revenue: []CategoryRev = &.{},
    recent_orders: []RecentOrder = &.{},
};

pub const ShopSnapshot = struct {
    arena: std.heap.ArenaAllocator,
    products: []Product = &.{},
    active_product_count: usize = 0,
    category_count: usize = 0,
    branch_count: usize = 0,
    response_ms: u64 = 0,
    admin: ?AdminOverview = null,
    auth_state: AuthState = .logged_out,
    days: u16 = 30,
    updated_hhmm: [5]u8 = "00:00".*,

    pub fn deinit(s: *ShopSnapshot) void {
        s.arena.deinit();
        s.products = &.{};
        s.admin = null;
    }

    pub fn updatedText(s: *const ShopSnapshot) []const u8 {
        return &s.updated_hhmm;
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

/// Formats an integer VND amount with dot thousand separators and ₫ suffix.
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
        if (i > 0 and remaining % 3 == 0 and out_idx < buf.len) {
            buf[out_idx] = '.';
            out_idx += 1;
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

/// Formats a growth percentage with ▲/▼ arrow and 1 decimal place.
pub fn formatGrowth(buf: []u8, pct: f64) []const u8 {
    if (pct >= 0) {
        return std.fmt.bufPrint(buf, "▲ {d:.1}%", .{pct}) catch "▲ 0.0%";
    }
    return std.fmt.bufPrint(buf, "▼ {d:.1}%", .{-pct}) catch "▼ 0.0%";
}

/// Returns local wall-clock HH:MM string.
pub fn localHhMm() [5]u8 {
    var out: [5]u8 = "00:00".*;
    if (builtin.os.tag == .windows) {
        var st: SYSTEMTIME = .{};
        GetLocalTime(&st);
        _ = std.fmt.bufPrint(&out, "{d:0>2}:{d:0>2}", .{ st.wHour, st.wMinute }) catch {};
    }
    return out;
}

/// Extracts HH:MM from an ISO-8601 timestamp string.
pub fn extractTimeHhMm(iso: []const u8) []const u8 {
    if (std.mem.indexOfScalar(u8, iso, 'T')) |t_idx| {
        if (t_idx + 6 <= iso.len) return iso[t_idx + 1 .. t_idx + 6];
    }
    if (iso.len >= 5) return iso[0..5];
    return "--:--";
}

/// Parses public products, categories, and branches JSON payloads into an owned ShopSnapshot.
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

    const cat_root = try std.json.parseFromSliceLeaky(std.json.Value, scratch, categories_json, .{});
    const cat_items = extractArray(cat_root) orelse return error.InvalidCategoriesJson;

    var cat_map: std.StringHashMapUnmanaged([]const u8) = .empty;
    for (cat_items) |item| {
        if (item != .object) continue;
        const id = getString(item.object, "id") orelse continue;
        const name = getString(item.object, "name") orelse getString(item.object, "displayName") orelse "Khác";
        try cat_map.put(scratch, id, name);
    }

    const branch_root = try std.json.parseFromSliceLeaky(std.json.Value, scratch, branches_json, .{});
    const branch_items = extractArray(branch_root) orelse return error.InvalidBranchesJson;
    var branch_count: usize = 0;
    for (branch_items) |item| {
        if (item != .object) continue;
        if (getBool(item.object, "isActive") orelse true) branch_count += 1;
    }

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
                if (getString(cat_val.object, "name") orelse getString(cat_val.object, "displayName")) |cn| cat_name = cn;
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
        .updated_hhmm = localHhMm(),
    };
}

/// Parses GET /analytics/admin-overview JSON into AdminOverview allocated in `alloc`.
pub fn parseAdminOverview(alloc: std.mem.Allocator, overview_json: []const u8, orders_json: ?[]const u8) !AdminOverview {
    var scratch_arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer scratch_arena.deinit();
    const scratch = scratch_arena.allocator();

    const parsed = try std.json.parseFromSliceLeaky(std.json.Value, scratch, overview_json, .{});
    const root_obj = unwrapObject(parsed) orelse return error.InvalidAdminOverviewJson;

    var out: AdminOverview = .{};

    if (getObject(root_obj, "kpis")) |k| {
        // Field names follow the REAL backend response (analytics.service.ts):
        // averageOrderValue, totalVisits, expiringSoonBatchesCount,
        // pendingOrdersCount. The old FE-type names are kept as fallbacks.
        out.kpis = .{
            .total_revenue = getInt(k, "totalRevenue") orelse 0,
            .revenue_growth = getFloat(k, "revenueGrowth") orelse 0,
            .total_orders = getInt(k, "totalOrders") orelse 0,
            .orders_growth = getFloat(k, "ordersGrowth") orelse 0,
            .aov = getInt(k, "averageOrderValue") orelse getInt(k, "aov") orelse 0,
            .conversion_rate = getFloat(k, "conversionRate") orelse 0,
            .total_visitors = getInt(k, "totalVisits") orelse getInt(k, "totalVisitors") orelse 0,
            .expiring_batches_count = getInt(k, "expiringSoonBatchesCount") orelse getInt(k, "expiringBatchesCount") orelse 0,
            .expired_batches_count = getInt(k, "expiredBatchesCount") orelse 0,
            .pending_orders_count = getInt(k, "pendingOrdersCount") orelse 0,
            .has_growth = (k.get("revenueGrowth") != null) or (k.get("ordersGrowth") != null),
        };
    }
    if (out.kpis.expiring_batches_count == 0) out.kpis.expiring_batches_count = getInt(root_obj, "expiringSoonBatchesCount") orelse getInt(root_obj, "expiringBatchesCount") orelse 0;
    if (out.kpis.expired_batches_count == 0) out.kpis.expired_batches_count = getInt(root_obj, "expiredBatchesCount") orelse 0;

    // Backend sends "revenueSeries"; "dailyRevenue" is only the old FE alias.
    if (getArray(root_obj, "revenueSeries") orelse getArray(root_obj, "dailyRevenue")) |items| {
        var list: std.ArrayList(DailyRevenue) = .empty;
        for (items) |it| {
            if (it != .object) continue;
            try list.append(alloc, .{
                .date = try alloc.dupe(u8, getString(it.object, "date") orelse ""),
                .revenue = getInt(it.object, "revenue") orelse 0,
                .orders = getInt(it.object, "orders") orelse 0,
            });
        }
        out.daily_revenue = try list.toOwnedSlice(alloc);
    }

    if (getArray(root_obj, "topProducts")) |items| {
        var list: std.ArrayList(TopProduct) = .empty;
        for (items) |it| {
            if (list.items.len >= 5) break;
            if (it != .object) continue;
            try list.append(alloc, .{
                .name = try alloc.dupe(u8, getString(it.object, "name") orelse getString(it.object, "productName") orelse "Sản phẩm"),
                .sku = try alloc.dupe(u8, getString(it.object, "sku") orelse ""),
                .units_sold = getInt(it.object, "unitsSold") orelse getInt(it.object, "totalSold") orelse getInt(it.object, "quantitySold") orelse getInt(it.object, "quantity") orelse getInt(it.object, "sold") orelse 0,
                .revenue = getInt(it.object, "revenue") orelse getInt(it.object, "totalRevenue") orelse 0,
            });
        }
        out.top_products = try list.toOwnedSlice(alloc);
    }

    if (getArray(root_obj, "branchComparison")) |items| {
        var list: std.ArrayList(BranchRev) = .empty;
        for (items) |it| {
            if (it != .object) continue;
            try list.append(alloc, .{
                .name = try alloc.dupe(u8, getString(it.object, "branchName") orelse getString(it.object, "name") orelse "Chi nhánh"),
                .revenue = getInt(it.object, "revenue") orelse getInt(it.object, "totalRevenue") orelse getInt(it.object, "sales") orelse 0,
                .orders = getInt(it.object, "orders") orelse getInt(it.object, "orderCount") orelse getInt(it.object, "totalOrders") orelse 0,
            });
        }
        out.branch_comparison = try list.toOwnedSlice(alloc);
    }

    // Backend sends "categoryBreakdown" (categoryName + revenue +
    // quantitySold, NO percentage) — percentages are computed from the
    // revenue share below when the payload does not carry them.
    if (getArray(root_obj, "categoryBreakdown") orelse getArray(root_obj, "categoryRevenue")) |items| {
        var list: std.ArrayList(CategoryRev) = .empty;
        for (items) |it| {
            if (it != .object) continue;
            try list.append(alloc, .{
                .name = try alloc.dupe(u8, getString(it.object, "categoryName") orelse getString(it.object, "name") orelse "Danh mục"),
                .revenue = getInt(it.object, "revenue") orelse 0,
                .percentage = getFloat(it.object, "percentage") orelse 0,
            });
        }
        const slice = try list.toOwnedSlice(alloc);
        var total_rev: i64 = 0;
        for (slice) |ci| total_rev += ci.revenue;
        if (total_rev > 0) {
            for (slice) |*ci| {
                if (ci.percentage == 0 and ci.revenue > 0) {
                    ci.percentage = @as(f64, @floatFromInt(ci.revenue)) * 100.0 / @as(f64, @floatFromInt(total_rev));
                }
            }
        }
        out.category_revenue = slice;
    }

    if (orders_json) |oj| {
        out.recent_orders = parseRecentOrders(alloc, oj) catch &.{};
    }

    return out;
}

/// Parses GET /orders?limit=5 JSON into up to 5 RecentOrder items.
pub fn parseRecentOrders(alloc: std.mem.Allocator, orders_json: []const u8) ![]RecentOrder {
    var scratch_arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer scratch_arena.deinit();
    const scratch = scratch_arena.allocator();

    const root = try std.json.parseFromSliceLeaky(std.json.Value, scratch, orders_json, .{});
    const items = extractArray(root) orelse return &.{};

    var list: std.ArrayList(RecentOrder) = .empty;
    for (items, 0..) |it, idx| {
        if (list.items.len >= 5) break;
        if (it != .object) continue;
        const obj = it.object;
        const raw_id = getString(obj, "id");
        const id = if (raw_id) |s| try alloc.dupe(u8, s) else try std.fmt.allocPrint(alloc, "ord-{d}", .{idx});
        const code = try alloc.dupe(
            u8,
            getString(obj, "orderNumber") orelse getString(obj, "orderCode") orelse getString(obj, "code") orelse id,
        );
        const status = try alloc.dupe(u8, getString(obj, "status") orelse "PENDING");
        const total = getInt(obj, "totalAmount") orelse getInt(obj, "total") orelse getInt(obj, "finalAmount") orelse 0;
        const hhmm = try alloc.dupe(u8, extractTimeHhMm(getString(obj, "createdAt") orelse ""));
        try list.append(alloc, .{ .id = id, .code = code, .status = status, .total_amount = total, .time_hhmm = hhmm });
    }
    return try list.toOwnedSlice(alloc);
}

fn unwrapObject(val: std.json.Value) ?std.json.ObjectMap {
    if (val != .object) return null;
    if (val.object.get("kpis") != null) return val.object;
    if (val.object.get("data")) |d| {
        if (d == .object) return d.object;
    }
    return val.object;
}

fn extractArray(val: std.json.Value) ?[]const std.json.Value {
    return switch (val) {
        .array => |arr| arr.items,
        .object => |obj| blk: {
            const data = obj.get("data") orelse obj.get("orders") orelse break :blk null;
            break :blk if (data == .array) data.array.items else null;
        },
        else => null,
    };
}

fn getObject(obj: std.json.ObjectMap, key: []const u8) ?std.json.ObjectMap {
    const v = obj.get(key) orelse return null;
    return if (v == .object) v.object else null;
}

fn getArray(obj: std.json.ObjectMap, key: []const u8) ?[]const std.json.Value {
    const v = obj.get(key) orelse return null;
    return if (v == .array) v.array.items else null;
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
        .number_string, .string => |s| blk: {
            if (std.fmt.parseInt(i64, s, 10)) |n| break :blk n else |_| {}
            const f = std.fmt.parseFloat(f64, s) catch break :blk null;
            break :blk @intFromFloat(@round(f));
        },
        else => null,
    };
}

fn getFloat(obj: std.json.ObjectMap, key: []const u8) ?f64 {
    const val = obj.get(key) orelse return null;
    return switch (val) {
        .float => |f| f,
        .integer => |n| @floatFromInt(n),
        .number_string, .string => |s| std.fmt.parseFloat(f64, s) catch null,
        else => null,
    };
}
