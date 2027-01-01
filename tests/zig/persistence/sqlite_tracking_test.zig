const std = @import("std");
const persistence = @import("caudex_persistence");
const sqlite = @import("caudex_sqlite");
const tracking = @import("caudex_tracking");

const scope: tracking.Scope = .{
    .host_scope_key = .{ .bytes = "local-profile" },
    .athlete_id = .{ .bytes = "athlete-1" },
};
const start: tracking.StartWorkoutCommand = .{
    .metadata = .{
        .command_id = .{ .bytes = "command-start-1" },
        .occurred_at = .{ .bytes = "2026-07-26T12:00:00Z" },
    },
    .scope = scope,
    .workout_id = .{ .bytes = "workout-1" },
    .started_at = .{ .bytes = "2026-07-26T12:00:00Z" },
};

test "workout started through one instance is read through another" {
    var temporary = std.testing.tmpDir(.{});
    defer temporary.cleanup();
    const path = try databasePath(temporary, "tracking.sqlite");
    defer std.testing.allocator.free(path);

    {
        const writer = try sqlite.open(path, .{});
        defer writer.close();
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const result = try writer.startWorkout(arena.allocator(), start);
        try expectAccepted(result, .applied, "workout-1");
    }
    {
        const reader = try sqlite.open(path, .{});
        defer reader.close();
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const result = try reader.readWorkout(arena.allocator(), .{
            .scope = scope,
            .workout_id = start.workout_id,
        });
        try std.testing.expectEqualStrings("workout-1", result.found.id.bytes);
        try std.testing.expectEqual(@as(u64, 1), result.found.revision);
        try std.testing.expectEqual(tracking.WorkoutStatus.active, result.found.status);
    }
}

test "workflow-instantiated provenance and prescription survive reopen" {
    var temporary = std.testing.tmpDir(.{});
    defer temporary.cleanup();
    const path = try databasePath(temporary, "workflow.sqlite");
    defer std.testing.allocator.free(path);
    const target: tracking.Metric = .{
        .code = .{ .bytes = "load" },
        .value = .{ .value = .{ .mantissa = 18500, .scale = 2 }, .unit = .lb },
    };
    const prescribed_set: tracking.PrescribedSet = .{ .set_id = .{ .bytes = "set-1" }, .kind = .{ .bytes = "working" }, .target_metrics = &.{target} };
    const prescription: tracking.PrescribedExercise = .{ .membership_id = .{ .bytes = "membership-1" }, .exercise_id = .{ .bytes = "squat" }, .sets = &.{prescribed_set} };
    const workout: tracking.Workout = .{
        .id = .{ .bytes = "workflow-workout-1" },
        .scope = scope,
        .revision = 1,
        .status = .active,
        .started_at = .{ .bytes = "2026-07-26T12:00:00Z" },
        .exercises = &.{.{ .id = prescription.membership_id, .exercise_id = prescription.exercise_id, .sets = &.{.{ .id = prescribed_set.set_id, .kind = prescribed_set.kind, .target_metrics = prescribed_set.target_metrics }} }},
        .origin = .recommendation,
        .provenance = .{ .recommendation = .{
            .accepted_recommendation_id = .{ .bytes = "accepted-1" },
            .input_fingerprint = "input-fingerprint",
            .result_fingerprint = "result-fingerprint",
            .methodology_id = .{ .bytes = "caudex.double-progression" },
            .methodology_version = "1.0.0",
            .methodology_config_version = 1,
        } },
        .prescription = &.{prescription},
    };
    {
        const writer = try sqlite.open(path, .{});
        defer writer.close();
        try writer.saveInstantiatedWorkout(std.testing.allocator, workout);
    }
    const reader = try sqlite.open(path, .{});
    defer reader.close();
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const loaded = (try reader.readWorkout(arena.allocator(), .{ .scope = scope, .workout_id = workout.id })).found;
    try std.testing.expectEqual(tracking.WorkoutOrigin.recommendation, loaded.origin);
    try std.testing.expectEqualStrings("result-fingerprint", loaded.provenance.?.recommendation.result_fingerprint);
    try std.testing.expectEqual(@as(i64, 18500), loaded.prescription[0].sets[0].target_metrics[0].value.value.mantissa);
}

test "retry returns replay without duplicating or replacing the workout" {
    const database = try sqlite.openInMemory(.{});
    defer database.close();
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    try expectAccepted(
        try database.startWorkout(arena.allocator(), start),
        .applied,
        "workout-1",
    );
    try expectAccepted(
        try database.startWorkout(arena.allocator(), start),
        .replayed,
        "workout-1",
    );

    var changed = start;
    changed.workout_id = .{ .bytes = "workout-2" };
    const conflict = try database.startWorkout(arena.allocator(), changed);
    try expectRejected(
        conflict,
        tracking.issue_codes.command_payload_conflict,
    );
    try expectNotFound(try database.readWorkout(arena.allocator(), .{
        .scope = scope,
        .workout_id = changed.workout_id,
    }));
    const original = try database.readWorkout(arena.allocator(), .{
        .scope = scope,
        .workout_id = start.workout_id,
    });
    try std.testing.expectEqualStrings("workout-1", original.found.id.bytes);
}

test "portable active workout preserves exact targets scope and start replay" {
    const source = try sqlite.openInMemory(.{});
    defer source.close();
    const destination = try sqlite.openInMemory(.{});
    defer destination.close();
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    try source.replaceCatalog(allocator, .{ .host_scope_key = scope.host_scope_key.bytes, .as_of = start.started_at.bytes }, &.{.{ .id = "bench" }});
    _ = try source.startWorkout(allocator, start);
    _ = try source.addExercise(allocator, .{
        .metadata = metadata("portable-add-bench"),
        .scope = scope,
        .workout_id = start.workout_id,
        .expected_revision = 1,
        .membership_id = .{ .bytes = "bench-membership" },
        .exercise_id = .{ .bytes = "bench" },
        .anchor = .end,
    });
    const target: tracking.Metric = .{ .code = .{ .bytes = "load" }, .value = .{ .value = .{ .mantissa = 18500, .scale = 2 }, .unit = .lb } };
    _ = try source.addSet(allocator, .{
        .metadata = metadata("portable-add-set"),
        .scope = scope,
        .workout_id = start.workout_id,
        .expected_revision = 2,
        .membership_id = .{ .bytes = "bench-membership" },
        .set_id = .{ .bytes = "set-1" },
        .kind = .{ .bytes = "working" },
        .target_metrics = &.{target},
        .anchor = .end,
    });

    const document = try source.portableStore().exportData(allocator, .{ .host_scope_key = scope.host_scope_key.bytes, .exported_at = "2026-08-04T12:00:00Z" });
    try std.testing.expectEqualStrings("athlete-1", document.activeWorkouts[0].athleteId.?);
    try std.testing.expectEqualStrings("185.00", document.activeWorkouts[0].snapshot.workouts[0].exercises[0].sets[0].targetMetrics[0].value.amount);
    const imported = try destination.portableStore().importData(allocator, .{ .schemaVersion = 1, .mode = .replace, .conflictPolicy = .overwrite, .dryRun = false, .document = document });
    try std.testing.expect(imported.valid);
    const loaded = (try destination.readWorkout(allocator, .{ .scope = scope, .workout_id = start.workout_id })).found;
    try std.testing.expectEqual(@as(u64, 3), loaded.revision);
    try std.testing.expectEqual(0, loaded.timing.?.active_ms);
    try std.testing.expectEqual(@as(i64, 18500), loaded.exercises[0].sets[0].target_metrics[0].value.value.mantissa);
    const replay = try destination.startWorkout(allocator, start);
    try std.testing.expectEqual(1, replay.accepted.workout.revision);
    try std.testing.expectEqual(0, replay.accepted.workout.timing.?.active_ms);
    try std.testing.expectEqual(tracking.CommandDisposition.replayed, replay.accepted.disposition);
}

test "portable paused checkpoint resumes once and survives completion in tracking history" {
    const source = try sqlite.openInMemory(.{});
    defer source.close();
    const destination = try sqlite.openInMemory(.{});
    defer destination.close();
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    _ = try source.startWorkout(allocator, start);
    _ = try source.pauseWorkout(allocator, session("pause-before-transfer", 1));
    const document = try source.portableStore().exportData(allocator, .{
        .host_scope_key = scope.host_scope_key.bytes,
        .exported_at = "2026-07-26T12:02:00Z",
    });
    const imported = try destination.portableStore().importData(allocator, .{
        .schemaVersion = 1,
        .mode = .replace,
        .conflictPolicy = .overwrite,
        .dryRun = false,
        .document = document,
    });
    try std.testing.expect(imported.valid);
    const loaded = (try destination.readWorkout(allocator, .{ .scope = scope, .workout_id = start.workout_id })).found;
    try std.testing.expectEqual(.paused, loaded.status);
    try std.testing.expectEqual(60_000, loaded.timing.?.active_ms);
    try std.testing.expectEqual(60_000, loaded.timing.?.elapsed_ms);
    var resume_command = session("resume-after-transfer", 2);
    resume_command.metadata.occurred_at = .{ .bytes = "2026-07-26T12:03:00Z" };
    _ = try destination.resumeWorkout(allocator, resume_command);
    const resumed = try destination.resumeWorkout(allocator, resume_command);
    try std.testing.expectEqual(.replayed, resumed.accepted.disposition);
    try std.testing.expectEqual(180_000, resumed.accepted.workout.timing.?.elapsed_ms);
    try std.testing.expectEqual(60_000, resumed.accepted.workout.timing.?.active_ms);
    _ = try destination.completeWorkout(allocator, .{
        .metadata = .{ .command_id = .{ .bytes = "finish" }, .occurred_at = .{ .bytes = "2026-07-26T12:05:00Z" } },
        .scope = scope,
        .workout_id = start.workout_id,
        .expected_revision = 3,
        .completed_at = .{ .bytes = "2026-07-26T12:05:00Z" },
    });
    const history = try destination.listHistory(allocator, .{ .scope = scope, .max_results = 1 });
    try std.testing.expectEqual(300_000, history.workouts[0].timing.?.elapsed_ms);
    try std.testing.expectEqual(180_000, history.workouts[0].timing.?.active_ms);
}

test "rejected duplicate rolls back without recording its command receipt" {
    const database = try sqlite.openInMemory(.{});
    defer database.close();
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    _ = try database.startWorkout(arena.allocator(), start);
    var duplicate = start;
    duplicate.metadata.command_id = .{ .bytes = "command-start-2" };
    const rejected = try database.startWorkout(arena.allocator(), duplicate);
    try expectRejected(rejected, tracking.issue_codes.workout_id_conflict);

    duplicate.workout_id = .{ .bytes = "workout-2" };
    try expectAccepted(
        try database.startWorkout(arena.allocator(), duplicate),
        .applied,
        "workout-2",
    );
    const stored = try database.readWorkout(arena.allocator(), .{
        .scope = scope,
        .workout_id = duplicate.workout_id,
    });
    try std.testing.expectEqualStrings("workout-2", stored.found.id.bytes);
}

test "invalid start is rejected and leaves no workout or receipt" {
    const database = try sqlite.openInMemory(.{});
    defer database.close();
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    var invalid = start;
    invalid.started_at = .{ .bytes = "invalid" };
    try expectRejected(
        try database.startWorkout(arena.allocator(), invalid),
        tracking.issue_codes.invalid_timestamp,
    );

    invalid.started_at = start.started_at;
    try expectAccepted(
        try database.startWorkout(arena.allocator(), invalid),
        .applied,
        "workout-1",
    );
}

test "execution failure rolls back before workout and receipt become visible" {
    const database = try sqlite.openInMemory(.{});
    defer database.close();
    var no_memory: [0]u8 = .{};
    var failing = std.heap.FixedBufferAllocator.init(&no_memory);
    try std.testing.expectError(
        error.OutOfMemory,
        database.startWorkout(failing.allocator(), start),
    );

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try expectNotFound(try database.readWorkout(arena.allocator(), .{
        .scope = scope,
        .workout_id = start.workout_id,
    }));
    try expectAccepted(
        try database.startWorkout(arena.allocator(), start),
        .applied,
        "workout-1",
    );
}

test "exercise add remove and reorder persist atomically" {
    const database = try sqlite.openInMemory(.{});
    defer database.close();
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    try database.replaceCatalog(allocator, .{
        .host_scope_key = scope.host_scope_key.bytes,
        .as_of = start.started_at.bytes,
    }, &.{
        persistence.canonical.Exercise{ .id = "bench" },
        persistence.canonical.Exercise{ .id = "row" },
    });
    _ = try database.startWorkout(allocator, start);

    const bench = try database.addExercise(allocator, .{
        .metadata = metadata("add-bench"),
        .scope = scope,
        .workout_id = start.workout_id,
        .expected_revision = 1,
        .membership_id = .{ .bytes = "bench-membership" },
        .exercise_id = .{ .bytes = "bench" },
        .anchor = .end,
    });
    try expectOrder(bench.accepted.workout, &.{"bench-membership"});
    const bench_replay = try database.addExercise(allocator, .{
        .metadata = metadata("add-bench"),
        .scope = scope,
        .workout_id = start.workout_id,
        .expected_revision = 1,
        .membership_id = .{ .bytes = "bench-membership" },
        .exercise_id = .{ .bytes = "bench" },
        .anchor = .end,
    });
    try std.testing.expectEqual(tracking.CommandDisposition.replayed, bench_replay.accepted.disposition);
    try std.testing.expectEqual(@as(u64, 2), bench_replay.accepted.workout.revision);
    const row = try database.addExercise(allocator, .{
        .metadata = metadata("add-row"),
        .scope = scope,
        .workout_id = start.workout_id,
        .expected_revision = 2,
        .membership_id = .{ .bytes = "row-membership" },
        .exercise_id = .{ .bytes = "row" },
        .anchor = .beginning,
    });
    try expectOrder(row.accepted.workout, &.{
        "row-membership",
        "bench-membership",
    });
    const reordered = try database.reorderExercise(allocator, .{
        .metadata = metadata("reorder-bench"),
        .scope = scope,
        .workout_id = start.workout_id,
        .expected_revision = 3,
        .membership_id = .{ .bytes = "bench-membership" },
        .anchor = .beginning,
    });
    try expectOrder(reordered.accepted.workout, &.{
        "bench-membership",
        "row-membership",
    });
    const removed = try database.removeExercise(allocator, .{
        .metadata = metadata("remove-row"),
        .scope = scope,
        .workout_id = start.workout_id,
        .expected_revision = 4,
        .membership_id = .{ .bytes = "row-membership" },
    });
    try expectOrder(removed.accepted.workout, &.{"bench-membership"});

    const persisted = try database.readWorkout(allocator, .{
        .scope = scope,
        .workout_id = start.workout_id,
    });
    try std.testing.expectEqual(@as(u64, 5), persisted.found.revision);
    try expectOrder(persisted.found, &.{"bench-membership"});

    const rejected = try database.reorderExercise(allocator, .{
        .metadata = metadata("bad-reorder"),
        .scope = scope,
        .workout_id = start.workout_id,
        .expected_revision = 5,
        .membership_id = .{ .bytes = "bench-membership" },
        .anchor = .{ .after = .{ .bytes = "missing-membership" } },
    });
    try expectRejected(rejected, tracking.issue_codes.invalid_exercise_anchor);
    const unchanged = try database.readWorkout(allocator, .{
        .scope = scope,
        .workout_id = start.workout_id,
    });
    try std.testing.expectEqual(@as(u64, 5), unchanged.found.revision);
    try expectOrder(unchanged.found, &.{"bench-membership"});
}

test "adapter distinguishes archived and missing catalog exercises" {
    const database = try sqlite.openInMemory(.{});
    defer database.close();
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const catalog_scope: persistence.CatalogScope = .{
        .host_scope_key = scope.host_scope_key.bytes,
        .as_of = start.started_at.bytes,
    };
    try database.replaceCatalog(allocator, catalog_scope, &.{
        persistence.canonical.Exercise{ .id = "archived" },
    });
    try database.replaceCatalog(allocator, catalog_scope, &.{});
    _ = try database.startWorkout(allocator, start);

    const archived = try database.addExercise(allocator, .{
        .metadata = metadata("add-archived"),
        .scope = scope,
        .workout_id = start.workout_id,
        .expected_revision = 1,
        .membership_id = .{ .bytes = "membership-1" },
        .exercise_id = .{ .bytes = "archived" },
        .anchor = .end,
    });
    try expectRejected(archived, tracking.issue_codes.exercise_archived);
    const missing = try database.addExercise(allocator, .{
        .metadata = metadata("add-missing"),
        .scope = scope,
        .workout_id = start.workout_id,
        .expected_revision = 1,
        .membership_id = .{ .bytes = "membership-1" },
        .exercise_id = .{ .bytes = "never-existed" },
        .anchor = .end,
    });
    try expectRejected(missing, tracking.issue_codes.exercise_not_found);
}

test "set lifecycle is exact idempotent and transactional" {
    const database = try sqlite.openInMemory(.{});
    defer database.close();
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    try database.replaceCatalog(allocator, .{
        .host_scope_key = scope.host_scope_key.bytes,
        .as_of = start.started_at.bytes,
    }, &.{persistence.canonical.Exercise{ .id = "bench" }});
    _ = try database.startWorkout(allocator, start);
    _ = try database.addExercise(allocator, .{
        .metadata = metadata("add-bench"),
        .scope = scope,
        .workout_id = start.workout_id,
        .expected_revision = 1,
        .membership_id = .{ .bytes = "bench-membership" },
        .exercise_id = .{ .bytes = "bench" },
        .anchor = .end,
    });
    const target: tracking.Metric = .{
        .code = .{ .bytes = "load" },
        .value = .{ .value = .{ .mantissa = 1025, .scale = 1 }, .unit = .kg },
    };
    const actual: tracking.Metric = .{
        .code = .{ .bytes = "rpe" },
        .value = .{ .value = .{ .mantissa = 85, .scale = 1 }, .unit = .rpe },
    };
    const add: tracking.AddSetCommand = .{
        .metadata = metadata("add-set-1"),
        .scope = scope,
        .workout_id = start.workout_id,
        .expected_revision = 2,
        .membership_id = .{ .bytes = "bench-membership" },
        .set_id = .{ .bytes = "set-1" },
        .kind = .{ .bytes = "working" },
        .target_metrics = &.{target},
        .anchor = .end,
    };
    const applied = try database.addSet(allocator, add);
    try std.testing.expectEqual(tracking.CommandDisposition.applied, applied.accepted.disposition);
    const replayed = try database.addSet(allocator, add);
    try std.testing.expectEqual(tracking.CommandDisposition.replayed, replayed.accepted.disposition);
    try std.testing.expectEqual(@as(u64, 3), replayed.accepted.workout.revision);

    var conflicting = add;
    conflicting.kind = .{ .bytes = "warmup" };
    try expectRejected(
        try database.addSet(allocator, conflicting),
        tracking.issue_codes.command_payload_conflict,
    );
    var stale = add;
    stale.metadata = metadata("stale-add");
    stale.set_id = .{ .bytes = "set-stale" };
    stale.expected_revision = 2;
    try expectRejected(
        try database.addSet(allocator, stale),
        tracking.issue_codes.revision_conflict,
    );

    const completed = try database.completeSet(allocator, .{
        .metadata = metadata("complete-set-1"),
        .scope = scope,
        .workout_id = start.workout_id,
        .expected_revision = 3,
        .membership_id = .{ .bytes = "bench-membership" },
        .set_id = .{ .bytes = "set-1" },
        .actual_metrics = &.{actual},
        .completed_at = .{ .bytes = "2026-07-26T12:02:00Z" },
    });
    const stored_set = completed.accepted.workout.exercises[0].sets[0];
    try std.testing.expectEqual(tracking.SetStatus.completed, stored_set.status);
    try std.testing.expectEqual(@as(i64, 1025), stored_set.target_metrics[0].value.value.mantissa);
    try std.testing.expectEqual(@as(i64, 85), stored_set.actual_metrics[0].value.value.mantissa);

    try expectRejected(try database.skipSet(allocator, .{
        .metadata = metadata("invalid-skip"),
        .scope = scope,
        .workout_id = start.workout_id,
        .expected_revision = 4,
        .membership_id = .{ .bytes = "bench-membership" },
        .set_id = .{ .bytes = "set-1" },
        .skipped_at = .{ .bytes = "2026-07-26T12:03:00Z" },
    }), tracking.issue_codes.invalid_set_transition);
    const unchanged = try database.readWorkout(allocator, .{
        .scope = scope,
        .workout_id = start.workout_id,
    });
    try std.testing.expectEqual(@as(u64, 4), unchanged.found.revision);
    try std.testing.expectEqual(tracking.SetStatus.completed, unchanged.found.exercises[0].sets[0].status);
    try std.testing.expectEqual(@as(i64, 1025), unchanged.found.exercises[0].sets[0].target_metrics[0].value.value.mantissa);
    try std.testing.expectEqual(@as(i64, 85), unchanged.found.exercises[0].sets[0].actual_metrics[0].value.value.mantissa);

    const reopened = try database.reopenSet(allocator, .{
        .metadata = metadata("reopen-set-1"),
        .scope = scope,
        .workout_id = start.workout_id,
        .expected_revision = 4,
        .membership_id = .{ .bytes = "bench-membership" },
        .set_id = .{ .bytes = "set-1" },
    });
    try std.testing.expectEqual(tracking.SetStatus.open, reopened.accepted.workout.exercises[0].sets[0].status);
    try std.testing.expectEqual(@as(usize, 0), reopened.accepted.workout.exercises[0].sets[0].actual_metrics.len);
}

test "workout finish and cancel persist atomically and replay idempotently" {
    const database = try sqlite.openInMemory(.{});
    defer database.close();
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    _ = try database.startWorkout(allocator, start);
    const finish: tracking.CompleteWorkoutCommand = .{
        .metadata = metadata("finish-workout"),
        .scope = scope,
        .workout_id = start.workout_id,
        .expected_revision = 1,
        .completed_at = .{ .bytes = "2026-07-26T12:05:00Z" },
    };
    const applied = try database.completeWorkout(allocator, finish);
    try std.testing.expectEqual(tracking.WorkoutStatus.completed, applied.accepted.workout.status);
    try std.testing.expectEqual(@as(usize, 1), applied.accepted.issues.len);
    const replayed = try database.completeWorkout(allocator, finish);
    try std.testing.expectEqual(tracking.CommandDisposition.replayed, replayed.accepted.disposition);
    var second = start;
    second.metadata.command_id = .{ .bytes = "start-cancelled" };
    second.workout_id = .{ .bytes = "workout-cancelled" };
    _ = try database.startWorkout(allocator, second);
    const cancelled = try database.cancelWorkout(allocator, .{
        .metadata = metadata("cancel-workout"),
        .scope = scope,
        .workout_id = second.workout_id,
        .expected_revision = 1,
        .cancelled_at = .{ .bytes = "2026-07-26T12:06:00Z" },
    });
    try std.testing.expectEqual(tracking.WorkoutStatus.cancelled, cancelled.accepted.workout.status);
    const active = try database.listActiveWorkouts(allocator, .{ .scope = scope, .max_results = 10 });
    try std.testing.expect(active == .none);
}

test "completed history is bounded, indexed, and corrected with a receipt" {
    const database = try sqlite.openInMemory(.{});
    defer database.close();
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    try database.replaceCatalog(allocator, .{ .host_scope_key = scope.host_scope_key.bytes, .as_of = start.started_at.bytes }, &.{.{ .id = "bench" }});
    _ = try database.startWorkout(allocator, start);
    _ = try database.addExercise(allocator, .{ .metadata = metadata("history-add"), .scope = scope, .workout_id = start.workout_id, .expected_revision = 1, .membership_id = .{ .bytes = "history-membership" }, .exercise_id = .{ .bytes = "bench" }, .anchor = .end });
    _ = try database.addSet(allocator, .{ .metadata = metadata("history-set"), .scope = scope, .workout_id = start.workout_id, .expected_revision = 2, .membership_id = .{ .bytes = "history-membership" }, .set_id = .{ .bytes = "history-set" }, .kind = .{ .bytes = "working" }, .anchor = .end });
    const first_metric: tracking.Metric = .{ .code = .{ .bytes = "rpe" }, .value = .{ .value = .{ .mantissa = 8, .scale = 0 }, .unit = .rpe } };
    _ = try database.logSet(allocator, .{ .metadata = metadata("history-log"), .scope = scope, .workout_id = start.workout_id, .expected_revision = 3, .membership_id = .{ .bytes = "history-membership" }, .set_id = .{ .bytes = "history-set" }, .actual_metrics = &.{first_metric}, .completed_at = .{ .bytes = "2026-07-26T12:02:00Z" } });
    _ = try database.completeWorkout(allocator, .{ .metadata = metadata("history-finish"), .scope = scope, .workout_id = start.workout_id, .expected_revision = 4, .completed_at = .{ .bytes = "2026-07-26T12:03:00Z" } });
    const page = try database.listHistory(allocator, .{ .scope = scope, .from = .{ .bytes = "2026-07-26T12:00:00Z" }, .through = .{ .bytes = "2026-07-26T12:04:00Z" }, .exercise_id = .{ .bytes = "bench" }, .max_results = 1 });
    try std.testing.expectEqual(@as(usize, 1), page.workouts.len);
    const last = try database.lastPerformance(allocator, .{ .scope = scope, .exercise_id = .{ .bytes = "bench" } });
    try std.testing.expectEqualStrings("workout-1", last.found.id.bytes);
    const corrected_metric: tracking.Metric = .{ .code = .{ .bytes = "rpe" }, .value = .{ .value = .{ .mantissa = 9, .scale = 0 }, .unit = .rpe } };
    const correction: tracking.CorrectSetCommand = .{ .metadata = metadata("history-correct"), .scope = scope, .workout_id = start.workout_id, .expected_revision = 5, .membership_id = .{ .bytes = "history-membership" }, .set_id = .{ .bytes = "history-set" }, .actual_metrics = &.{corrected_metric}, .completed_at = .{ .bytes = "2026-07-26T12:04:00Z" } };
    const applied = try database.correctSet(allocator, correction);
    try std.testing.expectEqual(@as(u64, 6), applied.accepted.workout.revision);
    try std.testing.expectEqual(@as(i64, 9), applied.accepted.workout.exercises[0].sets[0].actual_metrics[0].value.value.mantissa);
    const replayed = try database.correctSet(allocator, correction);
    try std.testing.expectEqual(tracking.CommandDisposition.replayed, replayed.accepted.disposition);
}

test "managed catalog is revisioned searchable idempotent and snapshot compatible" {
    const database = try sqlite.openInMemory(.{});
    defer database.close();
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const catalog_scope: tracking.Id = .{ .bytes = "managed-catalog" };
    const create: tracking.CreateExerciseCommand = .{
        .metadata = metadata("create-bench"),
        .host_scope_key = catalog_scope,
        .exercise = .{ .id = "bench", .name = "Bench Press", .aliases = &.{"press"}, .equipmentIds = &.{"barbell"} },
    };
    const created = try database.createExercise(allocator, create);
    try std.testing.expectEqual(@as(u64, 1), created.accepted.exercise.revision);
    const replayed = try database.createExercise(allocator, create);
    try std.testing.expectEqual(tracking.CommandDisposition.replayed, replayed.accepted.disposition);
    var conflict = create;
    conflict.exercise.name = "Changed";
    try expectCatalogRejected(try database.createExercise(allocator, conflict), tracking.issue_codes.command_payload_conflict);
    const search = try database.searchExercises(allocator, .{ .host_scope_key = catalog_scope, .text = "pre", .max_results = 10 });
    try std.testing.expectEqual(@as(usize, 1), search.found.len);
    const listed = try database.listExercises(allocator, .{ .host_scope_key = catalog_scope, .max_results = 10 });
    try std.testing.expectEqual(@as(usize, 1), listed.found.len);
    var edited_exercise = create.exercise;
    edited_exercise.name = "Competition Bench Press";
    try expectCatalogRejected(try database.editExercise(allocator, .{
        .metadata = metadata("stale-edit"),
        .host_scope_key = catalog_scope,
        .exercise = edited_exercise,
        .expected_revision = 0,
    }), tracking.issue_codes.catalog_revision_conflict);
    const edited = try database.editExercise(allocator, .{
        .metadata = metadata("edit-bench"),
        .host_scope_key = catalog_scope,
        .exercise = edited_exercise,
        .expected_revision = 1,
    });
    try std.testing.expectEqual(@as(u64, 2), edited.accepted.exercise.revision);
    const archived = try database.archiveExercise(allocator, .{
        .metadata = metadata("archive-bench"),
        .host_scope_key = catalog_scope,
        .exercise_id = .{ .bytes = "bench" },
        .expected_revision = 2,
    });
    try std.testing.expectEqual(tracking.ExerciseAvailability.archived, archived.accepted.exercise.availability);
    const active_snapshot = try database.catalogSource().load(allocator, .{ .host_scope_key = catalog_scope.bytes, .as_of = "2026-07-26T12:10:00Z" });
    try std.testing.expectEqual(@as(usize, 0), active_snapshot.len);
    const hidden = try database.searchExercises(allocator, .{ .host_scope_key = catalog_scope, .text = "bench", .max_results = 10 });
    try std.testing.expectEqual(@as(usize, 0), hidden.found.len);
    const archived_hidden = try database.listExercises(allocator, .{ .host_scope_key = catalog_scope, .max_results = 10 });
    try std.testing.expectEqual(@as(usize, 0), archived_hidden.found.len);
    const including_archived = try database.searchExercises(allocator, .{ .host_scope_key = catalog_scope, .text = "bench", .max_results = 10, .include_archived = true });
    try std.testing.expectEqual(@as(usize, 1), including_archived.found.len);
    const restored = try database.restoreExercise(allocator, .{
        .metadata = metadata("restore-bench"),
        .host_scope_key = catalog_scope,
        .exercise_id = .{ .bytes = "bench" },
        .expected_revision = 3,
    });
    try std.testing.expectEqual(tracking.ExerciseAvailability.active, restored.accepted.exercise.availability);
}

fn metadata(command_id: []const u8) tracking.CommandMetadata {
    return .{
        .command_id = .{ .bytes = command_id },
        .occurred_at = .{ .bytes = "2026-07-26T12:01:00Z" },
    };
}

fn expectOrder(workout: tracking.Workout, expected: []const []const u8) !void {
    try std.testing.expectEqual(expected.len, workout.exercises.len);
    for (expected, workout.exercises) |id, membership| {
        try std.testing.expectEqualStrings(id, membership.id.bytes);
    }
}

fn expectAccepted(
    result: tracking.CommandResult,
    disposition: tracking.CommandDisposition,
    workout_id: []const u8,
) !void {
    switch (result) {
        .accepted => |accepted| {
            try std.testing.expectEqual(disposition, accepted.disposition);
            try std.testing.expectEqualStrings(workout_id, accepted.workout.id.bytes);
        },
        .rejected => return error.UnexpectedRejection,
    }
}

fn expectRejected(result: tracking.CommandResult, code: []const u8) !void {
    switch (result) {
        .accepted => return error.UnexpectedAcceptance,
        .rejected => |rejected| {
            try std.testing.expectEqual(@as(usize, 1), rejected.issues.len);
            try std.testing.expectEqualStrings(code, rejected.issues[0].code);
        },
    }
}

fn expectCatalogRejected(result: tracking.CatalogCommandResult, code: []const u8) !void {
    switch (result) {
        .accepted => return error.UnexpectedAcceptance,
        .rejected => |rejected| try std.testing.expectEqualStrings(code, rejected.issues[0].code),
    }
}

fn expectNotFound(result: tracking.ReadWorkoutResult) !void {
    switch (result) {
        .found => return error.UnexpectedWorkout,
        .not_found => |issue| try std.testing.expectEqualStrings(
            tracking.issue_codes.workout_not_found,
            issue.code,
        ),
    }
}

fn databasePath(
    temporary: std.testing.TmpDir,
    name: []const u8,
) ![:0]u8 {
    return std.fmt.allocPrintSentinel(
        std.testing.allocator,
        ".zig-cache/tmp/{s}/{s}",
        .{ temporary.sub_path, name },
        0,
    );
}

test "paused recommendation survives reopen, edits, replay and portable transfer" {
    var temporary = std.testing.tmpDir(.{});
    defer temporary.cleanup();
    const path = try databasePath(temporary, "lifecycle.sqlite");
    defer std.testing.allocator.free(path);
    const initial = loadMetric(185);
    const revised = loadMetric(100);
    const actual = loadMetric(90);
    const membership: tracking.Id = .{ .bytes = "membership" };
    const set: tracking.Id = .{ .bytes = "set" };
    const copy: tracking.Id = .{ .bytes = "copy" };
    const kind: tracking.Id = .{ .bytes = "working" };
    const planned: tracking.Id = .{ .bytes = "squat" };
    const replacement: tracking.Id = .{ .bytes = "split-squat" };
    const id = start.workout_id;
    const pause = session("pause", 1);
    {
        const writer = try sqlite.open(path, .{});
        defer writer.close();
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const allocator = arena.allocator();
        try writer.replaceCatalog(allocator, .{
            .host_scope_key = scope.host_scope_key.bytes,
            .as_of = start.started_at.bytes,
        }, &.{ .{ .id = planned.bytes }, .{ .id = replacement.bytes } });
        try writer.saveInstantiatedWorkout(allocator, .{
            .id = id,
            .scope = scope,
            .revision = 1,
            .status = .active,
            .started_at = start.started_at,
            .origin = .recommendation,
            .provenance = .{ .recommendation = .{
                .accepted_recommendation_id = .{ .bytes = "accepted" },
                .input_fingerprint = "input",
                .result_fingerprint = "result",
                .methodology_id = .{ .bytes = "caudex.double-progression" },
                .methodology_version = "1.0.0",
                .methodology_config_version = 1,
            } },
            .prescription = &.{.{
                .membership_id = membership,
                .exercise_id = planned,
                .sets = &.{.{ .set_id = set, .kind = kind, .target_metrics = &.{initial} }},
            }},
            .exercises = &.{.{
                .id = membership,
                .exercise_id = planned,
                .sets = &.{.{ .id = set, .kind = kind, .target_metrics = &.{initial} }},
            }},
        });
        try expectAccepted(try writer.pauseWorkout(allocator, pause), .applied, id.bytes);
    }
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const db = try sqlite.open(path, .{});
    defer db.close();
    try expectAccepted(try db.pauseWorkout(allocator, pause), .replayed, id.bytes);
    const selected = try db.listActiveWorkouts(allocator, .{ .scope = scope, .max_results = 1 });
    try std.testing.expectEqual(.paused, selected.one.status);
    try std.testing.expectEqual(null, selected.one.timing);
    try expectAccepted(try db.resumeWorkout(allocator, session("resume", 2)), .applied, id.bytes);
    try expectAccepted(try db.swapExercise(allocator, .{
        .metadata = metadata("swap"),
        .scope = scope,
        .workout_id = id,
        .expected_revision = 3,
        .membership_id = membership,
        .exercise_id = replacement,
    }), .applied, id.bytes);
    const duplicate: tracking.DuplicateSetCommand = .{
        .metadata = metadata("duplicate"),
        .scope = scope,
        .workout_id = id,
        .expected_revision = 4,
        .membership_id = membership,
        .set_id = set,
        .new_set_id = copy,
        .anchor = .end,
    };
    try expectAccepted(try db.duplicateSet(allocator, duplicate), .applied, id.bytes);
    try expectAccepted(try db.reorderSet(allocator, .{
        .metadata = metadata("reorder"),
        .scope = scope,
        .workout_id = id,
        .expected_revision = 5,
        .membership_id = membership,
        .set_id = copy,
        .anchor = .beginning,
    }), .applied, id.bytes);
    var revision: tracking.ReviseSetCommand = .{
        .metadata = metadata("revise"),
        .scope = scope,
        .workout_id = id,
        .expected_revision = 6,
        .membership_id = membership,
        .set_id = set,
        .kind = .{ .bytes = "drop_set" },
        .target_metrics = &.{revised},
        .group = .{ .kind = .circuit, .id = .{ .bytes = "circuit-1" } },
    };
    try expectAccepted(try db.reviseSet(allocator, revision), .applied, id.bytes);
    const log: tracking.CompleteSetCommand = .{
        .metadata = metadata("log"),
        .scope = scope,
        .workout_id = id,
        .expected_revision = 7,
        .membership_id = membership,
        .set_id = set,
        .status = .partial,
        .actual_metrics = &.{actual},
        .completed_at = metadata("log").occurred_at,
        .effort = .{ .side = .left, .segments = &.{
            .{ .actual_metrics = &.{actual} },
            .{ .actual_metrics = &.{loadMetric(70)} },
        } },
    };
    try expectAccepted(try db.logSet(allocator, log), .applied, id.bytes);
    // A legacy single-command receipt cannot recover the original CLI selectors.
    try expectRejected((try db.replayQuickLog(allocator, .{
        .scope = scope,
        .command_id = log.metadata.command_id,
        .set_id = set.bytes,
        .actual_metrics = log.actual_metrics,
    })).?, tracking.issue_codes.command_payload_conflict);
    revision.metadata = metadata("stale");
    try expectRejected(try db.reviseSet(allocator, revision), tracking.issue_codes.revision_conflict);
    try expectAccepted(try db.annotate(allocator, .{
        .metadata = metadata("workout-note"),
        .scope = scope,
        .workout_id = id,
        .expected_revision = 8,
        .annotations = .{ .notes = "Workout note" },
    }), .applied, id.bytes);
    try expectAccepted(try db.annotate(allocator, .{
        .metadata = metadata("exercise-note"),
        .scope = scope,
        .workout_id = id,
        .expected_revision = 9,
        .membership_id = membership,
        .annotations = .{ .extensions = &.{.{ .namespace = "example.host", .value = "opaque" }} },
    }), .applied, id.bytes);
    try expectAccepted(try db.pauseWorkout(allocator, session("pause-again", 10)), .applied, id.bytes);
    try expectAccepted(try db.duplicateSet(allocator, duplicate), .replayed, id.bytes);
    try expectAccepted(try db.logSet(allocator, log), .replayed, id.bytes);
    const document = try db.portableStore().exportData(allocator, .{
        .host_scope_key = scope.host_scope_key.bytes,
        .exported_at = "2026-07-26T12:02:00Z",
    });
    try std.testing.expectEqual(1, document.activeWorkouts.len);
    const target = try sqlite.openInMemory(.{});
    defer target.close();
    const imported = try target.portableStore().importData(allocator, .{
        .schemaVersion = 1,
        .document = document,
        .mode = .merge,
        .conflictPolicy = .reject,
        .dryRun = false,
    });
    try std.testing.expect(imported.valid);
    const loaded = (try target.readWorkout(allocator, .{ .scope = scope, .workout_id = id })).found;
    try std.testing.expectEqual(11, loaded.revision);
    try std.testing.expectEqual(.paused, loaded.status);
    try std.testing.expectEqual(null, loaded.timing);
    try std.testing.expectEqualStrings("Workout note", loaded.annotations.?.notes.?);
    try std.testing.expectEqualStrings("result", loaded.provenance.?.recommendation.result_fingerprint);
    try std.testing.expect(loaded.prescription[0].exercise_id.eql(planned));
    try std.testing.expectEqualDeep(initial, loaded.prescription[0].sets[0].target_metrics[0]);
    const exercise = loaded.exercises[0];
    try std.testing.expectEqualStrings("opaque", exercise.annotations.?.extensions[0].value);
    try std.testing.expect(exercise.substituted_from.?.eql(planned));
    try std.testing.expect(exercise.exercise_id.eql(replacement));
    try std.testing.expectEqual(2, exercise.sets.len);
    try std.testing.expect(exercise.sets[0].id.eql(copy));
    try std.testing.expect(exercise.sets[0].duplicated_from.?.eql(set));
    try std.testing.expectEqual(.open, exercise.sets[0].status);
    const logged = exercise.sets[1];
    try std.testing.expectEqualDeep(revised, logged.target_metrics[0]);
    try std.testing.expectEqualDeep(actual, logged.actual_metrics[0]);
    try std.testing.expectEqual(.partial, logged.status);
    try std.testing.expectEqual(.left, logged.effort.?.side.?);
    try std.testing.expectEqual(.circuit, logged.group.?.kind);
    try std.testing.expectEqualDeep(loadMetric(70), logged.effort.?.segments[1].actual_metrics[0]);
    // Complete the source and abandon its independent, imported copy.
    try expectAccepted(try db.resumeWorkout(allocator, session("resume-again", 11)), .applied, id.bytes);
    try expectAccepted(try db.completeWorkout(allocator, .{
        .metadata = metadata("finish"),
        .scope = scope,
        .workout_id = id,
        .expected_revision = 12,
        .completed_at = .{ .bytes = "2026-07-26T12:03:00Z" },
    }), .applied, id.bytes);
    const history = try db.listHistory(allocator, .{ .scope = scope, .exercise_id = replacement, .max_results = 1 });
    try std.testing.expectEqual(1, history.workouts.len);
    try std.testing.expectEqualDeep(logged, history.workouts[0].exercises[0].sets[1]);
    try std.testing.expect((try db.lastPerformance(allocator, .{ .scope = scope, .exercise_id = planned })) == .not_found);
    const corrected = try db.correctSet(allocator, .{
        .metadata = metadata("correct"),
        .scope = scope,
        .workout_id = id,
        .expected_revision = 13,
        .membership_id = membership,
        .set_id = set,
        .actual_metrics = &.{loadMetric(85)},
        .completed_at = .{ .bytes = "2026-07-26T12:04:00Z" },
    });
    const corrected_set = corrected.accepted.workout.exercises[0].sets[1];
    try std.testing.expect(corrected_set.effort == null);
    try std.testing.expectEqualDeep(logged.group, corrected_set.group);
    try std.testing.expectEqualDeep(revised, corrected_set.target_metrics[0]);
    const abandon = session("abandon", 11);
    try expectAccepted(try target.abandonWorkout(allocator, abandon), .applied, id.bytes);
    const replay = try target.abandonWorkout(allocator, abandon);
    try expectAccepted(replay, .replayed, id.bytes);
    try std.testing.expectEqual(.abandoned, replay.accepted.workout.status);
    try std.testing.expectEqualDeep(logged, replay.accepted.workout.exercises[0].sets[1]);
    try std.testing.expect((try target.listActiveWorkouts(allocator, .{ .scope = scope, .max_results = 1 })) == .none);
    try std.testing.expectEqual(0, (try target.listHistory(allocator, .{ .scope = scope, .max_results = 1 })).workouts.len);
}

fn loadMetric(amount: i64) tracking.Metric {
    return .{ .code = .{ .bytes = "load" }, .value = .{ .value = .{ .mantissa = amount, .scale = 0 }, .unit = .lb } };
}

fn session(command: []const u8, revision: u64) tracking.SessionCommand {
    return .{ .metadata = metadata(command), .scope = scope, .workout_id = start.workout_id, .expected_revision = revision };
}

test "start replay leaves paused state intact and command IDs cannot cross receipt families" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const db = try sqlite.openInMemory(.{});
    defer db.close();
    try expectAccepted(try db.startWorkout(allocator, start), .applied, start.workout_id.bytes);
    try expectRejected(try db.pauseWorkout(allocator, session(start.metadata.command_id.bytes, 1)), tracking.issue_codes.command_payload_conflict);
    try expectAccepted(try db.pauseWorkout(allocator, session("pause", 1)), .applied, start.workout_id.bytes);
    try expectAccepted(try db.startWorkout(allocator, start), .replayed, start.workout_id.bytes);
    const current = (try db.readWorkout(allocator, .{ .scope = scope, .workout_id = start.workout_id })).found;
    try std.testing.expectEqual(.paused, current.status);
    try std.testing.expectEqual(2, current.revision);
}

test "quick log rolls back stale, rejected and interrupted attempts before a clean retry" {
    const c = @cImport({
        @cInclude("sqlite3.h");
    });
    var temporary = std.testing.tmpDir(.{});
    defer temporary.cleanup();
    const path = try databasePath(temporary, "quick-log.sqlite");
    defer std.testing.allocator.free(path);
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const client = try sqlite.open(path, .{});
    defer client.close();
    const writer = try sqlite.open(path, .{});
    defer writer.close();
    try writer.replaceCatalog(allocator, .{
        .host_scope_key = scope.host_scope_key.bytes,
        .as_of = start.started_at.bytes,
    }, &.{.{ .id = "bench" }});
    _ = try writer.startWorkout(allocator, start);
    const query: tracking.ReadWorkoutQuery = .{ .scope = scope, .workout_id = start.workout_id };
    const intent: sqlite.QuickLogIntent = .{
        .scope = scope,
        .command_id = .{ .bytes = "quick-log" },
        .actual_metrics = &.{loadMetric(75)},
    };
    var resolved: sqlite.QuickLogResolution = .{
        .workout_id = start.workout_id,
        .membership_id = .{ .bytes = "bench-membership" },
        .set_id = .{ .bytes = "generated-set" },
        .add_command_id = .{ .bytes = "quick-add" },
        .occurred_at = metadata("quick-log").occurred_at,
        .expected_revision = (try client.readWorkout(allocator, query)).found.revision,
    };
    const before = (try writer.addExercise(allocator, .{
        .metadata = metadata("add-bench"),
        .scope = scope,
        .workout_id = start.workout_id,
        .expected_revision = 1,
        .membership_id = resolved.membership_id,
        .exercise_id = .{ .bytes = "bench" },
        .anchor = .end,
    })).accepted.workout;
    try expectRejected(try client.quickLog(allocator, intent, resolved), tracking.issue_codes.revision_conflict);
    try std.testing.expectEqualDeep(before, (try writer.readWorkout(allocator, query)).found);

    resolved.expected_revision = before.revision;
    var invalid = intent;
    var weight = loadMetric(75);
    weight.value.unit = .rpe;
    invalid.actual_metrics = &.{weight};
    try expectRejected(try client.quickLog(allocator, invalid, resolved), tracking.issue_codes.invalid_metric);
    try std.testing.expectEqualDeep(before, (try writer.readWorkout(allocator, query)).found);

    // Abort the last statement only once the internal receipt is visible in this transaction.
    var raw: ?*c.sqlite3 = null;
    try std.testing.expectEqual(c.SQLITE_OK, c.sqlite3_open(path.ptr, &raw));
    defer _ = c.sqlite3_close(raw);
    const inject =
        \\CREATE TRIGGER interrupt_log BEFORE INSERT ON tracking_set_command_receipts
        \\WHEN NEW.command_id = 'quick-log' AND EXISTS
        \\  (SELECT 1 FROM tracking_set_command_receipts WHERE command_id = 'quick-add')
        \\BEGIN SELECT RAISE(ABORT, 'interrupted quick log'); END
    ;
    try std.testing.expectEqual(c.SQLITE_OK, c.sqlite3_exec(raw, inject, null, null, null));
    try std.testing.expectError(error.OperationFailed, client.quickLog(allocator, intent, resolved));
    try std.testing.expectEqualDeep(before, (try writer.readWorkout(allocator, query)).found);
    try std.testing.expectEqual(c.SQLITE_OK, c.sqlite3_exec(raw, "DROP TRIGGER interrupt_log", null, null, null));

    if (@import("builtin").os.tag == .macos or @import("builtin").os.tag == .linux) {
        try crashAfterAddReceipt(path, intent, resolved);
        try std.testing.expectEqualDeep(before, (try writer.readWorkout(allocator, query)).found);
    }

    // Retry both IDs to prove neither receipt survived the interruption.
    const logged = (try client.quickLog(allocator, intent, resolved)).accepted;
    try std.testing.expectEqual(.applied, logged.disposition);
    try std.testing.expectEqual(4, logged.workout.revision);
    try std.testing.expectEqual(1, logged.workout.exercises[0].sets.len);
    try std.testing.expectEqualDeep(intent.actual_metrics, logged.workout.exercises[0].sets[0].actual_metrics);
    const reopened = (try writer.reopenSet(allocator, .{
        .metadata = metadata("reopen"),
        .scope = scope,
        .workout_id = start.workout_id,
        .expected_revision = 4,
        .membership_id = resolved.membership_id,
        .set_id = resolved.set_id,
    })).accepted.workout;
    resolved.expected_revision = reopened.revision;
    var existing = intent;
    existing.command_id = .{ .bytes = "existing-log" };
    existing.set_id = resolved.set_id.bytes;
    existing.actual_metrics = &.{loadMetric(80)};
    resolved.add_command_id = .{ .bytes = "unused-add" };
    const updated = (try client.quickLog(allocator, existing, resolved)).accepted.workout;
    try std.testing.expectEqual(6, updated.revision);
    try std.testing.expectEqual(1, updated.exercises[0].sets.len);
    try std.testing.expectEqualDeep(existing.actual_metrics, updated.exercises[0].sets[0].actual_metrics);
    // A concurrent retry can have generated different defaults before taking the writer lock.
    resolved.set_id = .{ .bytes = "other-generated-set" };
    resolved.occurred_at = .{ .bytes = "2026-07-26T12:09:00Z" };
    const replay = (try client.quickLog(allocator, intent, resolved)).accepted;
    try std.testing.expectEqual(.replayed, replay.disposition);
    try std.testing.expectEqualDeep(logged.workout, replay.workout);
    try std.testing.expectEqualDeep(updated, (try writer.readWorkout(allocator, query)).found);
}

// Install the hook only in a child, on a newly opened connection. Exit without
// unwinding Zig or SQLite so the next reader must recover any journal itself.
fn crashAfterAddReceipt(
    path: [:0]const u8,
    intent: sqlite.QuickLogIntent,
    resolved: sqlite.QuickLogResolution,
) !void {
    const c = @cImport({
        @cInclude("sqlite3.h");
    });
    const hook = struct {
        fn install(db: ?*c.sqlite3, _: ?*anyopaque, _: ?*anyopaque) callconv(.c) c_int {
            _ = c.sqlite3_update_hook(db, onWrite, null);
            return c.SQLITE_OK;
        }

        fn onWrite(
            _: ?*anyopaque,
            operation: c_int,
            _: [*c]const u8,
            table: [*c]const u8,
            _: c.sqlite3_int64,
        ) callconv(.c) void {
            if (operation == c.SQLITE_INSERT and
                std.mem.eql(u8, std.mem.span(table), "tracking_set_command_receipts"))
                std.c._exit(71);
        }
    };
    const pid = std.c.fork();
    if (pid < 0) return error.ForkFailed;
    if (pid == 0) {
        if (c.sqlite3_auto_extension(@ptrCast(&hook.install)) != c.SQLITE_OK) std.c._exit(72);
        const child = sqlite.open(path, .{}) catch std.c._exit(73);
        _ = child.quickLog(std.heap.page_allocator, intent, resolved) catch std.c._exit(74);
        std.c._exit(75);
    }
    var status: c_int = 0;
    try std.testing.expectEqual(pid, std.c.waitpid(pid, &status, 0));
    try std.testing.expect(std.c.W.IFEXITED(@bitCast(status)));
    try std.testing.expectEqual(71, std.c.W.EXITSTATUS(@bitCast(status)));
}
