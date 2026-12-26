//! Advisory review over accepted programming and representative analytics sets.
//! Identifiers borrow the host snapshot. No proposal mutates a program.
const std = @import("std");
const Id = @import("../primitives.zig").Id;
const analytics = @import("../analytics.zig");
const adaptation = @import("../adaptation.zig");
const lifecycle = @import("lifecycle.zig");

pub const max_lifts = 16;
pub const max_observations = 32;
pub const Policy = struct {
    version: u32 = 1,
    minimum: u8 = 3,
    persistence: u8 = 2,
    effort_tolerance: u8 = 5,
    decline_percent: u8 = 5,
    maximum_step_percent: u8 = 5,
    minimum_adherence_percent: u8 = 75,
    fatigue_threshold: u32 = 400_000,
    cooldown: u8 = 2,
};

pub const Observation = struct {
    /// Accepted occurrence afterRevision, shared across lifts in the workout.
    revision: u64,
    row: analytics.Row,
    technique: Id,
    equipment: Id,
    assistance_grams: ?u32 = null,
    phase: @import("mesocycle.zig").Phase = .base,
    /// Completed and upper preferred credits for the same accepted window.
    workload: ?struct { completed: u64, ceiling: u64 } = null,
    /// Configured load jump relative to the accepted prescription.
    step: ?struct { increment_grams: u32, load_grams: u32 } = null,
};

pub const Lift = struct {
    exercise_id: Id,
    observations: []const Observation,
    adherence: ?analytics.occurrences.Ratio,
    volume_muscle_id: ?Id = null,
    continuity: @import("../exercise_selection.zig").Continuity = .fixed,
    local: adaptation.Readiness = .{},
};

pub const Action = enum {
    hold,
    reduce_load,
    reduce_volume,
    change_rep_range,
    swap_or_rotate,
    switch_progression,
    request_benchmark,
    consider_deload,
};

pub const Context = struct {
    technique: Id,
    equipment: Id,
    assistance_grams: ?u32,
    low_effort: u8,
    high_effort: u8,

    fn comparable(self: Context, other: Context, tolerance: u8) bool {
        return self.technique.eql(other.technique) and self.equipment.eql(other.equipment) and
            self.assistance_grams == other.assistance_grams and
            @max(self.high_effort, other.high_effort) - @min(self.low_effort, other.low_effort) <= tolerance;
    }
};

pub const FollowUp = struct {
    context: Context,
    exercise_id: Id,
    require_hits: bool,
    /// Same-effort performance must recover above the original decline cutoff.
    decline_cutoff_grams: ?u32,
};

pub const Accepted = struct {
    instance_id: Id,
    through_revision: u64,
    exercise_id: ?Id,
    action: Action,
    follow_up: [max_lifts]?FollowUp = @splat(null),
    version: u32 = 1,
};

pub const Request = struct {
    instance_id: Id,
    revision: u64,
    lifts: []const Lift,
    policy: Policy = .{},
    systemic: adaptation.Readiness = .{},
    accepted: ?Accepted = null,
};

pub const Reason = enum {
    insufficient_observations,
    maintenance,
    deload,
    low_adherence,
    unknown_adherence,
    changed_technique,
    changed_equipment,
    changed_assistance,
    incomparable_effort,
    insufficient_capability,
    cooldown,
    improving,
    stable,
    resolved,
    persistent,
};

pub const Finding = struct {
    exercise_id: Id,
    reason: Reason,
    comparable: u8 = 0,
    context: ?Context = null,
    baseline: ?analytics.Source = null,
    latest: ?analytics.Source = null,
    misses: u8 = 0,
    declines: u8 = 0,
    decline_cutoff_grams: ?u32 = null,
    excessive_workload: bool = false,
    excessive_step: bool = false,
    local_fatigue: bool = false,
};

pub const Report = struct {
    version: u32 = 1,
    instance_id: Id,
    revision: u64,
    findings: []const Finding,
    systemic: bool = false,
    /// Null for a program-wide review or when there are no options.
    exercise_id: ?Id = null,
    volume_muscle_id: ?Id = null,
    persistence: u8 = 2,
    options: [8]Action = undefined,
    count: u8 = 0,

    pub fn ranked(self: *const Report) []const Action {
        return self.options[0..self.count];
    }

    /// Record only after the host accepted one alternative against this snapshot.
    pub fn recordAccepted(self: *const Report, action: Action) !Accepted {
        if (self.count > self.options.len or
            std.mem.indexOfScalar(Action, self.ranked(), action) == null) return error.InvalidChoice;
        if (self.findings.len > max_lifts) return error.InvalidChoice;
        var accepted = Accepted{
            .instance_id = self.instance_id,
            .through_revision = self.revision,
            .exercise_id = self.exercise_id,
            .action = action,
        };
        for (self.findings, 0..) |f, i| {
            if (self.exercise_id) |id| {
                if (!id.eql(f.exercise_id)) continue;
            } else if (f.reason != .persistent) continue;
            accepted.follow_up[i] = .{
                .context = f.context orelse return error.InvalidChoice,
                .exercise_id = f.exercise_id,
                .require_hits = f.misses >= self.persistence,
                .decline_cutoff_grams = if (f.declines >= self.persistence)
                    f.decline_cutoff_grams
                else
                    null,
            };
        }
        return accepted;
    }

    fn add(self: *Report, action: Action) void {
        if (std.mem.indexOfScalar(Action, self.ranked(), action) != null) return;
        self.options[self.count] = action;
        self.count += 1;
    }

    pub fn acceptVolume(
        self: *const Report,
        input: adaptation.Inputs,
        proposal: adaptation.Proposal,
    ) !adaptation.State {
        _ = try self.recordAccepted(.reduce_volume);
        if (!self.instance_id.eql(input.instance_id) or proposal.decision != .decrease)
            return error.InvalidChoice;
        if (!self.systemic) {
            const muscle = self.volume_muscle_id orelse return error.InvalidChoice;
            if (!muscle.eql(input.target.muscle_id)) return error.InvalidChoice;
        }
        return adaptation.resolve(input, proposal, .{ .action = .accept });
    }

    pub fn proposeDeload(
        self: *const Report,
        program: @import("definition.zig").ProgramDefinition,
        state: lifecycle.ProgramState,
        planned: lifecycle.ResolvedSession,
    ) !lifecycle.ProgramStateProposal {
        _ = try self.recordAccepted(.consider_deload);
        if (!self.instance_id.eql(state.instance_id) or self.revision != state.revision)
            return error.StaleProposal;
        return lifecycle.proposeDeload(program, state, planned, .early);
    }
};

fn fatigued(r: adaptation.Readiness, p: Policy) !bool {
    const n = r.readiness orelse return false;
    if (n > 1_000_000) return error.InvalidEvidence;
    return r.confidence != .low and n <= p.fatigue_threshold;
}

fn effort(row: analytics.Row) ?u8 {
    if (row.rir_tenths) |rir| return 100 - rir;
    return row.rpe_tenths;
}

fn validate(lift: Lift, revision: u64) !void {
    _ = try Id.parse(lift.exercise_id.bytes);
    if (lift.volume_muscle_id) |id| _ = try Id.parse(id.bytes);
    if (lift.observations.len > max_observations) return error.TooMuchEvidence;
    if (lift.adherence) |a| {
        if (a.denominator == 0 or a.numerator > a.denominator) return error.InvalidEvidence;
    }
    for (lift.observations, 0..) |o, i| {
        const row = o.row;
        _ = try Id.parse(row.source.workout_id);
        if (row.source.set_id) |id| _ = try Id.parse(id);
        _ = try Id.parse(o.technique.bytes);
        _ = try Id.parse(o.equipment.bytes);
        if (o.revision == 0 or o.revision > revision or
            (i > 0 and lift.observations[i - 1].revision >= o.revision) or
            (row.rir_tenths orelse 0) > 100 or (row.rpe_tenths orelse 0) > 100 or
            (row.e1rm_grams orelse 1) == 0 or
            (row.rir_tenths != null and row.rpe_tenths != null and
                row.rir_tenths.? + row.rpe_tenths.? != 100)) return error.InvalidEvidence;
        if (o.step) |step| if (step.load_grams == 0) return error.InvalidEvidence;
        for (lift.observations[0..i]) |previous| {
            if (std.mem.eql(u8, previous.row.source.workout_id, row.source.workout_id))
                return error.InvalidEvidence;
        }
    }
}

// Compare every member of the trailing run with the latest context. A chain
// of individually small effort changes must not bridge dissimilar efforts.
fn barrier(o: Observation, latest: Observation) ?Reason {
    switch (o.phase) {
        .maintenance => return .maintenance,
        .deload, .recovery, .transition => return .deload,
        else => {},
    }
    if (!o.technique.eql(latest.technique)) return .changed_technique;
    if (!o.equipment.eql(latest.equipment)) return .changed_equipment;
    if (o.assistance_grams != latest.assistance_grams) return .changed_assistance;
    return null;
}

fn analyze(lift: Lift, request: Request) !Finding {
    const p = request.policy;
    var f = Finding{
        .exercise_id = lift.exercise_id,
        .reason = .insufficient_observations,
        .local_fatigue = try fatigued(lift.local, p),
    };
    var rows = lift.observations;
    var review: ?FollowUp = null;
    if (request.accepted) |accepted| {
        for (accepted.follow_up) |entry| {
            if (entry) |check| {
                if (check.exercise_id.eql(lift.exercise_id)) review = check;
            }
        }
        while (rows.len > 0 and rows[0].revision <= accepted.through_revision) rows = rows[1..];
        if (rows.len < p.cooldown) {
            f.reason = .cooldown;
            return f;
        }
    }
    if (rows.len == 0) return f;
    const latest = rows[rows.len - 1];
    f.latest = latest.row.source;
    var low: u8 = 100;
    var high: u8 = 0;
    var start = rows.len;
    while (start > 0) : (start -= 1) {
        if (barrier(rows[start - 1], latest)) |why| {
            f.reason = why;
            break;
        }
        const rating = effort(rows[start - 1].row) orelse {
            f.reason = .incomparable_effort;
            break;
        };
        low = @min(low, rating);
        high = @max(high, rating);
        if (high - low > p.effort_tolerance) {
            f.reason = .incomparable_effort;
            break;
        }
    }
    rows = rows[start..];
    f.comparable = @intCast(rows.len);
    if (rows.len < p.minimum) return f;
    f.context = .{
        .technique = latest.technique,
        .equipment = latest.equipment,
        .assistance_grams = latest.assistance_grams,
        .low_effort = low,
        .high_effort = high,
    };
    if (review) |check| {
        if (!check.context.comparable(f.context.?, p.effort_tolerance)) review = null;
    }
    f.baseline = rows[0].row.source;
    const a = lift.adherence orelse {
        f.reason = .unknown_adherence;
        return f;
    };
    if (@as(u64, a.numerator) * 100 < @as(u64, a.denominator) * p.minimum_adherence_percent) {
        f.reason = .low_adherence;
        return f;
    }
    assess(&f, rows, p, review);
    return f;
}

fn assess(f: *Finding, rows: []const Observation, p: Policy, review: ?FollowUp) void {
    // A peak must precede the entire confirmation run. Prefer the latest tie.
    var base: ?u32 = null;
    for (rows[0 .. rows.len - p.persistence]) |o| {
        const grams = o.row.e1rm_grams orelse continue;
        if (grams >= (base orelse 0)) {
            base = grams;
            f.baseline = o.row.source;
        }
    }
    if (base) |grams| {
        f.decline_cutoff_grams = @intCast(@as(u64, grams) * (100 - p.decline_percent) / 100);
    }
    var healthy: u8 = 0;
    var heavy: u8 = 0;
    var jumps: u8 = 0;
    var estimates: u8 = 0;
    for (rows[1..]) |o| {
        f.misses = if (o.row.target_met == false) f.misses + 1 else 0;
        const estimated = base != null and o.row.e1rm_grams != null;
        estimates = if (estimated) estimates + 1 else 0;
        const declined = estimated and o.row.e1rm_grams.? <= f.decline_cutoff_grams.?;
        f.declines = if (declined) f.declines + 1 else 0;
        if (review) |check| {
            const hit = if (check.require_hits) o.row.target_met == true else o.row.target_met != false;
            const recovered = if (check.decline_cutoff_grams) |cutoff|
                (o.row.e1rm_grams orelse 0) > cutoff
            else
                check.require_hits or estimated;
            healthy = if (hit and recovered and !declined) healthy + 1 else 0;
        }
        const high = if (o.workload) |w| w.completed > w.ceiling else false;
        heavy = if (high) heavy + 1 else 0;
        const large = if (o.step) |s| @as(u64, s.increment_grams) * 100 >
            @as(u64, s.load_grams) * p.maximum_step_percent else false;
        jumps = if (large) jumps + 1 else 0;
    }
    if (@max(f.misses, f.declines) >= p.persistence) {
        f.reason = .persistent;
        f.excessive_workload = heavy >= p.persistence;
        f.excessive_step = jumps >= p.persistence and f.misses >= p.persistence;
    } else if (healthy >= p.persistence) {
        f.reason = .resolved;
    } else if (estimates < p.persistence) {
        f.reason = .insufficient_capability;
    } else if (rows[rows.len - 1].row.e1rm_grams.? > base.?) {
        f.reason = .improving;
    } else {
        f.reason = .stable;
    }
}

pub fn evaluate(request: Request, out: []Finding) !Report {
    const p = request.policy;
    if (p.version != 1 or p.minimum < 3 or p.minimum > max_observations or
        p.persistence < 2 or p.persistence >= p.minimum or p.effort_tolerance > 100 or
        p.decline_percent == 0 or p.decline_percent >= 100 or p.maximum_step_percent == 0 or
        p.minimum_adherence_percent > 100 or p.fatigue_threshold > 1_000_000 or
        p.cooldown == 0 or p.cooldown > max_observations) return error.InvalidPolicy;
    _ = try Id.parse(request.instance_id.bytes);
    if (request.lifts.len > max_lifts) return error.TooMuchEvidence;
    if (out.len < request.lifts.len) return error.OutputLimitReached;
    if (request.accepted) |a| {
        _ = try Id.parse(a.instance_id.bytes);
        if (a.exercise_id) |id| _ = try Id.parse(id.bytes);
        for (a.follow_up) |entry| {
            if (entry) |check| {
                _ = try Id.parse(check.exercise_id.bytes);
                _ = try Id.parse(check.context.technique.bytes);
                _ = try Id.parse(check.context.equipment.bytes);
                if (check.context.high_effort > 100 or
                    check.context.low_effort > check.context.high_effort) return error.InvalidEvidence;
            }
        }
        if (!a.instance_id.eql(request.instance_id) or a.version != p.version or
            a.through_revision > request.revision) return error.InvalidEvidence;
    }
    const fatigue = try fatigued(request.systemic, p);
    var report = Report{
        .instance_id = request.instance_id,
        .revision = request.revision,
        .findings = out[0..request.lifts.len],
        .persistence = p.persistence,
    };
    var persistent: u8 = 0;
    var selected: ?usize = null;
    var benchmark: ?usize = null;
    for (request.lifts, 0..) |lift, i| {
        try validate(lift, request.revision);
        for (request.lifts[0..i]) |previous| {
            if (previous.exercise_id.eql(lift.exercise_id)) return error.InvalidEvidence;
        }
        out[i] = try analyze(lift, request);
        switch (out[i].reason) {
            .persistent => {
                persistent += 1;
                if (selected == null) selected = i;
            },
            .insufficient_capability => if (benchmark == null) {
                benchmark = i;
            },
            else => {},
        }
    }
    if (persistent >= 2 and fatigue) {
        report.systemic = true;
        report.add(.consider_deload);
        report.add(.reduce_volume);
        report.add(.hold);
    } else if (selected) |i| {
        const f = out[i];
        report.exercise_id = f.exercise_id;
        report.volume_muscle_id = request.lifts[i].volume_muscle_id;
        if (f.excessive_workload or f.local_fatigue) report.add(.reduce_volume);
        if (f.excessive_step) report.add(.switch_progression);
        if (f.declines >= p.persistence) report.add(.reduce_load);
        report.add(.hold);
        report.add(.change_rep_range);
        report.add(.switch_progression);
        if (request.lifts[i].continuity != .fixed) report.add(.swap_or_rotate);
    } else if (benchmark) |i| {
        report.exercise_id = out[i].exercise_id;
        report.add(.request_benchmark);
    }
    return report;
}
