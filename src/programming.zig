//! Deterministic program/session composition above exercise progression.
//!
//! `fixed_session` is intentionally small: the host supplies stable ordered
//! slots and this module dispatches each slot to its assigned progression
//! method. Program state and progression state are separate values. A
//! progression `state_id` identifies a program slot/lane, not an exercise;
//! therefore one exercise may safely appear in multiple slots or blocks.

const std = @import("std");
const athlete_profile = @import("athlete_profile.zig");
pub const equipment = @import("equipment.zig");
const limits = @import("bounds.zig");
const canonical = @import("canonical.zig");
const double_progression = @import("double_progression.zig");
const exercise_knowledge = @import("exercise_knowledge.zig");
const primitives = @import("primitives.zig");
const planning = @import("planning/root.zig");
const problem_builder = @import("planning/build.zig");
const progression = @import("progression/root.zig");
const rpe = @import("rpe_top_set_backoff.zig");
const training = @import("training.zig");

pub const fixed_session_id = "caudex.fixed-session";
pub const fixed_session_version = "0.1.0";
pub const fixed_session_config_version: u32 = 1;
pub const max_exercises: usize = 16;

const policy = progression.policy;
pub const Method = progression.Method;

pub const ExerciseSlot = struct {
    slot_id: primitives.Id,
    exercise_id: primitives.Id,
    state_id: primitives.Id,
    progression: Method,
};

pub const ProgramState = struct {
    schema_version: u32,
    data: std.json.Value,
};

pub const RecommendationRequest = struct {
    as_of: primitives.Timestamp,
    catalog: training.ExerciseCatalog,
    history: training.HistorySnapshot = .{},
    available_equipment_ids: []const primitives.Id = &.{},
    slots: []const ExerciseSlot,
    load_equipment: []const equipment.Binding = &.{},
    program_state: ?ProgramState = null,
};

pub const ProgressionState = union(enum) {
    policy: policy.State,
    double_progression: double_progression.State,
    rpe_top_set_backoff: rpe.State,
};

pub const StateProposal = struct {
    state_id: primitives.Id,
    method_id: []const u8,
    method_version: []const u8 = "0.1.0",
    state: ProgressionState,
};

pub const Evaluation = struct {
    exercises: []const canonical.ExerciseEvaluation,
    state_proposals: []const StateProposal,
    explanations: []const canonical.Explanation,
    next_program_state: ?ProgramState = null,
};

pub const Error = equipment.Error || error{
    EmptyProgram,
    ExerciseLimitReached,
    ExerciseNotFound,
    EquipmentUnavailable,
    IncompatibleProgression,
    DuplicateSlotId,
    DuplicateStateId,
    MissingProgressionAssignment,
    UnsupportedProgressionVersion,
    ProgressionStateMismatch,
    InvalidProgressionConfig,
    InvalidProgressionState,
    InvalidProgramState,
    RecommendationProvenanceMismatch,
    InvalidActualMetrics,
    CompletedExerciseMissing,
    DuplicateCompletedExercise,
    OutputLimitReached,
    OutOfMemory,
};

/// Arena-owned recommendation. All returned canonical slices and JSON values
/// remain valid until `deinit`; no ownership is hidden from direct Zig hosts.
pub const OwnedRecommendation = struct {
    arena: std.heap.ArenaAllocator,
    recommendation: canonical.SessionRecommendation,
    /// In exercise order, then local set order. Empty for unbound lanes.
    loads: []const []const equipment.Decision = &.{},
    explanations: []const canonical.Explanation,

    pub fn deinit(self: *OwnedRecommendation) void {
        self.arena.deinit();
        self.* = undefined;
    }
};

pub const OwnedEvaluation = struct {
    arena: std.heap.ArenaAllocator,
    evaluation: Evaluation,

    pub fn deinit(self: *OwnedEvaluation) void {
        self.arena.deinit();
        self.* = undefined;
    }
};

/// Programming-level result from the shared exercise-resolution pipeline.
/// Planning failures remain expected domain values rather than generic errors.
pub const PlannedRecommendation = struct {
    /// Borrowed planner output; valid while the supplied workspace is valid
    /// and has not been reused.
    plan: planning.ResolvedSessionPlan,
    prescription: OwnedRecommendation,
};

pub const PlannedRecommendationResult = union(enum) {
    resolved: PlannedRecommendation,
    infeasible: planning.problem.InfeasiblePlan,
    search_exhausted: planning.problem.SearchExhausted,
};

pub const PlannedRecommendationError = Error || planning.solver.SolveError ||
    planning.solver.ValidationError;
pub const PlanningSessionContext = problem_builder.SessionContext;
pub const PlanningExercisePreference = problem_builder.ExercisePreference;
pub const PlanningBuildStorage = problem_builder.Storage;
pub const buildPlanningProblem = problem_builder.build;

/// Resolves the complete session before prescribing each selected progression
/// lane. Fixed and adaptive slots therefore share exactly one planning path.
pub fn recommendPlannedSession(
    backing_allocator: std.mem.Allocator,
    problem: planning.PlanningProblem,
    options: planning.SolveOptions,
    workspace: *planning.Workspace,
    history: training.HistorySnapshot,
) PlannedRecommendationError!PlannedRecommendationResult {
    return recommendPlannedSessionWithEquipment(backing_allocator, problem, options, workspace, history, &.{});
}

pub fn recommendPlannedSessionWithEquipment(
    backing_allocator: std.mem.Allocator,
    problem: planning.PlanningProblem,
    options: planning.SolveOptions,
    workspace: *planning.Workspace,
    history: training.HistorySnapshot,
    bindings: []const equipment.Binding,
) PlannedRecommendationError!PlannedRecommendationResult {
    const solved = try planning.solve(problem, options, workspace);
    switch (solved) {
        .infeasible => |failure| return .{ .infeasible = failure },
        .search_exhausted => |failure| return .{ .search_exhausted = failure },
        .resolved => |plan| {
            try planning.validateResolvedPlan(problem, plan);
            // This temporary crossing is explicit and bounded. The progression
            // capability receives only already-selected exercises and lanes.
            const slots = backing_allocator.alloc(ExerciseSlot, plan.slots.len) catch
                return error.OutOfMemory;
            defer backing_allocator.free(slots);
            for (plan.slots, slots) |planned_slot, *slot| slot.* = .{
                .slot_id = planned_slot.slot_id,
                .exercise_id = planned_slot.exercise_id,
                .state_id = planned_slot.progression.state_id,
                .progression = planned_slot.progression.method,
            };
            // Optional omissions remove only the corresponding equipment
            // bindings. A misspelled slot must never fall back to a quantum.
            if (bindings.len > max_exercises) return error.InvalidInventory;
            var selected: [max_exercises]equipment.Binding = undefined;
            var count: usize = 0;
            for (bindings, 0..) |binding, index| {
                for (bindings[0..index]) |prior|
                    if (prior.slot_id.eql(binding.slot_id)) return error.InvalidInventory;
                const source = for (problem.slots) |slot| {
                    if (slot.id.eql(binding.slot_id)) break slot;
                } else return error.InvalidInventory;
                for (slots) |slot| {
                    if (!slot.slot_id.eql(binding.slot_id)) continue;
                    for (problem.constraints.excluded_equipment_ids) |excluded|
                        if (excluded.eql(binding.equipment_id)) return error.EquipmentUnavailable;
                    const exercise = problem.catalog.find(slot.exercise_id) orelse return error.ExerciseNotFound;
                    if (exercise.knowledge) |k| if (k.equipmentConfigurations.len != 0) {
                        const filter = planning.solver.setupFilter(problem, source);
                        for (k.equipmentConfigurations) |setup| {
                            if (filter.matches(setup) and training.containsString(setup, binding.equipment_id.bytes)) break;
                        } else return error.EquipmentUnavailable;
                    };
                    selected[count] = binding;
                    count += 1;
                    break;
                }
            }
            return .{ .resolved = .{
                .plan = plan,
                .prescription = try recommendFixedSession(backing_allocator, .{
                    .as_of = problem.as_of,
                    .catalog = problem.catalog,
                    .history = history,
                    .available_equipment_ids = problem.constraints.available_equipment_ids,
                    .slots = slots,
                    .load_equipment = selected[0..count],
                }),
            } };
        },
    }
}

pub const ReviewedSession = struct {
    report: limits.Report,
    prescription: ?canonical.SessionRecommendation = null,
    explanations: []const canonical.Explanation = &.{},
};

/// Preview any subset of proposed lane changes against the next request.
/// The caller supplies the next history snapshot and owns the whole arena.
/// A rejected change never returns a prescription or mutates accepted state.
pub fn reviewChanges(arena: *std.heap.ArenaAllocator, request: RecommendationRequest, changes: []const StateProposal, bounds_policy: limits.Policy) !ReviewedSession {
    const a = arena.allocator();
    const config = try limits.checkPolicy(a, bounds_policy);
    if (!config.valid) return .{ .report = config };
    if (request.slots.len > max_exercises or changes.len > request.slots.len) return error.ExerciseLimitReached;
    const slots = try a.dupe(ExerciseSlot, request.slots);
    for (changes, 0..) |change, i| {
        for (changes[0..i]) |prior| if (prior.state_id.eql(change.state_id)) return error.DuplicateStateId;
        for (slots) |*slot| {
            if (!slot.state_id.eql(change.state_id)) continue;
            if (!std.mem.eql(u8, slot.progression.id(), change.method_id) or !std.mem.eql(u8, change.method_version, "0.1.0")) return error.ProgressionStateMismatch;
            switch (change.state) {
                inline else => |state, tag| {
                    const lane = @field(std.meta.Tag(Method), @tagName(tag));
                    if (slot.progression != lane) return error.ProgressionStateMismatch;
                    if (tag == .policy) {
                        if (!std.mem.eql(u8, state.data.exerciseId, slot.exercise_id.bytes)) return error.ProgressionStateMismatch;
                    } else {
                        if (state.data.exercises.len > 64) return error.ExerciseLimitReached;
                        for (state.data.exercises) |row| {
                            if (std.mem.eql(u8, row.exerciseId, slot.exercise_id.bytes)) break;
                        } else return error.ProgressionStateMismatch;
                    }
                    @field(slot.progression, @tagName(tag)).state = state;
                },
            }
            break;
        } else return error.ProgressionStateMismatch;
    }
    var next = request;
    next.slots = slots;
    const candidate = try recommendFixedSession(a, next);
    const report = try limits.realized(a, bounds_policy, candidate.recommendation.exercises);
    if (!report.valid) return .{ .report = report };
    return .{ .report = report, .prescription = candidate.recommendation, .explanations = candidate.explanations };
}

const Failure = @import("diagnostics.zig").ProgrammingFailure;

pub fn recommendFixedSession(
    backing_allocator: std.mem.Allocator,
    request: RecommendationRequest,
) Error!OwnedRecommendation {
    var failure: Failure = .{};
    return recommendFixedSessionWithDiagnostics(backing_allocator, request, &failure);
}

pub fn recommendFixedSessionWithDiagnostics(
    backing_allocator: std.mem.Allocator,
    request: RecommendationRequest,
    failure: *Failure,
) Error!OwnedRecommendation {
    failure.* = .{};
    try validateRequest(request, failure);
    var arena = std.heap.ArenaAllocator.init(backing_allocator);
    errdefer arena.deinit();
    const allocator = arena.allocator();
    const exercises = allocator.alloc(canonical.ExerciseRecommendation, request.slots.len) catch return error.OutOfMemory;
    const explanations = allocator.alloc(canonical.Explanation, request.slots.len + 1) catch return error.OutOfMemory;
    const loads = try allocator.alloc([]const equipment.Decision, request.slots.len);
    @memset(loads, &.{});
    var snapshots = [_]?equipment.Snapshot{null} ** max_exercises;
    const equipped = request.load_equipment.len != 0;
    explanations[0] = .{
        .id = "program-strategy",
        .code = "program.strategy.fixed_session",
        .category = "program",
        .summary = "The fixed-session strategy preserved the supplied exercise-slot order.",
        .ruleId = "fixed-session.ordered-slots",
        .severity = .info,
    };
    for (request.slots, 0..) |slot, index| {
        errdefer failure.slot_index = index;
        const exercise = findExercise(request.catalog, slot.exercise_id) orelse return error.ExerciseNotFound;
        if (!exercise_knowledge.requiredEquipmentSatisfied(exercise.*, request.available_equipment_ids))
            return error.EquipmentUnavailable;
        if (slot.progression.compatibility(exercise.*) == .incompatible) return error.IncompatibleProgression;
        const binding = for (request.load_equipment) |item| {
            if (item.slot_id.eql(slot.slot_id)) break item;
        } else null;
        const constraint = if (binding) |item| blk: {
            if (!item.matches(exercise.*)) return error.IncompatibleProgression;
            if (exercise.knowledge) |k| if (k.equipmentConfigurations.len != 0) {
                const filter = exercise_knowledge.SetupFilter{ .available = request.available_equipment_ids, .required = &.{item.equipment_id} };
                if (filter.find(k.equipmentConfigurations) == null) return error.EquipmentUnavailable;
            };
            break :blk item.constraint;
        } else null;
        exercises[index] = switch (slot.progression) {
            .policy => |value| blk: {
                const sets = if (constraint) |grid| sets: {
                    const realized = policy.recommendWithEquipment(allocator, value.config, value.state, slot.exercise_id, grid) catch |err| return policyError(err);
                    loads[index] = realized.decisions;
                    break :sets realized.sets;
                } else policy.recommend(allocator, value.config, value.state, slot.exercise_id) catch |err| return policyError(err);
                const refs = try refsFor(allocator, index);
                for (sets) |*set| set.explanationRefs = refs;
                explanations[index + 1] = progressionExplanation(index, slot.exercise_id.bytes, "progression.policy.prescribed", "Applied the exercise policy within its working-set budget.", @tagName(value.config.family));
                break :blk .{
                    .exerciseId = slot.exercise_id.bytes,
                    .sets = sets,
                    .explanationRefs = refs,
                    .programming = .{
                        .slotId = slot.slot_id.bytes,
                        .stateId = slot.state_id.bytes,
                        .progression = resolved(policy.methodology_id),
                        .config = try jsonValue(allocator, value.config),
                        .inputState = if (value.state) |state| .{
                            .schemaVersion = state.schemaVersion,
                            .data = try jsonValue(allocator, state.data),
                        } else null,
                    },
                };
            },
            .double_progression => |value| try recommendDouble(allocator, request, slot, value, index, &explanations[index + 1], constraint, &loads[index], failure),
            .rpe_top_set_backoff => |value| try recommendRpe(allocator, request, slot, value, index, &explanations[index + 1], constraint, &loads[index], failure),
        };
        if (binding) |item| {
            if (loads[index].len == 0) return error.InvalidInventory;
            snapshots[index] = .{
                .slotId = slot.slot_id.bytes,
                .loadEquipment = item.constraint,
                .equipmentId = item.equipment_id.bytes,
            };
        }
    }
    const strategy_config = if (equipped)
        try jsonValue(allocator, .{ .bindings = snapshots[0..exercises.len] })
    else
        try jsonValue(allocator, struct {}{});
    return .{
        .arena = arena,
        .loads = loads,
        .recommendation = .{
            .exercises = exercises,
            .programming = .{
                .strategy = resolved(if (equipped) equipment.strategy_id else fixed_session_id),
                .config = strategy_config,
                .inputState = if (request.program_state) |state| .{ .schemaVersion = state.schema_version, .data = state.data } else null,
            },
        },
        .explanations = explanations,
    };
}

pub fn evaluateFixedSession(
    backing_allocator: std.mem.Allocator,
    recommendation: canonical.SessionRecommendation,
    completed: training.CompletedWorkout,
) Error!OwnedEvaluation {
    var failure: EvaluationFailure = .{};
    return evaluateFixedSessionWithDiagnostics(backing_allocator, recommendation, completed, &failure);
}

pub const EvaluationFailure = struct {
    completed_index: ?usize = null,
    prescription_index: ?usize = null,
};

pub fn evaluateFixedSessionWithDiagnostics(
    backing_allocator: std.mem.Allocator,
    recommendation: canonical.SessionRecommendation,
    completed: training.CompletedWorkout,
    failure: *EvaluationFailure,
) Error!OwnedEvaluation {
    failure.* = .{};
    const session_provenance = recommendation.programming orelse return error.RecommendationProvenanceMismatch;
    if ((!std.mem.eql(u8, session_provenance.strategy.id, fixed_session_id) and
        !std.mem.eql(u8, session_provenance.strategy.id, equipment.strategy_id)) or
        !std.mem.eql(u8, session_provenance.strategy.version, fixed_session_version))
        return error.RecommendationProvenanceMismatch;
    if (recommendation.exercises.len > max_exercises or completed.exercises.len > max_exercises) return error.ExerciseLimitReached;
    var arena = std.heap.ArenaAllocator.init(backing_allocator);
    errdefer arena.deinit();
    const allocator = arena.allocator();
    const grids = try equipment.read(allocator, recommendation);
    const evaluations = allocator.alloc(canonical.ExerciseEvaluation, completed.exercises.len) catch return error.OutOfMemory;
    const proposals = allocator.alloc(StateProposal, completed.exercises.len) catch return error.OutOfMemory;
    const explanations = allocator.alloc(canonical.Explanation, completed.exercises.len) catch return error.OutOfMemory;
    for (completed.exercises, 0..) |completed_exercise, completed_index| {
        errdefer failure.completed_index = completed_index;
        var occurrence: usize = 0;
        for (completed.exercises[0..completed_index]) |prior| {
            if (prior.exercise_id.eql(completed_exercise.exercise_id)) occurrence += 1;
        }
        const position = findPrescriptionOccurrence(recommendation, completed_exercise.exercise_id, occurrence) orelse return error.CompletedExerciseMissing;
        errdefer failure.prescription_index = position;
        const provenance = recommendation.exercises[position].programming orelse return error.RecommendationProvenanceMismatch;
        const constraint = if (grids.len == 0) null else grids[position];
        const one_exercise = training.CompletedWorkout{
            .id = completed.id,
            .started_at = completed.started_at,
            .completed_at = completed.completed_at,
            .exercises = completed.exercises[completed_index .. completed_index + 1],
        };
        if (std.mem.eql(u8, provenance.progression.id, double_progression.methodology_id)) {
            try evaluateDouble(allocator, provenance, constraint, one_exercise, completed_index, &evaluations[completed_index], &proposals[completed_index], &explanations[completed_index]);
        } else if (std.mem.eql(u8, provenance.progression.id, rpe.methodology_id)) {
            try evaluateRpe(allocator, provenance, one_exercise, completed_index, &evaluations[completed_index], &proposals[completed_index], &explanations[completed_index]);
        } else if (std.mem.eql(u8, provenance.progression.id, policy.methodology_id)) {
            try evaluatePolicy(allocator, provenance, constraint, completed_exercise, completed_index, &evaluations[completed_index], &proposals[completed_index], &explanations[completed_index]);
        } else return error.RecommendationProvenanceMismatch;
    }
    return .{
        .arena = arena,
        .evaluation = .{
            .exercises = evaluations,
            .state_proposals = proposals,
            .explanations = explanations,
            .next_program_state = if (session_provenance.inputState) |state| .{ .schema_version = state.schemaVersion, .data = state.data } else null,
        },
    };
}

pub fn validateLaneIdentity(prior_slots: []const ExerciseSlot, slot_id: []const u8, state_id: []const u8) error{ DuplicateSlotId, DuplicateStateId }!void {
    for (prior_slots) |prior| {
        if (std.mem.eql(u8, prior.slot_id.bytes, slot_id)) return error.DuplicateSlotId;
        if (std.mem.eql(u8, prior.state_id.bytes, state_id)) return error.DuplicateStateId;
    }
}

fn validateRequest(request: RecommendationRequest, failure: *Failure) Error!void {
    if (request.slots.len == 0) return error.EmptyProgram;
    if (request.slots.len > max_exercises) return error.ExerciseLimitReached;
    if (request.load_equipment.len > max_exercises or
        (request.load_equipment.len != 0 and request.available_equipment_ids.len > planning.solver.max_constraint_ids))
        return error.InvalidInventory;
    for (request.load_equipment, 0..) |item, i| {
        _ = primitives.Id.parse(item.slot_id.bytes) catch return error.InvalidInventory;
        _ = primitives.Id.parse(item.equipment_id.bytes) catch return error.InvalidInventory;
        for (request.load_equipment[0..i]) |prior|
            if (prior.slot_id.eql(item.slot_id)) return error.InvalidInventory;
        for (request.slots) |slot| {
            if (slot.slot_id.eql(item.slot_id)) break;
        } else return error.InvalidInventory;
        if (!equipmentAvailable(&.{item.equipment_id}, request.available_equipment_ids)) return error.EquipmentUnavailable;
    }
    if (request.program_state) |state| if (state.schema_version != 1) return error.InvalidProgramState;
    var issue_storage: [64]training.ValidationIssue = undefined;
    const issues = training.validate(request.catalog, request.history, &issue_storage) catch return error.OutputLimitReached;
    if (issues.len != 0) {
        failure.training_issue = issues[0];
        return error.InvalidProgressionConfig;
    }
    const as_of = primitives.Timestamp.parse(request.as_of.bytes) catch return error.InvalidProgressionConfig;
    for (request.history.workouts) |workout| {
        const completed = primitives.Timestamp.parse(workout.completed_at.bytes) catch return error.InvalidProgressionConfig;
        const started = primitives.Timestamp.parse(workout.started_at.bytes) catch return error.InvalidProgressionConfig;
        if (completed.before(started) or as_of.before(completed)) return error.InvalidProgressionConfig;
    }
    for (request.slots, 0..) |slot, index| {
        errdefer failure.slot_index = index;
        try validateLaneIdentity(request.slots[0..index], slot.slot_id.bytes, slot.state_id.bytes);
        if (findExercise(request.catalog, slot.exercise_id) == null) return error.ExerciseNotFound;
    }
}

fn recommendDouble(allocator: std.mem.Allocator, request: RecommendationRequest, slot: ExerciseSlot, value: anytype, index: usize, explanation: *canonical.Explanation, constraint: ?equipment.Constraint, loads: *[]const equipment.Decision, failure: *Failure) Error!canonical.ExerciseRecommendation {
    const prescription = if (constraint) |grid| blk: {
        const realized = double_progression.recommendExerciseWithEquipment(value.config, value.state, request.history, slot.exercise_id, grid) catch |err| return policyError(err);
        const decisions = try allocator.alloc(equipment.Decision, realized.prescription.working_sets);
        @memset(decisions, realized.decision);
        loads.* = decisions;
        break :blk realized.prescription;
    } else double_progression.recommendWithDiagnostics(value.config, value.state, request.history, slot.exercise_id, .{}, failure) catch return error.InvalidProgressionConfig;
    const sets = allocator.alloc(canonical.SetRecommendation, prescription.working_sets) catch return error.OutOfMemory;
    const metrics = allocator.alloc(canonical.Metric, prescription.working_sets * 2) catch return error.OutOfMemory;
    const refs = try refsFor(allocator, index);
    const load_amount = try formatDecimal(allocator, prescription.load.value);
    const repetitions = std.fmt.allocPrint(allocator, "{d}", .{prescription.repetitions}) catch return error.OutOfMemory;
    for (sets, 0..) |*set, set_index| {
        metrics[set_index * 2] = .{ .code = "load", .value = .{ .amount = load_amount, .unit = prescription.load.unit.code() } };
        metrics[set_index * 2 + 1] = .{ .code = "repetitions", .value = .{ .amount = repetitions, .unit = "count" } };
        set.* = .{ .kind = "working", .targetMetrics = metrics[set_index * 2 .. set_index * 2 + 2], .explanationRefs = refs };
    }
    explanation.* = progressionExplanation(index, slot.exercise_id.bytes, prescription.explanation.code, prescription.explanation.summary, prescription.explanation.rule_id);
    return .{
        .exerciseId = slot.exercise_id.bytes,
        .sets = sets,
        .explanationRefs = refs,
        .programming = .{
            .slotId = slot.slot_id.bytes,
            .stateId = slot.state_id.bytes,
            .progression = resolved(double_progression.methodology_id),
            .config = try jsonValue(allocator, value.config),
            .inputState = if (value.state) |state| .{ .schemaVersion = state.schemaVersion, .data = try jsonValue(allocator, state.data) } else null,
        },
    };
}

/// Assemble validated prescriptions in the result arena. References are borrowed
/// from the caller because each route owns its explanation identities.
pub fn assembleRpeSets(
    arena: std.mem.Allocator,
    top: rpe.TopSetRecommendation,
    backoff: rpe.BackoffPrescription,
    top_refs: []const []const u8,
    backoff_refs: []const []const u8,
) error{ OutOfMemory, OutputLimitReached }![]const canonical.SetRecommendation {
    const sets = try arena.alloc(canonical.SetRecommendation, @as(usize, backoff.set_count) + 1);
    const metrics = try arena.alloc(canonical.Metric, 5);
    metrics[0] = .{ .code = "load", .value = .{
        .amount = try formatDecimal(arena, top.load.value),
        .unit = top.load.unit.code(),
    } };
    metrics[1] = .{ .code = "repetitions", .value = .{
        .amount = try std.fmt.allocPrint(arena, "{d}", .{top.repetitions}),
        .unit = "count",
    } };
    metrics[2] = .{ .code = "rpe", .value = .{
        .amount = try formatDecimal(arena, top.target_rpe),
        .unit = "rpe",
    } };
    metrics[3] = .{ .code = "load", .value = .{
        .amount = try formatDecimal(arena, backoff.load.value),
        .unit = backoff.load.unit.code(),
    } };
    metrics[4] = .{ .code = "repetitions", .value = .{
        .amount = try std.fmt.allocPrint(arena, "{d}", .{backoff.repetitions}),
        .unit = "count",
    } };
    sets[0] = .{ .kind = "top", .targetMetrics = metrics[0..3], .explanationRefs = top_refs };
    @memset(sets[1..], .{
        .kind = "backoff",
        .targetMetrics = metrics[3..5],
        .explanationRefs = backoff_refs,
    });
    return sets;
}

fn recommendRpe(allocator: std.mem.Allocator, request: RecommendationRequest, slot: ExerciseSlot, value: anytype, index: usize, explanation: *canonical.Explanation, constraint: ?equipment.Constraint, loads: *[]const equipment.Decision, failure: *Failure) Error!canonical.ExerciseRecommendation {
    const top_result = if (constraint) |grid|
        rpe.recommendTopSetWithEquipment(value.config, value.state, request.history, slot.exercise_id, grid) catch |err| return policyError(err)
    else
        null;
    const top = if (top_result) |realized| realized.prescription else rpe.recommendWithDiagnostics(value.config, value.state, request.history, slot.exercise_id, failure) catch return error.InvalidProgressionConfig;
    const backoff = if (constraint) |grid| blk: {
        const realized = rpe.recommendBackoffsWithEquipment(value.config, top, grid) catch |err| return policyError(err);
        const decisions = try allocator.alloc(equipment.Decision, @as(usize, realized.prescription.set_count) + 1);
        decisions[0] = (top_result orelse return error.InvalidProgressionConfig).decision;
        @memset(decisions[1..], realized.decision);
        loads.* = decisions;
        break :blk realized.prescription;
    } else rpe.recommendBackoffs(value.config, top) catch return error.InvalidProgressionConfig;
    const refs = try refsFor(allocator, index);
    const sets = try assembleRpeSets(allocator, top, backoff, refs, refs);
    explanation.* = progressionExplanation(index, slot.exercise_id.bytes, top.explanation.code, top.explanation.summary, top.explanation.rule_id);
    if (top.warning) |warning| if (std.mem.eql(u8, warning.code, progression.evidence.code)) {
        explanation.* = progressionExplanation(index, slot.exercise_id.bytes, warning.code, warning.message, "rpe-top-set.suspect-actual-hold");
    };
    return .{
        .exerciseId = slot.exercise_id.bytes,
        .sets = sets,
        .explanationRefs = refs,
        .programming = .{
            .slotId = slot.slot_id.bytes,
            .stateId = slot.state_id.bytes,
            .progression = resolved(rpe.methodology_id),
            .config = try jsonValue(allocator, value.config),
            .inputState = if (value.state) |state| .{ .schemaVersion = state.schemaVersion, .data = try jsonValue(allocator, state.data) } else null,
        },
    };
}

fn policyError(err: anyerror) Error {
    return switch (err) {
        error.LoadInfeasible, error.LoadCeiling, error.LoadSearchExhausted, error.InvalidInventory, error.IncompatibleUnit, error.Overflow => @errorCast(err),
        error.OutOfMemory => error.OutOfMemory,
        error.InvalidMetric => error.InvalidActualMetrics,
        error.InvalidState => error.InvalidProgressionState,
        error.StateMismatch => error.ProgressionStateMismatch,
        else => error.InvalidProgressionConfig,
    };
}

fn evaluatePolicy(
    allocator: std.mem.Allocator,
    provenance: canonical.ExerciseProgrammingProvenance,
    constraint: ?equipment.Constraint,
    exercise: training.CompletedExercise,
    index: usize,
    evaluation: *canonical.ExerciseEvaluation,
    proposal: *StateProposal,
    explanation: *canonical.Explanation,
) Error!void {
    if (provenance.progression.configVersion != policy.config_version or
        !std.mem.eql(u8, provenance.progression.version, "0.1.0")) return error.UnsupportedProgressionVersion;
    const config = std.json.parseFromValueLeaky(policy.Config, allocator, provenance.config, .{}) catch |err|
        return if (err == error.OutOfMemory) error.OutOfMemory else error.InvalidProgressionConfig;
    const state: ?policy.State = if (provenance.inputState) |input| .{
        .schemaVersion = input.schemaVersion,
        .data = std.json.parseFromValueLeaky(policy.StateData, allocator, input.data, .{}) catch |err|
            return if (err == error.OutOfMemory) error.OutOfMemory else error.ProgressionStateMismatch,
    } else null;
    const result = if (constraint) |grid|
        policy.evaluateWithEquipment(allocator, config, state, exercise, grid) catch |err| return policyError(err)
    else
        policy.evaluate(allocator, config, state, exercise) catch |err| return policyError(err);
    const refs = try evaluationRefsFor(allocator, index);
    evaluation.* = .{
        .exerciseId = exercise.exercise_id.bytes,
        .outcome = @tagName(result.outcome),
        .explanationRefs = refs,
        .stateId = provenance.stateId,
        .progression = provenance.progression,
    };
    proposal.* = .{
        .state_id = primitives.Id.parse(provenance.stateId) catch return error.RecommendationProvenanceMismatch,
        .method_id = policy.methodology_id,
        .state = .{ .policy = result.state },
    };
    explanation.* = .{
        .id = refs[0],
        .code = result.code,
        .category = "progression",
        .summary = result.summary,
        .subject = .{ .exerciseId = exercise.exercise_id.bytes },
        .ruleId = @tagName(config.family),
        .severity = if (result.outcome == .suspect_actual) .warning else .info,
    };
}

fn evaluateDouble(allocator: std.mem.Allocator, provenance: canonical.ExerciseProgrammingProvenance, constraint: ?equipment.Constraint, workout: training.CompletedWorkout, index: usize, evaluation: *canonical.ExerciseEvaluation, proposal: *StateProposal, explanation: *canonical.Explanation) Error!void {
    if (provenance.progression.configVersion != double_progression.config_version or !std.mem.eql(u8, provenance.progression.version, "0.1.0")) return error.UnsupportedProgressionVersion;
    const config = std.json.parseFromValueLeaky(double_progression.Config, allocator, provenance.config, .{ .ignore_unknown_fields = false }) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else error.InvalidProgressionConfig;
    const state: ?double_progression.State = if (provenance.inputState) |input| .{ .schemaVersion = input.schemaVersion, .data = std.json.parseFromValueLeaky(double_progression.StateData, allocator, input.data, .{ .ignore_unknown_fields = false }) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else error.ProgressionStateMismatch } else null;
    const state_storage = allocator.alloc(double_progression.ExerciseState, 64) catch return error.OutOfMemory;
    const evaluation_storage = allocator.alloc(double_progression.ExerciseEvaluation, 1) catch return error.OutOfMemory;
    const amount_storage = allocator.alloc(u8, 2048) catch return error.OutOfMemory;
    const buffers = double_progression.EvaluationBuffers{ .state_exercises = state_storage, .exercise_evaluations = evaluation_storage, .load_amounts = amount_storage };
    const result = if (constraint) |grid|
        double_progression.evaluatePerformanceWithEquipment(config, state, &workout, buffers, grid) catch |err| return policyError(err)
    else
        double_progression.evaluatePerformance(config, state, &workout, buffers) catch return error.InvalidProgressionState;
    const refs = try evaluationRefsFor(allocator, index);
    evaluation.* = .{ .exerciseId = workout.exercises[0].exercise_id.bytes, .outcome = result.exercises[0].outcome, .explanationRefs = refs, .stateId = provenance.stateId, .progression = provenance.progression };
    proposal.* = .{ .state_id = primitives.Id.parse(provenance.stateId) catch return error.RecommendationProvenanceMismatch, .method_id = double_progression.methodology_id, .state = .{ .double_progression = result.next_state } };
    explanation.* = .{ .id = refs[0], .code = result.exercises[0].explanation.code, .category = "progression", .summary = result.exercises[0].explanation.summary, .subject = .{ .exerciseId = workout.exercises[0].exercise_id.bytes }, .ruleId = result.exercises[0].explanation.rule_id, .severity = if (std.mem.eql(u8, result.exercises[0].explanation.code, progression.evidence.code)) .warning else .info };
}

fn evaluateRpe(allocator: std.mem.Allocator, provenance: canonical.ExerciseProgrammingProvenance, workout: training.CompletedWorkout, index: usize, evaluation: *canonical.ExerciseEvaluation, proposal: *StateProposal, explanation: *canonical.Explanation) Error!void {
    if (provenance.progression.configVersion != rpe.config_version or !std.mem.eql(u8, provenance.progression.version, "0.1.0")) return error.UnsupportedProgressionVersion;
    const config = std.json.parseFromValueLeaky(rpe.Config, allocator, provenance.config, .{ .ignore_unknown_fields = false }) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else error.InvalidProgressionConfig;
    const state: ?rpe.State = if (provenance.inputState) |input| .{ .schemaVersion = input.schemaVersion, .data = std.json.parseFromValueLeaky(rpe.StateData, allocator, input.data, .{ .ignore_unknown_fields = false }) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else error.ProgressionStateMismatch } else null;
    const state_storage = allocator.alloc(rpe.ExerciseState, 64) catch return error.OutOfMemory;
    const evaluation_storage = allocator.alloc(rpe.ExerciseEvaluation, 1) catch return error.OutOfMemory;
    const amount_storage = allocator.alloc(u8, 2048) catch return error.OutOfMemory;
    const result = rpe.evaluatePerformance(config, state, &workout, .{ .state_exercises = state_storage, .exercise_evaluations = evaluation_storage, .estimate_amounts = amount_storage }) catch return error.InvalidProgressionState;
    const refs = try evaluationRefsFor(allocator, index);
    evaluation.* = .{ .exerciseId = workout.exercises[0].exercise_id.bytes, .outcome = @tagName(result.exercises[0].outcome), .explanationRefs = refs, .stateId = provenance.stateId, .progression = provenance.progression };
    proposal.* = .{ .state_id = primitives.Id.parse(provenance.stateId) catch return error.RecommendationProvenanceMismatch, .method_id = rpe.methodology_id, .state = .{ .rpe_top_set_backoff = result.next_state } };
    explanation.* = .{ .id = refs[0], .code = result.exercises[0].policy_explanation.code, .category = "progression", .summary = result.exercises[0].policy_explanation.summary, .subject = .{ .exerciseId = workout.exercises[0].exercise_id.bytes }, .ruleId = result.exercises[0].policy_explanation.rule_id, .severity = if (std.mem.eql(u8, result.exercises[0].policy_explanation.code, progression.evidence.code)) .warning else .info };
}

fn findExercise(catalog: training.ExerciseCatalog, id: primitives.Id) ?*const training.Exercise {
    for (catalog.exercises) |*exercise| if (exercise.id.eql(id)) return exercise;
    return null;
}

fn findPrescriptionOccurrence(recommendation: canonical.SessionRecommendation, id: primitives.Id, target_occurrence: usize) ?usize {
    var occurrence: usize = 0;
    for (recommendation.exercises, 0..) |exercise, i| {
        if (!std.mem.eql(u8, exercise.exerciseId, id.bytes)) continue;
        if (occurrence == target_occurrence) return i;
        occurrence += 1;
    }
    return null;
}

fn equipmentAvailable(required: []const primitives.Id, available: []const primitives.Id) bool {
    for (required) |required_id| {
        for (available) |available_id| if (required_id.eql(available_id)) break else {} else return false;
    }
    return true;
}

fn resolved(id: []const u8) canonical.ResolvedComponent {
    return .{ .id = id, .version = "0.1.0", .configVersion = 1 };
}

fn refsFor(allocator: std.mem.Allocator, index: usize) Error![]const []const u8 {
    const refs = allocator.alloc([]const u8, 1) catch return error.OutOfMemory;
    refs[0] = std.fmt.allocPrint(allocator, "progression-{d}", .{index + 1}) catch return error.OutOfMemory;
    return refs;
}

fn evaluationRefsFor(allocator: std.mem.Allocator, index: usize) Error![]const []const u8 {
    const refs = allocator.alloc([]const u8, 1) catch return error.OutOfMemory;
    refs[0] = std.fmt.allocPrint(allocator, "evaluation-progression-{d}", .{index + 1}) catch return error.OutOfMemory;
    return refs;
}

fn progressionExplanation(index: usize, exercise_id: []const u8, code: []const u8, summary: []const u8, rule_id: []const u8) canonical.Explanation {
    const ids = [_][]const u8{ "progression-1", "progression-2", "progression-3", "progression-4", "progression-5", "progression-6", "progression-7", "progression-8", "progression-9", "progression-10", "progression-11", "progression-12", "progression-13", "progression-14", "progression-15", "progression-16" };
    return .{ .id = ids[index], .code = code, .category = "progression", .summary = summary, .subject = .{ .exerciseId = exercise_id }, .ruleId = rule_id, .severity = if (std.mem.eql(u8, code, progression.evidence.code)) .warning else .info };
}

fn formatDecimal(allocator: std.mem.Allocator, value: primitives.Decimal) error{ OutOfMemory, OutputLimitReached }![]const u8 {
    const storage = allocator.alloc(u8, 64) catch return error.OutOfMemory;
    return value.format(storage) catch return error.OutputLimitReached;
}

fn jsonValue(allocator: std.mem.Allocator, value: anytype) Error!std.json.Value {
    const bytes = std.json.Stringify.valueAlloc(allocator, value, .{ .emit_null_optional_fields = false }) catch return error.OutOfMemory;
    return std.json.parseFromSliceLeaky(std.json.Value, allocator, bytes, .{}) catch return error.OutOfMemory;
}

fn testDoubleConfig() double_progression.Config {
    return .{
        .repRange = .{ .min = 8, .max = 12 },
        .workingSets = 1,
        .advancementCriteria = .{ .minimumSuccessfulSets = 1, .minimumRepetitions = 12 },
        .initialLoad = .{ .amount = "45", .unit = "lb" },
        .loadIncrement = .{ .amount = "5", .unit = "lb" },
        .failurePolicy = .{ .onPartial = .hold, .onFailure = .regress, .regressionAmount = .{ .amount = "5", .unit = "lb" } },
        .rounding = .{ .mode = .nearest, .quantum = .{ .amount = "2.5", .unit = "lb" } },
    };
}

fn testRpeConfig() rpe.Config {
    return .{
        .initialEstimatedOneRepMax = .{ .amount = "225", .unit = "lb" },
        .topSetRepetitions = 5,
        .targetRpe = "8.0",
        .backoff = .{ .calculation = .percentage_of_top_set, .percentage = "90", .repetitions = 8, .setCount = 1 },
        .rounding = .{ .mode = .nearest, .quantum = .{ .amount = "2.5", .unit = "lb" } },
        .exertionPolicy = .{ .tolerance = "0.5", .onOvershoot = .decrease_estimate, .onUndershoot = .increase_estimate, .estimateAdjustmentPercentage = "2.5" },
        .estimationFormula = .epley,
    };
}

test "fixed session composes and evaluates two progression methods with isolated state" {
    const catalog_exercises = [_]training.Exercise{
        .{ .id = try .parse("leg-extension") },
        .{ .id = try .parse("barbell-bench-press") },
    };
    const slots = [_]ExerciseSlot{
        .{ .slot_id = try .parse("accessory-slot"), .exercise_id = catalog_exercises[0].id, .state_id = try .parse("block-1-accessory"), .progression = .{ .double_progression = .{ .config = testDoubleConfig() } } },
        .{ .slot_id = try .parse("primary-slot"), .exercise_id = catalog_exercises[1].id, .state_id = try .parse("block-1-primary"), .progression = .{ .rpe_top_set_backoff = .{ .config = testRpeConfig() } } },
    };
    var recommendation = try recommendFixedSession(std.testing.allocator, .{
        .as_of = try .parse("2026-08-10T12:00:00Z"),
        .catalog = .{ .exercises = &catalog_exercises },
        .slots = &slots,
    });
    defer recommendation.deinit();
    try std.testing.expectEqual(@as(usize, 2), recommendation.recommendation.exercises.len);
    try std.testing.expectEqualStrings(double_progression.methodology_id, recommendation.recommendation.exercises[0].programming.?.progression.id);
    try std.testing.expectEqualStrings(rpe.methodology_id, recommendation.recommendation.exercises[1].programming.?.progression.id);

    const sets = recommendation.recommendation.exercises[1].sets;
    try std.testing.expectEqual(2, sets.len);
    try std.testing.expectEqualStrings("top", sets[0].kind);
    try std.testing.expectEqualStrings("182.500", sets[0].targetMetrics[0].value.amount);
    try std.testing.expectEqualStrings("8.0", sets[0].targetMetrics[2].value.amount);
    try std.testing.expectEqualStrings("backoff", sets[1].kind);
    try std.testing.expectEqualStrings("165.000", sets[1].targetMetrics[0].value.amount);
    for (sets) |set| try std.testing.expectEqualStrings("progression-2", set.explanationRefs[0]);

    const load = try primitives.Id.parse("load");
    const repetitions = try primitives.Id.parse("repetitions");
    const exertion = try primitives.Id.parse("rpe");
    const dp_metrics = [_]training.Metric{
        .{ .code = load, .value = .{ .value = try .parse("45"), .unit = .lb } },
        .{ .code = repetitions, .value = .{ .value = try .parse("12"), .unit = .count } },
    };
    const rpe_metrics = [_]training.Metric{
        .{ .code = load, .value = .{ .value = try .parse("190"), .unit = .lb } },
        .{ .code = repetitions, .value = .{ .value = try .parse("5"), .unit = .count } },
        .{ .code = exertion, .value = .{ .value = try .parse("9"), .unit = .rpe } },
    };
    const dp_sets = [_]training.CompletedSet{.{ .kind = try .parse("working"), .actual_metrics = &dp_metrics, .status = .completed }};
    const rpe_sets = [_]training.CompletedSet{.{ .kind = try .parse("top"), .actual_metrics = &rpe_metrics, .status = .completed }};
    const completed_exercises = [_]training.CompletedExercise{
        .{ .exercise_id = catalog_exercises[0].id, .sets = &dp_sets },
        .{ .exercise_id = catalog_exercises[1].id, .sets = &rpe_sets },
    };
    var evaluation = try evaluateFixedSession(std.testing.allocator, recommendation.recommendation, .{
        .id = try .parse("mixed-workout"),
        .started_at = try .parse("2026-08-10T12:00:00Z"),
        .completed_at = try .parse("2026-08-10T13:00:00Z"),
        .exercises = &completed_exercises,
    });
    defer evaluation.deinit();
    try std.testing.expectEqual(@as(usize, 2), evaluation.evaluation.state_proposals.len);
    try std.testing.expectEqualStrings("block-1-accessory", evaluation.evaluation.state_proposals[0].state_id.bytes);
    try std.testing.expectEqualStrings(double_progression.methodology_id, evaluation.evaluation.state_proposals[0].method_id);
    try std.testing.expectEqualStrings("block-1-primary", evaluation.evaluation.state_proposals[1].state_id.bytes);
    try std.testing.expectEqualStrings(rpe.methodology_id, evaluation.evaluation.state_proposals[1].method_id);
    try std.testing.expect(evaluation.evaluation.next_program_state == null);
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const next = RecommendationRequest{ .as_of = try .parse("2026-08-11T12:00:00Z"), .catalog = .{ .exercises = &catalog_exercises }, .slots = &slots };
    const changes = evaluation.evaluation.state_proposals;
    for ([_][]const u8{ "5", "4.99" }, 0..) |increase, i| {
        const preview = try reviewChanges(&arena, next, changes, .{ .jumps = &.{.{ .exercise_id = "leg-extension", .baseline = .{ .amount = "45", .unit = "lb" }, .maximum_increase = .{ .amount = increase, .unit = "lb" } }} });
        try std.testing.expectEqual(i == 0, preview.report.valid);
        try std.testing.expectEqual(i == 0, preview.prescription != null);
    }
    try std.testing.expectError(error.DuplicateStateId, reviewChanges(&arena, next, &.{ changes[0], changes[0] }, .{}));
    try std.testing.expect(slots[0].progression.double_progression.state == null);
}

test "planned recommendation resolves fixed work through shared planner before prescription" {
    const exercise = training.Exercise{ .id = try .parse("bench-press") };
    const planned_slots = [_]planning.problem.Slot{.{
        .id = try .parse("primary-slot"),
        .selection = .{ .fixed = exercise.id },
        .progression = .{
            .state_id = try .parse("primary-lane"),
            .method = .{ .double_progression = .{ .config = testDoubleConfig() } },
        },
    }};
    const problem: planning.PlanningProblem = .{
        .origin = .{
            .definition_id = try .parse("program"),
            .definition_version = 1,
            .definition_fingerprint = "definition-fingerprint",
            .instance_id = try .parse("instance"),
            .occurrence_id = try .parse("occurrence"),
            .block_id = try .parse("block"),
            .role_id = try .parse("role"),
            .planning_state_revision = 2,
            .strategy = .fixed,
        },
        .as_of = try .parse("2026-08-10T12:00:00Z"),
        .catalog = .{ .exercises = &.{exercise} },
        .slots = &planned_slots,
    };
    var workspace = try planning.Workspace.init(std.testing.allocator, problem, .{});
    defer workspace.deinit();

    const result = try recommendPlannedSession(std.testing.allocator, problem, .{}, &workspace, .{});
    var recommendation = switch (result) {
        .resolved => |value| value.prescription,
        else => return error.TestUnexpectedResult,
    };
    defer recommendation.deinit();
    try std.testing.expectEqual(@as(usize, 1), recommendation.recommendation.exercises.len);
    try std.testing.expectEqualStrings(
        "bench-press",
        recommendation.recommendation.exercises[0].exerciseId,
    );
    try std.testing.expectEqualStrings(
        "primary-lane",
        recommendation.recommendation.exercises[0].programming.?.stateId,
    );

    const machine = try primitives.Id.parse("stack");
    var equipped = problem;
    equipped.constraints.available_equipment_ids = &.{machine};
    const bindings = [_]equipment.Binding{.{
        .slot_id = planned_slots[0].id,
        .equipment_id = machine,
        .constraint = .{ .inventory = .{ .semantics = .total, .equipment = .{ .machine = .{
            .start = .{ .value = try .parse("12"), .unit = .lb },
            .increment = .{ .value = try .parse("10"), .unit = .lb },
            .steps = 8,
        } } } },
    }};
    const composed = try recommendPlannedSessionWithEquipment(std.testing.allocator, equipped, .{}, &workspace, .{}, &bindings);
    var loaded = composed.resolved.prescription;
    defer loaded.deinit();
    try std.testing.expectEqualStrings("42", loaded.recommendation.exercises[0].sets[0].targetMetrics[0].value.amount);
    try std.testing.expectEqual(.rounded, loaded.loads[0][0].reason);
    const report = try limits.realized(loaded.arena.allocator(), .{ .jumps = &.{.{ .exercise_id = "bench-press", .baseline = .{ .amount = "40", .unit = "lb" }, .maximum_increase = .{ .amount = "1.999", .unit = "lb" } }} }, loaded.recommendation.exercises);
    try std.testing.expect(!report.valid);
    try std.testing.expectEqual(.load_jump, report.diagnostics[0].code);
    try std.testing.expectEqualStrings("41.999", report.diagnostics[0].allowed);
}

test "fixed session rejects duplicate progression state identity" {
    const exercises = [_]training.Exercise{ .{ .id = try .parse("a") }, .{ .id = try .parse("b") } };
    const duplicate = try primitives.Id.parse("same-lane");
    const slots = [_]ExerciseSlot{
        .{ .slot_id = try .parse("slot-a"), .exercise_id = exercises[0].id, .state_id = duplicate, .progression = .{ .double_progression = .{ .config = testDoubleConfig() } } },
        .{ .slot_id = try .parse("slot-b"), .exercise_id = exercises[1].id, .state_id = duplicate, .progression = .{ .rpe_top_set_backoff = .{ .config = testRpeConfig() } } },
    };
    try std.testing.expectError(error.DuplicateStateId, recommendFixedSession(std.testing.allocator, .{ .as_of = try .parse("2026-08-10T12:00:00Z"), .catalog = .{ .exercises = &exercises }, .slots = &slots }));
}

test "fixed session rejects explicit duration-only progression mismatch" {
    const exercise = training.Exercise{
        .id = try .parse("plank"),
        .knowledge = .{
            .loadingMode = .duration,
            .trackingDimensions = &.{.{ .metricCode = "duration" }},
            .progressionCapabilities = .{
                .externalLoad = false,
                .repetitions = false,
                .duration = true,
            },
        },
    };
    const slots = [_]ExerciseSlot{.{
        .slot_id = try .parse("plank-slot"),
        .exercise_id = exercise.id,
        .state_id = try .parse("plank-lane"),
        .progression = .{ .double_progression = .{ .config = testDoubleConfig() } },
    }};
    try std.testing.expectError(
        error.IncompatibleProgression,
        recommendFixedSession(std.testing.allocator, .{
            .as_of = try .parse("2026-08-10T12:00:00Z"),
            .catalog = .{ .exercises = &.{exercise} },
            .slots = &slots,
        }),
    );
}

test "accepted policy state follows its lane across reorder and explicit accessory reset" {
    const primary = try primitives.Id.parse("bench");
    const fly = try primitives.Id.parse("fly");
    const bench_policy = policy.Config{
        .family = .top_backoff,
        .workingSets = 2,
        .initialLoad = .{ .amount = "80", .unit = "kg" },
        .loadIncrement = .{ .amount = "2", .unit = "kg" },
    };
    const accepted = policy.State{ .data = .{
        .exerciseId = primary.bytes,
        .family = .top_backoff,
        .mode = .external,
        .target = 8,
        .workingSets = 2,
        .load = .{ .amount = "82", .unit = "kg" },
    } };
    const lane = progression.Lane{
        .state_id = try .parse("accessory"),
        .method = .{ .policy = .{ .config = bench_policy, .state = accepted } },
    };
    var slots = [_]ExerciseSlot{
        .{ .slot_id = primary, .exercise_id = primary, .state_id = try .parse("main"), .progression = lane.method },
        .{ .slot_id = fly, .exercise_id = fly, .state_id = lane.state_id, .progression = lane.method },
    };
    const request = RecommendationRequest{
        .as_of = try .parse("2026-08-10T12:00:00Z"),
        .catalog = .{ .exercises = &.{ .{ .id = primary }, .{ .id = fly } } },
        .slots = &slots,
    };
    try std.testing.expectError(error.ProgressionStateMismatch, recommendFixedSession(std.testing.allocator, request));
    var replacement = lane.method;
    replacement.policy.config.family = .dynamic_double;
    const reset = lane.reset(replacement);
    try std.testing.expect(reset.state_id.eql(lane.state_id));
    slots[1].progression = reset.method;
    std.mem.swap(ExerciseSlot, &slots[0], &slots[1]);
    var next = try recommendFixedSession(std.testing.allocator, request);
    defer next.deinit();
    const exercises = next.recommendation.exercises;
    try std.testing.expectEqualStrings("80", exercises[0].sets[0].targetMetrics[0].value.amount);
    try std.testing.expectEqualStrings("82", exercises[1].sets[0].targetMetrics[0].value.amount);
    try std.testing.expectEqualStrings("main", exercises[1].programming.?.stateId);
}

test {
    _ = @import("equipment_test.zig");
}

// Direct composition uses a wider scale than authored program objectives.
pub fn compositionPriorityWeight(level: athlete_profile.MusclePriorityLevel, weight: ?u16) u16 {
    return weight orelse switch (level) {
        .emphasize => 100,
        .balanced => 50,
        .maintain => 25,
        .deprioritize => 1,
    };
}

test "composition keeps explicit priority weights including zero" {
    for (std.enums.values(athlete_profile.MusclePriorityLevel), [_]u16{ 100, 50, 25, 1 }) |level, expected| {
        try std.testing.expectEqual(expected, compositionPriorityWeight(level, null));
        try std.testing.expectEqual(0, compositionPriorityWeight(level, 0));
        try std.testing.expectEqual(65535, compositionPriorityWeight(level, 65535));
    }
}

pub fn validateSelectedExercise(exercise: *const training.Exercise, context: athlete_profile.Resolved, restrictions: exercise_knowledge.SetupFilter) error{InvalidRequest}!void {
    for (context.excluded_exercises) |excluded| if (std.mem.eql(u8, excluded.exercise_id, exercise.id.bytes)) return error.InvalidRequest;
    // Missing inventory is a domain issue. Only classify a host restriction
    // as a request error if it removes every otherwise feasible setup.
    if (restrictions.available) |available| {
        if (exercise_knowledge.requiredEquipmentSatisfied(exercise.*, available) and
            !exercise_knowledge.equipmentAllowed(exercise.*, available, restrictions.excluded)) return error.InvalidRequest;
    }
    for (context.restrictions) |restriction| switch (restriction.value.target_kind) {
        .exercise => if (std.mem.eql(u8, restriction.value.target_id, exercise.id.bytes)) return error.InvalidRequest,
        .movement_pattern => if (exercise_knowledge.hasMovementPattern(exercise.*, restriction.value.target_id)) return error.InvalidRequest,
        .restriction_tag => if (exercise_knowledge.hasRestriction(exercise.*, restriction.value.target_id)) return error.InvalidRequest,
        .equipment => {},
        .exercise_family => if (exercise.knowledge) |knowledge| if (knowledge.familyId) |family| if (std.mem.eql(u8, family, restriction.value.target_id)) return error.InvalidRequest,
    };
}

test "only a restriction that eliminates the last feasible setup rejects selection" {
    var context = try athlete_profile.resolve(std.testing.allocator, .{ .id = "athlete" }, .{}, .{}, .{});
    defer context.deinit();
    const exercise = training.Exercise{
        .id = try .parse("press"),
        .knowledge = .{ .equipmentConfigurations = &.{ &.{ "bar", "bench" }, &.{"machine"} } },
    };
    const ids = [_]training.Id{ try .parse("bar"), try .parse("bench"), try .parse("machine") };
    const excluded = ids[0..1];
    try validateSelectedExercise(&exercise, context.value, .{ .available = &ids, .excluded = excluded });
    try validateSelectedExercise(&exercise, context.value, .{ .available = ids[0..1], .excluded = excluded });
    try std.testing.expectError(error.InvalidRequest, validateSelectedExercise(&exercise, context.value, .{
        .available = ids[0..2],
        .excluded = excluded,
    }));
}
