//! Máy nhà tab: displays local Windows CPU, RAM, C: disk, Docker containers,
//! and n8n Funnel health status. Pure view of state — no direct OS/network calls.
const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const pc_stats = @import("../data/pc_stats.zig");

pub const Pc = struct {
    has_data: bool = false,
    loading: bool = false,
    has_started_initial_fetch: bool = false,
    manual_refresh_requested: bool = false,
    last_fetch_time: f64 = 0,
    snapshot: pc_stats.PcSnapshot = .{},

    pub fn requestRefresh(s: *Pc) void {
        s.manual_refresh_requested = true;
    }

    pub fn consumeRefreshRequest(s: *Pc) bool {
        if (!s.manual_refresh_requested) return false;
        s.manual_refresh_requested = false;
        return true;
    }

    pub fn markLoading(s: *Pc) void {
        s.loading = true;
        s.has_started_initial_fetch = true;
    }

    pub fn applySnapshot(s: *Pc, snap: pc_stats.PcSnapshot, now: f64) void {
        s.snapshot = snap;
        s.has_data = true;
        s.loading = false;
        s.last_fetch_time = now;
    }

    pub fn view(s: *Pc, c: *ui.Context) void {
        const th = c.theme;
        const root = ui.div(c).column().sizeFull().p(20).gap(14);
        defer root.end();

        // 1. Header status bar
        {
            const bar = ui.div(c).row().wFull().itemsCenter().justifyBetween().gap(12);
            defer bar.end();

            {
                const left = ui.div(c).row().itemsCenter().gap(10);
                defer left.end();

                if (s.loading and !s.has_data) {
                    ui.badge(c, "Đang đo số liệu…", th.accent);
                } else {
                    ui.badge(c, "Theo dõi Máy nhà", th.success);
                    ui.text(c, if (s.loading) "Đang làm mới…" else "Tự làm mới mỗi 5 giây", .{
                        .size = 12,
                        .color = th.muted,
                    });
                }
            }

            if (ui.button(c, "Làm mới", .{
                .variant = .secondary,
                .size = 13,
                .disabled = s.loading,
            }).clicked) {
                s.requestRefresh();
                c.changed = true;
            }
        }

        // 2. System metrics row: CPU, RAM, Disk C:
        {
            const row = ui.div(c).row().wFull().gap(12);
            defer row.end();

            if (s.has_data) {
                const snap = &s.snapshot;

                // CPU card
                var cpu_buf: [24]u8 = undefined;
                const cpu_val = std.fmt.bufPrint(&cpu_buf, "{d:.1}%", .{snap.cpu_percent}) catch "0%";
                drawMetricCard(c, "CPU", cpu_val, "Hiệu suất xử lý", snap.cpu_percent / 100.0, usageColor(snap.cpu_percent, th));

                // RAM card
                var used_buf: [24]u8 = undefined;
                var total_buf: [24]u8 = undefined;
                const ram_used = pc_stats.formatGb(&used_buf, snap.ram_used_bytes);
                const ram_total = pc_stats.formatGb(&total_buf, snap.ram_total_bytes);
                const ram_pct = snap.ramPercent();
                var ram_sub: [48]u8 = undefined;
                const ram_sub_str = std.fmt.bufPrint(&ram_sub, "Tổng {s} ({d:.0}%)", .{ ram_total, ram_pct }) catch ram_total;
                drawMetricCard(c, "RAM đã dùng", ram_used, ram_sub_str, ram_pct / 100.0, usageColor(ram_pct, th));

                // Disk C: card
                var free_buf: [24]u8 = undefined;
                var dtotal_buf: [24]u8 = undefined;
                const disk_free = pc_stats.formatGb(&free_buf, snap.disk_free_bytes);
                const disk_total = pc_stats.formatGb(&dtotal_buf, snap.disk_total_bytes);
                const disk_used_pct = snap.diskUsedPercent();
                var disk_sub: [48]u8 = undefined;
                const disk_sub_str = std.fmt.bufPrint(&disk_sub, "Tổng {s} (đã dùng {d:.0}%)", .{ disk_total, disk_used_pct }) catch disk_total;
                drawMetricCard(c, "Ổ C: còn trống", disk_free, disk_sub_str, disk_used_pct / 100.0, usageColor(disk_used_pct, th));
            } else {
                drawMetricCard(c, "CPU", "—", "Đang đọc…", 0, th.muted);
                drawMetricCard(c, "RAM đã dùng", "—", "Đang đọc…", 0, th.muted);
                drawMetricCard(c, "Ổ C: còn trống", "—", "Đang đọc…", 0, th.muted);
            }
        }

        // 3. Services row: Docker containers (left) + n8n Funnel (right)
        {
            const row = ui.div(c).row().wFull().grow().gap(12);
            defer row.end();

            drawDockerPanel(s, c);
            drawN8nPanel(s, c);
        }
    }
};

fn usageColor(percent: f32, th: ui.Theme) ui.Color {
    if (percent >= 85.0) return th.danger;
    if (percent >= 65.0) return if (th.dark) ui.Color.hex(0xf59e0b) else ui.Color.hex(0xd97706);
    return th.accent;
}

fn drawMetricCard(c: *ui.Context, title: []const u8, value: []const u8, subtitle: []const u8, ratio: f32, color: ui.Color) void {
    const th = c.theme;
    const card = ui.div(c)
        .column()
        .grow()
        .px(16)
        .py(12)
        .rounded(12)
        .bg(th.surface)
        .border(th.border)
        .gap(6);
    defer card.end();

    ui.text(c, title, .{ .size = 12, .weight = .medium, .color = th.muted });
    ui.text(c, value, .{ .size = 22, .weight = .bold, .mono = true, .color = th.text });

    // Compact progress bar
    {
        const track = ui.div(c).row().wFull().h(6).rounded(3).bg(th.track);
        defer track.end();
        const clamped = std.math.clamp(ratio, 0.0, 1.0);
        if (clamped > 0.01) {
            _ = c.leaf(.{ .grow = clamped, .height = .fill, .radius = 3, .background = color }, .none, null);
        }
        if (clamped < 0.99) {
            _ = c.leaf(.{ .grow = 1.0 - clamped, .height = .fill }, .none, null);
        }
    }

    ui.text(c, subtitle, .{ .size = 11.5, .color = th.muted });
}

fn drawDockerPanel(s: *Pc, c: *ui.Context) void {
    const th = c.theme;
    const panel = ui.div(c)
        .column()
        .grow()
        .hFull()
        .rounded(12)
        .bg(th.surface)
        .border(th.border);
    defer panel.end();

    {
        const hdr = ui.div(c).row().wFull().px(16).py(10).itemsCenter().justifyBetween();
        defer hdr.end();
        ui.text(c, "Docker Containers", .{ .size = 14, .weight = .semibold, .color = th.text });
        if (!s.has_data) {
            ui.badge(c, "Đang kiểm tra", th.muted);
        } else if (s.snapshot.docker.daemon_running) {
            ui.badge(c, "Đang chạy", th.success);
        } else {
            ui.badge(c, "Docker chưa bật", if (th.dark) ui.Color.hex(0xf59e0b) else ui.Color.hex(0xd97706));
        }
    }
    ui.divider(c);

    if (!s.has_data) {
        const box = ui.div(c).column().sizeFull().center().p(16);
        defer box.end();
        ui.text(c, "Đang kiểm tra trạng thái Docker…", .{ .size = 13, .color = th.muted });
        return;
    }

    if (!s.snapshot.docker.daemon_running) {
        const box = ui.div(c).column().sizeFull().center().p(16).gap(6);
        defer box.end();
        ui.text(c, "Docker chưa bật", .{ .size = 15, .weight = .semibold, .color = th.text });
        ui.text(c, "Mở Docker Desktop để theo dõi cobi_n8n, cobi_postgres và cobi_adminer.", .{
            .size = 12,
            .color = th.muted,
            .wrap = true,
        });
        return;
    }

    const list = ui.div(c).column().wFull().grow().p(12).gap(8);
    defer list.end();
    for (&s.snapshot.docker.containers) |*item| {
        ui.key(c, item.name);
        const row = ui.div(c)
            .row()
            .wFull()
            .px(12)
            .py(8)
            .rounded(8)
            .bg(th.background)
            .itemsCenter()
            .justifyBetween()
            .gap(8);
        defer row.end();

        {
            const left = ui.div(c).column().grow().gap(2);
            defer left.end();
            ui.text(c, item.name, .{ .size = 13, .weight = .semibold, .mono = true, .color = th.text });
            ui.text(c, item.statusText(), .{ .size = 11.5, .color = th.muted });
        }

        ui.badge(c, if (item.running) "Up" else "Tắt", if (item.running) th.success else th.danger);
    }
}

fn drawN8nPanel(s: *Pc, c: *ui.Context) void {
    const th = c.theme;
    const panel = ui.div(c)
        .column()
        .grow()
        .hFull()
        .rounded(12)
        .bg(th.surface)
        .border(th.border);
    defer panel.end();

    {
        const hdr = ui.div(c).row().wFull().px(16).py(10).itemsCenter().justifyBetween();
        defer hdr.end();
        ui.text(c, "Thông báo đơn hàng (n8n)", .{ .size = 14, .weight = .semibold, .color = th.text });
        if (!s.has_data) {
            ui.badge(c, "Đang kiểm tra", th.muted);
        } else if (s.snapshot.n8n_online) {
            ui.badge(c, "Hoạt động", th.success);
        } else {
            ui.badge(c, "n8n đang tắt", th.danger);
        }
    }
    ui.divider(c);

    const body = ui.div(c).column().sizeFull().center().p(20).gap(10);
    defer body.end();

    if (!s.has_data) {
        ui.text(c, "Đang kiểm tra kết nối n8n…", .{ .size = 13, .color = th.muted });
        return;
    }

    if (s.snapshot.n8n_online) {
        ui.text(c, "Thông báo đơn hàng đang hoạt động", .{ .size = 15, .weight = .semibold, .color = th.success });
        ui.textf(c, .{ .size = 12.5, .color = th.muted }, "Phản hồi: {d} ms (HTTP 200)", .{s.snapshot.n8n_response_ms});
        ui.text(c, "yunpc.tail0842c0.ts.net", .{ .size = 12, .mono = true, .color = th.muted });
    } else {
        ui.text(c, "n8n đang tắt", .{ .size = 16, .weight = .bold, .color = th.danger });
        if (s.snapshot.n8n_http_status > 0) {
            ui.textf(c, .{ .size = 12.5, .color = th.muted }, "Mã phản hồi HTTP {d} — kiểm tra container cobi_n8n.", .{s.snapshot.n8n_http_status});
        } else {
            ui.text(c, "Không kết nối được tới yunpc.tail0842c0.ts.net.", .{ .size = 12.5, .color = th.muted });
        }
        if (ui.button(c, "Thử lại", .{ .variant = .secondary, .size = 13, .disabled = s.loading }).clicked) {
            s.requestRefresh();
            c.changed = true;
        }
    }
}
