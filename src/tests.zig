//! Offscreen UI behavior tests driven by ui.Tester.
const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const app_view = @import("app.zig");
const pomodoro = @import("tabs/pomodoro.zig");
const shop_api = @import("data/shop_api.zig");
const pc_stats = @import("data/pc_stats.zig");

test "Pomodoro default state shows 25:00 and 0 sessions" {
    var state: app_view.State = .{};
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
    var state: app_view.State = .{
        .pomodoro = pomodoro.Pomodoro.initWithDurations(10, 5),
    };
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

    // Advancing clock while paused must not decrease remaining time.
    t.advance(5.0);
    try std.testing.expectApproxEqAbs(paused_remaining, state.pomodoro.remaining(t.time), 0.001);

    // Resuming continues counting down from paused remaining time.
    try t.clickText("Bắt đầu");
    try std.testing.expect(state.pomodoro.running);
    t.advance(2.0);
    try std.testing.expectApproxEqAbs(paused_remaining - 2.0, state.pomodoro.remaining(t.time), 0.15);
}

test "Pomodoro auto-switches mode and counts completed focus sessions" {
    var state: app_view.State = .{
        .pomodoro = pomodoro.Pomodoro.initWithDurations(3, 2),
    };
    var t: ui.Tester = undefined;
    try t.init(std.testing.allocator, .init(&state, app_view.State.view), .{ .width = 720, .height = 480 });
    defer t.deinit();
    t.settle(0.1);

    try t.clickText("Bắt đầu");
    t.advance(3.2);

    // Focus finished -> switched to rest, sessions_today incremented to 1.
    try std.testing.expectEqual(pomodoro.Mode.rest, state.pomodoro.mode);
    try std.testing.expect(state.pomodoro.running);
    try std.testing.expectEqual(@as(u32, 1), state.pomodoro.sessions_today);
    try std.testing.expect(t.hasText("Đang nghỉ ngơi"));
    try std.testing.expect(t.hasText("Phiên hoàn thành hôm nay: 1"));

    // Rest finished -> switched back to focus, sessions_today stays 1.
    t.advance(2.2);
    try std.testing.expectEqual(pomodoro.Mode.focus, state.pomodoro.mode);
    try std.testing.expect(state.pomodoro.running);
    try std.testing.expectEqual(@as(u32, 1), state.pomodoro.sessions_today);
    try std.testing.expect(t.hasText("Đang tập trung"));
}

test "Pomodoro reset and manual mode switch" {
    var state: app_view.State = .{
        .pomodoro = pomodoro.Pomodoro.initWithDurations(10, 5),
    };
    var t: ui.Tester = undefined;
    try t.init(std.testing.allocator, .init(&state, app_view.State.view), .{ .width = 720, .height = 480 });
    defer t.deinit();
    t.settle(0.1);

    try t.clickText("Bắt đầu");
    t.advance(2.5);
    try t.clickText("Đặt lại");
    t.settle(0.1);
    try std.testing.expect(!state.pomodoro.running);
    try std.testing.expectApproxEqAbs(@as(f64, 10.0), state.pomodoro.remaining(t.time), 0.001);
    try std.testing.expect(t.hasText("00:10"));

    // Switch manually to rest mode.
    try t.clickText("Nghỉ ngơi");
    t.settle(0.1);
    try std.testing.expectEqual(pomodoro.Mode.rest, state.pomodoro.mode);
    try std.testing.expect(t.hasText("00:05"));
}

test "Switching across 3 tabs keeps running Pomodoro state intact" {
    var state: app_view.State = .{
        .pomodoro = pomodoro.Pomodoro.initWithDurations(20, 5),
    };
    var t: ui.Tester = undefined;
    try t.init(std.testing.allocator, .init(&state, app_view.State.view), .{ .width = 720, .height = 480 });
    defer t.deinit();
    t.settle(0.1);

    try std.testing.expect(t.hasText("Pomodoro"));
    try std.testing.expect(t.hasText("Shop"));
    try std.testing.expect(t.hasText("Máy nhà"));

    // Start Pomodoro and let it run for 2s.
    try t.clickText("Bắt đầu");
    t.advance(2.0);
    try std.testing.expect(state.pomodoro.running);

    // Switch to Shop tab and wait 2s.
    try t.clickText("Shop");
    t.settle(0.2);
    try std.testing.expectEqual(@as(usize, 1), state.active_tab);
    try std.testing.expect(t.hasText("Danh sách sản phẩm"));
    t.advance(2.0);

    // Switch to Máy nhà tab and wait 2s.
    try t.clickText("Máy nhà");
    t.settle(0.2);
    try std.testing.expectEqual(@as(usize, 2), state.active_tab);
    try std.testing.expect(t.hasText("Theo dõi Máy nhà"));
    t.advance(2.0);

    // Switch back to Pomodoro: still running, ~6s+ elapsed.
    try t.clickText("Pomodoro");
    t.settle(0.2);
    try std.testing.expectEqual(@as(usize, 0), state.active_tab);
    try std.testing.expect(state.pomodoro.running);
    const rem = state.pomodoro.remaining(t.time);
    try std.testing.expect(rem > 12.5 and rem < 14.5);
}

test "Pomodoro completes focus session while viewing another tab" {
    var state: app_view.State = .{
        .pomodoro = pomodoro.Pomodoro.initWithDurations(3, 2),
    };
    var t: ui.Tester = undefined;
    try t.init(std.testing.allocator, .init(&state, app_view.State.view), .{ .width = 720, .height = 480 });
    defer t.deinit();
    t.settle(0.1);

    try t.clickText("Bắt đầu");
    try t.clickText("Shop");
    t.advance(3.3);

    // Even on Shop tab, Pomodoro should have finished focus and switched to rest.
    try std.testing.expectEqual(@as(usize, 1), state.active_tab);
    try std.testing.expectEqual(pomodoro.Mode.rest, state.pomodoro.mode);
    try std.testing.expectEqual(@as(u32, 1), state.pomodoro.sessions_today);

    try t.clickText("Pomodoro");
    t.settle(0.1);
    try std.testing.expect(t.hasText("Đang nghỉ ngơi"));
    try std.testing.expect(t.hasText("Phiên hoàn thành hôm nay: 1"));
}

const fixture_products_json =
    \\{
    \\  "data": [
    \\    {
    \\      "id": "p-1",
    \\      "name": "Bánh Tart Trứng Ngàn Lớp Caramel 65g",
    \\      "categoryId": "c-1",
    \\      "price": 28000,
    \\      "isActive": true,
    \\      "category": { "id": "c-1", "name": "Các Loại Bánh Khác" }
    \\    },
    \\    {
    \\      "id": "p-2",
    \\      "name": "Bánh Mì Kem Tươi Sữa",
    \\      "categoryId": "c-2",
    \\      "price": 45000,
    \\      "isActive": true,
    \\      "category": null
    \\    },
    \\    {
    \\      "id": "p-3",
    \\      "name": "Bánh Ngừng Bán",
    \\      "categoryId": "c-2",
    \\      "price": 120000,
    \\      "isActive": false,
    \\      "category": { "id": "c-2", "name": "Bánh Mì Kem Tươi" }
    \\    }
    \\  ],
    \\  "meta": { "total": 3, "page": 1, "limit": 20, "totalPages": 1 }
    \\}
;

const fixture_categories_json =
    \\[
    \\  { "id": "c-1", "name": "Các Loại Bánh Khác" },
    \\  { "id": "c-2", "name": "Bánh Mì Kem Tươi" },
    \\  { "id": "c-3", "name": "Bánh Bông Lan Sữa" }
    \\]
;

const fixture_branches_json =
    \\[
    \\  { "id": "b-1", "name": "AEON Mall Hà Đông", "isActive": true },
    \\  { "id": "b-2", "name": "Cobi Bread Home", "isActive": true },
    \\  { "id": "b-3", "name": "Chi nhánh tạm đóng", "isActive": false }
    \\]
;

test "formatVnd formats prices with Vietnamese dot separators" {
    var buf: [32]u8 = undefined;
    try std.testing.expectEqualStrings("0₫", shop_api.formatVnd(&buf, 0));
    try std.testing.expectEqualStrings("25.000₫", shop_api.formatVnd(&buf, 25000));
    try std.testing.expectEqualStrings("28.000₫", shop_api.formatVnd(&buf, 28000));
    try std.testing.expectEqualStrings("1.250.000₫", shop_api.formatVnd(&buf, 1250000));
    try std.testing.expectEqualStrings("-50.000₫", shop_api.formatVnd(&buf, -50000));
}

test "Shop API parses JSON fixtures and resolves counts and categories" {
    var snap = try shop_api.parseSnapshot(
        std.testing.allocator,
        fixture_products_json,
        fixture_categories_json,
        fixture_branches_json,
        142,
    );
    defer snap.deinit();

    try std.testing.expectEqual(@as(usize, 3), snap.products.len);
    try std.testing.expectEqual(@as(usize, 2), snap.active_product_count);
    try std.testing.expectEqual(@as(usize, 3), snap.category_count);
    try std.testing.expectEqual(@as(usize, 2), snap.branch_count);
    try std.testing.expectEqual(@as(u64, 142), snap.response_ms);

    try std.testing.expectEqualStrings("Bánh Tart Trứng Ngàn Lớp Caramel 65g", snap.products[0].name);
    try std.testing.expectEqual(@as(i64, 28000), snap.products[0].price);
    try std.testing.expectEqualStrings("Các Loại Bánh Khác", snap.products[0].category);

    // Fallback lookup from categories list when product.category is null.
    try std.testing.expectEqualStrings("Bánh Mì Kem Tươi", snap.products[1].category);
}

test "Shop tab renders fixture data, cold start waking state, and error fallback" {
    var state = app_view.State.init(std.testing.allocator);
    defer state.deinit();

    var t: ui.Tester = undefined;
    try t.init(std.testing.allocator, .init(&state, app_view.State.view), .{ .width = 720, .height = 480 });
    defer t.deinit();
    t.settle(0.1);

    try t.clickText("Shop");
    t.settle(0.1);

    // Cold start state shows waking message instead of error.
    state.shop.markLoading(t.time);
    t.frame();
    try std.testing.expect(t.hasText("Đang đánh thức server…"));
    try std.testing.expect(!t.hasText("Không tới được"));

    // Load fixture snapshot -> displays online status, response time, counts, and formatted VND prices.
    const snap = try shop_api.parseSnapshot(
        std.testing.allocator,
        fixture_products_json,
        fixture_categories_json,
        fixture_branches_json,
        142,
    );
    state.shop.applySnapshot(snap, t.time);
    t.settle(0.1);

    try std.testing.expect(t.hasText("Đang hoạt động"));
    try std.testing.expect(t.hasText("Phản hồi: 142 ms"));
    try std.testing.expect(t.hasText("Bánh Tart Trứng Ngàn Lớp Caramel 65g"));
    try std.testing.expect(t.hasText("28.000₫"));
    try std.testing.expect(t.hasText("45.000₫"));

    // Subsequent fetch error keeps previous data visible and offers retry button.
    state.shop.applyError(shop_api.ErrorMsg.fromSlice("Mất kết nối mạng"), t.time);
    t.settle(0.1);
    try std.testing.expect(t.hasText("Không tới được"));
    try std.testing.expect(t.hasText("Thử lại"));
    try std.testing.expect(t.hasText("Bánh Tart Trứng Ngàn Lớp Caramel 65g"));
}

test "computeCpuPercent calculates CPU usage from two Windows GetSystemTimes samples" {
    // Windows GetSystemTimes: kernel includes idle.
    // Delta: idle=750, kernel=850, user=150 -> total=1000, busy=250 -> 25.0%
    const prev: pc_stats.CpuSample = .{ .idle = 1000, .kernel = 2000, .user = 500, .valid = true };
    const curr: pc_stats.CpuSample = .{ .idle = 1750, .kernel = 2850, .user = 650, .valid = true };
    try std.testing.expectApproxEqAbs(@as(f32, 25.0), pc_stats.computeCpuPercent(prev, curr), 0.01);

    // 100% busy (idle unchanged)
    const full_busy: pc_stats.CpuSample = .{ .idle = 1000, .kernel = 2500, .user = 1000, .valid = true };
    try std.testing.expectApproxEqAbs(@as(f32, 100.0), pc_stats.computeCpuPercent(prev, full_busy), 0.01);

    // 0% busy (all delta is idle)
    const all_idle: pc_stats.CpuSample = .{ .idle = 2000, .kernel = 3000, .user = 500, .valid = true };
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), pc_stats.computeCpuPercent(prev, all_idle), 0.01);

    // Invalid previous sample returns 0
    try std.testing.expectEqual(@as(f32, 0.0), pc_stats.computeCpuPercent(.{}, curr));
}

test "parseDockerPs parses fixture output for expected Cobi containers" {
    const fixture =
        \\cobi_n8n|Up 3 hours
        \\cobi_postgres|Up 3 hours (healthy)
        \\other_container|Up 1 day
        \\
    ;
    const status = pc_stats.parseDockerPs(fixture);
    try std.testing.expect(status.daemon_running);

    try std.testing.expectEqualStrings("cobi_n8n", status.containers[0].name);
    try std.testing.expect(status.containers[0].running);
    try std.testing.expectEqualStrings("Up 3 hours", status.containers[0].statusText());

    try std.testing.expectEqualStrings("cobi_postgres", status.containers[1].name);
    try std.testing.expect(status.containers[1].running);

    // cobi_adminer not listed -> running == false
    try std.testing.expectEqualStrings("cobi_adminer", status.containers[2].name);
    try std.testing.expect(!status.containers[2].running);
}

test "Pc tab renders system metrics, Docker containers, and n8n online/offline states" {
    var state = app_view.State.init(std.testing.allocator);
    defer state.deinit();

    var t: ui.Tester = undefined;
    try t.init(std.testing.allocator, .init(&state, app_view.State.view), .{ .width = 720, .height = 480 });
    defer t.deinit();
    t.settle(0.1);

    try t.clickText("Máy nhà");
    t.settle(0.1);

    const gib: u64 = 1024 * 1024 * 1024;
    state.pc.applySnapshot(.{
        .cpu_percent = 34.5,
        .ram_used_bytes = 8 * gib,
        .ram_total_bytes = 16 * gib,
        .disk_free_bytes = 120 * gib,
        .disk_total_bytes = 256 * gib,
        .docker = pc_stats.parseDockerPs("cobi_n8n|Up 2 hours\ncobi_postgres|Up 2 hours\ncobi_adminer|Up 2 hours\n"),
        .n8n_online = true,
        .n8n_response_ms = 85,
        .n8n_http_status = 200,
    }, t.time);
    t.settle(0.1);

    try std.testing.expect(t.hasText("34.5%"));
    try std.testing.expect(t.hasText("8.0 GB"));
    try std.testing.expect(t.hasText("120.0 GB"));
    try std.testing.expect(t.hasText("cobi_n8n"));
    try std.testing.expect(t.hasText("cobi_postgres"));
    try std.testing.expect(t.hasText("cobi_adminer"));
    try std.testing.expect(t.hasText("Thông báo đơn hàng đang hoạt động"));

    // Docker stopped + n8n offline (502)
    state.pc.applySnapshot(.{
        .cpu_percent = 12.0,
        .ram_used_bytes = 6 * gib,
        .ram_total_bytes = 16 * gib,
        .disk_free_bytes = 120 * gib,
        .disk_total_bytes = 256 * gib,
        .docker = .{ .daemon_running = false },
        .n8n_online = false,
        .n8n_response_ms = 210,
        .n8n_http_status = 502,
    }, t.time);
    t.settle(0.1);

    try std.testing.expect(t.hasText("Docker chưa bật"));
    try std.testing.expect(t.hasText("n8n đang tắt"));
    try std.testing.expect(t.hasText("Thử lại"));
}
