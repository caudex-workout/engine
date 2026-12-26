const std = @import("std");
const a = @import("analytics.zig");
const t = @import("training.zig");
const equal = std.testing.expectEqual;
const allocator = std.testing.allocator;

fn metric(code: []const u8, n: i64, unit: @import("primitives.zig").Unit) t.Metric {
    return .{ .code = .{ .bytes = code }, .value = .{
        .value = .{ .mantissa = n, .scale = 0 },
        .unit = unit,
    } };
}
const reps = metric("repetitions", 5, .count);
const bench = t.Exercise{ .id = .{ .bytes = "bench" } };
fn work(metrics: []const t.Metric) t.CompletedSet {
    return .{
        .kind = .{ .bytes = "working" },
        .status = .completed,
        .actual_metrics = metrics,
        .target_metrics = &.{reps},
    };
}
fn session(comptime day: []const u8, comptime sets: []const t.CompletedSet) t.CompletedWorkout {
    const time = t.Timestamp{ .bytes = "2026-01-" ++ day ++ "T00:00:00Z" };
    return .{
        .id = .{ .bytes = day },
        .started_at = time,
        .completed_at = time,
        .exercises = &.{.{ .exercise_id = bench.id, .sets = sets }},
    };
}
const first = session("01", &.{work(&.{ reps, metric("load", 100, .lb), metric("rir", 1, .rir) })});
const kilograms = t.Metric{
    .code = .{ .bytes = "load" },
    .value = .{ .unit = .kg, .value = .{ .mantissa = 45359237, .scale = 6 } },
};
const second = session("02", &.{work(&.{ reps, kilograms, metric("rpe", 9, .rpe) })});
const third = session("03", &.{work(&.{ reps, metric("load", 50, .kg) })});
const start = first.completed_at.unixSeconds();
const day_seconds = 86400;
fn request(history: []const t.CompletedWorkout) a.Request {
    return .{
        .history = .{ .workouts = history },
        .exercise = bench,
        .benchmark_reps = 5,
        .window = .{ .start = start, .end = start + 3 * day_seconds },
    };
}

test "analytics corrections replace records and conversions preserve earliest ties" {
    var sessions = [_]t.CompletedWorkout{ third, second, first };
    var rows: [3]a.Row = undefined;
    const before = (try a.query(allocator, request(&sessions), .{}, &rows)).summary;
    try equal(50000, (before.benchmark orelse return error.TestExpectedNonNull).load_grams orelse return error.TestExpectedNonNull);
    try equal(250000, (before.best_volume orelse return error.TestExpectedNonNull).volume_gram_reps orelse return error.TestExpectedNonNull);
    try equal(1, before.rir[10]);
    try equal(1, before.rpe[90]);
    try equal(3, before.targets_met);
    try equal(2 * day_seconds, (before.velocity orelse return error.TestExpectedNonNull).elapsed_seconds);
    sessions[0] = session("03", &.{work(&.{ metric("repetitions", 4, .count), metric("load", 40, .kg) })});
    const edited = (try a.query(allocator, request(&sessions), .{}, &rows)).summary;
    try equal(2, edited.targets_met);
    try equal(45359, (edited.best_load orelse return error.TestExpectedNonNull).load_grams orelse return error.TestExpectedNonNull);
    try std.testing.expectEqualStrings("01", edited.best_load.?.source.workout_id);
    try std.testing.expect(edited.velocity.?.delta_grams < 0);
    try equal((edited.e1rm_high orelse return error.TestExpectedNonNull).e1rm_grams, rows[1].e1rm_grams);
}

test "analytics pages and unequal blocks retain complete evidence and denominators" {
    const r = request(&.{ second, third, first });
    var rows: [3]a.Row = undefined;
    const all = try a.query(allocator, r, .{}, &rows);
    var page: [1]a.Row = undefined;
    for (rows, 0..) |row, i| {
        const one = try a.query(allocator, r, .{ .limit = 1, .offset = @intCast(i) }, &page);
        try std.testing.expectEqualDeep(row, one.rows[0]);
        try std.testing.expectEqualDeep(all.summary, one.summary);
    }
    var base = r;
    base.window.end = start + day_seconds;
    const blocks = try a.compare(allocator, base, .{ .start = base.window.end, .end = r.window.end });
    try equal(1, blocks.baseline.exposures);
    try equal(2, blocks.current.exposures);
    try equal(.low, blocks.baseline.confidence);
    try equal(.moderate, blocks.current.confidence);
    try equal(2 * day_seconds, blocks.current.weeklyFrequency().denominator);
    try std.testing.expectEqualStrings("03", blocks.current.best_load.?.source.workout_id);
    try equal(null, blocks.baseline.velocity);
    try equal(0, (try a.query(allocator, r, .{ .offset = 3 }, &.{})).rows.len);
    try std.testing.expectError(error.OutputLimitReached, a.query(allocator, r, .{}, &page));
}

test "analytics excludes non-work sets and separates assistance and variants" {
    const assisted = comptime work(&.{ reps, metric("assistance", 10, .kg) });
    const mixed = session("01", &.{
        assisted,                                                                              work(&.{reps}),
        .{ .kind = .{ .bytes = "warmup" }, .status = .completed, .actual_metrics = &.{reps} }, .{ .kind = .{ .bytes = "working" }, .status = .partial, .actual_metrics = &.{reps} },
        .{ .kind = .{ .bytes = "working" }, .status = .failed, .actual_metrics = &.{reps} },
    });
    var r = request(&.{mixed});
    var rows: [1]a.Row = undefined;
    const free = try a.query(allocator, r, .{}, &rows);
    try equal(1, free.rows[0].source.set_index);
    try equal(null, free.summary.best_load);
    r.assistance_grams = 10000;
    const aided = try a.query(allocator, r, .{}, &rows);
    try equal(0, aided.rows[0].source.set_index);
    try equal(null, aided.summary.e1rm_high);
    r.exercise.id.bytes = "paused";
    try equal(0, (try a.query(allocator, r, .{}, &rows)).summary.sets);
}

test "analytics bounds are checked before filtering and output" {
    try std.testing.expectError(error.DuplicateWorkout, a.query(allocator, request(&.{ first, first }), .{}, &.{}));
    try std.testing.expectError(error.InvalidPage, a.query(allocator, request(&.{}), .{ .limit = 257 }, &.{}));
    try std.testing.expectError(error.InvalidPage, a.query(allocator, request(&.{}), .{ .limit = 0 }, &.{}));
    const sets = try allocator.alloc(t.CompletedSet, a.max_entries + 1);
    defer allocator.free(sets);
    @memset(sets, work(&.{reps}));
    var exercises = [_]t.CompletedExercise{.{ .exercise_id = bench.id, .sets = sets }};
    var workouts = [_]t.CompletedWorkout{first};
    workouts[0].exercises = &exercises;
    const r = request(&workouts);
    try std.testing.expectError(error.TooManyEntries, a.query(allocator, r, .{}, &.{}));
    for ([_]usize{ a.max_entries - 1, a.max_entries }) |n| {
        exercises[0].sets = sets[0..n];
        const result = try a.query(allocator, r, .{ .offset = @intCast(n) }, &.{});
        try equal(n, result.summary.sets);
    }
}

test "analytics distinguishes explicit zero assistance and unknown target completion" {
    const zero = comptime metric("assistance", 0, .kg);
    const half = t.Metric{
        .code = .{ .bytes = "rpe" },
        .value = .{ .value = .{ .mantissa = 85, .scale = 1 }, .unit = .rpe },
    };
    const w = session("01", &.{.{
        .kind = .{ .bytes = "working" },
        .status = .completed,
        .actual_metrics = &.{ reps, zero, half },
        .target_metrics = &.{ reps, metric("load", 30, .kg) },
    }});
    var r = request(&.{w});
    var rows: [1]a.Row = undefined;
    try equal(0, (try a.query(allocator, r, .{}, &rows)).summary.sets);
    r.assistance_grams = 0;
    const result = try a.query(allocator, r, .{}, &rows);
    try equal(1, result.summary.rpe[85]);
    try equal(null, result.rows[0].target_met);
    try equal(0, result.summary.targets);
    try equal(.unavailable, result.summary.confidence);
}

test "analytics rejects malformed metrics and releases scratch on failure" {
    const invalid = session("01", &.{work(&.{ reps, reps })});
    try std.testing.expectError(error.InvalidMetric, a.query(allocator, request(&.{invalid}), .{}, &.{}));
    var r = request(&.{first});
    r.window.end = start;
    try std.testing.expectError(error.InvalidQuery, a.query(allocator, r, .{}, &.{}));
}
