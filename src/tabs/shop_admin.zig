//! Admin Dashboard section of the Shop tab (7 blocks mirroring Cobi Bread web admin).
//! Styled in VNG Launchpad retro-arcade neo-brutalism via src/theme.zig.
const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const theme = @import("../theme.zig");
const shop_api = @import("../data/shop_api.zig");

pub const AdminAction = enum {
    none,
    set_days_7,
    set_days_30,
    logout,
};

pub fn view(admin: *const shop_api.AdminOverview, days: u16, c: *ui.Context) AdminAction {
    var action: AdminAction = .none;

    const col = ui.div(c).column().wFull().gap(10);
    defer col.end();

    // Section header + Logout/Clear saved account button
    {
        const hdr = ui.div(c).row().wFull().itemsCenter().justifyBetween();
        defer hdr.end();
        theme.pixelLabel(c, "ADMIN DASHBOARD · TỔNG QUAN KINH DOANH", theme.orange);
        if (theme.arcadeButton(c, "ĐĂNG XUẤT / XÓA TÀI KHOẢN", .secondary, false)) {
            action = .logout;
        }
    }

    // 1. 4 KPI cards row
    drawKpiRow(&admin.kpis, c);

    // 2. Inventory alert strip (only when expiring > 0 or expired > 0)
    if (admin.kpis.expiring_batches_count > 0 or admin.kpis.expired_batches_count > 0) {
        drawInventoryAlerts(&admin.kpis, c);
    }

    // 3+4. Daily revenue chart and Top 5 products side-by-side so the
    // dashboard fits one screen instead of stacking full-width cards.
    {
        const mid = ui.div(c).row().wFull().gap(12);
        defer mid.end();
        const day_act = drawDailyRevenueChart(admin.daily_revenue, days, 3, c);
        if (day_act != .none) action = day_act;
        if (admin.top_products.len > 0) {
            drawTopProducts(admin.top_products, 2, c);
        }
    }

    // 5 & 6. Branch comparison + Category revenue side-by-side
    if (admin.branch_comparison.len > 0 or admin.category_revenue.len > 0) {
        const split = ui.div(c).row().wFull().gap(12);
        defer split.end();
        drawBranchComparison(admin.branch_comparison, c);
        drawCategoryRevenue(admin.category_revenue, c);
    }

    // 7. Recent 5 orders (live order monitor)
    if (admin.recent_orders.len > 0) {
        drawRecentOrders(admin.recent_orders, c);
    }

    return action;
}

fn drawKpiRow(k: *const shop_api.Kpis, c: *ui.Context) void {
    const row = ui.div(c).row().wFull().gap(10);
    defer row.end();

    // The backend sends no growth fields — only show growth when the
    // payload actually carries it, otherwise show honest context instead
    // of a fake "▲ 0.0%".
    var rev_buf: [32]u8 = undefined;
    var rev_sub_buf: [48]u8 = undefined;
    const rev_sub = if (k.has_growth)
        shop_api.formatGrowth(&rev_sub_buf, k.revenue_growth)
    else
        "Tổng kỳ đang xem";
    drawKpiCard(
        c,
        "DOANH THU KỲ",
        shop_api.formatVnd(&rev_buf, k.total_revenue),
        rev_sub,
        if (k.has_growth)
            (if (k.revenue_growth >= 0) theme.status_ok else theme.status_err)
        else
            theme.muted,
    );

    var ord_buf: [24]u8 = undefined;
    var ord_sub_buf: [48]u8 = undefined;
    const ord_txt = std.fmt.bufPrint(&ord_buf, "{d}", .{k.total_orders}) catch "0";
    const ord_sub = if (k.has_growth)
        shop_api.formatGrowth(&ord_sub_buf, k.orders_growth)
    else
        (std.fmt.bufPrint(&ord_sub_buf, "{d} đơn chờ xác nhận", .{k.pending_orders_count}) catch "Đơn chờ xác nhận");
    drawKpiCard(
        c,
        "TỔNG ĐƠN HÀNG",
        ord_txt,
        ord_sub,
        if (k.has_growth)
            (if (k.orders_growth >= 0) theme.status_ok else theme.status_err)
        else
            (if (k.pending_orders_count > 0) theme.orange else theme.muted),
    );

    var aov_buf: [32]u8 = undefined;
    drawKpiCard(
        c,
        "GIÁ TRỊ ĐƠN TB",
        shop_api.formatVnd(&aov_buf, k.aov),
        "AOV trung bình",
        theme.muted,
    );

    var conv_buf: [24]u8 = undefined;
    var vis_buf: [40]u8 = undefined;
    const conv_txt = std.fmt.bufPrint(&conv_buf, "{d:.1}%", .{k.conversion_rate}) catch "0.0%";
    const vis_txt = std.fmt.bufPrint(&vis_buf, "{d} lượt khách", .{k.total_visitors}) catch "0 lượt khách";
    drawKpiCard(c, "CHUYỂN ĐỔI", conv_txt, vis_txt, theme.muted);
}

fn drawKpiCard(c: *ui.Context, title: []const u8, value: []const u8, sub: []const u8, sub_color: ui.Color) void {
    const card = theme.openHardCard(c, .{
        .grow = 1,
        .pad_x = 12,
        .pad_y = 10,
        .gap = 4,
    });
    defer card.end();

    theme.pixelLabel(c, title, theme.orange);
    theme.displayText(c, value, 18, theme.white);
    ui.text(c, sub, .{ .size = 11.5, .weight = .bold, .color = sub_color });
}

fn drawInventoryAlerts(k: *const shop_api.Kpis, c: *ui.Context) void {
    const border_col = if (k.expired_batches_count > 0) theme.status_err else theme.orange;
    const card = theme.openHardCard(c, .{
        .bg = theme.surface_elev,
        .border = border_col,
        .border_width = 2,
        .shadow_color = border_col,
        .shadow_offset = 3,
        .pad_x = 14,
        .pad_y = 10,
        .gap = 6,
    });
    defer card.end();

    const row = ui.div(c).row().wFull().itemsCenter().justifyBetween().gap(10);
    defer row.end();
    theme.pixelLabel(c, "CẢNH BÁO KHO HÀNG", border_col);

    const chips = ui.div(c).row().gap(8).itemsCenter();
    defer chips.end();
    if (k.expiring_batches_count > 0) {
        theme.chip(c, c.print("{d} lô sắp hết hạn", .{k.expiring_batches_count}), theme.orange, theme.black, theme.black);
    }
    if (k.expired_batches_count > 0) {
        theme.chip(c, c.print("{d} lô đã hết hạn", .{k.expired_batches_count}), theme.status_err, theme.white, theme.black);
    }
}

fn drawDailyRevenueChart(items: []const shop_api.DailyRevenue, days: u16, grow: f32, c: *ui.Context) AdminAction {
    var action: AdminAction = .none;
    const card = theme.openHardCard(c, .{ .grow = grow, .pad_x = 14, .pad_y = 10, .gap = 8 });
    defer card.end();

    {
        const hdr = ui.div(c).row().wFull().itemsCenter().justifyBetween();
        defer hdr.end();
        theme.pixelLabel(c, "BIỂU ĐỒ DOANH THU THEO NGÀY", theme.orange);

        const toggles = ui.div(c).row().gap(6);
        defer toggles.end();
        if (periodPill(c, "7 NGÀY", days == 7)) action = .set_days_7;
        if (periodPill(c, "30 NGÀY", days == 30)) action = .set_days_30;
    }

    if (items.len == 0) {
        ui.text(c, "Chưa có dữ liệu doanh thu trong kỳ.", .{ .size = 12, .color = theme.muted });
        return action;
    }

    var max_rev: i64 = 1;
    for (items) |it| {
        if (it.revenue > max_rev) max_rev = it.revenue;
    }

    // Vertical bar chart
    const chart_h: f32 = 76;
    {
        const bars = ui.div(c).row().wFull().h(chart_h).itemsEnd().gap(3).pt(6);
        defer bars.end();
        for (items, 0..) |it, idx| {
            ui.keyInt(c, idx);
            const ratio: f32 = @floatCast(std.math.clamp(
                @as(f64, @floatFromInt(@max(0, it.revenue))) / @as(f64, @floatFromInt(max_rev)),
                0.0,
                1.0,
            ));
            const h_px: f32 = @max(4.0, (chart_h - 10.0) * ratio);
            const col_bar = ui.div(c).column().grow().hFull().justifyEnd().itemsStretch();
            defer col_bar.end();
            _ = c.leaf(.{
                .width = .fill,
                .height = .{ .px = h_px },
                .radius = 2,
                .background = if (it.revenue > 0) theme.orange else theme.surface_elev,
            }, .none, null);
        }
    }

    // Axis labels (first date, peak revenue, last date)
    {
        const axis = ui.div(c).row().wFull().justifyBetween();
        defer axis.end();
        ui.text(c, shortDate(items[0].date), .{ .size = 10.5, .mono = true, .color = theme.muted });
        var peak_buf: [32]u8 = undefined;
        ui.textf(c, .{ .size = 10.5, .mono = true, .weight = .bold, .color = theme.orange }, "Đỉnh: {s}", .{shop_api.formatVnd(&peak_buf, max_rev)});
        ui.text(c, shortDate(items[items.len - 1].date), .{ .size = 10.5, .mono = true, .color = theme.muted });
    }

    return action;
}

fn periodPill(c: *ui.Context, label: []const u8, active: bool) bool {
    const pill = ui.div(c)
        .row()
        .px(10)
        .py(4)
        .rounded(6)
        .bg(if (active) theme.orange else theme.bg_dark)
        .border(if (active) theme.black else theme.border_dark)
        .borderW(1.5)
        .control();
    defer pill.end();
    ui.text(c, label, .{
        .size = 10.5,
        .weight = .extrabold,
        .mono = true,
        .color = if (active) theme.black else theme.muted,
    });
    if (pill.clicked() and !active) {
        c.changed = true;
        return true;
    }
    return false;
}

fn drawTopProducts(items: []const shop_api.TopProduct, grow: f32, c: *ui.Context) void {
    const card = theme.openHardCard(c, .{ .grow = grow, .pad_x = 14, .pad_y = 10, .gap = 6 });
    defer card.end();

    theme.pixelLabel(c, "TOP SẢN PHẨM BÁN CHẠY", theme.orange);

    for (items, 0..) |prod, i| {
        ui.keyInt(c, i);
        const row = ui.div(c)
            .row()
            .wFull()
            .px(10)
            .py(5)
            .rounded(8)
            .bg(theme.bg_dark)
            .border(theme.border_dark)
            .itemsCenter()
            .justifyBetween()
            .gap(10);
        defer row.end();

        // Medal rank 1-5 + Name & SKU
        {
            const left = ui.div(c).row().grow().itemsCenter().gap(10);
            defer left.end();

            const is_top1 = (i == 0);
            const medal = ui.div(c)
                .row()
                .w(24)
                .h(24)
                .rounded(12)
                .bg(if (is_top1) theme.orange else theme.surface_elev)
                .border(if (is_top1) theme.white else theme.border_dark)
                .borderW(1.5)
                .center();
            ui.textf(c, .{
                .size = 11,
                .weight = .black,
                .mono = true,
                .color = if (is_top1) theme.black else theme.white,
            }, "{d}", .{i + 1});
            medal.end();

            const info = ui.div(c).column().grow().gap(1);
            defer info.end();
            ui.text(c, prod.name, .{ .size = 12.5, .weight = .bold, .color = theme.white, .truncate = .ellipsis });
            if (prod.sku.len > 0) {
                ui.textf(c, .{ .size = 10.5, .mono = true, .color = theme.muted }, "{s} · Đã bán: {d}", .{ prod.sku, prod.units_sold });
            } else {
                ui.textf(c, .{ .size = 10.5, .mono = true, .color = theme.muted }, "Đã bán: {d}", .{prod.units_sold});
            }
        }

        var rev_buf: [32]u8 = undefined;
        ui.text(c, shop_api.formatVnd(&rev_buf, prod.revenue), .{
            .size = 13,
            .weight = .black,
            .mono = true,
            .color = theme.orange,
        });
    }
}

fn drawBranchComparison(branches: []const shop_api.BranchRev, c: *ui.Context) void {
    const card = theme.openHardCard(c, .{ .grow = 1, .pad_x = 14, .pad_y = 10, .gap = 7 });
    defer card.end();

    theme.pixelLabel(c, "DOANH THU THEO CHI NHÁNH", theme.orange);

    var max_rev: i64 = 1;
    for (branches) |b| if (b.revenue > max_rev) {
        max_rev = b.revenue;
    };

    for (branches, 0..) |b, i| {
        ui.keyInt(c, i);
        const col = ui.div(c).column().wFull().gap(3);
        defer col.end();

        {
            const top = ui.div(c).row().wFull().justifyBetween().itemsCenter().gap(6);
            defer top.end();
            ui.text(c, b.name, .{ .size = 12, .weight = .bold, .color = theme.white, .truncate = .ellipsis });
            var rev_buf: [32]u8 = undefined;
            ui.textf(c, .{ .size = 11, .mono = true, .color = theme.muted }, "{d} đơn · {s}", .{ b.orders, shop_api.formatVnd(&rev_buf, b.revenue) });
        }

        const ratio: f32 = @floatCast(std.math.clamp(
            @as(f64, @floatFromInt(@max(0, b.revenue))) / @as(f64, @floatFromInt(max_rev)),
            0.0,
            1.0,
        ));
        drawFlatBar(c, ratio, theme.orange);
    }
}

fn drawCategoryRevenue(cats: []const shop_api.CategoryRev, c: *ui.Context) void {
    const card = theme.openHardCard(c, .{ .grow = 1, .pad_x = 14, .pad_y = 10, .gap = 7 });
    defer card.end();

    theme.pixelLabel(c, "DOANH THU THEO DANH MỤC", theme.orange);

    for (cats, 0..) |cat, i| {
        ui.keyInt(c, i);
        const col = ui.div(c).column().wFull().gap(3);
        defer col.end();

        {
            const top = ui.div(c).row().wFull().justifyBetween().itemsCenter().gap(6);
            defer top.end();
            ui.text(c, cat.name, .{ .size = 12, .weight = .bold, .color = theme.white, .truncate = .ellipsis });
            ui.textf(c, .{ .size = 11, .mono = true, .weight = .bold, .color = theme.orange }, "{d:.1}%", .{cat.percentage});
        }

        const ratio: f32 = @floatCast(std.math.clamp(cat.percentage / 100.0, 0.0, 1.0));
        drawFlatBar(c, ratio, theme.orange);
    }
}

fn drawRecentOrders(orders: []const shop_api.RecentOrder, c: *ui.Context) void {
    const card = theme.openHardCard(c, .{ .pad_x = 14, .pad_y = 10, .gap = 6 });
    defer card.end();

    {
        const hdr = ui.div(c).row().wFull().itemsCenter().justifyBetween();
        defer hdr.end();
        theme.pixelLabel(c, "ĐƠN HÀNG MỚI NHẤT", theme.orange);
        theme.pixelLabel(c, "LIVE ORDER MONITOR", theme.muted);
    }

    for (orders) |ord| {
        ui.key(c, ord.id);
        const row = ui.div(c)
            .row()
            .wFull()
            .px(10)
            .py(5)
            .rounded(8)
            .bg(theme.bg_dark)
            .border(theme.border_dark)
            .itemsCenter()
            .justifyBetween()
            .gap(8);
        defer row.end();

        {
            const left = ui.div(c).row().itemsCenter().gap(8);
            defer left.end();
            ui.text(c, ord.code, .{ .size = 12.5, .weight = .bold, .mono = true, .color = theme.white });
            const st_col = orderStatusColor(ord.status);
            theme.chip(c, ord.status, st_col, if (std.meta.eql(st_col, theme.orange)) theme.black else theme.white, theme.black);
        }

        {
            const right = ui.div(c).row().itemsCenter().gap(10);
            defer right.end();
            var amt_buf: [32]u8 = undefined;
            ui.text(c, shop_api.formatVnd(&amt_buf, ord.total_amount), .{
                .size = 12.5,
                .weight = .black,
                .mono = true,
                .color = theme.orange,
            });
            ui.text(c, ord.time_hhmm, .{ .size = 11.5, .mono = true, .color = theme.muted });
        }
    }
}

fn drawFlatBar(c: *ui.Context, ratio: f32, color: ui.Color) void {
    const track = ui.div(c).row().wFull().h(7).rounded(3).bg(theme.bg_dark).border(theme.border_dark);
    defer track.end();
    if (ratio > 0.01) {
        _ = c.leaf(.{ .grow = ratio, .height = .fill, .radius = 2, .background = color }, .none, null);
    }
    if (ratio < 0.99) {
        _ = c.leaf(.{ .grow = 1.0 - ratio, .height = .fill }, .none, null);
    }
}

fn orderStatusColor(status: []const u8) ui.Color {
    if (std.ascii.eqlIgnoreCase(status, "COMPLETED") or std.ascii.eqlIgnoreCase(status, "DELIVERED")) return theme.status_ok;
    if (std.ascii.eqlIgnoreCase(status, "CANCELLED") or std.ascii.eqlIgnoreCase(status, "FAILED")) return theme.status_err;
    return theme.orange;
}

fn shortDate(date: []const u8) []const u8 {
    // "2026-12-08" -> "12-08"
    if (date.len >= 10) return date[5..10];
    return date;
}
