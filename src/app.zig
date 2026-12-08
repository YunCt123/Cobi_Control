//! Cobi Control's root state and view.
const nanoui = @import("nanoui");
const ui = nanoui.ui;
pub const Pomodoro = @import("tabs/pomodoro.zig").Pomodoro;

pub const State = struct {
    pomodoro: Pomodoro = .{},

    pub fn view(s: *State, c: *ui.Context) void {
        s.pomodoro.view(c);
    }
};
