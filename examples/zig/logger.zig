//! A host-owned workout from catalog search through a new personal record.
//! Run with zig build test-workflows. All times, IDs and storage come from the host.
const std = @import("std");
const caudex = @import("caudex");
const tracking = @import("caudex_tracking");
const workflows = @import("caudex_workflows");
const catalog = @import("caudex_exercise_catalog");
const log = workflows.logger;
const analytics = caudex.history.analytics;
const inventory = caudex.load_math.inventory;
const expect = std.testing.expect;
const equal = std.testing.expectEqual;

fn id(bytes: []const u8) tracking.Id {
    return .{ .bytes = bytes };
}

fn kg(n: i64) tracking.Measurement {
    return .{ .unit = .kg, .value = .{ .mantissa = n, .scale = 0 } };
}

fn performance(load: tracking.Measurement) [2]tracking.Metric {
    return .{
        .{ .code = id("load"), .value = load },
        .{ .code = id("repetitions"), .value = .{
            .unit = .count,
            .value = .{ .mantissa = 5, .scale = 0 },
        } },
    };
}

const scope = tracking.Scope{ .host_scope_key = id("local"), .athlete_id = id("sam") };
const yesterday = tracking.Timestamp{ .bytes = "2026-05-01T12:00:00Z" };
const today = tracking.Timestamp{ .bytes = "2026-05-02T12:00:00Z" };
const previous = tracking.Workout{
    .id = id("previous"),
    .scope = scope,
    .revision = 4,
    .status = .completed,
    .started_at = yesterday,
    .completed_at = yesterday,
    .exercises = &.{.{
        .id = id("old-member"),
        .exercise_id = id("free-exercise-db:Barbell_Squat"),
        .sets = &.{.{
            .id = id("old-set"),
            .kind = id("working"),
            .status = .completed,
            .recorded_at = yesterday,
            .actual_metrics = &performance(kg(55)),
        }},
    }},
};

test "find a lift, start a saved template, log a record and inspect its plates" {
    const source = try catalog.load(std.testing.allocator);
    defer source.deinit();
    var choices: [1]*const catalog.Record = undefined;
    const found = try catalog.search(source.value.records, .{
        .category = "strength",
        .text = "barbell squat",
        .max_results = choices.len,
    }, &choices);
    try equal(1, found.len);
    var equipment: [1][]const u8 = undefined;
    var muscles: [16]caudex.canonical.MuscleContribution = undefined;
    const projected = try catalog.project(found[0].*, .{
        .equipment_ids = &equipment,
        .muscle_contributions = &muscles,
    });

    var matches: [1]tracking.ManagedExercise = undefined;
    const search = try log.searchExercises(.{ .exercises = &.{.{
        .host_scope_key = scope.host_scope_key,
        .exercise = projected,
        .availability = .active,
        .revision = 1,
        .updated_at = yesterday,
    }} }, .{ .host_scope_key = scope.host_scope_key, .text = "barbell", .max_results = 1 }, &matches);
    try equal(1, search.found.len);
    const lift = search.found[0].exercise;
    const exercise_id = id(lift.id);
    const last = (try log.lastPerformance(&.{previous}, .{
        .scope = scope,
        .exercise_id = exercise_id,
    })).found;
    try std.testing.expectEqualDeep(kg(55), last.exercises[0].sets[0].actual_metrics[0].value);

    var saved = workflows.WorkoutTemplate{
        .id = id("lower"),
        .display_name = "Lower body",
        .revision = 3,
        .exercises = &.{.{
            .exercise_id = exercise_id,
            .notes = "Pause at depth",
            .sets = &.{.{ .target_metrics = &performance(kg(60)) }},
        }},
    };
    const selected = (try log.selectTemplate(&.{saved}, id("lower"))) orelse return error.MissingTemplate;
    var members: [1]tracking.ExerciseMembership = undefined;
    var sets: [1]tracking.TrackedSet = undefined;
    var prescribed: [1]tracking.PrescribedExercise = undefined;
    var targets: [1]tracking.PrescribedSet = undefined;
    var issues: [1]tracking.Issue = undefined;
    const active = (try log.startTemplate(selected, &.{lift}, .{
        .scope = scope,
        .created_at = today,
        .ids = .{
            .workout_id = id("today"),
            .membership_ids = &.{id("member")},
            .set_ids = &.{id("record-set")},
        },
    }, .{
        .exercises = &members,
        .sets = &sets,
        .prescription_exercises = &prescribed,
        .prescription_sets = &targets,
        .metrics = &.{},
    }, &issues)).accepted;

    // Replace the saved revision. Keep borrowed data for the old one alive.
    saved.revision += 1;
    saved.exercises = &.{};
    const latest = (try log.selectTemplate(&.{ selected, saved }, selected.id)) orelse return error.MissingTemplate;
    try equal(4, latest.revision);
    try equal(3, (active.provenance orelse return error.MissingProvenance).template.template_revision);
    const member = active.exercises[0];
    const set = member.sets[0];
    const stock = inventory.Inventory{ .semantics = .total, .equipment = .{ .barbell = .{
        .bar = kg(20),
        .plates = &.{.{ .weight = kg(20), .count = 2 }},
    } } };
    const query = inventory.Query{ .requested = set.target_metrics[0].value };
    const loading = (try log.loading(stock, query)).resolved;
    try std.testing.expectEqualDeep((try inventory.solve(stock, query)).resolved, loading);
    try equal(1, loading.plates()[0].count);

    var next_members: [1]tracking.ExerciseMembership = undefined;
    var next_sets: [1]tracking.TrackedSet = undefined;
    const logged = (try log.logSet(.{ .workouts = &.{active} }, .{
        .metadata = .{ .command_id = id("log"), .occurred_at = today },
        .scope = scope,
        .workout_id = active.id,
        .expected_revision = active.revision,
        .membership_id = member.id,
        .set_id = set.id,
        .actual_metrics = &performance(loading.effective),
        .completed_at = today,
    }, &next_members, &next_sets, &issues)).accepted.workout;
    var noted_members: [1]tracking.ExerciseMembership = undefined;
    const noted = (try log.annotate(.{ .workouts = &.{logged} }, .{
        .metadata = .{ .command_id = id("note"), .occurred_at = today },
        .scope = scope,
        .workout_id = logged.id,
        .expected_revision = logged.revision,
        .membership_id = member.id,
        .annotations = .{ .notes = "Paused all five" },
    }, &noted_members, &issues)).accepted.workout;
    const finished = (try log.finish(.{ .workouts = &.{noted} }, .{ .complete = .{
        .metadata = .{ .command_id = id("finish"), .occurred_at = today },
        .scope = scope,
        .workout_id = noted.id,
        .expected_revision = noted.revision,
        .completed_at = today,
    } }, &issues)).accepted.workout;
    try std.testing.expectEqualStrings("Pause at depth", finished.prescription[0].notes orelse return error.MissingPrescriptionNotes);

    const exercise = caudex.training.Exercise{ .id = exercise_id };
    var exercises: [2]caudex.training.CompletedExercise = undefined;
    var results: [2]caudex.training.CompletedSet = undefined;
    var history: [2]caudex.training.CompletedWorkout = undefined;
    for ([_]tracking.Workout{ last, finished }, 0..) |workout, i| {
        history[i] = (try log.completeForHistory(
            workout,
            .{ .exercises = &.{exercise} },
            exercises[i..][0..1],
            results[i..][0..1],
            &issues,
        )).accepted;
    }
    try std.testing.expectEqualStrings("Paused all five", history[1].exercises[0].notes orelse return error.MissingExerciseNotes);
    const request = analytics.Request{
        .history = .{ .workouts = &history },
        .exercise = exercise,
        .window = .{ .start = yesterday.unixSeconds(), .end = today.unixSeconds() + 1 },
    };
    var rows: [2]analytics.Row = undefined;
    const best = (try log.records(std.testing.allocator, request, .{}, &rows)).summary.best_load orelse return error.MissingBestLoad;
    const direct = try analytics.query(std.testing.allocator, request, .{}, &rows);
    try std.testing.expectEqualDeep(direct.summary.best_load orelse return error.MissingBestLoad, best);
    const best_grams = best.load_grams orelse return error.MissingLoad;
    try equal(60_000, best_grams);
    try std.testing.expectEqualStrings(set.id.bytes, best.source.set_id orelse return error.MissingSetId);
    try expect((rows[0].load_grams orelse return error.MissingLoad) < best_grams);
}
