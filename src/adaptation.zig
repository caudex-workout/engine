//! Per-muscle program intent. Results borrow identifiers from the immutable
//! input snapshot. No allocation, persistence or advancement of a rotation.
const std = @import("std");
const volume = @import("volume.zig");
const recovery = @import("recovery.zig");
const primitives = @import("primitives.zig");
const Id = primitives.Id;
const Timestamp = primitives.Timestamp;
const Level = recovery.Level;
const unit = volume.units_per_set;

pub const max_exposures = 32;
pub const max_feedback_per_exposure = 16;

pub const Policy = enum { fixed, hypertrophy };
pub const Scope = enum { continuing, remainder, next_window };
pub const Config = struct {
    policy: Policy = .hypertrophy,
    version: u32 = 1,
    scope: Scope = .continuing,
    increase: u64 = unit,
    decrease: u64 = unit,
    floor: u64 = 0,
    ceiling: u64 = volume.max_state_credit,
    window_limit: u64 = 2 * unit,
    minimum_exposures: u8 = 2,
    favorable_required: u8 = 2,
    adverse_required: u8 = 2,
    cooldown: u8 = 2,
    reversal_extra: u8 = 1,
    minimum_readiness: u32 = 600_000,
    systemic_threshold: u32 = 400_000,
    allow_frequency_change: bool = false,
    frequency_ceiling: u16 = 7,
};

pub const Feedback = struct {
    id: Id,
    /// Higher revisions replace the complete earlier report with the same ID.
    revision: u32 = 1,
    withdrawn: bool = false,
    observed_at: Timestamp,
    timing: enum { immediate, delayed, before_next },
    provenance: @import("athlete_profile.zig").ObservationProvenance = .athlete_reported,
    exercise_id: ?Id = null,
    muscle_id: ?Id = null,
    stimulus: ?Level = null,
    pump: ?Level = null,
    soreness: ?Level = null,
    recovery_timing: ?enum { before_next, still_sore } = null,
    workload: ?Level = null,
    session_difficulty: ?Level = null,
    discomfort: ?Level = null,
};

pub const Performance = enum { unknown, met, exceeded, missed, declined };
pub const Attribution = enum { unknown, comparable, interrupted, substituted, missed };

/// The host identifies comparable prescriptions. Method holds are ambiguous
/// (including held failures) and cannot establish successful completion.
pub fn fromEvaluation(evaluation: @import("canonical.zig").ExerciseEvaluation) Performance {
    const outcome = evaluation.outcome;
    if (std.mem.eql(u8, outcome, "advanced") or std.mem.eql(u8, outcome, "increased"))
        return .exceeded;
    if (std.mem.eql(u8, outcome, "regressed") or std.mem.eql(u8, outcome, "decreased"))
        return .declined;
    return .unknown;
}

pub const CreditSplit = struct { direct: u64 = 0, indirect: u64 = 0 };
pub const EvidenceSource = struct {
    credit_id: Id = volume.CreditPolicy.firstParty().id,
    credit_version: u32 = 1,
    recovery_id: Id = recovery.Policy.firstParty().id,
    recovery_version: u32 = 1,
};
pub const Exposure = struct {
    /// Stable, strictly increasing per muscle across the whole instance.
    sequence: u32,
    window: u32,
    workout_id: Id,
    occurrence_id: ?Id = null,
    completed_at: Timestamp,
    volume: volume.Observation,
    completed_split: ?CreditSplit = null,
    performance: Performance = .unknown,
    attribution: Attribution = .unknown,
    feedback: []const Feedback = &.{},
};

pub const Readiness = struct {
    readiness: ?u32 = null,
    confidence: recovery.Confidence = .low,
};

pub const ReadinessPair = struct { local: Readiness, systemic: Readiness };

pub fn fromRecovery(state: recovery.State, muscle_id: Id) ReadinessPair {
    return .{
        .local = if (state.find(muscle_id)) |m| .{
            .readiness = m.readiness,
            .confidence = m.confidence,
        } else .{},
        .systemic = .{ .readiness = state.systemic.readiness, .confidence = state.systemic.confidence },
    };
}

pub const Inputs = struct {
    source: EvidenceSource = .{},
    instance_id: Id,
    /// Original program target, including athlete overrides. Never overwrite
    /// this with the adjusted target when resuming a policy.
    target: volume.Target,
    window: u32,
    as_of: Timestamp,
    state: ?State = null,
    config: Config = .{},
    exposures: []const Exposure,
    local: Readiness = .{},
    systemic: Readiness = .{},
};

pub const Action = enum { accept, reject, override };
pub const Choice = struct {
    action: Action,
    delta: ?i64 = null,
    /// Host confirms its rotation can deliver the extra exposure.
    rotation_confirmed: bool = false,
};
pub const State = struct {
    source: EvidenceSource = .{},
    instance_id: Id,
    original: volume.Target,
    target: volume.Target,
    config: Config,
    revision: u32,
    consumed_through: u32,
    evaluated_at: Timestamp,
    last_window: u32,
    window_spent: u64,
    last_delta: i64,
    /// A short opposing streak cannot reset the controller's direction or
    /// become invisible when the host subsequently trims the evidence window.
    reversal_pending: bool = false,
    last_action: Action,
    effective_window: u32,
    expires_after_window: ?u32,
};

pub const Decision = enum { increase, decrease, maintain, defer_change, review, redistribute };
pub const Reason = enum {
    fixed_volume,
    athlete_override,
    no_preference,
    insufficient_evidence,
    consumed_evidence,
    systemic_fatigue,
    local_readiness,
    uncertain_readiness,
    conflicting_reports,
    discomfort,
    poor_tolerance,
    reduced_prescription,
    insufficient_stimulus,
    productive,
    demanding_exposures,
    adjustment_pending,
    cooldown,
    reversal_guard,
    adaptation_bound,
    window_limit,
};

/// Each bit in an exposure's mask identifies one active report by its index
/// in the immutable input. Consumed reports and superseded revisions have no bit.
pub const Evidence = struct {
    active_reports: [max_exposures]u16 = @splat(0),
    first_new_index: u8 = 0,
    new_exposures: u8 = 0,
    comparable: u8 = 0,
    interrupted: u8 = 0,
    incomplete: u8 = 0,
    reduced_prescription: u8 = 0,
    inadequate_stimulus: u8 = 0,
    satisfactory: u8 = 0,
    poor_performance: u8 = 0,
    persistent_soreness: u8 = 0,
    favorable_run: u8 = 0,
    adverse_run: u8 = 0,
    productive_run: u8 = 0,
    demanding_run: u8 = 0,
    conflicting: bool = false,
    discomfort: bool = false,
    hard_session: bool = false,
    prescribed_credit: u64 = 0,
    completed_credit: u64 = 0,
    direct_raw_sets: u64 = 0,
    indirect_raw_sets: u64 = 0,
    completed_split: ?CreditSplit = .{},
    local: Readiness,
    systemic: Readiness,
};

pub const Proposal = struct {
    snapshot: [4]u32,
    decision: Decision,
    reason: Reason,
    evidence: Evidence,
    current: volume.Target,
    proposed: volume.Target,
    requested_delta: i64 = 0,
    effective_delta: i64 = 0,
    proposed_state: State,
    /// Advisory only. Existing rotations cannot grow an additional occurrence.
    rotation_change_required: bool = false,
    review_session_workload: bool = false,
};

pub const Error = error{
    InvalidConfig,
    InvalidState,
    InvalidTarget,
    InvalidEvidence,
    TooMuchEvidence,
    ConflictingRevision,
    StaleProposal,
    InvalidChoice,
    Overflow,
};

fn validId(id: Id) bool {
    _ = Id.parse(id.bytes) catch return false;
    return true;
}

fn instant(at: Timestamp) Error!Timestamp {
    return Timestamp.parse(at.bytes) catch error.InvalidEvidence;
}

fn checkTarget(t: volume.Target) Error!void {
    if (!validId(t.muscle_id) or !validId(t.source.id) or !volume.validTarget(t))
        return error.InvalidTarget;
}

fn checkConfig(c: Config) Error!void {
    if (c.version != 1 or c.floor > c.ceiling or c.ceiling > volume.max_state_credit or
        c.increase > volume.max_state_credit or c.decrease > volume.max_state_credit or
        c.window_limit > volume.max_state_credit or c.minimum_readiness > recovery.readiness_units or
        c.systemic_threshold > recovery.readiness_units or c.frequency_ceiling == 0)
        return error.InvalidConfig;
    for ([_]u8{ c.minimum_exposures, c.favorable_required, c.adverse_required, c.cooldown }) |n|
        if (n == 0 or n > max_exposures) return error.InvalidConfig;
    if (@as(u16, @max(c.favorable_required, c.adverse_required)) + c.reversal_extra > max_exposures)
        return error.InvalidConfig;
}

// Compare borrowed IDs by content, including across separately decoded requests.
fn equal(a: anytype, b: @TypeOf(a)) bool {
    switch (@typeInfo(@TypeOf(a))) {
        .@"struct" => |s| {
            inline for (s.fields) |f| if (!equal(@field(a, f.name), @field(b, f.name))) return false;
            return true;
        },
        .optional => return if (a) |v| b != null and equal(v, b.?) else b == null,
        .pointer => return std.mem.eql(u8, a, b),
        .array => return std.mem.eql(std.meta.Child(@TypeOf(a)), &a, &b),
        else => return a == b,
    }
}

fn preference(t: volume.Target) ?u64 {
    return t.preferred_minimum orelse t.preferred_maximum;
}

fn withDelta(t: volume.Target, delta: i64) volume.Target {
    var changed = t;
    if (t.preferred_minimum) |p| changed.preferred_minimum = @intCast(@as(i64, @intCast(p)) + delta);
    if (t.preferred_maximum) |p| changed.preferred_maximum = @intCast(@as(i64, @intCast(p)) + delta);
    return changed;
}

/// Resolve the overlay separately from the released program's occurrence cursor.
pub fn effectiveTarget(instance: Id, original: volume.Target, s: State, window: u32) Error!volume.Target {
    try checkTarget(original);
    try checkTarget(s.target);
    try checkConfig(s.config);
    _ = try instant(s.evaluated_at);
    if (!validId(s.source.credit_id) or !validId(s.source.recovery_id) or
        s.source.credit_version == 0 or s.source.recovery_version == 0) return error.InvalidState;
    if (!validId(instance) or !s.instance_id.eql(instance) or !equal(original, s.original) or
        window < s.last_window or s.window_spent > s.config.window_limit or
        @abs(s.last_delta) > (if (s.last_delta > 0) s.config.increase else s.config.decrease) or
        s.revision == 0 or (s.consumed_through == 0 and !equal(original, s.target)))
        return error.InvalidState;
    const base = preference(original) orelse 0;
    const adjusted = preference(s.target) orelse 0;
    const difference = @as(i64, @intCast(adjusted)) - @as(i64, @intCast(base));
    // Even without the prior snapshot, each revision can authorize at most
    // one frequency step or one bounded volume change.
    const frequency_steps = (s.target.desired_exposures orelse 0) -| (original.desired_exposures orelse 0);
    if (frequency_steps > s.revision) return error.InvalidState;
    const revisions: u128 = s.revision - frequency_steps;
    const step = if (difference > 0) s.config.increase else s.config.decrease;
    if (@abs(difference) > revisions * @min(step, s.config.window_limit) or
        @abs(s.last_delta) > s.config.window_limit) return error.InvalidState;
    var expected = withDelta(original, difference);
    if (s.config.allow_frequency_change and original.desired_exposures != null and
        (s.target.desired_exposures orelse 0) >= original.desired_exposures.? and
        (s.target.desired_exposures orelse 0) <= s.config.frequency_ceiling)
        expected.desired_exposures = s.target.desired_exposures;
    if (!equal(expected, s.target)) return error.InvalidState;
    if (difference != 0 and (s.last_delta == 0 or s.config.window_limit == 0))
        return error.InvalidState;
    if (!equal(original, s.target) and (original.source.kind == .athlete_override or
        s.config.policy == .fixed or adjusted < s.config.floor or adjusted > s.config.ceiling))
        return error.InvalidState;
    if (s.config.scope == .continuing) {
        if (s.expires_after_window != null or s.effective_window > s.last_window) return error.InvalidState;
    } else if (s.expires_after_window != s.effective_window or
        s.effective_window > s.last_window +| @as(u32, @intFromBool(s.config.scope == .next_window)))
        return error.InvalidState;
    if (window < s.effective_window or window > (s.expires_after_window orelse std.math.maxInt(u32)))
        return original;
    return s.target;
}

const Signals = struct {
    low: bool = false,
    adequate: bool = false,
    recovered: bool = false,
    persistent: bool = false,
    sore: bool = false,
    demanding: bool = false,
    difficult: bool = false,
    discomfort: bool = false,

    fn add(self: *Signals, report: Feedback) void {
        if (report.stimulus) |level| {
            if (@intFromEnum(level) < @intFromEnum(Level.moderate)) self.low = true else self.adequate = true;
        }
        self.recovered = self.recovered or report.recovery_timing == .before_next;
        self.persistent = self.persistent or report.recovery_timing == .still_sore or
            (report.timing == .before_next and high(report.soreness));
        self.sore = self.sore or high(report.soreness);
        self.demanding = self.demanding or high(report.workload);
        self.difficult = self.difficult or high(report.session_difficulty);
        self.discomfort = self.discomfort or high(report.discomfort);
    }
};

fn high(level: ?Level) bool {
    return level == .high or level == .very_high;
}

fn reports(input: Inputs, index: usize, mask: *u16) Error!Signals {
    const e = input.exposures[index];
    var signals: Signals = .{};
    for (e.feedback, 0..) |f, j| {
        if (!validId(f.id) or f.revision == 0 or
            (f.exercise_id != null and !validId(f.exercise_id.?)) or
            (f.muscle_id != null and !f.muscle_id.?.eql(input.target.muscle_id)) or
            (f.timing == .immediate and f.recovery_timing != null) or
            (f.recovery_timing == .still_sore and f.timing != .before_next))
            return error.InvalidEvidence;
        const collected = try instant(f.observed_at);
        if (collected.before(e.completed_at) or input.as_of.before(collected))
            return error.InvalidEvidence;
        for (input.exposures[0..index]) |prior|
            for (prior.feedback) |old| if (old.id.eql(f.id)) return error.InvalidEvidence;
        var active = !f.withdrawn;
        for (e.feedback, 0..) |other, k| {
            if (!other.id.eql(f.id)) continue;
            if (other.revision == f.revision and !equal(other, f)) return error.ConflictingRevision;
            if (other.revision > f.revision or (other.revision == f.revision and k < j)) active = false;
        }
        if (active) {
            mask.* |= @as(u16, 1) << @intCast(j);
            signals.add(f);
        }
    }
    return signals;
}

fn accumulate(ev: *Evidence, e: Exposure, signals: Signals, target: volume.Target) void {
    const v = e.volume;
    ev.new_exposures += 1;
    ev.prescribed_credit += v.prescribed_credit;
    ev.completed_credit += v.completed_credit;
    ev.direct_raw_sets += v.direct_raw_sets;
    ev.indirect_raw_sets += v.indirect_raw_sets;
    if (ev.completed_split) |*total| {
        if (e.completed_split) |split| {
            total.direct += split.direct;
            total.indirect += split.indirect;
        } else ev.completed_split = null;
    }
    const comparable = e.attribution == .comparable;
    const adherent = v.prescribed_credit != 0 and v.completed_credit >= v.prescribed_credit;
    const satisfactory = comparable and adherent and (e.performance == .met or e.performance == .exceeded);
    const poor = comparable and (e.performance == .missed or e.performance == .declined);
    const conflict = (signals.low and signals.adequate) or (signals.persistent and signals.recovered);
    const adverse = comparable and (poor or signals.persistent) and !conflict;
    // Do not infer a weekly distribution. Where a desired frequency is
    // explicit, less than half the average share is weak escalation evidence.
    const frequency: u64 = target.desired_exposures orelse 0;
    const reduced = frequency > 0 and v.prescribed_credit * frequency * 2 < (preference(target) orelse 0);
    ev.reduced_prescription += @intFromBool(reduced);
    const ready = satisfactory and !signals.persistent and !signals.difficult and !conflict and
        !signals.discomfort and (!signals.sore or signals.recovered);
    ev.comparable += @intFromBool(comparable);
    ev.interrupted += @intFromBool(e.attribution == .interrupted);
    ev.incomplete += @intFromBool(!adherent);
    ev.satisfactory += @intFromBool(satisfactory);
    ev.poor_performance += @intFromBool(poor);
    ev.inadequate_stimulus += @intFromBool(signals.low);
    ev.persistent_soreness += @intFromBool(signals.persistent);
    ev.discomfort = ev.discomfort or signals.discomfort;
    ev.hard_session = ev.hard_session or signals.difficult;
    ev.conflicting = ev.conflicting or conflict or (signals.low and adverse);
    // One vote per exposure. Soreness and a poor performance on the same
    // workout never count as two failures. Readiness only gates increases.
    ev.favorable_run = if (ready and signals.low and !signals.demanding and !reduced) ev.favorable_run + 1 else 0;
    ev.adverse_run = if (adverse) ev.adverse_run + 1 else 0;
    ev.productive_run = if (ready and signals.adequate) ev.productive_run + 1 else 0;
    ev.demanding_run = if (ready and signals.demanding) ev.demanding_run + 1 else 0;
}

/// Project all evidence newer than the accepted watermark, across explicit
/// asynchronous windows. The validated snapshot is also usable by custom policies.
pub fn project(input: Inputs) Error!Evidence {
    if (input.exposures.len > max_exposures) return error.TooMuchEvidence;
    try checkConfig(input.config);
    try checkTarget(input.target);
    if (!validId(input.instance_id) or (input.local.readiness orelse 0) > recovery.readiness_units or
        (input.systemic.readiness orelse 0) > recovery.readiness_units) return error.InvalidEvidence;
    if (!validId(input.source.credit_id) or !validId(input.source.recovery_id) or
        input.source.credit_version == 0 or input.source.recovery_version == 0) return error.InvalidEvidence;
    const now = try instant(input.as_of);
    var target = input.target;
    const consumed = if (input.state) |s| blk: {
        target = try effectiveTarget(input.instance_id, input.target, s, input.window);
        if (now.before(try instant(s.evaluated_at))) return error.InvalidState;
        if (!equal(s.config, input.config) or !equal(s.source, input.source)) return error.InvalidState;
        break :blk s.consumed_through;
    } else 0;
    var ev: Evidence = .{ .local = input.local, .systemic = input.systemic };
    for (input.exposures, 0..) |e, i| {
        if (e.feedback.len > max_feedback_per_exposure) return error.TooMuchEvidence;
        if (!validId(e.workout_id) or (e.occurrence_id != null and !validId(e.occurrence_id.?)) or
            e.sequence == 0 or e.window > input.window or now.before(try instant(e.completed_at)) or
            !e.volume.muscle_id.eql(input.target.muscle_id) or
            e.volume.prescribed_credit > volume.max_state_credit or
            e.volume.completed_credit > volume.max_state_credit or
            e.volume.exposure_count > 1 or e.volume.prescribed_exposure_count > 1)
            return error.InvalidEvidence;
        if (e.completed_split) |split| {
            if (split.direct > e.volume.completed_credit or split.indirect != e.volume.completed_credit - split.direct)
                return error.InvalidEvidence;
        }
        if (e.volume.target) |t| {
            try checkTarget(t);
            if (!t.muscle_id.eql(input.target.muscle_id)) return error.InvalidEvidence;
        }
        if (e.volume.last_exposure) |at| _ = try instant(at);
        for (input.exposures[0..i]) |prev| {
            if (prev.workout_id.eql(e.workout_id) or prev.sequence >= e.sequence or
                prev.window > e.window or e.completed_at.before(prev.completed_at))
                return error.InvalidEvidence;
        }
        var mask: u16 = 0;
        const signals = try reports(input, i, &mask);
        if (e.sequence <= consumed) {
            ev.first_new_index += 1;
            continue;
        }
        ev.active_reports[i] = mask;
        accumulate(&ev, e, signals, target);
    }
    return ev;
}

// A replay key, not a signature or permission to trust a client. The host
// supplies its own current snapshot and the engine reconstructs the proposal.
fn fingerprint(input: Inputs) [4]u32 {
    var buffer: [256]u8 = undefined;
    var sink = std.Io.Writer.Hashing(std.crypto.hash.sha2.Sha256).init(&buffer);
    std.json.Stringify.value(input, .{}, &sink.writer) catch unreachable;
    sink.writer.flush() catch unreachable;
    const bytes = sink.hasher.finalResult();
    var key: [4]u32 = undefined;
    for (&key, 0..) |*part, i| part.* = std.mem.readInt(u32, bytes[4 * i ..][0..4], .big);
    return key;
}

fn through(input: Inputs) u32 {
    const prior = if (input.state) |s| s.consumed_through else 0;
    if (input.exposures.len == 0) return prior;
    return @max(prior, input.exposures[input.exposures.len - 1].sequence);
}

fn initial(input: Inputs, evidence: Evidence) Error!Proposal {
    var next = input.state orelse State{
        .source = input.source,
        .instance_id = input.instance_id,
        .original = input.target,
        .target = input.target,
        .config = input.config,
        .revision = 0,
        .consumed_through = 0,
        .evaluated_at = input.as_of,
        .last_window = input.window,
        .window_spent = 0,
        .last_delta = 0,
        .last_action = .accept,
        .effective_window = input.window,
        .expires_after_window = if (input.config.scope == .continuing) null else input.window,
    };
    const current = if (input.state) |s|
        try effectiveTarget(input.instance_id, input.target, s, input.window)
    else
        input.target;
    next.revision = std.math.add(u32, next.revision, 1) catch return error.Overflow;
    if (next.last_window != input.window) next.window_spent = 0;
    next.last_window = input.window;
    next.evaluated_at = input.as_of;
    next.last_action = .accept;
    return .{
        .snapshot = fingerprint(input),
        .current = current,
        .proposed = current,
        .decision = .defer_change,
        .reason = .insufficient_evidence,
        .evidence = evidence,
        .proposed_state = next,
    };
}

fn schedule(input: Inputs, proposal: *Proposal) Error!void {
    const s = &proposal.proposed_state;
    const start = if (input.config.scope == .next_window)
        std.math.add(u32, input.window, 1) catch return error.Overflow
    else
        input.window;
    s.effective_window = start;
    s.expires_after_window = if (input.config.scope == .continuing) null else start;
    s.target = proposal.proposed;
    s.reversal_pending = false;
    s.consumed_through = through(input);
}

/// Move the preferred interval as a unit. The minimum and hard cap belong to
/// the program. The adaptation floor/ceiling apply to its lower anchor only.
fn adjust(input: Inputs, p: *Proposal, requested: i64) Error!void {
    const c = input.config;
    const t = p.current;
    const lower = preference(t) orelse return error.InvalidTarget;
    const upper = t.preferred_maximum orelse lower;
    const allowance = if (requested > 0)
        @min(c.increase, c.ceiling -| lower, (t.hard_cap orelse volume.max_state_credit) -| upper)
    else
        @min(c.decrease, lower -| @max(t.minimum orelse 0, c.floor));
    const budget = c.window_limit - p.proposed_state.window_spent;
    const size = @min(allowance, budget, @abs(requested));
    p.requested_delta = requested;
    if (requested == 0 or size < @abs(requested)) p.reason = if (budget < allowance) .window_limit else .adaptation_bound;
    if (size == 0) return;
    p.decision = if (requested > 0) .increase else .decrease;
    p.effective_delta = if (requested > 0) @intCast(size) else -@as(i64, @intCast(size));
    p.proposed = withDelta(t, p.effective_delta);
    try checkTarget(p.proposed);
    p.proposed_state.window_spent += size;
    p.proposed_state.last_delta = p.effective_delta;
    try schedule(input, p);
}

fn isReady(r: Readiness, minimum: u32) bool {
    return r.readiness != null and r.readiness.? >= minimum and r.confidence != .low;
}

fn interpret(input: Inputs, p: *Proposal) Error!Reason {
    const c = input.config;
    const ev = p.evidence;
    const s = p.proposed_state;
    if (c.policy == .fixed) {
        p.decision = .maintain;
        return .fixed_volume;
    }
    if (input.systemic.readiness != null and input.systemic.readiness.? < c.systemic_threshold) {
        p.decision = .review;
        p.review_session_workload = true;
        return .systemic_fatigue;
    }
    if (input.target.source.kind == .athlete_override) return .athlete_override;
    const anchor = preference(p.current) orelse return .no_preference;
    if (anchor < c.floor or anchor > c.ceiling) return .adaptation_bound;
    if (s.effective_window > input.window or
        (c.scope == .next_window and
            s.effective_window == input.window and !equal(s.original, s.target)))
        return .adjustment_pending;
    if (ev.new_exposures == 0 and s.consumed_through != 0) return .consumed_evidence;
    if (ev.discomfort) {
        p.decision = .review;
        return .discomfort;
    }
    if (s.last_delta != 0 and ev.new_exposures < c.cooldown) return .cooldown;
    if (ev.comparable < c.minimum_exposures) return .insufficient_evidence;
    if (ev.adverse_run >= c.adverse_required) {
        if ((s.last_delta > 0 or s.reversal_pending) and ev.adverse_run < c.adverse_required + c.reversal_extra)
            return .reversal_guard;
        p.reason = .poor_tolerance;
        try adjust(input, p, -@as(i64, @intCast(c.decrease)));
        return p.reason;
    }
    if (@max(ev.favorable_run, ev.productive_run, ev.demanding_run) < c.favorable_required) {
        if (ev.conflicting or ev.hard_session or ev.poor_performance != 0 or ev.persistent_soreness != 0)
            return .conflicting_reports;
        if (ev.reduced_prescription > 0) return .reduced_prescription;
    }
    if (input.local.readiness != null and input.local.readiness.? < c.minimum_readiness)
        return .local_readiness;
    if (!isReady(input.local, c.minimum_readiness) or !isReady(input.systemic, c.minimum_readiness))
        return .uncertain_readiness;
    if (ev.demanding_run >= c.favorable_required and c.allow_frequency_change) {
        if (p.current.desired_exposures) |n| {
            if (n < c.frequency_ceiling) {
                p.proposed.desired_exposures = n + 1;
                p.decision = .redistribute;
                p.rotation_change_required = true;
                try schedule(input, p);
                return .demanding_exposures;
            }
        }
    }
    if (ev.favorable_run >= c.favorable_required) {
        if ((s.last_delta < 0 or s.reversal_pending) and ev.favorable_run < c.favorable_required + c.reversal_extra)
            return .reversal_guard;
        p.reason = .insufficient_stimulus;
        try adjust(input, p, @intCast(c.increase));
        return p.reason;
    }
    if (ev.productive_run >= c.favorable_required) {
        p.decision = .maintain;
        p.proposed_state.consumed_through = through(input);
        return .productive;
    }
    return .insufficient_evidence;
}

pub fn evaluate(input: Inputs) Error!Proposal {
    var proposal = try initial(input, try project(input));
    proposal.reason = try interpret(input, &proposal);
    if (proposal.reason == .reversal_guard) proposal.proposed_state.reversal_pending = true;
    return proposal;
}

/// Rejection records a watermark without changing the effective target.
/// Overrides replace a material volume proposal and obey the same bounds.
/// Partial acceptance is one independent muscle at a time.
pub fn resolve(input: Inputs, proposal: Proposal, choice: Choice) Error!State {
    const fresh = try evaluate(input);
    if (!equal(proposal, fresh)) return error.StaleProposal;
    if ((choice.action == .override) != (choice.delta != null)) return error.InvalidChoice;
    if (choice.rotation_confirmed != (choice.action == .accept and fresh.rotation_change_required))
        return error.InvalidChoice;
    if (choice.action == .accept) return fresh.proposed_state;
    var result = try initial(input, fresh.evidence);
    result.proposed_state.last_action = choice.action;
    if (choice.delta) |delta| {
        if (fresh.effective_delta == 0 or delta == 0 or
            (fresh.effective_delta > 0) != (delta > 0)) return error.InvalidChoice;
        try adjust(input, &result, delta);
        if (result.effective_delta != delta) return error.InvalidChoice;
    }
    result.proposed_state.consumed_through = through(input);
    return result.proposed_state;
}

const Fixture = struct {
    const chest: Id = .{ .bytes = "chest" };
    const now: Timestamp = .{ .bytes = "2026-10-25T12:00:00Z" };
    const good: Readiness = .{ .readiness = 850_000, .confidence = .moderate };
    const target: volume.Target = .{
        .muscle_id = chest,
        .minimum = unit,
        .preferred_minimum = 3 * unit,
        .preferred_maximum = 4 * unit,
        .hard_cap = 7 * unit,
        .desired_exposures = 2,
        .source = .{ .kind = .program_strategy, .id = .{ .bytes = "plan" } },
    };

    feedback: [3]Feedback = undefined,
    exposures: [3]Exposure = undefined,

    fn inputs(self: *Fixture) Inputs {
        for (0..3) |i| {
            const id: Id = .{ .bytes = "abc"[i..][0..1] };
            self.feedback[i] = .{
                .id = id,
                .observed_at = now,
                .timing = .before_next,
                .stimulus = .low,
                .recovery_timing = .before_next,
            };
            self.exposures[i] = .{
                .sequence = @intCast(i + 1),
                .window = @intCast(i),
                .workout_id = id,
                .completed_at = now,
                .feedback = self.feedback[i..][0..1],
                .volume = .{ .muscle_id = chest, .prescribed_credit = 3 * unit, .completed_credit = 3 * unit },
                .performance = .met,
                .attribution = .comparable,
            };
        }
        return .{
            .instance_id = .{ .bytes = "program" },
            .target = target,
            .window = 2,
            .as_of = now,
            .exposures = self.exposures[0..2],
            .local = good,
            .systemic = good,
        };
    }
};

test "adaptive intent accepts, rejects, overrides, and checks stale or altered proposals" {
    var f: Fixture = .{};
    var input = f.inputs();
    const proposal = try evaluate(input);
    try std.testing.expect(equal(proposal, try evaluate(input)));
    try std.testing.expectEqual(Decision.increase, proposal.decision);
    try std.testing.expectEqual(4 * unit, proposal.proposed.preferred_minimum.?);
    const rejected = try resolve(input, proposal, .{ .action = .reject });
    try std.testing.expect(equal(input.target, rejected.target));
    try std.testing.expectError(error.InvalidChoice, resolve(input, proposal, .{ .action = .override, .delta = 2 * unit }));
    const modified = try resolve(input, proposal, .{ .action = .override, .delta = unit / 2 });
    try std.testing.expectEqual(3 * unit + unit / 2, modified.target.preferred_minimum.?);
    var forged = proposal;
    forged.proposed_state.target.hard_cap = null;
    try std.testing.expectError(error.StaleProposal, resolve(input, forged, .{ .action = .accept }));
    const accepted = try resolve(input, proposal, .{ .action = .accept });
    input.state = accepted;
    try std.testing.expectError(error.StaleProposal, resolve(input, proposal, .{ .action = .accept }));
    try std.testing.expectEqual(Reason.consumed_evidence, (try evaluate(input)).reason);
    input.exposures = &f.exposures;
    try std.testing.expectEqual(1, (try evaluate(input)).evidence.new_exposures);
    input.instance_id.bytes = "different";
    try std.testing.expectError(error.InvalidState, evaluate(input));
}

test "feedback semantics, recovery veto, performance alone, interruption and fixed control" {
    var f: Fixture = .{};
    var input = f.inputs();
    for (&f.feedback) |*r| r.stimulus = .moderate;
    try std.testing.expectEqual(Decision.maintain, (try evaluate(input)).decision);
    for (&f.feedback) |*r| {
        r.stimulus = null;
        r.pump = .low;
    }
    try std.testing.expectEqual(Decision.defer_change, (try evaluate(input)).decision);
    for (&f.exposures) |*e| e.feedback = &.{};
    try std.testing.expectEqual(Reason.insufficient_evidence, (try evaluate(input)).reason);
    for (&f.exposures) |*e| e.performance = .missed;
    try std.testing.expectEqual(Decision.decrease, (try evaluate(input)).decision);
    for (&f.exposures) |*e| e.attribution = .interrupted;
    try std.testing.expectEqual(Decision.defer_change, (try evaluate(input)).decision);
    input = f.inputs();
    input.systemic.readiness = 200_000;
    const review = try evaluate(input);
    try std.testing.expect(review.review_session_workload and review.effective_delta == 0);
    input.systemic = Fixture.good;
    for (&f.feedback) |*r| r.recovery_timing = .still_sore;
    for (&f.exposures) |*e| e.performance = .declined;
    const decrease = try evaluate(input);
    try std.testing.expect(decrease.evidence.conflicting);
    try std.testing.expectEqual(Decision.decrease, decrease.decision);
    try std.testing.expectEqual(2 * unit, decrease.proposed.preferred_minimum.?);
    input.config.policy = .fixed;
    try std.testing.expectEqual(Reason.fixed_volume, (try evaluate(input)).reason);
}

test "corrections, contradictions and withdrawal use stable observation identity" {
    var f: Fixture = .{};
    var input = f.inputs();
    const previous = try evaluate(input);
    var reports_for_first = [_]Feedback{ f.feedback[0], f.feedback[0] };
    f.exposures[0].feedback = &reports_for_first;
    try std.testing.expectEqual(1, (try evaluate(input)).evidence.active_reports[0]);
    reports_for_first[1].stimulus = .high;
    try std.testing.expectError(error.ConflictingRevision, evaluate(input));
    reports_for_first[1].revision = 2;
    try std.testing.expectEqual(2, (try evaluate(input)).evidence.active_reports[0]);
    try std.testing.expectError(error.StaleProposal, resolve(input, previous, .{ .action = .accept }));
    reports_for_first[1].withdrawn = true;
    try std.testing.expectEqual(0, (try evaluate(input)).evidence.active_reports[0]);
    reports_for_first[1].withdrawn = false;
    reports_for_first[1].id.bytes = "another";
    try std.testing.expectEqual(Reason.conflicting_reports, (try evaluate(input)).reason);
    input.target.source.kind = .athlete_override;
    try std.testing.expectEqual(Reason.athlete_override, (try evaluate(input)).reason);
}

test "asynchronous windows expire overlays and preserve caps and frequency constraints" {
    var f: Fixture = .{};
    var input = f.inputs();
    input.config.scope = .next_window;
    input.config.ceiling = 3 * unit + unit / 2;
    const proposal = try evaluate(input);
    try std.testing.expectEqual(Reason.adaptation_bound, proposal.reason);
    const s = try resolve(input, proposal, .{ .action = .accept });
    try std.testing.expect(equal(try effectiveTarget(input.instance_id, input.target, s, 2), input.target));
    try std.testing.expectEqual(3 * unit + unit / 2, (try effectiveTarget(input.instance_id, input.target, s, 3)).preferred_minimum.?);
    try std.testing.expect(equal(try effectiveTarget(input.instance_id, input.target, s, 4), input.target));
    for (&f.feedback) |*r| r.workload = .high;
    try std.testing.expect(!(try evaluate(input)).rotation_change_required);
    input.config.allow_frequency_change = true;
    const redistribution = try evaluate(input);
    try std.testing.expect(redistribution.rotation_change_required);
    try std.testing.expectEqual(3, redistribution.proposed.desired_exposures.?);
    try std.testing.expectError(error.InvalidChoice, resolve(input, redistribution, .{ .action = .accept }));
    const accepted = try resolve(input, redistribution, .{ .action = .accept, .rotation_confirmed = true });
    var forged = accepted;
    forged.target.desired_exposures = 4;
    try std.testing.expectError(error.InvalidState, effectiveTarget(input.instance_id, input.target, forged, 3));
    try std.testing.expectEqual(3, (try effectiveTarget(input.instance_id, input.target, accepted, 3)).desired_exposures.?);
}

test "substantially reduced prescriptions do not establish tolerance of the full target" {
    var f: Fixture = .{};
    var input = f.inputs();
    input.target.preferred_minimum = 6 * unit;
    input.target.preferred_maximum = 6 * unit;
    for (&f.exposures) |*e| {
        e.volume.prescribed_credit = unit;
        e.volume.completed_credit = unit;
        e.performance = .exceeded;
    }
    const held = try evaluate(input);
    try std.testing.expectEqual(Reason.reduced_prescription, held.reason);
    try std.testing.expectEqual(2, held.evidence.reduced_prescription);
    try std.testing.expectEqual(Performance.exceeded, fromEvaluation(.{ .exerciseId = "a", .outcome = "advanced" }));
    try std.testing.expectEqual(Performance.declined, fromEvaluation(.{ .exerciseId = "a", .outcome = "decreased" }));
    try std.testing.expectEqual(Performance.unknown, fromEvaluation(.{ .exerciseId = "a", .outcome = "held" }));
}

test "corrections to consumed exposures cannot reopen an adjustment" {
    var f: Fixture = .{};
    var input = f.inputs();
    const p = try evaluate(input);
    input.state = try resolve(input, p, .{ .action = .accept });
    for (&f.feedback) |*r| {
        r.revision += 1;
        r.recovery_timing = .still_sore;
    }
    const consumed = try evaluate(input);
    try std.testing.expectEqual(Reason.consumed_evidence, consumed.reason);
    try std.testing.expectEqual(0, consumed.evidence.adverse_run);
    try std.testing.expectEqual(0, consumed.evidence.active_reports[0]);
}

test "bounded policy remains stable over six independent 24-opportunity histories" {
    const Pattern = enum { favorable, adverse, alternating, sparse, anomaly, interrupted };
    const ids = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ";
    for (std.enums.values(Pattern)) |pattern| {
        var state: ?State = null;
        var changes: u8 = 0;
        var f: Fixture = .{};
        for (0..24) |opportunity| {
            var input = f.inputs();
            input.config.floor = 2 * unit;
            input.config.ceiling = 6 * unit;
            input.state = state;
            input.window = @intCast(opportunity / 3);
            for (f.exposures[0..2], 0..) |*e, j| {
                const i = opportunity * 2 + j;
                e.sequence = @intCast(i + 1);
                e.window = input.window;
                e.workout_id = .{ .bytes = ids[i..][0..1] };
                const r = &f.feedback[j];
                r.id = e.workout_id;
                if (pattern == .sparse and j == 1) e.feedback = &.{};
                if (pattern == .interrupted and opportunity < 3) e.attribution = .interrupted;
                if (pattern == .anomaly) r.stimulus = .moderate;
                if (pattern == .adverse or (pattern == .alternating and opportunity % 2 == 1) or
                    (pattern == .anomaly and i == 0))
                {
                    r.recovery_timing = .still_sore;
                    e.performance = .declined;
                }
            }
            const proposal = try evaluate(input);
            try std.testing.expect(equal(proposal, try evaluate(input)));
            if (proposal.effective_delta != 0) changes += 1;
            const accepted = try resolve(input, proposal, .{ .action = .accept });
            try std.testing.expect(volume.validTarget(accepted.target));
            const preferred = accepted.target.preferred_minimum orelse return error.TestExpectedNonNull;
            try std.testing.expect(preferred >= input.config.floor and preferred <= input.config.ceiling);
            try std.testing.expect(accepted.window_spent <= input.config.window_limit);
            try std.testing.expectEqual(input.target.hard_cap, accepted.target.hard_cap);
            state = accepted;
            input.state = state;
            try std.testing.expectEqual(0, (try evaluate(input)).effective_delta);
            try std.testing.expectError(error.StaleProposal, resolve(input, proposal, .{ .action = .accept }));
        }
        const expected: u8 = switch (pattern) {
            .favorable, .interrupted => 3,
            .adverse, .alternating => 1,
            .sparse, .anomaly => 0,
        };
        try std.testing.expectEqual(expected, changes);
    }
}

test "evidence limits and invalid domain values fail before evaluation" {
    var f: Fixture = .{};
    var input = f.inputs();
    var exposures: [max_exposures + 1]Exposure = undefined;
    input.exposures = &exposures;
    try std.testing.expectError(error.TooMuchEvidence, evaluate(input));
    const ids = "abcdefghijklmnopqrstuvwxyzABCDEFG";
    for (&exposures, 0..) |*e, i| {
        e.* = f.exposures[0];
        e.sequence = @intCast(i + 1);
        e.workout_id = .{ .bytes = ids[i..][0..1] };
        e.feedback = &.{};
    }
    input.exposures = exposures[0..max_exposures];
    var feedback = [_]Feedback{f.feedback[0]} ** (max_feedback_per_exposure + 1);
    exposures[0].feedback = &feedback;
    try std.testing.expectError(error.TooMuchEvidence, evaluate(input));
    exposures[0].feedback = feedback[0..max_feedback_per_exposure];
    const at_limit = try evaluate(input);
    try std.testing.expectEqual(max_exposures, at_limit.evidence.new_exposures);
    feedback[0].observed_at.bytes = "invalid";
    try std.testing.expectError(error.InvalidEvidence, evaluate(input));
    input.config.minimum_exposures = 0;
    try std.testing.expectError(error.InvalidConfig, evaluate(input));
}

test "severity at the next exposure distinguishes persistent soreness from transient soreness" {
    var f: Fixture = .{};
    const input = f.inputs();
    for (&f.feedback) |*r| {
        r.recovery_timing = null;
        r.soreness = .high;
        r.timing = .immediate;
    }
    try std.testing.expectEqual(Decision.defer_change, (try evaluate(input)).decision);
    for (&f.feedback) |*r| r.timing = .before_next;
    const lower = try evaluate(input);
    try std.testing.expectEqual(Decision.decrease, lower.decision);
    try std.testing.expectEqual(2, lower.evidence.persistent_soreness);
    for (&f.feedback) |*r| r.recovery_timing = .before_next;
    try std.testing.expectEqual(Reason.conflicting_reports, (try evaluate(input)).reason);
}

test "a reversal requires a longer run, then clears the pending guard" {
    var f: Fixture = .{};
    var input = f.inputs();
    const increase = try evaluate(input);
    input.state = try resolve(input, increase, .{ .action = .accept });
    for (&f.exposures, 0..) |*e, i| {
        e.sequence += 2;
        e.window = input.window;
        e.performance = .declined;
        e.workout_id.bytes = "xyz"[i..][0..1];
        f.feedback[i].id = e.workout_id;
    }
    const held = try evaluate(input);
    try std.testing.expectEqual(Reason.reversal_guard, held.reason);
    input.state = try resolve(input, held, .{ .action = .accept });
    try std.testing.expect(input.state.?.reversal_pending);
    input.exposures = &f.exposures;
    const decrease = try evaluate(input);
    try std.testing.expectEqual(Decision.decrease, decrease.decision);
    try std.testing.expect(!decrease.proposed_state.reversal_pending);
    try std.testing.expectEqual(2 * unit, decrease.proposed_state.window_spent);
}

test "plateau volume review accepts only a fresh decrease" {
    var f: Fixture = .{};
    var input = f.inputs();
    var report = @import("programs/plateaus.zig").Report{
        .instance_id = input.instance_id,
        .revision = 2,
        .findings = &.{},
        .count = 1,
    };
    report.options[0] = .reduce_volume;
    try std.testing.expectError(error.InvalidChoice, report.acceptVolume(input, try evaluate(input)));
    for (&f.exposures) |*e| {
        e.feedback = &.{};
        e.performance = .missed;
    }
    const proposal = try evaluate(input);
    report.volume_muscle_id = .{ .bytes = "calves" };
    try std.testing.expectError(error.InvalidChoice, report.acceptVolume(input, proposal));
    report.volume_muscle_id = Fixture.chest;
    input.state = try report.acceptVolume(input, proposal);
    try std.testing.expectEqual(2 * unit, input.state.?.target.preferred_minimum.?);
    try std.testing.expectError(error.StaleProposal, report.acceptVolume(input, proposal));
}

test "feedback cannot cross either bound within the same second" {
    var fixture: Fixture = .{};
    var input = fixture.inputs();
    fixture.feedback[0].observed_at = try .parse("2026-10-25T12:00:00.0001Z");
    try std.testing.expectError(error.InvalidEvidence, evaluate(input));
    input.as_of = fixture.feedback[0].observed_at;
    _ = try evaluate(input);
    fixture.exposures[1].completed_at = input.as_of;
    try std.testing.expectError(error.InvalidEvidence, evaluate(input));
}
