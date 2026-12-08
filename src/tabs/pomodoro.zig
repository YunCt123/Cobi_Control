//! Pomodoro timer tab: 25-minute focus / 5-minute rest, real-clock based.
//! Styled consistently with the VNG Launchpad retro-arcade theme.
const std = @import("std");
const builtin = @import("builtin");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const theme = @import("../theme.zig");

extern "user32" fn MessageBeep(uType: u32) callconv(.winapi) i32;

pub const default_focus_secs: f64 = 25 * 60;
pub const default_rest_secs: f64 = 5 * 60;

pub const Mode = enum {
    focus,
    rest,

    pub fn label(m: Mode) []const u8 {
        return switch (m) {
            .focus => "Tập trung",
            .rest => "Nghỉ ngơi",
        };
    }

    pub fn accent(m: Mode) ui.Color {
        return switch (m) {
            .focus => theme.orange,
            .rest => theme.status_ok,
        };
    }
};

pub const Pomodoro = struct {
    mode: Mode = .focus,
    running: bool = false,
    focus_duration: f64 = default_focus_secs,
    rest_duration: f64 = default_rest_secs,
    remaining_on_pause: f64 = default_focus_secs,
    end_time: f64 = 0,
    sessions_today: u32 = 0,

    pub fn initWithDurations(focus_secs: f64, rest_secs: f64) Pomodoro {
        return .{
            .focus_duration = focus_secs,
            .rest_duration = rest_secs,
            .remaining_on_pause = focus_secs,
        };
    }

    pub fn currentDuration(s: *const Pomodoro) f64 {
        return switch (s.mode) {
            .focus => s.focus_duration,
            .rest => s.rest_duration,
        };
    }

    pub fn remaining(s: *const Pomodoro, now: f64) f64 {
        if (!s.running) return s.remaining_on_pause;
        return @max(0.0, s.end_time - now);
    }

    pub fn progress(s: *const Pomodoro, now: f64) f32 {
        const dur = s.currentDuration();
        if (dur <= 0) return 0;
        const rem = s.remaining(now);
        const ratio = 1.0 - (rem / dur);
        return @floatCast(std.math.clamp(ratio, 0.0, 1.0));
    }

    pub fn start(s: *Pomodoro, now: f64) void {
        if (s.running) return;
        s.running = true;
        s.end_time = now + s.remaining_on_pause;
    }

    pub fn pause(s: *Pomodoro, now: f64) void {
        if (!s.running) return;
        s.remaining_on_pause = @max(0.0, s.end_time - now);
        s.running = false;
    }

    pub fn reset(s: *Pomodoro) void {
        s.running = false;
        s.remaining_on_pause = s.currentDuration();
    }

    pub fn switchMode(s: *Pomodoro, mode: Mode) void {
        if (s.mode == mode) return;
        s.mode = mode;
        s.running = false;
        s.remaining_on_pause = s.currentDuration();
    }

    pub fn isAtStart(s: *const Pomodoro) bool {
        return !s.running and @abs(s.remaining_on_pause - s.currentDuration()) < 0.001;
    }

    /// Advances timer state using real monotonic time (in seconds).
    pub fn tick(s: *Pomodoro, now: f64) void {
        if (!s.running) return;
        var transitioned = false;
        while (s.end_time <= now) {
            transitioned = true;
            switch (s.mode) {
                .focus => {
                    s.sessions_today += 1;
                    s.mode = .rest;
                    s.end_time += s.rest_duration;
                },
                .rest => {
                    s.mode = .focus;
                    s.end_time += s.focus_duration;
                },
            }
            if (s.currentDuration() <= 0) break;
        }
        if (transitioned) ringBell();
    }

    /// Updates timer from real clock and schedules the next frame while running.
    pub fn update(s: *Pomodoro, c: *ui.Context) void {
        s.tick(c.time);
        if (s.running) {
            const rem = s.remaining(c.time);
            const frac = rem - @floor(rem);
            const next_in: f32 = @floatCast(@min(0.25, if (frac > 0.02) frac else 0.25));
            c.frameIn(next_in);
        }
    }

    pub fn view(s: *Pomodoro, c: *ui.Context) void {
        const accent = s.mode.accent();
        const rem = s.remaining(c.time);
        const total_secs: u64 = @intFromFloat(@ceil(rem));
        const mins = total_secs / 60;
        const secs = total_secs % 60;
        const prog = s.progress(c.time);

        const root = ui.div(c).column().sizeFull().center().p(24).gap(16);
        defer root.end();

        // Mode switcher pills
        {
            const mode_row = ui.div(c).row().p(4).rounded(10).bg(theme.surface_dark).border(theme.border_dark).gap(6);
            defer mode_row.end();
            drawModePill(s, c, .focus, accent);
            drawModePill(s, c, .rest, accent);
        }

        // Main timer neo-brutalist card with hard offset shadow
        {
            const card = theme.openHardCard(c, .{
                .width = .{ .px = 380 },
                .bg = theme.surface_dark,
                .border = if (s.running) theme.white else theme.border_dark,
                .border_width = 2,
                .shadow_color = if (s.running) accent else theme.black,
                .shadow_offset = 6,
                .radius = 14,
                .pad_x = 28,
                .pad_y = 22,
                .gap = 14,
            });
            defer card.end();

            const center_col = ui.div(c).column().wFull().itemsCenter().gap(14);
            defer center_col.end();

            // Status chip
            const status_text = if (s.running)
                (if (s.mode == .focus) "Đang tập trung" else "Đang nghỉ ngơi")
            else if (s.isAtStart())
                s.mode.label()
            else
                "Đang tạm dừng";
            theme.chip(c, status_text, accent, theme.black, theme.black);

            // Large extra-bold MM:SS readout
            ui.textf(c, .{
                .size = 64,
                .weight = .black,
                .mono = true,
                .color = theme.white,
            }, "{d:0>2}:{d:0>2}", .{ mins, secs });

            // XP segmented progress bar
            theme.xpBar(c, prog, 14, accent, c.print("{d:.0}%", .{prog * 100.0}));

            // Control buttons
            {
                const controls = ui.div(c).row().gap(12).pt(4);
                defer controls.end();

                if (s.running) {
                    if (theme.arcadeButton(c, "Tạm dừng", .secondary, false)) {
                        s.pause(c.time);
                    }
                } else {
                    if (theme.arcadeButton(c, "Bắt đầu", .primary, false)) {
                        s.start(c.time);
                    }
                }

                if (theme.arcadeButton(c, "Đặt lại", .secondary, s.isAtStart())) {
                    s.reset();
                }
            }
        }

        // Completed sessions counter
        ui.textf(c, .{
            .size = 12.5,
            .weight = .bold,
            .mono = true,
            .color = theme.muted,
        }, "Phiên hoàn thành hôm nay: {d}", .{s.sessions_today});
    }
};

fn drawModePill(s: *Pomodoro, c: *ui.Context, mode: Mode, accent: ui.Color) void {
    const active = s.mode == mode;
    const pill = ui.div(c)
        .px(16)
        .py(6)
        .rounded(7)
        .bg(if (active) accent else theme.bg_dark)
        .border(if (active) theme.black else theme.border_dark)
        .borderW(1.5)
        .control();
    defer pill.end();
    if (pill.clicked()) {
        s.switchMode(mode);
        c.changed = true;
    }
    ui.text(c, mode.label(), .{
        .size = 12.5,
        .weight = .extrabold,
        .mono = true,
        .color = if (active) theme.black else theme.muted,
    });
}

fn ringBell() void {
    if (comptime builtin.is_test or builtin.os.tag != .windows) return;
    _ = MessageBeep(0x00000040);
}
