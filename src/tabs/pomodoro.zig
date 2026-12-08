//! Pomodoro timer tab: 25-minute focus / 5-minute rest, real-clock based.
const std = @import("std");
const builtin = @import("builtin");
const nanoui = @import("nanoui");
const ui = nanoui.ui;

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

    pub fn accent(m: Mode, theme: ui.Theme) ui.Color {
        return switch (m) {
            .focus => if (theme.dark) ui.Color.hex(0xf97316) else ui.Color.hex(0xea580c),
            .rest => theme.success,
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
    /// Handles automatic mode switching and session counting even if occluded.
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
    /// Called every frame by the root app so Pomodoro keeps ticking on other tabs.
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
        const th = c.theme;
        const accent = s.mode.accent(th);
        const rem = s.remaining(c.time);
        const total_secs: u64 = @intFromFloat(@ceil(rem));
        const mins = total_secs / 60;
        const secs = total_secs % 60;
        const prog = s.progress(c.time);

        const root = ui.div(c).column().sizeFull().center().p(24).gap(16);
        defer root.end();

        // Mode switcher pills
        {
            const mode_row = ui.div(c).row().p(3).rounded(10).bg(th.track).gap(4);
            defer mode_row.end();
            drawModePill(s, c, .focus, accent);
            drawModePill(s, c, .rest, accent);
        }

        // Main timer card
        {
            const panel = ui.div(c)
                .column()
                .w(340)
                .px(28)
                .py(24)
                .rounded(16)
                .bg(th.surface)
                .border(th.border)
                .shadowMd()
                .itemsCenter()
                .gap(14);
            defer panel.end();

            // Status badge
            const status_text = if (s.running)
                (if (s.mode == .focus) "Đang tập trung" else "Đang nghỉ ngơi")
            else if (s.isAtStart())
                s.mode.label()
            else
                "Đang tạm dừng";
            ui.badge(c, status_text, accent);

            // Large MM:SS readout
            ui.textf(c, .{
                .size = 64,
                .weight = .bold,
                .mono = true,
                .color = th.text,
            }, "{d:0>2}:{d:0>2}", .{ mins, secs });

            // Progress bar tinted by current mode accent
            {
                const bar_w: f32 = 260;
                const track = ui.div(c).row().w(bar_w).h(8).rounded(4).bg(th.track);
                defer track.end();
                const fill_w = bar_w * prog;
                if (fill_w >= 1.0) {
                    const fill = ui.div(c).w(fill_w).hFull().rounded(4).bg(accent);
                    defer fill.end();
                }
            }

            // Control buttons
            {
                const controls = ui.div(c).row().gap(10).pt(4);
                defer controls.end();

                if (s.running) {
                    if (ui.button(c, "Tạm dừng", .{ .variant = .secondary, .size = 15 }).clicked) {
                        s.pause(c.time);
                    }
                } else {
                    if (accentButton(c, "Bắt đầu", accent, 15)) {
                        s.start(c.time);
                    }
                }

                if (ui.button(c, "Đặt lại", .{
                    .variant = .ghost,
                    .size = 15,
                    .disabled = s.isAtStart(),
                }).clicked) {
                    s.reset();
                }
            }
        }

        // Completed sessions counter
        {
            const footer = ui.div(c).row().itemsCenter().gap(8);
            defer footer.end();
            ui.textf(c, .{
                .size = 13,
                .weight = .medium,
                .color = th.muted,
            }, "Phiên hoàn thành hôm nay: {d}", .{s.sessions_today});
        }
    }
};

fn drawModePill(s: *Pomodoro, c: *ui.Context, mode: Mode, accent: ui.Color) void {
    const active = s.mode == mode;
    const th = c.theme;
    const bg = if (active) th.surface else th.track.alpha(0);
    const pill = ui.div(c).px(16).py(6).rounded(8).bg(bg).control();
    defer pill.end();
    if (pill.clicked()) {
        s.switchMode(mode);
        c.changed = true;
    }
    ui.text(c, mode.label(), .{
        .size = 13,
        .weight = if (active) .semibold else .regular,
        .color = if (active) accent else th.muted,
    });
}

fn accentButton(c: *ui.Context, title: []const u8, bg: ui.Color, size: f32) bool {
    const th = c.theme;
    const btn = ui.div(c)
        .row()
        .px(size * 1.1)
        .py(size * 0.5)
        .rounded(8)
        .bg(bg)
        .center()
        .control();
    defer btn.end();
    ui.text(c, title, .{ .size = size, .weight = .medium, .color = th.accent_text });
    if (btn.clicked()) {
        c.changed = true;
        return true;
    }
    return false;
}

fn ringBell() void {
    if (comptime builtin.is_test or builtin.os.tag != .windows) return;
    _ = MessageBeep(0x00000040); // MB_ICONASTERISK
}
