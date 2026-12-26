//! Shared session inputs and evidence for adaptive composition and program selection.
const profile = @import("athlete_profile.zig");
const std = @import("std");
const adaptation = @import("adaptation.zig");
const volume = @import("volume.zig");
const recovery = @import("recovery.zig");
const composer = @import("session_composer.zig");
const planning = @import("planning/problem.zig");
const training = @import("training.zig");
const hypertrophy = @import("programs/hypertrophy.zig");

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
pub const ComposeRequest = struct {
    load_equipment: []const @import("equipment.zig").Binding = &.{},
    bounds: ?@import("bounds.zig").Policy = null,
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

/// The returned accounting and recovery snapshots borrow the input and arena.
pub fn observe(arena: std.mem.Allocator, input: ObservationRequest) !Observed {
    if (input.catalog.exercises.len > 512 or input.history.workouts.len > 256 or input.prescribed.len > 256 or input.targets.len > volume.max_muscles) return error.InvalidSnapshot;
    var issues: [1]training.ValidationIssue = undefined;
    if ((try training.validate(input.catalog, input.history, &issues)).len != 0) return error.InvalidSnapshot;
    const as_of = training.Timestamp.parse(input.as_of.bytes) catch return error.InvalidSnapshot;
    for (input.history.workouts, 0..) |workout, index| {
        const start = training.Timestamp.parse(workout.started_at.bytes) catch return error.InvalidSnapshot;
        const end = training.Timestamp.parse(workout.completed_at.bytes) catch return error.InvalidSnapshot;
        if (start.unixSeconds() > end.unixSeconds() or end.unixSeconds() > as_of.unixSeconds()) return error.InvalidSnapshot;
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

/// The input type graph is finite and nonrecursive. Check primitives before
/// using time arithmetic or accepting an unvalidated JSON representation.
pub fn validate(value: anytype) error{InvalidInput}!void {
    const T = @TypeOf(value);
    if (T == planning.RankerBinding) return validate(value.reference);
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
