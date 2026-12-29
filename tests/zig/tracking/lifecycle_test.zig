const std = @import("std");
const tracking = @import("caudex_tracking");

const scope: tracking.Scope = .{
    .host_scope_key = .{ .bytes = "local-profile" },
    .athlete_id = .{ .bytes = "athlete-1" },
};
const command: tracking.StartWorkoutCommand = .{
    .metadata = .{
        .command_id = .{ .bytes = "command-start-1" },
        .occurred_at = .{ .bytes = "2026-07-26T12:00:00Z" },
    },
    .scope = scope,
    .workout_id = .{ .bytes = "workout-1" },
    .started_at = .{ .bytes = "2026-07-26T12:00:00Z" },
};

test "valid start is deterministic and proposes revision one" {
    var issues: [1]tracking.Issue = undefined;
    const first = try tracking.startWorkout(.{}, command, &issues);
    const second = try tracking.startWorkout(.{}, command, &issues);

    try expectAcceptedWorkout(first, "workout-1", .applied);
    try expectAcceptedWorkout(second, "workout-1", .applied);
    try std.testing.expectEqual(
        first.accepted.workout.revision,
        second.accepted.workout.revision,
    );
    try std.testing.expectEqual(tracking.WorkoutStatus.active, first.accepted.workout.status);
    try std.testing.expectEqual(@as(usize, 0), first.accepted.workout.exercises.len);
}

test "identical receipt replays original result and payload reuse conflicts" {
    var issues: [1]tracking.Issue = undefined;
    const applied = (try tracking.startWorkout(.{}, command, &issues)).accepted;
    const receipt = tracking.StartReceipt{
        .command = command,
        .accepted = applied,
    };
    const snapshot: tracking.LifecycleSnapshot = .{
        .workouts = &.{applied.workout},
        .start_receipts = &.{receipt},
    };

    const replay = try tracking.startWorkout(snapshot, command, &issues);
    try expectAcceptedWorkout(replay, "workout-1", .replayed);
    try std.testing.expectEqual(applied.workout.revision, replay.accepted.workout.revision);

    var changed = command;
    changed.workout_id = .{ .bytes = "workout-2" };
    const conflict = try tracking.startWorkout(snapshot, changed, &issues);
    try expectRejectedCode(conflict, tracking.issue_codes.command_payload_conflict);
}

test "duplicate workout ID rejects without blocking another active ID" {
    var issues: [1]tracking.Issue = undefined;
    const existing = (try tracking.startWorkout(.{}, command, &issues)).accepted.workout;
    const snapshot: tracking.LifecycleSnapshot = .{ .workouts = &.{existing} };

    var duplicate = command;
    duplicate.metadata.command_id = .{ .bytes = "command-start-2" };
    const rejected = try tracking.startWorkout(snapshot, duplicate, &issues);
    try expectRejectedCode(rejected, tracking.issue_codes.workout_id_conflict);

    var second = duplicate;
    second.workout_id = .{ .bytes = "workout-2" };
    const accepted = try tracking.startWorkout(snapshot, second, &issues);
    try expectAcceptedWorkout(accepted, "workout-2", .applied);
}

test "invalid identifiers and timestamps are structured rejections" {
    var issues: [1]tracking.Issue = undefined;
    var invalid_id = command;
    invalid_id.workout_id = .{ .bytes = "" };
    try expectRejectedCode(
        try tracking.startWorkout(.{}, invalid_id, &issues),
        tracking.issue_codes.invalid_identifier,
    );

    var invalid_time = command;
    invalid_time.started_at = .{ .bytes = "not-a-time" };
    try expectRejectedCode(
        try tracking.startWorkout(.{}, invalid_time, &issues),
        tracking.issue_codes.invalid_timestamp,
    );
    try std.testing.expectError(
        error.IssueBufferTooSmall,
        tracking.startWorkout(.{}, invalid_time, &.{}),
    );
}

test "short completion and cancellation are distinct terminal states" {
    var issues: [1]tracking.Issue = undefined;
    const workout = (try tracking.startWorkout(.{}, command, &issues)).accepted.workout;
    const completed = try tracking.endWorkout(.{ .workouts = &.{workout} }, .{ .complete = .{
        .metadata = .{ .command_id = .{ .bytes = "finish" }, .occurred_at = .{ .bytes = "2026-07-26T12:05:00Z" } },
        .scope = scope,
        .workout_id = workout.id,
        .expected_revision = 1,
        .completed_at = .{ .bytes = "2026-07-26T12:05:00Z" },
    } }, &issues);
    try std.testing.expectEqual(tracking.WorkoutStatus.completed, completed.accepted.workout.status);
    try std.testing.expectEqualStrings(tracking.issue_codes.short_workout_completed, completed.accepted.issues[0].code);
    const cancelled = try tracking.endWorkout(.{ .workouts = &.{workout} }, .{ .cancel = .{
        .metadata = .{ .command_id = .{ .bytes = "cancel" }, .occurred_at = .{ .bytes = "2026-07-26T12:06:00Z" } },
        .scope = scope,
        .workout_id = workout.id,
        .expected_revision = 1,
        .cancelled_at = .{ .bytes = "2026-07-26T12:06:00Z" },
    } }, &issues);
    try std.testing.expectEqual(tracking.WorkoutStatus.cancelled, cancelled.accepted.workout.status);
    try std.testing.expectEqual(@as(usize, 0), cancelled.accepted.issues.len);
    const rejected = try tracking.endWorkout(.{ .workouts = &.{completed.accepted.workout} }, .{ .cancel = .{
        .metadata = .{ .command_id = .{ .bytes = "late-cancel" }, .occurred_at = .{ .bytes = "2026-07-26T12:07:00Z" } },
        .scope = scope,
        .workout_id = workout.id,
        .expected_revision = 2,
        .cancelled_at = .{ .bytes = "2026-07-26T12:07:00Z" },
    } }, &issues);
    try expectRejectedCode(rejected, tracking.issue_codes.workout_not_active);
}

test "catalog management validates revisions and reversible availability" {
    const catalog_scope: tracking.Id = .{ .bytes = "catalog-scope" };
    const exercise = tracking.canonical.Exercise{ .id = "bench", .name = "Bench Press", .aliases = &.{"press"} };
    var issues: [1]tracking.Issue = undefined;
    const created = try tracking.applyCatalogCommand(.{}, .{ .create = .{
        .metadata = .{ .command_id = .{ .bytes = "create-bench" }, .occurred_at = command.started_at },
        .host_scope_key = catalog_scope,
        .exercise = exercise,
    } }, &issues);
    try std.testing.expectEqual(@as(u64, 1), created.accepted.exercise.revision);
    var duplicate = exercise;
    duplicate.aliases = &.{ "press", "press" };
    try expectCatalogRejected(try tracking.applyCatalogCommand(.{}, .{ .create = .{
        .metadata = .{ .command_id = .{ .bytes = "invalid" }, .occurred_at = command.started_at },
        .host_scope_key = catalog_scope,
        .exercise = duplicate,
    } }, &issues), tracking.issue_codes.catalog_invalid_exercise);
    var mixed = exercise;
    mixed.knowledge = .{ .equipmentConfigurations = &.{ &.{ "bar", "bench" }, &.{ "bench", "bar" } } };
    try expectCatalogRejected(try tracking.applyCatalogCommand(.{}, .{ .create = .{
        .metadata = .{ .command_id = .{ .bytes = "duplicate-setup" }, .occurred_at = command.started_at },
        .host_scope_key = catalog_scope,
        .exercise = mixed,
    } }, &issues), tracking.issue_codes.catalog_invalid_exercise);
    const archived = try tracking.applyCatalogCommand(.{ .exercises = &.{created.accepted.exercise} }, .{ .archive = .{
        .metadata = .{ .command_id = .{ .bytes = "archive" }, .occurred_at = command.started_at },
        .host_scope_key = catalog_scope,
        .exercise_id = .{ .bytes = "bench" },
        .expected_revision = 1,
    } }, &issues);
    try std.testing.expectEqual(tracking.ExerciseAvailability.archived, archived.accepted.exercise.availability);
    try expectCatalogRejected(try tracking.applyCatalogCommand(.{ .exercises = &.{archived.accepted.exercise} }, .{ .restore = .{
        .metadata = .{ .command_id = .{ .bytes = "stale" }, .occurred_at = command.started_at },
        .host_scope_key = catalog_scope,
        .exercise_id = .{ .bytes = "bench" },
        .expected_revision = 1,
    } }, &issues), tracking.issue_codes.catalog_revision_conflict);
    const restored = try tracking.applyCatalogCommand(.{ .exercises = &.{archived.accepted.exercise} }, .{ .restore = .{
        .metadata = .{ .command_id = .{ .bytes = "restore" }, .occurred_at = command.started_at },
        .host_scope_key = catalog_scope,
        .exercise_id = .{ .bytes = "bench" },
        .expected_revision = 2,
    } }, &issues);
    try std.testing.expectEqual(tracking.ExerciseAvailability.active, restored.accepted.exercise.availability);
}

test "read finds exact scope and reports structured not found" {
    var issues: [1]tracking.Issue = undefined;
    const workout = (try tracking.startWorkout(.{}, command, &issues)).accepted.workout;
    const snapshot: tracking.LifecycleSnapshot = .{ .workouts = &.{workout} };
    const found = tracking.readWorkout(snapshot, .{
        .scope = scope,
        .workout_id = workout.id,
    });
    try std.testing.expect(found.found.id.eql(workout.id));

    const missing = tracking.readWorkout(snapshot, .{
        .scope = scope,
        .workout_id = .{ .bytes = "missing" },
    });
    try std.testing.expectEqualStrings(
        tracking.issue_codes.workout_not_found,
        missing.not_found.code,
    );
}

test "two active workouts are allowed and produce ambiguity" {
    var issues: [1]tracking.Issue = undefined;
    const first = (try tracking.startWorkout(.{}, command, &issues)).accepted.workout;
    var second_command = command;
    second_command.metadata.command_id = .{ .bytes = "command-start-2" };
    second_command.workout_id = .{ .bytes = "workout-2" };
    const second = (try tracking.startWorkout(
        .{ .workouts = &.{first} },
        second_command,
        &issues,
    )).accepted.workout;

    var output: [2]tracking.Workout = undefined;
    const selected = try tracking.selectActiveWorkouts(
        .{ .workouts = &.{ first, second } },
        .{ .scope = scope, .max_results = 2 },
        &output,
    );
    try std.testing.expectEqual(@as(usize, 2), selected.ambiguous.len);
    try std.testing.expect(selected.ambiguous[0].id.eql(first.id));
    try std.testing.expect(selected.ambiguous[1].id.eql(second.id));
}

test "exercise ordering uses semantic anchors deterministically" {
    const bench: tracking.ExerciseCatalogEntry = .{
        .exercise_id = .{ .bytes = "bench" },
        .availability = .active,
    };
    const row: tracking.ExerciseCatalogEntry = .{
        .exercise_id = .{ .bytes = "row" },
        .availability = .active,
    };
    const curl: tracking.ExerciseCatalogEntry = .{
        .exercise_id = .{ .bytes = "curl" },
        .availability = .active,
    };
    var issues: [1]tracking.Issue = undefined;
    var storage_a: [3]tracking.ExerciseMembership = undefined;
    var storage_b: [3]tracking.ExerciseMembership = undefined;
    const workout = (try tracking.startWorkout(.{}, command, &issues)).accepted.workout;

    const first = (try tracking.addExercise(.{
        .workouts = &.{workout},
        .exercise_catalog = &.{ bench, row, curl },
    }, addCommand("add-bench", 1, "bench-membership", "bench", .end), &storage_a, &issues)).accepted.workout;
    try expectOrder(first, &.{"bench-membership"});

    const second = (try tracking.addExercise(.{
        .workouts = &.{first},
        .exercise_catalog = &.{ bench, row, curl },
    }, addCommand("add-row", 2, "row-membership", "row", .beginning), &storage_b, &issues)).accepted.workout;
    try expectOrder(second, &.{ "row-membership", "bench-membership" });

    const third = (try tracking.addExercise(.{
        .workouts = &.{second},
        .exercise_catalog = &.{ bench, row, curl },
    }, addCommand(
        "add-curl",
        3,
        "curl-membership",
        "curl",
        .{ .after = .{ .bytes = "row-membership" } },
    ), &storage_a, &issues)).accepted.workout;
    try expectOrder(third, &.{
        "row-membership",
        "curl-membership",
        "bench-membership",
    });

    const reordered = (try tracking.reorderExercise(
        .{ .workouts = &.{third} },
        .{
            .metadata = metadata("reorder-bench"),
            .scope = scope,
            .workout_id = command.workout_id,
            .expected_revision = 4,
            .membership_id = .{ .bytes = "bench-membership" },
            .anchor = .beginning,
        },
        &storage_b,
        &issues,
    )).accepted.workout;
    try expectOrder(reordered, &.{
        "bench-membership",
        "row-membership",
        "curl-membership",
    });

    const removed = (try tracking.removeExercise(
        .{ .workouts = &.{reordered} },
        .{
            .metadata = metadata("remove-row"),
            .scope = scope,
            .workout_id = command.workout_id,
            .expected_revision = 5,
            .membership_id = .{ .bytes = "row-membership" },
        },
        &storage_a,
        &issues,
    )).accepted.workout;
    try expectOrder(removed, &.{ "bench-membership", "curl-membership" });
    try std.testing.expectEqual(@as(u64, 6), removed.revision);
}

test "missing archived and invalid anchor exercises are structured issues" {
    const archived: tracking.ExerciseCatalogEntry = .{
        .exercise_id = .{ .bytes = "archived-exercise" },
        .availability = .archived,
    };
    var issues: [1]tracking.Issue = undefined;
    var storage: [2]tracking.ExerciseMembership = undefined;
    const workout = (try tracking.startWorkout(.{}, command, &issues)).accepted.workout;

    try expectRejectedCode(try tracking.addExercise(
        .{ .workouts = &.{workout} },
        addCommand("missing", 1, "membership-1", "missing", .end),
        &storage,
        &issues,
    ), tracking.issue_codes.exercise_not_found);
    try expectRejectedCode(try tracking.addExercise(
        .{
            .workouts = &.{workout},
            .exercise_catalog = &.{archived},
        },
        addCommand(
            "archived",
            1,
            "membership-1",
            "archived-exercise",
            .end,
        ),
        &storage,
        &issues,
    ), tracking.issue_codes.exercise_archived);

    const active = tracking.ExerciseCatalogEntry{
        .exercise_id = .{ .bytes = "active-exercise" },
        .availability = .active,
    };
    try expectRejectedCode(try tracking.addExercise(
        .{
            .workouts = &.{workout},
            .exercise_catalog = &.{active},
        },
        addCommand(
            "bad-anchor",
            1,
            "membership-1",
            "active-exercise",
            .{ .before = .{ .bytes = "missing-membership" } },
        ),
        &storage,
        &issues,
    ), tracking.issue_codes.invalid_exercise_anchor);
}

test "set lifecycle preserves exact targets and actuals" {
    const repetitions: tracking.Metric = .{
        .code = .{ .bytes = "repetitions" },
        .value = .{ .value = .{ .mantissa = 8, .scale = 0 }, .unit = .count },
    };
    const load: tracking.Metric = .{
        .code = .{ .bytes = "load" },
        .value = .{ .value = .{ .mantissa = 1025, .scale = 1 }, .unit = .kg },
    };
    const rir: tracking.Metric = .{
        .code = .{ .bytes = "rir" },
        .value = .{ .value = .{ .mantissa = 25, .scale = 1 }, .unit = .rir },
    };
    const rpe: tracking.Metric = .{
        .code = .{ .bytes = "rpe" },
        .value = .{ .value = .{ .mantissa = 85, .scale = 1 }, .unit = .rpe },
    };
    const duration: tracking.Metric = .{
        .code = .{ .bytes = "duration" },
        .value = .{ .value = .{ .mantissa = 455, .scale = 1 }, .unit = .s },
    };
    const membership: tracking.ExerciseMembership = .{
        .id = .{ .bytes = "bench-membership" },
        .exercise_id = .{ .bytes = "bench" },
    };
    const workout: tracking.Workout = .{
        .id = command.workout_id,
        .scope = scope,
        .revision = 1,
        .status = .active,
        .started_at = command.started_at,
        .exercises = &.{membership},
    };
    var issues: [1]tracking.Issue = undefined;
    var exercise_a: [1]tracking.ExerciseMembership = undefined;
    var exercise_b: [1]tracking.ExerciseMembership = undefined;
    var sets_a: [2]tracking.TrackedSet = undefined;
    var sets_b: [2]tracking.TrackedSet = undefined;

    const added = (try tracking.addSet(.{ .workouts = &.{workout} }, .{
        .metadata = metadata("add-set"),
        .scope = scope,
        .workout_id = workout.id,
        .expected_revision = 1,
        .membership_id = membership.id,
        .set_id = .{ .bytes = "set-1" },
        .kind = .{ .bytes = "working" },
        .target_metrics = &.{ repetitions, load, rir, duration },
        .anchor = .end,
    }, &exercise_a, &sets_a, &issues)).accepted.workout;
    try std.testing.expectEqual(tracking.SetStatus.open, added.exercises[0].sets[0].status);
    try std.testing.expectEqual(@as(i64, 1025), added.exercises[0].sets[0].target_metrics[1].value.value.mantissa);

    const completed = (try tracking.completeSet(.{ .workouts = &.{added} }, .{
        .metadata = metadata("complete-set"),
        .scope = scope,
        .workout_id = workout.id,
        .expected_revision = 2,
        .membership_id = membership.id,
        .set_id = .{ .bytes = "set-1" },
        .actual_metrics = &.{ repetitions, load, rpe, duration },
        .status = .completed,
        .completed_at = .{ .bytes = "2026-07-26T12:02:00Z" },
    }, &exercise_b, &sets_b, &issues)).accepted.workout;
    try std.testing.expectEqual(tracking.SetStatus.completed, completed.exercises[0].sets[0].status);
    try std.testing.expectEqual(@as(u8, 1), completed.exercises[0].sets[0].actual_metrics[1].value.value.scale);

    const reopened = (try tracking.reopenSet(.{ .workouts = &.{completed} }, .{
        .metadata = metadata("reopen-set"),
        .scope = scope,
        .workout_id = workout.id,
        .expected_revision = 3,
        .membership_id = membership.id,
        .set_id = .{ .bytes = "set-1" },
    }, &exercise_a, &sets_a, &issues)).accepted.workout;
    try std.testing.expectEqual(tracking.SetStatus.open, reopened.exercises[0].sets[0].status);
    try std.testing.expectEqual(@as(usize, 0), reopened.exercises[0].sets[0].actual_metrics.len);

    const skipped = (try tracking.skipSet(.{ .workouts = &.{reopened} }, .{
        .metadata = metadata("skip-set"),
        .scope = scope,
        .workout_id = workout.id,
        .expected_revision = 4,
        .membership_id = membership.id,
        .set_id = .{ .bytes = "set-1" },
        .skipped_at = .{ .bytes = "2026-07-26T12:03:00Z" },
    }, &exercise_b, &sets_b, &issues)).accepted.workout;
    try std.testing.expectEqual(tracking.SetStatus.skipped, skipped.exercises[0].sets[0].status);

    try expectRejectedCode(try tracking.completeSet(.{ .workouts = &.{skipped} }, .{
        .metadata = metadata("invalid-complete"),
        .scope = scope,
        .workout_id = workout.id,
        .expected_revision = 5,
        .membership_id = membership.id,
        .set_id = .{ .bytes = "set-1" },
        .actual_metrics = &.{repetitions},
        .completed_at = .{ .bytes = "2026-07-26T12:04:00Z" },
    }, &exercise_a, &sets_a, &issues), tracking.issue_codes.invalid_set_transition);
    try std.testing.expectEqual(tracking.SetStatus.skipped, skipped.exercises[0].sets[0].status);
}

test "sets reorder and remove only by semantic identity" {
    const sets = [_]tracking.TrackedSet{
        .{ .id = .{ .bytes = "set-1" }, .kind = .{ .bytes = "working" } },
        .{ .id = .{ .bytes = "set-2" }, .kind = .{ .bytes = "working" } },
    };
    const membership: tracking.ExerciseMembership = .{
        .id = .{ .bytes = "membership-1" },
        .exercise_id = .{ .bytes = "bench" },
        .sets = &sets,
    };
    const workout: tracking.Workout = .{
        .id = command.workout_id,
        .scope = scope,
        .revision = 1,
        .status = .active,
        .started_at = command.started_at,
        .exercises = &.{membership},
    };
    var issues: [1]tracking.Issue = undefined;
    var exercises_a: [1]tracking.ExerciseMembership = undefined;
    var exercises_b: [1]tracking.ExerciseMembership = undefined;
    var sets_a: [2]tracking.TrackedSet = undefined;
    var sets_b: [2]tracking.TrackedSet = undefined;
    const reordered = (try tracking.reorderSet(.{ .workouts = &.{workout} }, .{
        .metadata = metadata("reorder-set"),
        .scope = scope,
        .workout_id = workout.id,
        .expected_revision = 1,
        .membership_id = membership.id,
        .set_id = .{ .bytes = "set-2" },
        .anchor = .beginning,
    }, &exercises_a, &sets_a, &issues)).accepted.workout;
    try std.testing.expectEqualStrings("set-2", reordered.exercises[0].sets[0].id.bytes);
    const removed = (try tracking.removeSet(.{ .workouts = &.{reordered} }, .{
        .metadata = metadata("remove-set"),
        .scope = scope,
        .workout_id = workout.id,
        .expected_revision = 2,
        .membership_id = membership.id,
        .set_id = .{ .bytes = "set-1" },
    }, &exercises_b, &sets_b, &issues)).accepted.workout;
    try std.testing.expectEqual(@as(usize, 1), removed.exercises[0].sets.len);
    try std.testing.expectEqualStrings("set-2", removed.exercises[0].sets[0].id.bytes);
}

fn metadata(command_id: []const u8) tracking.CommandMetadata {
    return .{
        .command_id = .{ .bytes = command_id },
        .occurred_at = .{ .bytes = "2026-07-26T12:01:00Z" },
    };
}

fn addCommand(
    command_id: []const u8,
    revision: u64,
    membership_id: []const u8,
    exercise_id: []const u8,
    anchor: tracking.ExerciseAnchor,
) tracking.AddExerciseCommand {
    return .{
        .metadata = metadata(command_id),
        .scope = scope,
        .workout_id = command.workout_id,
        .expected_revision = revision,
        .membership_id = .{ .bytes = membership_id },
        .exercise_id = .{ .bytes = exercise_id },
        .anchor = anchor,
    };
}

fn expectOrder(workout: tracking.Workout, expected: []const []const u8) !void {
    try std.testing.expectEqual(expected.len, workout.exercises.len);
    for (expected, workout.exercises) |id, membership| {
        try std.testing.expectEqualStrings(id, membership.id.bytes);
    }
}

fn expectAcceptedWorkout(
    result: tracking.CommandResult,
    id: []const u8,
    disposition: tracking.CommandDisposition,
) !void {
    switch (result) {
        .accepted => |accepted| {
            try std.testing.expectEqual(disposition, accepted.disposition);
            try std.testing.expectEqualStrings(id, accepted.workout.id.bytes);
        },
        .rejected => return error.UnexpectedRejection,
    }
}

fn expectRejectedCode(result: tracking.CommandResult, code: []const u8) !void {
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

test "pause freezes edits, permits abandonment and never reopens terminal sessions" {
    var issues: [1]tracking.Issue = undefined;
    const start = (try tracking.startWorkout(.{}, command, &issues)).accepted;
    var edit: tracking.SessionCommand = .{
        .metadata = metadata("pause"),
        .scope = scope,
        .workout_id = command.workout_id,
        .expected_revision = 1,
    };
    const paused = (try tracking.applyCommand(.{ .workouts = &.{start.workout} }, .{ .pause_workout = edit }, &.{}, &.{}, &issues)).accepted.workout;
    const snapshot: tracking.LifecycleSnapshot = .{ .workouts = &.{paused} };
    var selected: [1]tracking.Workout = undefined;
    const active = try tracking.selectActiveWorkouts(snapshot, .{ .scope = scope, .max_results = 1 }, &selected);
    try std.testing.expectEqual(.paused, active.one.status);
    try expectRejectedCode(try tracking.applyCommand(snapshot, .{ .resume_workout = edit }, &.{}, &.{}, &issues), tracking.issue_codes.revision_conflict);
    edit.expected_revision = 2;
    try expectRejectedCode(try tracking.applyCommand(snapshot, .{ .pause_workout = edit }, &.{}, &.{}, &issues), tracking.issue_codes.workout_not_active);
    edit.metadata = metadata("abandon");
    edit.metadata.occurred_at = try .parse("2026-07-26T12:05:00Z");
    const ended = (try tracking.applyCommand(snapshot, .{ .abandon_workout = edit }, &.{}, &.{}, &issues)).accepted.workout;
    try std.testing.expectEqual(.abandoned, ended.status);
    try std.testing.expectEqual(60_000, ended.timing.?.active_ms);
    try std.testing.expectEqual(300_000, ended.timing.?.elapsed_ms);
    try std.testing.expectEqual(3, ended.revision);
    try std.testing.expectEqualStrings(edit.metadata.occurred_at.bytes, ended.completed_at.?.bytes);
    edit.expected_revision = 3;
    for ([_]tracking.WorkoutStatus{ .abandoned, .completed, .cancelled }) |status| {
        var terminal = ended;
        terminal.status = status;
        const final: tracking.LifecycleSnapshot = .{ .workouts = &.{terminal} };
        try expectRejectedCode(try tracking.applyCommand(final, .{ .resume_workout = edit }, &.{}, &.{}, &issues), tracking.issue_codes.workout_not_active);
        try expectRejectedCode(try tracking.applyCommand(final, .{ .abandon_workout = edit }, &.{}, &.{}, &issues), tracking.issue_codes.workout_not_active);
    }
}

test "annotation and nested effort limits are enforced in bytes and counts" {
    const notes = "n" ** 4097;
    const value = "x" ** 1025;
    const key = "org." ++ "a" ** 125;
    for (0..3) |i| {
        const annotations: tracking.Annotations = .{
            .notes = notes[0 .. 4095 + i],
            .extensions = &.{.{ .namespace = key[0 .. 127 + i], .value = value[0 .. 1023 + i] }},
        };
        try std.testing.expectEqual(i < 2, tracking.validAnnotations(annotations));
    }
    var extensions: [17]tracking.Extension = undefined;
    var keys: [17][12]u8 = undefined;
    for (&extensions, 0..) |*entry, i| entry.* = .{ .namespace = try std.fmt.bufPrint(&keys[i], "org.{d}", .{i}), .value = "" };
    for (15..18) |n| try std.testing.expectEqual(n <= 16, tracking.validAnnotations(.{ .extensions = extensions[0..n] }));
    extensions[1] = extensions[0];
    try std.testing.expect(!tracking.validAnnotations(.{ .extensions = extensions[0..2] }));
    try std.testing.expect(!tracking.validAnnotations(.{ .extensions = &.{.{ .namespace = "unscoped", .value = "" }} }));
    const distance: tracking.Metric = .{ .code = .{ .bytes = "distance" }, .value = .{ .value = .{ .mantissa = 100, .scale = 0 }, .unit = .m } };
    const segments = [_]tracking.Segment{.{ .actual_metrics = &.{distance} }} ** 17;
    for (15..18) |n| try std.testing.expectEqual(n <= 16, tracking.validEffort(.{ .segments = segments[0..n] }));
    var wrong = distance;
    wrong.value.unit = .s;
    try std.testing.expect(!tracking.validEffort(.{ .segments = &.{.{ .actual_metrics = &.{wrong} }} }));
}

test "duplicate copies only prescription, respects capacity and rejects stale or recorded edits" {
    const metric: tracking.Metric = .{ .code = .{ .bytes = "repetitions" }, .value = .{ .value = .{ .mantissa = 6, .scale = 0 }, .unit = .count } };
    const source: tracking.TrackedSet = .{
        .id = .{ .bytes = "original" },
        .kind = .{ .bytes = "myoreps" },
        .group = .{ .id = .{ .bytes = "g" }, .kind = .circuit },
        .target_metrics = &.{metric},
        .actual_metrics = &.{metric},
        .status = .failed,
        .effort = .{ .side = .right },
        .recorded_at = command.started_at,
    };
    const member: tracking.ExerciseMembership = .{
        .id = .{ .bytes = "m" },
        .exercise_id = .{ .bytes = "press" },
        .sets = &.{source},
    };
    const workout: tracking.Workout = .{
        .id = command.workout_id,
        .scope = scope,
        .started_at = command.started_at,
        .revision = 5,
        .status = .active,
        .exercises = &.{member},
    };
    const snapshot: tracking.LifecycleSnapshot = .{
        .workouts = &.{workout},
        .exercise_catalog = &.{.{ .exercise_id = .{ .bytes = "row" }, .availability = .active }},
    };
    var issues: [1]tracking.Issue = undefined;
    var members: [1]tracking.ExerciseMembership = undefined;
    var sets: [tracking.max_sets_per_exercise]tracking.TrackedSet = undefined;
    const duplicate: tracking.Command = .{ .duplicate_set = .{
        .metadata = metadata("copy"),
        .scope = scope,
        .workout_id = workout.id,
        .expected_revision = 5,
        .membership_id = member.id,
        .set_id = source.id,
        .new_set_id = .{ .bytes = "copy" },
        .anchor = .end,
    } };
    const swap: tracking.Command = .{ .swap_exercise = .{
        .metadata = metadata("swap"),
        .scope = scope,
        .workout_id = workout.id,
        .expected_revision = 5,
        .membership_id = member.id,
        .exercise_id = .{ .bytes = "row" },
    } };
    try expectRejectedCode(try tracking.applyCommand(snapshot, swap, &members, &sets, &issues), tracking.issue_codes.invalid_set_transition);
    const copied = (try tracking.applyCommand(snapshot, duplicate, &members, &sets, &issues)).accepted.workout;
    const copy = copied.exercises[0].sets[1];
    try std.testing.expectEqual(.open, copy.status);
    try std.testing.expect(copy.effort == null and copy.recorded_at == null and copy.actual_metrics.len == 0);
    try std.testing.expectEqual(.circuit, copy.group.?.kind);
    try std.testing.expect(copy.duplicated_from.?.eql(source.id));
    try std.testing.expectEqual(6, copy.target_metrics[0].value.value.mantissa);
    try expectRejectedCode(try tracking.applyCommand(.{ .workouts = &.{copied} }, duplicate, &.{}, &.{}, &issues), tracking.issue_codes.revision_conflict);
    try std.testing.expectEqual(.failed, copied.exercises[0].sets[0].status);

    var full: [tracking.max_sets_per_exercise]tracking.TrackedSet = undefined;
    var ids: [full.len][8]u8 = undefined;
    for (&full, 0..) |*set, i| {
        set.* = .{ .id = .{ .bytes = try std.fmt.bufPrint(&ids[i], "s{d}", .{i}) }, .kind = source.kind };
    }
    full[0] = source;
    var large_member = member;
    var large = workout;
    for (full.len - 2..full.len + 1) |n| {
        large_member.sets = full[0..n];
        large.exercises = &.{large_member};
        const result = try tracking.applyCommand(.{ .workouts = &.{large} }, duplicate, &members, &sets, &issues);
        if (n == full.len) {
            try expectRejectedCode(result, tracking.issue_codes.workout_limit_exceeded);
        } else try std.testing.expectEqual(n + 1, result.accepted.workout.exercises[0].sets.len);
    }
}

test "historical corrections require the exact completed workout revision" {
    const recorded: tracking.Timestamp = .{ .bytes = "2026-07-26T12:02:00Z" };
    const effort: tracking.Metric = .{
        .code = .{ .bytes = "rpe" },
        .value = .{ .value = .{ .mantissa = 8, .scale = 0 }, .unit = .rpe },
    };
    const history: tracking.Workout = .{
        .id = command.workout_id,
        .scope = scope,
        .revision = 5,
        .status = .completed,
        .started_at = command.started_at,
        .completed_at = .{ .bytes = "2026-07-26T12:03:00Z" },
        .exercises = &.{.{
            .id = .{ .bytes = "membership-1" },
            .exercise_id = .{ .bytes = "bench" },
            .sets = &.{.{
                .id = .{ .bytes = "set-1" },
                .kind = .{ .bytes = "working" },
                .status = .completed,
                .actual_metrics = &.{effort},
                .recorded_at = recorded,
            }},
        }},
    };
    var replacement = effort;
    replacement.value.value.mantissa = 9;
    var correction: tracking.CorrectSetCommand = .{
        .metadata = .{
            .command_id = .{ .bytes = "correct-effort" },
            .occurred_at = .{ .bytes = "2026-07-26T12:04:00Z" },
        },
        .scope = scope,
        .workout_id = history.id,
        .expected_revision = 5,
        .membership_id = .{ .bytes = "membership-1" },
        .set_id = .{ .bytes = "set-1" },
        .actual_metrics = &.{replacement},
        .completed_at = recorded,
    };
    var issues: [1]tracking.Issue = undefined;
    const valid = try tracking.validateCorrection(history, correction, &issues);
    try std.testing.expect(valid == .accepted);
    try std.testing.expectEqual(@as(u64, 6), valid.accepted.workout.revision);
    var invalid_scope = correction;
    invalid_scope.scope.athlete_id = .{ .bytes = "" };
    const invalid = try tracking.validateCorrection(history, invalid_scope, &issues);
    try std.testing.expectEqualStrings(tracking.issue_codes.invalid_identifier, invalid.rejected.issues[0].code);
    for ([_]u64{ 4, 6 }) |mismatch| {
        correction.expected_revision = mismatch;
        const result = try tracking.validateCorrection(history, correction, &issues);
        try std.testing.expect(result == .rejected);
        try std.testing.expectEqualStrings(
            tracking.issue_codes.revision_conflict,
            result.rejected.issues[0].code,
        );
    }
}

test "start replay rejects a receipt pointing at another athlete or workout" {
    var issues: [1]tracking.Issue = undefined;
    const original = (try tracking.startWorkout(.{}, command, &issues)).accepted;
    var receipt: tracking.StartReceipt = .{ .command = command, .accepted = original };
    const snapshot: tracking.LifecycleSnapshot = .{ .start_receipts = (&receipt)[0..1] };
    receipt.accepted.workout.scope.athlete_id = .{ .bytes = "another-athlete" };
    try expectRejectedCode(try tracking.startWorkout(snapshot, command, &issues), tracking.issue_codes.command_payload_conflict);
    receipt.accepted = original;
    receipt.accepted.workout.id = .{ .bytes = "another-workout" };
    try expectRejectedCode(try tracking.startWorkout(snapshot, command, &issues), tracking.issue_codes.command_payload_conflict);
}

test "fractional lifecycle ordering survives offset changes and rejected edits" {
    var issues: [1]tracking.Issue = undefined;
    var start = command;
    start.started_at = .{ .bytes = "2026-07-26T12:00:00.10000000000000000001Z" };
    const active = (try tracking.startWorkout(.{}, start, &issues)).accepted.workout;
    const snapshot: tracking.LifecycleSnapshot = .{ .workouts = &.{active} };
    var edit: tracking.SessionCommand = .{
        .metadata = .{ .command_id = .{ .bytes = "pause" }, .occurred_at = .{ .bytes = "2026-07-26T13:00:00.1+01:00" } },
        .scope = scope,
        .workout_id = active.id,
        .expected_revision = 1,
    };
    try expectRejectedCode(try tracking.applyCommand(snapshot, .{ .pause_workout = edit }, &.{}, &.{}, &issues), tracking.issue_codes.invalid_timestamp_order);
    try expectRejectedCode(try tracking.endWorkout(snapshot, .{ .complete = .{
        .metadata = edit.metadata,
        .scope = scope,
        .workout_id = active.id,
        .expected_revision = 1,
        .completed_at = edit.metadata.occurred_at,
    } }, &issues), tracking.issue_codes.invalid_timestamp_order);
    edit.metadata.occurred_at = .{ .bytes = "2026-07-26T13:00:00.100000000000000000010+01:00" };
    const paused = (try tracking.applyCommand(snapshot, .{ .pause_workout = edit }, &.{}, &.{}, &issues)).accepted.workout;
    try std.testing.expectEqual(tracking.WorkoutStatus.paused, paused.status);
    try std.testing.expectEqual(2, paused.revision);
    edit.expected_revision = 2;
    edit.metadata.occurred_at = .{ .bytes = "2026-07-26T12:00:00Z" };
    try expectRejectedCode(try tracking.applyCommand(.{ .workouts = &.{paused} }, .{ .abandon_workout = edit }, &.{}, &.{}, &issues), tracking.issue_codes.invalid_timestamp_order);
}

test "measured timing survives repeated pauses, replay and clock rollback" {
    var issues: [1]tracking.Issue = undefined;
    var workout = (try tracking.startWorkout(.{}, command, &issues)).accepted.workout;
    const boundaries = [_]struct { id: []const u8, at: []const u8, active: u64 }{
        .{ .id = "pause-1", .at = "2026-07-26T12:00:10.125Z", .active = 10_125 },
        .{ .id = "resume-1", .at = "2026-07-26T13:01:10.125+01:00", .active = 10_125 },
        .{ .id = "pause-2", .at = "2026-07-26T12:01:11.5Z", .active = 11_500 },
        .{ .id = "resume-2", .at = "2026-07-26T12:03:00.5Z", .active = 11_500 },
    };
    for (boundaries) |boundary| {
        const edit: tracking.SessionCommand = .{
            .metadata = .{ .command_id = .{ .bytes = boundary.id }, .occurred_at = try .parse(boundary.at) },
            .scope = scope,
            .workout_id = workout.id,
            .expected_revision = workout.revision,
        };
        const action: tracking.Command = if (workout.status == .active)
            .{ .pause_workout = edit }
        else
            .{ .resume_workout = edit };
        const snapshot: tracking.LifecycleSnapshot = .{ .workouts = &.{workout} };
        const first = try tracking.applyCommand(snapshot, action, &.{}, &.{}, &issues);
        const replay = try tracking.applyCommand(snapshot, action, &.{}, &.{}, &issues);
        try std.testing.expectEqual(first.accepted.workout.timing, replay.accepted.workout.timing);
        workout = first.accepted.workout;
        try std.testing.expectEqual(boundary.active, workout.timing.?.active_ms);
    }
    var finish: tracking.EndWorkoutCommand = .{ .complete = .{
        .metadata = metadata("finish"),
        .scope = scope,
        .workout_id = workout.id,
        .expected_revision = workout.revision,
        .completed_at = try .parse("2026-07-26T12:03:00.499Z"),
    } };
    try expectRejectedCode(
        try tracking.endWorkout(.{ .workouts = &.{workout} }, finish, &issues),
        tracking.issue_codes.invalid_timestamp_order,
    );
    finish.complete.completed_at = try .parse("2026-07-26T12:04:00.500Z");
    const result = try tracking.endWorkout(.{ .workouts = &.{workout} }, finish, &issues);
    try std.testing.expectEqual(240_500, result.accepted.workout.timing.?.elapsed_ms);
    try std.testing.expectEqual(71_500, result.accepted.workout.timing.?.active_ms);

    workout.timing = null;
    const legacy = try tracking.endWorkout(.{ .workouts = &.{workout} }, finish, &issues);
    try std.testing.expect(legacy.accepted.workout.timing == null);
}

test "timing bounds cover the full timestamp range and reject overflowing checkpoints" {
    const start: tracking.Timestamp = try .parse("0000-01-01T00:00:00+23:59");
    const end: tracking.Timestamp = try .parse("9999-12-31T23:59:59.9999-23:59");
    var timing: tracking.WorkoutTiming = .{ .elapsed_ms = 315_569_692_679_999, .active_ms = 1 };
    try std.testing.expect(timing.valid(start, end));
    try std.testing.expect(timing.valid(start, null));
    timing.elapsed_ms += 1;
    try std.testing.expect(!timing.valid(start, null));
    timing.elapsed_ms = std.math.maxInt(u64);
    try std.testing.expect(!timing.valid(start, null));
}
