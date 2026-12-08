//! Cobi Control's root state and 3-tab shell: Pomodoro, Shop, Máy nhà.
//! Coordinates background data refreshes without blocking the UI.
const std = @import("std");
const builtin = @import("builtin");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const kit = nanoui.kit;

pub const Pomodoro = @import("tabs/pomodoro.zig").Pomodoro;
pub const Shop = @import("tabs/shop.zig").Shop;
pub const Pc = @import("tabs/pc.zig").Pc;
pub const shop_api = @import("data/shop_api.zig");
pub const pc_stats = @import("data/pc_stats.zig");

pub const tab_labels = [_][]const u8{ "Pomodoro", "Shop", "Máy nhà" };

pub const State = struct {
    gpa: std.mem.Allocator = std.heap.page_allocator,
    live_network: bool = !builtin.is_test,
    active_tab: usize = 0,
    pomodoro: Pomodoro = .{},
    shop: Shop = .{},
    shop_fetcher: shop_api.Fetcher = shop_api.Fetcher.init(std.heap.page_allocator),
    pc: Pc = .{},
    pc_fetcher: pc_stats.Fetcher = pc_stats.Fetcher.init(std.heap.page_allocator),

    pub fn init(gpa: std.mem.Allocator) State {
        return .{
            .gpa = gpa,
            .live_network = !builtin.is_test,
            .shop_fetcher = shop_api.Fetcher.init(gpa),
            .pc_fetcher = pc_stats.Fetcher.init(gpa),
        };
    }

    pub fn deinit(s: *State) void {
        s.shop_fetcher.deinit();
        s.pc_fetcher.deinit();
        s.shop.deinit();
    }

    pub fn view(s: *State, c: *ui.Context) void {
        // Keep Pomodoro ticking on real wall-clock time even while viewing other tabs.
        s.pomodoro.update(c);

        // Coordinate Shop and Máy nhà background data refreshes (non-blocking).
        s.updateShop(c);
        s.updatePc(c);

        const th = c.theme;
        const root = ui.div(c).column().sizeFull();
        defer root.end();

        // Top navigation bar
        {
            const bar = ui.div(c)
                .row()
                .wFull()
                .px(20)
                .py(12)
                .bg(th.surface)
                .itemsCenter()
                .justifyBetween();
            defer bar.end();

            ui.text(c, "Cobi Control", .{ .size = 16, .weight = .bold, .color = th.text });
            _ = kit.tabs(c, &tab_labels, &s.active_tab, .{ .variant = .segmented, .size = .md });
        }

        ui.divider(c);

        // Active tab body
        {
            const body = ui.div(c).column().wFull().grow();
            defer body.end();

            switch (s.active_tab) {
                0 => s.pomodoro.view(c),
                1 => s.shop.view(c),
                2 => s.pc.view(c),
                else => s.pomodoro.view(c),
            }
        }
    }

    fn updateShop(s: *State, c: *ui.Context) void {
        // 1. Poll any completed background fetch result.
        if (s.shop_fetcher.poll()) |result| {
            switch (result) {
                .ok => |snap| s.shop.applySnapshot(snap, c.time),
                .err => |err| s.shop.applyError(err, c.time),
            }
        }

        if (!s.live_network) return;

        // 2. Decide whether to kick off a new background fetch.
        const manual = s.shop.consumeRefreshRequest();
        const due_for_initial = s.active_tab == 1 and !s.shop.has_started_initial_fetch;
        const due_for_auto = s.active_tab == 1 and s.shop.has_started_initial_fetch and
            !s.shop_fetcher.isBusy() and (c.time - s.shop.last_fetch_time >= shop_api.refresh_interval_s);

        if ((manual or due_for_initial or due_for_auto) and !s.shop_fetcher.isBusy()) {
            const wake_ctx: ?*anyopaque = if (c.waker) |w| w.ctx else null;
            const wake_fn: ?shop_api.WakeFn = if (c.waker != null) wakeFromContext else null;
            if (s.shop_fetcher.start(!s.shop.has_ever_succeeded, wake_fn, wake_ctx)) {
                s.shop.markLoading(c.time);
            }
        }

        // 3. Schedule periodic wakeup while loading (elapsed timer + poll) or on Shop tab (30s refresh).
        if (s.shop_fetcher.isBusy()) {
            c.frameIn(0.5);
        } else if (s.active_tab == 1 and s.shop.has_started_initial_fetch) {
            const elapsed = c.time - s.shop.last_fetch_time;
            const next_in: f32 = @floatCast(@max(1.0, shop_api.refresh_interval_s - elapsed));
            c.frameIn(next_in);
        }
    }

    fn updatePc(s: *State, c: *ui.Context) void {
        if (s.pc_fetcher.poll()) |snap| {
            s.pc.applySnapshot(snap, c.time);
        }

        if (!s.live_network) return;

        const manual = s.pc.consumeRefreshRequest();
        const due_for_initial = s.active_tab == 2 and !s.pc.has_started_initial_fetch;
        const due_for_auto = s.active_tab == 2 and s.pc.has_started_initial_fetch and
            !s.pc_fetcher.isBusy() and (c.time - s.pc.last_fetch_time >= pc_stats.refresh_interval_s);

        if ((manual or due_for_initial or due_for_auto) and !s.pc_fetcher.isBusy()) {
            if (s.pc_fetcher.start(s.pc.snapshot.cpu_sample)) {
                s.pc.markLoading();
            }
        }

        if (s.pc_fetcher.isBusy()) {
            c.frameIn(0.4);
        } else if (s.active_tab == 2 and s.pc.has_started_initial_fetch) {
            const elapsed = c.time - s.pc.last_fetch_time;
            const next_in: f32 = @floatCast(@max(0.5, pc_stats.refresh_interval_s - elapsed));
            c.frameIn(next_in);
        }
    }
};

fn wakeFromContext(_: ?*anyopaque) void {
    // Polling via c.frameIn(0.5) handles UI wakeup safely without lifetime coupling.
}
