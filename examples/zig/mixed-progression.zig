//! zig run --dep caudex -Mroot=examples/zig/mixed-progression.zig -Mcaudex=src/root.zig
const std = @import("std");
const caudex = @import("caudex");
const programming = caudex.programming;
const training = caudex.training;
const policy = caudex.progression.policy;

fn kg(amount: []const u8) caudex.canonical.Measurement {
    return .{ .amount = amount, .unit = "kg" };
}

fn lane(id: []const u8, state: []const u8, config: policy.Config) !programming.ExerciseSlot {
    return .{
        .slot_id = try .parse(id),
        .exercise_id = try .parse(id),
        .state_id = try .parse(state),
        .progression = .{ .policy = .{ .config = config } },
    };
}

fn show(label: []const u8, session: caudex.canonical.SessionRecommendation) void {
    std.debug.print("{s}\n", .{label});
    for (session.exercises) |exercise| {
        std.debug.print("  {s}", .{exercise.exerciseId});
        for (exercise.sets) |set| {
            std.debug.print("  {s}", .{set.kind});
            for (set.targetMetrics) |metric|
                std.debug.print(" {s} {s}", .{ metric.value.amount, metric.value.unit });
        }
        std.debug.print("\n", .{});
    }
}

pub fn main(init: std.process.Init) !void {
    var arena = std.heap.ArenaAllocator.init(init.gpa);
    defer arena.deinit();
    const allocator = arena.allocator();
    var slots = [_]programming.ExerciseSlot{
        try lane("bench", "primary", .{ .family = .top_backoff, .workingSets = 3, .initialLoad = kg("80"), .loadIncrement = kg("2") }),
        try lane("fly", "accessory", .{ .family = .fixed_double, .workingSets = 3, .setBudget = 1, .initialLoad = kg("10"), .loadIncrement = kg("1") }),
        try lane("pull-up", "vertical", .{ .family = .load_increment, .mode = .assisted, .initialLoad = kg("20"), .loadIncrement = kg("2") }),
        try lane("hold", "core", .{ .family = .timed, .mode = .bodyweight, .target = 30 }),
    };
    var catalog: [slots.len]training.Exercise = undefined;
    for (&catalog, slots) |*exercise, slot| exercise.* = .{ .id = slot.exercise_id };
    const request = programming.RecommendationRequest{
        .as_of = try .parse("2026-08-04T12:00:00Z"),
        .catalog = .{ .exercises = &catalog },
        .slots = &slots,
    };
    var first = try programming.recommendFixedSession(allocator, request);
    defer first.deinit();

    // Simulate completing every parent set at its prescribed targets.
    var actuals: [slots.len]training.CompletedExercise = undefined;
    for (&actuals, first.recommendation.exercises) |*actual, exercise| {
        const sets = try allocator.alloc(training.CompletedSet, exercise.sets.len);
        for (sets, exercise.sets) |*set, target| {
            const metrics = try allocator.alloc(training.Metric, target.targetMetrics.len);
            for (metrics, target.targetMetrics) |*metric, item| metric.* = .{
                .code = try .parse(item.code),
                .value = .{ .value = try .parse(item.value.amount), .unit = try .parse(item.value.unit) },
            };
            set.* = .{ .kind = try .parse(target.kind), .actual_metrics = metrics, .status = .completed };
        }
        actual.* = .{ .exercise_id = try .parse(exercise.exerciseId), .sets = sets };
    }
    var result = try programming.evaluateFixedSession(allocator, first.recommendation, .{
        .id = try .parse("upper-1"),
        .started_at = request.as_of,
        .completed_at = try .parse("2026-08-04T13:00:00Z"),
        .exercises = &actuals,
    });
    defer result.deinit();
    var unchanged = try programming.recommendFixedSession(allocator, request);
    defer unchanged.deinit();
    show("Before acceptance", unchanged.recommendation);

    // Reorder accessories and accept by stable lane identity.
    std.mem.swap(programming.ExerciseSlot, &slots[1], &slots[2]);
    for (result.evaluation.state_proposals) |proposal| {
        for (&slots) |*slot| {
            if (slot.state_id.eql(proposal.state_id)) slot.progression.policy.state = proposal.state.policy;
        }
    }
    var next = try programming.recommendFixedSession(allocator, request);
    defer next.deinit();
    show("After acceptance", next.recommendation);
    for (next.recommendation.exercises, [_][]const u8{ "82", "18", "10", "31" }) |exercise, expected| {
        if (!std.mem.eql(u8, exercise.sets[0].targetMetrics[0].value.amount, expected))
            return error.UnexpectedPrescription;
    }
    if (!std.mem.eql(u8, next.recommendation.exercises[2].sets[0].targetMetrics[1].value.amount, "9"))
        return error.UnexpectedFlyTarget;
}
