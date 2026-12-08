//! Cobi Control's root state and VNG Launchpad 3-tab shell: POMODORO, SHOP, MÁY NHÀ.
//! Coordinates non-blocking background refreshes (Shop 60s, Resources 5s, Uptime 60s).
const std = @import("std");
const builtin = @import("builtin");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const theme = @import("theme.zig");

pub const Pomodoro = @import("tabs/pomodoro.zig").Pomodoro;
pub const Shop = @import("tabs/shop.zig").Shop;
pub const Pc = @import("tabs/pc.zig").Pc;
pub const shop_api = @import("data/shop_api.zig");
pub const auth_store = @import("data/auth_store.zig");
pub const pc_stats = @import("data/pc_stats.zig");
pub const uptime_log = @import("data/uptime_log.zig");

pub const tab_labels = [_][]const u8{ "POMODORO", "SHOP", "MÁY NHÀ" };

pub const State = struct {
    gpa: std.mem.Allocator = std.heap.page_allocator,
    live_network: bool = !builtin.is_test,
    active_tab: usize = 0,
    pomodoro: Pomodoro = .{},
    shop: Shop = .{},
    shop_fetcher: shop_api.Fetcher = shop_api.Fetcher.init(std.heap.page_allocator),
    pc: Pc = .{},
    res_fetcher: pc_stats.ResourceFetcher = pc_stats.ResourceFetcher.init(std.heap.page_allocator),
    svc_fetcher: pc_stats.ServiceFetcher = pc_stats.ServiceFetcher.init(std.heap.page_allocator),

    pub fn init(gpa: std.mem.Allocator) State {
        var s: State = .{
            .gpa = gpa,
            .live_network = !builtin.is_test,
            .shop_fetcher = shop_api.Fetcher.init(gpa),
            .res_fetcher = pc_stats.ResourceFetcher.init(gpa),
            .svc_fetcher = pc_stats.ServiceFetcher.init(gpa),
        };
        if (s.live_network) {
            // Load persisted 7-day uptime history immediately so dashboard has data on startup.
            s.pc.services.uptime = uptime_log.loadSummary(gpa);
        }
        return s;
    }

    pub fn deinit(s: *State) void {
        s.shop_fetcher.deinit();
        s.res_fetcher.deinit();
        s.svc_fetcher.deinit();
        s.shop.deinit();
    }

    pub fn view(s: *State, c: *ui.Context) void {
        // Apply unified VNG Launchpad dark charcoal + flame orange theme.
        c.theme_chosen = theme.ui_theme;
        c.theme = theme.ui_theme;

        // Keep Pomodoro ticking on real wall-clock time even while viewing other tabs.
        s.pomodoro.update(c);

        // Coordinate non-blocking background data refreshes.
        s.updateShop(c);
        s.updatePc(c);

        const root = ui.div(c).column().sizeFull().bg(theme.bg_dark);
        defer root.end();

        // Low-cost charcoal grid lines behind the control screen.
        theme.drawGridBackground(c);

        // Top header bar (black bg, 1px orange bottom rule, brand + game tabs + MONITOR · v1)
        s.drawHeaderBar(c);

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

    fn drawHeaderBar(s: *State, c: *ui.Context) void {
        {
            const bar = ui.div(c)
                .row()
                .wFull()
                .px(16)
                .py(10)
                .bg(theme.bg_dark)
                .itemsCenter()
                .justifyBetween()
                .gap(12);
            defer bar.end();

            // Left: COBI CONTROL (bold white + flame orange)
            {
                const brand = ui.div(c).row().itemsCenter().gap(5);
                defer brand.end();
                ui.text(c, "COBI", .{ .size = 16, .weight = .black, .tracking = 0.8, .color = theme.white });
                ui.text(c, "CONTROL", .{ .size = 16, .weight = .black, .tracking = 0.8, .color = theme.orange });
            }

            // Center: Retro-arcade game menu tabs
            {
                const tabs_row = ui.div(c).row().itemsCenter().gap(6);
                defer tabs_row.end();
                for (tab_labels, 0..) |label, idx| {
                    ui.keyInt(c, idx);
                    const active = (s.active_tab == idx);
                    const tab = ui.div(c)
                        .row()
                        .px(12)
                        .py(6)
                        .rounded(6)
                        .bg(if (active) theme.orange else theme.surface_dark)
                        .border(if (active) theme.white else theme.border_dark)
                        .borderW(if (active) 1.5 else 1)
                        .center()
                        .control();
                    defer tab.end();
                    ui.text(c, label, .{
                        .size = 11.5,
                        .weight = .black,
                        .mono = true,
                        .tracking = 1.1,
                        .color = if (active) theme.black else theme.muted,
                    });
                    if (tab.clicked() and !active) {
                        s.active_tab = idx;
                        c.changed = true;
                    }
                }
            }

            // Right: MONITOR · v1 + small global status dot
            {
                const right = ui.div(c).row().itemsCenter().gap(8);
                defer right.end();
                theme.pixelLabel(c, "MONITOR · v1", theme.orange);
                const any_err = s.shop.status == .offline or s.pc.hasGlobalIncident();
                theme.statusDot(c, if (any_err) theme.status_err else theme.status_ok, 8);
            }
        }

        // 1px flame-orange bottom border rule
        _ = c.leaf(.{
            .width = .fill,
            .height = .{ .px = 1 },
            .background = theme.orange,
        }, .none, null);
    }

    fn updateShop(s: *State, c: *ui.Context) void {
        if (s.shop_fetcher.poll()) |result| {
            switch (result) {
                .ok => |snap| s.shop.applySnapshot(snap, c.time),
                .err => |err| s.shop.applyError(err, c.time),
            }
        }

        if (s.shop.consumeLogoutRequest()) {
            if (s.live_network) auth_store.clear();
            s.shop.clearAdminSession();
            c.changed = true;
        }

        if (!s.live_network) return;

        const login_sub = s.shop.consumeLoginSubmit();
        const manual = s.shop.consumeRefreshRequest();
        const due_for_initial = s.active_tab == 1 and !s.shop.has_started_initial_fetch;
        const due_for_auto = s.active_tab == 1 and s.shop.has_started_initial_fetch and
            !s.shop_fetcher.isBusy() and (c.time - s.shop.last_fetch_time >= shop_api.refresh_interval_s);

        if ((login_sub != null or manual or due_for_initial or due_for_auto) and !s.shop_fetcher.isBusy()) {
            if (s.shop_fetcher.start(!s.shop.has_ever_succeeded, s.shop.selected_days, login_sub)) {
                s.shop.markLoading(c.time);
            }
        }

        if (s.shop_fetcher.isBusy()) {
            c.frameIn(0.4);
        } else if (s.active_tab == 1 and s.shop.has_started_initial_fetch) {
            const elapsed = c.time - s.shop.last_fetch_time;
            const next_in: f32 = @floatCast(@max(1.0, shop_api.refresh_interval_s - elapsed));
            c.frameIn(next_in);
        }
    }

    fn updatePc(s: *State, c: *ui.Context) void {
        if (s.res_fetcher.poll()) |res_snap| {
            s.pc.applyResources(res_snap, c.time);
        }
        if (s.svc_fetcher.poll()) |svc_snap| {
            s.pc.applyServices(svc_snap, c.time);
        }

        if (s.pc.consumeOpenDockerRequest()) {
            pc_stats.launchDockerDesktop();
        }

        if (!s.live_network) return;

        const manual = s.pc.consumeRefreshRequest();

        // Fast 5-second local resource monitor (CPU / RAM / C:)
        const due_res_init = s.active_tab == 2 and !s.pc.has_started_initial_resources;
        const due_res_auto = s.active_tab == 2 and s.pc.has_started_initial_resources and
            !s.res_fetcher.isBusy() and (c.time - s.pc.last_resource_time >= pc_stats.resource_refresh_s);
        if ((manual or due_res_init or due_res_auto) and !s.res_fetcher.isBusy()) {
            if (s.res_fetcher.start(s.pc.resources.cpu_sample)) {
                s.pc.markLoadingResources();
            }
        }

        // 60-second service uptime monitor (Render BE, Vercel FE, n8n, Docker + uptime-log.jsonl)
        const due_svc_init = s.active_tab == 2 and !s.pc.has_started_initial_services;
        const due_svc_auto = s.active_tab == 2 and s.pc.has_started_initial_services and
            !s.svc_fetcher.isBusy() and (c.time - s.pc.last_service_time >= pc_stats.service_refresh_s);
        if ((manual or due_svc_init or due_svc_auto) and !s.svc_fetcher.isBusy()) {
            if (s.svc_fetcher.start(!s.pc.has_services)) {
                s.pc.markLoadingServices();
            }
        }

        if (s.res_fetcher.isBusy() or s.svc_fetcher.isBusy()) {
            c.frameIn(0.35);
        } else if (s.active_tab == 2 and s.pc.has_started_initial_resources) {
            const elapsed = c.time - s.pc.last_resource_time;
            const next_in: f32 = @floatCast(@max(0.5, pc_stats.resource_refresh_s - elapsed));
            c.frameIn(next_in);
        }
    }
};
