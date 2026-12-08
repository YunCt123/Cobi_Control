//! Shop tab: displays Cobi Bread backend status, summary counts, and scrollable product list.
//! View is a pure function of state — never performs network I/O directly.
const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const shop_api = @import("../data/shop_api.zig");

pub const Status = enum {
    idle,
    loading,
    online,
    offline,
};

pub const Shop = struct {
    status: Status = .idle,
    snapshot: ?shop_api.ShopSnapshot = null,
    error_msg: shop_api.ErrorMsg = .{},
    has_ever_succeeded: bool = false,
    has_started_initial_fetch: bool = false,
    manual_refresh_requested: bool = false,
    last_fetch_time: f64 = 0,
    loading_started_at: f64 = 0,

    pub fn deinit(s: *Shop) void {
        if (s.snapshot) |*snap| snap.deinit();
        s.snapshot = null;
    }

    pub fn requestRefresh(s: *Shop) void {
        s.manual_refresh_requested = true;
    }

    pub fn consumeRefreshRequest(s: *Shop) bool {
        if (!s.manual_refresh_requested) return false;
        s.manual_refresh_requested = false;
        return true;
    }

    pub fn markLoading(s: *Shop, now: f64) void {
        s.status = .loading;
        s.has_started_initial_fetch = true;
        s.loading_started_at = now;
    }

    pub fn applySnapshot(s: *Shop, snap: shop_api.ShopSnapshot, now: f64) void {
        if (s.snapshot) |*old| old.deinit();
        s.snapshot = snap;
        s.status = .online;
        s.has_ever_succeeded = true;
        s.error_msg = .{};
        s.last_fetch_time = now;
    }

    /// On error, preserve any previously loaded snapshot and show a gentle error status.
    pub fn applyError(s: *Shop, err: shop_api.ErrorMsg, now: f64) void {
        s.status = .offline;
        s.error_msg = err;
        s.last_fetch_time = now;
    }

    pub fn view(s: *Shop, c: *ui.Context) void {
        const th = c.theme;
        const root = ui.div(c).column().sizeFull().p(20).gap(14);
        defer root.end();

        // 1. Backend status bar + manual refresh button
        drawStatusBar(s, c);

        // 2. Summary metric cards (active products, categories, branches)
        {
            const stats_row = ui.div(c).row().wFull().gap(12);
            defer stats_row.end();

            const prod_n: ?usize = if (s.snapshot) |snap| snap.active_product_count else null;
            const cat_n: ?usize = if (s.snapshot) |snap| snap.category_count else null;
            const branch_n: ?usize = if (s.snapshot) |snap| snap.branch_count else null;

            drawStatCard(c, "Sản phẩm đang bán", prod_n, if (th.dark) ui.Color.hex(0xf97316) else ui.Color.hex(0xea580c));
            drawStatCard(c, "Danh mục", cat_n, th.accent);
            drawStatCard(c, "Chi nhánh", branch_n, th.success);
        }

        // 3. Product list panel
        {
            const panel = ui.div(c)
                .column()
                .wFull()
                .grow()
                .rounded(12)
                .bg(th.surface)
                .border(th.border);
            defer panel.end();

            // Panel header
            {
                const hdr = ui.div(c).row().wFull().px(16).py(10).itemsCenter().justifyBetween();
                defer hdr.end();
                ui.text(c, "Danh sách sản phẩm", .{ .size = 14, .weight = .semibold, .color = th.text });
                if (s.snapshot) |snap| {
                    ui.textf(c, .{ .size = 12, .color = th.muted }, "{d} sản phẩm", .{snap.products.len});
                }
            }
            ui.divider(c);

            // Body: waking state / empty error state / scrollable product list
            if (s.snapshot) |snap| {
                if (snap.products.len == 0) {
                    const empty = ui.div(c).column().sizeFull().center().p(20);
                    defer empty.end();
                    ui.text(c, "Chưa có sản phẩm nào.", .{ .size = 14, .color = th.muted });
                } else {
                    ui.scroll(c, .{ .width = .fill, .grow = 1 });
                    defer ui.end(c);

                    for (snap.products, 0..) |prod, idx| {
                        ui.key(c, prod.id);
                        drawProductRow(c, prod, idx > 0);
                    }
                }
            } else if (s.status == .loading) {
                const waking = ui.div(c).column().sizeFull().center().p(24).gap(8);
                defer waking.end();
                const elapsed: u64 = @intFromFloat(@max(0.0, c.time - s.loading_started_at));
                ui.text(c, "Đang đánh thức server…", .{ .size = 16, .weight = .semibold, .color = th.text });
                ui.textf(c, .{ .size = 13, .color = th.muted }, "Server miễn phí có thể cần ~60 giây để khởi động lần đầu ({d}s).", .{elapsed});
            } else if (s.status == .offline) {
                const err_box = ui.div(c).column().sizeFull().center().p(24).gap(10);
                defer err_box.end();
                ui.text(c, "Không thể kết nối tới cửa hàng Cobi Bread.", .{ .size = 15, .weight = .semibold, .color = th.danger });
                if (s.error_msg.len > 0) {
                    ui.text(c, s.error_msg.slice(), .{ .size = 13, .color = th.muted });
                }
                if (ui.button(c, "Thử lại", .{ .variant = .primary, .size = 13 }).clicked) {
                    s.requestRefresh();
                    c.changed = true;
                }
            } else {
                const idle = ui.div(c).column().sizeFull().center().p(20);
                defer idle.end();
                ui.text(c, "Nhấn \"Làm mới\" để tải dữ liệu cửa hàng.", .{ .size = 14, .color = th.muted });
            }
        }
    }
};

fn drawStatusBar(s: *Shop, c: *ui.Context) void {
    const th = c.theme;
    const row = ui.div(c).row().wFull().itemsCenter().justifyBetween().gap(12);
    defer row.end();

    {
        const left = ui.div(c).row().itemsCenter().gap(10);
        defer left.end();

        switch (s.status) {
            .online => {
                ui.badge(c, "Đang hoạt động", th.success);
                if (s.snapshot) |snap| {
                    ui.textf(c, .{ .size = 12, .color = th.muted }, "Phản hồi: {d} ms", .{snap.response_ms});
                }
            },
            .loading => {
                if (!s.has_ever_succeeded) {
                    ui.badge(c, "Đang đánh thức server…", if (th.dark) ui.Color.hex(0xf59e0b) else ui.Color.hex(0xd97706));
                } else {
                    ui.badge(c, "Đang hoạt động", th.success);
                    ui.text(c, "Đang làm mới…", .{ .size = 12, .color = th.muted });
                }
            },
            .offline => {
                ui.badge(c, "Không tới được", th.danger);
                if (s.error_msg.len > 0) {
                    ui.text(c, s.error_msg.slice(), .{ .size = 12, .color = th.muted });
                }
            },
            .idle => {
                ui.badge(c, "Chờ tải dữ liệu", th.muted);
            },
        }
    }

    const btn_label = if (s.status == .offline and s.snapshot != null) "Thử lại" else "Làm mới";
    if (ui.button(c, btn_label, .{
        .variant = .secondary,
        .size = 13,
        .disabled = s.status == .loading,
    }).clicked) {
        s.requestRefresh();
        c.changed = true;
    }
}

fn drawStatCard(c: *ui.Context, title: []const u8, count: ?usize, accent: ui.Color) void {
    const th = c.theme;
    const card = ui.div(c)
        .column()
        .grow()
        .px(16)
        .py(12)
        .rounded(12)
        .bg(th.surface)
        .border(th.border)
        .gap(4);
    defer card.end();

    ui.text(c, title, .{ .size = 12, .weight = .medium, .color = th.muted });
    if (count) |n| {
        ui.textf(c, .{ .size = 26, .weight = .bold, .color = accent }, "{d}", .{n});
    } else {
        ui.text(c, "—", .{ .size = 26, .weight = .bold, .color = th.muted });
    }
}

fn drawProductRow(c: *ui.Context, prod: shop_api.Product, show_top_border: bool) void {
    const th = c.theme;
    const wrapper = ui.div(c).column().wFull();
    defer wrapper.end();

    if (show_top_border) ui.divider(c);

    const row = ui.div(c).row().wFull().px(16).py(10).itemsCenter().justifyBetween().gap(12);
    defer row.end();

    {
        const left = ui.div(c).column().grow().gap(2);
        defer left.end();
        ui.text(c, prod.name, .{ .size = 13.5, .weight = .semibold, .color = th.text });
        ui.text(c, prod.category, .{ .size = 12, .color = th.muted });
    }

    var price_buf: [32]u8 = undefined;
    const price_str = shop_api.formatVnd(&price_buf, prod.price);
    ui.text(c, price_str, .{ .size = 14, .weight = .bold, .mono = true, .color = th.text });
}
