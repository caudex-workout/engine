//! Execution is a borrowed view of a resolved prescription plus owned additions.
//! Positions identify occurrences, including repeated exercise IDs.
const std = @import("std");
const bounds = @import("bounds.zig");
const c = @import("canonical.zig");
const p = @import("primitives.zig");
const volume = @import("volume.zig");
const training = @import("training.zig");
const duration = @import("duration.zig");
const equipment = @import("equipment.zig");
const load_math = @import("load_math.zig");
const Id = p.Id;
pub const max_exercises = @import("programming.zig").max_exercises;
pub const max_steps = 256;
const capacity = max_exercises + 2;

pub const Group = struct {
    id: Id,
    first: u16,
    count: u16,
    kind: enum { superset, antagonist_pair, circuit, giant_set },
};
pub const Exercise = struct {
    movement: ?Id = null,
    demand: enum { none, moderate, heavy } = .none,
    bodyweight: bool = false,
    station: ?Id = null,
    availability: enum { available, straight_only, unavailable } = .available,
    locked: bool = false,
    exclude_grouping: bool = false,
    overlap_mask: u64 = 0,
    active_seconds: u32 = 30,
    setup_seconds: u32 = 0,
    transition_seconds: u32 = 0,
};
pub const Accessory = struct { exercise_id: Id, seconds: u32 };
pub const Rest = struct { recovery_seconds: u32, round_seconds: u32 = 0 };
pub const Context = struct {
    exercise: c.ExerciseRecommendation,
    set: c.SetRecommendation,
    exercise_index: u16,
    set_index: u16,
    group: ?Group,
    round: u16,
    ends_round: bool,
};
pub const RestPolicy = union(enum) {
    strength,
    time_saving,
    custom: *const fn (Context) Rest,

    fn evaluate(self: RestPolicy, context: Context) Rest {
        if (self == .custom) return self.custom(context);
        if (isWarmup(context.set)) return .{ .recovery_seconds = 30 };
        const strength = self == .strength;
        return .{ .recovery_seconds = if (strength) 180 else 60, .round_seconds = if (context.group == null) 0 else if (strength) 60 else 15 };
    }
};
pub const Options = struct {
    bounds: ?bounds.Policy = null,
    exercises: []const Exercise,
    groups: []const Group = &.{},
    warmed_movements: []const Id = &.{},
    rest: RestPolicy = .strength,
    mobility: ?Accessory = null,
    cooldown: ?Accessory = null,
    max_transition_seconds: ?u32 = null,
    budget_seconds: ?u64 = null,
};
pub const Step = struct {
    exercise_index: u16,
    set_index: u16,
    group: ?Group = null,
    round: u16 = 0,
    ends_round: bool = false,
    prescribed: Rest = .{ .recovery_seconds = 0 },
    overhead_seconds: u64 = 0,
    wait_seconds: u64 = 0,
    /// Generated warmup selection, including displayed weight and plates.
    ramp_load: ?*const equipment.Decision = null,
    start_seconds: u64 = 0,
    active_seconds: u32,
};
pub const Rejection = struct {
    group: Group,
    exercise_index: u16,
    reason: Reason,
    pub const Reason = enum { locked, excluded, station, overlap, transition };
};
pub const Conflict = union(enum) {
    programming_bounds,
    unavailable_station: u16,
    time_budget: struct { required_seconds: u64, available_seconds: u64 },
    volume_cap: volume.CapConflict,
};
pub const Plan = struct {
    bounds: ?bounds.Report = null,
    source: c.SessionRecommendation,
    recommendation: c.SessionRecommendation,
    steps: []const Step,
    rejected: []const Rejection,
    total_seconds: u64,
    budget_seconds: ?u64 = null,
    conflict: ?Conflict = null,
    impact: ?[]const volume.Impact = null,
    omitted_accessories: bool = false,
    omitted_ramps: bool = false,

    pub fn project(self: Plan, allocator: std.mem.Allocator, catalog: training.ExerciseCatalog, policy: volume.CreditPolicy) !volume.OwnedImpact {
        var work: [max_steps]volume.ProposedWork = undefined;
        if (self.steps.len > max_steps or self.recommendation.exercises.len > capacity) return error.InvalidPlan;
        if (catalog.exercises.len > 4096 or policy.qualifying_set_kinds.len > max_steps) return error.InvalidExecution;
        for (catalog.exercises) |entry| {
            if (entry.muscle_contributions.len > volume.max_muscles) return error.InvalidContribution;
        }
        var next = [_]usize{0} ** capacity;
        for (self.steps, 0..) |step, i| {
            if (step.exercise_index >= self.recommendation.exercises.len) return error.InvalidPlan;
            const exercise = self.recommendation.exercises[step.exercise_index];
            if (step.set_index >= exercise.sets.len or step.set_index != next[step.exercise_index]) return error.InvalidPlan;
            next[step.exercise_index] += 1;
            work[i] = .{ .exercise_id = try Id.parse(exercise.exerciseId), .kind = try Id.parse(exercise.sets[step.set_index].kind), .set_count = 1 };
        }
        for (self.recommendation.exercises, 0..) |exercise, i| {
            if (next[i] != exercise.sets.len) return error.InvalidPlan;
        }
        return volume.estimate(allocator, catalog, work[0..self.steps.len], policy);
    }
};
pub const Owned = struct {
    arena: std.heap.ArenaAllocator,
    plan: Plan,
    pub fn deinit(self: *Owned) void {
        self.arena.deinit();
        self.* = undefined;
    }
};

fn isWarmup(set: c.SetRecommendation) bool {
    return std.mem.eql(u8, set.kind, "warmup");
}

fn validate(source: c.SessionRecommendation, options: Options) !void {
    const n = source.exercises.len;
    if (n == 0 or n > max_exercises or options.exercises.len != n or options.groups.len > n / 2 or options.warmed_movements.len > max_exercises) return error.InvalidExecution;
    for (options.warmed_movements) |id| _ = try Id.parse(id.bytes);
    for ([_]?Accessory{ options.mobility, options.cooldown }) |item| if (item) |extra| {
        _ = try Id.parse(extra.exercise_id.bytes);
        if (extra.seconds == 0) return error.InvalidExecution;
    };
    var count: usize = 0;
    for (source.exercises, options.exercises) |exercise, config| {
        _ = try Id.parse(exercise.exerciseId);
        if (config.station) |id| _ = try Id.parse(id.bytes);
        if (config.movement) |id| _ = try Id.parse(id.bytes);
        if (config.active_seconds == 0 or exercise.sets.len == 0 or exercise.sets.len > max_steps - count) return error.InvalidExecution;
        count += exercise.sets.len;
        for (exercise.sets) |set| {
            _ = try Id.parse(set.kind);
            if (set.targetMetrics.len > 32) return error.InvalidExecution;
            for (set.targetMetrics) |metric| {
                _ = try Id.parse(metric.code);
                if (metric.value.amount.len > 64 or metric.value.unit.len > 16) return error.InvalidExecution;
            }
        }
    }
    var end: usize = 0;
    for (options.groups, 0..) |group, i| {
        _ = try Id.parse(group.id.bytes);
        if (group.first < end or group.first >= n or group.count > n - group.first) return error.InvalidGroup;
        switch (group.kind) {
            .superset, .antagonist_pair => if (group.count != 2) return error.InvalidGroup,
            .giant_set => if (group.count < 4) return error.InvalidGroup,
            .circuit => if (group.count < 2) return error.InvalidGroup,
        }
        for (options.groups[0..i]) |prior| if (prior.id.eql(group.id)) return error.InvalidGroup;
        end = group.first + group.count;
    }
}

fn incompatible(member: Exercise, prior: []const Exercise, limit: ?u32) ?Rejection.Reason {
    if (member.locked) return .locked;
    if (member.exclude_grouping) return .excluded;
    if (member.availability != .available) return .station;
    if (member.transition_seconds > (limit orelse std.math.maxInt(u32))) return .transition;
    for (prior) |other| {
        if (member.station != null and other.station != null and member.station.?.eql(other.station.?)) return .station;
        if (member.overlap_mask & other.overlap_mask != 0) return .overlap;
    }
    return null;
}

fn rejection(group: Group, options: Options) ?Rejection {
    for (group.first..group.first + group.count) |i| {
        const reason = incompatible(options.exercises[i], options.exercises[group.first..i], options.max_transition_seconds) orelse continue;
        return .{ .group = group, .exercise_index = @intCast(i), .reason = reason };
    }
    return null;
}

fn rampCount(source: c.SessionRecommendation, options: Options, i: usize, prior_members: []const c.ExerciseRecommendation) usize {
    const config = options.exercises[i];
    if (config.demand == .none or config.locked or isWarmup(source.exercises[i].sets[0])) return 0;
    if (config.movement) |movement| {
        for (options.warmed_movements) |id| if (movement.eql(id)) return 0;
        for (prior_members, 0..) |member, j| if (options.exercises[j].movement) |id| {
            if (isWarmup(member.sets[0]) and movement.eql(id)) return 0;
        };
    }
    return if (config.demand == .heavy and !config.bodyweight) 2 else 1;
}

fn seconds(a: std.mem.Allocator, value: u64) !c.Measurement {
    return .{ .amount = try std.fmt.allocPrint(a, "{d}", .{value}), .unit = "s" };
}

const Ramps = [2]?*const equipment.Decision;

fn expand(a: std.mem.Allocator, exercise: c.ExerciseRecommendation, config: Exercise, requested: usize, ramps: *Ramps, grid: ?equipment.Constraint) !c.ExerciseRecommendation {
    if (requested == 0) return exercise;
    const assisted = grid != null and grid.?.inventory.semantics == .assistance;
    const code = if (assisted) "assistance" else "load";
    var load: ?p.Measurement = null;
    if (!config.bodyweight) for (exercise.sets[0].targetMetrics) |metric| {
        if (!std.mem.eql(u8, metric.code, code)) continue;
        const weight = try load_math.parseMeasurement(metric.value);
        if (weight.unit.dimension() != .mass) return error.InvalidLoad;
        if (weight.value.mantissa > 0) load = weight;
        break;
    };
    if (grid != null and load == null) return exercise;
    const count = if (load == null) 1 else requested;
    const sets = try a.alloc(c.SetRecommendation, count + exercise.sets.len);
    var generated: usize = 0;
    for (0..count) |j| {
        const metrics = try a.alloc(c.Metric, if (load == null) 1 else 2);
        metrics[0] = .{ .code = "repetitions", .value = .{ .amount = if (j == 0) "5" else "3", .unit = "count" } };
        if (load) |weight| {
            // Extra assistance makes a primer easier. External resistance
            // moves in the opposite direction.
            const fraction: i64 = if (j == 0) 5 else 8;
            const scaled = try weight.value.multiply(.{ .mantissa = if (assisted) 20 - fraction else fraction, .scale = 1 });
            if (grid) |constraint| {
                const decision = constraint.resolveMode(.{ .value = scaled, .unit = weight.unit }, if (assisted) .at_least else .at_most) catch |err| switch (err) {
                    error.LoadInfeasible, error.LoadCeiling => continue,
                    else => return err,
                };
                if (generated > 0 and try load_math.inventory.compare(ramps[generated - 1].?.solution.effective, decision.solution.effective) == .eq) continue;
                const stored = try a.create(equipment.Decision);
                stored.* = decision;
                ramps[generated] = stored;
                metrics[1] = .{ .code = code, .value = try decision.measurement(a) };
            } else {
                var buf: [64]u8 = undefined;
                metrics[1] = .{ .code = code, .value = .{ .amount = try a.dupe(u8, try scaled.format(&buf)), .unit = weight.unit.code() } };
            }
        }
        sets[generated] = .{ .kind = "warmup", .targetMetrics = metrics };
        generated += 1;
    }
    @memcpy(sets[generated..][0..exercise.sets.len], exercise.sets);
    var result = exercise;
    result.sets = sets[0 .. generated + exercise.sets.len];
    return result;
}

fn accessory(a: std.mem.Allocator, extra: Accessory, kind: []const u8) !c.ExerciseRecommendation {
    const sets = try a.alloc(c.SetRecommendation, 1);
    const metrics = try a.alloc(c.Metric, 1);
    metrics[0] = .{ .code = "duration", .value = try seconds(a, extra.seconds) };
    sets[0] = .{ .kind = kind, .targetMetrics = metrics };
    return .{ .exerciseId = extra.exercise_id.bytes, .sets = sets };
}

const Order = struct {
    steps: [max_steps]Step = undefined,
    len: usize = 0,

    fn add(self: *Order, i: usize, j: usize, active: u32, group: ?Group, round: u16) !void {
        if (self.len == max_steps) return error.StepLimit;
        self.steps[self.len] = .{ .exercise_index = @intCast(i), .set_index = @intCast(j), .active_seconds = active, .group = group, .round = round };
        self.len += 1;
    }

    fn block(self: *Order, members: []const c.ExerciseRecommendation, options: Options, offset: usize, first: usize, group: ?Group) !void {
        const end = first + if (group) |g| g.count else @as(usize, 1);
        var cursor = [_]usize{0} ** max_exercises;
        for (first..end) |i| {
            const sets = members[offset + i].sets;
            while (cursor[i] < sets.len and isWarmup(sets[cursor[i]])) : (cursor[i] += 1)
                try self.add(offset + i, cursor[i], options.exercises[i].active_seconds, null, 0);
        }
        var round: u16 = 1;
        while (true) : (round += 1) {
            const start = self.len;
            for (first..end) |i| {
                if (cursor[i] == members[offset + i].sets.len) continue;
                try self.add(offset + i, cursor[i], options.exercises[i].active_seconds, group, round);
                cursor[i] += 1;
            }
            if (self.len == start) break;
            self.steps[self.len - 1].ends_round = true;
        }
    }
};

/// Round fractional seconds up, so a minimum rest is never shortened.
fn durationSeconds(value: c.Measurement) !u32 {
    if (value.amount.len > 64 or value.unit.len > 16) return error.InvalidDuration;
    const factor: u64 = switch (try p.Unit.parse(value.unit)) {
        .s => 1,
        .min => 60,
        else => return error.InvalidDuration,
    };
    const amount = try p.Decimal.parse(value.amount);
    if (amount.mantissa < 0) return error.InvalidDuration;
    const denominator = std.math.pow(u128, 10, amount.scale);
    const numerator = @as(u128, @intCast(amount.mantissa)) * factor;
    return std.math.cast(u32, (numerator + denominator - 1) / denominator) orelse error.InvalidDuration;
}

fn schedule(steps: []Step, members: []const c.ExerciseRecommendation, options: Options, offset: usize) !u64 {
    var timeline = duration.Timeline{};
    var ready = [_]u64{0} ** capacity;
    for (steps, 0..) |*step, k| {
        const i = step.exercise_index;
        const j = step.set_index;
        const exercise = members[i];
        if (i >= offset and i < offset + options.exercises.len) {
            const config = options.exercises[i - offset];
            if (j == 0) step.overhead_seconds = config.setup_seconds;
            if (k != 0 and steps[k - 1].exercise_index != i) step.overhead_seconds += config.transition_seconds;
            const set = exercise.sets[j];
            for (set.targetMetrics) |metric| {
                if (std.mem.eql(u8, metric.code, "duration")) {
                    step.active_seconds = try durationSeconds(metric.value);
                    if (step.active_seconds == 0) return error.InvalidDuration;
                }
            }
            step.prescribed = options.rest.evaluate(.{
                .exercise = exercise,
                .set = set,
                .exercise_index = @intCast(i - offset),
                .set_index = j,
                .group = step.group,
                .round = step.round,
                .ends_round = step.ends_round,
            });
            if (set.restDuration) |rest| {
                if (config.locked or options.rest != .custom)
                    step.prescribed.recovery_seconds = try durationSeconds(rest);
            }
            if (j + 1 == exercise.sets.len) step.prescribed.recovery_seconds = 0;
            if (!step.ends_round or k + 1 == steps.len or step.group == null or steps[k + 1].group == null or
                !step.group.?.id.eql(steps[k + 1].group.?.id)) step.prescribed.round_seconds = 0;
        }
        step.wait_seconds = try timeline.advance(step.overhead_seconds, ready[i], step.active_seconds);
        step.start_seconds = timeline.elapsed - step.active_seconds;
        // At most 256 steps of at most five u32 components fit in u64.
        ready[i] = timeline.elapsed + step.prescribed.recovery_seconds;
        timeline.round_ready = timeline.elapsed + step.prescribed.round_seconds;
    }
    return timeline.elapsed;
}

fn attempt(a: std.mem.Allocator, source: c.SessionRecommendation, options: Options, extras: bool, ramps: bool) !Plan {
    const mobility = if (extras) options.mobility else null;
    const cooldown = if (extras) options.cooldown else null;
    const offset: usize = @intFromBool(mobility != null);
    const n = source.exercises.len;
    const members = try a.alloc(c.ExerciseRecommendation, offset + n + @as(usize, @intFromBool(cooldown != null)));
    var order = Order{};
    if (mobility) |extra| {
        members[0] = try accessory(a, extra, "mobility");
        try order.add(0, 0, extra.seconds, null, 0);
    }
    const grids = try equipment.read(a, source);
    var selections = [_]Ramps{.{ null, null }} ** max_exercises;
    var conflict: ?Conflict = null;
    var omitted_ramps = false;
    for (source.exercises, options.exercises, 0..) |exercise, config, i| {
        if (config.availability == .unavailable and conflict == null) conflict = .{ .unavailable_station = @intCast(i) };
        const requested = rampCount(source, options, i, members[offset..][0..i]);
        const grid = if (grids.len == 0) null else grids[i];
        members[offset + i] = try expand(a, exercise, config, if (ramps) requested else 0, &selections[i], grid);
        if (requested > 0 and (!ramps or (grid != null and members[offset + i].sets.len < exercise.sets.len + requested)))
            omitted_ramps = true;
    }
    const rejected = try a.alloc(Rejection, options.groups.len);
    var rejected_count: usize = 0;
    var i: usize = 0;
    while (i < n) {
        var accepted: ?Group = null;
        for (options.groups) |group| {
            if (group.first != i) continue;
            if (rejection(group, options)) |reason| {
                rejected[rejected_count] = reason;
                rejected_count += 1;
            } else accepted = group;
            break;
        }
        try order.block(members, options, offset, i, accepted);
        i += if (accepted) |g| g.count else @as(usize, 1);
    }
    if (cooldown) |extra| {
        members[offset + n] = try accessory(a, extra, "cooldown");
        try order.add(offset + n, 0, extra.seconds, null, 0);
    }
    const steps = try a.dupe(Step, order.steps[0..order.len]);
    for (steps) |*step| {
        if (step.exercise_index >= offset and step.exercise_index < offset + n and step.set_index < 2)
            step.ramp_load = selections[step.exercise_index - offset][step.set_index];
    }
    const total = try schedule(steps, members, options, offset);
    var expanded = source;
    expanded.exercises = members;
    expanded.estimatedDuration = try seconds(a, total);
    if (options.budget_seconds) |budget| {
        if (total > budget and conflict == null) conflict = .{ .time_budget = .{ .required_seconds = total, .available_seconds = budget } };
    }
    return .{
        .source = source,
        .recommendation = expanded,
        .steps = steps,
        .rejected = rejected[0..rejected_count],
        .total_seconds = total,
        .budget_seconds = options.budget_seconds,
        .conflict = conflict,
        .omitted_ramps = omitted_ramps,
        .omitted_accessories = !extras and (options.mobility != null or options.cooldown != null),
    };
}

/// Preserve every source set. Retry bounded optional additions in priority order.
pub fn build(allocator: std.mem.Allocator, source: c.SessionRecommendation, options: Options) !Owned {
    try validate(source, options);
    var extras = options.mobility != null or options.cooldown != null;
    var ramps = false;
    for (0..source.exercises.len) |i| {
        if (rampCount(source, options, i, source.exercises[0..i]) != 0) ramps = true;
    }
    while (true) {
        var arena = std.heap.ArenaAllocator.init(allocator);
        errdefer arena.deinit();
        const candidate = attempt(arena.allocator(), source, options, extras, ramps) catch |err| switch (err) {
            error.StepLimit => null,
            else => return err,
        };
        if (candidate) |value| {
            if (value.conflict == null or value.conflict.? != .time_budget or (!extras and !ramps)) {
                var plan = value;
                if (options.bounds) |policy| {
                    plan.bounds = try bounds.realized(arena.allocator(), policy, plan.recommendation.exercises);
                    if (!plan.bounds.?.valid and plan.conflict == null) plan.conflict = .programming_bounds;
                }
                return .{ .arena = arena, .plan = plan };
            }
        }
        arena.deinit();
        if (extras) extras = false else if (ramps) ramps = false else unreachable;
    }
}

test {
    _ = @import("execution_test.zig");
}
