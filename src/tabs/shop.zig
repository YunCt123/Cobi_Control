//! Shop tab: VNG Launchpad styled Admin Dashboard mirror + Peach-Cream product catalog.
//! View is a pure function of state — never performs network I/O directly.
const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const theme = @import("../theme.zig");
const shop_api = @import("../data/shop_api.zig");
const shop_admin = @import("shop_admin.zig");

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
    logout_requested: bool = false,
    login_submitted: bool = false,
    selected_days: u16 = 30,
    last_fetch_time: f64 = 0,
    loading_started_at: f64 = 0,

    // Admin login form buffers (only shown once until saved via Windows DPAPI)
    email_buf: ui.TextBuffer = .{},
    password_buf: ui.TextBuffer = .{},

    pub fn deinit(s: *Shop) void {
        if (s.snapshot) |*snap| snap.deinit();
        s.snapshot = null;
        s.email_buf.deinit();
        s.password_buf.deinit();
    }

    pub fn requestRefresh(s: *Shop) void {
        s.manual_refresh_requested = true;
    }

    pub fn consumeRefreshRequest(s: *Shop) bool {
        if (!s.manual_refresh_requested) return false;
        s.manual_refresh_requested = false;
        return true;
    }

    pub fn consumeLogoutRequest(s: *Shop) bool {
        if (!s.logout_requested) return false;
        s.logout_requested = false;
        return true;
    }

    pub fn consumeLoginSubmit(s: *Shop) ?shop_api.LoginSubmit {
        if (!s.login_submitted) return null;
        s.login_submitted = false;
        const email = std.mem.trim(u8, s.email_buf.text(), " \t\r\n");
        const pass = s.password_buf.text();
        if (email.len == 0 or pass.len == 0) return null;
        return .{ .email = email, .password = pass };
    }

    pub fn clearPasswordInput(s: *Shop) void {
        s.password_buf.clear();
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
        if (s.snapshot.?.auth_state == .authenticated) {
            s.password_buf.clear();
        }
    }

    /// On API error, preserve previously loaded data and display last updated HH:MM.
    pub fn applyError(s: *Shop, err: shop_api.ErrorMsg, now: f64) void {
        s.status = .offline;
        s.error_msg = err;
        s.last_fetch_time = now;
    }

    pub fn clearAdminSession(s: *Shop) void {
        if (s.snapshot) |*snap| {
            snap.admin = null;
            snap.auth_state = .logged_out;
        }
        s.email_buf.clear();
        s.password_buf.clear();
    }

    pub fn view(s: *Shop, c: *ui.Context) void {
        ui.scroll(c, .{ .width = .fill, .grow = 1 });
        defer ui.end(c);

        const content = ui.div(c).column().wFull().p(12).gap(10);
        defer content.end();

        // 1. Hero backend status card
        drawBackendHero(s, c);

        // 2. Top 4 public stat cards (SẢN PHẨM, DANH MỤC, CHI NHÁNH, PHẢN HỒI)
        drawPublicStatsRow(s, c);

        // 3. Admin Dashboard (7 blocks) OR Admin Login card
        if (s.snapshot) |*snap| {
            if (snap.admin) |*admin| {
                switch (shop_admin.view(admin, s.selected_days, c)) {
                    .none => {},
                    .set_days_7 => {
                        s.selected_days = 7;
                        s.requestRefresh();
                    },
                    .set_days_30 => {
                        s.selected_days = 30;
                        s.requestRefresh();
                    },
                    .logout => {
                        s.logout_requested = true;
                    },
                }
            } else {
                drawAdminLoginCard(s, snap.auth_state, c);
            }
        } else {
            drawAdminLoginCard(s, .logged_out, c);
        }

        // 4. Peach-cream product catalog ("đổi màn chơi" light rhythm on dark screen)
        drawCreamProductCatalog(s, c);
    }
};

fn drawBackendHero(s: *Shop, c: *ui.Context) void {
    const is_err = (s.status == .offline);
    const card = theme.openHardCard(c, .{
        .bg = theme.surface_dark,
        .border = if (is_err) theme.status_err else theme.orange,
        .border_width = 2,
        .shadow_color = if (is_err) theme.status_err else theme.black,
        .shadow_offset = 5,
        .pad_x = 14,
        .pad_y = 8,
        .gap = 4,
    });
    defer card.end();

    const top = ui.div(c).row().wFull().itemsCenter().justifyBetween().gap(12);
    defer top.end();

    {
        const left = ui.div(c).column().grow().gap(4);
        defer left.end();

        theme.pixelLabel(c, "TRẠNG THÁI BACKEND", theme.orange);

        const line = ui.div(c).row().itemsCenter().gap(10);
        defer line.end();

        switch (s.status) {
            .online => {
                theme.statusDot(c, theme.status_ok, 10);
                theme.displayText(c, "Đang hoạt động", 16, theme.white);
                if (s.snapshot) |snap| {
                    ui.textf(c, .{ .size = 14, .weight = .black, .mono = true, .color = theme.orange }, "{d} ms", .{snap.response_ms});
                }
            },
            .loading => {
                if (!s.has_ever_succeeded) {
                    theme.statusDot(c, theme.orange, 10);
                    theme.displayText(c, "Đang đánh thức server…", 15, theme.white);
                } else {
                    theme.statusDot(c, theme.status_ok, 10);
                    theme.displayText(c, "Đang hoạt động", 16, theme.white);
                    ui.text(c, "Đang làm mới…", .{ .size = 12, .mono = true, .color = theme.orange });
                }
            },
            .offline => {
                theme.statusDot(c, theme.status_err, 10);
                theme.displayText(c, "Không tới được", 16, theme.white);
                if (s.snapshot) |snap| {
                    ui.textf(c, .{ .size = 11.5, .mono = true, .color = theme.muted }, "Cập nhật lần cuối {s}", .{snap.updatedText()});
                }
            },
            .idle => {
                theme.statusDot(c, theme.status_off, 10);
                theme.displayText(c, "Chờ kết nối", 15, theme.muted);
            },
        }

        if (s.status == .offline and s.error_msg.len > 0) {
            ui.text(c, s.error_msg.slice(), .{ .size = 12, .color = theme.muted });
        }
    }

    const btn_txt = if (s.status == .offline) "Thử lại" else "Làm mới";
    if (theme.arcadeButton(c, btn_txt, .primary, s.status == .loading)) {
        s.requestRefresh();
    }

    // Animated XP bar during Render cold start (~60s)
    if (s.status == .loading and !s.has_ever_succeeded) {
        const elapsed: f32 = @floatCast(@max(0.0, c.time - s.loading_started_at));
        const ratio = @min(0.92, elapsed / 60.0);
        var sec_buf: [16]u8 = undefined;
        const sec_txt = std.fmt.bufPrint(&sec_buf, "{d}s", .{@as(u64, @intFromFloat(elapsed))}) catch "0s";
        theme.xpBar(c, ratio, 12, theme.orange, sec_txt);
    }
}

fn drawPublicStatsRow(s: *Shop, c: *ui.Context) void {
    // Slim one-line counts strip (was 4 tall cards duplicating the hero's
    // latency) — the dashboard KPIs below carry the detail now.
    if (s.snapshot) |snap| {
        const row = ui.div(c).row().wFull().itemsCenter().gap(8);
        defer row.end();
        ui.textf(c, .{ .size = 11.5, .mono = true, .weight = .bold, .color = theme.muted }, "{d} SẢN PHẨM · {d} DANH MỤC · {d} CHI NHÁNH · CẬP NHẬT {s}", .{
            snap.active_product_count,
            snap.category_count,
            snap.branch_count,
            snap.updatedText(),
        });
    }
}

fn drawAdminLoginCard(s: *Shop, auth_state: shop_api.AuthState, c: *ui.Context) void {
    const card = theme.openHardCard(c, .{
        .bg = theme.surface_dark,
        .border = theme.border_dark,
        .border_width = 1.5,
        .shadow_color = theme.black,
        .shadow_offset = 4,
        .pad_x = 16,
        .pad_y = 14,
        .gap = 10,
    });
    defer card.end();

    {
        const hdr = ui.div(c).row().wFull().itemsCenter().justifyBetween();
        defer hdr.end();
        theme.pixelLabel(c, "CẦN ĐĂNG NHẬP ADMIN", theme.orange);
        ui.text(c, "Lưu mã hóa Windows DPAPI · chỉ đăng nhập 1 lần", .{ .size = 11, .color = theme.muted });
    }

    if (auth_state == .invalid_credentials) {
        ui.text(c, "Email hoặc mật khẩu admin không đúng (hoặc đã thay đổi). Vui lòng nhập lại.", .{
            .size = 12,
            .weight = .bold,
            .color = theme.status_err,
        });
    } else {
        ui.text(c, "Đăng nhập tài khoản admin Cobi Bread để xem doanh thu, biểu đồ, tồn kho và đơn hàng mới nhất.", .{
            .size = 12,
            .color = theme.muted,
            .wrap = true,
        });
    }

    const form = ui.div(c).row().wFull().itemsCenter().gap(10);
    defer form.end();

    const email_res = ui.textField(c, &s.email_buf, .{
        .placeholder = "Email admin...",
        .width = .{ .px = 230 },
        .size = 13,
    });
    const pass_res = ui.textField(c, &s.password_buf, .{
        .placeholder = "Mật khẩu...",
        .password = true,
        .width = .{ .px = 190 },
        .size = 13,
    });

    const can_submit = s.status != .loading and s.email_buf.text().len > 0 and s.password_buf.text().len > 0;
    if (theme.arcadeButton(c, "Đăng nhập", .primary, !can_submit) or ((email_res.submitted or pass_res.submitted) and can_submit)) {
        s.login_submitted = true;
        c.changed = true;
    }
}

fn drawCreamProductCatalog(s: *Shop, c: *ui.Context) void {
    const outer = theme.openHardCard(c, .{
        .bg = theme.cream,
        .border = theme.ink_dark,
        .border_width = 2,
        .shadow_color = theme.black,
        .shadow_offset = 5,
        .radius = 12,
        .pad_x = 12,
        .pad_y = 12,
        .gap = 8,
    });
    defer outer.end();

    {
        const hdr = ui.div(c).row().wFull().itemsCenter().justifyBetween();
        defer hdr.end();
        theme.pixelLabel(c, "DANH SÁCH SẢN PHẨM", theme.ink_dark);
        if (s.snapshot) |snap| {
            theme.chip(c, c.print("{d} MÓN", .{snap.products.len}), theme.white, theme.ink_dark, theme.ink_dark);
        }
    }

    if (s.snapshot) |snap| {
        if (snap.products.len == 0) {
            ui.text(c, "Chưa có sản phẩm nào.", .{ .size = 13, .color = theme.muted_on_cream });
            return;
        }
        // Two products per row — the single-column list doubled the
        // scroll length of the whole tab.
        var i: usize = 0;
        while (i < snap.products.len) : (i += 2) {
            const row = ui.div(c).row().wFull().gap(8);
            defer row.end();
            ui.key(c, snap.products[i].id);
            drawCreamProductItem(c, snap.products[i]);
            if (i + 1 < snap.products.len) {
                ui.key(c, snap.products[i + 1].id);
                drawCreamProductItem(c, snap.products[i + 1]);
            } else {
                _ = c.leaf(.{ .grow = 1.0 }, .none, null);
            }
        }
    } else {
        ui.text(c, "Đang chờ tải danh sách bánh từ cửa hàng…", .{ .size = 13, .color = theme.muted_on_cream });
    }
}

fn drawCreamProductItem(c: *ui.Context, prod: shop_api.Product) void {
    const item_card = theme.openHardCard(c, .{
        .grow = 1,
        .bg = theme.white,
        .border = theme.ink_dark,
        .border_width = 2,
        .shadow_color = theme.ink_dark,
        .shadow_offset = 3,
        .radius = 10,
        .pad_x = 12,
        .pad_y = 7,
        .gap = 0,
    });
    defer item_card.end();

    const row = ui.div(c).row().wFull().itemsCenter().justifyBetween().gap(10);
    defer row.end();

    {
        const left = ui.div(c).column().grow().gap(5);
        defer left.end();
        ui.text(c, prod.name, .{ .size = 13.5, .weight = .extrabold, .color = theme.ink_dark });
        const chip_row = ui.div(c).row();
        theme.chip(c, prod.category, theme.cream, theme.ink_dark, theme.ink_dark);
        chip_row.end();
    }

    var price_buf: [32]u8 = undefined;
    ui.text(c, shop_api.formatVnd(&price_buf, prod.price), .{
        .size = 15,
        .weight = .black,
        .mono = true,
        .color = theme.orange,
    });
}
