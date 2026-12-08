//! Máy nhà tab: Uptime Status Dashboard + Retro-Arcade XP Resource Gauges + Docker Level Map.
//! View is a pure function of state — never performs direct OS or network calls.
const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const theme = @import("../theme.zig");
const pc_stats = @import("../data/pc_stats.zig");
const uptime_log = @import("../data/uptime_log.zig");

pub const Pc = struct {
    has_resources: bool = false,
    has_services: bool = false,
    loading_resources: bool = false,
    loading_services: bool = false,
    has_started_initial_resources: bool = false,
    has_started_initial_services: bool = false,
    manual_refresh_requested: bool = false,
    open_docker_requested: bool = false,
    last_resource_time: f64 = 0,
    last_service_time: f64 = 0,
    resources: pc_stats.ResourceSnapshot = .{},
    services: pc_stats.ServiceSnapshot = .{},

    pub fn requestRefresh(s: *Pc) void {
        s.manual_refresh_requested = true;
    }

    pub fn consumeRefreshRequest(s: *Pc) bool {
        if (!s.manual_refresh_requested) return false;
        s.manual_refresh_requested = false;
        return true;
    }

    pub fn consumeOpenDockerRequest(s: *Pc) bool {
        if (!s.open_docker_requested) return false;
        s.open_docker_requested = false;
        return true;
    }

    pub fn markLoadingResources(s: *Pc) void {
        s.loading_resources = true;
        s.has_started_initial_resources = true;
    }

    pub fn markLoadingServices(s: *Pc) void {
        s.loading_services = true;
        s.has_started_initial_services = true;
    }

    pub fn applyResources(s: *Pc, snap: pc_stats.ResourceSnapshot, now: f64) void {
        s.resources = snap;
        s.has_resources = true;
        s.loading_resources = false;
        s.last_resource_time = now;
    }

    pub fn applyServices(s: *Pc, snap: pc_stats.ServiceSnapshot, now: f64) void {
        s.services = snap;
        s.has_services = true;
        s.loading_services = false;
        s.last_service_time = now;
    }

    pub fn hasGlobalIncident(s: *const Pc) bool {
        return s.services.uptime.has_incident;
    }

    pub fn view(s: *Pc, c: *ui.Context) void {
        ui.scroll(c, .{ .width = .fill, .grow = 1 });
        defer ui.end(c);

        const content = ui.div(c).column().wFull().p(16).gap(14);
        defer content.end();

        // 1. Global Uptime Hero Banner ("Tất cả hệ thống đang hoạt động" / "Có dịch vụ gặp sự cố" + 24h uptime %)
        drawOverallStatusHero(s, c);

        // 2. Top 4 Stat Cards Row (CPU, RAM, Ổ C:, N8N)
        drawTopStatsRow(s, c);

        // 3. Service Uptime List with 24h % + response ms + History Bar Strip
        drawUptimeServiceList(s, c);

        // 4. Docker Level Map (3 container cards connected by dashed line, or DOCKER CHƯA BẬT + ▶ Mở Docker)
        drawDockerSection(s, c);

        // 5. System Resources XP Bars (CPU, RAM, Ổ C: — refreshes every 5s)
        drawResourceXpPanel(s, c);
    }
};

fn drawOverallStatusHero(s: *Pc, c: *ui.Context) void {
    const up = &s.services.uptime;
    const incident = s.has_services and up.has_incident;
    const accent_border = if (!s.has_services) theme.border_dark else if (incident) theme.status_err else theme.orange;

    const card = theme.openHardCard(c, .{
        .bg = theme.surface_dark,
        .border = accent_border,
        .border_width = 2,
        .shadow_color = if (incident) theme.status_err else theme.black,
        .shadow_offset = 5,
        .pad_x = 16,
        .pad_y = 14,
        .gap = 6,
    });
    defer card.end();

    const row = ui.div(c).row().wFull().itemsCenter().justifyBetween().gap(12);
    defer row.end();

    {
        const left = ui.div(c).column().grow().gap(4);
        defer left.end();

        theme.pixelLabel(c, "TRẠNG THÁI HỆ THỐNG · UPTIME 24H", theme.orange);

        const title_row = ui.div(c).row().itemsCenter().gap(10);
        defer title_row.end();

        if (!s.has_services and !up.has_any_data) {
            theme.statusDot(c, theme.orange, 10);
            theme.displayText(c, "Đang kiểm tra dịch vụ…", 18, theme.white);
        } else if (incident) {
            theme.statusDot(c, theme.status_err, 10);
            theme.displayText(c, "Có dịch vụ gặp sự cố", 18, theme.white);
        } else {
            theme.statusDot(c, theme.status_ok, 10);
            theme.displayText(c, "Tất cả hệ thống đang hoạt động", 18, theme.white);
        }
    }

    {
        const right = ui.div(c).row().itemsCenter().gap(12);
        defer right.end();

        if (s.has_services or up.has_any_data) {
            const pct_col = ui.div(c).column().itemsEnd().gap(1);
            defer pct_col.end();
            theme.pixelLabel(c, "UPTIME 24H", theme.muted);
            theme.displayText(c, c.print("{d:.1}%", .{up.overall_24h_pct}), 20, if (incident) theme.status_err else theme.orange);
        }

        const busy = s.loading_services or s.loading_resources;
        if (theme.arcadeButton(c, if (incident) "Thử lại" else "Làm mới", .primary, busy)) {
            s.requestRefresh();
        }
    }
}

fn drawTopStatsRow(s: *Pc, c: *ui.Context) void {
    const row = ui.div(c).row().wFull().gap(10);
    defer row.end();

    if (s.has_resources) {
        const res = &s.resources;
        var cpu_buf: [24]u8 = undefined;
        var ram_buf: [24]u8 = undefined;
        var disk_buf: [24]u8 = undefined;
        const cpu_txt = std.fmt.bufPrint(&cpu_buf, "{d:.0}%", .{res.cpu_percent}) catch "0%";
        const ram_txt = pc_stats.formatGb(&ram_buf, res.ram_used_bytes);
        const disk_txt = pc_stats.formatGb(&disk_buf, res.disk_free_bytes);

        drawStatTile(c, "CPU", cpu_txt, if (res.cpu_percent >= 85) theme.status_err else theme.white);
        drawStatTile(c, "RAM", ram_txt, theme.white);
        drawStatTile(c, "Ổ C:", disk_txt, theme.white);
    } else {
        drawStatTile(c, "CPU", "—", theme.muted);
        drawStatTile(c, "RAM", "—", theme.muted);
        drawStatTile(c, "Ổ C:", "—", theme.muted);
    }

    if (s.has_services) {
        drawStatTile(
            c,
            "N8N",
            if (s.services.n8n_online) "Online" else "Offline",
            if (s.services.n8n_online) theme.status_ok else theme.status_err,
        );
    } else {
        drawStatTile(c, "N8N", "—", theme.muted);
    }
}

fn drawStatTile(c: *ui.Context, label: []const u8, value: []const u8, color: ui.Color) void {
    const card = theme.openHardCard(c, .{ .grow = 1, .pad_x = 12, .pad_y = 10, .gap = 4 });
    defer card.end();
    theme.pixelLabel(c, label, theme.orange);
    theme.displayText(c, value, 22, color);
}

fn drawUptimeServiceList(s: *Pc, c: *ui.Context) void {
    const card = theme.openHardCard(c, .{ .pad_x = 14, .pad_y = 12, .gap = 8 });
    defer card.end();

    {
        const hdr = ui.div(c).row().wFull().itemsCenter().justifyBetween();
        defer hdr.end();
        theme.pixelLabel(c, "GIÁM SÁT DỊCH VỤ · CHU KỲ 60 GIÂY", theme.orange);
        ui.text(c, "Xanh: tốt · Cam: chậm (≥2s) · Đỏ: sự cố", .{ .size = 10.5, .mono = true, .color = theme.muted });
    }

    for (&s.services.uptime.services) |*svc| {
        ui.key(c, svc.id.key());
        drawServiceRow(c, svc);
    }
}

fn drawServiceRow(c: *ui.Context, svc: *const uptime_log.ServiceSummary) void {
    const row = ui.div(c)
        .row()
        .wFull()
        .px(10)
        .py(8)
        .rounded(8)
        .bg(theme.bg_dark)
        .border(theme.border_dark)
        .itemsCenter()
        .justifyBetween()
        .gap(10);
    defer row.end();

    // Left: dot + service name
    {
        const left = ui.div(c).row().w(200).itemsCenter().gap(8);
        defer left.end();
        theme.statusDot(c, checkColor(svc.last_state), 8);
        ui.text(c, svc.id.displayName(), .{ .size = 12.5, .weight = .bold, .color = theme.white, .truncate = .ellipsis });
    }

    // Middle: 24h uptime % + latency ms / status label
    {
        const mid = ui.div(c).row().w(145).itemsCenter().justifyBetween().gap(8);
        defer mid.end();
        if (svc.samples_24h > 0) {
            ui.textf(c, .{ .size = 12, .weight = .black, .mono = true, .color = theme.white }, "{d:.1}%", .{svc.uptime_24h_pct});
        } else {
            ui.text(c, svc.last_state.label(), .{ .size = 11.5, .mono = true, .color = checkColor(svc.last_state) });
        }
        if (svc.last_ms > 0) {
            ui.textf(c, .{
                .size = 11.5,
                .mono = true,
                .color = if (svc.last_state == .slow) theme.orange else theme.muted,
            }, "{d} ms", .{svc.last_ms});
        }
    }

    // Right: history bar strip (20 small colored tiles)
    {
        const strip = ui.div(c).row().itemsCenter().gap(2);
        defer strip.end();
        const empty_pad = uptime_log.max_history_bars - svc.history_len;
        for (0..uptime_log.max_history_bars) |slot| {
            const st: uptime_log.CheckState = if (slot < empty_pad) .unknown else svc.history[slot - empty_pad];
            _ = c.leaf(.{
                .width = .{ .px = 7 },
                .height = .{ .px = 16 },
                .radius = 2,
                .background = if (st == .unknown) theme.surface_elev else checkColor(st),
            }, .none, null);
        }
    }
}

fn drawDockerSection(s: *Pc, c: *ui.Context) void {
    const docker = &s.services.docker;
    if (!s.has_services) {
        const card = theme.openHardCard(c, .{ .pad_x = 14, .pad_y = 12, .gap = 6 });
        defer card.end();
        theme.pixelLabel(c, "MÁY NHÀ · DOCKER", theme.orange);
        ui.text(c, "Đang kiểm tra trạng thái Docker…", .{ .size = 12.5, .color = theme.muted });
        return;
    }

    if (!docker.daemon_running) {
        const card = theme.openHardCard(c, .{
            .bg = theme.surface_dark,
            .border = theme.orange,
            .border_width = 2,
            .shadow_color = theme.black,
            .shadow_offset = 5,
            .pad_x = 16,
            .pad_y = 14,
            .gap = 8,
        });
        defer card.end();

        const row = ui.div(c).row().wFull().itemsCenter().justifyBetween().gap(12);
        defer row.end();

        {
            const left = ui.div(c).column().grow().gap(4);
            defer left.end();
            theme.pixelLabel(c, "MÁY NHÀ · DOCKER", theme.orange);
            theme.displayText(c, "DOCKER CHƯA BẬT", 18, theme.white);
            ui.text(c, "Bật Docker Desktop để theo dõi cobi_n8n, cobi_postgres và cobi_adminer.", .{
                .size = 12,
                .color = theme.muted,
            });
        }

        if (theme.arcadeButton(c, "Mở Docker", .primary, false)) {
            s.open_docker_requested = true;
            c.changed = true;
        }
        return;
    }

    // Level-map style container row connected by dashed lines
    const panel = theme.openHardCard(c, .{ .pad_x = 14, .pad_y = 12, .gap = 10 });
    defer panel.end();

    {
        const hdr = ui.div(c).row().wFull().itemsCenter().justifyBetween();
        defer hdr.end();
        theme.pixelLabel(c, "MÁY NHÀ · DOCKER LEVEL MAP", theme.orange);
        theme.pixelLabel(c, "3 CONTAINER", theme.status_ok);
    }

    const row = ui.div(c).row().wFull().itemsCenter().gap(0);
    defer row.end();

    for (&docker.containers, 0..) |*item, idx| {
        if (idx > 0) drawDashedConnector(c);
        ui.key(c, item.name);

        const active = item.running;
        const tile = theme.openHardCard(c, .{
            .grow = 1,
            .bg = theme.bg_dark,
            .border = if (active) theme.white else theme.status_err,
            .border_width = if (active) 2 else 1.5,
            .shadow_color = if (active) theme.orange else theme.black,
            .shadow_offset = 4,
            .radius = 10,
            .pad_x = 10,
            .pad_y = 10,
            .gap = 6,
        });
        defer tile.end();

        {
            const top = ui.div(c).row().wFull().itemsCenter().justifyBetween().gap(6);
            defer top.end();
            theme.pixelLabel(c, item.name, if (active) theme.orange else theme.status_err);
            theme.statusDot(c, if (active) theme.status_ok else theme.status_err, 8);
        }
        ui.text(c, if (active) "Đang chạy" else "Đã tắt", .{
            .size = 13,
            .weight = .extrabold,
            .color = theme.white,
        });
        ui.text(c, item.statusText(), .{ .size = 11, .mono = true, .color = theme.muted, .truncate = .ellipsis });
    }
}

fn drawDashedConnector(c: *ui.Context) void {
    const cv = ui.canvas(c, .{ .width = .{ .px = 26 }, .height = .{ .px = 20 } });
    cv.line(
        .{ .x = 2, .y = 10 },
        .{ .x = 24, .y = 10 },
        .{ .width = 2, .color = theme.orange, .dash = .{ 4, 3 } },
    );
}

fn drawResourceXpPanel(s: *Pc, c: *ui.Context) void {
    const card = theme.openHardCard(c, .{ .pad_x = 14, .pad_y = 12, .gap = 10 });
    defer card.end();

    {
        const hdr = ui.div(c).row().wFull().itemsCenter().justifyBetween();
        defer hdr.end();
        theme.pixelLabel(c, "TÀI NGUYÊN MÁY · THANH XP (5 GIÂY)", theme.orange);
        if (s.loading_resources) theme.pixelLabel(c, "ĐANG ĐỌC…", theme.muted);
    }

    const res = &s.resources;
    const cpu_pct = if (s.has_resources) res.cpu_percent else 0;
    const ram_pct = if (s.has_resources) res.ramPercent() else 0;
    const disk_pct = if (s.has_resources) res.diskUsedPercent() else 0;

    var used_buf: [24]u8 = undefined;
    var tot_buf: [24]u8 = undefined;
    var free_buf: [24]u8 = undefined;
    var dtot_buf: [24]u8 = undefined;

    drawXpRow(
        c,
        "CPU",
        if (s.has_resources) "Hiệu suất xử lý" else "Đang đọc…",
        cpu_pct / 100.0,
        if (s.has_resources) c.print("{d:.0}%", .{cpu_pct}) else "—",
    );
    drawXpRow(
        c,
        "RAM",
        if (s.has_resources) c.print("{s} / {s}", .{
            pc_stats.formatGb(&used_buf, res.ram_used_bytes),
            pc_stats.formatGb(&tot_buf, res.ram_total_bytes),
        }) else "Đang đọc…",
        ram_pct / 100.0,
        if (s.has_resources) c.print("{d:.0}%", .{ram_pct}) else "—",
    );
    drawXpRow(
        c,
        "Ổ ĐĨA C:",
        if (s.has_resources) c.print("Còn trống {s} / {s}", .{
            pc_stats.formatGb(&free_buf, res.disk_free_bytes),
            pc_stats.formatGb(&dtot_buf, res.disk_total_bytes),
        }) else "Đang đọc…",
        disk_pct / 100.0,
        if (s.has_resources) c.print("{d:.0}%", .{disk_pct}) else "—",
    );
}

fn drawXpRow(c: *ui.Context, title: []const u8, detail: []const u8, ratio: f32, pct_text: []const u8) void {
    const col = ui.div(c).column().wFull().gap(4);
    defer col.end();

    {
        const hdr = ui.div(c).row().wFull().itemsCenter().justifyBetween();
        defer hdr.end();
        theme.pixelLabel(c, title, theme.white);
        ui.text(c, detail, .{ .size = 11.5, .mono = true, .color = theme.muted });
    }
    const bar_color = if (ratio >= 0.85) theme.status_err else theme.orange;
    theme.xpBar(c, ratio, 14, bar_color, pct_text);
}

fn checkColor(st: uptime_log.CheckState) ui.Color {
    return switch (st) {
        .ok => theme.status_ok,
        .slow => theme.status_slow,
        .down => theme.status_err,
        .off => theme.status_off,
        .unknown => theme.muted,
    };
}
