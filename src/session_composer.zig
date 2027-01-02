//! First-class whole-session composition.
//!
//! Composition intentionally delegates exercise selection to `planning` and
//! exercise prescriptions to `programming`.  It owns the returned structural
//! plan and progression recommendation, while preserving the program intent
//! and planner provenance supplied by the caller.

const primitives = @import("primitives.zig");
const std = @import("std");
pub const execution = @import("execution.zig");
pub const conditioning = @import("conditioning.zig");
const planning = @import("planning/root.zig");
const model = @import("planning/problem.zig");
const programming = @import("programming.zig");
const problem_builder = @import("planning/build.zig");
const program_intent = @import("programs/intent.zig");
const hypertrophy = @import("programs/hypertrophy.zig");
const training = @import("training.zig");
const double_progression = @import("double_progression.zig");
const rpe = @import("rpe_top_set_backoff.zig");
const progression_policy = @import("progression/policy.zig");
const recovery = @import("recovery.zig");
const volume = @import("volume.zig");
const athlete_profile = @import("athlete_profile.zig");

pub const InvalidInput = struct {
    code: []const u8,
};

pub const OwnedSession = struct {
    arena: std.heap.ArenaAllocator,
    plan: model.ResolvedSessionPlan,
    prescription: programming.OwnedRecommendation,
    impact: []const volume.Impact = &.{},
    realization: ?Realization = null,
    dose: ?DoseDecision = null,
    rejections: []const planning.solver.Rejection = &.{},
    rejections_truncated: bool = false,
    hard_maximum_minutes: ?u16 = null,

    /// Final feasibility gate after progression has resolved the actual sets.
    /// The execution borrows this session and the caller's catalog and IDs.
    pub fn finalizeExecution(
        self: *const OwnedSession,
        allocator: std.mem.Allocator,
        options: execution.Options,
        catalog: training.ExerciseCatalog,
        policy: volume.CreditPolicy,
        current: ?volume.State,
    ) !execution.Owned {
        var bounded = options;
        if (self.hard_maximum_minutes) |minutes| {
            const limit = @as(u64, minutes) * 60;
            bounded.budget_seconds = @min(limit, options.budget_seconds orelse limit);
        }
        if (current) |state| {
            if (state.muscles.len > volume.max_muscles) return error.InvalidExecution;
            if (!state.policy_id.eql(policy.id) or state.policy_version != policy.version)
                return error.VolumePolicyMismatch;
        }
        var result = try execution.build(allocator, self.prescription.recommendation, bounded);
        errdefer result.deinit();
        var projected = try result.plan.project(allocator, catalog, policy);
        defer projected.deinit();
        result.plan.impact = try result.arena.allocator().dupe(volume.Impact, projected.muscles);
        if (current) |state| {
            if (result.plan.conflict == null) {
                if (volume.firstCapConflict(state, projected.muscles)) |cap|
                    result.plan.conflict = .{ .volume_cap = cap };
            }
        }
        return result;
    }

    pub fn deinit(self: *OwnedSession) void {
        self.prescription.deinit();
        self.arena.deinit();
        self.* = undefined;
    }
};

pub const OwnedUnsatisfiable = struct {
    arena: std.heap.ArenaAllocator,
    failure: model.InfeasiblePlan,
    rejections: []const planning.solver.Rejection = &.{},
    rejections_truncated: bool = false,

    pub fn deinit(self: *OwnedUnsatisfiable) void {
        self.arena.deinit();
        self.* = undefined;
    }
};

pub const OwnedSearchExhausted = struct {
    arena: std.heap.ArenaAllocator,
    failure: model.SearchExhausted,

    pub fn deinit(self: *OwnedSearchExhausted) void {
        self.arena.deinit();
        self.* = undefined;
    }
};

/// `constrained` means a valid session was retained but optional intent was
/// omitted. `unsatisfiable` and `search_exhausted` retain the planner's
/// structured evidence so hosts can explain or retry the request.
pub const Result = union(enum) {
    successful: OwnedSession,
    constrained: OwnedSession,
    unsatisfiable: OwnedUnsatisfiable,
    invalid: InvalidInput,
    search_exhausted: OwnedSearchExhausted,

    pub fn deinit(self: *Result) void {
        switch (self.*) {
            .successful, .constrained => |*session| session.deinit(),
            .unsatisfiable => |*failure| failure.deinit(),
            .search_exhausted => |*failure| failure.deinit(),
            .invalid => {},
        }
        self.* = undefined;
    }
};

pub const Error = error{OutOfMemory};

/// Program/session-owned interpretation of derived readiness. Required slots
/// remain required: a resulting conflict is returned by the ordinary planner
/// instead of being silently removed by this adapter.
pub const RecoveryCompositionPolicy = struct {
    prefer_ready_optional_targets: bool = true,
    minimum_preferred_readiness: u32 = 600_000,
    ready_target_weight: u16 = 1,
    reduce_session_when_systemic_below: ?u32 = null,
    maximum_exercises_when_reduced: ?u16 = null,

    /// Identifies the recovery limit separately from authored and host limits,
    /// including when the planner cannot retain all required slots.
    pub fn exerciseLimit(self: RecoveryCompositionPolicy, state: recovery.State) ?u16 {
        const threshold = self.reduce_session_when_systemic_below orelse return null;
        const readiness = state.systemic.readiness orelse return null;
        return if (readiness < threshold) self.maximum_exercises_when_reduced else null;
    }
};

pub const VolumeConflict = struct {
    conflict: volume.CapConflict,
    policy_id: primitives.Id,
    policy_version: u32,
};

pub const VolumeAwareResult = union(enum) {
    composition: Result,
    volume_conflict: VolumeConflict,
    volume_policy_mismatch: struct {
        state_policy_id: primitives.Id,
        state_policy_version: u32,
        requested_policy_id: primitives.Id,
        requested_policy_version: u32,
    },

    pub fn deinit(self: *VolumeAwareResult) void {
        switch (self.*) {
            .composition => |*result| result.deinit(),
            .volume_conflict, .volume_policy_mismatch => {},
        }
        self.* = undefined;
    }
};

pub fn compose(
    backing_allocator: std.mem.Allocator,
    problem: model.PlanningProblem,
    options: planning.SolveOptions,
    workspace: *planning.Workspace,
    history: training.HistorySnapshot,
) Error!Result {
    return composeWithEquipment(backing_allocator, problem, options, workspace, history, &.{});
}

pub fn composeWithEquipment(
    backing_allocator: std.mem.Allocator,
    problem: model.PlanningProblem,
    options: planning.SolveOptions,
    workspace: *planning.Workspace,
    history: training.HistorySnapshot,
    bindings: []const programming.equipment.Binding,
) Error!Result {
    const planned = programming.recommendPlannedSessionWithEquipment(
        backing_allocator,
        problem,
        options,
        workspace,
        history,
        bindings,
    ) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => .{ .invalid = .{ .code = @errorName(err) } },
    };

    return switch (planned) {
        .infeasible => |failure| .{ .unsatisfiable = try ownInfeasible(backing_allocator, failure, workspace) },
        .search_exhausted => |failure| .{ .search_exhausted = try ownSearchExhausted(backing_allocator, failure) },
        .resolved => |resolved| {
            var owned = try ownPlan(backing_allocator, resolved.plan, resolved.prescription);
            errdefer owned.deinit();
            owned.rejections = try owned.arena.allocator().dupe(planning.solver.Rejection, workspace.rejections());
            owned.rejections_truncated = workspace.rejections_truncated;
            owned.hard_maximum_minutes = problem.constraints.hard_maximum_minutes;
            const constrained = owned.plan.workload.omitted_optional_slot_count != 0;
            return if (constrained) .{ .constrained = owned } else .{ .successful = owned };
        },
    };
}

/// Convenience boundary from immutable program intent and today's temporary
/// context. The intent remains unchanged; only the returned plan records any
/// optional work omitted for this composition.
pub fn composeIntent(
    backing_allocator: std.mem.Allocator,
    intent: program_intent.PlannedSessionIntent,
    context: problem_builder.SessionContext,
    policy: ?hypertrophy.SessionPolicy,
    options: planning.SolveOptions,
    history: training.HistorySnapshot,
) Error!Result {
    const objectives = backing_allocator.alloc(model.Objective, planning.solver.max_objectives) catch
        return error.OutOfMemory;
    defer backing_allocator.free(objectives);
    const durations = backing_allocator.alloc(
        model.DurationEstimate,
        planning.solver.max_duration_estimates,
    ) catch return error.OutOfMemory;
    defer backing_allocator.free(durations);
    const problem = problem_builder.build(intent, context, policy, .{
        .objectives = objectives,
        .duration_estimates = durations,
    }) catch |err| return .{ .invalid = .{ .code = @errorName(err) } };
    var workspace = planning.Workspace.init(backing_allocator, problem, options) catch |err| {
        return switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => .{ .invalid = .{ .code = @errorName(err) } },
        };
    };
    defer workspace.deinit();
    return composeWithEquipment(backing_allocator, problem, options, &workspace, history, context.load_equipment);
}

/// Applies an explicit composition policy to already-derived recovery state.
/// Recovery equations remain in `recovery`; this boundary only translates a
/// policy decision into existing typed planning priorities and constraints.
pub fn composeIntentWithRecovery(
    backing_allocator: std.mem.Allocator,
    intent: program_intent.PlannedSessionIntent,
    context: problem_builder.SessionContext,
    policy: ?hypertrophy.SessionPolicy,
    recovery_state: recovery.State,
    recovery_policy: RecoveryCompositionPolicy,
    options: planning.SolveOptions,
    history: training.HistorySnapshot,
) Error!Result {
    if (recovery_policy.minimum_preferred_readiness > recovery.readiness_units or
        recovery_policy.ready_target_weight == 0 or
        (recovery_policy.reduce_session_when_systemic_below != null and
            recovery_policy.reduce_session_when_systemic_below.? > recovery.readiness_units) or
        (recovery_policy.maximum_exercises_when_reduced == 0) or
        (recovery_policy.maximum_exercises_when_reduced orelse 1) > std.math.maxInt(u8) or
        context.muscle_priorities.len > hypertrophy.max_muscle_priorities or
        recovery_state.muscles.len > volume.max_muscles or
        (if (policy) |p| p.muscle_priorities.len > hypertrophy.max_muscle_priorities else false))
        return .{ .invalid = .{ .code = "InvalidRecoveryCompositionPolicy" } };

    const priority_storage = backing_allocator.alloc(
        hypertrophy.MusclePriority,
        context.muscle_priorities.len + recovery_state.muscles.len,
    ) catch return error.OutOfMemory;
    defer backing_allocator.free(priority_storage);
    @memcpy(priority_storage[0..context.muscle_priorities.len], context.muscle_priorities);
    var priority_count = context.muscle_priorities.len;
    if (recovery_policy.prefer_ready_optional_targets) {
        ready: for (recovery_state.muscles) |muscle| {
            if (priority_count == hypertrophy.max_muscle_priorities) break;
            if (policy) |value| {
                for (value.muscle_priorities) |priority| {
                    if (priority.muscle_id.eql(muscle.muscle_id)) continue :ready;
                }
            }
            const readiness = muscle.readiness orelse continue;
            if (readiness < recovery_policy.minimum_preferred_readiness) continue;
            for (priority_storage[0..priority_count]) |existing| {
                if (existing.muscle_id.eql(muscle.muscle_id)) break;
            } else {
                priority_storage[priority_count] = .{
                    .muscle_id = muscle.muscle_id,
                    .weight = recovery_policy.ready_target_weight,
                };
                priority_count += 1;
            }
        }
    }
    var adjusted = context;
    adjusted.muscle_priorities = priority_storage[0..priority_count];
    if (recovery_policy.exerciseLimit(recovery_state)) |maximum| {
        adjusted.constraints.maximum_exercises = if (adjusted.constraints.maximum_exercises) |existing|
            @intCast(@min(existing, maximum))
        else
            @intCast(maximum);
    }
    return composeIntent(backing_allocator, intent, adjusted, policy, options, history);
}

/// Composes with the ordinary planner, then uses the authoritative prospective
/// volume policy to reject a plan whose direct or indirect credit would exceed
/// a configured hard cap. The conflict is structured rather than silently
/// weakening required program intent.
pub fn composeIntentWithVolume(
    backing_allocator: std.mem.Allocator,
    intent: program_intent.PlannedSessionIntent,
    context: problem_builder.SessionContext,
    policy: hypertrophy.SessionPolicy,
    options: planning.SolveOptions,
    history: training.HistorySnapshot,
    catalog: training.ExerciseCatalog,
    current_volume: volume.State,
) Error!VolumeAwareResult {
    return composeChecked(backing_allocator, intent, context, policy, policy.volume_policy, options, history, catalog, .{ .current_volume = current_volume });
}

/// A strategy may delegate one adjustable slot per composition. For policies
/// this caps the authored/accepted set count and preserves the first top set.
/// Duration estimates describe the original working-set count. The marginal
/// cost applies only to this lane, leaving setup and other slots unchanged.
pub const SetBudget = struct {
    muscle_id: model.Id,
    slot_id: model.Id,
    minimum_sets: u8,
    maximum_sets: u8,
    minutes_per_set: u16,

    pub fn valid(self: SetBudget) bool {
        return self.minimum_sets > 0 and self.maximum_sets <= 64 and
            self.minimum_sets <= self.maximum_sets and self.minutes_per_set > 0 and
            self.maximum_sets - self.minimum_sets < max_budget_trials;
    }
};

/// Experimental allocation weights, independent of physiological units.
/// All breakpoints and costs are host choices. See docs/research/hypertrophy-v1.md.
pub const DosePolicyV1 = struct {
    version: u32 = 1,
    window_step: u64,
    session_step: ?u64 = null,
    cost_per_set: u64,

    fn valid(self: DosePolicyV1) bool {
        const session = self.session_step orelse self.window_step;
        return self.version == 1 and self.window_step > 0 and self.window_step <= volume.max_state_credit and
            session > 0 and session <= volume.max_state_credit and
            self.cost_per_set <= 4 * volume.units_per_set;
    }

    /// Integral of the lower of two marginal schedules. Using the earlier
    /// crossing for each tier avoids discounting the same credit twice.
    pub fn evaluate(self: DosePolicyV1, completed: u64, proposed: u64, sets: u8) error{InvalidDosePolicy}!DoseDecision {
        if (!self.valid() or completed > volume.max_state_credit or proposed > volume.max_state_credit)
            return error.InvalidDosePolicy;
        const session = self.session_step orelse volume.max_state_credit;
        const first = @min(self.window_step -| completed, session);
        const second = @min(2 * self.window_step -| completed, 2 * session);
        // Bounds above keep benefit <= 4 * max_state_credit and cost <= 255 * 4 sets.
        const benefit = proposed + @min(proposed, second) + 2 * @min(proposed, first);
        const cost = self.cost_per_set * sets;
        const net = @as(i64, @intCast(benefit)) - @as(i64, @intCast(cost));
        return .{
            .policy = self,
            .scored_credit = proposed,
            .closest_achieved_credit = proposed,
            .closest_net = net,
            .completed_credit = completed,
            .first_break = first,
            .second_break = second,
            .benefit = benefit,
            .cost = cost,
            .net = net,
        };
    }
};

pub const DoseDecision = struct {
    scored_credit: u64,
    closest_achieved_credit: u64,
    closest_net: i64,
    search_exhausted: bool = false,
    policy: DosePolicyV1,
    completed_credit: u64,
    first_break: u64,
    second_break: u64,
    benefit: u64,
    cost: u64,
    net: i64,
};

pub const CompositionEvidence = struct {
    dose_policy: ?DosePolicyV1 = null,
    current_volume: volume.State,
    readiness: ?recovery.State = null,
    recovery_policy: RecoveryCompositionPolicy = .{},
    budget: ?SetBudget = null,
};

pub const ContinuationRequest = struct {
    context: problem_builder.SessionContext,
    /// Resolved location, temporary equipment deltas, time and hard exclusions.
    /// Equipment replaces the baseline, including when the new inventory is empty.
    availability: ?athlete_profile.Resolved = null,
    policy: hypertrophy.SessionPolicy = .{},
    evidence: ?CompositionEvidence = null,
    history: training.HistorySnapshot = .{},
    options: planning.SolveOptions = .{},
};

const ConstraintIds = struct {
    ids: [planning.solver.max_constraint_ids]model.Id = undefined,
    count: usize = 0,

    fn add(self: *ConstraintIds, bytes: []const u8) !void {
        const id = try model.Id.parse(bytes);
        for (self.ids[0..self.count]) |prior| if (prior.eql(id)) return;
        if (self.count == self.ids.len) return error.TooManyConstraintIds;
        self.ids[self.count] = id;
        self.count += 1;
    }
};

const AvailabilityStorage = struct {
    available_equipment_ids: ConstraintIds = .{},
    required_exercise_ids: ConstraintIds = .{},
    excluded_exercise_ids: ConstraintIds = .{},
    excluded_family_ids: ConstraintIds = .{},
    excluded_movement_pattern_ids: ConstraintIds = .{},
    excluded_restriction_tag_ids: ConstraintIds = .{},
    excluded_equipment_ids: ConstraintIds = .{},
};

fn applyAvailability(
    constraints: *model.SessionConstraints,
    resolved: athlete_profile.Resolved,
    storage: *AvailabilityStorage,
) !void {
    const fields = comptime std.meta.fieldNames(AvailabilityStorage);
    if (resolved.available_equipment_ids.len > planning.solver.max_constraint_ids or
        resolved.required_exercises.len > planning.solver.max_constraint_ids or
        resolved.excluded_exercises.len > planning.solver.max_constraint_ids or
        resolved.restrictions.len > athlete_profile.max_items) return error.TooManyConstraintIds;
    inline for (fields) |name| {
        if (comptime !std.mem.eql(u8, name, "available_equipment_ids")) {
            const ids = @field(constraints, name);
            if (ids.len > planning.solver.max_constraint_ids) return error.TooManyConstraintIds;
            for (ids) |id| try @field(storage, name).add(id.bytes);
            if (@field(storage, name).count != ids.len) return error.InvalidConstraints;
        }
    }
    for (resolved.available_equipment_ids) |id| try storage.available_equipment_ids.add(id);
    for (resolved.required_exercises) |item| try storage.required_exercise_ids.add(item.exercise_id);
    for (resolved.excluded_exercises) |item| try storage.excluded_exercise_ids.add(item.exercise_id);
    for (resolved.restrictions) |item| {
        const excluded = switch (item.value.target_kind) {
            .exercise => &storage.excluded_exercise_ids,
            .exercise_family => &storage.excluded_family_ids,
            .movement_pattern => &storage.excluded_movement_pattern_ids,
            .restriction_tag => &storage.excluded_restriction_tag_ids,
            .equipment => &storage.excluded_equipment_ids,
        };
        try excluded.add(item.value.target_id);
    }
    inline for (fields) |name| {
        const set = &@field(storage, name);
        @field(constraints, name) = set.ids[0..set.count];
    }
    tightenTime(constraints, resolved.available_minutes);
    tightenTime(constraints, resolved.hard_maximum_minutes);
}

fn tightenTime(constraints: *model.SessionConstraints, limit: ?u16) void {
    if (limit) |minutes|
        constraints.hard_maximum_minutes = @min(constraints.hard_maximum_minutes orelse minutes, minutes);
}

/// Recompose only the current role. Neither a missed date nor outstanding
/// volume authorizes extra sets. Retained and omitted slots, durations and
/// conflicts remain available through the ordinary owned composer result.
pub fn composeContinuation(
    allocator: std.mem.Allocator,
    intent: program_intent.PlannedSessionIntent,
    request: ContinuationRequest,
) Error!VolumeAwareResult {
    var context = request.context;
    var policy = request.policy;
    var storage: AvailabilityStorage = .{};
    if (request.availability) |resolved| {
        applyAvailability(&context.constraints, resolved, &storage) catch |err|
            return invalid(@errorName(err));
        policy.available_equipment_ids = &.{};
    }
    tightenTime(&context.constraints, policy.hard_maximum_minutes);
    if (context.constraints.hard_maximum_minutes != null)
        context.constraints.unknown_duration_policy = .reject;
    if (context.volume_context != null) return invalid("UseContinuationEvidence");
    const planning_policy: ?hypertrophy.SessionPolicy = switch (intent.strategy) {
        .adaptive_hypertrophy => policy,
        .fixed => fixed: {
            if (policy.muscle_priorities.len != 0 or policy.target_duration_minutes != null)
                return invalid("PolicyForNonAdaptiveIntent");
            if (policy.available_equipment_ids.len != 0) {
                if (context.constraints.available_equipment_ids.len != 0)
                    return invalid("AmbiguousAvailableEquipment");
                context.constraints.available_equipment_ids = policy.available_equipment_ids;
            }
            if (policy.duration_estimates.len != 0) {
                if (context.duration_estimates.len != 0) return invalid("InvalidConstraints");
                context.duration_estimates = policy.duration_estimates;
            }
            break :fixed null;
        },
    };
    if (request.evidence) |evidence| {
        if (evidence.budget != null) return invalid("ContinuationSetBudget");
        if (validateEvidence(intent, context, policy, evidence)) |failure| return failure;
        return composeChecked(allocator, intent, context, planning_policy, policy.volume_policy, request.options, request.history, context.catalog, evidence);
    }
    if (policy.volume_targets.len != 0 or intent.volume_targets.len != 0)
        return invalid("MissingVolumeTarget");
    return .{ .composition = try composeIntent(allocator, intent, context, planning_policy, request.options, request.history) };
}

pub const Binding = enum {
    exact,
    hard_cap,
    time_limit,
    recovery_limit,
    slot_omitted,
    minimum_work,
    maximum_sets,
    credit_granularity,
    marginal_utility,
    search_limit,
};

pub const Realization = struct {
    muscle_id: model.Id,
    slot_id: model.Id,
    requested_credit: u64,
    achieved_credit: u64,
    /// Positive is still outstanding, negative is excess.
    residual_credit: i64,
    original_sets: u8,
    actual_sets: u8,
    binding: Binding,
    cap: ?volume.CapConflict = null,
    can_defer: bool,
    impact: []const volume.Impact,
};

fn invalid(code: []const u8) VolumeAwareResult {
    return .{ .composition = .{ .invalid = .{ .code = code } } };
}

fn sessionOf(result: *VolumeAwareResult) ?*OwnedSession {
    if (result.* != .composition) return null;
    return switch (result.composition) {
        .successful, .constrained => |*session| session,
        else => null,
    };
}

fn prospective(
    allocator: std.mem.Allocator,
    session: *const OwnedSession,
    catalog: training.ExerciseCatalog,
    policy: volume.CreditPolicy,
    extra_set: ?model.ResolvedSlot,
) (volume.CalculateError || error{InvalidPrescription})!volume.OwnedImpact {
    var work = std.ArrayList(volume.ProposedWork).empty;
    defer work.deinit(allocator);
    for (session.prescription.recommendation.exercises) |exercise| {
        const id = model.Id.parse(exercise.exerciseId) catch return error.InvalidPrescription;
        for (exercise.sets) |set| {
            if (work.items.len >= volume.max_contributions) return error.TooManyContributions;
            try work.append(allocator, .{
                .exercise_id = id,
                .set_count = 1,
                .kind = model.Id.parse(set.kind) catch return error.InvalidPrescription,
            });
        }
    }
    if (extra_set) |slot| {
        const method = slot.progression.method;
        const backoff = method == .policy and progression_policy.isTopBackoff(method.policy.config);
        try work.append(allocator, .{
            .exercise_id = slot.exercise_id,
            .set_count = 1,
            .kind = .{ .bytes = if (backoff) "backoff" else "working" },
        });
    }
    return volume.estimate(allocator, catalog, work.items, policy);
}

fn composeChecked(
    allocator: std.mem.Allocator,
    intent: program_intent.PlannedSessionIntent,
    context: problem_builder.SessionContext,
    policy: ?hypertrophy.SessionPolicy,
    credit_policy: volume.CreditPolicy,
    options: planning.SolveOptions,
    history: training.HistorySnapshot,
    catalog: training.ExerciseCatalog,
    evidence: CompositionEvidence,
) Error!VolumeAwareResult {
    const current = evidence.current_volume;
    if (!current.policy_id.eql(credit_policy.id) or
        current.policy_version != credit_policy.version)
        return .{ .volume_policy_mismatch = .{
            .state_policy_id = current.policy_id,
            .state_policy_version = current.policy_version,
            .requested_policy_id = credit_policy.id,
            .requested_policy_version = credit_policy.version,
        } };
    var adjusted = context;
    adjusted.volume_context = .{ .state = current, .policy = credit_policy };
    var result = VolumeAwareResult{ .composition = if (evidence.readiness) |state|
        try composeIntentWithRecovery(allocator, intent, adjusted, policy, state, evidence.recovery_policy, options, history)
    else
        try composeIntent(allocator, intent, adjusted, policy, options, history) };
    errdefer result.deinit();
    const session = sessionOf(&result) orelse return result;
    var impact = prospective(allocator, session, catalog, credit_policy, null) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        result.deinit();
        return invalid(@errorName(err));
    };
    defer impact.deinit();
    if (volume.firstCapConflict(current, impact.muscles)) |conflict| {
        result.deinit();
        return .{ .volume_conflict = .{
            .conflict = conflict,
            .policy_id = credit_policy.id,
            .policy_version = credit_policy.version,
        } };
    }
    session.impact = try session.arena.allocator().dupe(volume.Impact, impact.muscles);
    return result;
}

/// Trials are complete plans, including selection, eligibility, progression,
/// duration and aggregate cap checks. Never edit a generated prescription.
pub const max_budget_trials = 8;

fn validateLanes(slots: []const model.Slot) !void {
    if (slots.len > planning.solver.max_slots) return error.TooManySlots;
    for (slots) |slot| {
        try slot.progression.method.validate(planning.solver.max_catalog_exercises);
    }
}

fn validateEvidence(
    intent: program_intent.PlannedSessionIntent,
    context: problem_builder.SessionContext,
    policy: hypertrophy.SessionPolicy,
    evidence: CompositionEvidence,
) ?VolumeAwareResult {
    validateLanes(intent.slots) catch |err| return invalid(@errorName(err));
    if (evidence.dose_policy) |dose| {
        if (evidence.budget == null or !dose.valid()) return invalid("InvalidDosePolicy");
    }
    const current = evidence.current_volume;
    if (current.muscles.len > volume.max_muscles or
        policy.volume_targets.len > volume.max_muscles) return invalid("TooManyMuscles");
    for (current.muscles, 0..) |observation, index| {
        if (observation.target) |target| {
            if (!volume.validTarget(target) or !target.muscle_id.eql(observation.muscle_id))
                return invalid("InvalidTarget");
        }
        for (current.muscles[0..index]) |prior| {
            if (prior.muscle_id.eql(observation.muscle_id)) return invalid("DuplicateMuscle");
        }
    }
    if (current.scope == .program_window) {
        const window = current.scope.program_window;
        if (!window.instance_id.eql(intent.instance_id) or !window.block_id.eql(intent.block_id))
            return invalid("VolumeWindowMismatch");
    }
    for (policy.volume_targets) |target| {
        const observed = current.find(target.muscle_id) orelse return invalid("MissingVolumeTarget");
        const accepted = observed.target orelse return invalid("MissingVolumeTarget");
        if (target.hard_cap) |cap| {
            if ((accepted.hard_cap orelse return invalid("MissingHardCap")) > cap)
                return invalid("WeakenedHardCap");
        }
    }
    if (evidence.readiness) |state| {
        if (state.muscles.len > volume.max_muscles) return invalid("TooManyMuscles");
        if (!std.mem.eql(u8, state.as_of.bytes, context.as_of.bytes) or
            !state.source_volume_policy_id.eql(current.policy_id) or
            state.source_volume_policy_version != current.policy_version)
            return invalid("RecoveryContextMismatch");
    }
    return null;
}

/// Resolve the accepted window goal against actual completed credit. A budget
/// is opt-in. Without one, honor the authored counts and still check caps.
pub fn composeWithEvidence(
    allocator: std.mem.Allocator,
    intent: program_intent.PlannedSessionIntent,
    context: problem_builder.SessionContext,
    policy: hypertrophy.SessionPolicy,
    options: planning.SolveOptions,
    history: training.HistorySnapshot,
    evidence: CompositionEvidence,
) Error!VolumeAwareResult {
    if (validateEvidence(intent, context, policy, evidence)) |failure| return failure;
    const current = evidence.current_volume;
    var adjusted = context;
    if (policy.hard_maximum_minutes != null or context.constraints.hard_maximum_minutes != null)
        adjusted.constraints.unknown_duration_policy = .reject;
    const budget = evidence.budget orelse return composeChecked(allocator, intent, adjusted, policy, policy.volume_policy, options, history, context.catalog, evidence);
    const observation = current.find(budget.muscle_id) orelse return invalid("MissingVolumeTarget");
    const target = observation.target orelse return invalid("MissingVolumeTarget");
    const goal = target.preferred_minimum orelse target.preferred_maximum orelse
        target.minimum orelse return invalid("MissingVolumeGoal");
    const remaining = @max(1, observation.remaining_exposures orelse 1);
    const requested = std.math.divCeil(u64, goal -| observation.completed_credit, remaining) catch
        return invalid("InvalidVolumeGoal");
    var trials = Trials.init(intent, policy, budget) catch |err| return invalid(@errorName(err));
    const limited = needsTemporaryLimit(evidence, budget.muscle_id);
    const maximum = if (limited) budget.minimum_sets else trials.maximum;
    var best: ?VolumeAwareResult = null;
    defer if (best) |*result| result.deinit();
    var best_net: i64 = std.math.minInt(i64);
    var best_gap: u64 = std.math.maxInt(u64);
    var closest_credit: u64 = 0;
    var closest_net: i64 = 0;
    var closest_gap: u64 = std.math.maxInt(u64);
    var exhausted = false;
    var count = budget.minimum_sets;
    while (count <= maximum) : (count += 1) {
        trials.setCount(count, budget) catch |err| return invalid(@errorName(err));
        var trial = try composeChecked(allocator, trials.intent(), adjusted, trials.policy(), policy.volume_policy, options, history, context.catalog, evidence);
        const session = sessionOf(&trial) orelse {
            if (trial == .volume_policy_mismatch or
                (trial == .composition and trial.composition == .invalid)) return trial;
            if (trial == .composition and trial.composition == .search_exhausted) exhausted = true;
            if (best == null) best = trial else trial.deinit();
            continue;
        };
        const realization = measure(session, budget, trials.original, requested, remaining);
        const gap = @abs(realization.residual_credit);
        // Ties retain the smaller set budget. This also avoids adding sets for
        // a substitution that does not contribute any credit to this muscle.
        // Saturate benefit at the scheduled share. Only the adjustable
        // lane pays incremental cost. Other slots contribute to session dose.
        if (evidence.dose_policy) |dose| {
            session.dose = dose.evaluate(observation.completed_credit, @min(requested, realization.achieved_credit), realization.actual_sets) catch {
                trial.deinit();
                return invalid("InvalidDosePolicy");
            };
        }
        const net = if (session.dose) |decision| decision.net else 0;
        if (gap < closest_gap) {
            closest_gap = gap;
            closest_credit = realization.achieved_credit;
            closest_net = net;
        }
        if (net > best_net or (net == best_net and gap < best_gap)) {
            best_net = net;
            session.realization = realization;
            if (best) |*old| old.deinit();
            best = trial;
            best_gap = gap;
            if (gap == 0 and evidence.dose_policy == null) break;
        } else trial.deinit();
    }
    const chosen = if (best) |*value| value else return invalid("InvalidVolumeGoal");
    if (sessionOf(chosen)) |session| {
        var effective = evidence;
        var effective_budget = budget;
        effective_budget.maximum_sets = trials.maximum;
        effective.budget = effective_budget;
        if (session.dose) |*dose| {
            dose.closest_achieved_credit = closest_credit;
            dose.closest_net = closest_net;
            dose.search_exhausted = exhausted;
        }
        if (best_gap > closest_gap) {
            session.realization.?.binding = .marginal_utility;
        } else explainLimit(allocator, session, adjusted, policy, effective, limited, exhausted) catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            return invalid(@errorName(err));
        };
    }
    const result = chosen.*;
    best = null;
    return result;
}

fn needsTemporaryLimit(evidence: CompositionEvidence, muscle_id: model.Id) bool {
    const state = evidence.readiness orelse return false;
    if (state.find(muscle_id)) |local| {
        if (local.status == .substantially_fatigued) return true;
    }
    const threshold = evidence.recovery_policy.reduce_session_when_systemic_below;
    if (threshold) |value| return (state.systemic.readiness orelse recovery.readiness_units) < value;
    return state.systemic.status == .substantially_fatigued;
}

const Trials = struct {
    source: program_intent.PlannedSessionIntent,
    session_policy: hypertrophy.SessionPolicy,
    slots: [planning.solver.max_slots]model.Slot = undefined,
    estimates: [hypertrophy.max_duration_estimates]hypertrophy.CandidateDurationEstimate = undefined,
    index: usize,
    original: u8,
    maximum: u8,

    fn init(source: program_intent.PlannedSessionIntent, session_policy: hypertrophy.SessionPolicy, budget: SetBudget) !Trials {
        if (source.slots.len > planning.solver.max_slots or
            session_policy.duration_estimates.len > hypertrophy.max_duration_estimates or
            !budget.valid())
            return error.InvalidSetBudget;
        for (source.slots, 0..) |slot, i| {
            if (!slot.id.eql(budget.slot_id)) continue;
            var maximum = budget.maximum_sets;
            const original: u8 = switch (slot.progression.method) {
                .rpe_top_set_backoff => return error.FixedPrescription,
                .policy => |method| blk: {
                    const count = progression_policy.setCount(method.config, method.state);
                    if (count < budget.minimum_sets) return error.IncompatibleSetBudget;
                    maximum = @min(maximum, count);
                    break :blk count;
                },
                .double_progression => |method| blk: {
                    const config = method.config;
                    if (config.workingSets == 0 or config.workingSets > 64 or
                        config.advancementCriteria.minimumSuccessfulSets > budget.minimum_sets)
                        return error.IncompatibleSetBudget;
                    for (config.exerciseOverrides) |override| {
                        const criteria = override.advancementCriteria orelse config.advancementCriteria;
                        if (override.workingSets != null or criteria.minimumSuccessfulSets > budget.minimum_sets)
                            return error.IncompatibleSetOverride;
                    }
                    break :blk @intCast(config.workingSets);
                },
            };
            var trials = Trials{
                .source = source,
                .session_policy = session_policy,
                .index = i,
                .original = original,
                .maximum = maximum,
            };
            @memcpy(trials.slots[0..source.slots.len], source.slots);
            return trials;
        }
        return error.UnknownBudgetSlot;
    }

    fn setCount(self: *Trials, count: u8, budget: SetBudget) !void {
        switch (self.slots[self.index].progression.method) {
            .policy => |*method| method.config.setBudget = count,
            .double_progression => |*method| method.config.workingSets = count,
            .rpe_top_set_backoff => return error.FixedPrescription,
        }
        for (self.session_policy.duration_estimates, 0..) |estimate, i| {
            self.estimates[i] = estimate;
            if (!estimate.slot_id.eql(budget.slot_id)) continue;
            if (self.estimates[i].activity) |*activity| {
                if (activity.sets != self.original) return error.InvalidBudgetDuration;
                activity.sets = count;
                continue;
            }
            const delta = @as(i32, count) - self.original;
            const minutes = @as(i32, estimate.minutes) + delta * budget.minutes_per_set;
            if (minutes <= 0 or minutes > std.math.maxInt(u16)) return error.InvalidBudgetDuration;
            self.estimates[i].minutes = @intCast(minutes);
        }
    }

    fn intent(self: *Trials) program_intent.PlannedSessionIntent {
        var value = self.source;
        value.slots = self.slots[0..value.slots.len];
        return value;
    }

    fn policy(self: *Trials) hypertrophy.SessionPolicy {
        var value = self.session_policy;
        value.duration_estimates = self.estimates[0..value.duration_estimates.len];
        return value;
    }
};

fn measure(session: *OwnedSession, budget: SetBudget, original: u8, requested: u64, remaining: u16) Realization {
    var achieved: u64 = 0;
    for (session.impact) |item| {
        if (item.muscle_id.eql(budget.muscle_id)) achieved = item.credit;
    }
    var actual: u8 = 0;
    for (session.plan.slots, session.prescription.recommendation.exercises) |slot, exercise| {
        if (slot.slot_id.eql(budget.slot_id)) actual = @intCast(exercise.sets.len);
    }
    return .{
        .muscle_id = budget.muscle_id,
        .slot_id = budget.slot_id,
        .original_sets = original,
        .actual_sets = actual,
        .requested_credit = requested,
        .achieved_credit = achieved,
        .residual_credit = @as(i64, @intCast(requested)) - @as(i64, @intCast(achieved)),
        .binding = .exact,
        .can_defer = achieved < requested and remaining > 1,
        .impact = session.impact,
    };
}

fn explainLimit(allocator: std.mem.Allocator, session: *OwnedSession, context: problem_builder.SessionContext, policy: hypertrophy.SessionPolicy, evidence: CompositionEvidence, limited: bool, exhausted: bool) !void {
    const result = if (session.realization) |*value| value else return error.InvalidVolumeGoal;
    const budget = evidence.budget orelse return error.InvalidVolumeGoal;
    if (result.residual_credit == 0) return;
    if (result.actual_sets == 0) {
        result.binding = .slot_omitted;
    } else if (result.residual_credit < 0) {
        result.binding = if (result.actual_sets == budget.minimum_sets) .minimum_work else .credit_granularity;
    } else if (limited) {
        result.binding = .recovery_limit;
    } else if (result.actual_sets == budget.maximum_sets) {
        result.binding = .maximum_sets;
    } else {
        const limit = @min(context.constraints.hard_maximum_minutes orelse std.math.maxInt(u16), policy.hard_maximum_minutes orelse std.math.maxInt(u16));
        if (session.plan.metrics.estimated_duration_minutes) |minutes| {
            var increment = budget.minutes_per_set;
            for (session.plan.slots) |slot| {
                if (!slot.slot_id.eql(budget.slot_id)) continue;
                for (policy.duration_estimates) |estimate| {
                    if (!estimate.slot_id.eql(slot.slot_id) or !estimate.exercise_id.eql(slot.exercise_id)) continue;
                    const timing = (estimate.activity orelse continue).timing;
                    increment = try timing.minutes(result.actual_sets + 1) - try timing.minutes(result.actual_sets);
                }
            }
            if ((policy.hard_maximum_minutes != null or context.constraints.hard_maximum_minutes != null) and minutes + increment > limit) {
                result.binding = .time_limit;
                return;
            }
        }
        for (session.plan.slots) |slot| {
            if (!slot.slot_id.eql(budget.slot_id)) continue;
            var additional = try prospective(allocator, session, context.catalog, policy.volume_policy, slot);
            defer additional.deinit();
            if (volume.firstCapConflict(evidence.current_volume, additional.muscles)) |cap| {
                result.cap = cap;
                result.binding = .hard_cap;
                result.can_defer = false;
                return;
            }
        }
        result.binding = if (exhausted) .search_limit else .credit_granularity;
    }
}

fn ownInfeasible(
    backing_allocator: std.mem.Allocator,
    source: model.InfeasiblePlan,
    workspace: *const planning.Workspace,
) Error!OwnedUnsatisfiable {
    var arena = std.heap.ArenaAllocator.init(backing_allocator);
    errdefer arena.deinit();
    const allocator = arena.allocator();
    var failure = source;
    failure.problem_fingerprint = allocator.dupe(u8, source.problem_fingerprint) catch
        return error.OutOfMemory;
    failure.violations = allocator.dupe(model.InfeasibilityViolation, source.violations) catch
        return error.OutOfMemory;
    const rejections = try allocator.dupe(planning.solver.Rejection, workspace.rejections());
    return .{
        .arena = arena,
        .failure = failure,
        .rejections = rejections,
        .rejections_truncated = workspace.rejections_truncated,
    };
}

fn ownSearchExhausted(
    backing_allocator: std.mem.Allocator,
    source: model.SearchExhausted,
) Error!OwnedSearchExhausted {
    var arena = std.heap.ArenaAllocator.init(backing_allocator);
    errdefer arena.deinit();
    var failure = source;
    failure.problem_fingerprint = arena.allocator().dupe(u8, source.problem_fingerprint) catch
        return error.OutOfMemory;
    return .{ .arena = arena, .failure = failure };
}

fn ownPlan(
    backing_allocator: std.mem.Allocator,
    source: model.ResolvedSessionPlan,
    prescription: programming.OwnedRecommendation,
) Error!OwnedSession {
    var owned_prescription = prescription;
    errdefer owned_prescription.deinit();
    var arena = std.heap.ArenaAllocator.init(backing_allocator);
    errdefer arena.deinit();
    const allocator = arena.allocator();
    const slots = allocator.alloc(model.ResolvedSlot, source.slots.len) catch return error.OutOfMemory;
    const omitted = allocator.alloc(model.OmittedSlot, source.omitted_slots.len) catch return error.OutOfMemory;
    const reasons = allocator.alloc(model.DecisionReason, source.reasons.len) catch return error.OutOfMemory;
    for (source.reasons, reasons) |reason, *copy| copy.* = reason;
    for (source.slots, slots) |slot, *copy| {
        copy.* = slot;
        copy.reason_refs = allocator.dupe(u16, slot.reason_refs) catch return error.OutOfMemory;
        copy.alternatives = allocator.dupe(model.CandidateAlternative, slot.alternatives) catch return error.OutOfMemory;
    }
    for (source.omitted_slots, omitted) |item, *copy| {
        copy.* = item;
        copy.reason_refs = allocator.dupe(u16, item.reason_refs) catch return error.OutOfMemory;
    }
    const owned_plan = source;
    var plan = owned_plan;
    plan.slots = slots;
    plan.omitted_slots = omitted;
    plan.reasons = reasons;
    plan.problem_fingerprint = allocator.dupe(u8, source.problem_fingerprint) catch return error.OutOfMemory;
    return .{ .arena = arena, .plan = plan, .prescription = owned_prescription };
}

test {
    _ = execution;
    _ = conditioning;
}

test "composer preserves mixed progression and returns a complete session" {
    const first = training.Exercise{ .id = try .parse("press") };
    const second = training.Exercise{ .id = try .parse("row") };
    const slots = [_]model.Slot{
        .{ .id = try .parse("press-slot"), .selection = .{ .fixed = first.id }, .progression = .{ .state_id = try .parse("press-lane"), .method = .{ .double_progression = .{ .config = testDoubleConfig() } } } },
        .{ .id = try .parse("row-slot"), .selection = .{ .fixed = second.id }, .progression = .{ .state_id = try .parse("row-lane"), .method = .{ .rpe_top_set_backoff = .{ .config = testRpeConfig() } } } },
    };
    const problem: model.PlanningProblem = .{ .origin = testOrigin(), .as_of = try .parse("2026-08-10T12:00:00Z"), .catalog = .{ .exercises = &.{ first, second } }, .slots = &slots };
    var workspace = try planning.Workspace.init(std.testing.allocator, problem, .{});
    defer workspace.deinit();
    var result = try compose(std.testing.allocator, problem, .{}, &workspace, .{});
    switch (result) {
        .successful => |*session| {
            defer session.deinit();
            var executed = try session.finalizeExecution(std.testing.allocator, .{
                .exercises = &.{ .{}, .{} },
                .budget_seconds = 1,
            }, problem.catalog, .firstParty(), null);
            defer executed.deinit();
            try std.testing.expect(executed.plan.conflict.? == .time_budget);
            try std.testing.expectEqual(@as(usize, 2), session.plan.slots.len);
            try std.testing.expectEqual(@as(usize, 2), session.prescription.recommendation.exercises.len);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "composer constrains optional work without rewriting requested workload" {
    const main = training.Exercise{ .id = try .parse("main") };
    const accessory = training.Exercise{ .id = try .parse("accessory") };
    const slots = [_]model.Slot{
        .{ .id = try .parse("main-slot"), .selection = .{ .fixed = main.id }, .progression = testLane("main-lane") },
        .{ .id = try .parse("accessory-slot"), .presence = .optional, .selection = .{ .fixed = accessory.id }, .progression = testLane("accessory-lane") },
    };
    const durations = [_]model.DurationEstimate{
        .{ .slot_id = slots[0].id, .exercise_id = main.id, .minutes = 20 },
        .{ .slot_id = slots[1].id, .exercise_id = accessory.id, .minutes = 15 },
    };
    const problem: model.PlanningProblem = .{
        .origin = testOrigin(),
        .as_of = try .parse("2026-08-10T12:00:00Z"),
        .catalog = .{ .exercises = &.{ main, accessory } },
        .slots = &slots,
        .constraints = .{ .hard_maximum_minutes = 20 },
        .duration_estimates = &durations,
    };
    var workspace = try planning.Workspace.init(std.testing.allocator, problem, .{});
    defer workspace.deinit();
    var result = try compose(std.testing.allocator, problem, .{}, &workspace, .{});
    defer result.deinit();
    const session = switch (result) {
        .constrained => |value| value,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqual(@as(u8, 2), session.plan.workload.target_slot_count);
    try std.testing.expectEqual(@as(u8, 1), session.plan.workload.composed_slot_count);
    try std.testing.expectEqualStrings("accessory-slot", session.plan.omitted_slots[0].slot_id.bytes);

    var over = try session.finalizeExecution(std.testing.allocator, .{
        .exercises = &.{.{ .setup_seconds = 1201 }},
        .budget_seconds = 3600,
    }, problem.catalog, .firstParty(), null);
    defer over.deinit();
    try std.testing.expectEqual(1200, over.plan.conflict.?.time_budget.available_seconds);

    const muscle = try model.Id.parse("chest");
    const policy = volume.CreditPolicy.firstParty();
    const state = volume.State{
        .scope = .all_history,
        .policy_id = policy.id,
        .policy_version = policy.version,
        .contributions = &.{},
        .muscles = &.{.{
            .muscle_id = muscle,
            .target = .{
                .muscle_id = muscle,
                .hard_cap = 0,
                .source = .{ .kind = .program_template, .id = try .parse("template") },
            },
        }},
    };
    const catalog = training.ExerciseCatalog{ .exercises = &.{.{
        .id = main.id,
        .muscle_contributions = &.{.{ .muscle_id = muscle, .role = .primary }},
    }} };
    var capped = try session.finalizeExecution(std.testing.allocator, .{
        .exercises = &.{.{}},
        .rest = .time_saving,
    }, catalog, policy, state);
    defer capped.deinit();
    try std.testing.expectEqual(capped.plan.impact.?[0].credit, capped.plan.conflict.?.volume_cap.proposed);
    var mismatch = policy;
    mismatch.version += 1;
    try std.testing.expectError(error.VolumePolicyMismatch, session.finalizeExecution(
        std.testing.allocator,
        .{ .exercises = &.{.{}} },
        catalog,
        mismatch,
        state,
    ));
}

test "composer reports an unavailable required exercise as unsatisfiable" {
    const available = training.Exercise{ .id = try .parse("available") };
    const slots = [_]model.Slot{.{
        .id = try .parse("required-slot"),
        .selection = .{ .fixed = try .parse("required-unavailable") },
        .progression = testLane("required-lane"),
    }};
    const problem: model.PlanningProblem = .{
        .origin = testOrigin(),
        .as_of = try .parse("2026-08-10T12:00:00Z"),
        .catalog = .{ .exercises = &.{available} },
        .slots = &slots,
    };
    var workspace = try planning.Workspace.init(std.testing.allocator, problem, .{});
    defer workspace.deinit();
    var result = try compose(std.testing.allocator, problem, .{}, &workspace, .{});
    defer result.deinit();
    const failure = switch (result) {
        .unsatisfiable => |value| value,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expect(failure.failure.violations[0] == .required_slot_has_no_eligible_candidate);
}

test "volume-aware planner avoids indirect caps and prioritizes remaining targets" {
    const chest = try primitives.Id.parse("chest");
    const triceps = try primitives.Id.parse("triceps");
    const bench = training.Exercise{ .id = try .parse("bench"), .muscle_contributions = &.{
        .{ .muscle_id = chest, .role = .primary },
        .{ .muscle_id = triceps, .role = .secondary },
    } };
    const fly = training.Exercise{ .id = try .parse("fly"), .muscle_contributions = &.{
        .{ .muscle_id = chest, .role = .primary },
    } };
    const row = training.Exercise{ .id = try .parse("row"), .muscle_contributions = &.{} };
    const targets = [_]volume.Target{
        .{ .muscle_id = chest, .minimum = 3 * volume.units_per_set, .source = .{ .kind = .program_strategy, .id = try .parse("strategy") } },
        .{ .muscle_id = triceps, .hard_cap = 0, .source = .{ .kind = .program_strategy, .id = try .parse("strategy") } },
    };
    var current = try volume.calculate(std.testing.allocator, .{
        .catalog = .{ .exercises = &.{ bench, fly, row } },
        .targets = &targets,
    });
    defer current.deinit();
    const slots = [_]model.Slot{.{
        .id = try .parse("adaptive"),
        .selection = .{ .adaptive = .{} },
        .progression = testLane("lane"),
    }};
    const problem: model.PlanningProblem = .{
        .origin = testOrigin(),
        .as_of = try .parse("2026-08-10T12:00:00Z"),
        .catalog = .{ .exercises = &.{ bench, fly, row } },
        .slots = &slots,
        .objectives = &.{.{ .muscle_priority = .{ .muscle_id = chest, .weight = 2 } }},
        .volume_context = .{ .state = current.state, .policy = .firstParty() },
    };
    var workspace = try planning.Workspace.init(std.testing.allocator, problem, .{});
    defer workspace.deinit();
    const solved = try planning.solve(problem, .{}, &workspace);
    const resolved = switch (solved) {
        .resolved => |value| value,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqualStrings("fly", resolved.slots[0].exercise_id.bytes);
}

fn testLane(state_id: []const u8) @import("progression/root.zig").Lane {
    return .{
        .state_id = .{ .bytes = state_id },
        .method = .{ .double_progression = .{ .config = testDoubleConfig() } },
    };
}

fn testDoubleConfig() double_progression.Config {
    return .{ .repRange = .{ .min = 8, .max = 12 }, .workingSets = 1, .advancementCriteria = .{ .minimumSuccessfulSets = 1, .minimumRepetitions = 12 }, .initialLoad = .{ .amount = "45", .unit = "lb" }, .loadIncrement = .{ .amount = "5", .unit = "lb" }, .failurePolicy = .{ .onPartial = .hold, .onFailure = .regress, .regressionAmount = .{ .amount = "5", .unit = "lb" } }, .rounding = .{ .mode = .nearest, .quantum = .{ .amount = "2.5", .unit = "lb" } } };
}

fn testRpeConfig() rpe.Config {
    return .{ .initialEstimatedOneRepMax = .{ .amount = "225", .unit = "lb" }, .topSetRepetitions = 5, .targetRpe = "8.0", .backoff = .{ .calculation = .percentage_of_top_set, .percentage = "90", .repetitions = 8, .setCount = 1 }, .rounding = .{ .mode = .nearest, .quantum = .{ .amount = "2.5", .unit = "lb" } }, .exertionPolicy = .{ .tolerance = "0.5", .onOvershoot = .decrease_estimate, .onUndershoot = .increase_estimate, .estimateAdjustmentPercentage = "2.5" }, .estimationFormula = .epley };
}

fn testOrigin() model.Origin {
    return .{ .definition_id = .{ .bytes = "program" }, .definition_version = 1, .definition_fingerprint = "fingerprint", .instance_id = .{ .bytes = "instance" }, .occurrence_id = .{ .bytes = "occurrence" }, .block_id = .{ .bytes = "block" }, .role_id = .{ .bytes = "role" }, .planning_state_revision = 1, .strategy = .fixed };
}

test "composer realizes mixed prescriptions under time, indirect caps and temporary fatigue" {
    const allocator = std.testing.allocator;
    const chest = try model.Id.parse("chest");
    const triceps = try model.Id.parse("triceps");
    const bench = training.Exercise{ .id = try .parse("bench"), .muscle_contributions = &.{
        .{ .muscle_id = chest, .role = .primary },
        .{ .muscle_id = triceps, .role = .secondary },
    } };
    const press = training.Exercise{ .id = try .parse("press"), .muscle_contributions = bench.muscle_contributions };
    const catalog = training.ExerciseCatalog{ .exercises = &.{ bench, press } };
    var lane = testLane("variable");
    lane.method.double_progression.config.workingSets = 3;
    const main_id = try model.Id.parse("main");
    const slots = [_]model.Slot{
        .{
            .id = main_id,
            .selection = .{ .fixed = bench.id },
            .progression = .{
                .state_id = try .parse("fixed"),
                .method = .{ .rpe_top_set_backoff = .{ .config = testRpeConfig() } },
            },
        },
        .{
            .id = try .parse("accessory"),
            .presence = .optional,
            .selection = .{ .adaptive = .{
                .universe = .{ .allowlist = .{ .exercise_ids = &.{press.id} } },
            } },
            .progression = lane,
            .ordering = .{ .after_slot_ids = &.{main_id} },
        },
    };
    const intent = program_intent.PlannedSessionIntent{
        .definition_id = try .parse("program"),
        .definition_version = 1,
        .definition_fingerprint = "fingerprint",
        .instance_id = try .parse("instance"),
        .occurrence_id = try .parse("occurrence"),
        .block_id = try .parse("block"),
        .role_id = try .parse("role"),
        .planning_state_revision = 1,
        .strategy = .adaptive_hypertrophy,
        .slots = &slots,
    };
    const context = problem_builder.SessionContext{ .as_of = try .parse("2026-08-10T12:00:00Z"), .catalog = catalog };
    const budget = SetBudget{ .muscle_id = chest, .slot_id = slots[1].id, .minimum_sets = 2, .maximum_sets = 5, .minutes_per_set = 3 };
    const Case = struct {
        goal: u64 = 6,
        dose: ?DosePolicyV1 = null,
        cap: u64 = 4_000_000,
        minutes: u16 = 45,
        sets: u8,
        binding: Binding,
        fatigued: bool = false,
        timed: bool = false,
        exposures: u16 = 1,
    };
    for ([_]Case{
        .{ .sets = 4, .binding = .exact },
        .{ .sets = 3, .binding = .marginal_utility, .goal = 12, .exposures = 2, .dose = .{ .window_step = 10_000_000, .session_step = 5_000_000, .cost_per_set = 3_000_000 } },
        .{ .sets = 4, .binding = .exact, .dose = .{ .window_step = 10_000_000, .cost_per_set = 3_000_000 } },
        .{ .sets = 2, .goal = 4, .binding = .exact },
        .{ .sets = 2, .goal = 2, .binding = .minimum_work },
        .{ .sets = 5, .goal = 8, .binding = .maximum_sets },
        .{ .sets = 3, .minutes = 30, .goal = 12, .exposures = 2, .binding = .time_limit },
        .{ .sets = 3, .cap = 2_500_000, .binding = .hard_cap },
        .{ .sets = 3, .minutes = 30, .binding = .time_limit },
        .{ .sets = 2, .fatigued = true, .binding = .recovery_limit },
        .{ .sets = 3, .timed = true, .minutes = 29, .binding = .time_limit },
        .{ .sets = 4, .timed = true, .minutes = 30, .binding = .exact },
        .{ .sets = 4, .timed = true, .minutes = 31, .binding = .exact },
        .{ .sets = 2, .timed = true, .minutes = 60, .fatigued = true, .binding = .recovery_limit },
    }) |case| {
        const source = volume.TargetSource{ .kind = .program_strategy, .id = intent.definition_id };
        const targets = [_]volume.Target{
            .{
                .muscle_id = chest,
                .preferred_minimum = case.goal * volume.units_per_set,
                .desired_exposures = case.exposures,
                .source = source,
            },
            .{ .muscle_id = triceps, .hard_cap = case.cap, .source = source },
        };
        var current = try volume.calculate(allocator, .{ .catalog = catalog, .targets = &targets });
        defer current.deinit();
        var readiness = try recovery.evaluate(allocator, .{ .catalog = catalog, .history = .{}, .volume_state = current.state, .as_of = context.as_of });
        defer readiness.deinit();
        if (case.fatigued) {
            readiness.state.systemic.status = .substantially_fatigued;
            readiness.state.systemic.readiness = 100_000;
        }
        const policy = hypertrophy.SessionPolicy{ .volume_targets = &targets, .hard_maximum_minutes = case.minutes, .duration_estimates = &.{
            .{ .slot_id = slots[0].id, .exercise_id = bench.id, .minutes = 20 },
            .{
                .slot_id = slots[1].id,
                .exercise_id = press.id,
                .minutes = if (case.timed) 0 else 10,
                .activity = if (case.timed) .{
                    .sets = 3,
                    .timing = .{
                        .active_seconds = 45,
                        .rest_seconds = 90,
                        .setup_seconds = 60,
                        .transition_seconds = 60,
                    },
                } else null,
            },
        } };
        var result = try composeWithEvidence(allocator, intent, context, policy, .{}, .{}, .{
            .current_volume = current.state,
            .readiness = readiness.state,
            .dose_policy = case.dose,
            .budget = budget,
        });
        defer result.deinit();
        const session = sessionOf(&result) orelse return error.TestUnexpectedResult;
        const realized = session.realization orelse return error.TestExpectedNonNull;
        try std.testing.expectEqual(case.binding, realized.binding);
        if (case.dose != null) {
            try std.testing.expectEqual(4 * realized.achieved_credit, session.dose.?.benefit);
            try std.testing.expectEqual(@as(u64, case.sets) * 3_000_000, session.dose.?.cost);
        }
        if (case.binding == .time_limit) {
            const trace = @import("trace.zig");
            var arena = std.heap.ArenaAllocator.init(allocator);
            defer arena.deinit();
            var builder = try trace.Builder.init(arena.allocator(), true);
            trace.realization(&builder, realized, null);
            const graph = try builder.finish();
            try std.testing.expectEqualStrings("time_limit", graph.nodes[0].reason.?);
            try std.testing.expectEqual(realized.requested_credit, try std.fmt.parseInt(u64, graph.nodes[0].before.?, 10));
            try std.testing.expectEqual(realized.achieved_credit, try std.fmt.parseInt(u64, graph.nodes[0].after.?, 10));
            try std.testing.expect(realized.achieved_credit < realized.requested_credit);
        }
        try std.testing.expectEqual(case.sets, realized.actual_sets);
        if (case.timed) {
            const expected: u32 = switch (case.sets) {
                2 => 25,
                3 => 28,
                4 => 30,
                else => unreachable,
            };
            try std.testing.expectEqual(expected, session.plan.metrics.estimated_duration_minutes.?);
        }
        try std.testing.expectEqual((@as(u64, case.sets) + 2) * volume.units_per_set, realized.achieved_credit);
        try std.testing.expectEqual(case.goal * volume.units_per_set / case.exposures, realized.requested_credit);
        try std.testing.expectEqual(case.exposures > 1, realized.can_defer);
        try std.testing.expect(session.plan.metrics.estimated_duration_minutes.? <= case.minutes);
        try std.testing.expect(volume.firstCapConflict(current.state, realized.impact) == null);
        if (case.binding == .hard_cap) try std.testing.expect(realized.cap.?.muscle_id.eql(triceps));
        const exercises = session.prescription.recommendation.exercises;
        try std.testing.expectEqualStrings("top", exercises[0].sets[0].kind);
        try std.testing.expectEqualStrings("backoff", exercises[0].sets[1].kind);
        try std.testing.expectEqual(case.sets, exercises[1].sets.len);
        try std.testing.expectEqual(3, slots[1].progression.method.double_progression.config.workingSets);
    }
}

test "composer fails closed when prospective impact is unavailable" {
    const allocator = std.testing.allocator;
    const exercise = training.Exercise{ .id = try .parse("press") };
    const catalog = training.ExerciseCatalog{ .exercises = &.{exercise} };
    const slot = model.Slot{
        .id = try .parse("main"),
        .selection = .{ .fixed = exercise.id },
        .progression = testLane("fixed"),
    };
    const intent = program_intent.PlannedSessionIntent{
        .definition_id = try .parse("program"),
        .definition_version = 1,
        .definition_fingerprint = "fingerprint",
        .instance_id = try .parse("instance"),
        .occurrence_id = try .parse("occurrence"),
        .block_id = try .parse("block"),
        .role_id = try .parse("role"),
        .planning_state_revision = 1,
        .strategy = .adaptive_hypertrophy,
        .slots = &.{slot},
    };
    const context = problem_builder.SessionContext{
        .as_of = try .parse("2026-08-10T12:00:00Z"),
        .catalog = catalog,
    };
    var current = try volume.calculate(allocator, .{ .catalog = catalog });
    defer current.deinit();
    // The legacy entry point has a separate accounting catalog. A missing
    // prescription in that catalog used to produce an unchecked success.
    var result = try composeIntentWithVolume(allocator, intent, context, .{}, .{}, .{}, .{ .exercises = &.{} }, current.state);
    defer result.deinit();
    try std.testing.expectEqualStrings("MissingExercise", result.composition.invalid.code);

    var budget = SetBudget{
        .muscle_id = try .parse("chest"),
        .slot_id = slot.id,
        .minimum_sets = 1,
        .maximum_sets = 8,
        .minutes_per_set = 1,
    };
    _ = try Trials.init(intent, .{}, budget);
    budget.maximum_sets += 1;
    try std.testing.expectError(error.InvalidSetBudget, Trials.init(intent, .{}, budget));
    budget.maximum_sets = 1;
    _ = try Trials.init(intent, .{}, budget);
    budget.minimum_sets = 0;
    try std.testing.expectError(error.InvalidSetBudget, Trials.init(intent, .{}, budget));
}

test "policy budgets preserve top sets and credit a technique as one working set" {
    const allocator = std.testing.allocator;
    const chest = try model.Id.parse("chest");
    const bench = training.Exercise{ .id = try .parse("bench"), .muscle_contributions = &.{
        .{ .muscle_id = chest, .role = .primary },
    } };
    const fly = training.Exercise{ .id = try .parse("fly"), .muscle_contributions = bench.muscle_contributions };
    const catalog = training.ExerciseCatalog{ .exercises = &.{ bench, fly } };
    const main = try model.Id.parse("bench-slot");
    const slots = [_]model.Slot{
        .{ .id = main, .selection = .{ .fixed = bench.id }, .progression = .{
            .state_id = try .parse("bench-lane"),
            .method = .{ .policy = .{ .config = .{
                .family = .top_backoff,
                .workingSets = 2,
                .initialLoad = .{ .amount = "100", .unit = "kg" },
                .loadIncrement = .{ .amount = "5", .unit = "kg" },
            } } },
        } },
        .{
            .id = try .parse("fly-slot"),
            .selection = .{ .fixed = fly.id },
            .ordering = .{ .after_slot_ids = &.{main} },
            .progression = .{
                .state_id = try .parse("fly-lane"),
                .method = .{ .policy = .{ .config = .{
                    .family = .dynamic_double,
                    .workingSets = 3,
                    .initialLoad = .{ .amount = "20", .unit = "kg" },
                    .loadIncrement = .{ .amount = "1", .unit = "kg" },
                    .technique = .{ .kind = .drop_set, .segments = &.{
                        .{ .repetitions = 6, .loadPercentage = 80 },
                        .{ .repetitions = 4, .loadPercentage = 60 },
                    } },
                } } },
            },
        },
    };
    const intent = program_intent.PlannedSessionIntent{
        .definition_id = try .parse("program"),
        .definition_version = 1,
        .definition_fingerprint = "fingerprint",
        .instance_id = try .parse("instance"),
        .occurrence_id = try .parse("occurrence"),
        .block_id = try .parse("block"),
        .role_id = try .parse("role"),
        .planning_state_revision = 1,
        .strategy = .adaptive_hypertrophy,
        .slots = &slots,
    };
    const context = problem_builder.SessionContext{
        .as_of = try .parse("2026-08-10T12:00:00Z"),
        .catalog = catalog,
    };
    for (slots, 0..) |slot, index| {
        const goal_sets: u64 = if (index == 0) 4 else 3;
        const goal = goal_sets * volume.units_per_set;
        const targets = [_]volume.Target{.{
            .muscle_id = chest,
            .preferred_minimum = goal,
            .hard_cap = goal,
            .source = .{ .kind = .program_strategy, .id = intent.definition_id },
        }};
        var current = try volume.calculate(allocator, .{ .catalog = catalog, .targets = &targets });
        defer current.deinit();
        var budget = SetBudget{
            .muscle_id = chest,
            .slot_id = slot.id,
            .minimum_sets = 1,
            .maximum_sets = 5,
            .minutes_per_set = 2,
        };
        var result = try composeWithEvidence(allocator, intent, context, .{
            .volume_targets = &targets,
        }, .{}, .{}, .{ .current_volume = current.state, .budget = budget });
        defer result.deinit();
        const session = sessionOf(&result) orelse return error.TestUnexpectedResult;
        try std.testing.expectEqual(goal, session.realization.?.achieved_credit);
        try std.testing.expectEqual(1, session.realization.?.actual_sets);
        const exercises = session.prescription.recommendation.exercises;
        try std.testing.expectEqualStrings("top", exercises[0].sets[0].kind);
        if (index == 1) try std.testing.expectEqualStrings("backoff", exercises[0].sets[1].kind);
        const accessory = exercises[1].sets;
        try std.testing.expectEqual(2, accessory[accessory.len - 1].technique.?.segments.len);
        try std.testing.expect(slot.progression.method.policy.config.setBudget == null);
        budget.minimum_sets = slot.progression.method.policy.config.workingSets + 1;
        try std.testing.expectError(error.IncompatibleSetBudget, Trials.init(intent, .{}, budget));
    }
}

test "continuation respects travel inventory, lost equipment, and a shortened fixed role" {
    const allocator = std.testing.allocator;
    const dumbbell = try model.Id.parse("dumbbell");
    const barbell = try model.Id.parse("barbell");
    const chest = try model.Id.parse("chest");
    const main = training.Exercise{
        .id = try .parse("press"),
        .equipment_ids = &.{dumbbell},
        .muscle_contributions = &.{.{ .muscle_id = chest, .role = .primary }},
    };
    const extra = training.Exercise{ .id = try .parse("curl") };
    const slots = [_]model.Slot{
        .{ .id = try .parse("main"), .selection = .{ .fixed = main.id }, .progression = testLane("A") },
        .{ .id = try .parse("optional"), .presence = .optional, .selection = .{ .fixed = extra.id }, .progression = testLane("B") },
    };
    const intent = program_intent.PlannedSessionIntent{
        .definition_id = try .parse("program"),
        .definition_version = 1,
        .definition_fingerprint = "fingerprint",
        .instance_id = try .parse("instance"),
        .occurrence_id = try .parse("occurrence"),
        .block_id = try .parse("block"),
        .role_id = try .parse("role"),
        .planning_state_revision = 1,
        .strategy = .fixed,
        .slots = &slots,
    };
    const profile = athlete_profile.AthleteProfile{
        .id = "athlete",
        .locations = &.{.{ .id = "hotel", .equipment = &.{.{ .equipment_id = "dumbbell" }} }},
    };
    const today = athlete_profile.Context{ .location_id = "hotel", .available_minutes = 30 };
    var hotel = try athlete_profile.resolve(allocator, profile, .{}, today, .{});
    defer hotel.deinit();
    var request = ContinuationRequest{
        .context = .{
            .as_of = try .parse("2026-08-12T12:00:00Z"),
            .catalog = .{ .exercises = &.{ main, extra } },
        },
        .availability = hotel.value,
        .policy = .{
            .available_equipment_ids = &.{barbell},
            .duration_estimates = &.{
                .{ .slot_id = slots[0].id, .exercise_id = main.id, .minutes = 20 },
                .{ .slot_id = slots[1].id, .exercise_id = extra.id, .minutes = 15 },
            },
        },
    };
    var result = try composeContinuation(allocator, intent, request);
    defer result.deinit();
    try std.testing.expect(result == .composition and result.composition == .constrained);
    const session = result.composition.constrained;
    try std.testing.expect(session.plan.slots[0].exercise_id.eql(main.id));
    try std.testing.expect(session.plan.omitted_slots[0].slot_id.eql(slots[1].id));
    try std.testing.expectEqual(20, session.plan.metrics.estimated_duration_minutes.?);
    try std.testing.expectEqual(1, session.prescription.recommendation.exercises[0].sets.len);

    var lost = try athlete_profile.resolve(allocator, profile, .{}, today, .{
        .equipment = .{ .removals = &.{"dumbbell"} },
    });
    defer lost.deinit();
    request.availability = lost.value;
    request.policy.available_equipment_ids = &.{dumbbell};
    var blocked = try composeContinuation(allocator, intent, request);
    defer blocked.deinit();
    try std.testing.expect(blocked.composition == .unsatisfiable);
    const violation = blocked.composition.unsatisfiable.failure.violations[0];
    try std.testing.expect(violation.required_slot_has_no_eligible_candidate.eql(slots[0].id));

    request.availability = hotel.value;
    request.policy.duration_estimates = &.{};
    var unknown = try composeContinuation(allocator, intent, request);
    defer unknown.deinit();
    try std.testing.expect(unknown.composition == .unsatisfiable);

    request.availability = null;
    request.policy.hard_maximum_minutes = null;
    const target = volume.Target{
        .muscle_id = chest,
        .hard_cap = 0,
        .source = .{ .kind = .program_strategy, .id = intent.definition_id },
    };
    var current = try volume.calculate(allocator, .{
        .catalog = request.context.catalog,
        .targets = &.{target},
    });
    defer current.deinit();
    request.evidence = .{ .current_volume = current.state };
    var capped = try composeContinuation(allocator, intent, request);
    defer capped.deinit();
    try std.testing.expect(capped.composition == .unsatisfiable);
    const cap = capped.composition.unsatisfiable.failure.violations[0].volume_cap_prevents_required_slot;
    try std.testing.expect(cap.muscle_id.eql(chest));
    try std.testing.expectEqual(0, cap.hard_cap);

    var readiness = try recovery.evaluate(allocator, .{
        .catalog = request.context.catalog,
        .history = .{},
        .volume_state = current.state,
        .as_of = try .parse("2026-08-10T12:00:00Z"),
    });
    defer readiness.deinit();
    if (request.evidence) |*value| value.readiness = readiness.state else return error.TestExpectedNonNull;
    var stale = try composeContinuation(allocator, intent, request);
    defer stale.deinit();
    try std.testing.expectEqualStrings("RecoveryContextMismatch", stale.composition.invalid.code);
}

test "experimental dose has decreasing marginal tiers and no frequency multiplier" {
    const unit = volume.units_per_set;
    const weekly = DosePolicyV1{ .window_step = 4 * unit, .cost_per_set = unit };
    const whole = try weekly.evaluate(0, 12 * unit, 12);
    try std.testing.expectEqual(28 * unit, whole.benefit);
    for (2..7) |visits| {
        var completed: u64 = 0;
        var benefit: u64 = 0;
        for (0..visits) |i| {
            const next = 12 * unit * (i + 1) / visits;
            benefit += (try weekly.evaluate(completed, next - completed, 0)).benefit;
            completed = next;
        }
        try std.testing.expectEqual(whole.benefit, benefit);
    }
    var combined = weekly;
    combined.session_step = weekly.window_step;
    try std.testing.expectEqual(whole.benefit, (try combined.evaluate(0, 12 * unit, 12)).benefit);
    try std.testing.expectEqual(3 * unit, (try weekly.evaluate(3 * unit + unit / 2, unit, 1)).benefit);
    try std.testing.expectEqual(unit, (try weekly.evaluate(volume.max_state_credit, unit, 1)).benefit);
    try std.testing.expectError(error.InvalidDosePolicy, weekly.evaluate(0, volume.max_state_credit + 1, 1));
    combined.session_step = 0;
    try std.testing.expectError(error.InvalidDosePolicy, combined.evaluate(0, unit, 1));
}
