//! Program lifecycle and composition intent.

pub const visit = @import("visit.zig");
pub const compiler = @import("compiler.zig");
pub const library = @import("library.zig");
pub const goals = @import("goals.zig");
pub const preferences = @import("preferences.zig");
pub const plateaus = @import("plateaus.zig");
pub const schedule = @import("schedule.zig");
pub const mesocycle = @import("mesocycle.zig");
pub const definition = @import("definition.zig");
pub const lifecycle = @import("lifecycle.zig");
pub const intent = @import("intent.zig");
pub const hypertrophy = @import("hypertrophy.zig");

test {
    _ = @import("compiler_test.zig");
    _ = @import("author_schedule.zig");
    _ = library.catalog;
    _ = @import("library_test.zig");
    _ = @import("preferences_test.zig");
    _ = @import("plateaus_test.zig");
    _ = @import("schedule_test.zig");
    _ = @import("mesocycle_test.zig");
    _ = definition;
    _ = lifecycle;
    _ = intent;
    _ = hypertrophy;
}
