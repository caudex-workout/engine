const std = @import("std");
const caudex = @import("caudex");
const tracking = @import("caudex_tracking");
const protocol = @import("caudex_tracking_protocol");
const workflows = @import("caudex_workflows");
const assets = @import("repository_test_assets");

const timestamp: tracking.Timestamp = .{ .bytes = "2026-08-04T12:00:00Z" };
const scope: tracking.Scope = .{ .host_scope_key = .{ .bytes = "scope-1" } };
const catalog = [_]caudex.canonical.Exercise{.{ .id = "squat" }};

fn storage(exercises: []tracking.ExerciseMembership, sets: []tracking.TrackedSet, prescribed_exercises: []tracking.PrescribedExercise, prescribed_sets: []tracking.PrescribedSet, metrics: []tracking.Metric) workflows.InstantiationStorage {
    return .{ .exercises = exercises, .sets = sets, .prescription_exercises = prescribed_exercises, .prescription_sets = prescribed_sets, .metrics = metrics };
}

const recommendation: caudex.canonical.RecommendationResult = .{
    .ok = true,
    .recommendation = .{ .exercises = &.{.{
        .exerciseId = "squat",
        .sets = &.{.{ .kind = "working", .targetMetrics = &.{.{ .code = "load", .value = .{ .amount = "185.00", .unit = "lb" } }} }},
    }} },
    .metadata = .{
        .engineVersion = "0.1.0",
        .schemaVersion = 1,
        .methodology = .{ .id = "caudex.double-progression", .version = "1.0.0", .configVersion = 1 },
        .inputFingerprint = "input-fingerprint",
        .resultFingerprint = "result-fingerprint",
    },
};

test "recommendation instantiation preserves provenance and original prescription" {
    var exercises: [1]tracking.ExerciseMembership = undefined;
    var sets: [1]tracking.TrackedSet = undefined;
    var prescribed_exercises: [1]tracking.PrescribedExercise = undefined;
    var prescribed_sets: [1]tracking.PrescribedSet = undefined;
    var metrics: [1]tracking.Metric = undefined;
    var issues: [1]tracking.Issue = undefined;
    const instantiated = try workflows.instantiateRecommendation(recommendation, &catalog, .{
        .scope = scope,
        .ids = .{ .workout_id = .{ .bytes = "workout-1" }, .membership_ids = &.{.{ .bytes = "membership-1" }}, .set_ids = &.{.{ .bytes = "set-1" }} },
        .created_at = timestamp,
        .accepted_recommendation_id = .{ .bytes = "accepted-1" },
        .methodology_state_revision = "state-revision-4",
    }, storage(&exercises, &sets, &prescribed_exercises, &prescribed_sets, &metrics), &issues);
    const workout = instantiated.accepted;
    try std.testing.expectEqual(tracking.WorkoutOrigin.recommendation, workout.origin);
    try std.testing.expectEqualStrings("result-fingerprint", workout.provenance.?.recommendation.result_fingerprint);
    try std.testing.expectEqual(@as(i64, 18500), workout.prescription[0].sets[0].target_metrics[0].value.value.mantissa);

    var next_exercises: [1]tracking.ExerciseMembership = undefined;
    var next_sets: [1]tracking.TrackedSet = undefined;
    const removed = try tracking.removeSet(.{ .workouts = &.{workout} }, .{
        .metadata = .{ .command_id = .{ .bytes = "remove-set-1" }, .occurred_at = timestamp },
        .scope = scope,
        .workout_id = workout.id,
        .expected_revision = workout.revision,
        .membership_id = workout.exercises[0].id,
        .set_id = workout.exercises[0].sets[0].id,
    }, &next_exercises, &next_sets, &issues);
    try std.testing.expectEqual(@as(usize, 0), removed.accepted.workout.exercises[0].sets.len);
    try std.testing.expectEqual(@as(usize, 1), removed.accepted.workout.prescription[0].sets.len);
    var modifications: [4]workflows.Modification = undefined;
    const changes = try workflows.collectModifications(removed.accepted.workout, &modifications);
    try std.testing.expectEqual(workflows.ModificationKind.set_removed, changes[0].kind);
}

test "evaluation state remains an explicit compare-and-set proposal" {
    const evaluation: caudex.canonical.EvaluationResult = .{
        .ok = true,
        .evaluation = .{ .outcome = "advanced", .exercises = &.{} },
        .nextMethodologyState = .{ .schemaVersion = 1, .data = .null },
        .metadata = .{
            .engineVersion = "0.1.0",
            .schemaVersion = 1,
            .methodology = .{ .id = "caudex.double-progression", .version = "1.0.0", .configVersion = 1 },
            .inputFingerprint = "evaluation-input",
            .resultFingerprint = "evaluation-result",
        },
    };
    var issues: [1]tracking.Issue = undefined;
    const proposal = try workflows.proposeStateAcceptance(evaluation, "state-revision-4", timestamp, &issues);
    try std.testing.expectEqualStrings("state-revision-4", proposal.accepted.expected_revision.?);
    try std.testing.expectEqualStrings("evaluation-result", proposal.accepted.evaluation_fingerprint);
    try std.testing.expectEqual(@as(u32, 1), proposal.accepted.next_state.schemaVersion);
}

test "template instantiation remains distinct from recommendation state" {
    const template: workflows.WorkoutTemplate = .{
        .id = .{ .bytes = "template-1" },
        .display_name = "Squat day",
        .exercises = &.{.{ .exercise_id = .{ .bytes = "squat" }, .sets = &.{.{}} }},
        .revision = 7,
    };
    var exercises: [1]tracking.ExerciseMembership = undefined;
    var sets: [1]tracking.TrackedSet = undefined;
    var prescribed_exercises: [1]tracking.PrescribedExercise = undefined;
    var prescribed_sets: [1]tracking.PrescribedSet = undefined;
    var metrics: [1]tracking.Metric = undefined;
    var issues: [1]tracking.Issue = undefined;
    const instantiated = try workflows.instantiateTemplate(template, &catalog, .{
        .scope = scope,
        .ids = .{ .workout_id = .{ .bytes = "workout-template-1" }, .membership_ids = &.{.{ .bytes = "membership-template-1" }}, .set_ids = &.{.{ .bytes = "set-template-1" }} },
        .created_at = timestamp,
    }, storage(&exercises, &sets, &prescribed_exercises, &prescribed_sets, &metrics), &issues);
    try std.testing.expectEqual(tracking.WorkoutOrigin.template, instantiated.accepted.origin);
    try std.testing.expectEqual(@as(u64, 7), instantiated.accepted.provenance.?.template.template_revision);
}

test "template canonical document round trips exact values" {
    const parsed = try workflows.decodeTemplateDocument(
        std.testing.allocator,
        assets.squat_day,
        .{},
    );
    defer parsed.deinit();
    var exercises: [1]workflows.TemplateExercise = undefined;
    var sets: [1]workflows.TemplateSet = undefined;
    var metrics: [1]tracking.Metric = undefined;
    var tags: [2]tracking.Id = undefined;
    const template = try workflows.templateToDomain(parsed.value, .{ .exercises = &exercises, .sets = &sets, .metrics = &metrics, .tags = &tags });
    try std.testing.expectEqual(@as(i64, 8), template.exercises[0].sets[0].target_metrics[0].value.value.mantissa);
    var wire_exercises: [1]workflows.TemplateExerciseDocument = undefined;
    var wire_sets: [1]workflows.TemplateSetDocument = undefined;
    var wire_metrics: [1]caudex.canonical.Metric = undefined;
    var amounts: [1][64]u8 = undefined;
    var wire_tags: [2][]const u8 = undefined;
    const document = try workflows.templateFromDomain(template, .{ .exercises = &wire_exercises, .sets = &wire_sets, .metrics = &wire_metrics, .amount_bytes = &amounts, .tags = &wire_tags });
    var encoded: [4096]u8 = undefined;
    try std.testing.expectEqualStrings(std.mem.trimEnd(u8, assets.squat_day, "\r\n"), try workflows.encodeTemplateDocument(document, &encoded));
}

test "completed tracked workout converts to canonical evaluation input without changing prescription" {
    const target: tracking.Metric = .{
        .code = .{ .bytes = "repetitions" },
        .value = .{ .value = .{ .mantissa = 8, .scale = 0 }, .unit = .count },
    };
    const actual: tracking.Metric = .{
        .code = .{ .bytes = "repetitions" },
        .value = .{ .value = .{ .mantissa = 7, .scale = 0 }, .unit = .count },
    };
    const prescribed_set: tracking.PrescribedSet = .{ .set_id = .{ .bytes = "set-1" }, .kind = .{ .bytes = "working" }, .target_metrics = &.{target} };
    const prescription: tracking.PrescribedExercise = .{ .membership_id = .{ .bytes = "membership-1" }, .exercise_id = .{ .bytes = "squat" }, .sets = &.{prescribed_set} };
    const executed_set: tracking.TrackedSet = .{
        .id = prescribed_set.set_id,
        .kind = prescribed_set.kind,
        .target_metrics = prescribed_set.target_metrics,
        .actual_metrics = &.{actual},
        .status = .completed,
        .recorded_at = .{ .bytes = "2026-08-04T12:10:00Z" },
    };
    const workout: tracking.Workout = .{
        .id = .{ .bytes = "workout-1" },
        .scope = scope,
        .revision = 2,
        .status = .completed,
        .started_at = timestamp,
        .completed_at = .{ .bytes = "2026-08-04T12:10:00Z" },
        .exercises = &.{.{ .id = prescription.membership_id, .exercise_id = prescription.exercise_id, .sets = &.{executed_set} }},
        .origin = .recommendation,
        .provenance = .{ .recommendation = .{
            .accepted_recommendation_id = .{ .bytes = "accepted-1" },
            .input_fingerprint = "input",
            .result_fingerprint = "result",
            .methodology_id = .{ .bytes = "caudex.double-progression" },
            .methodology_version = "1.0.0",
            .methodology_config_version = 1,
        } },
        .prescription = &.{prescription},
    };
    var exercises: [1]caudex.canonical.CompletedExercise = undefined;
    var sets: [1]caudex.canonical.CompletedSet = undefined;
    var metrics: [2]caudex.canonical.Metric = undefined;
    var amounts: [2][64]u8 = undefined;
    var tags: [1][]const u8 = undefined;
    var issues: [1]tracking.Issue = undefined;
    const converted = try workflows.completeForEvaluation(workout, &catalog, .{
        .exercises = &exercises,
        .sets = &sets,
        .metrics = &metrics,
        .amount_bytes = &amounts,
        .tags = &tags,
    }, &issues);
    try std.testing.expectEqualStrings("7", converted.accepted.exercises[0].sets[0].actualMetrics[0].value.amount);
    try std.testing.expectEqualStrings("8", converted.accepted.exercises[0].sets[0].targetMetrics[0].value.amount);
    try std.testing.expectEqual(@as(i64, 8), workout.prescription[0].sets[0].target_metrics[0].value.value.mantissa);
}

test "completion conversion rejects open sets with structured issue" {
    const workout: tracking.Workout = .{
        .id = .{ .bytes = "workout-1" },
        .scope = scope,
        .revision = 2,
        .status = .completed,
        .started_at = timestamp,
        .completed_at = .{ .bytes = "2026-08-04T12:10:00Z" },
        .exercises = &.{.{ .id = .{ .bytes = "membership-1" }, .exercise_id = .{ .bytes = "squat" }, .sets = &.{.{ .id = .{ .bytes = "set-1" }, .kind = .{ .bytes = "working" } }} }},
    };
    var exercises: [1]caudex.canonical.CompletedExercise = undefined;
    var sets: [1]caudex.canonical.CompletedSet = undefined;
    var metrics: [1]caudex.canonical.Metric = undefined;
    var amounts: [1][64]u8 = undefined;
    var tags: [1][]const u8 = undefined;
    var issues: [1]tracking.Issue = undefined;
    const converted = try workflows.completeForEvaluation(workout, &catalog, .{ .exercises = &exercises, .sets = &sets, .metrics = &metrics, .amount_bytes = &amounts, .tags = &tags }, &issues);
    try std.testing.expectEqualStrings(workflows.issue_codes.actual_value_required, converted.rejected[0].code);
}

fn metadata(command_id: []const u8) tracking.CommandMetadata {
    return .{ .command_id = .{ .bytes = command_id }, .occurred_at = timestamp };
}

fn load(pounds: i64) tracking.Metric {
    return .{
        .code = .{ .bytes = "load" },
        .value = .{ .value = .{ .mantissa = pounds, .scale = 0 }, .unit = .lb },
    };
}

fn restore(allocator: std.mem.Allocator, workout: tracking.Workout) !tracking.LifecycleSnapshot {
    const wire = try protocol.snapshotFromDomain(.{
        .workouts = &.{workout},
        .exercise_catalog = &.{.{ .exercise_id = .{ .bytes = "lunge" }, .availability = .active }},
    }, .{
        .workouts = try allocator.alloc(protocol.TrackedWorkout, 1),
        .receipts = &.{},
        .exercises = try allocator.alloc(protocol.ExerciseMembership, 1),
        .sets = try allocator.alloc(protocol.TrackedSet, 2),
        .metrics = try allocator.alloc(caudex.canonical.Metric, 8),
        .amountBytes = try allocator.alloc([64]u8, 8),
        .prescription_exercises = try allocator.alloc(protocol.PrescribedExercise, 1),
        .prescription_sets = try allocator.alloc(protocol.PrescribedSet, 1),
        .tags = &.{},
        .catalog = try allocator.alloc(protocol.ExerciseCatalogEntry, 1),
        .segments = try allocator.alloc(protocol.Segment, 2),
    });
    const document: protocol.SnapshotDocument = .{ .schemaVersion = 1, .snapshot = wire };
    const bytes = try protocol.encode(document, try allocator.alloc(u8, 8192));
    const parsed = try protocol.decodeSnapshotDocument(allocator, bytes, .{});
    return protocol.snapshotToDomain(parsed.value.snapshot, .{
        .workouts = try allocator.alloc(tracking.Workout, 1),
        .receipts = &.{},
        .exercises = try allocator.alloc(tracking.ExerciseMembership, 1),
        .sets = try allocator.alloc(tracking.TrackedSet, 2),
        .metrics = try allocator.alloc(tracking.Metric, 8),
        .prescription_exercises = try allocator.alloc(tracking.PrescribedExercise, 1),
        .prescription_sets = try allocator.alloc(tracking.PrescribedSet, 1),
        .tags = &.{},
        .catalog = try allocator.alloc(tracking.ExerciseCatalogEntry, 1),
        .segments = try allocator.alloc(tracking.Segment, 2),
    });
}

test "resume a recommendation, edit and replay grouped work without multiplying credit" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const workout_id: tracking.Id = .{ .bytes = "session" };
    const membership: tracking.Id = .{ .bytes = "slot" };
    const original: tracking.Id = .{ .bytes = "original" };
    const copy: tracking.Id = .{ .bytes = "copy" };
    const group: tracking.Group = .{ .id = .{ .bytes = "pair" }, .kind = .superset };
    var issues: [12]tracking.Issue = undefined;
    var exercises: [1]tracking.ExerciseMembership = undefined;
    var sets: [1]tracking.TrackedSet = undefined;
    var prescribed_exercises: [1]tracking.PrescribedExercise = undefined;
    var prescribed_sets: [1]tracking.PrescribedSet = undefined;
    var metrics: [1]tracking.Metric = undefined;
    const start = try workflows.instantiateRecommendation(recommendation, &catalog, .{
        .scope = scope,
        .ids = .{ .workout_id = workout_id, .membership_ids = &.{membership}, .set_ids = &.{original} },
        .created_at = timestamp,
        .accepted_recommendation_id = .{ .bytes = "accept" },
    }, storage(&exercises, &sets, &prescribed_exercises, &prescribed_sets, &metrics), &issues);
    const pause = try tracking.applyCommand(.{ .workouts = &.{start.accepted} }, .{
        .pause_workout = .{ .metadata = metadata("pause"), .scope = scope, .workout_id = workout_id, .expected_revision = 1 },
    }, &.{}, &.{}, &issues);
    const resumed = try restore(allocator, pause.accepted.workout);
    try std.testing.expectEqual(.paused, resumed.workouts[0].status);
    const commands = [_]tracking.Command{
        .{ .resume_workout = .{ .metadata = metadata("resume"), .scope = scope, .workout_id = workout_id, .expected_revision = 2 } },
        .{ .swap_exercise = .{
            .metadata = metadata("swap"),
            .scope = scope,
            .workout_id = workout_id,
            .expected_revision = 3,
            .membership_id = membership,
            .exercise_id = .{ .bytes = "lunge" },
        } },
        .{ .duplicate_set = .{
            .metadata = metadata("duplicate"),
            .scope = scope,
            .workout_id = workout_id,
            .expected_revision = 4,
            .membership_id = membership,
            .set_id = original,
            .new_set_id = copy,
            .anchor = .end,
        } },
        .{ .reorder_set = .{
            .metadata = metadata("reorder"),
            .scope = scope,
            .workout_id = workout_id,
            .expected_revision = 5,
            .membership_id = membership,
            .set_id = copy,
            .anchor = .beginning,
        } },
        .{ .revise_set = .{
            .metadata = metadata("revise"),
            .scope = scope,
            .workout_id = workout_id,
            .expected_revision = 6,
            .membership_id = membership,
            .set_id = original,
            .kind = .{ .bytes = "drop" },
            .target_metrics = &.{load(150)},
            .group = group,
        } },
        .{ .revise_set = .{
            .metadata = metadata("group"),
            .scope = scope,
            .workout_id = workout_id,
            .expected_revision = 7,
            .membership_id = membership,
            .set_id = copy,
            .kind = .{ .bytes = "working" },
            .target_metrics = &.{load(120)},
            .group = group,
        } },
        .{ .annotate = .{
            .metadata = metadata("note"),
            .scope = scope,
            .workout_id = workout_id,
            .expected_revision = 8,
            .membership_id = membership,
            .annotations = .{ .notes = "Balance work" },
        } },
        .{ .complete_set = .{
            .metadata = metadata("left"),
            .scope = scope,
            .workout_id = workout_id,
            .expected_revision = 9,
            .membership_id = membership,
            .set_id = copy,
            .actual_metrics = &.{load(110)},
            .completed_at = timestamp,
            .status = .partial,
            .effort = .{ .side = .left },
        } },
        .{ .complete_set = .{
            .metadata = metadata("drop"),
            .scope = scope,
            .workout_id = workout_id,
            .expected_revision = 10,
            .membership_id = membership,
            .set_id = original,
            .actual_metrics = &.{load(140)},
            .completed_at = timestamp,
            .effort = .{ .segments = &.{ .{ .actual_metrics = &.{load(140)} }, .{ .actual_metrics = &.{load(95)} } } },
        } },
        .{ .complete_workout = .{
            .metadata = metadata("finish"),
            .scope = scope,
            .workout_id = workout_id,
            .expected_revision = 11,
            .completed_at = timestamp,
        } },
    };
    const batch = try tracking.applyAtomicBatch(resumed, &commands, .{
        .workouts = try allocator.alloc(tracking.Workout, 1),
        .start_receipts = &.{},
        .exercises = try allocator.alloc(tracking.ExerciseMembership, commands.len),
        .sets = try allocator.alloc(tracking.TrackedSet, 2 * commands.len),
        .issues = &issues,
        .outcomes = try allocator.alloc(tracking.AcceptedCommand, commands.len),
    });
    try std.testing.expect(batch == .accepted);
    const replay = try restore(allocator, batch.accepted.snapshot.workouts[0]);
    const workout = replay.workouts[0];
    const retry = try tracking.applyCommand(replay, commands[2], &.{}, &.{}, &issues);
    try std.testing.expect(retry == .rejected);
    try std.testing.expectEqualStrings("squat", workout.prescription[0].exercise_id.bytes);
    try std.testing.expectEqual(18500, workout.prescription[0].sets[0].target_metrics[0].value.value.mantissa);
    const live = workout.exercises[0];
    try std.testing.expectEqualStrings("squat", live.substituted_from.?.bytes);
    try std.testing.expectEqualStrings("lunge", live.exercise_id.bytes);
    try std.testing.expectEqual(2, live.sets.len);
    try std.testing.expect(live.sets[0].duplicated_from.?.eql(original));
    try std.testing.expectEqual(.left, live.sets[0].effort.?.side.?);
    try std.testing.expectEqual(95, live.sets[1].effort.?.segments[1].actual_metrics[0].value.value.mantissa);
    for (live.sets) |set| try std.testing.expect(set.group.?.id.eql(group.id));
    var modifications: [4]workflows.Modification = undefined;
    const changes = try workflows.collectModifications(workout, &modifications);
    try std.testing.expectEqual(4, changes.len);
    try std.testing.expectEqual(.exercise_swapped, changes[0].kind);
    try std.testing.expectEqual(.set_reordered, changes[1].kind);
    try std.testing.expectEqual(.set_revised, changes[2].kind);
    try std.testing.expectEqual(.set_added, changes[3].kind);
    const conversion: workflows.CompletionStorage = .{
        .exercises = try allocator.alloc(caudex.canonical.CompletedExercise, 1),
        .sets = try allocator.alloc(caudex.canonical.CompletedSet, 2),
        .metrics = try allocator.alloc(caudex.canonical.Metric, 4),
        .amount_bytes = try allocator.alloc([64]u8, 4),
        .tags = &.{},
    };
    const result = try workflows.completeForEvaluation(workout, &.{.{ .id = "lunge" }}, conversion, &issues);
    const exercise = result.accepted.exercises[0];
    try std.testing.expectEqualStrings("Balance work", exercise.notes.?);
    try std.testing.expectEqualStrings("lunge", exercise.exerciseId);
    try std.testing.expectEqualStrings("150", exercise.sets[1].targetMetrics[0].value.amount);
    try std.testing.expectEqualStrings("140", exercise.sets[1].actualMetrics[0].value.amount);
    try expectSingleCredit(workout);

    var abandoned = workout;
    abandoned.status = .abandoned;
    const evaluation = try workflows.completeForEvaluation(abandoned, &.{}, conversion, &issues);
    try std.testing.expectEqualStrings(workflows.issue_codes.workout_not_completed, evaluation.rejected[0].code);
    const history = try workflows.completeForHistory(abandoned, .{ .exercises = &.{} }, &.{}, &.{}, &issues);
    try std.testing.expectEqualStrings(workflows.issue_codes.workout_not_completed, history.rejected[0].code);
}

fn expectSingleCredit(workout: tracking.Workout) !void {
    const muscle: tracking.Id = .{ .bytes = "quads" };
    const movements: caudex.training.ExerciseCatalog = .{ .exercises = &.{.{
        .id = .{ .bytes = "lunge" },
        .unilateral = true,
        .muscle_contributions = &.{.{ .muscle_id = muscle, .role = .primary }},
    }} };
    var issues: [1]tracking.Issue = undefined;
    var exercises: [1]caudex.training.CompletedExercise = undefined;
    var sets: [2]caudex.training.CompletedSet = undefined;
    const result = try workflows.completeForHistory(workout, movements, &exercises, &sets, &issues);
    const history: caudex.training.HistorySnapshot = .{ .workouts = &.{result.accepted} };
    try std.testing.expectEqual(.partial, history.workouts[0].exercises[0].sets[0].status);
    var policy = caudex.volume.CreditPolicy.firstParty();
    policy.qualifying_set_kinds = &.{ .{ .bytes = "working" }, .{ .bytes = "drop" } };
    var volume = try caudex.volume.calculate(std.testing.allocator, .{
        .catalog = movements,
        .history = history,
        .policy = policy,
    });
    defer volume.deinit();
    try std.testing.expectEqual(1, volume.state.contributions.len);
    try std.testing.expectEqualStrings("original", volume.state.contributions[0].set_id.?.bytes);
    try std.testing.expectEqualStrings("lunge", volume.state.contributions[0].exercise_id.bytes);
    try std.testing.expectEqual(caudex.volume.units_per_set, volume.state.find(muscle).?.completed_credit);
    var recovery = try caudex.recovery.evaluate(std.testing.allocator, .{
        .as_of = timestamp,
        .catalog = movements,
        .history = history,
        .volume_state = volume.state,
    });
    defer recovery.deinit();
    var systemic: usize = 0;
    for (recovery.state.systemic.factors) |factor| {
        if (factor.code == .recent_completed_training) systemic += 1;
    }
    try std.testing.expectEqual(2, systemic);
    try std.testing.expectEqualStrings("original", recovery.state.find(muscle).?.factors[0].set_id.?.bytes);
}

test "history projection bounds work and rejects duplicate identities before credit" {
    const limit = protocol.max_sets_per_exercise;
    var ids: [limit + 1][16]u8 = undefined;
    var sets: [limit + 1]tracking.TrackedSet = undefined;
    for (&sets, &ids, 0..) |*set, *buf, index| {
        set.* = .{
            .id = .{ .bytes = try std.fmt.bufPrint(buf, "set-{d}", .{index}) },
            .kind = .{ .bytes = "working" },
            .status = .completed,
            .actual_metrics = &.{load(80)},
        };
    }
    const movement: tracking.Id = .{ .bytes = "squat" };
    const movements: caudex.training.ExerciseCatalog = .{ .exercises = &.{.{ .id = movement }} };
    var issues: [1]tracking.Issue = undefined;
    var outputs: [limit]caudex.training.CompletedSet = undefined;
    var exercises: [1]caudex.training.CompletedExercise = undefined;
    var live = [_]tracking.ExerciseMembership{.{ .id = .{ .bytes = "slot" }, .exercise_id = movement }};
    const workout: tracking.Workout = .{
        .id = .{ .bytes = "session" },
        .scope = scope,
        .revision = 2,
        .status = .completed,
        .started_at = timestamp,
        .completed_at = timestamp,
        .exercises = &live,
    };
    for ([_]usize{ limit - 1, limit }) |count| {
        live[0].sets = sets[0..count];
        const result = try workflows.completeForHistory(workout, movements, &exercises, &outputs, &issues);
        try std.testing.expectEqual(count, result.accepted.exercises[0].sets.len);
    }
    live[0].sets = &sets;
    const oversized = try workflows.completeForHistory(workout, movements, &exercises, &outputs, &issues);
    try std.testing.expectEqualStrings(workflows.issue_codes.completion_limit_exceeded, oversized.rejected[0].code);
    live[0].sets = sets[0..2];
    sets[1].id = sets[0].id;
    const duplicate = try workflows.completeForHistory(workout, movements, &exercises, &outputs, &issues);
    try std.testing.expectEqualStrings(workflows.issue_codes.duplicate_identifier, duplicate.rejected[0].code);
}

test "completion document counts sets across memberships before conversion" {
    const allocator = std.testing.allocator;
    const encoded = try allocator.alloc(u8, 65536);
    defer allocator.free(encoded);
    const limit = workflows.max_template_sets;
    const repeated = [_]protocol.TrackedSet{.{ .id = "set", .kind = "working" }} ** limit;
    for ([_]usize{ limit - 1, limit, limit + 1 }) |count| {
        const document: workflows.CompletionDocument = .{
            .schemaVersion = 1,
            .catalog = &.{},
            .workout = .{
                .id = "workout",
                .scope = .{ .hostScopeKey = "scope" },
                .revision = 1,
                .status = .completed,
                .startedAt = timestamp.bytes,
                .completedAt = timestamp.bytes,
                .exercises = &.{
                    .{ .id = "first", .exerciseId = "squat", .sets = repeated[0 .. count - 1] },
                    .{ .id = "second", .exerciseId = "lunge", .sets = repeated[0..1] },
                },
            },
        };
        const bytes = try protocol.encode(document, encoded);
        const decoded = workflows.decodeCompletionDocument(allocator, bytes, .{});
        if (count > limit) {
            try std.testing.expectError(error.InvalidWorkflowDocument, decoded);
        } else {
            const parsed = try decoded;
            parsed.deinit();
        }
    }
}
