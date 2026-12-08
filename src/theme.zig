//! Centralized VNG Launchpad retro-arcade / neo-brutalist design tokens & primitives.
//! Strict 3-color discipline: charcoal dark, flame orange, peach cream.
//! Hard offset solid shadows only — no soft blurs, no glassmorphism, no gradients.
const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;

// --- Strict 3-color palette ---
pub const bg_dark = ui.Color.hex(0x0E0F13);
pub const surface_dark = ui.Color.hex(0x14161A);
pub const surface_elev = ui.Color.hex(0x1A1D24);
pub const grid_line = ui.Color.hex(0x1E212B);
pub const border_dark = ui.Color.hex(0x2E323D);

pub const orange = ui.Color.hex(0xFF5A1F);
pub const orange_bright = ui.Color.hex(0xFF6B2C);

pub const cream = ui.Color.hex(0xFFF6E9);
pub const white = ui.Color.hex(0xFFFFFF);
pub const black = ui.Color.hex(0x090A0D);
pub const ink_dark = ui.Color.hex(0x14161A);
pub const muted = ui.Color.hex(0x9A9A9A);
pub const muted_on_cream = ui.Color.hex(0x5A5854);

// Status indicators only (small dots / error accents)
pub const status_ok = ui.Color.hex(0x22C55E);
pub const status_slow = ui.Color.hex(0xFF6B2C);
pub const status_err = ui.Color.hex(0xEF4444);
pub const status_off = ui.Color.hex(0x6B7280);

/// nanoui Theme matching the dark charcoal + flame orange system (for scrollbars & inputs).
pub const ui_theme: ui.Theme = .{
    .dark = true,
    .background = bg_dark,
    .surface = surface_dark,
    .surface_hover = surface_elev,
    .text = white,
    .muted = muted,
    .border = border_dark,
    .accent = orange,
    .accent_hover = orange_bright,
    .accent_text = black,
    .track = ui.Color.hex(0x232630),
    .knob = white,
    .danger = status_err,
    .success = status_ok,
    .shadow = ui.Color.transparent,
};

/// Draws subtle charcoal grid lines across the window background (low cost).
pub fn drawGridBackground(c: *ui.Context) void {
    const cv = ui.canvas(c, .{
        .absolute = true,
        .offset = .{ .x = 0, .y = 0 },
        .width = .fill,
        .height = .fill,
    });
    const w = if (cv.size.w > 0) cv.size.w else c.size.w;
    const h = if (cv.size.h > 0) cv.size.h else c.size.h;
    const step: f32 = 28;
    const stroke: ui.Stroke = .{ .width = 1, .color = grid_line };

    var x: f32 = step;
    while (x < w) : (x += step) {
        cv.line(.{ .x = x, .y = 0 }, .{ .x = x, .y = h }, stroke);
    }
    var y: f32 = step;
    while (y < h) : (y += step) {
        cv.line(.{ .x = 0, .y = y }, .{ .x = w, .y = y }, stroke);
    }
}

/// Retro-arcade uppercase pixel/mono label with wide letter tracking.
pub fn pixelLabel(c: *ui.Context, text: []const u8, color: ui.Color) void {
    ui.text(c, text, .{
        .size = 11,
        .weight = .bold,
        .mono = true,
        .tracking = 1.4,
        .color = color,
    });
}

/// Extra-bold display text for primary KPI numbers and headings.
pub fn displayText(c: *ui.Context, text: []const u8, size: f32, color: ui.Color) void {
    ui.text(c, text, .{
        .size = size,
        .weight = .black,
        .tabular = true,
        .color = color,
    });
}

/// Small solid status dot (green/orange/red/gray).
pub fn statusDot(c: *ui.Context, color: ui.Color, diameter: f32) void {
    _ = c.leaf(.{
        .width = .{ .px = diameter },
        .height = .{ .px = diameter },
        .radius = diameter / 2.0,
        .background = color,
    }, .none, null);
}

pub const HardCardOptions = struct {
    bg: ui.Color = surface_dark,
    border: ui.Color = border_dark,
    border_width: f32 = 1,
    shadow_color: ui.Color = black,
    shadow_offset: f32 = 4,
    radius: f32 = 12,
    pad_x: f32 = 14,
    pad_y: f32 = 12,
    gap: f32 = 6,
    grow: f32 = 0,
    width: ui.Length = .fill,
    height: ui.Length = .auto,
};

pub const HardCard = struct {
    outer: ui.Div,
    inner: ui.Div,

    pub fn end(card: HardCard) void {
        card.inner.end();
        card.outer.end();
    }
};

/// Neo-brutalist card with a solid hard-offset rectangle shadow behind it (zero blur).
pub fn openHardCard(c: *ui.Context, opts: HardCardOptions) HardCard {
    const outer = ui.div(c).column();
    const outer_style = &c.node(outer.index).style;
    outer_style.width = opts.width;
    outer_style.height = opts.height;
    if (opts.grow > 0) outer_style.grow = opts.grow;
    outer_style.padding = .{
        .right = opts.shadow_offset,
        .bottom = opts.shadow_offset,
    };

    // Hard solid offset shadow layer behind the card body.
    if (outer.interaction().rect) |r| {
        const sw = @max(0, r.w - opts.shadow_offset);
        const sh = @max(0, r.h - opts.shadow_offset);
        _ = c.leaf(.{
            .absolute = true,
            .offset = .{ .x = opts.shadow_offset, .y = opts.shadow_offset },
            .width = .{ .px = sw },
            .height = .{ .px = sh },
            .radius = opts.radius,
            .background = opts.shadow_color,
        }, .none, null);
    }

    const inner = ui.div(c)
        .column()
        .wFull()
        .px(opts.pad_x)
        .py(opts.pad_y)
        .gap(opts.gap)
        .rounded(opts.radius)
        .bg(opts.bg)
        .border(opts.border)
        .borderW(opts.border_width);
    if (opts.height == .fill) c.node(inner.index).style.grow = 1;

    return .{ .outer = outer, .inner = inner };
}

pub const ButtonStyle = enum { primary, secondary, cream };

/// Retro-arcade button with hard offset shadow and `▶` prefix on primary buttons.
pub fn arcadeButton(c: *ui.Context, label: []const u8, style: ButtonStyle, disabled: bool) bool {
    const offset: f32 = 3;
    const outer = ui.div(c).row();
    c.node(outer.index).style.padding = .{ .right = offset, .bottom = offset };
    defer outer.end();

    const bg = switch (style) {
        .primary => orange,
        .secondary => surface_dark,
        .cream => white,
    };
    const fg = switch (style) {
        .primary => black,
        .secondary => white,
        .cream => ink_dark,
    };
    const bdr = switch (style) {
        .primary => black,
        .secondary => white,
        .cream => ink_dark,
    };
    const shd = switch (style) {
        .primary => black,
        .secondary => orange,
        .cream => ink_dark,
    };

    if (outer.interaction().rect) |r| {
        _ = c.leaf(.{
            .absolute = true,
            .offset = .{ .x = offset, .y = offset },
            .width = .{ .px = @max(0, r.w - offset) },
            .height = .{ .px = @max(0, r.h - offset) },
            .radius = 8,
            .background = shd,
            .opacity = if (disabled) 0.35 else 1.0,
        }, .none, null);
    }

    const btn = ui.div(c)
        .row()
        .px(12)
        .py(6)
        .gap(5)
        .rounded(8)
        .bg(bg)
        .border(bdr)
        .borderW(2)
        .center()
        .control();
    if (disabled) c.node(btn.index).style.opacity = 0.45;
    defer btn.end();

    if (style == .primary) {
        ui.text(c, "▶", .{ .size = 10, .weight = .black, .color = fg });
    }
    ui.text(c, label, .{
        .size = 12,
        .weight = .extrabold,
        .mono = true,
        .tracking = 0.6,
        .color = fg,
    });

    if (!disabled and btn.clicked()) {
        c.changed = true;
        return true;
    }
    return false;
}

/// XP-bar style segmented progress gauge: dark trough, flat orange segments, bold % on right.
pub fn xpBar(c: *ui.Context, ratio: f32, segments: usize, fill_color: ui.Color, right_text: []const u8) void {
    const row = ui.div(c).row().wFull().itemsCenter().gap(10);
    defer row.end();

    {
        const track = ui.div(c)
            .row()
            .grow()
            .h(14)
            .p(2)
            .gap(2)
            .rounded(4)
            .bg(bg_dark)
            .border(border_dark)
            .borderW(1);
        defer track.end();

        const clamped = std.math.clamp(ratio, 0.0, 1.0);
        const filled: usize = @intFromFloat(@round(clamped * @as(f32, @floatFromInt(segments))));
        for (0..segments) |i| {
            _ = c.leaf(.{
                .grow = 1,
                .height = .fill,
                .radius = 2,
                .background = if (i < filled) fill_color else surface_elev,
            }, .none, null);
        }
    }

    if (right_text.len > 0) {
        ui.text(c, right_text, .{
            .size = 13,
            .weight = .black,
            .tabular = true,
            .color = white,
        });
    }
}

/// Compact pill chip (black border on cream, or dark border on dark).
pub fn chip(c: *ui.Context, label: []const u8, bg: ui.Color, fg: ui.Color, border: ui.Color) void {
    const box = ui.div(c)
        .row()
        .px(8)
        .py(2)
        .rounded(10)
        .bg(bg)
        .border(border)
        .borderW(1.5)
        .itemsCenter();
    defer box.end();
    ui.text(c, label, .{ .size = 10.5, .weight = .bold, .mono = true, .color = fg });
}
