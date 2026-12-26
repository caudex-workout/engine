//! Opt-in timed work, independent of strength progression and muscle credit.
const std = @import("std");
const p = @import("primitives.zig");
const recovery = @import("recovery.zig");
const execution = @import("execution.zig");
const lifecycle = @import("programs/lifecycle.zig");
const Constraints = @import("planning/problem.zig").SessionConstraints;

pub const max_repetitions = 64;
pub const max_phases = 2 * max_repetitions + 1;

pub const Kind = enum {
    warmup,
    work,
    recovery,
    cooldown,

    pub fn id(self: Kind) p.Id {
        return switch (self) {
            inline else => |kind| .{ .bytes = "caudex.conditioning." ++ @tagName(kind) },
        };
    }
};

pub fn isPhaseKind(kind: p.Id) bool {
    inline for (std.meta.tags(Kind)) |tag| if (tag.id().eql(kind)) return true;
    return false;
}

pub const Zone = struct { min_bpm: u16, max_bpm: u16 };

pub const Target = struct {
    seconds: u32,
    meters: ?u32 = null,
    seconds_per_km: ?u32 = null,
    watts: ?u32 = null,
    zone: ?Zone = null,

    pub fn validate(self: Target) !void {
        if (self.seconds == 0 or self.meters == 0 or self.seconds_per_km == 0 or
            self.watts == 0) return error.InvalidTarget;
        if (self.zone) |z| {
            if (z.min_bpm == 0 or z.min_bpm > z.max_bpm) return error.InvalidTarget;
        }
    }
};

pub const Phase = struct { kind: Kind, target: Target };
pub const Prescription = struct {
    warmup: ?Target = null,
    repetitions: u8 = 1,
    work: Target,
    recovery: ?Target = null,
    cooldown: ?Target = null,

    pub fn validate(self: Prescription) !void {
        const n = self.repetitions;
        if (n == 0 or n > max_repetitions or (n > 1) != (self.recovery != null))
            return error.InvalidIntervals;
        try self.work.validate();
        for ([_]?Target{ self.warmup, self.recovery, self.cooldown }) |maybe| {
            if (maybe) |target| try target.validate();
        }
    }

    pub fn expand(self: Prescription, out: []Phase) ![]const Phase {
        try self.validate();
        const n: usize = self.repetitions;
        const count = 2 * n - 1 + @as(usize, @intFromBool(self.warmup != null)) +
            @intFromBool(self.cooldown != null);
        if (out.len < count) return error.OutputTooSmall;
        if (self.warmup) |target| out[0] = .{ .kind = .warmup, .target = target };
        for (0..n) |i| {
            const index = 2 * i + @as(usize, @intFromBool(self.warmup != null));
            out[index] = .{ .kind = .work, .target = self.work };
            if (i + 1 < n) out[index + 1] = .{ .kind = .recovery, .target = self.recovery orelse return error.InvalidIntervals };
        }
        if (self.cooldown) |target| out[count - 1] = .{ .kind = .cooldown, .target = target };
        return out[0..count];
    }
};

pub const Options = struct {
    prescription: Prescription,
    sequence: enum { before_strength, after_strength, protect_priority } = .protect_priority,
    priority_lift: ?p.Id = null,

    pub fn validate(self: Options) !void {
        try self.prescription.validate();
        if (self.priority_lift) |lift| _ = try p.Id.parse(lift.bytes);
    }
};

pub const Schedule = struct {
    occurrence_id: ?p.Id,
    strength: ?execution.Plan,
    phases: []const Phase,
    strength_start_seconds: u64,
    conditioning_start_seconds: u64,
    total_seconds: u64,
    conflict: ?execution.Conflict,
};

/// A resolved role with strength slots must use its finalized execution.
pub fn scheduleRole(
    resolved: lifecycle.ResolvedSession,
    constraints: Constraints,
    strength: ?execution.Plan,
    storage: []Phase,
) !Schedule {
    if ((resolved.intent.slots.len == 0) != (strength == null)) return error.InvalidPlan;
    if (!resolved.intent.occurrence_id.eql(resolved.occurrence.id) or
        !resolved.intent.role_id.eql(resolved.occurrence.role_id)) return error.InvalidPlan;
    return schedule(resolved.occurrence, constraints, strength, resolved.conditioning, storage);
}

/// Borrow the finalized strength plan unchanged. Null options disable conditioning.
pub fn schedule(
    occurrence: ?lifecycle.Occurrence,
    constraints: Constraints,
    strength: ?execution.Plan,
    options: ?Options,
    storage: []Phase,
) !Schedule {
    const seconds = if (strength) |plan| plan.total_seconds else 0;
    var result = Schedule{
        .occurrence_id = if (occurrence) |o| o.id else null,
        .strength = strength,
        .phases = &.{},
        .strength_start_seconds = 0,
        .conditioning_start_seconds = seconds,
        .total_seconds = seconds,
        .conflict = if (strength) |plan| plan.conflict else null,
    };
    if (options) |config| {
        if (occurrence) |o| {
            _ = try p.Id.parse(o.id.bytes);
            _ = try p.Id.parse(o.role_id.bytes);
            switch (o.status) {
                .upcoming, .due, .overdue => {},
                else => return error.InactiveOccurrence,
            }
        }
        result.phases = try config.prescription.expand(storage);
        var duration: u64 = 0;
        for (result.phases) |phase| duration += phase.target.seconds;
        result.total_seconds = try std.math.add(u64, seconds, duration);
        var before = config.sequence == .before_strength;
        if (config.sequence == .protect_priority) {
            if (config.priority_lift) |lift| {
                _ = try p.Id.parse(lift.bytes);
                if (strength) |plan| {
                    if (plan.source.exercises.len > execution.max_exercises) return error.InvalidPlan;
                    before = true;
                    for (plan.source.exercises) |exercise| {
                        if (lift.eql(try p.Id.parse(exercise.exerciseId))) before = false;
                    }
                }
            }
        }
        if (before and strength != null) {
            result.strength_start_seconds = duration;
            result.conditioning_start_seconds = 0;
        }
    }
    return finish(result, constraints);
}

fn finish(result: Schedule, constraints: Constraints) Schedule {
    var checked = result;
    var budget = if (result.strength) |plan| plan.budget_seconds else null;
    if (constraints.hard_maximum_minutes) |minutes| {
        const cap = @as(u64, minutes) * 60;
        budget = @min(cap, budget orelse cap);
    }
    if (budget) |limit| {
        if ((result.conflict == null or result.conflict.? == .time_budget) and
            result.total_seconds > limit)
        {
            checked.conflict = .{ .time_budget = .{
                .required_seconds = result.total_seconds,
                .available_seconds = limit,
            } };
        }
    }
    return checked;
}

pub const Actual = struct {
    seconds: u32,
    meters: ?u32 = null,
    watts: ?u32 = null,
    bpm: ?u16 = null,

    pub fn validate(self: Actual) !void {
        if (self.seconds == 0 or self.bpm == 0) return error.InvalidActual;
    }

    /// Nearest whole second per kilometer, ties up.
    pub fn pace(self: Actual) ?u64 {
        const meters = self.meters orelse return null;
        if (meters == 0 or self.seconds == 0) return null;
        return (@as(u64, self.seconds) * 1000 + meters / 2) / meters;
    }
};

pub const Log = struct {
    status: enum { completed, partial, skipped, open, failed },
    actual: ?Actual = null,
};

pub const Outcome = enum { unknown, met, missed };
pub const Assessment = struct {
    duration: Outcome = .unknown,
    distance: Outcome = .unknown,
    pace: Outcome = .unknown,
    power: Outcome = .unknown,
    zone: Outcome = .unknown,
};
pub const Evaluation = struct {
    actual_seconds: u64 = 0,
    completed_efforts: u8 = 0,
    partial_efforts: u8 = 0,
    failed_efforts: u8 = 0,
    assessments: []const Assessment,
    measured_joules: u64 = 0,

    /// Explicit opt-in. Only measured mechanical work contributes.
    pub fn evidence(self: Evaluation, workout_id: p.Id, at: p.Timestamp) ?recovery.ConditioningEvidence {
        if (self.measured_joules == 0) return null;
        return .{ .workout_id = workout_id, .observed_at = at, .joules = self.measured_joules };
    }
};

fn outcome(met: bool) Outcome {
    return if (met) .met else .missed;
}

pub fn evaluate(phases: []const Phase, logs: []const Log, out: []Assessment) !Evaluation {
    if (phases.len == 0 or phases.len > max_phases or logs.len != phases.len)
        return error.InvalidLog;
    if (out.len < phases.len) return error.OutputTooSmall;
    var result = Evaluation{ .assessments = out[0..phases.len] };
    for (phases, logs, out[0..phases.len]) |phase, log, *score| {
        const target = phase.target;
        try target.validate();
        score.* = .{};
        switch (log.status) {
            .completed, .partial => if (log.actual == null) return error.InvalidLog,
            .skipped, .open => if (log.actual != null) return error.InvalidLog,
            .failed => {},
        }
        if (phase.kind == .work) switch (log.status) {
            .completed => result.completed_efforts += 1,
            .partial => result.partial_efforts += 1,
            .failed => result.failed_efforts += 1,
            .skipped, .open => {},
        };
        const actual = log.actual orelse continue;
        try actual.validate();
        result.actual_seconds += actual.seconds;
        score.duration = outcome(actual.seconds >= target.seconds);
        if (target.meters) |goal| {
            if (actual.meters) |m| score.distance = outcome(m >= goal);
        }
        if (target.seconds_per_km) |goal| {
            if (actual.meters) |m| {
                if (m != 0) score.pace = outcome(@as(u64, actual.seconds) * 1000 <= @as(u64, goal) * m);
            }
        }
        if (actual.watts) |watts| {
            if (target.watts) |goal| score.power = outcome(watts >= goal);
            const joules = @as(u64, watts) * actual.seconds;
            result.measured_joules = try std.math.add(u64, result.measured_joules, joules);
        }
        if (target.zone) |zone| {
            if (actual.bpm) |bpm| score.zone = outcome(bpm >= zone.min_bpm and bpm <= zone.max_bpm);
        }
    }
    return result;
}

test {
    _ = @import("conditioning_test.zig");
}
