//! Offscreen UI behavior tests driven by ui.Tester.
const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const app_view = @import("app.zig");
const pomodoro = @import("tabs/pomodoro.zig");

test "Pomodoro default state shows 25:00 and 0 sessions" {
    var state: app_view.State = .{};
    var t: ui.Tester = undefined;
    try t.init(std.testing.allocator, .init(&state, app_view.State.view), .{ .width = 480, .height = 360 });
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
    try t.init(std.testing.allocator, .init(&state, app_view.State.view), .{ .width = 480, .height = 360 });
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
    try t.init(std.testing.allocator, .init(&state, app_view.State.view), .{ .width = 480, .height = 360 });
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
    try t.init(std.testing.allocator, .init(&state, app_view.State.view), .{ .width = 480, .height = 360 });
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
