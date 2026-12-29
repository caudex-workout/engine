//! Deterministic, explainable estimates of training readiness.
//!
//! Readiness is a policy-relative estimate derived from completed training and
//! host observations. It is not a measurement of biological recovery. Volume
//! credit is consumed from `volume.State`; this module never recreates volume
//! accounting or treats prescribed work as completed work.

const std = @import("std");
const primitives = @import("primitives.zig");
const training = @import("training.zig");
const volume = @import("volume.zig");
const activity = @import("activity.zig");
const cardio = @import("conditioning.zig");

pub const readiness_units: u32 = 1_000_000;
pub const max_observations: usize = 512;
pub const max_completed_sets: usize = volume.max_contributions;
pub const max_factors: usize = 2 * volume.max_contributions + max_observations + 3;

pub const Confidence = enum { low, moderate, high };
pub const Status = enum { unknown, highly_ready, sufficiently_ready, partially_recovered, substantially_fatigued };
pub const Direction = enum { increased_readiness, decreased_readiness, reduced_confidence, conflicting };
pub const Level = enum(u8) { very_low, low, moderate, high, very_high };

pub const Subject = union(enum) {
    muscle: primitives.Id,
    systemic,
};

pub const ObservationKind = enum {
    soreness,
    subjective_readiness,
    perceived_fatigue,
    sleep_quality,
    performance_relative_to_expected,
};

/// Temporary host evidence. `valid_for_seconds` is explicit so an observation
/// cannot silently become permanent. A later observation does not mutate an
/// earlier one; evaluation uses all non-expired evidence in the bounded window.
pub const Observation = struct {
    id: primitives.Id,
    subject: Subject,
    kind: ObservationKind,
    level: Level,
    observed_at: primitives.Timestamp,
    valid_for_seconds: u32,
    uncertain: bool = false,
};

/// Per-workout mechanical work from measured mean watts × actual elapsed seconds.
/// Version 1 charges one readiness millionth per joule, capped per workout.
pub const ConditioningEvidence = struct {
    workout_id: primitives.Id,
    observed_at: primitives.Timestamp,
    version: u16 = 1,
    joules: u64,
};

pub const Policy = struct {
    id: primitives.Id,
    version: u32,
    evidence_window_seconds: u32 = 7 * 24 * 60 * 60,
    local_recovery_seconds: u32 = 72 * 60 * 60,
    systemic_recovery_seconds: u32 = 48 * 60 * 60,
    /// Readiness deficit caused by one stress-unit at age zero. These are
    /// transparent programming coefficients, not physiological constants.
    local_capacity_credit: u64 = 4 * volume.units_per_set,
    systemic_set_cost: u32 = readiness_units / 12,

    pub fn firstParty() Policy {
        return .{ .id = .{ .bytes = "caudex.baseline-recovery" }, .version = 1 };
    }
};

pub const FactorCode = enum {
    recent_completed_training,
    elapsed_recovery,
    soreness_observation,
    readiness_observation,
    fatigue_observation,
    sleep_observation,
    performance_observation,
    missing_effort,
    missing_exercise_demand,
    contradictory_observations,
    no_usable_evidence,
    external_activity,
};

/// Structured provenance points back to real canonical source evidence.
pub const Factor = struct {
    code: FactorCode,
    direction: Direction,
    subject: Subject,
    observed_at: ?primitives.Timestamp = null,
    workout_id: ?primitives.Id = null,
    exercise_id: ?primitives.Id = null,
    set_id: ?primitives.Id = null,
    observation_id: ?primitives.Id = null,
    activity_report: ?*const activity.Report = null,
    /// Policy-relative contribution in readiness millionths. This is an
    /// explanatory contribution, not a probability or biological percentage.
    magnitude: u32 = 0,
};

pub const LocalState = struct {
    muscle_id: primitives.Id,
    readiness: ?u32,
    fatigue: ?u32,
    status: Status,
    confidence: Confidence,
    last_meaningful_exposure: ?primitives.Timestamp,
    recent_training_stress: u64,
    factors: []const Factor,
};

pub const SystemicState = struct {
    readiness: ?u32,
    fatigue: ?u32,
    status: Status,
    confidence: Confidence,
    recent_training_stress: u64,
    factors: []const Factor,
};

pub const State = struct {
    policy_id: primitives.Id,
    policy_version: u32,
    as_of: primitives.Timestamp,
    source_volume_policy_id: primitives.Id,
    source_volume_policy_version: u32,
    muscles: []const LocalState,
    systemic: SystemicState,

    pub fn find(self: State, muscle_id: primitives.Id) ?*const LocalState {
        for (self.muscles) |*item| if (item.muscle_id.eql(muscle_id)) return item;
        return null;
    }
};

pub const OwnedState = struct {
    arena: std.heap.ArenaAllocator,
    state: State,

    pub fn deinit(self: *OwnedState) void {
        self.arena.deinit();
        self.* = undefined;
    }
};

pub const Inputs = struct {
    as_of: primitives.Timestamp,
    catalog: training.ExerciseCatalog,
    history: training.HistorySnapshot,
    volume_state: volume.State,
    observations: []const Observation = &.{},
    /// At most max_observations distinct workouts. Omit to disable conditioning stress.
    conditioning: []const ConditioningEvidence = &.{},
    external: activity.Input = .{},
    policy: Policy = Policy.firstParty(),
};

pub const EvaluateError = error{
    OutOfMemory,
    InvalidPolicy,
    InvalidActivity,
    TooManyObservations,
    MissingExercise,
    MissingCompletedContribution,
    FutureEvidence,
    InvalidObservation,
    DuplicateObservation,
    TooMuchHistory,
    TooManyFactors,
    Overflow,
};

pub fn evaluate(backing_allocator: std.mem.Allocator, inputs: Inputs) EvaluateError!OwnedState {
    try validate(inputs);
    var arena = std.heap.ArenaAllocator.init(backing_allocator);
    errdefer arena.deinit();
    const allocator = arena.allocator();

    var local_states = std.ArrayList(LocalState).empty;
    for (inputs.volume_state.muscles) |muscle| {
        try local_states.append(allocator, try evaluateLocal(allocator, inputs, muscle.muscle_id));
    }
    for (inputs.observations) |observation| switch (observation.subject) {
        .muscle => |muscle_id| {
            for (local_states.items) |state| if (state.muscle_id.eql(muscle_id)) break else {} else try local_states.append(allocator, try evaluateLocal(allocator, inputs, muscle_id));
        },
        .systemic => {},
    };
    std.mem.sort(LocalState, local_states.items, {}, lessLocal);
    const systemic = try evaluateSystemic(allocator, inputs);
    return .{ .arena = arena, .state = .{
        .policy_id = inputs.policy.id,
        .policy_version = inputs.policy.version,
        .as_of = inputs.as_of,
        .source_volume_policy_id = inputs.volume_state.policy_id,
        .source_volume_policy_version = inputs.volume_state.policy_version,
        .muscles = try local_states.toOwnedSlice(allocator),
        .systemic = systemic,
    } };
}

fn evaluateLocal(allocator: std.mem.Allocator, inputs: Inputs, muscle_id: primitives.Id) EvaluateError!LocalState {
    var factors = std.ArrayList(Factor).empty;
    var deficit: u64 = 0;
    var stress: u64 = 0;
    var last_exposure: ?primitives.Timestamp = null;
    var completed_count: u32 = 0;
    var effort_count: u32 = 0;
    var demand_count: u32 = 0;

    for (inputs.volume_state.contributions) |contribution| {
        if (contribution.phase != .completed or !contribution.muscle_id.eql(muscle_id)) continue;
        const source = findContributionSource(inputs.history, contribution) orelse
            return error.MissingCompletedContribution;
        const age = try evidenceAge(inputs.as_of, source.at);
        if (age > inputs.policy.evidence_window_seconds) continue;
        const exercise = inputs.catalog.find(contribution.exercise_id) orelse return error.MissingExercise;
        const demand = localDemand(exercise.*);
        if (demand.known) demand_count += 1;
        const effort = effortMultiplier(source.set.*);
        if (effort.known) effort_count += 1;
        const transformed = try scaleCredit(contribution.credit, demand.multiplier, effort.multiplier);
        stress = std.math.add(u64, stress, transformed) catch return error.Overflow;
        const initial = @min(@as(u64, readiness_units), transformed * readiness_units / inputs.policy.local_capacity_credit);
        const remaining = linearRemaining(initial, age, inputs.policy.local_recovery_seconds);
        deficit = @min(@as(u64, readiness_units), deficit + remaining);
        completed_count += 1;
        if (last_exposure == null or last_exposure.?.before(source.at))
            last_exposure = source.at;
        try appendFactor(&factors, allocator, .{
            .code = .recent_completed_training,
            .direction = .decreased_readiness,
            .subject = .{ .muscle = muscle_id },
            .observed_at = source.at,
            .workout_id = contribution.workout_id,
            .exercise_id = contribution.exercise_id,
            .set_id = contribution.set_id,
            .magnitude = @intCast(remaining),
        });
        if (age != 0 and initial > remaining) try appendFactor(&factors, allocator, .{
            .code = .elapsed_recovery,
            .direction = .increased_readiness,
            .subject = .{ .muscle = muscle_id },
            .observed_at = inputs.as_of,
            .magnitude = @intCast(initial - remaining),
        });
    }

    var uncertain = false;
    var observation_count: u32 = 0;
    var positive = false;
    var negative = false;
    for (inputs.observations) |observation| {
        const observed_muscle = switch (observation.subject) {
            .muscle => |id| id,
            .systemic => continue,
        };
        if (!observed_muscle.eql(muscle_id) or !try observationActive(inputs, observation)) continue;
        uncertain = uncertain or observation.uncertain;
        observation_count += 1;
        try applyObservation(&deficit, &factors, allocator, observation);
        const effect = observationEffect(observation);
        positive = positive or effect < 0;
        negative = negative or effect > 0;
    }
    if (positive and negative) try appendFactor(&factors, allocator, .{
        .code = .contradictory_observations,
        .direction = .conflicting,
        .subject = .{ .muscle = muscle_id },
    });
    const evidence_count = completed_count + observation_count;
    if (evidence_count == 0) try appendFactor(&factors, allocator, .{
        .code = .no_usable_evidence,
        .direction = .reduced_confidence,
        .subject = .{ .muscle = muscle_id },
    });
    if (completed_count != 0 and effort_count != completed_count) try appendFactor(&factors, allocator, .{
        .code = .missing_effort,
        .direction = .reduced_confidence,
        .subject = .{ .muscle = muscle_id },
    });
    if (completed_count != 0 and demand_count != completed_count) try appendFactor(&factors, allocator, .{
        .code = .missing_exercise_demand,
        .direction = .reduced_confidence,
        .subject = .{ .muscle = muscle_id },
    });
    const score: ?u32 = if (evidence_count == 0) null else @intCast(readiness_units - @min(deficit, readiness_units));
    return .{
        .muscle_id = muscle_id,
        .readiness = score,
        .fatigue = if (score) |value| readiness_units - value else null,
        .status = status(score),
        .confidence = if (uncertain) .low else confidence(completed_count, observation_count, effort_count, demand_count, positive and negative),
        .last_meaningful_exposure = last_exposure,
        .recent_training_stress = stress,
        .factors = try factors.toOwnedSlice(allocator),
    };
}

fn evaluateSystemic(allocator: std.mem.Allocator, inputs: Inputs) EvaluateError!SystemicState {
    var factors = std.ArrayList(Factor).empty;
    var deficit: u64 = 0;
    var stress: u64 = 0;
    var completed_count: u32 = 0;
    var effort_count: u32 = 0;
    var demand_count: u32 = 0;
    for (inputs.history.workouts) |workout| {
        for (workout.exercises) |completed_exercise| {
            const exercise = inputs.catalog.find(completed_exercise.exercise_id) orelse return error.MissingExercise;
            const demand = systemicDemand(exercise.*);
            for (completed_exercise.sets) |*set| {
                if (set.status == .skipped or cardio.isPhaseKind(set.kind)) continue;
                const at = set.completed_at orelse workout.completed_at;
                const age = try evidenceAge(inputs.as_of, at);
                if (age > inputs.policy.evidence_window_seconds) continue;
                const effort = effortMultiplier(set.*);
                if (effort.known) effort_count += 1;
                if (demand.known) demand_count += 1;
                const set_stress = @as(u64, inputs.policy.systemic_set_cost) * demand.multiplier * effort.multiplier / 1_000_000;
                stress = std.math.add(u64, stress, set_stress) catch return error.Overflow;
                const remaining = linearRemaining(set_stress, age, inputs.policy.systemic_recovery_seconds);
                deficit = @min(@as(u64, readiness_units), deficit + remaining);
                completed_count += 1;
                try appendFactor(&factors, allocator, .{
                    .code = .recent_completed_training,
                    .direction = .decreased_readiness,
                    .subject = .systemic,
                    .observed_at = at,
                    .workout_id = workout.id,
                    .exercise_id = completed_exercise.exercise_id,
                    .set_id = set.id,
                    .magnitude = @intCast(@min(remaining, readiness_units)),
                });
            }
        }
    }
    var conditioning_count: u32 = 0;
    for (inputs.conditioning) |evidence| {
        const age = try evidenceAge(inputs.as_of, evidence.observed_at);
        if (age > inputs.policy.evidence_window_seconds) continue;
        const cost = @min(evidence.joules, readiness_units);
        stress = std.math.add(u64, stress, cost) catch return error.Overflow;
        const remaining = linearRemaining(cost, age, inputs.policy.systemic_recovery_seconds);
        deficit = @min(@as(u64, readiness_units), deficit + remaining);
        conditioning_count += 1;
        try appendFactor(&factors, allocator, .{
            .code = .recent_completed_training,
            .direction = .decreased_readiness,
            .subject = .systemic,
            .observed_at = evidence.observed_at,
            .workout_id = evidence.workout_id,
            .magnitude = @intCast(remaining),
        });
    }
    var external_count: u32 = 0;
    var uncertain = false;
    if (inputs.external.systemic != null and inputs.external.reports.len != 0) {
        if (inputs.external.reports.len > activity.max_reports) return error.InvalidActivity;
        const rows = try allocator.alloc(activity.Decision, inputs.external.reports.len);
        const now = inputs.as_of.unixSeconds();
        const projected = activity.project(inputs.external, .{
            .start = now - inputs.policy.evidence_window_seconds,
            .end = now + 1,
        }, rows) catch return error.InvalidActivity;
        for (projected.decisions) |row| {
            const cost = row.demand orelse continue;
            const event = row.report.event orelse return error.InvalidActivity;
            const age = try evidenceAge(inputs.as_of, event.end);
            const remaining = linearRemaining(cost, age, inputs.policy.systemic_recovery_seconds);
            stress = std.math.add(u64, stress, cost) catch return error.Overflow;
            deficit = @min(@as(u64, readiness_units), deficit + remaining);
            external_count += 1;
            uncertain = uncertain or event.confidence == .unknown or event.confidence == .low;
            try appendFactor(&factors, allocator, .{
                .code = .external_activity,
                .direction = .decreased_readiness,
                .subject = .systemic,
                .observed_at = event.end,
                .activity_report = row.report,
                .magnitude = @intCast(remaining),
            });
        }
    }
    var observation_count: u32 = 0;
    var positive = false;
    var negative = false;
    for (inputs.observations) |observation| {
        switch (observation.subject) {
            .systemic => {},
            .muscle => continue,
        }
        if (!try observationActive(inputs, observation)) continue;
        uncertain = uncertain or observation.uncertain;
        observation_count += 1;
        try applyObservation(&deficit, &factors, allocator, observation);
        const effect = observationEffect(observation);
        positive = positive or effect < 0;
        negative = negative or effect > 0;
    }
    if (positive and negative) try appendFactor(&factors, allocator, .{
        .code = .contradictory_observations,
        .direction = .conflicting,
        .subject = .systemic,
    });
    const supplemental = conditioning_count + external_count;
    const evidence_count = completed_count + observation_count + supplemental;
    if (evidence_count == 0) try appendFactor(&factors, allocator, .{
        .code = .no_usable_evidence,
        .direction = .reduced_confidence,
        .subject = .systemic,
    });
    if (completed_count != 0 and effort_count != completed_count) try appendFactor(&factors, allocator, .{
        .code = .missing_effort,
        .direction = .reduced_confidence,
        .subject = .systemic,
    });
    if (completed_count != 0 and demand_count != completed_count) try appendFactor(&factors, allocator, .{
        .code = .missing_exercise_demand,
        .direction = .reduced_confidence,
        .subject = .systemic,
    });
    const score: ?u32 = if (evidence_count == 0) null else @intCast(readiness_units - @min(deficit, readiness_units));
    return .{
        .readiness = score,
        .fatigue = if (score) |value| readiness_units - value else null,
        .status = status(score),
        .confidence = if (uncertain)
            .low
        else if (completed_count + observation_count == 0 and supplemental > 0)
            .moderate
        else
            confidence(completed_count, observation_count, effort_count, demand_count, positive and negative),
        .recent_training_stress = stress,
        .factors = try factors.toOwnedSlice(allocator),
    };
}

const Source = struct { at: primitives.Timestamp, set: *const training.CompletedSet };

fn findContributionSource(history: training.HistorySnapshot, contribution: volume.Contribution) ?Source {
    if (contribution.anonymous_set_index) |ordinal| {
        if (contribution.set_id != null) return null;
        for (history.workouts) |workout| {
            if (!workout.id.eql(contribution.workout_id)) continue;
            var remaining: usize = ordinal;
            for (workout.exercises) |exercise| {
                if (remaining >= exercise.sets.len) {
                    remaining -= exercise.sets.len;
                    continue;
                }
                const set = &exercise.sets[remaining];
                if (set.id != null or !exercise.exercise_id.eql(contribution.exercise_id)) return null;
                return .{ .at = set.completed_at orelse workout.completed_at, .set = set };
            }
            return null;
        }
        return null;
    }
    var found: ?Source = null;
    for (history.workouts) |workout| {
        if (!workout.id.eql(contribution.workout_id)) continue;
        for (workout.exercises) |exercise| {
            if (!exercise.exercise_id.eql(contribution.exercise_id)) continue;
            for (exercise.sets) |*set| {
                if (contribution.set_id) |id| {
                    if (set.id == null or !set.id.?.eql(id)) continue;
                } else if (set.id != null) continue;
                // Older snapshots without an ordinal are usable only when unambiguous.
                if (found != null) return null;
                found = .{ .at = set.completed_at orelse workout.completed_at, .set = set };
            }
        }
    }
    return found;
}

const Multiplier = struct { multiplier: u64, known: bool };

fn localDemand(exercise: training.Exercise) Multiplier {
    const fatigue = if (exercise.knowledge) |knowledge| knowledge.fatigue else null;
    const value = if (fatigue) |item| item.localMuscular else null;
    return if (value) |demand| demandMultiplier(demand) else .{ .multiplier = 1_000, .known = false };
}

fn systemicDemand(exercise: training.Exercise) Multiplier {
    const fatigue = if (exercise.knowledge) |knowledge| knowledge.fatigue else null;
    if (fatigue) |item| if (item.systemic) |value| return demandMultiplier(value);
    if (exercise.knowledge) |knowledge| if (knowledge.structuralType) |kind| return switch (kind) {
        .compound, .locomotor, .conditioning => .{ .multiplier = 1_150, .known = true },
        .isolation, .mobility => .{ .multiplier = 700, .known = true },
        else => .{ .multiplier = 1_000, .known = false },
    };
    return .{ .multiplier = 1_000, .known = false };
}

fn demandMultiplier(demand: anytype) Multiplier {
    return switch (demand) {
        .low => .{ .multiplier = 750, .known = true },
        .moderate => .{ .multiplier = 1_000, .known = true },
        .high => .{ .multiplier = 1_250, .known = true },
        .unknown => .{ .multiplier = 1_000, .known = false },
    };
}

fn effortMultiplier(set: training.CompletedSet) Multiplier {
    for (set.actual_metrics) |metric| {
        const value = metric.value.value;
        if (metric.value.unit == .rir) {
            const whole = @divTrunc(decimalTenths(value), 10);
            return .{ .multiplier = if (whole <= 0) 1_250 else if (whole <= 2) 1_125 else if (whole <= 4) 1_000 else 875, .known = true };
        }
        if (metric.value.unit == .rpe) {
            const tenths = decimalTenths(value);
            return .{ .multiplier = if (tenths >= 95) 1_250 else if (tenths >= 85) 1_125 else if (tenths >= 70) 1_000 else 875, .known = true };
        }
    }
    return .{ .multiplier = if (set.status == .failed) 1_250 else if (set.status == .partial) 1_100 else 1_000, .known = set.status != .completed };
}

fn decimalTenths(value: primitives.Decimal) i64 {
    if (value.scale == 0) return std.math.mul(i64, value.mantissa, 10) catch
        if (value.mantissa < 0) std.math.minInt(i64) else std.math.maxInt(i64);
    var divisor: i64 = 1;
    var remaining = value.scale - 1;
    while (remaining > 0) : (remaining -= 1) divisor = std.math.mul(i64, divisor, 10) catch
        return 0;
    return @divTrunc(value.mantissa, divisor);
}

fn scaleCredit(credit: u64, demand: u64, effort: u64) EvaluateError!u64 {
    const first = std.math.mul(u64, credit, demand) catch return error.Overflow;
    const second = std.math.mul(u64, first / 1_000, effort) catch return error.Overflow;
    return second / 1_000;
}

fn linearRemaining(initial: u64, age_seconds: u64, recovery_seconds: u32) u64 {
    if (age_seconds >= recovery_seconds) return 0;
    return initial * (recovery_seconds - age_seconds) / recovery_seconds;
}

fn observationActive(inputs: Inputs, observation: Observation) EvaluateError!bool {
    const age = try evidenceAge(inputs.as_of, observation.observed_at);
    return age <= observation.valid_for_seconds and age <= inputs.policy.evidence_window_seconds;
}

fn observationEffect(observation: Observation) i64 {
    const centered = @as(i64, @intFromEnum(observation.level)) - 2;
    return switch (observation.kind) {
        .soreness, .perceived_fatigue => centered * 100_000,
        .subjective_readiness, .sleep_quality, .performance_relative_to_expected => -centered * 100_000,
    };
}

fn applyObservation(
    deficit: *u64,
    factors: *std.ArrayList(Factor),
    allocator: std.mem.Allocator,
    observation: Observation,
) EvaluateError!void {
    const effect = observationEffect(observation);
    if (effect > 0) deficit.* = @min(@as(u64, readiness_units), deficit.* + @as(u64, @intCast(effect)));
    if (effect < 0) deficit.* -|= @as(u64, @intCast(-effect));
    try appendFactor(factors, allocator, .{
        .code = switch (observation.kind) {
            .soreness => .soreness_observation,
            .subjective_readiness => .readiness_observation,
            .perceived_fatigue => .fatigue_observation,
            .sleep_quality => .sleep_observation,
            .performance_relative_to_expected => .performance_observation,
        },
        .direction = if (effect > 0) .decreased_readiness else if (effect < 0) .increased_readiness else .conflicting,
        .subject = observation.subject,
        .observed_at = observation.observed_at,
        .observation_id = observation.id,
        .magnitude = @intCast(@abs(effect)),
    });
}

fn confidence(completed: u32, observations: u32, effort: u32, demand: u32, contradictory: bool) Confidence {
    if (contradictory) return .low;
    if (completed >= 4 and observations != 0 and effort * 2 >= completed and demand * 2 >= completed) return .high;
    if (completed != 0 or observations != 0) return .moderate;
    return .low;
}

fn status(score: ?u32) Status {
    const value = score orelse return .unknown;
    if (value >= 800_000) return .highly_ready;
    if (value >= 600_000) return .sufficiently_ready;
    if (value >= 300_000) return .partially_recovered;
    return .substantially_fatigued;
}

fn evidenceAge(as_of: primitives.Timestamp, at: primitives.Timestamp) EvaluateError!u64 {
    const observed = primitives.Timestamp.parse(at.bytes) catch return error.InvalidObservation;
    const difference = as_of.unixSeconds() - observed.unixSeconds();
    if (as_of.before(observed)) return error.FutureEvidence;
    return @intCast(difference);
}

fn appendFactor(list: *std.ArrayList(Factor), allocator: std.mem.Allocator, factor: Factor) EvaluateError!void {
    if (list.items.len == max_factors) return error.TooManyFactors;
    list.append(allocator, factor) catch return error.OutOfMemory;
}

fn validate(inputs: Inputs) EvaluateError!void {
    _ = primitives.Id.parse(inputs.policy.id.bytes) catch return error.InvalidPolicy;
    if (inputs.policy.version == 0 or
        inputs.policy.evidence_window_seconds == 0 or inputs.policy.local_recovery_seconds == 0 or
        inputs.policy.systemic_recovery_seconds == 0 or inputs.policy.local_capacity_credit == 0 or
        inputs.policy.systemic_set_cost == 0 or inputs.policy.systemic_set_cost > readiness_units)
        return error.InvalidPolicy;
    if (inputs.volume_state.muscles.len > volume.max_muscles or
        inputs.volume_state.contributions.len > volume.max_contributions) return error.TooMuchHistory;
    for (inputs.volume_state.contributions) |entry| {
        if (entry.credit > volume.max_credit_per_muscle_per_set) return error.InvalidObservation;
    }
    if (inputs.observations.len > max_observations or inputs.conditioning.len > max_observations)
        return error.TooManyObservations;
    _ = primitives.Timestamp.parse(inputs.as_of.bytes) catch return error.InvalidObservation;
    for (inputs.conditioning, 0..) |evidence, index| {
        if (evidence.version != 1 or evidence.joules == 0) return error.InvalidObservation;
        _ = primitives.Id.parse(evidence.workout_id.bytes) catch return error.InvalidObservation;
        _ = primitives.Timestamp.parse(evidence.observed_at.bytes) catch return error.InvalidObservation;
        _ = try evidenceAge(inputs.as_of, evidence.observed_at);
        for (inputs.conditioning[0..index]) |prior| {
            if (prior.workout_id.eql(evidence.workout_id)) return error.DuplicateObservation;
        }
    }
    var completed_set_count: usize = 0;
    for (inputs.history.workouts) |workout| {
        _ = try evidenceAge(inputs.as_of, workout.completed_at);
        for (workout.exercises) |exercise| {
            for (exercise.sets) |set| {
                completed_set_count = std.math.add(usize, completed_set_count, 1) catch
                    return error.TooMuchHistory;
                if (completed_set_count > max_completed_sets) return error.TooMuchHistory;
                if (set.completed_at) |at| _ = try evidenceAge(inputs.as_of, at);
            }
        }
    }
    for (inputs.observations, 0..) |observation, index| {
        if (observation.valid_for_seconds == 0) return error.InvalidObservation;
        _ = try evidenceAge(inputs.as_of, observation.observed_at);
        for (inputs.observations[0..index]) |prior| {
            if (prior.id.eql(observation.id)) return error.DuplicateObservation;
        }
    }
}

fn lessLocal(_: void, left: LocalState, right: LocalState) bool {
    return std.mem.order(u8, left.muscle_id.bytes, right.muscle_id.bytes) == .lt;
}

test "fresh athlete is explicitly unknown rather than fully recovered" {
    const as_of = try primitives.Timestamp.parse("2026-08-23T12:00:00Z");
    const empty_volume = volume.State{
        .policy_id = volume.CreditPolicy.firstParty().id,
        .policy_version = 1,
        .scope = .all_history,
        .muscles = &.{},
        .contributions = &.{},
    };
    var result = try evaluate(std.testing.allocator, .{
        .as_of = as_of,
        .catalog = .{ .exercises = &.{} },
        .history = .{},
        .volume_state = empty_volume,
    });
    defer result.deinit();
    try std.testing.expectEqual(Status.unknown, result.state.systemic.status);
    try std.testing.expectEqual(Confidence.low, result.state.systemic.confidence);
    try std.testing.expectEqual(@as(?u32, null), result.state.systemic.readiness);
}

test "completed compound work lowers distinct local and systemic readiness then time recovers" {
    const quad = try primitives.Id.parse("quadriceps");
    const glute = try primitives.Id.parse("gluteus-maximus");
    const adductor = try primitives.Id.parse("adductor");
    const squat_id = try primitives.Id.parse("barbell-squat");
    const set_id = try primitives.Id.parse("set-1");
    const rpe = [_]training.Metric{.{ .code = try .parse("rpe"), .value = .{ .value = try .parse("9"), .unit = .rpe } }};
    const sets = [_]training.CompletedSet{.{ .id = set_id, .kind = try .parse("working"), .actual_metrics = &rpe, .status = .completed }};
    const completed_exercises = [_]training.CompletedExercise{.{ .exercise_id = squat_id, .sets = &sets }};
    const workouts = [_]training.CompletedWorkout{.{
        .id = try .parse("workout-1"),
        .started_at = try .parse("2026-08-22T11:30:00Z"),
        .completed_at = try .parse("2026-08-22T12:00:00Z"),
        .exercises = &completed_exercises,
    }};
    const contributions = [_]training.MuscleContribution{
        .{ .muscle_id = quad, .role = .primary },
        .{ .muscle_id = glute, .role = .secondary },
        .{ .muscle_id = adductor, .role = .secondary },
    };
    const exercises = [_]training.Exercise{.{
        .id = squat_id,
        .muscle_contributions = &contributions,
        .knowledge = .{ .structuralType = .compound, .fatigue = .{ .localMuscular = .high, .systemic = .high } },
    }};
    var credited = try volume.calculate(std.testing.allocator, .{
        .catalog = .{ .exercises = &exercises },
        .history = .{ .workouts = &workouts },
    });
    defer credited.deinit();
    var recent = try evaluate(std.testing.allocator, .{
        .as_of = try .parse("2026-08-22T13:00:00Z"),
        .catalog = .{ .exercises = &exercises },
        .history = .{ .workouts = &workouts },
        .volume_state = credited.state,
    });
    defer recent.deinit();
    try std.testing.expectEqual(3, credited.state.contributions.len);
    try std.testing.expectEqual(volume.units_per_set, credited.state.find(quad).?.completed_credit);
    for ([_]primitives.Id{ glute, adductor }) |indirect| {
        try std.testing.expectEqual(volume.units_per_set / 2, credited.state.find(indirect).?.completed_credit);
        try std.testing.expect(recent.state.find(quad).?.readiness.? < recent.state.find(indirect).?.readiness.?);
    }
    try std.testing.expect(recent.state.systemic.readiness.? < readiness_units);
    var later = try evaluate(std.testing.allocator, .{
        .as_of = try .parse("2026-08-25T13:00:00Z"),
        .catalog = .{ .exercises = &exercises },
        .history = .{ .workouts = &workouts },
        .volume_state = credited.state,
    });
    defer later.deinit();
    try std.testing.expect(later.state.find(quad).?.readiness.? > recent.state.find(quad).?.readiness.?);
    try std.testing.expectEqual(readiness_units, later.state.systemic.readiness.?);
}

test "soreness expires and skipped work creates no systemic stress" {
    const quad = try primitives.Id.parse("quadriceps");
    const observation = Observation{
        .id = try .parse("obs-1"),
        .subject = .{ .muscle = quad },
        .kind = .soreness,
        .level = .high,
        .observed_at = try .parse("2026-08-20T12:00:00Z"),
        .valid_for_seconds = 24 * 60 * 60,
    };
    const empty_volume = volume.State{
        .policy_id = volume.CreditPolicy.firstParty().id,
        .policy_version = 1,
        .scope = .all_history,
        .muscles = &.{},
        .contributions = &.{},
    };
    var result = try evaluate(std.testing.allocator, .{
        .as_of = try .parse("2026-08-23T12:00:00Z"),
        .catalog = .{ .exercises = &.{} },
        .history = .{},
        .volume_state = empty_volume,
        .observations = &.{observation},
    });
    defer result.deinit();
    try std.testing.expectEqual(Status.unknown, result.state.find(quad).?.status);
}

test "tracked conditioning only contributes systemic stress with explicit measured work" {
    const at = try primitives.Timestamp.parse("2026-08-22T12:00:00Z");
    const ride = try primitives.Id.parse("ride");
    const workout_id = try primitives.Id.parse("workout-1");
    const sets = [_]training.CompletedSet{.{
        .id = try .parse("interval"),
        .kind = try .parse("caudex.conditioning.work"),
        .status = .completed,
        .actual_metrics = &.{},
    }};
    const completed = [_]training.CompletedExercise{.{ .exercise_id = ride, .sets = &sets }};
    const workouts = [_]training.CompletedWorkout{.{
        .id = workout_id,
        .started_at = try .parse("2026-08-22T11:30:00Z"),
        .completed_at = at,
        .exercises = &completed,
    }};
    const exercises = [_]training.Exercise{.{
        .id = ride,
        .muscle_contributions = &.{.{ .muscle_id = try .parse("quads"), .role = .primary }},
    }};
    var credited = try volume.calculate(std.testing.allocator, .{
        .catalog = .{ .exercises = &exercises },
        .history = .{ .workouts = &workouts },
    });
    defer credited.deinit();
    try std.testing.expectEqual(0, credited.state.contributions.len);
    var inputs = Inputs{
        .as_of = at,
        .catalog = .{ .exercises = &exercises },
        .history = .{ .workouts = &workouts },
        .volume_state = credited.state,
    };
    var disabled = try evaluate(std.testing.allocator, inputs);
    defer disabled.deinit();
    try std.testing.expectEqual(Status.unknown, disabled.state.systemic.status);
    try std.testing.expectEqual(0, disabled.state.systemic.recent_training_stress);

    var evidence = [_]ConditioningEvidence{.{
        .workout_id = workout_id,
        .observed_at = at,
        .joules = 1800 * 200,
    }};
    inputs.conditioning = &evidence;
    inputs.as_of = try .parse("2026-08-23T12:00:00Z");
    var halfway = try evaluate(std.testing.allocator, inputs);
    defer halfway.deinit();
    try std.testing.expectEqual(360_000, halfway.state.systemic.recent_training_stress);
    try std.testing.expectEqual(180_000, halfway.state.systemic.fatigue.?);
    try std.testing.expectEqual(1, halfway.state.systemic.factors.len);
    try std.testing.expect(workout_id.eql(halfway.state.systemic.factors[0].workout_id.?));
    try std.testing.expectEqual(0, halfway.state.muscles.len);

    inputs.as_of = try .parse("2026-08-30T12:00:00Z");
    var expired = try evaluate(std.testing.allocator, inputs);
    defer expired.deinit();
    try std.testing.expectEqual(Status.unknown, expired.state.systemic.status);
    inputs.as_of = at;
    evidence[0].joules = std.math.maxInt(u64);
    var capped = try evaluate(std.testing.allocator, inputs);
    defer capped.deinit();
    try std.testing.expectEqual(readiness_units, capped.state.systemic.recent_training_stress);
    try std.testing.expectEqual(0, capped.state.systemic.readiness.?);
}

test "conditioning evidence is versioned, bounded, and unique per workout" {
    const at = try primitives.Timestamp.parse("2026-08-22T12:00:00Z");
    var ids: [max_observations][16]u8 = undefined;
    var evidence: [max_observations + 1]ConditioningEvidence = undefined;
    for (&ids, 0..) |*buf, i| {
        evidence[i] = .{
            .workout_id = try .parse(try std.fmt.bufPrint(buf, "ride-{d}", .{i})),
            .observed_at = at,
            .joules = 1,
        };
    }
    var inputs = Inputs{
        .as_of = at,
        .catalog = .{ .exercises = &.{} },
        .history = .{},
        .volume_state = .{
            .policy_id = volume.CreditPolicy.firstParty().id,
            .policy_version = 1,
            .scope = .all_history,
            .muscles = &.{},
            .contributions = &.{},
        },
        .conditioning = &evidence,
    };
    try std.testing.expectError(error.TooManyObservations, validate(inputs));
    inputs.conditioning = evidence[0..max_observations];
    try validate(inputs);
    inputs.conditioning = evidence[0 .. max_observations - 1];
    try validate(inputs);
    inputs.conditioning = evidence[0..2];
    evidence[1] = evidence[0];
    try std.testing.expectError(error.DuplicateObservation, validate(inputs));
    inputs.conditioning = evidence[0..1];
    evidence[0].version = 2;
    try std.testing.expectError(error.InvalidObservation, validate(inputs));
    evidence[0].version = 1;
    evidence[0].joules = 0;
    try std.testing.expectError(error.InvalidObservation, validate(inputs));
    evidence[0].joules = 1;
    evidence[0].observed_at = try .parse("2026-08-22T12:00:01Z");
    try std.testing.expectError(error.FutureEvidence, validate(inputs));
    evidence[0].observed_at = .{ .bytes = "" };
    try std.testing.expectError(error.InvalidObservation, validate(inputs));
}

test "malformed borrowed evidence is rejected before age arithmetic" {
    const now = try primitives.Timestamp.parse("2026-08-23T12:00:00Z");
    try std.testing.expectError(error.InvalidObservation, evidenceAge(now, .{ .bytes = "" }));
}

test "anonymous working sets retain their own effort and time after an excluded warmup" {
    const muscle = try primitives.Id.parse("chest");
    const bench = training.Exercise{ .id = try .parse("bench"), .muscle_contributions = &.{.{ .muscle_id = muscle, .role = .primary }} };
    const catalog = training.ExerciseCatalog{ .exercises = &.{bench} };
    const now = try primitives.Timestamp.parse("2026-08-01T11:00:00Z");
    const earlier = try primitives.Timestamp.parse("2026-08-01T10:00:00Z");
    const effort = training.Metric{ .code = try .parse("rpe"), .value = .{ .unit = .rpe, .value = try .parse("10") } };
    var sets = [_]training.CompletedSet{
        .{ .kind = try .parse("warmup"), .actual_metrics = &.{}, .completed_at = earlier, .status = .completed },
        .{ .kind = try .parse("working"), .actual_metrics = &.{}, .completed_at = earlier, .status = .completed },
        .{ .kind = try .parse("working"), .actual_metrics = &.{effort}, .status = .completed },
    };
    const history = training.HistorySnapshot{ .workouts = &.{.{
        .id = try .parse("w"),
        .started_at = earlier,
        .completed_at = now,
        .exercises = &.{ .{ .exercise_id = bench.id, .sets = sets[0..2] }, .{ .exercise_id = bench.id, .sets = sets[2..] } },
    }} };
    for (0..2) |_| {
        var credited = try volume.calculate(std.testing.allocator, .{ .catalog = catalog, .history = history });
        defer credited.deinit();
        var result = try evaluate(std.testing.allocator, .{ .as_of = now, .history = history, .catalog = catalog, .volume_state = credited.state });
        defer result.deinit();
        var invalid = credited.state;
        var forged = invalid.contributions[0];
        forged.credit = 20_000_000_000_000;
        invalid.contributions = (&forged)[0..1];
        try std.testing.expectError(error.InvalidObservation, evaluate(std.testing.allocator, .{
            .as_of = now,
            .history = history,
            .catalog = catalog,
            .volume_state = invalid,
        }));
        const local = result.state.find(muscle).?;
        try std.testing.expectEqual(2_250_000, local.recent_training_stress);
        try std.testing.expectEqualStrings(now.bytes, local.last_meaningful_exposure.?.bytes);
        sets[1].id = try .parse("first");
        sets[2].id = try .parse("second");
    }
}
