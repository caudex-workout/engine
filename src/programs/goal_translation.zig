//! Canonical goal input for both athlete resolution and authored programs.
const std = @import("std");
const canonical = @import("../canonical.zig");
const athlete_profile = @import("../athlete_profile.zig");

fn translateGoal(value: canonical.Goal) athlete_profile.Goal {
    const family: athlete_profile.GoalFamily = if (std.mem.eql(u8, value.id, "hypertrophy"))
        .hypertrophy
    else if (std.mem.eql(u8, value.id, "strength"))
        .strength
    else if (std.mem.eql(u8, value.id, "general-fitness"))
        .general_fitness
    else if (std.mem.eql(u8, value.id, "muscular-endurance"))
        .muscular_endurance
    else if (std.mem.eql(u8, value.id, "powerlifting-practice"))
        .powerlifting_practice
    else if (std.mem.eql(u8, value.id, "limited-equipment"))
        .limited_equipment
    else if (std.mem.eql(u8, value.id, "maintenance"))
        .maintenance
    else
        .{ .custom = value.id };
    return .{ .family = family, .weight = value.weight };
}

/// The output arrays live in the caller's arena and borrow all input strings.
pub fn translateGoalSet(allocator: std.mem.Allocator, value: canonical.GoalSet) !athlete_profile.GoalSet {
    const items = value.requirements orelse &.{};
    if (value.secondary.len > athlete_profile.max_items or items.len > athlete_profile.max_items)
        return error.InvalidRequest;
    const secondary = try allocator.alloc(athlete_profile.Goal, value.secondary.len);
    for (value.secondary, secondary) |goal, *target| target.* = translateGoal(goal);
    errdefer allocator.free(secondary);
    const requirements = try allocator.alloc(athlete_profile.GoalRequirement, items.len);
    for (items, requirements) |item, *target| target.* = .{
        .slot_id = item.slotId,
        .kind = @enumFromInt(@intFromEnum(item.kind)),
        .minimum_sets = item.minimumSets,
        .maximum_sets = item.maximumSets,
        .exercise_id = item.exerciseId,
        .weight = item.weight,
    };
    return .{
        .primary = if (value.primary) |goal| translateGoal(goal) else null,
        .secondary = secondary,
        .body_composition_objective = value.bodyCompositionObjective,
        .equipment_mode = if (value.equipmentMode) |mode| @enumFromInt(@intFromEnum(mode)) else null,
        .target_minutes = value.targetMinutes,
        .requirements = requirements,
    };
}
