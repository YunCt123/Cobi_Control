//! Máy nhà tab: local Windows machine metrics (CPU, RAM, disk) and Docker/n8n status.
const nanoui = @import("nanoui");
const ui = nanoui.ui;

pub const Pc = struct {
    pub fn view(_: *Pc, c: *ui.Context) void {
        const th = c.theme;
        const root = ui.div(c).column().sizeFull().center().p(24).gap(10);
        defer root.end();

        ui.badge(c, "Hệ thống", th.success);
        ui.text(c, "Theo dõi Máy nhà", .{ .size = 24, .weight = .bold, .color = th.text });
        ui.text(c, "Hiển thị CPU, RAM, ổ đĩa C: và trạng thái Docker (n8n, postgres, adminer).", .{
            .size = 14,
            .color = th.muted,
        });
    }
};
