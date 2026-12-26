//! One exercise lane. A host supplies accepted state and an optional set ceiling.
//! No technique segment is a separate working set or progression observation.
const primitives = @import("../primitives.zig");
const guard = @import("evidence.zig");
const std = @import("std");
const canonical = @import("../canonical.zig");
const training = @import("../training.zig");

const load_math = @import("../load_math.zig");
const equipment_module = @import("../equipment.zig");

pub const methodology_id = "caudex.exercise-policy";
pub const config_version: u32 = 1;
pub const state_schema_version: u32 = 1;
pub const max_sets: u8 = 32;
pub const max_segments: u8 = 8;
const max_metrics = 32;

pub const Family = enum {
    dynamic_rir,
    rep_target,
    load_increment,
    rep_increment,
    set_increment,
    fixed_double,
    dynamic_double,
    percentage,
    strength_rpe,
    top_backoff,
    amrap,
    timed,
};
pub const Mode = enum { external, bodyweight, assisted, weighted };
pub const Segment = struct {
    repetitions: u16,
    loadPercentage: u8 = 100,
    restSeconds: u16 = 0,
};
pub const Technique = struct {
    kind: enum { drop_set, myoreps, rest_pause },
    segments: []const Segment,
};

pub const Config = struct {
    family: Family,
    mode: Mode = .external,
    workingSets: u8 = 1,
    setBudget: ?u8 = null,
    target: u16 = 8,
    maximum: u16 = 12,
    initialLoad: ?canonical.Measurement = null,
    loadIncrement: ?canonical.Measurement = null,
    referenceLoad: ?canonical.Measurement = null,
    loadPercentage: u8 = 80,
    backoffPercentage: u8 = 90,
    targetRir: u8 = 2,
    targetRpeWhole: u8 = 8,
    technique: ?Technique = null,
};

pub const StateData = struct {
    exerciseId: []const u8,
    family: Family,
    mode: Mode,
    load: ?canonical.Measurement = null,
    target: u16,
    workingSets: u8,
};

pub const State = struct {
    schemaVersion: u32 = state_schema_version,
    data: StateData,
};

pub const Outcome = enum { success, partial, failure, missing_effort, suspect_actual };
pub const Evaluation = struct {
    state: State,
    outcome: Outcome,
    code: []const u8,
    summary: []const u8,
};

pub fn isTopBackoff(config: Config) bool {
    return config.family == .top_backoff;
}

pub fn setCount(config: Config, state: ?State) u8 {
    const count = if (state) |s| s.data.workingSets else config.workingSets;
    return @min(count, config.setBudget orelse max_sets);
}

fn usesReference(config: Config) bool {
    return config.family == .percentage or config.family == .amrap;
}

fn isDouble(config: Config) bool {
    return config.family == .fixed_double or config.family == .dynamic_double;
}

// Internally use thousandths of the declared unit. The bound leaves room for
// percentage products and the full u16 repetition range in the Epley formula.
const max_load: u64 = 1_000_000_000_000;
fn milli(value: training.Decimal) !u64 {
    if (value.scale > training.Decimal.max_scale or value.mantissa < 0) return error.InvalidMetric;
    var amount: u64 = @intCast(value.mantissa);
    var scale = value.scale;
    while (scale > 3) : (scale -= 1) {
        if (amount % 10 != 0) return error.InvalidMetric;
        amount /= 10;
    }
    if (amount > max_load) return error.InvalidMetric;
    while (scale < 3) : (scale += 1) amount *= 10;
    if (amount > max_load) return error.InvalidMetric;
    return amount;
}

fn mass(value: canonical.Measurement) !u64 {
    if (value.amount.len > 40 or value.unit.len > 2) return error.InvalidLoad;
    const parsed = load_math.parseMeasurement(value) catch return error.InvalidLoad;
    if (parsed.unit.dimension() != .mass) return error.InvalidLoad;
    return milli(parsed.value) catch return error.InvalidLoad;
}

fn rounded(amount: u64, numerator: u64, denominator: u64, step: u64) !u64 {
    const divisor = denominator * step;
    const result = (amount * numerator + divisor / 2) / divisor * step;
    if (result > max_load) return error.InvalidLoad;
    return result;
}

fn initial(config: Config) ?canonical.Measurement {
    return if (usesReference(config)) config.referenceLoad else config.initialLoad;
}

pub fn validateTechnique(technique: Technique, mode: Mode, timed: bool) !void {
    if (technique.segments.len == 0 or technique.segments.len > max_segments or
        timed) return error.InvalidTechnique;
    var previous: u8 = 100;
    for (technique.segments) |segment| {
        if (segment.repetitions == 0) return error.InvalidTechnique;
        switch (technique.kind) {
            .drop_set => {
                if (mode == .bodyweight or mode == .assisted or
                    segment.loadPercentage == 0 or segment.loadPercentage >= previous)
                    return error.InvalidTechnique;
                previous = segment.loadPercentage;
            },
            .myoreps, .rest_pause => if (segment.loadPercentage != 100 or
                segment.restSeconds == 0) return error.InvalidTechnique,
        }
    }
}

pub fn validateConfig(config: Config) !void {
    return validateConfigFor(config, false);
}

fn validateConfigFor(config: Config, equipped: bool) !void {
    if (config.workingSets == 0 or config.workingSets > max_sets or config.target == 0 or
        config.targetRir > 10 or config.targetRpeWhole == 0 or config.targetRpeWhole > 10 or
        config.loadPercentage == 0 or config.loadPercentage > 100 or
        config.backoffPercentage == 0 or config.backoffPercentage >= 100 or
        (isDouble(config) and config.target >= config.maximum)) return error.InvalidConfig;
    if (config.setBudget) |budget| {
        if (budget == 0 or budget > max_sets) return error.InvalidConfig;
    }
    if (config.technique) |technique| try validateTechnique(technique, config.mode, config.family == .timed);
    if (config.mode == .bodyweight) {
        if (config.initialLoad != null or config.referenceLoad != null or config.loadIncrement != null)
            return error.InvalidLoad;
        switch (config.family) {
            .rep_target, .rep_increment, .set_increment, .timed, .dynamic_rir => return,
            else => return error.InvalidConfig,
        }
    }
    if (config.family == .timed or (config.mode == .assisted and
        (usesReference(config) or isTopBackoff(config)))) return error.InvalidConfig;
    if (config.initialLoad != null and config.referenceLoad != null) return error.InvalidLoad;
    const load = initial(config) orelse return error.InvalidLoad;
    const increment = config.loadIncrement orelse return error.InvalidLoad;
    const step = try mass(increment);
    if (step == 0 or !std.mem.eql(u8, increment.unit, load.unit)) return error.InvalidLoad;
    try validateLoad(config, try mass(load), step, equipped);
}

fn validateLoad(config: Config, load: u64, step: u64, equipped: bool) !void {
    // With an inventory, the increment is a progression delta, not a grid.
    if (equipped) {
        if (load == 0 and config.mode != .assisted) return error.InvalidLoad;
        return;
    }
    const top = try rounded(load, if (usesReference(config)) config.loadPercentage else 100, 100, step);
    if (top == 0 and config.mode != .assisted) return error.InvalidLoad;
    if (isTopBackoff(config) and config.workingSets > 1 and
        try rounded(top, config.backoffPercentage, 100, step) == 0) return error.InvalidLoad;
}

pub fn validateState(config: Config, state: State) !void {
    return validateStateFor(config, state, false);
}

fn validateStateFor(config: Config, state: State, equipped: bool) !void {
    try validateConfigFor(config, equipped);
    const data = state.data;
    _ = training.Id.parse(data.exerciseId) catch return error.InvalidState;
    if (state.schemaVersion != state_schema_version or data.family != config.family or
        data.mode != config.mode or data.target == 0 or data.workingSets == 0 or
        data.workingSets > max_sets or
        (config.family != .set_increment and data.workingSets != config.workingSets))
        return error.InvalidState;
    switch (config.family) {
        .fixed_double, .dynamic_double => if (data.target < config.target or
            data.target > config.maximum) return error.InvalidState,
        .rep_increment, .timed => {},
        .dynamic_rir => if (config.mode != .bodyweight and data.target != config.target)
            return error.InvalidState,
        else => if (data.target != config.target) return error.InvalidState,
    }
    if (config.loadIncrement) |increment| {
        const load = data.load orelse return error.InvalidState;
        if (!std.mem.eql(u8, increment.unit, load.unit)) return error.InvalidState;
        validateLoad(config, mass(load) catch return error.InvalidState, try mass(increment), equipped) catch return error.InvalidState;
    } else if (data.load != null) return error.InvalidState;
}

fn current(config: Config, state: ?State, exercise_id: training.Id, equipped: bool) !StateData {
    if (state) |accepted| {
        try validateStateFor(config, accepted, equipped);
        if (!exercise_id.eql(.{ .bytes = accepted.data.exerciseId })) return error.StateMismatch;
        return accepted.data;
    }
    try validateConfigFor(config, equipped);
    _ = try training.Id.parse(exercise_id.bytes);
    return .{
        .exerciseId = exercise_id.bytes,
        .family = config.family,
        .mode = config.mode,
        .load = initial(config),
        .target = config.target,
        .workingSets = config.workingSets,
    };
}

pub fn setKind(config: Config, index: usize, count: usize) []const u8 {
    _ = count;
    if (isTopBackoff(config)) return if (index == 0) "top" else "backoff";
    return "working";
}

fn loadCode(config: Config) []const u8 {
    return if (config.mode == .assisted) "assistance" else "load";
}

fn prescribedLoad(config: Config, data: StateData, index: usize) !u64 {
    const step = try mass(config.loadIncrement orelse return error.InvalidLoad);
    const load = try mass(data.load orelse return error.InvalidLoad);
    if (usesReference(config)) return rounded(load, config.loadPercentage, 100, step);
    const top = try rounded(load, 1, 1, step);
    if (index > 0 and isTopBackoff(config)) return rounded(top, config.backoffPercentage, 100, step);
    return top;
}

fn measurement(arena: std.mem.Allocator, amount: u64, unit: []const u8) !canonical.Measurement {
    var value = training.Decimal{ .mantissa = @intCast(amount), .scale = 3 };
    while (value.scale > 0 and @mod(value.mantissa, 10) == 0) {
        value.mantissa = @divExact(value.mantissa, 10);
        value.scale -= 1;
    }
    var buf: [40]u8 = undefined;
    return .{ .amount = try arena.dupe(u8, try value.format(&buf)), .unit = try arena.dupe(u8, unit) };
}

pub const EquipmentRecommendation = struct {
    sets: []canonical.SetRecommendation,
    decisions: []const equipment_module.Decision,
};

/// The lane stores thousandths. Preserve finer percentages through the
/// equipment query, then require the realized load to round-trip in state.
fn request(amount: u64, percent: u8, unit: primitives.Unit) training.Measurement {
    return .{ .value = .{ .mantissa = @intCast(amount * percent), .scale = 5 }, .unit = unit };
}

fn realized(decision: equipment_module.Decision, mode: Mode) !u64 {
    const amount = milli(decision.solution.effective.value) catch return error.InvalidLoad;
    if (amount == 0 and mode != .assisted) return error.LoadInfeasible;
    return amount;
}

const Targets = struct {
    top: equipment_module.Decision,
    backoff: ?equipment_module.Decision,

    fn at(self: *const Targets, index: usize) equipment_module.Decision {
        return if (index > 0) self.backoff orelse self.top else self.top;
    }
};

fn resolveTargets(config: Config, count: u8, amount: u64, equipment: equipment_module.Constraint) !Targets {
    if ((config.mode == .assisted) != (equipment.inventory.semantics == .assistance))
        return error.InvalidInventory;
    const unit = (try load_math.parseMeasurement(initial(config) orelse return error.InvalidLoad)).unit;
    const top = try equipment.resolve(request(amount, if (usesReference(config)) config.loadPercentage else 100, unit));
    const actual = try realized(top, config.mode);
    var result = Targets{ .top = top, .backoff = null };
    if (isTopBackoff(config) and count > 1) {
        const backoff = try equipment.resolveMode(request(actual, config.backoffPercentage, unit), .at_most);
        _ = try realized(backoff, config.mode);
        result.backoff = backoff;
    }
    // A drop segment stores only a percentage. Rounding to a different
    // physical load would silently change that published prescription.
    if (config.technique) |technique| {
        if (technique.kind == .drop_set) {
            const parent = try realized(result.backoff orelse top, config.mode);
            for (technique.segments) |segment| {
                const target = request(parent, segment.loadPercentage, unit);
                const drop = try equipment.resolveMode(target, .at_most);
                if (drop.reason != .exact) return error.LoadInfeasible;
            }
        }
    }
    return result;
}

/// Supply the same immutable constraint to evaluation. Inventory decisions
/// correspond one-to-one to loaded parent sets, including repeated backoffs.
pub fn recommendWithEquipment(arena: std.mem.Allocator, config: Config, state: ?State, exercise_id: training.Id, equipment: equipment_module.Constraint) !EquipmentRecommendation {
    return recommendFor(arena, config, state, exercise_id, equipment);
}

/// Returned metrics live in the supplied arena. Technique segments are copied into the arena.
pub fn recommend(arena: std.mem.Allocator, config: Config, state: ?State, exercise_id: training.Id) ![]canonical.SetRecommendation {
    return (try recommendFor(arena, config, state, exercise_id, null)).sets;
}

fn recommendFor(arena: std.mem.Allocator, config: Config, state: ?State, exercise_id: training.Id, equipment: ?equipment_module.Constraint) !EquipmentRecommendation {
    const data = try current(config, state, exercise_id, equipment != null);
    const count = setCount(config, state);
    const targets = if (equipment != null and data.load != null)
        try resolveTargets(config, count, try mass(data.load orelse return error.InvalidLoad), equipment.?)
    else
        null;
    const decisions = try arena.alloc(equipment_module.Decision, if (targets != null) count else 0);
    const timed = config.family == .timed;
    const sets = try arena.alloc(canonical.SetRecommendation, count);
    for (sets, 0..) |*set, index| {
        const metrics = try arena.alloc(canonical.Metric, 3);
        var n: usize = 0;
        if (data.load) |load| {
            const amount = if (targets) |*resolved| blk: {
                decisions[index] = resolved.at(index);
                break :blk try realized(decisions[index], config.mode);
            } else try prescribedLoad(config, data, index);
            metrics[n] = .{ .code = loadCode(config), .value = try measurement(arena, amount, load.unit) };
            n += 1;
        }
        metrics[n] = .{ .code = if (timed) "duration" else "repetitions", .value = try measurement(arena, @as(u64, data.target) * 1000, if (timed) "s" else "count") };
        n += 1;
        if (config.family == .dynamic_rir or config.family == .strength_rpe) {
            const rir = config.family == .dynamic_rir;
            const code = if (rir) "rir" else "rpe";
            const target = if (rir) config.targetRir else config.targetRpeWhole;
            metrics[n] = .{ .code = code, .value = try measurement(arena, @as(u64, target) * 1000, code) };
            n += 1;
        }
        if (config.family == .amrap and index + 1 == sets.len) {
            metrics[n] = .{ .code = "amrap", .value = .{ .amount = "1", .unit = "count" } };
            n += 1;
        }
        set.* = .{ .kind = setKind(config, index, sets.len), .targetMetrics = metrics[0..n] };
        if (index + 1 == sets.len) {
            if (config.technique) |technique| set.technique = .{
                .kind = technique.kind,
                .segments = try arena.dupe(Segment, technique.segments),
            };
        }
    }
    return .{ .sets = sets, .decisions = decisions };
}

fn observed(set: training.CompletedSet, name: []const u8, unit: []const u8) !?u64 {
    var result: ?u64 = null;
    if (set.actual_metrics.len > max_metrics) return error.InvalidMetric;
    for (set.actual_metrics) |metric| {
        if (!std.mem.eql(u8, metric.code.bytes, name)) continue;
        if (result != null or !std.mem.eql(u8, metric.value.unit.code(), unit))
            return error.InvalidMetric;
        result = try milli(metric.value.value);
    }
    return result;
}

const Observation = struct {
    outcome: Outcome = .success,
    minimum: u16 = std.math.maxInt(u16),
    last: u16 = 0,
    last_load: u64 = 0,
};

fn assess(config: Config, data: StateData, sets: []const training.CompletedSet, count: u8, targets: ?Targets) !Observation {
    // Only the prescribed parent sets can contribute evidence. In particular,
    // an extra log row cannot substitute for a skipped parent.
    if (sets.len != count) return .{ .outcome = .partial };
    var result = Observation{};
    const timed = config.family == .timed;
    for (sets, 0..) |set, index| {
        if (!std.mem.eql(u8, set.kind.bytes, setKind(config, index, count)))
            return .{ .outcome = .partial };
        switch (set.status) {
            .partial, .skipped => return .{ .outcome = .partial },
            .failed => {
                result.outcome = .failure;
                continue;
            },
            .completed => {},
        }
        const quantity = try observed(set, if (timed) "duration" else "repetitions", if (timed) "s" else "count") orelse return .{ .outcome = .partial };
        if ((!timed and quantity % 1000 != 0) or quantity / 1000 > std.math.maxInt(u16))
            return error.InvalidMetric;
        result.last = @intCast(quantity / 1000);
        if (!timed and (guard.Limits{}).suspect(result.last, null, null))
            return .{ .outcome = .suspect_actual };
        result.minimum = @min(result.minimum, result.last);
        if (result.last < data.target) result.outcome = .failure;
        if (data.load) |load| {
            const actual = try observed(set, loadCode(config), load.unit) orelse
                return .{ .outcome = .partial };
            result.last_load = actual;
            const prescribed = if (targets) |*resolved| try realized(resolved.at(index), config.mode) else try prescribedLoad(config, data, index);
            if (config.mode != .assisted and (guard.Limits{}).suspect(
                result.last,
                .{ .mantissa = @intCast(actual), .scale = 3 },
                .{ .mantissa = @intCast(prescribed), .scale = 3 },
            )) return .{ .outcome = .suspect_actual };
            const too_easy = if (config.mode == .assisted) actual > prescribed else actual < prescribed;
            if (too_easy) result.outcome = .failure;
        }
        if (config.family == .dynamic_rir or config.family == .strength_rpe) {
            const rir = config.family == .dynamic_rir;
            const code = if (rir) "rir" else "rpe";
            const effort = try observed(set, code, code) orelse return .{ .outcome = .missing_effort };
            if (effort > 10_000 or (!rir and effort < 1000)) return error.InvalidMetric;
            const overshoot = if (rir)
                effort < @as(u64, config.targetRir) * 1000
            else
                effort > @as(u64, config.targetRpeWhole) * 1000;
            if (overshoot) result.outcome = .failure;
        }
    }
    return result;
}

fn advance(config: Config, data: *StateData, evidence: Observation, count: u8, load: u64, equipped: bool) !u64 {
    if (evidence.outcome != .success and evidence.outcome != .failure) return load;
    const success = evidence.outcome == .success;
    switch (config.family) {
        .rep_target => return load,
        .set_increment => {
            // A reduced external cap is temporary. It cannot ratchet accepted
            // volume up or down based on work the athlete was never assigned.
            if (count == data.workingSets) {
                data.workingSets = if (success) @min(max_sets, count + 1) else @max(1, count - 1);
            }
            return load;
        },
        .rep_increment, .timed, .dynamic_rir => {
            if (config.family != .dynamic_rir or config.mode == .bodyweight) {
                data.target = if (success) data.target +| 1 else @max(1, data.target - 1);
                return load;
            }
        },
        .fixed_double, .dynamic_double => {
            if (success and data.target < config.maximum) {
                const base = if (config.family == .dynamic_double) evidence.minimum else data.target;
                data.target = @min(config.maximum, base +| 1);
                return load;
            }
            if (!success and data.target > config.target) {
                data.target -= 1;
                return load;
            }
            data.target = config.target;
        },
        .amrap, .percentage, .strength_rpe, .top_backoff, .load_increment => {},
    }
    const step = try mass(config.loadIncrement orelse return error.InvalidLoad);
    if (config.family == .amrap and success) {
        // With finite inventory keep the reference at state precision until prescription.
        const estimate = try rounded(evidence.last_load, 30 + @as(u64, evidence.last), 30, if (equipped) 1 else step);
        return @max(estimate, load);
    }
    const increase = success != (config.mode == .assisted);
    const base = if (equipped) load else try rounded(load, 1, 1, step);
    const next = if (increase) base + step else base -| step;
    if (next > max_load) return error.InvalidLoad;
    validateLoad(config, next, step, equipped) catch return load;
    return next;
}

/// All proposal data belongs to the caller's arena. Acceptance remains external.
pub fn evaluate(arena: std.mem.Allocator, config: Config, state: ?State, exercise: training.CompletedExercise) !Evaluation {
    return evaluateFor(arena, config, state, exercise, null);
}

pub fn evaluateWithEquipment(arena: std.mem.Allocator, config: Config, state: ?State, exercise: training.CompletedExercise, equipment: equipment_module.Constraint) !Evaluation {
    return evaluateFor(arena, config, state, exercise, equipment);
}

const Hold = enum { progress_blocked, ceiling };

fn evaluateFor(arena: std.mem.Allocator, config: Config, state: ?State, exercise: training.CompletedExercise, equipment: ?equipment_module.Constraint) !Evaluation {
    var data = try current(config, state, exercise.exercise_id, equipment != null);
    const previous = data;
    const count = setCount(config, state);
    const load = if (data.load) |value| try mass(value) else 0;
    const targets = if (equipment != null and data.load != null)
        try resolveTargets(config, count, load, equipment.?)
    else
        null;
    var evidence = try assess(config, data, exercise.sets, count, targets);
    const base = if (targets != null and !usesReference(config)) try realized(targets.?.top, config.mode) else load;
    var next = try advance(config, &data, evidence, count, base, targets != null);
    // An ordinary load and a high rep count can still combine into an
    // implausible AMRAP estimate. Check the proposed reference as well.
    if (config.family == .amrap and evidence.outcome == .success and
        (guard.Limits{}).suspect(evidence.last, .{ .mantissa = @intCast(next), .scale = 3 }, .{ .mantissa = @intCast(load), .scale = 3 }))
    {
        evidence.outcome = .suspect_actual;
        next = load;
    }
    var hold: ?Hold = null;
    if (targets) |resolved| {
        const reset = isDouble(config) and evidence.outcome == .success and previous.target == config.maximum;
        const assistance_floor = config.mode == .assisted and base == 0 and evidence.outcome == .success and
            (config.family == .load_increment or config.family == .strength_rpe or config.family == .dynamic_rir);
        if (next == base and (reset or assistance_floor)) {
            hold = .progress_blocked;
        } else if (next != base) {
            const candidate = resolveTargets(config, count, next, equipment orelse return error.InvalidInventory) catch |err| switch (err) {
                error.LoadInfeasible => null,
                error.LoadCeiling => blk: {
                    hold = .ceiling;
                    break :blk null;
                },
                else => return err,
            };
            if (candidate) |proposal| {
                const before = try realized(resolved.top, config.mode);
                const after = try realized(proposal.top, config.mode);
                if (after == before or ((after > before) != (next > base))) {
                    hold = if (proposal.top.reason == .ceiling) .ceiling else .progress_blocked;
                } else if (!usesReference(config)) next = after;
            } else if (hold == null) hold = .progress_blocked;
        } else next = load;
        if (hold != null) {
            // Never bank sub-increment progress or reset a double-progression
            // target if the athlete would see the same physical prescription.
            data = previous;
            next = load;
        }
    }
    data.exerciseId = try arena.dupe(u8, data.exerciseId);
    if (data.load) |original| data.load = try measurement(arena, next, original.unit);
    return .{
        .state = .{ .data = data },
        .outcome = evidence.outcome,
        .code = if (hold) |reason| switch (reason) {
            .progress_blocked => "progression.policy.progress_blocked",
            .ceiling => "progression.policy.ceiling",
        } else switch (evidence.outcome) {
            .success => "progression.policy.success",
            .failure => "progression.policy.failure",
            .partial => "progression.policy.partial",
            .missing_effort => "progression.policy.missing_effort",
            .suspect_actual => guard.code,
        },
        .summary = if (hold) |reason| switch (reason) {
            .progress_blocked => "Available equipment cannot realize the requested change. The lane was held.",
            .ceiling => "The load ceiling prevents the requested change. The lane was held.",
        } else switch (evidence.outcome) {
            .success => "All prescribed working sets met their targets.",
            .failure => "A working set failed or missed a prescribed target.",
            .partial => "Incomplete or unmatched working sets held progression.",
            .suspect_actual => guard.summary,
            .missing_effort => "Required effort was missing, so the prescription was held.",
        },
    };
}

fn kg(amount: []const u8) canonical.Measurement {
    return .{ .amount = amount, .unit = "kg" };
}

fn testMetric(code: []const u8, amount: i64, unit: primitives.Unit) training.Metric {
    return .{ .code = .{ .bytes = code }, .value = .{
        .value = .{ .mantissa = amount, .scale = 0 },
        .unit = unit,
    } };
}

test "each exercise policy advances or holds on success and regresses or holds on failure" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const id = try training.Id.parse("lane-lift");
    for (std.enums.values(Family)) |family| {
        var config = Config{ .family = family, .workingSets = 2 };
        const timed = family == .timed;
        if (timed) {
            config.mode = .bodyweight;
        } else {
            config.loadIncrement = kg("1");
            if (usesReference(config)) config.referenceLoad = kg("100") else config.initialLoad = kg("80");
        }
        const initial_sets = try recommend(a, config, null, id);
        var sets: [2]training.CompletedSet = undefined;
        for (initial_sets, &sets) |set, *completed| {
            const metrics = try a.alloc(training.Metric, set.targetMetrics.len);
            for (metrics, set.targetMetrics) |*metric, target| {
                metric.* = .{
                    .code = try training.Id.parse(target.code),
                    .value = try load_math.parseMeasurement(target.value),
                };
                if (std.mem.eql(u8, target.code, "repetitions")) metric.value.value.mantissa = 10;
            }
            completed.* = .{ .kind = try training.Id.parse(set.kind), .actual_metrics = metrics, .status = .completed };
        }
        const exercise = training.CompletedExercise{ .exercise_id = id, .sets = &sets };
        const result = try evaluate(a, config, null, exercise);
        try std.testing.expectEqual(Outcome.success, result.outcome);
        const proposed = result.state.data;
        const next = try recommend(a, config, result.state, id);
        try std.testing.expectEqual(if (family == .set_increment) @as(usize, 3) else 2, next.len);
        switch (family) {
            .timed, .rep_increment, .fixed_double => try std.testing.expectEqual(9, proposed.target),
            .dynamic_double => try std.testing.expectEqual(11, proposed.target),
            .percentage => try std.testing.expectEqualStrings("101", proposed.load.?.amount),
            .amrap => try std.testing.expectEqualStrings("107", proposed.load.?.amount),
            .rep_target, .set_increment => try std.testing.expectEqualStrings("80", proposed.load.?.amount),
            else => try std.testing.expectEqualStrings("81", proposed.load.?.amount),
        }
        sets[0].status = .failed;
        const regression = try evaluate(a, config, null, exercise);
        try std.testing.expectEqual(Outcome.failure, regression.outcome);
        const failed = regression.state.data;
        switch (family) {
            .rep_target => try std.testing.expectEqualStrings("80", failed.load.?.amount),
            .set_increment => try std.testing.expectEqual(1, failed.workingSets),
            .timed, .rep_increment => try std.testing.expectEqual(7, failed.target),
            .percentage, .amrap => try std.testing.expectEqualStrings("99", failed.load.?.amount),
            else => try std.testing.expectEqualStrings("79", failed.load.?.amount),
        }
        _ = try recommend(a, config, regression.state, id);
        sets[0].status = .skipped;
        const held = try evaluate(a, config, null, exercise);
        try std.testing.expectEqual(Outcome.partial, held.outcome);
        try std.testing.expectEqual(8, held.state.data.target);
        try std.testing.expectEqual(2, held.state.data.workingSets);
        if (!timed) try std.testing.expectEqualStrings(initial(config).?.amount, held.state.data.load.?.amount);
    }
}

test "exercise policy requires effort, matching identity and a usable reference" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const id = try training.Id.parse("pull-up");
    var config = Config{ .family = .dynamic_rir, .mode = .assisted, .initialLoad = kg("12.5"), .loadIncrement = kg("2.5") };
    var metrics = [_]training.Metric{
        testMetric("assistance", 10, .kg), testMetric("repetitions", 8, .count),
        testMetric("rir", 1, .rir),
    };
    var sets = [_]training.CompletedSet{.{ .kind = try .parse("working"), .actual_metrics = metrics[0..2], .status = .completed }};
    const exercise = training.CompletedExercise{ .exercise_id = id, .sets = &sets };
    const held = try evaluate(a, config, null, exercise);
    try std.testing.expectEqual(Outcome.missing_effort, held.outcome);
    try std.testing.expectEqualStrings("12.5", held.state.data.load.?.amount);
    sets[0].actual_metrics = &metrics;
    const failed = try evaluate(a, config, held.state, exercise);
    try std.testing.expectEqualStrings("15", failed.state.data.load.?.amount);
    metrics[2] = testMetric("rir", 2, .rir);
    const advanced = try evaluate(a, config, held.state, exercise);
    try std.testing.expectEqualStrings("10", advanced.state.data.load.?.amount);
    try std.testing.expectError(error.StateMismatch, recommend(a, config, advanced.state, try .parse("dip")));
    config = .{ .family = .percentage, .loadIncrement = kg("5") };
    try std.testing.expectError(error.InvalidLoad, validateConfig(config));
    config.referenceLoad = kg("0");
    try std.testing.expectError(error.InvalidLoad, validateConfig(config));
    config.referenceLoad = kg("100");
    config.loadPercentage = 0;
    try std.testing.expectError(error.InvalidConfig, validateConfig(config));
    config.loadPercentage = 100;
    try validateConfig(config);
    config.loadPercentage = 101;
    try std.testing.expectError(error.InvalidConfig, validateConfig(config));
}

test "exercise policy bounds parent and optional segment counts independently" {
    const segments = [_]Segment{.{ .repetitions = 3, .restSeconds = 15 }} ** (max_segments + 1);
    var config = Config{ .family = .set_increment, .mode = .bodyweight };
    for ([_]u8{ max_sets - 1, max_sets, max_sets + 1 }) |count| {
        config.workingSets = count;
        if (count > max_sets) try std.testing.expectError(error.InvalidConfig, validateConfig(config)) else try validateConfig(config);
    }
    config.workingSets = 2;
    for ([_]u8{ max_segments - 1, max_segments, max_segments + 1 }) |count| {
        config.technique = .{ .kind = .myoreps, .segments = segments[0..count] };
        if (count > max_segments) try std.testing.expectError(error.InvalidTechnique, validateConfig(config)) else try validateConfig(config);
    }
    config.technique = .{ .kind = .rest_pause, .segments = segments[0..1] };
    config.setBudget = 1;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const id = try training.Id.parse("dip");
    const sets = try recommend(arena.allocator(), config, null, id);
    try std.testing.expectEqual(1, sets.len);
    try std.testing.expectEqual(1, sets[0].technique.?.segments.len);
    const result = try evaluate(arena.allocator(), config, null, .{ .exercise_id = id, .sets = &.{.{ .kind = try .parse("working"), .status = .completed, .actual_metrics = &.{testMetric("repetitions", 8, .count)} }} });
    try std.testing.expectEqual(2, result.state.data.workingSets);
    config.setBudget = 0;
    try std.testing.expectError(error.InvalidConfig, validateConfig(config));
    config.setBudget = max_sets + 1;
    try std.testing.expectError(error.InvalidConfig, validateConfig(config));
}

test "policy rounds top before backoff and checks load and metric limits" {
    var config = Config{
        .family = .top_backoff,
        .workingSets = 2,
        .initialLoad = kg("14"),
        .loadIncrement = kg("10"),
        .backoffPercentage = 40,
    };
    // 40% of the rounded top (10), not of the raw input (14), rounds to zero.
    try std.testing.expectError(error.InvalidLoad, validateConfig(config));
    config.initialLoad = kg("15");
    const id = try training.Id.parse("bench");
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const sets = try recommend(arena.allocator(), config, null, id);
    try std.testing.expectEqualStrings("20", sets[0].targetMetrics[0].value.amount);
    try std.testing.expectEqualStrings("10", sets[1].targetMetrics[0].value.amount);
    try std.testing.expectEqual(max_load - 1, try mass(kg("999999999.999")));
    try std.testing.expectEqual(max_load, try mass(kg("1000000000")));
    try std.testing.expectError(error.InvalidLoad, mass(kg("1000000000.001")));
    try std.testing.expectError(error.InvalidLoad, mass(kg("2.0001")));
    const metrics = [_]training.Metric{testMetric("other", 1, .count)} ** (max_metrics + 1);
    var set = training.CompletedSet{ .kind = try .parse("working"), .status = .completed, .actual_metrics = &metrics };
    try std.testing.expectError(error.InvalidMetric, observed(set, "load", "kg"));
    for ([_]usize{ max_metrics - 1, max_metrics }) |count| {
        set.actual_metrics = metrics[0..count];
        try std.testing.expect(try observed(set, "load", "kg") == null);
    }
}

test "double progression accepts the ceiling before changing load and resetting reps" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const id = try training.Id.parse("fly");
    const exercise = training.CompletedExercise{ .exercise_id = id, .sets = &.{.{
        .kind = try .parse("working"),
        .status = .completed,
        .actual_metrics = &.{ testMetric("load", 10, .kg), testMetric("repetitions", 12, .count) },
    }} };
    for ([_]Family{ .fixed_double, .dynamic_double }) |family| {
        const config = Config{ .family = family, .target = 11, .maximum = 12, .mode = .weighted, .initialLoad = kg("10"), .loadIncrement = kg("0.5") };
        const first = try evaluate(a, config, null, exercise);
        try std.testing.expectEqual(12, first.state.data.target);
        const second = try evaluate(a, config, first.state, exercise);
        try std.testing.expectEqual(11, second.state.data.target);
        try std.testing.expectEqualStrings("10.5", second.state.data.load.?.amount);
    }
}

test {
    _ = @import("policy_equipment_test.zig");
}

test "an outlying AMRAP remains recorded and cannot increase the reference" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const config = Config{ .family = .amrap, .referenceLoad = kg("100"), .loadIncrement = kg("1") };
    var metrics = [_]training.Metric{
        testMetric("load", 80, .kg), testMetric("repetitions", 65535, .count),
    };
    const exercise = training.CompletedExercise{
        .exercise_id = try .parse("bench"),
        .sets = &.{.{ .kind = try .parse(setKind(config, 0, 1)), .status = .completed, .actual_metrics = &metrics }},
    };
    const result = try evaluate(arena.allocator(), config, null, exercise);
    try std.testing.expectEqualStrings(guard.code, result.code);
    try std.testing.expectEqualStrings("100", result.state.data.load.?.amount);
    try std.testing.expectEqual(65535, exercise.sets[0].actual_metrics[1].value.value.mantissa);
    metrics[1] = testMetric("repetitions", 46, .count);
    const estimated = try evaluate(arena.allocator(), config, null, exercise);
    try std.testing.expectEqualStrings(guard.code, estimated.code);
    try std.testing.expectEqualStrings("100", estimated.state.data.load.?.amount);
}
