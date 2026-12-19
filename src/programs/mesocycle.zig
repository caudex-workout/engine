//! Definition-owned phase policy. Positions are zero-based accepted cursors.
const std = @import("std");
const Id = @import("../primitives.zig").Id;
const progression = @import("../progression/root.zig");
const volume = @import("../volume.zig");
const definition = @import("definition.zig");
const hypertrophy = @import("hypertrophy.zig");
const intent = @import("intent.zig");
const max_catalog_exercises = @import("../planning/solver.zig").max_catalog_exercises;

pub const max_steps = 64;
pub const max_assignments = 64;
pub const Phase = enum {
    base,
    accumulation,
    intensification,
    realization,
    deload,
    custom,
    specialization,
    maintenance,
    transition,
    recovery,
};
pub const Position = enum { microcycle, occurrence };
pub const Intervention = enum { early, modified };
pub const Source = enum { authored, scheduled, early, modified };

pub const Assignment = struct {
    /// The original lane identifies a unique role/item within this block.
    lane_id: Id,
    replacement: ?progression.Lane = null,
    set_ceiling: ?u8 = null,
    rir: ?u8 = null,
    rpe: ?u8 = null,
    load_percentage: ?u8 = null,

    pub fn apply(self: Assignment, original: progression.Lane) error{InvalidDefinition}!progression.Lane {
        var lane = self.replacement orelse original;
        if (self.replacement != null and lane.state_id.eql(original.state_id))
            return error.InvalidDefinition;
        if (self.set_ceiling == null and self.rir == null and self.rpe == null and
            self.load_percentage == null)
        {
            if (self.replacement == null) return error.InvalidDefinition;
            lane.method.validate(max_catalog_exercises) catch return error.InvalidDefinition;
            return lane;
        }
        if (lane.method != .policy) return error.InvalidDefinition;
        const config = &lane.method.policy.config;
        if (self.set_ceiling) |limit| {
            if (limit == 0 or limit > progression.policy.max_sets) return error.InvalidDefinition;
            config.setBudget = @min(config.setBudget orelse progression.policy.max_sets, limit);
        }
        if (self.rir) |value| {
            if (config.family != .dynamic_rir) return error.InvalidDefinition;
            config.targetRir = value;
        }
        if (self.rpe) |value| {
            if (config.family != .strength_rpe) return error.InvalidDefinition;
            config.targetRpeWhole = value;
        }
        if (self.load_percentage) |value| {
            if (config.family != .percentage and config.family != .amrap)
                return error.InvalidDefinition;
            config.loadPercentage = value;
        }
        lane.method.validate(max_catalog_exercises) catch return error.InvalidDefinition;
        return lane;
    }
};

pub const Targets = struct {
    volume_targets: []const volume.Target = &.{},
    assignments: []const Assignment = &.{},

    pub fn resolve(self: Targets, lane: progression.Lane) !progression.Lane {
        if (self.assignments.len > max_assignments) return error.InvalidDefinition;
        for (self.assignments) |assignment| {
            if (assignment.lane_id.eql(lane.state_id)) return assignment.apply(lane);
        }
        return lane;
    }
};

pub const Step = struct { start: u32, phase: Phase, targets: Targets };
pub const Policy = struct {
    version: u32 = 1,
    position: Position = .microcycle,
    steps: []const Step,
    /// When absent there is no scheduled deload, including at block end.
    scheduled_at: ?u32 = null,
    deload: ?Targets = null,
    allow_early: bool = false,
    modified: ?Targets = null,
};
pub const Decision = struct { position: u32, intervention: Intervention };
pub const Provenance = struct {
    version: u32 = 1,
    position: Position,
    index: u32,
    step_start: u32,
    phase: Phase,
    source: Source,

    pub fn validOrigin(self: Provenance) bool {
        return self.version == 1 and self.step_start <= self.index and
            (self.phase == .deload) == (self.source != .authored);
    }
};
pub const Resolution = struct { provenance: Provenance, targets: Targets };

pub fn resolve(policy: Policy, index: u32, decision: ?Decision) error{InvalidCursor}!Resolution {
    if (policy.steps.len == 0 or policy.steps.len > max_steps) return error.InvalidCursor;
    var step = policy.steps[0];
    for (policy.steps[1..]) |candidate| {
        if (candidate.start > index) break;
        step = candidate;
    }
    var result = Resolution{
        .provenance = .{ .position = policy.position, .index = index, .step_start = step.start, .phase = step.phase, .source = .authored },
        .targets = step.targets,
    };
    if (decision) |d| {
        if (d.position > index) return error.InvalidCursor;
        switch (d.intervention) {
            .early => if (!policy.allow_early or d.position >= (policy.scheduled_at orelse std.math.maxInt(u32)))
                return error.InvalidCursor,
            .modified => if (policy.modified == null or policy.scheduled_at != d.position)
                return error.InvalidCursor,
        }
        // An accepted early intervention replaces the scheduled occurrence.
        if (d.position != index) return result;
        result.provenance.source = if (d.intervention == .early) .early else .modified;
    } else if (policy.scheduled_at == index) {
        result.provenance.source = .scheduled;
    } else return result;
    result.provenance.phase = .deload;
    result.targets = if (result.provenance.source == .modified)
        policy.modified orelse return error.InvalidCursor
    else
        policy.deload orelse return error.InvalidCursor;
    if (result.targets.volume_targets.len == 0)
        result.targets.volume_targets = step.targets.volume_targets;
    return result;
}

pub fn valid(block: definition.Block, policy: Policy) bool {
    if (block.roles.len > definition.max_roles_per_block or policy.version != 1 or
        policy.steps.len == 0 or policy.steps.len > max_steps or policy.steps[0].start != 0)
        return false;
    const length = definition.scheduleLength(block.schedule);
    if (length == 0 or length > definition.max_schedule_entries) return false;
    const end: u64 = switch (block.length) {
        .completed_microcycles => |n| if (policy.position == .microcycle)
            n
        else
            @as(u64, n) * length,
        .completed_occurrences => |n| if (policy.position == .occurrence)
            n
        else
            std.math.divCeil(u64, n, length) catch return false,
        else => std.math.maxInt(u32),
    };
    for (policy.steps, 0..) |step, i| {
        if (step.start >= end or (i != 0 and step.start <= policy.steps[i - 1].start) or
            step.phase == .deload or !validTargets(block, step.targets)) return false;
    }
    if (policy.scheduled_at) |at| if (at >= end) return false;
    if (policy.modified) |targets| {
        if (policy.scheduled_at == null or !validTargets(block, targets) or
            targets.assignments.len == 0) return false;
    }
    if (policy.deload) |targets| {
        if (!validTargets(block, targets) or targets.assignments.len == 0) return false;
    } else if (policy.scheduled_at != null or policy.allow_early) return false;
    return true;
}

fn validTargets(block: definition.Block, targets: Targets) bool {
    if (targets.volume_targets.len > volume.max_muscles or
        targets.assignments.len > max_assignments) return false;
    for (targets.volume_targets, 0..) |target, i| {
        _ = Id.parse(target.muscle_id.bytes) catch return false;
        _ = Id.parse(target.source.id.bytes) catch return false;
        if (!volume.validTarget(target)) return false;
        for (targets.volume_targets[0..i]) |prior| if (prior.muscle_id.eql(target.muscle_id))
            return false;
    }
    for (targets.assignments, 0..) |assignment, i| {
        _ = Id.parse(assignment.lane_id.bytes) catch return false;
        if (assignment.replacement) |lane| {
            _ = Id.parse(lane.state_id.bytes) catch return false;
        }
        for (targets.assignments[0..i]) |prior| {
            if (prior.lane_id.eql(assignment.lane_id)) return false;
            if (assignment.replacement) |lane| if (prior.replacement) |other|
                if (lane.state_id.eql(other.state_id)) return false;
        }
        var found = false;
        for (block.roles) |role| {
            if (role.items.len > definition.max_items_per_role) return false;
            for (role.items) |item| {
                const lane = definition.resolveProgression(block, role, item) orelse return false;
                if (assignment.replacement) |other| if (other.state_id.eql(lane.state_id))
                    return false;
                if (lane.state_id.eql(assignment.lane_id)) {
                    _ = assignment.apply(lane) catch return false;
                    found = true;
                }
            }
        }
        if (!found) return false;
    }
    return true;
}

pub const VolumeInputs = struct {
    as_of: @import("../primitives.zig").Timestamp,
    window: u32,
    recovery_policy: @import("../recovery.zig").Policy = .firstParty(),
    accepted: []const @import("../adaptation.zig").State = &.{},
    athlete_overrides: []const volume.Target = &.{},
    temporary_limits: []const Limit = &.{},

    pub const Limit = struct { muscle_id: Id, hard_cap: u64, source_id: Id };
};

/// Apply accepted adaptations only to their exact authored target. Preferences
/// may be replaced by the athlete, but no layer can relax a hard limit.
pub fn resolveVolume(
    planned: intent.PlannedSessionIntent,
    policy: hypertrophy.SessionPolicy,
    inputs: VolumeInputs,
    storage: []volume.Target,
) !hypertrophy.SessionPolicy {
    var base = policy;
    if (planned.phase != null and planned.volume_targets.len != 0) {
        if (policy.volume_targets.len > volume.max_muscles) return error.TooManyVolumeTargets;
        base.volume_targets = planned.volume_targets;
    }
    const result = try hypertrophy.resolveVolumeTargets(
        base,
        planned.instance_id,
        inputs.window,
        inputs.as_of,
        inputs.recovery_policy,
        inputs.accepted,
        storage,
    );
    const targets = storage[0..result.volume_targets.len];
    for (policy.volume_targets, 0..) |original, i| {
        if (!volume.validTarget(original)) return error.InvalidVolumeTarget;
        for (policy.volume_targets[0..i]) |prior|
            if (prior.muscle_id.eql(original.muscle_id)) return error.DuplicateTarget;
        const cap = original.hard_cap orelse continue;
        for (targets) |*target| {
            if (!target.muscle_id.eql(original.muscle_id)) continue;
            clamp(target, cap);
            break;
        } else return error.UnknownTarget;
    }
    if (inputs.athlete_overrides.len > targets.len or inputs.temporary_limits.len > targets.len)
        return error.UnknownTarget;
    for (inputs.athlete_overrides, 0..) |override, i| {
        if (override.source.kind != .athlete_override or !volume.validTarget(override))
            return error.InvalidVolumeTarget;
        for (inputs.athlete_overrides[0..i]) |prior|
            if (prior.muscle_id.eql(override.muscle_id)) return error.DuplicateTarget;
        for (targets) |*target| {
            if (!target.muscle_id.eql(override.muscle_id)) continue;
            const cap = target.hard_cap;
            target.* = override;
            if (cap) |limit| clamp(target, limit);
            break;
        } else return error.UnknownTarget;
    }
    for (inputs.temporary_limits, 0..) |limit, i| {
        if (limit.hard_cap > volume.max_state_credit) return error.InvalidVolumeTarget;
        for (inputs.temporary_limits[0..i]) |prior|
            if (prior.muscle_id.eql(limit.muscle_id)) return error.DuplicateTarget;
        for (targets) |*target| {
            if (!target.muscle_id.eql(limit.muscle_id)) continue;
            if (limit.hard_cap < (target.hard_cap orelse std.math.maxInt(u64))) {
                clamp(target, limit.hard_cap);
                target.source = .{ .kind = .temporary_adjustment, .id = limit.source_id };
            }
            break;
        } else return error.UnknownTarget;
    }
    return result;
}

fn clamp(target: *volume.Target, limit: u64) void {
    target.hard_cap = @min(target.hard_cap orelse limit, limit);
    if (target.minimum) |*value| value.* = @min(value.*, limit);
    if (target.preferred_minimum) |*value| value.* = @min(value.*, limit);
    if (target.preferred_maximum) |*value| value.* = @min(value.*, limit);
}
