const std = @import("std");
const t = std.testing;
const e = @import("execution.zig");
const c = @import("canonical.zig");
const volume = @import("volume.zig");
const work = c.SetRecommendation{ .kind = "working", .targetMetrics = &.{} };
const press = c.ExerciseRecommendation{ .exerciseId = "press", .sets = &.{ work, work } };
const pair = c.SessionRecommendation{ .exercises = &.{ press, .{ .exerciseId = "row", .sets = &.{ work, work } } } };
const group = e.Group{ .first = 0, .count = 2, .id = .{ .bytes = "pair" }, .kind = .antagonist_pair };

test "round rest overlaps recovery, travel and the other movement" {
    for ([_]e.RestPolicy{ .strength, .time_saving }, [_]u64{ 270, 150 }, [_]u32{ 60, 15 }) |policy, total, rest| {
        var result = try e.build(t.allocator, pair, .{ .exercises = &.{ .{}, .{} }, .groups = &.{group}, .rest = policy });
        defer result.deinit();
        const steps = result.plan.steps;
        for (steps, 0..) |step, i| {
            try t.expectEqual(i % 2, step.exercise_index);
            try t.expectEqual(i / 2 + 1, step.round);
            try t.expectEqual(if (i == 1) rest else 0, step.prescribed.round_seconds);
        }
        try t.expectEqual(total, result.plan.total_seconds);
        try t.expectEqual(total - 120, steps[2].wait_seconds);
        try t.expectEqual(0, steps[3].wait_seconds);
    }
}

fn custom(ctx: e.Context) e.Rest {
    return .{ .recovery_seconds = if (ctx.set_index == 0 and ctx.round == 1 and ctx.exercise_index == 0) 10 else 0, .round_seconds = 25 };
}

test "custom round minimum absorbs travel and setup is charged once" {
    var result = try e.build(t.allocator, pair, .{ .exercises = &.{ .{ .setup_seconds = 5, .transition_seconds = 10 }, .{ .transition_seconds = 5 } }, .groups = &.{group}, .rest = .{ .custom = custom } });
    defer result.deinit();
    try t.expectEqual(160, result.plan.total_seconds);
    try t.expectEqual(15, result.plan.steps[2].wait_seconds);
}

test "movement-specific ramps retain load units and use configured credit" {
    const loaded = c.SetRecommendation{ .kind = "working", .targetMetrics = &.{.{ .code = "load", .value = .{ .amount = "81.5", .unit = "kg" } }} };
    const source = c.SessionRecommendation{ .exercises = &.{ .{ .exerciseId = "press", .sets = &.{loaded} }, .{ .exerciseId = "press", .sets = &.{loaded} } } };
    const config = e.Exercise{ .movement = try .parse("push"), .demand = .heavy };
    var options = e.Options{ .exercises = &.{ config, config } };
    var result = try e.build(t.allocator, source, options);
    defer result.deinit();
    const members = result.plan.recommendation.exercises;
    try t.expectEqual(3, members[0].sets.len);
    try t.expectEqualStrings("40.75", members[0].sets[0].targetMetrics[1].value.amount);
    try t.expectEqualStrings("kg", members[0].sets[1].targetMetrics[1].value.unit);
    try t.expectEqual(1, members[1].sets.len);
    const catalog = @import("training.zig").ExerciseCatalog{ .exercises = &.{.{ .id = try .parse("press"), .muscle_contributions = &.{.{ .muscle_id = try .parse("chest"), .role = .primary }} }} };
    var policy = volume.CreditPolicy.firstParty();
    var standard = try result.plan.project(t.allocator, catalog, policy);
    defer standard.deinit();
    try t.expectEqual(2 * volume.units_per_set, standard.muscles[0].credit);
    policy.qualifying_set_kinds = &.{ try .parse("working"), try .parse("warmup") };
    var inclusive = try result.plan.project(t.allocator, catalog, policy);
    defer inclusive.deinit();
    try t.expectEqual(4 * volume.units_per_set, inclusive.muscles[0].credit);
    options.cooldown = .{ .exercise_id = try .parse("walk"), .seconds = 10 };
    options.budget_seconds = 60;
    var short = try e.build(t.allocator, source, options);
    defer short.deinit();
    try t.expect(short.plan.omitted_ramps and short.plan.omitted_accessories);
    try t.expectEqual(2, short.plan.steps.len);
    try t.expect(short.plan.conflict == null);
    options.budget_seconds = 59;
    var failed = try e.build(t.allocator, source, options);
    defer failed.deinit();
    try t.expectEqual(60, failed.plan.conflict.?.time_budget.required_seconds);
}

test "missing load and bodyweight generate one unloaded primer each" {
    var result = try e.build(t.allocator, pair, .{ .exercises = &.{ .{ .demand = .heavy }, .{ .demand = .heavy, .bodyweight = true } } });
    defer result.deinit();
    for (result.plan.recommendation.exercises) |member| {
        try t.expectEqual(3, member.sets.len);
        try t.expectEqual(1, member.sets[0].targetMetrics.len);
    }
}

test "rejected proposals retain straight sets and identify the constraint" {
    const configs = [_]e.Exercise{ .{ .locked = true }, .{ .exclude_grouping = true }, .{ .availability = .straight_only }, .{ .overlap_mask = 1 }, .{ .transition_seconds = 11 }, .{ .station = try .parse("rack") } };
    for (configs, 0..) |config, i| {
        var result = try e.build(t.allocator, pair, .{ .exercises = &.{ .{ .overlap_mask = 1, .station = try .parse("rack") }, config }, .groups = &.{group}, .max_transition_seconds = 10 });
        defer result.deinit();
        const reason = result.plan.rejected[0].reason;
        const expected = [_]@TypeOf(reason){ .locked, .excluded, .station, .overlap, .transition, .station };
        try t.expectEqual(expected[i], reason);
        try t.expectEqual(0, result.plan.steps[1].exercise_index);
        try t.expectEqual(@as(u64, 480) + config.transition_seconds, result.plan.total_seconds);
    }
}

test "step limit drops optional ramps before rejecting oversized input" {
    const sets = [_]c.SetRecommendation{work} ** (e.max_steps + 1);
    for (e.max_steps - 1..e.max_steps + 2) |count| {
        const source = c.SessionRecommendation{ .exercises = &.{.{ .exerciseId = "row", .sets = sets[0..count] }} };
        const options = e.Options{ .exercises = &.{.{ .demand = .moderate }} };
        if (count > e.max_steps) {
            try t.expectError(error.InvalidExecution, e.build(t.allocator, source, options));
        } else {
            var result = try e.build(t.allocator, source, options);
            defer result.deinit();
            try t.expectEqual(e.max_steps, result.plan.steps.len);
            try t.expectEqual(count == e.max_steps, result.plan.omitted_ramps);
        }
    }
}

test "locked timed efforts preserve authored recovery even with custom rest" {
    const timed = c.SetRecommendation{
        .kind = "working",
        .targetMetrics = &.{.{ .code = "duration", .value = .{ .amount = "0.5", .unit = "min" } }},
        .restDuration = .{ .amount = "12.1", .unit = "s" },
    };
    const source = c.SessionRecommendation{ .exercises = &.{.{ .exerciseId = "hold", .sets = &.{ timed, timed } }} };
    var result = try e.build(t.allocator, source, .{ .exercises = &.{.{ .locked = true, .demand = .heavy }}, .rest = .{ .custom = custom } });
    defer result.deinit();
    try t.expectEqual(73, result.plan.total_seconds);
}

test "giant sets respect prior preparation and reject malformed ranges" {
    const source = c.SessionRecommendation{ .exercises = &.{ press, press, press, press } };
    const movement = try @import("primitives.zig").Id.parse("push");
    const config = e.Exercise{ .movement = movement, .demand = .heavy };
    var giant = e.Group{ .kind = .giant_set, .id = try .parse("giant"), .first = 0, .count = 4 };
    const options = e.Options{ .exercises = &.{ config, config, config, config }, .groups = (&giant)[0..1], .warmed_movements = &.{movement} };
    var result = try e.build(t.allocator, source, options);
    defer result.deinit();
    try t.expectEqual(8, result.plan.steps.len);
    try t.expectEqual(2, result.plan.steps[4].round);
    giant.first = 65535;
    try t.expectError(error.InvalidGroup, e.build(t.allocator, source, options));
}

test "execution source and warmed movement bounds" {
    const members = [_]c.ExerciseRecommendation{press} ** (e.max_exercises + 1);
    const configs = [_]e.Exercise{.{}} ** members.len;
    const ids = [_]@import("primitives.zig").Id{.{ .bytes = "push" }} ** members.len;
    for (e.max_exercises - 1..e.max_exercises + 1) |n| {
        var result = try e.build(t.allocator, .{ .exercises = members[0..n] }, .{ .exercises = configs[0..n], .warmed_movements = ids[0..n] });
        defer result.deinit();
        try t.expectEqual(2 * n, result.plan.steps.len);
    }
    try t.expectError(error.InvalidExecution, e.build(t.allocator, .{ .exercises = &members }, .{ .exercises = &configs }));
    try t.expectError(error.InvalidExecution, e.build(t.allocator, pair, .{ .exercises = configs[0..2], .warmed_movements = &ids }));
}

test "grouped execution retains warnings but blocks excessive combined sets" {
    const set = c.SetRecommendation{ .kind = "working", .targetMetrics = &.{.{ .code = "repetitions", .value = .{ .amount = "9", .unit = "count" } }} };
    const source = c.SessionRecommendation{ .exercises = &.{ .{ .exerciseId = "press", .sets = &.{set} }, .{ .exerciseId = "row", .sets = &.{set} } } };
    for ([_]u16{ 2, 1 }) |limit| {
        var result = try e.build(t.allocator, source, .{ .exercises = &.{ .{}, .{} }, .groups = &.{group}, .bounds = .{ .max_session_sets = limit, .warn_repetitions = 8 } });
        defer result.deinit();
        try t.expectEqual(.warning, result.plan.bounds.?.diagnostics[0].severity);
        if (limit == 2) try t.expect(result.plan.conflict == null) else try t.expect(result.plan.conflict.? == .programming_bounds);
    }
}
