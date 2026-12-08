//! Offscreen UI behavior tests & data parser fixture tests driven by ui.Tester.
const std = @import("std");
const builtin = @import("builtin");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const app_view = @import("app.zig");
const pomodoro = @import("tabs/pomodoro.zig");
const shop_api = @import("data/shop_api.zig");
const auth_store = @import("data/auth_store.zig");
const pc_stats = @import("data/pc_stats.zig");
const uptime_log = @import("data/uptime_log.zig");

// --- Pomodoro tests ---

test "Pomodoro default state shows 25:00 and 0 sessions" {
    var state = app_view.State.init(std.testing.allocator);
    defer state.deinit();
    var t: ui.Tester = undefined;
    try t.init(std.testing.allocator, .init(&state, app_view.State.view), .{ .width = 720, .height = 480 });
    defer t.deinit();
    t.settle(0.2);

    try std.testing.expectEqual(pomodoro.Mode.focus, state.pomodoro.mode);
    try std.testing.expect(!state.pomodoro.running);
    try std.testing.expectEqual(@as(u32, 0), state.pomodoro.sessions_today);
    try std.testing.expect(t.hasText("25:00"));
    try std.testing.expect(t.hasText("Bắt đầu"));
    try std.testing.expect(t.hasText("Phiên hoàn thành hôm nay: 0"));
}

test "Pomodoro pause preserves remaining time and resume continues" {
    var state = app_view.State.init(std.testing.allocator);
    defer state.deinit();
    state.pomodoro = pomodoro.Pomodoro.initWithDurations(10, 5);

    var t: ui.Tester = undefined;
    try t.init(std.testing.allocator, .init(&state, app_view.State.view), .{ .width = 720, .height = 480 });
    defer t.deinit();
    t.settle(0.1);

    try std.testing.expect(t.hasText("00:10"));
    try t.clickText("Bắt đầu");
    try std.testing.expect(state.pomodoro.running);
    try std.testing.expect(t.hasText("Tạm dừng"));

    t.advance(3.2);
    try t.clickText("Tạm dừng");
    try std.testing.expect(!state.pomodoro.running);
    const paused_remaining = state.pomodoro.remaining(t.time);
    try std.testing.expect(paused_remaining > 6.0 and paused_remaining < 7.2);
    try std.testing.expect(t.hasText("Đang tạm dừng"));

    t.advance(5.0);
    try std.testing.expectApproxEqAbs(paused_remaining, state.pomodoro.remaining(t.time), 0.001);

    try t.clickText("Bắt đầu");
    t.advance(2.0);
    try std.testing.expectApproxEqAbs(paused_remaining - 2.0, state.pomodoro.remaining(t.time), 0.15);
}

test "Pomodoro auto-switches mode and counts completed focus sessions" {
    var state = app_view.State.init(std.testing.allocator);
    defer state.deinit();
    state.pomodoro = pomodoro.Pomodoro.initWithDurations(3, 2);

    var t: ui.Tester = undefined;
    try t.init(std.testing.allocator, .init(&state, app_view.State.view), .{ .width = 720, .height = 480 });
    defer t.deinit();
    t.settle(0.1);

    try t.clickText("Bắt đầu");
    t.advance(3.2);

    try std.testing.expectEqual(pomodoro.Mode.rest, state.pomodoro.mode);
    try std.testing.expectEqual(@as(u32, 1), state.pomodoro.sessions_today);
    try std.testing.expect(t.hasText("Đang nghỉ ngơi"));
    try std.testing.expect(t.hasText("Phiên hoàn thành hôm nay: 1"));

    t.advance(2.2);
    try std.testing.expectEqual(pomodoro.Mode.focus, state.pomodoro.mode);
    try std.testing.expectEqual(@as(u32, 1), state.pomodoro.sessions_today);
}

test "Pomodoro reset and manual mode switch" {
    var state = app_view.State.init(std.testing.allocator);
    defer state.deinit();
    state.pomodoro = pomodoro.Pomodoro.initWithDurations(10, 5);

    var t: ui.Tester = undefined;
    try t.init(std.testing.allocator, .init(&state, app_view.State.view), .{ .width = 720, .height = 480 });
    defer t.deinit();
    t.settle(0.1);

    try t.clickText("Bắt đầu");
    t.advance(2.5);
    try t.clickText("Đặt lại");
    t.settle(0.1);
    try std.testing.expect(!state.pomodoro.running);
    try std.testing.expect(t.hasText("00:10"));

    try t.clickText("Nghỉ ngơi");
    t.settle(0.1);
    try std.testing.expectEqual(pomodoro.Mode.rest, state.pomodoro.mode);
    try std.testing.expect(t.hasText("00:05"));
}

// --- 3-tab navigation & state preservation ---

test "Switching across 3 arcade tabs keeps running Pomodoro state intact" {
    var state = app_view.State.init(std.testing.allocator);
    defer state.deinit();
    state.pomodoro = pomodoro.Pomodoro.initWithDurations(20, 5);

    var t: ui.Tester = undefined;
    try t.init(std.testing.allocator, .init(&state, app_view.State.view), .{ .width = 720, .height = 480 });
    defer t.deinit();
    t.settle(0.1);

    try std.testing.expect(t.hasText("POMODORO"));
    try std.testing.expect(t.hasText("SHOP"));
    try std.testing.expect(t.hasText("MÁY NHÀ"));
    try std.testing.expect(t.hasText("MONITOR · v1"));

    try t.clickText("Bắt đầu");
    t.advance(2.0);

    try t.clickText("SHOP");
    t.settle(0.1);
    try std.testing.expectEqual(@as(usize, 1), state.active_tab);
    try std.testing.expect(t.hasText("TRẠNG THÁI BACKEND"));
    t.advance(2.0);

    try t.clickText("MÁY NHÀ");
    t.settle(0.1);
    try std.testing.expectEqual(@as(usize, 2), state.active_tab);
    try std.testing.expect(t.hasText("TRẠNG THÁI HỆ THỐNG · UPTIME 24H"));
    t.advance(2.0);

    try t.clickText("POMODORO");
    t.settle(0.1);
    try std.testing.expectEqual(@as(usize, 0), state.active_tab);
    try std.testing.expect(state.pomodoro.running);
    const rem = state.pomodoro.remaining(t.time);
    try std.testing.expect(rem > 12.5 and rem < 14.5);
}

// --- Shop fixtures & Admin Dashboard tests ---

const fixture_products_json =
    \\{
    \\  "data": [
    \\    {"id":"p-1","name":"Bánh Tart Trứng Ngàn Lớp Caramel 65g","categoryId":"c-1","price":28000,"isActive":true,"category":{"id":"c-1","name":"Các Loại Bánh Khác"}},
    \\    {"id":"p-2","name":"Hộp Quà Bánh Tươi Cobi Signature (6 Vị)","categoryId":"c-2","price":220000,"isActive":true,"category":null},
    \\    {"id":"p-3","name":"Bánh Mì Que Phô Mai Thảo Mộc","categoryId":"c-2","price":25000,"isActive":false,"category":{"id":"c-2","name":"Bánh Mì Kem Tươi"}}
    \\  ]
    \\}
;

const fixture_categories_json =
    \\[{"id":"c-1","name":"Các Loại Bánh Khác"},{"id":"c-2","name":"Bánh Mì Kem Tươi"},{"id":"c-3","name":"Bánh Bông Lan Sữa"}]
;

const fixture_branches_json =
    \\[{"id":"b-1","name":"AEON Mall Hà Đông","isActive":true},{"id":"b-2","name":"Cobi Bread Home","isActive":true},{"id":"b-3","name":"Tạm đóng","isActive":false}]
;

const fixture_admin_overview_json =
    \\{
    \\  "range": "30d",
    \\  "kpis": {
    \\    "totalRevenue": 48500000,
    \\    "totalOrders": 312,
    \\    "averageOrderValue": 155449,
    \\    "totalVisits": 6780,
    \\    "conversionRate": 4.6,
    \\    "expiringSoonBatchesCount": 3,
    \\    "pendingOrdersCount": 5
    \\  },
    \\  "revenueSeries": [
    \\    {"date":"2026-12-02","revenue":5200000,"orders":35},
    \\    {"date":"2026-12-03","revenue":6800000,"orders":44},
    \\    {"date":"2026-12-04","revenue":6100000,"orders":41},
    \\    {"date":"2026-12-05","revenue":7900000,"orders":52},
    \\    {"date":"2026-12-06","revenue":8400000,"orders":55},
    \\    {"date":"2026-12-07","revenue":7100000,"orders":45},
    \\    {"date":"2026-12-08","revenue":7000000,"orders":40}
    \\  ],
    \\  "trafficSeries": [
    \\    {"date":"2026-12-02","visits":610,"orders":35},
    \\    {"date":"2026-12-03","visits":720,"orders":44}
    \\  ],
    \\  "topProducts": [
    \\    {"productId":"p-1","name":"Bánh Tart Trứng Ngàn Lớp Caramel 65g","sku":"CB-100901","quantitySold":420,"revenue":11760000},
    \\    {"productId":"p-2","name":"Hộp Quà Bánh Tươi Cobi Signature","sku":"CB-200101","quantitySold":85,"revenue":18700000},
    \\    {"productId":"p-3","name":"Bánh Mì Kem Tươi Sữa","sku":"CB-100201","quantitySold":260,"revenue":9100000}
    \\  ],
    \\  "branchComparison": [
    \\    {"branchId":"b-1","branchName":"AEON Mall Hà Đông","revenue":18500000,"orders":118},
    \\    {"branchId":"b-2","branchName":"Cobi Bread Home","revenue":14200000,"orders":94},
    \\    {"branchId":"b-3","branchName":"Lotte West Lake","revenue":9800000,"orders":62}
    \\  ],
    \\  "categoryBreakdown": [
    \\    {"categoryName":"Set Quà Tặng","categoryNameEn":null,"revenue":18700000,"quantitySold":85},
    \\    {"categoryName":"Bánh Mì Kem Tươi","categoryNameEn":null,"revenue":15100000,"quantitySold":260},
    \\    {"categoryName":"Các Loại Bánh Khác","categoryNameEn":null,"revenue":14700000,"quantitySold":420}
    \\  ]
    \\}
;

const fixture_orders_json =
    \\{
    \\  "data": [
    \\    {"id":"o-1","orderNumber":"CB-2026-0312","status":"COMPLETED","totalAmount":248000,"createdAt":"2026-12-08T11:42:00Z"},
    \\    {"id":"o-2","orderNumber":"CB-2026-0311","status":"PENDING","totalAmount":112000,"createdAt":"2026-12-08T11:18:00Z"},
    \\    {"id":"o-3","orderNumber":"CB-2026-0310","status":"CANCELLED","totalAmount":56000,"createdAt":"2026-12-08T10:55:00Z"}
    \\  ]
    \\}
;

test "formatVnd and formatGrowth format currency and percentages" {
    var buf: [32]u8 = undefined;
    try std.testing.expectEqualStrings("0₫", shop_api.formatVnd(&buf, 0));
    try std.testing.expectEqualStrings("25.000₫", shop_api.formatVnd(&buf, 25000));
    try std.testing.expectEqualStrings("1.250.000₫", shop_api.formatVnd(&buf, 1250000));
    try std.testing.expectEqualStrings("-50.000₫", shop_api.formatVnd(&buf, -50000));

    try std.testing.expectEqualStrings("▲ 14.8%", shop_api.formatGrowth(&buf, 14.8));
    try std.testing.expectEqualStrings("▼ 2.4%", shop_api.formatGrowth(&buf, -2.4));
}

test "Shop API parses public catalog and admin-overview fixtures" {
    var snap = try shop_api.parseSnapshot(
        std.testing.allocator,
        fixture_products_json,
        fixture_categories_json,
        fixture_branches_json,
        320,
    );
    defer snap.deinit();

    try std.testing.expectEqual(@as(usize, 2), snap.active_product_count);
    try std.testing.expectEqual(@as(usize, 3), snap.category_count);
    try std.testing.expectEqual(@as(usize, 2), snap.branch_count);

    const admin = try shop_api.parseAdminOverview(snap.arena.allocator(), fixture_admin_overview_json, fixture_orders_json);
    try std.testing.expectEqual(@as(i64, 48500000), admin.kpis.total_revenue);
    try std.testing.expectEqual(@as(i64, 312), admin.kpis.total_orders);
    // Real backend field names: averageOrderValue / totalVisits /
    // expiringSoonBatchesCount / pendingOrdersCount, revenueSeries,
    // categoryBreakdown (percentages computed from revenue share).
    try std.testing.expectEqual(@as(i64, 155449), admin.kpis.aov);
    try std.testing.expectEqual(@as(i64, 6780), admin.kpis.total_visitors);
    try std.testing.expectEqual(@as(i64, 3), admin.kpis.expiring_batches_count);
    try std.testing.expectEqual(@as(i64, 0), admin.kpis.expired_batches_count);
    try std.testing.expectEqual(@as(i64, 5), admin.kpis.pending_orders_count);
    try std.testing.expectEqual(false, admin.kpis.has_growth);
    try std.testing.expectEqual(@as(usize, 7), admin.daily_revenue.len);
    try std.testing.expectEqual(@as(usize, 3), admin.top_products.len);
    try std.testing.expectEqual(@as(i64, 420), admin.top_products[0].units_sold);
    try std.testing.expectEqual(@as(usize, 3), admin.branch_comparison.len);
    try std.testing.expectEqual(@as(usize, 3), admin.category_revenue.len);
    try std.testing.expectApproxEqAbs(@as(f64, 38.6), admin.category_revenue[0].percentage, 0.15);
    try std.testing.expectApproxEqAbs(@as(f64, 31.1), admin.category_revenue[1].percentage, 0.15);
    try std.testing.expectApproxEqAbs(@as(f64, 30.3), admin.category_revenue[2].percentage, 0.15);
    try std.testing.expectEqual(@as(usize, 3), admin.recent_orders.len);
    try std.testing.expectEqualStrings("11:42", admin.recent_orders[0].time_hhmm);
}

test "Auth store serializes credentials, parses token, and DPAPI round-trips" {
    const tok = try auth_store.parseLoginToken(std.testing.allocator, "{\"accessToken\":\"jwt.abc.123\"}");
    defer std.testing.allocator.free(tok);
    try std.testing.expectEqualStrings("jwt.abc.123", tok);

    const json = try auth_store.serializeCreds(std.testing.allocator, "admin@cobi.vn", "s3cr3t\"pass", "tok123");
    defer std.testing.allocator.free(json);
    var parsed = try auth_store.parseCreds(std.testing.allocator, json);
    defer parsed.deinit(std.testing.allocator);
    try std.testing.expectEqualStrings("admin@cobi.vn", parsed.email);
    try std.testing.expectEqualStrings("s3cr3t\"pass", parsed.password);
    try std.testing.expectEqualStrings("tok123", parsed.token);

    if (builtin.os.tag == .windows) {
        const cipher = try auth_store.dpapiProtect(std.testing.allocator, json);
        defer std.testing.allocator.free(cipher);
        try std.testing.expect(!std.mem.eql(u8, json, cipher));
        const plain = try auth_store.dpapiUnprotect(std.testing.allocator, cipher);
        defer std.testing.allocator.free(plain);
        try std.testing.expectEqualStrings(json, plain);
    }
}

test "Uptime log classifies HTTP probes, calculates 24h uptime %, and prunes >7 days" {
    try std.testing.expectEqual(uptime_log.CheckState.ok, uptime_log.classifyHttp(200, 450));
    try std.testing.expectEqual(uptime_log.CheckState.slow, uptime_log.classifyHttp(200, 2000));
    // Cold start ~60s returning 200 counts as slow, NOT down.
    try std.testing.expectEqual(uptime_log.CheckState.slow, uptime_log.classifyHttp(200, 58000));
    try std.testing.expectEqual(uptime_log.CheckState.down, uptime_log.classifyHttp(502, 120));
    try std.testing.expectEqual(uptime_log.CheckState.down, uptime_log.classifyHttp(0, 10000));

    const now: i64 = 1_733_700_000;
    const old_8d = now - (8 * 86400);
    var log_buf: std.ArrayList(u8) = .empty;
    defer log_buf.deinit(std.testing.allocator);

    const samples = [_]uptime_log.LogEntry{
        // Older than 7 days -> must be ignored
        .{ .ts = old_8d, .service = .backend, .state = .down, .ms = 0 },
        // Within 24h: 2 ok + 1 slow + 1 down => 75.0% uptime for backend
        .{ .ts = now - 300, .service = .backend, .state = .ok, .ms = 320 },
        .{ .ts = now - 240, .service = .backend, .state = .slow, .ms = 4200 },
        .{ .ts = now - 180, .service = .backend, .state = .down, .ms = 0 },
        .{ .ts = now - 60, .service = .backend, .state = .ok, .ms = 290 },
        // Website: 2 ok => 100%
        .{ .ts = now - 120, .service = .website, .state = .ok, .ms = 180 },
        .{ .ts = now - 60, .service = .website, .state = .ok, .ms = 210 },
        // Docker off -> excluded from incident
        .{ .ts = now - 60, .service = .docker_n8n, .state = .off, .ms = 0 },
    };
    var line_buf: [160]u8 = undefined;
    for (samples) |e| {
        try log_buf.appendSlice(std.testing.allocator, uptime_log.formatLogLine(&line_buf, e));
        try log_buf.append(std.testing.allocator, '\n');
    }

    const summary = uptime_log.summarizeLog(log_buf.items, now);
    const be = summary.services[@backingInt(uptime_log.ServiceId.backend)];
    try std.testing.expectEqual(@as(usize, 4), be.history_len);
    try std.testing.expectApproxEqAbs(@as(f32, 75.0), be.uptime_24h_pct, 0.1);
    try std.testing.expectEqual(uptime_log.CheckState.ok, be.last_state);
    try std.testing.expect(!summary.has_incident);
}

test "computeCpuPercent and parseDockerPs work on fixtures" {
    const prev: pc_stats.CpuSample = .{ .idle = 1000, .kernel = 2000, .user = 500, .valid = true };
    const curr: pc_stats.CpuSample = .{ .idle = 1750, .kernel = 2850, .user = 650, .valid = true };
    try std.testing.expectApproxEqAbs(@as(f32, 25.0), pc_stats.computeCpuPercent(prev, curr), 0.01);

    const status = pc_stats.parseDockerPs("cobi_n8n|Up 3 hours\ncobi_postgres|Up 3 hours (healthy)\nother|Up 1 day\n");
    try std.testing.expect(status.daemon_running);
    try std.testing.expect(status.containers[0].running);
    try std.testing.expect(status.containers[1].running);
    try std.testing.expect(!status.containers[2].running);
}

test "Shop tab renders Admin Dashboard fixture and writes visual snapshot" {
    var state = app_view.State.init(std.testing.allocator);
    defer state.deinit();

    var t: ui.Tester = undefined;
    try t.init(std.testing.allocator, .init(&state, app_view.State.view), .{ .width = 720, .height = 480 });
    defer t.deinit();
    t.settle(0.1);

    try t.clickText("SHOP");
    t.settle(0.1);
    try std.testing.expect(t.hasText("CẦN ĐĂNG NHẬP ADMIN"));

    var snap = try shop_api.parseSnapshot(
        std.testing.allocator,
        fixture_products_json,
        fixture_categories_json,
        fixture_branches_json,
        285,
    );
    snap.admin = try shop_api.parseAdminOverview(snap.arena.allocator(), fixture_admin_overview_json, fixture_orders_json);
    snap.auth_state = .authenticated;
    snap.updated_hhmm = "12:15".*;
    state.shop.applySnapshot(snap, t.time);
    t.settle(0.1);

    try std.testing.expect(t.hasText("Đang hoạt động"));
    try std.testing.expect(t.hasText("48.500.000₫"));
    // Backend sends no growth fields: the cards show real context instead —
    // AOV from averageOrderValue, visits from totalVisits, pending orders,
    // and the computed category revenue share.
    try std.testing.expect(t.hasText("155.449₫"));
    try std.testing.expect(t.hasText("6780 lượt khách"));
    try std.testing.expect(t.hasText("5 đơn chờ xác nhận"));
    try std.testing.expect(t.hasText("38.6%"));
    try std.testing.expect(t.hasText("CẢNH BÁO KHO HÀNG"));
    try std.testing.expect(t.hasText("BIỂU ĐỒ DOANH THU THEO NGÀY"));
    try std.testing.expect(t.hasText("TOP SẢN PHẨM BÁN CHẠY"));
    try std.testing.expect(t.hasText("ĐƠN HÀNG MỚI NHẤT"));
    try std.testing.expect(t.hasText("CB-2026-0312"));
    try std.testing.expect(t.hasText("DANH SÁCH SẢN PHẨM"));

    // Save deterministic fixture snapshots (top + scrolled middle + cream catalog).
    try t.screenshot("zig-out/snapshot-shop-fixture.png");
    t.scroll(360, 260, -680);
    t.settle(0.1);
    try t.screenshot("zig-out/snapshot-shop-bottom.png");
    t.scroll(360, 260, -680);
    t.settle(0.1);
    try t.screenshot("zig-out/snapshot-shop-cream.png");

    // Error preserves previous data + shows last updated HH:MM.
    state.shop.applyError(shop_api.ErrorMsg.fromSlice("Mất kết nối mạng"), t.time);
    t.settle(0.1);
    try std.testing.expect(t.hasText("Không tới được"));
    try std.testing.expect(t.hasText("Cập nhật lần cuối 12:15"));
    try std.testing.expect(t.hasText("48.500.000₫"));
}

test "Pc tab renders Uptime Dashboard + XP bars + Docker map and writes visual snapshot" {
    var state = app_view.State.init(std.testing.allocator);
    defer state.deinit();

    var t: ui.Tester = undefined;
    try t.init(std.testing.allocator, .init(&state, app_view.State.view), .{ .width = 720, .height = 480 });
    defer t.deinit();
    t.settle(0.1);

    try t.clickText("MÁY NHÀ");
    t.settle(0.1);

    const gib: u64 = 1024 * 1024 * 1024;
    state.pc.applyResources(.{
        .cpu_percent = 42.0,
        .ram_used_bytes = 10 * gib,
        .ram_total_bytes = 16 * gib,
        .disk_free_bytes = 64 * gib,
        .disk_total_bytes = 200 * gib,
    }, t.time);

    const now: i64 = 1_733_700_000;
    var log_buf: std.ArrayList(u8) = .empty;
    defer log_buf.deinit(std.testing.allocator);
    var line_buf: [160]u8 = undefined;
    const svcs = [_]uptime_log.ServiceId{ .backend, .website, .n8n, .docker_n8n, .docker_postgres, .docker_adminer };
    for (0..12) |step| {
        const ts = now - @as(i64, @intCast((12 - step) * 60));
        for (svcs) |sid| {
            const st: uptime_log.CheckState = if (sid == .backend and step == 2) .slow else .ok;
            const ms: u64 = switch (sid) {
                .backend => if (st == .slow) 3400 else 380,
                .website => 190,
                .n8n => 95,
                else => 0,
            };
            try log_buf.appendSlice(std.testing.allocator, uptime_log.formatLogLine(&line_buf, .{
                .ts = ts,
                .service = sid,
                .state = st,
                .ms = ms,
            }));
            try log_buf.append(std.testing.allocator, '\n');
        }
    }

    state.pc.applyServices(.{
        .docker = pc_stats.parseDockerPs("cobi_n8n|Up 4 hours\ncobi_postgres|Up 4 hours\ncobi_adminer|Up 4 hours\n"),
        .uptime = uptime_log.summarizeLog(log_buf.items, now),
        .n8n_online = true,
        .n8n_http_status = 200,
        .n8n_response_ms = 95,
    }, t.time);
    t.settle(0.1);

    try std.testing.expect(t.hasText("Tất cả hệ thống đang hoạt động"));
    try std.testing.expect(t.hasText("Backend Render"));
    try std.testing.expect(t.hasText("Website bán hàng"));
    try std.testing.expect(t.hasText("MÁY NHÀ · DOCKER LEVEL MAP"));
    try std.testing.expect(t.hasText("cobi_n8n"));

    try t.screenshot("zig-out/snapshot-pc-fixture.png");
    t.scroll(360, 260, -480);
    t.settle(0.1);
    try t.screenshot("zig-out/snapshot-pc-bottom.png");

    // Docker stopped state shows DOCKER CHƯA BẬT + Mở Docker button.
    state.pc.applyServices(.{
        .docker = .{ .daemon_running = false },
        .uptime = .{ .has_incident = true, .has_any_data = true, .overall_24h_pct = 83.3 },
        .n8n_online = false,
        .n8n_http_status = 502,
    }, t.time);
    t.settle(0.1);
    try std.testing.expect(t.hasText("Có dịch vụ gặp sự cố"));
    try std.testing.expect(t.hasText("DOCKER CHƯA BẬT"));
    try std.testing.expect(t.hasText("Mở Docker"));
}

test "Repeated refresh cycles do not leak memory" {
    var state = app_view.State.init(std.testing.allocator);
    defer state.deinit();

    for (0..30) |i| {
        var snap = try shop_api.parseSnapshot(
            std.testing.allocator,
            fixture_products_json,
            fixture_categories_json,
            fixture_branches_json,
            @intCast(100 + i),
        );
        snap.admin = try shop_api.parseAdminOverview(snap.arena.allocator(), fixture_admin_overview_json, fixture_orders_json);
        state.shop.applySnapshot(snap, @floatFromInt(i * 60));
        if (i % 5 == 0) {
            state.shop.applyError(shop_api.ErrorMsg.fromSlice("Mất mạng tạm thời"), @floatFromInt(i * 60 + 1));
        }
    }
    try std.testing.expect(state.shop.snapshot != null);
    try std.testing.expect(state.shop.snapshot.?.admin != null);
}
