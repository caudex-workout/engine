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

test "uneven circuit references execute each set once and match projected credit" {
    const execution = caudex.session_composer.execution;
    const working: caudex.canonical.SetRecommendation = .{ .kind = "working", .targetMetrics = &.{
        .{ .code = "repetitions", .value = .{ .amount = "8", .unit = "count" } },
    } };
    var result = recommendation;
    result.recommendation = .{ .exercises = &.{
        .{ .exerciseId = "press", .sets = &.{ working, working } },
        .{ .exerciseId = "row", .sets = &.{working} },
        .{ .exerciseId = "squat", .sets = &.{ working, working, working } },
    } };
    const group_id: tracking.Id = try .parse("rounds");
    const groups = [_]execution.Group{.{ .first = 0, .count = 3, .id = group_id, .kind = .circuit }};
    const prescription = result.recommendation orelse return error.MissingRecommendation;
    var blocked = try execution.build(std.testing.allocator, prescription, .{
        .exercises = &.{ .{}, .{ .availability = .unavailable }, .{} },
        .groups = &groups,
    });
    defer blocked.deinit();
    try std.testing.expectEqual(1, (blocked.plan.conflict orelse return error.MissingConflict).unavailable_station);
    var owned = try execution.build(std.testing.allocator, prescription, .{
        .exercises = &.{ .{}, .{}, .{} },
        .groups = &groups,
    });
    defer owned.deinit();
    const movements = [_]caudex.canonical.Exercise{ .{ .id = "press" }, .{ .id = "row" }, .{ .id = "squat" } };
    const input: workflows.RecommendationInstantiation = .{
        .scope = scope,
        .created_at = timestamp,
        .accepted_recommendation_id = try .parse("accepted"),
        .ids = .{
            .workout_id = try .parse("circuit"),
            .membership_ids = &.{ try .parse("a"), try .parse("b"), try .parse("c") },
            .set_ids = &.{ try .parse("a1"), try .parse("a2"), try .parse("b1"), try .parse("c1"), try .parse("c2"), try .parse("c3") },
        },
    };
    var exercises: [3]tracking.ExerciseMembership = undefined;
    var sets: [6]tracking.TrackedSet = undefined;
    var prescribed: [3]tracking.PrescribedExercise = undefined;
    var targets: [6]tracking.PrescribedSet = undefined;
    var metrics: [6]tracking.Metric = undefined;
    var issues: [1]tracking.Issue = undefined;
    var refs: [6]workflows.ExecutionReference = undefined;
    const buffers = storage(&exercises, &sets, &prescribed, &targets, &metrics);
    try std.testing.expectError(error.SetBufferTooSmall, workflows.instantiateExecution(result, owned.plan, &movements, input, buffers, refs[0..5], &issues));
    const unavailable = try workflows.instantiateExecution(result, blocked.plan, &movements, input, buffers, &refs, &issues);
    try std.testing.expectEqualStrings(workflows.issue_codes.invalid_recommendation, unavailable.rejected[0].code);
    const mismatch = try workflows.instantiateExecution(recommendation, owned.plan, &movements, input, buffers, &refs, &issues);
    try std.testing.expectEqualStrings(workflows.issue_codes.invalid_recommendation, mismatch.rejected[0].code);
    var malformed = owned.plan;
    var steps: [6]execution.Step = undefined;
    @memcpy(&steps, owned.plan.steps);
    steps[1] = steps[0];
    malformed.steps = &steps;
    const duplicate = try workflows.instantiateExecution(result, malformed, &movements, input, buffers, &refs, &issues);
    try std.testing.expectEqualStrings(workflows.issue_codes.invalid_recommendation, duplicate.rejected[0].code);
    var workout = (try workflows.instantiateExecution(result, owned.plan, &movements, input, buffers, &refs, &issues)).accepted;
    try std.testing.expectEqualStrings("result-fingerprint", workout.provenance.?.recommendation.result_fingerprint);
    var revisions: [6][3]tracking.ExerciseMembership = undefined;
    var revised_sets: [6][3]tracking.TrackedSet = undefined;
    for (refs, [_][]const u8{ "a1", "b1", "c1", "a2", "c2", "c3" }, 0..) |ref, expected, i| {
        try std.testing.expectEqualStrings(expected, ref.set_id.bytes);
        workout = (try tracking.completeSet(.{ .workouts = &.{workout} }, .{
            .metadata = .{ .command_id = ref.set_id, .occurred_at = timestamp },
            .scope = scope,
            .workout_id = workout.id,
            .expected_revision = workout.revision,
            .membership_id = ref.membership_id,
            .set_id = ref.set_id,
            .actual_metrics = metrics[0..1],
            .status = .completed,
            .completed_at = timestamp,
        }, &revisions[i], &revised_sets[i], &issues)).accepted.workout;
    }
    workout = (try tracking.endWorkout(.{ .workouts = &.{workout} }, .{ .complete = .{
        .metadata = .{ .command_id = try .parse("finish"), .occurred_at = timestamp },
        .scope = scope,
        .workout_id = workout.id,
        .expected_revision = workout.revision,
        .completed_at = timestamp,
    } }, &issues)).accepted.workout;
    var movements_for_history: [3]caudex.training.Exercise = undefined;
    for (workout.exercises, workout.prescription, &movements_for_history) |member, original, *movement| {
        for (member.sets, original.sets) |set, target| {
            try std.testing.expect(set.id.eql(target.set_id));
            try std.testing.expectEqual(.completed, set.status);
            try std.testing.expectEqual(.circuit, set.group.?.kind);
            try std.testing.expect(set.group.?.id.eql(group_id));
        }
        movement.* = .{ .id = member.exercise_id, .muscle_contributions = &.{} };
    }
    movements_for_history[0].muscle_contributions = &.{.{ .muscle_id = try .parse("chest"), .role = .primary }};
    movements_for_history[1].muscle_contributions = &.{.{ .muscle_id = try .parse("back"), .role = .primary }};
    movements_for_history[2].muscle_contributions = &.{.{ .muscle_id = try .parse("quads"), .role = .primary }};
    const history_catalog: caudex.training.ExerciseCatalog = .{ .exercises = &movements_for_history };
    var history_exercises: [3]caudex.training.CompletedExercise = undefined;
    var history_sets: [6]caudex.training.CompletedSet = undefined;
    const history = try workflows.completeForHistory(workout, history_catalog, &history_exercises, &history_sets, &issues);
    const policy = caudex.volume.CreditPolicy.firstParty();
    var actual = try caudex.volume.calculate(std.testing.allocator, .{
        .catalog = history_catalog,
        .history = .{ .workouts = &.{history.accepted} },
        .policy = policy,
    });
    defer actual.deinit();
    var projected = try owned.plan.project(std.testing.allocator, history_catalog, policy);
    defer projected.deinit();
    try std.testing.expectEqual(3, projected.muscles.len);
    for (projected.muscles) |impact| {
        try std.testing.expectEqual(impact.credit, actual.state.find(impact.muscle_id).?.completed_credit);
    }
}

test "execution preserves generated ramp targets and host IDs around optional memberships" {
    const prescription = recommendation.recommendation orelse return error.MissingRecommendation;
    var owned = try caudex.session_composer.execution.build(std.testing.allocator, prescription, .{
        .exercises = &.{.{ .demand = .moderate }},
        .mobility = .{ .exercise_id = try .parse("reach"), .seconds = 30 },
        .cooldown = .{ .exercise_id = try .parse("walk"), .seconds = 60 },
    });
    defer owned.deinit();
    const movements = [_]caudex.canonical.Exercise{ .{ .id = "reach" }, .{ .id = "squat" }, .{ .id = "walk" } };
    var members: [3]tracking.ExerciseMembership = undefined;
    var sets: [4]tracking.TrackedSet = undefined;
    var prescribed: [3]tracking.PrescribedExercise = undefined;
    var targets: [4]tracking.PrescribedSet = undefined;
    var metrics: [5]tracking.Metric = undefined;
    var issues: [1]tracking.Issue = undefined;
    var refs: [4]workflows.ExecutionReference = undefined;
    const workout = (try workflows.instantiateExecution(recommendation, owned.plan, &movements, .{
        .scope = scope,
        .created_at = timestamp,
        .accepted_recommendation_id = try .parse("accepted"),
        .ids = .{
            .workout_id = try .parse("workout"),
            .membership_ids = &.{ try .parse("first"), try .parse("main"), try .parse("last") },
            .set_ids = &.{ try .parse("prep"), try .parse("ramp"), try .parse("work"), try .parse("end") },
        },
    }, storage(&members, &sets, &prescribed, &targets, &metrics), &refs, &issues)).accepted;
    try std.testing.expectEqualStrings("mobility", workout.exercises[0].sets[0].kind.bytes);
    try std.testing.expectEqualStrings("cooldown", workout.exercises[2].sets[0].kind.bytes);
    try std.testing.expectEqualStrings("main", refs[1].membership_id.bytes);
    try std.testing.expectEqualStrings("ramp", refs[1].set_id.bytes);
    try std.testing.expectEqualStrings("work", refs[2].set_id.bytes);
    const main = workout.prescription[1].sets;
    try std.testing.expectEqualStrings("warmup", main[0].kind.bytes);
    try std.testing.expectEqualStrings("working", main[1].kind.bytes);
    try std.testing.expectEqual(.lb, main[0].target_metrics[1].value.unit);
    try std.testing.expectEqual(18500, main[1].target_metrics[0].value.value.mantissa);
}

test "conditioning template logs interrupted third effort without filling missing observations" {
    const cardio = caudex.session_composer.conditioning;
    const work: cardio.Phase = .{ .kind = .work, .target = .{
        .seconds = 240,
        .meters = 1000,
        .seconds_per_km = 240,
        .watts = 220,
        .zone = .{ .min_bpm = 140, .max_bpm = 155 },
    } };
    const request: cardio.Prescription = .{
        .work = work.target,
        .repetitions = 4,
        .recovery = .{ .seconds = 180 },
    };
    var phases: [7]cardio.Phase = undefined;
    _ = try request.expand(&phases);
    const ids = [_]tracking.Id{
        try .parse("w1"), try .parse("r1"), try .parse("w2"), try .parse("r2"),
        try .parse("w3"), try .parse("r3"), try .parse("w4"),
    };
    var template_sets: [7]workflows.TemplateSet = undefined;
    var targets: [27]tracking.Metric = undefined;
    try std.testing.expectError(error.MetricBufferTooSmall, workflows.conditioningTemplateSets(
        &phases,
        &template_sets,
        targets[0..26],
    ));
    const prescription = try workflows.conditioningTemplateSets(&phases, &template_sets, &targets);
    try std.testing.expectEqualStrings("pace_seconds_per_km", prescription[0].target_metrics[2].code.bytes);
    try std.testing.expectEqualStrings("zone_max_bpm", prescription[0].target_metrics[5].code.bytes);
    const portable = try workflows.decodeTemplateDocument(std.testing.allocator, assets.ride, .{});
    defer portable.deinit();
    var decoded_exercises: [1]workflows.TemplateExercise = undefined;
    var decoded_sets: [7]workflows.TemplateSet = undefined;
    var decoded_metrics: [27]tracking.Metric = undefined;
    const template = try workflows.templateToDomain(portable.value, .{
        .exercises = &decoded_exercises,
        .sets = &decoded_sets,
        .metrics = &decoded_metrics,
        .tags = &.{},
    });
    try std.testing.expectEqualDeep(prescription, template.exercises[0].sets);
    var members: [1]tracking.ExerciseMembership = undefined;
    var sets: [7]tracking.TrackedSet = undefined;
    var prescribed: [1]tracking.PrescribedExercise = undefined;
    var original: [7]tracking.PrescribedSet = undefined;
    var issues: [1]tracking.Issue = undefined;
    var workout = (try workflows.instantiateTemplate(template, &.{.{ .id = "bike" }}, .{
        .scope = scope,
        .created_at = timestamp,
        .ids = .{
            .workout_id = try .parse("ride"),
            .membership_ids = &.{try .parse("bike-1")},
            .set_ids = &ids,
        },
    }, storage(&members, &sets, &prescribed, &original, &.{}), &issues)).accepted;

    var revised_members: [5][1]tracking.ExerciseMembership = undefined;
    var revised_sets: [5][7]tracking.TrackedSet = undefined;
    var metrics: [5][4]tracking.Metric = undefined;
    for (ids[0..5], 0..) |id, i| {
        const actual: cardio.Actual = if (i == 4)
            .{ .seconds = 81, .meters = 0, .watts = 180 }
        else
            .{ .seconds = phases[i].target.seconds, .bpm = 150 };
        workout = (try tracking.completeSet(.{ .workouts = &.{workout} }, .{
            .metadata = .{ .command_id = id, .occurred_at = timestamp },
            .scope = scope,
            .workout_id = workout.id,
            .expected_revision = workout.revision,
            .membership_id = workout.exercises[0].id,
            .set_id = id,
            .actual_metrics = try workflows.conditioningActualMetrics(actual, &metrics[i]),
            .status = if (i == 4) .partial else .completed,
            .completed_at = timestamp,
        }, &revised_members[i], &revised_sets[i], &issues)).accepted.workout;
    }
    var logs: [7]cardio.Log = undefined;
    const tracked = workout.exercises[0].sets;
    const result = try workflows.conditioningLogs(&phases, &ids, tracked, &logs);
    var assessments: [7]cardio.Assessment = undefined;
    const evaluated = try cardio.evaluate(&phases, result, &assessments);
    try std.testing.expectEqual(921, evaluated.actual_seconds);
    try std.testing.expectEqual(.unknown, evaluated.assessments[4].pace);
    try std.testing.expectEqual(.unknown, evaluated.assessments[4].zone);
    try std.testing.expectEqual(.completed, result[0].status);
    try std.testing.expectEqual(150, result[0].actual.?.bpm.?);
    try std.testing.expectEqual(.partial, result[4].status);
    try std.testing.expectEqual(81, result[4].actual.?.seconds);
    try std.testing.expectEqual(180, result[4].actual.?.watts.?);
    try std.testing.expectEqual(0, result[4].actual.?.meters.?);
    try std.testing.expectEqual(null, result[4].actual.?.bpm);
    try std.testing.expectEqual(.open, result[5].status);
    try std.testing.expectEqual(null, result[5].actual);
    try std.testing.expectEqual(240, original[4].target_metrics[0].value.value.mantissa);

    var edited = revised_sets[4];
    edited[5].status = .failed;
    try std.testing.expectEqual(.failed, (try workflows.conditioningLogs(&phases, &ids, &edited, &logs))[5].status);
    edited[5].status = .skipped;
    try std.testing.expectEqual(.skipped, (try workflows.conditioningLogs(&phases, &ids, &edited, &logs))[5].status);
    std.mem.swap(tracking.TrackedSet, &edited[0], &edited[2]);
    try std.testing.expectError(error.InvalidConditioning, workflows.conditioningLogs(&phases, &ids, &edited, &logs));
    edited = revised_sets[4];
    edited[0].target_metrics = &.{};
    try std.testing.expectError(error.InvalidConditioning, workflows.conditioningLogs(&phases, &ids, &edited, &logs));
    edited = revised_sets[4];
    edited[4].actual_metrics = &.{ metrics[4][0], metrics[4][0] };
    try std.testing.expectError(error.InvalidConditioning, workflows.conditioningLogs(&phases, &ids, &edited, &logs));
    metrics[4][0].value.unit = .min;
    try std.testing.expectError(error.InvalidConditioning, workflows.conditioningLogs(&phases, &ids, tracked, &logs));
}

test "logger search keeps the lowest matching IDs within the host scope" {
    const logger = workflows.logger;
    const entry = tracking.ManagedExercise{
        .host_scope_key = scope.host_scope_key,
        .exercise = .{ .id = "z", .name = "Press" },
        .revision = 1,
        .availability = .active,
        .updated_at = timestamp,
    };
    var entries = [_]tracking.ManagedExercise{entry} ** 5;
    entries[1].exercise = .{ .id = "b", .aliases = &.{"PRESS overhead"} };
    entries[2].exercise = .{ .id = "a", .name = "Press" };
    entries[3].availability = .archived;
    entries[3].exercise.id = "0";
    entries[4].host_scope_key = .{ .bytes = "other" };
    entries[4].exercise.id = "1";
    const snapshot = tracking.CatalogSnapshot{ .exercises = &entries };
    var query = tracking.SearchExercisesQuery{
        .host_scope_key = scope.host_scope_key,
        .text = "pre",
        .max_results = 2,
    };
    var output: [2]tracking.ManagedExercise = undefined;
    const matches = (try logger.searchExercises(snapshot, query, &output)).found;
    try std.testing.expectEqualStrings("a", matches[0].exercise.id);
    try std.testing.expectEqualStrings("b", matches[1].exercise.id);
    query.include_archived = true;
    try std.testing.expectEqualStrings("0", (try logger.searchExercises(snapshot, query, &output)).found[0].exercise.id);
    try std.testing.expectError(error.OutputBufferTooSmall, logger.searchExercises(snapshot, query, output[0..1]));
    query.max_results = 0;
    try std.testing.expect((try logger.searchExercises(snapshot, query, &output)) == .rejected);
    query.max_results = 1;
    const aliases = [_][]const u8{"a"} ** (logger.max_aliases + 1);
    for (logger.max_aliases - 1..logger.max_aliases + 1) |n| {
        entries[0].exercise.aliases = aliases[0..n];
        _ = try logger.searchExercises(snapshot, query, &output);
    }
    entries[0].exercise.aliases = &aliases;
    try std.testing.expectError(error.SnapshotLimitExceeded, logger.searchExercises(snapshot, query, &output));
}

test "saved and previous workouts isolate athletes and break equal instant ties by ID" {
    const log = workflows.logger;
    const exercise = tracking.Id{ .bytes = "squat" };
    const workout = tracking.Workout{
        .scope = scope,
        .id = .{ .bytes = "b" },
        .revision = 1,
        .status = .completed,
        .started_at = timestamp,
        .completed_at = timestamp,
        .exercises = &.{.{ .id = .{ .bytes = "m" }, .exercise_id = exercise }},
    };
    var sessions = [_]tracking.Workout{workout} ** 4;
    sessions[1].id = .{ .bytes = "a" };
    sessions[1].completed_at = try .parse("2026-08-04T13:00:00+01:00");
    sessions[2].scope.athlete_id = .{ .bytes = "another" };
    sessions[2].id = .{ .bytes = "0" };
    sessions[3].status = .active;
    sessions[3].completed_at = null;
    sessions[3].id = .{ .bytes = "1" };
    const query = tracking.LastPerformanceQuery{ .scope = scope, .exercise_id = exercise };
    try std.testing.expectEqualStrings("a", (try log.lastPerformance(&sessions, query)).found.id.bytes);
    try std.testing.expect((try log.lastPerformance(sessions[2..], query)) == .not_found);
    try std.testing.expect((try log.savedWorkout(&sessions, .{ .scope = scope, .workout_id = sessions[2].id })) == .not_found);
    try std.testing.expectEqual(.active, (try log.savedWorkout(&sessions, .{ .scope = scope, .workout_id = sessions[3].id })).found.status);
    sessions[0].completed_at = null;
    try std.testing.expectError(error.InvalidTimestamp, log.lastPerformance(&sessions, query));
}

test "template selection chooses the latest revision independently of library order" {
    const log = workflows.logger;
    const template = workflows.WorkoutTemplate{
        .id = .{ .bytes = "day" },
        .display_name = "Day",
        .revision = 1,
        .exercises = &.{},
    };
    var library = [_]workflows.WorkoutTemplate{template} ** 3;
    library[1].revision = 3;
    library[2].revision = 2;
    try std.testing.expectEqual(3, (try log.selectTemplate(&library, template.id)).?.revision);
    try std.testing.expect(try log.selectTemplate(&library, .{ .bytes = "other" }) == null);
    const large = try std.testing.allocator.alloc(workflows.WorkoutTemplate, log.max_templates + 1);
    defer std.testing.allocator.free(large);
    @memset(large, template);
    for (log.max_templates - 1..log.max_templates + 1) |n| {
        try std.testing.expect(try log.selectTemplate(large[0..n], template.id) != null);
    }
    try std.testing.expectError(error.SnapshotLimitExceeded, log.selectTemplate(large, template.id));
}
