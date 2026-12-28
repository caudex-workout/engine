const std = @import("std");
const c = @import("capability.zig");
const history = @import("history.zig");
const training = @import("training.zig");
const policy = @import("progression/policy.zig");
const expect = std.testing.expect;
const equal = std.testing.expectEqual;

const bench = training.Id{ .bytes = "bench" };
const variant = training.Id{ .bytes = "paused-bench" };
const catalog = training.ExerciseCatalog{ .exercises = &.{
    .{ .id = bench, .knowledge = .{ .familyId = "press", .loadingMode = .external_load } },
    .{ .id = variant, .knowledge = .{ .familyId = "press", .loadingMode = .external_load } },
} };

fn metric(code: []const u8, amount: i64, unit: @import("primitives.zig").Unit) training.Metric {
    return .{ .code = .{ .bytes = code }, .value = .{
        .value = .{ .mantissa = amount, .scale = 0 },
        .unit = unit,
    } };
}

fn working(metrics: []const training.Metric) training.CompletedSet {
    return .{ .kind = .{ .bytes = "working" }, .actual_metrics = metrics, .status = .completed };
}

fn workout(comptime day: []const u8, comptime sets: []const training.CompletedSet) training.CompletedWorkout {
    return .{
        .id = .{ .bytes = "session-" ++ day },
        .started_at = .{ .bytes = "2026-03-" ++ day ++ "T08:00:00Z" },
        .completed_at = .{ .bytes = "2026-03-" ++ day ++ "T09:00:00Z" },
        .exercises = &.{.{ .exercise_id = bench, .sets = sets }},
    };
}

const reps = metric("repetitions", 5, .count);
const effort = metric("rir", 1, .rir);
const standard = working(&.{ metric("load", 100, .kg), reps, effort });
const anomaly = working(&.{ metric("load", 200, .kg), reps, effort });
const sessions = [_]training.CompletedWorkout{
    workout("01", &.{standard}),
    workout("04", &.{working(&.{ metric("load", 100_000, .g), reps, metric("rpe", 9, .rpe) })}),
    workout("07", &.{standard}),
    workout("10", &.{anomaly}),
};

fn request(workouts: []const training.CompletedWorkout) c.Request {
    return .{
        .exercise_id = bench,
        .target_reps = 5,
        .target_rir = 1,
        .as_of = .{ .bytes = "2026-03-11T09:00:00Z" },
        .catalog = catalog,
        .history = .{ .workouts = workouts },
    };
}

test "capability contrasts latest-set Epley with effort and replicated exposures" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // Latest-set Epley ignores the reported rep in reserve and earlier performances.
    for ([_]i64{ 116_667, 233_333 }, 3..) |baseline_grams, count| {
        const snapshot = sessions[0..count];
        const latest = snapshot[count - 1].exercises[0].sets[0].actual_metrics;
        const baseline = try history.estimateOneRepMaxEpley(latest[0].value, 5);
        try equal(baseline_grams, baseline.value.value.mantissa);
        const result = try c.estimate(a, request(snapshot));
        try equal(120_000, result.e1rm_grams orelse return error.TestExpectedNonNull);
        try equal(.stable, result.trend);
        try expect(result.reference_load == null);
        var outliers: usize = 0;
        for (result.evidence) |item| {
            if (item.reason == .outlier) {
                try equal(0, item.weight);
                outliers += 1;
            }
        }
        try equal(count - 3, outliers);
    }
}

test "capability ages confidence independently of strength and gates percentage work" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var input = request(sessions[0..3]);
    input.accept_reference = true;
    const recent = try c.estimate(a, input);
    try expect(!recent.stale and recent.calibration == null);
    const prescription = try policy.recommend(a, .{
        .family = .percentage,
        .target = input.target_reps,
        .referenceLoad = recent.reference_load orelse return error.TestExpectedNonNull,
        .loadPercentage = 80,
        .loadIncrement = .{ .amount = "1", .unit = "kg" },
    }, null, bench);
    const load = prescription[0].targetMetrics[0];
    try std.testing.expectEqualStrings("load", load.code);
    try std.testing.expectEqualStrings("96", load.value.amount);
    try std.testing.expectEqualStrings("kg", load.value.unit);

    input.as_of = .{ .bytes = "2026-06-11T09:00:00Z" };
    const aged = try c.estimate(a, input);
    try equal(recent.e1rm_grams, aged.e1rm_grams);
    try equal(.stable, aged.trend);
    try expect(aged.stale and recent.confidence != .low);
    try equal(.low, aged.confidence);
    try expect(aged.reference_load == null and aged.calibration != null);
}

test "capability requires explicit family transfer and keeps it qualified" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var input = request(sessions[0..3]);
    input.exercise_id = variant;
    const unknown = try c.estimate(a, input);
    try expect(unknown.e1rm_grams == null and unknown.calibration != null);
    input.transfer = .{ .source_id = bench, .percent = 90 };
    input.accept_reference = true;
    const mapped = try c.estimate(a, input);
    try equal(108_000, mapped.e1rm_grams orelse return error.TestExpectedNonNull);
    try equal(.low, mapped.confidence);
    try expect(mapped.reference_load == null and mapped.calibration != null);
}

test "capability limits one workout to one independent test" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const repeated = comptime workout("01", &.{ standard, standard, standard, standard });
    var input = request(&.{repeated});
    input.accept_reference = true;
    const result = try c.estimate(arena.allocator(), input);
    var contributions: usize = 0;
    for (result.evidence) |item| {
        if (item.weight != 0) contributions += 1;
    }
    try equal(1, contributions);
    try equal(.low, result.confidence);
    try expect(result.reference_load == null and result.calibration != null);
}

test "capability uses scoped profile estimates and excludes unsupported observations" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var input = request(&.{});
    const when = "2026-03-01T09:00:00Z";
    input.observations = &.{
        .{ .id = "other", .kind = .estimated_one_rep_max, .exercise_id = variant.bytes, .observed_at = when, .value = .{ .amount = "300", .unit = "kg" } },
        .{ .id = "assist", .kind = .assistance_capacity, .exercise_id = bench.bytes, .observed_at = when, .value = .{ .amount = "20", .unit = "kg" } },
    };
    try expect((try c.estimate(a, input)).e1rm_grams == null);
    input.observations = &.{.{
        .id = "host-estimate",
        .kind = .estimated_one_rep_max,
        .exercise_id = bench.bytes,
        .observed_at = when,
        .value = .{ .amount = "100", .unit = "lb" },
    }};
    const profile = try c.estimate(a, input);
    try equal(45_359, profile.e1rm_grams orelse return error.TestExpectedNonNull);
}

test "capability separates effort quality from failure, assistance and unusual reps" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const load = metric("load", 100, .kg);
    var sets = [_]training.CompletedSet{
        standard,
        working(&.{ metric("assistance", 15, .kg), reps, effort }),
        working(&.{ load, metric("repetitions", 60, .count), effort }),
        working(&.{ load, reps }),
    };
    sets[0].status = .failed;
    const exercises = [_]training.CompletedExercise{.{ .exercise_id = bench, .sets = &sets }};
    var session = sessions[0];
    session.exercises = &exercises;
    const result = try c.estimate(a, request(&.{session}));
    try equal(sets.len, result.evidence.len);
    try equal(.failed, result.evidence[0].reason);
    try equal(.incompatible_load, result.evidence[1].reason);
    try equal(.unusual_reps, result.evidence[2].reason);
    try equal(.missing_effort, result.evidence[3].reason);
    for (result.evidence[0..3]) |item| try equal(0, item.weight);
    const complete = try c.estimate(a, request(sessions[0..1]));
    try expect(result.evidence[3].weight < complete.evidence[0].weight);
    try expect(result.calibration.?.requires_acceptance);
    try equal(1, (result.calibration orelse return error.TestExpectedNonNull).sets);
}

test "capability projects target reps and effort separately from the reference" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var input = request(sessions[0..3]);
    const base = try c.estimate(a, input);
    try expect(base.target_low_grams.? < 100_000 and base.target_high_grams.? > 100_000);
    input.target_reps = 8;
    const more_reps = try c.estimate(a, input);
    try equal(base.e1rm_grams, more_reps.e1rm_grams);
    try expect(more_reps.target_high_grams.? < base.target_high_grams.?);
    input.target_rir = 2;
    const more_reserve = try c.estimate(a, input);
    try equal(base.e1rm_grams, more_reserve.e1rm_grams);
    try expect(more_reserve.target_high_grams.? < more_reps.target_high_grams.?);
}

test "capability rejects unverified relationships, duplicate sessions and invalid targets" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const duplicate = [_]training.CompletedWorkout{ sessions[0], sessions[0] };
    try std.testing.expectError(error.DuplicateWorkout, c.estimate(a, request(&duplicate)));
    var input = request(&sessions);
    input.target_reps = 0;
    try std.testing.expectError(error.InvalidTarget, c.estimate(a, input));
    input.target_reps = 12;
    input.target_rir = 0;
    _ = try c.estimate(a, input);
    input.target_reps = 13;
    try std.testing.expectError(error.InvalidTarget, c.estimate(a, input));
    input = request(&sessions);
    input.catalog = .{ .exercises = &.{
        catalog.exercises[0],
        .{ .id = variant, .knowledge = .{ .familyId = "different", .loadingMode = .external_load } },
    } };
    input.transfer = .{ .source_id = variant, .percent = 100 };
    try std.testing.expectError(error.InvalidTransfer, c.estimate(a, input));
}

test "capability evidence capacity includes discounted sets" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const sets = try a.alloc(training.CompletedSet, c.max_evidence + 1);
    @memset(sets, standard);
    var exercises = [_]training.CompletedExercise{.{ .exercise_id = bench, .sets = sets }};
    var session = sessions[0];
    session.exercises = &exercises;
    try std.testing.expectError(error.TooManyEntries, c.estimate(a, request(&.{session})));
    for ([_]usize{ c.max_evidence - 1, c.max_evidence }) |count| {
        exercises[0].sets = sets[0..count];
        const result = try c.estimate(a, request(&.{session}));
        try equal(count, result.evidence.len);
        try equal(.same_session, result.evidence[count - 1].reason);
    }
}

test "capability trend follows time, and expired and future evidence cannot set a reference" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lighter = comptime working(&.{ metric("load", 95, .kg), reps, effort });
    const unordered = [_]training.CompletedWorkout{
        sessions[2], workout("01", &.{lighter}), workout("20", &.{anomaly}),
    };
    var input = request(&unordered);
    const rising = try c.estimate(a, input);
    try equal(.rising, rising.trend);
    try equal(.future, rising.evidence[2].reason);
    input.as_of = .{ .bytes = "2027-01-01T00:00:00Z" };
    const expired = try c.estimate(a, input);
    try expect(expired.e1rm_grams == null and expired.target_high_grams == null);
    for (expired.evidence) |e| try equal(.expired, e.reason);
}

test "capability refuses percentage-incompatible targets even with conventional load metrics" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var input = request(sessions[0..3]);
    input.accept_reference = true;
    input.catalog = .{ .exercises = &.{.{ .id = bench, .knowledge = .{ .loadingMode = .assisted_bodyweight } }} };
    const result = try c.estimate(arena.allocator(), input);
    try expect(result.e1rm_grams == null and result.reference_load == null and result.calibration == null);
    for (result.evidence) |e| try equal(.incompatible_load, e.reason);
}

test "unsupported failed warmups do not revoke a reference from eligible work" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const warmup = workout("10", &.{.{ .kind = .{ .bytes = "warmup" }, .status = .failed, .actual_metrics = &.{} }});
    var r = request(&.{ sessions[2], warmup, sessions[0], sessions[1] });
    r.accept_reference = true;
    const result = try c.estimate(arena.allocator(), r);
    try equal(.high, result.confidence);
    try equal(.unsupported_kind, result.evidence[1].reason);
    try std.testing.expectEqualStrings("120", result.reference_load.?.amount);
}

test "capability agrees with rational Epley across effort encodings and mass units" {
    for (1..13) |n| {
        for (0..@min(5, 13 - n)) |reserve| {
            const effective = n + reserve;
            // A 30 kg load adds exactly 1 kg per effective rep except for a single.
            const expected: u32 = @intCast(if (effective == 1) 30000 else 30000 + effective * 1000);
            const count = metric("repetitions", @intCast(n), .count);
            const direct = working(&.{ metric("load", 30, .kg), count, metric("rir", @intCast(reserve), .rir) });
            const alternate = working(&.{ metric("rpe", @intCast(10 - reserve), .rpe), count, metric("load", 30000, .g) });
            try equal(expected, c.setEstimate(catalog.exercises[0], direct).?);
            try equal(expected, c.setEstimate(catalog.exercises[0], alternate).?);
        }
    }
}

test "capability checks fractional ordering before computing whole-day age" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var session = sessions[0];
    session.completed_at = try .parse("2026-03-11T10:00:00.001+01:00");
    const result = try c.estimate(arena.allocator(), request(&.{session}));
    try equal(.future, result.evidence[0].reason);
    try expect(result.e1rm_grams == null);
    session.started_at = try .parse("2026-03-11T09:00:00.002Z");
    try std.testing.expectError(error.InvalidWorkoutTime, c.estimate(arena.allocator(), request(&.{session})));
}
