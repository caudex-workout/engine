//! Portable, stateless facade for the same operations available to Zig hosts.
//! A request owns no history cursor. The host supplies the window membership.
const goals_policy = @import("programs/goals.zig");
const profile = @import("athlete_profile.zig");
const std = @import("std");
const adaptation = @import("adaptation.zig");
const capability = @import("capability.zig");
const volume = @import("volume.zig");
const recovery = @import("recovery.zig");
const composer = @import("session_composer.zig");
const planning = @import("planning/problem.zig");
const training = @import("training.zig");
const hypertrophy = @import("programs/hypertrophy.zig");
const canonical = @import("canonical.zig");

pub const ObservationRequest = struct {
    as_of: training.Timestamp,
    catalog: training.ExerciseCatalog,
    history: training.HistorySnapshot = .{},
    prescribed: []const volume.PrescribedWorkout = &.{},
    observations: []const recovery.Observation = &.{},
    targets: []const volume.Target = &.{},
    scope: volume.Scope = .all_history,
    credit_policy: volume.CreditPolicy = volume.CreditPolicy.firstParty(),
    recovery_policy: recovery.Policy = recovery.Policy.firstParty(),
};

pub const Observed = struct { volume: volume.State, recovery: recovery.State };
/// Hosts supply causal labels that raw set completion cannot establish.
pub const ExposureRef = struct {
    sequence: u32,
    window: u32,
    workout_id: training.Id,
    prescription_id: ?training.Id = null,
    occurrence_id: ?training.Id = null,
    performance: adaptation.Performance = .unknown,
    evaluation: ?canonical.ExerciseEvaluation = null,
    attribution: adaptation.Attribution = .unknown,
    feedback: []const adaptation.Feedback = &.{},
};
pub const PrepareRequest = struct {
    snapshot: ObservationRequest,
    instance_id: training.Id,
    muscle_id: training.Id,
    window: u32,
    config: adaptation.Config = .{},
    state: ?adaptation.State = null,
    exposures: []const ExposureRef,
};
pub const ComposeRequest = struct {
    /// Outside-window history informs readiness and progression only.
    prior_history: training.HistorySnapshot = .{},
    origin: hypertrophy.Origin,
    window: u32,
    slots: []const planning.Slot,
    snapshot: ObservationRequest,
    accepted: []const adaptation.State = &.{},
    constraints: planning.SessionConstraints = .{},
    durations: []const hypertrophy.CandidateDurationEstimate = &.{},
    priorities: []const hypertrophy.MusclePriority = &.{},
    readiness_policy: composer.RecoveryCompositionPolicy = .{},
    budget: ?composer.SetBudget = null,
    goals: ?profile.GoalSet = null,
    goal_sources: ?profile.GoalSources = null,
    goal_managed_slots: []const planning.Id = &.{},
    options: planning.SolveOptions = .{},
};
pub const Request = struct {
    version: u32,
    operation: union(enum) {
        observe: ObservationRequest,
        prepare: PrepareRequest,
        evaluate: adaptation.Inputs,
        resolve: struct { inputs: adaptation.Inputs, proposal: adaptation.Proposal, choice: adaptation.Choice },
        compose: ComposeRequest,
        estimate: capability.Request,
    },
};
pub const Session = struct {
    goal_intent: ?goals_policy.Intent = null,
    constrained: bool,
    plan: planning.ResolvedSessionPlan,
    prescription: canonical.SessionRecommendation,
    explanations: []const canonical.Explanation,
    realization: ?composer.Realization,
    volume: volume.State,
    recovery: recovery.State,
};
pub const Result = union(enum) {
    observed: Observed,
    prepared: adaptation.Inputs,
    proposal: adaptation.Proposal,
    accepted: adaptation.State,
    session: Session,
    goal_conflict: goals_policy.Conflict,
    volume_conflict: composer.VolumeConflict,
    unsatisfiable: planning.InfeasiblePlan,
    search_exhausted: planning.SearchExhausted,
    capability: capability.Estimate,
    invalid: []const u8,
};
pub const Response = struct { version: u32 = 1, result: Result };

/// The input type graph is finite and nonrecursive. Check primitives before
/// using time arithmetic or accepting an unvalidated JSON representation.
fn validate(value: anytype) error{InvalidInput}!void {
    const T = @TypeOf(value);
    if (T == training.Timestamp or T == training.Id) {
        _ = T.parse(value.bytes) catch return error.InvalidInput;
        return;
    }
    if (T == training.Decimal and value.scale > training.Decimal.max_scale) return error.InvalidInput;
    switch (@typeInfo(T)) {
        .@"struct" => |s| inline for (s.fields) |field| try validate(@field(value, field.name)),
        .@"union" => switch (value) {
            inline else => |payload| try validate(payload),
        },
        .optional => if (value) |item| try validate(item),
        .pointer => |p| if (p.child != u8) {
            if (value.len > 4096) return error.InvalidInput;
            for (value) |item| try validate(item);
        } else if (value.len > 4096) return error.InvalidInput,
        .array => for (value) |item| try validate(item),
        .int => if (value > 9007199254740991 or value < -9007199254740991) return error.InvalidInput,
        else => {},
    }
}

fn observe(arena: std.mem.Allocator, input: ObservationRequest) !Observed {
    if (input.catalog.exercises.len > 512 or input.history.workouts.len > 256 or input.prescribed.len > 256 or input.targets.len > volume.max_muscles) return error.InvalidSnapshot;
    var issues: [1]training.ValidationIssue = undefined;
    if ((try training.validate(input.catalog, input.history, &issues)).len != 0) return error.InvalidSnapshot;
    for (input.history.workouts, 0..) |workout, index| {
        if (workout.started_at.unixSeconds() > workout.completed_at.unixSeconds() or workout.completed_at.unixSeconds() > input.as_of.unixSeconds()) return error.InvalidSnapshot;
        for (input.history.workouts[0..index]) |prior| if (prior.id.eql(workout.id)) return error.DuplicateWorkout;
    }
    for (input.prescribed, 0..) |workout, index| {
        for (input.prescribed[0..index]) |prior| if (prior.id.eql(workout.id)) return error.DuplicateWorkout;
    }
    const accounting = try volume.calculate(arena, .{
        .catalog = input.catalog,
        .history = input.history,
        .targets = input.targets,
        .prescribed_workouts = input.prescribed,
        .policy = input.credit_policy,
        .scope = input.scope,
    });
    const readiness = try recovery.evaluate(arena, .{
        .catalog = input.catalog,
        .history = input.history,
        .as_of = input.as_of,
        .volume_state = accounting.state,
        .observations = input.observations,
        .policy = input.recovery_policy,
    });
    return .{ .volume = accounting.state, .recovery = readiness.state };
}

fn prepare(arena: std.mem.Allocator, input: PrepareRequest) !adaptation.Inputs {
    if (input.exposures.len > adaptation.max_exposures or input.snapshot.scope != .all_history) return error.InvalidSnapshot;
    const snapshot = input.snapshot;
    const observed = try observe(arena, snapshot);
    const target = (observed.volume.find(input.muscle_id) orelse return error.UnknownTarget).target orelse return error.UnknownTarget;
    const readiness = adaptation.fromRecovery(observed.recovery, input.muscle_id);
    const exposures = try arena.alloc(adaptation.Exposure, input.exposures.len);
    for (input.exposures, exposures, 0..) |ref, *exposure, index| {
        const completed = for (snapshot.history.workouts) |*item| {
            if (item.id.eql(ref.workout_id)) break item;
        } else return error.MissingWorkout;
        const prescription_id = ref.prescription_id orelse ref.workout_id;
        for (input.exposures[0..index]) |prior| {
            if ((prior.prescription_id orelse prior.workout_id).eql(prescription_id)) return error.DuplicatePrescription;
        }
        const prescription = for (snapshot.prescribed) |*item| {
            if (item.id.eql(prescription_id)) break item;
        } else return error.MissingPrescription;
        const one = try volume.calculate(arena, .{
            .catalog = snapshot.catalog,
            .history = .{ .workouts = completed[0..1] },
            .prescribed_workouts = prescription[0..1],
            .policy = snapshot.credit_policy,
        });
        var split: adaptation.CreditSplit = .{};
        for (one.state.contributions) |row| {
            if (row.phase != .completed or !row.muscle_id.eql(input.muscle_id)) continue;
            if (row.role == .primary) split.direct += row.credit else split.indirect += row.credit;
        }
        if (ref.feedback.len > adaptation.max_feedback_per_exposure) return error.TooMuchEvidence;
        for (ref.feedback) |report| {
            const id = report.exercise_id orelse continue;
            for (completed.exercises) |exercise| {
                if (exercise.exercise_id.eql(id)) break;
            } else return error.UnrelatedFeedback;
        }
        const performance = if (ref.evaluation) |evaluation| blk: {
            if (ref.performance != .unknown) return error.AmbiguousPerformance;
            for (completed.exercises) |exercise| {
                if (!std.mem.eql(u8, exercise.exercise_id.bytes, evaluation.exerciseId)) continue;
                const entry = snapshot.catalog.find(exercise.exercise_id) orelse return error.MissingExercise;
                for (entry.muscle_contributions) |role| {
                    if (role.muscle_id.eql(input.muscle_id)) break;
                } else return error.UnrelatedEvaluation;
                break;
            } else return error.UnrelatedEvaluation;
            break :blk adaptation.fromEvaluation(evaluation);
        } else ref.performance;
        exposure.* = .{
            .sequence = ref.sequence,
            .window = ref.window,
            .workout_id = ref.workout_id,
            .occurrence_id = ref.occurrence_id,
            .completed_at = completed.completed_at,
            .completed_split = split,
            .volume = (one.state.find(input.muscle_id) orelse return error.UnrelatedWorkout).*,
            .performance = performance,
            .attribution = ref.attribution,
            .feedback = ref.feedback,
        };
    }
    const inputs: adaptation.Inputs = .{
        .source = .{
            .credit_id = observed.volume.policy_id,
            .credit_version = observed.volume.policy_version,
            .recovery_id = observed.recovery.policy_id,
            .recovery_version = observed.recovery.policy_version,
        },
        .instance_id = input.instance_id,
        .window = input.window,
        .target = target,
        .state = input.state,
        .config = input.config,
        .exposures = exposures,
        .as_of = snapshot.as_of,
        .local = readiness.local,
        .systemic = readiness.systemic,
    };
    _ = try adaptation.project(inputs);
    return inputs;
}

// Validate actual sets after readiness, progression and volume adjustment.
fn checkGoals(intent: *goals_policy.Intent, session: *const composer.OwnedSession) ?goals_policy.Conflict {
    intent.optional_work_trimmed = session.plan.omitted_slots.len != 0;
    if (intent.effective_target_minutes) |target| {
        intent.time_outcome = if (session.plan.metrics.estimated_duration_minutes) |duration|
            if (duration <= target) .met else .exceeded
        else
            .unknown;
    }
    for (intent.decisions) |decision| {
        for (session.plan.slots, session.prescription.recommendation.exercises) |slot, exercise| {
            if (!slot.slot_id.eql(decision.slot_id)) continue;
            if (exercise.sets.len < decision.minimum_sets or exercise.sets.len > decision.maximum_sets)
                return .{ .code = .prescription_bounds, .slot_id = slot.slot_id };
            break;
        } else if (decision.required) return .{ .code = .prescription_bounds, .slot_id = decision.slot_id };
    }
    return null;
}

fn compose(arena: std.mem.Allocator, request: ComposeRequest) !Result {
    var input = request;
    var intent: ?goals_policy.Intent = null;
    if (input.goals) |goals| {
        switch (try goals_policy.resolve(arena, goals, input.goal_sources, input.slots, input.constraints, input.goal_managed_slots)) {
            .conflict => |v| return .{ .goal_conflict = v },
            .resolved => |v| {
                input.slots = v.slots;
                input.constraints = v.constraints;
                if (input.budget) |*budget| {
                    if (!budget.valid()) return .{ .invalid = "InvalidSetBudget" };
                    for (v.intent.decisions, v.slots) |r, slot| {
                        if (!r.slot_id.eql(budget.slot_id)) continue;
                        const low = @max(budget.minimum_sets, r.minimum_sets);
                        const high = @min(budget.maximum_sets, r.maximum_sets);
                        if (slot.progression.method == .policy) {
                            const lane = slot.progression.method.policy;
                            const count = @import("progression/policy.zig").setCount(lane.config, lane.state);
                            if (count < low) return .{ .goal_conflict = .{
                                .code = .incompatible_sets,
                                .slot_id = budget.slot_id,
                            } };
                        }
                        if (low > high) return .{ .goal_conflict = .{
                            .code = .incompatible_sets,
                            .slot_id = budget.slot_id,
                        } };
                        budget.minimum_sets = @intCast(low);
                        budget.maximum_sets = @intCast(high);
                    }
                }
                intent = v.intent;
            },
        }
    } else if (input.goal_sources != null or input.goal_managed_slots.len != 0) return error.MissingGoals;
    var snapshot = input.snapshot;
    if (snapshot.targets.len > volume.max_muscles) return error.TooManyVolumeTargets;
    const policy = try hypertrophy.resolveVolumeTargets(.{
        .volume_targets = snapshot.targets,
        .volume_policy = snapshot.credit_policy,
        .duration_estimates = input.durations,
        .muscle_priorities = input.priorities,
    }, input.origin.instance_id, input.window, snapshot.as_of, snapshot.recovery_policy, input.accepted, try arena.alloc(volume.Target, snapshot.targets.len));
    snapshot.targets = policy.volume_targets;
    switch (snapshot.scope) {
        .all_history => {},
        .interval => return error.InvalidScope,
        .program_window => |w| if (w.microcycle_index != input.window or !w.instance_id.eql(input.origin.instance_id) or !w.block_id.eql(input.origin.block_id)) return error.InvalidScope,
    }
    snapshot.scope = .{ .program_window = .{ .instance_id = input.origin.instance_id, .block_id = input.origin.block_id, .microcycle_index = input.window } };
    var facts = try observe(arena, snapshot);
    if (input.prior_history.workouts.len != 0) {
        if (input.prior_history.workouts.len + snapshot.history.workouts.len > 256) return error.InvalidSnapshot;
        snapshot.history.workouts = try std.mem.concat(arena, training.CompletedWorkout, &.{ input.prior_history.workouts, snapshot.history.workouts });
        snapshot.scope = .all_history;
        facts.recovery = (try observe(arena, snapshot)).recovery;
    }
    const origin = input.origin;
    const output = try composer.composeWithEvidence(arena, .{
        .definition_id = origin.definition_id,
        .definition_version = origin.definition_version,
        .definition_fingerprint = origin.definition_fingerprint,
        .instance_id = origin.instance_id,
        .occurrence_id = origin.occurrence_id,
        .block_id = origin.block_id,
        .role_id = origin.role_id,
        .planning_state_revision = origin.planning_state_revision,
        .phase = origin.phase,
        .volume_targets = policy.volume_targets,
        .strategy = .adaptive_hypertrophy,
        .slots = input.slots,
    }, .{ .catalog = snapshot.catalog, .as_of = snapshot.as_of, .constraints = input.constraints }, policy, input.options, snapshot.history, .{
        .current_volume = facts.volume,
        .readiness = facts.recovery,
        .recovery_policy = input.readiness_policy,
        .budget = input.budget,
    });
    return switch (output) {
        .volume_conflict => |v| .{ .volume_conflict = v },
        .volume_policy_mismatch => error.VolumePolicyMismatch,
        .composition => |result| switch (result) {
            .successful, .constrained => |s| blk: {
                if (intent) |*resolved| {
                    if (checkGoals(resolved, &s)) |failure| return .{ .goal_conflict = failure };
                }
                break :blk .{ .session = .{
                    .goal_intent = intent,
                    .plan = s.plan,
                    .constrained = result == .constrained,
                    .prescription = s.prescription.recommendation,
                    .explanations = s.prescription.explanations,
                    .realization = s.realization,
                    .volume = facts.volume,
                    .recovery = facts.recovery,
                } };
            },
            .invalid => |v| .{ .invalid = v.code },
            .unsatisfiable => |v| .{ .unsatisfiable = v.failure },
            .search_exhausted => |v| .{ .search_exhausted = v.failure },
        },
    };
}

/// All returned slices borrow the request or live in the caller's arena.
/// Discard that arena as a unit after consuming the result.
pub fn execute(arena: *std.heap.ArenaAllocator, request: Request) !Result {
    if (request.version != 1) return error.UnsupportedVersion;
    try validate(request.operation);
    return switch (request.operation) {
        .evaluate => |input| .{ .proposal = try adaptation.evaluate(input) },
        .resolve => |input| .{ .accepted = try adaptation.resolve(input.inputs, input.proposal, input.choice) },
        .prepare => |input| .{ .prepared = try prepare(arena.allocator(), input) },
        .observe => |input| .{ .observed = try observe(arena.allocator(), input) },
        .compose => |input| try compose(arena.allocator(), input),
        .estimate => |input| .{ .capability = try capability.estimate(arena.allocator(), input) },
    };
}

pub const max_bytes = 1024 * 1024;
pub const Error = error{ InvalidInput, OutOfMemory, OutputLimitReached };

/// Caller owns the returned JSON bytes.
pub fn run(allocator: std.mem.Allocator, bytes: []const u8) Error![]u8 {
    if (bytes.len == 0 or bytes.len > max_bytes) return error.InvalidInput;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const decoded = @import("canonical_json.zig").decodeValue(Request, allocator, bytes, .{ .max_string_bytes = 4096, .max_collection_items = 100_000 }) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => error.InvalidInput,
    };
    defer decoded.deinit();
    const result = execute(&arena, decoded.value) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => Result{ .invalid = @errorName(err) },
    };
    var writer = std.Io.Writer.fixed(try arena.allocator().alloc(u8, max_bytes));
    std.json.Stringify.value(Response{ .result = result }, .{}, &writer) catch return error.OutputLimitReached;
    return allocator.dupe(u8, writer.buffered());
}

test "unprescribed extra workout contributes once to the accepted window on replay" {
    const testing = std.testing;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const back = try training.Id.parse("back");
    const row = training.Exercise{
        .id = try .parse("row"),
        .muscle_contributions = &.{.{ .muscle_id = back, .role = .primary }},
    };
    const extra = training.CompletedWorkout{
        .id = try .parse("extra"),
        .started_at = try .parse("2026-08-05T10:00:00Z"),
        .completed_at = try .parse("2026-08-05T10:30:00Z"),
        .exercises = &.{.{
            .exercise_id = row.id,
            .sets = &.{.{
                .id = try .parse("extra-set"),
                .kind = try .parse("working"),
                .actual_metrics = &.{},
                .status = .completed,
            }},
        }},
    };
    var snapshot = ObservationRequest{
        .as_of = try .parse("2026-08-05T11:00:00Z"),
        .catalog = .{ .exercises = &.{row} },
        .history = .{ .workouts = &.{extra} },
        .scope = .{ .program_window = .{
            .instance_id = try .parse("instance"),
            .block_id = try .parse("block"),
            .microcycle_index = 2,
        } },
    };
    for (0..2) |_| {
        const result = try execute(&arena, .{ .version = 1, .operation = .{ .observe = snapshot } });
        const facts = result.observed;
        const totals = facts.volume.find(back).?;
        try testing.expectEqual(volume.units_per_set, totals.completed_credit);
        try testing.expectEqual(0, totals.prescribed_credit);
        try testing.expectEqual(1, totals.exposure_count);
        try testing.expectEqual(1, facts.volume.contributions.len);
        try testing.expect(facts.volume.contributions[0].workout_id.eql(extra.id));
        try testing.expectEqual(2, facts.volume.scope.program_window.microcycle_index);
        const local = facts.recovery.find(back).?;
        try testing.expectEqualStrings(extra.completed_at.bytes, local.last_meaningful_exposure.?.bytes);
        try testing.expect(local.recent_training_stress > 0);
    }

    // Ten days later the same rotation window still contains the work, but the
    // default seven-day recovery evidence window has expired.
    snapshot.as_of = try .parse("2026-08-15T11:00:00Z");
    const later = try execute(&arena, .{ .version = 1, .operation = .{ .observe = snapshot } });
    try testing.expectEqual(2, later.observed.volume.scope.program_window.microcycle_index);
    try testing.expectEqual(volume.units_per_set, later.observed.volume.find(back).?.completed_credit);
    try testing.expectEqual(.unknown, later.observed.recovery.find(back).?.status);

    snapshot.history.workouts = &.{ extra, extra };
    try testing.expectError(error.DuplicateWorkout, execute(&arena, .{
        .version = 1,
        .operation = .{ .observe = snapshot },
    }));
}

test "same athlete receives different goal prescriptions and retains practice and maintenance" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const id = training.Id.parse;
    const squat = try id("squat");
    const arms = try id("arms");
    const method = @import("progression/root.zig").Method{ .policy = .{ .config = .{
        .family = .rep_target,
        .initialLoad = .{ .amount = "40", .unit = "kg" },
        .loadIncrement = .{ .amount = "2", .unit = "kg" },
    } } };
    var request = ComposeRequest{
        .origin = .{
            .definition_id = try id("program"),
            .definition_version = 1,
            .definition_fingerprint = "fixture",
            .instance_id = try id("same-athlete"),
            .occurrence_id = try id("today"),
            .block_id = try id("block"),
            .role_id = try id("full"),
            .planning_state_revision = 1,
        },
        .window = 1,
        .slots = &.{
            .{ .id = squat, .selection = .{ .fixed = squat }, .progression = .{ .state_id = squat, .method = method } },
            .{ .id = arms, .presence = .optional, .selection = .{ .fixed = arms }, .progression = .{ .state_id = arms, .method = method } },
        },
        .snapshot = .{ .as_of = try training.Timestamp.parse("2026-01-01T12:00:00Z"), .catalog = .{ .exercises = &.{ .{ .id = squat }, .{ .id = arms } } } },
        .goal_managed_slots = &.{ squat, arms },
        .goals = .{ .primary = .{ .family = .hypertrophy }, .requirements = &.{
            .{ .slot_id = "squat", .kind = .priority },
        } },
    };
    const growth = (try compose(arena.allocator(), request)).session;
    try t.expectEqual(5, growth.prescription.exercises[0].sets.len);
    try t.expectEqual(4, growth.prescription.exercises[1].sets.len);
    try t.expectEqual(10, growth.plan.slots[0].progression.method.policy.config.target);
    request.goals = .{ .primary = .{ .family = .powerlifting_practice }, .requirements = &.{
        .{ .slot_id = "squat", .kind = .practice, .exercise_id = "squat" },
        .{ .slot_id = "arms", .kind = .maintenance, .minimum_sets = 2 },
    } };
    const practice = (try compose(arena.allocator(), request)).session;
    for (practice.plan.slots, practice.prescription.exercises) |slot, exercise| {
        if (slot.slot_id.eql(squat)) {
            try t.expectEqual(3, slot.progression.method.policy.config.target);
            try t.expectEqual(5, exercise.sets.len);
        } else try t.expectEqual(2, exercise.sets.len);
    }
    try t.expectEqual(2, practice.plan.workload.required_slot_count);
    request.constraints.maximum_exercises = 1;
    try t.expectEqual(.mandatory_capacity, (try compose(arena.allocator(), request)).goal_conflict.code);
    request.constraints = .{};
    request.goal_managed_slots = &.{squat};
    try t.expectEqual(.prescription_bounds, (try compose(arena.allocator(), request)).goal_conflict.code);
}
