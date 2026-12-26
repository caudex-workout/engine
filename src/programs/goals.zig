//! Translate athlete intent into the existing slot, progression and constraint policies.
const std = @import("std");
const profile = @import("../athlete_profile.zig");
const model = @import("../planning/problem.zig");
const solver = @import("../planning/solver.zig");
const policy = @import("../progression/policy.zig");

pub const Prescription = struct {
    sets: u8,
    reps: u16,
    rir: u8,
    progression: policy.Family,
};
pub const Decision = struct {
    slot_id: model.Id,
    purpose: enum { program, priority, maintenance, practice },
    prescription_source: enum { program, accepted_state, goal_policy },
    required: bool,
    minimum_sets: u16,
    maximum_sets: u16,
};
pub const Intent = struct {
    decisions: []const Decision,
    secondary_blend: bool,
    effective_target_minutes: ?u16 = null,
    goals: profile.GoalSet,
    sources: ?profile.GoalSources,
    defaults: ?Prescription,
    configured_slots: []const model.Id,
    preserved_slots: []const model.Id,
    optional_work_trimmed: bool = false,
    time_outcome: enum { unspecified, met, exceeded, unknown } = .unspecified,
};
pub const Conflict = struct {
    code: enum { incompatible_exercises, incompatible_sets, unknown_slot, mandatory_capacity, prescription_bounds },
    slot_id: ?model.Id = null,
};
pub const Resolution = union(enum) {
    conflict: Conflict,
    resolved: struct {
        intent: Intent,
        slots: []const model.Slot,
        constraints: model.SessionConstraints,
    },
};

fn prescription(family: profile.GoalFamily) ?Prescription {
    return switch (family) {
        .hypertrophy => .{ .sets = 4, .reps = 10, .rir = 2, .progression = .dynamic_rir },
        .strength => .{ .sets = 3, .reps = 5, .rir = 2, .progression = .load_increment },
        .powerlifting_practice => .{ .sets = 5, .reps = 3, .rir = 3, .progression = .dynamic_rir },
        .general_fitness => .{ .sets = 2, .reps = 8, .rir = 3, .progression = .rep_target },
        .muscular_endurance => .{ .sets = 3, .reps = 18, .rir = 3, .progression = .rep_increment },
        .maintenance => .{ .sets = 1, .reps = 8, .rir = 4, .progression = .rep_target },
        .limited_equipment, .custom => null,
    };
}

fn before(_: void, a: profile.Goal, b: profile.Goal) bool {
    const aw = a.weight orelse 1;
    const bw = b.weight orelse 1;
    if (aw != bw) return aw > bw;
    if (a.family == .custom and b.family == .custom)
        return std.mem.lessThan(u8, a.family.custom, b.family.custom);
    return std.mem.lessThan(u8, @tagName(a.family), @tagName(b.family));
}

fn defaultsFor(goals: profile.GoalSet) ?Prescription {
    // Supporting outcomes share at most half the volume and repetition vote.
    // The primary always chooses effort and progression. With no primary,
    // the highest ranked positive secondary takes that role.
    var base = if (goals.primary) |p| prescription(p.family) else null;
    var main: u32 = if (goals.primary) |p| p.weight orelse 2 else 2;
    var votes: u32 = 0;
    var reps: u32 = 0;
    var sets: u32 = 0;
    for (goals.secondary) |goal| {
        const other = prescription(goal.family) orelse continue;
        const weight: u32 = goal.weight orelse 1;
        if (weight == 0) continue;
        if (base == null) {
            base = other;
            main = weight;
            continue;
        }
        votes += weight;
        reps += weight * other.reps;
        sets += weight * other.sets;
    }
    if (votes == 0) return base;
    main = @max(main, votes);
    const total = main + votes;
    var result = base orelse return null;
    result.reps = @intCast((main * result.reps + reps + total / 2) / total);
    result.sets = @intCast((main * result.sets + sets + total / 2) / total);
    return result;
}

const Ranked = struct {
    requirement: profile.GoalRequirement,
    source: profile.Source,

    fn less(_: void, left: Ranked, right: Ranked) bool {
        const a = left.requirement;
        const b = right.requirement;
        if (a.weight != b.weight) return a.weight > b.weight;
        if (!std.mem.eql(u8, a.slot_id, b.slot_id)) return std.mem.lessThan(u8, a.slot_id, b.slot_id);
        if (a.kind != b.kind) return @intFromEnum(a.kind) < @intFromEnum(b.kind);
        if (a.minimum_sets != b.minimum_sets) return a.minimum_sets < b.minimum_sets;
        if (a.maximum_sets != b.maximum_sets) {
            if (a.maximum_sets == null) return false;
            return b.maximum_sets == null or a.maximum_sets.? < b.maximum_sets.?;
        }
        const x = a.exercise_id orelse "";
        const y = b.exercise_id orelse "";
        if (!std.mem.eql(u8, x, y)) return std.mem.lessThan(u8, x, y);
        return @intFromEnum(left.source) < @intFromEnum(right.source);
    }
};

fn normalize(arena: std.mem.Allocator, input: profile.GoalSet, sources: ?profile.GoalSources) !Intent {
    if (!profile.validGoals(input)) return error.InvalidGoals;
    if (input.primary) |g| if (prescription(g.family) == null) return error.UnsupportedGoal;
    for (input.secondary) |g| if (prescription(g.family) == null) return error.UnsupportedGoal;
    var provenance = sources;
    const secondary = try arena.dupe(profile.Goal, input.secondary);
    std.mem.sort(profile.Goal, secondary, {}, before);
    const ranked = try arena.alloc(Ranked, input.requirements.len);
    if (sources) |s| if (s.requirements.len != ranked.len) return error.InvalidGoalSources;
    for (ranked, input.requirements, 0..) |*item, r, i| item.* = .{
        .requirement = r,
        .source = if (sources) |s| s.requirements[i] else .explicit_request,
    };
    std.mem.sort(Ranked, ranked, {}, Ranked.less);
    const requirements = try arena.alloc(profile.GoalRequirement, ranked.len);
    const layers = try arena.alloc(profile.Source, ranked.len);
    for (ranked, requirements, layers) |item, *r, *layer| {
        r.* = item.requirement;
        layer.* = item.source;
    }
    if (provenance) |*s| s.requirements = layers;
    var goals = input;
    goals.secondary = secondary;
    goals.requirements = requirements;
    var supporting: usize = 0;
    for (secondary) |g| {
        if (g.weight != 0) supporting += 1;
    }
    return .{
        .decisions = &.{},
        .secondary_blend = supporting > @as(usize, @intFromBool(goals.primary == null)),
        .goals = goals,
        .sources = provenance,
        .defaults = defaultsFor(goals),
        .configured_slots = &.{},
        .preserved_slots = &.{},
    };
}

const Bounds = struct {
    minimum: u16 = 1,
    maximum: u16 = 64,
    maintenance: bool = false,
    practice: bool = false,
    priority: ?u8 = null,
    exercise: ?model.Id = null,
};

fn find(slots: []const model.Slot, id: model.Id) ?usize {
    for (slots, 0..) |slot, i| if (slot.id.eql(id)) return i;
    return null;
}

fn conflict(code: @FieldType(Conflict, "code"), id: model.Id) Resolution {
    return .{ .conflict = .{ .code = code, .slot_id = id } };
}

fn configure(slot: *model.Slot, bounds: Bounds, defaults: ?Prescription) bool {
    const p = defaults orelse return false;
    if (slot.progression.method != .policy) return false;
    const lane = &slot.progression.method.policy;
    const c = &lane.config;
    if (lane.state != null or c.technique != null or c.referenceLoad != null or c.family == .timed)
        return false;
    const count: u16 = if (bounds.maintenance) bounds.minimum else @as(u16, p.sets) + @as(u16, @intFromBool(bounds.priority != null));
    c.workingSets = @intCast(@min(policy.max_sets, std.math.clamp(count, bounds.minimum, bounds.maximum)));
    c.target = p.reps;
    c.targetRir = p.rir;
    c.family = if (c.mode == .bodyweight and p.progression == .load_increment)
        .rep_increment
    else
        p.progression;
    return true;
}

/// All returned slices borrow the request or the caller's arena.
pub fn resolve(
    arena: std.mem.Allocator,
    input: profile.GoalSet,
    sources: ?profile.GoalSources,
    original: []const model.Slot,
    constraints: model.SessionConstraints,
    managed: []const model.Id,
) !Resolution {
    if (original.len > solver.max_slots or managed.len > original.len or
        constraints.slot_exercises.len > solver.max_slots) return error.InvalidGoalSlots;
    const intent = try normalize(arena, input, sources);
    const slots = try arena.dupe(model.Slot, original);
    var limits = [_]Bounds{.{}} ** solver.max_slots;
    var facts = constraints;

    if (input.target_minutes) |minutes| facts.short_session_minutes = constraints.short_session_minutes orelse minutes;
    if (input.equipment_mode) |mode| switch (mode) {
        .bodyweight_only => facts.bodyweight_only = true,
        .limited_equipment => facts.limited_equipment = true,
        .unrestricted => {},
    };
    for (constraints.slot_exercises) |pin| {
        const i = find(slots, pin.slot_id) orelse return error.InvalidGoalSlots;
        if (limits[i].exercise != null) return error.InvalidGoalSlots;
        limits[i].exercise = pin.exercise_id;
    }
    var has_priority = false;
    for (intent.goals.requirements, 0..) |r, rank| {
        const id = try model.Id.parse(r.slot_id);
        const i = find(slots, id) orelse return conflict(.unknown_slot, id);
        const b = &limits[i];
        if (r.kind == .priority) {
            has_priority = true;
            if (b.priority == null) b.priority = @intCast(rank);
        } else slots[i].presence = .required;
        if (r.kind == .practice) b.practice = true;
        if (r.kind == .maintenance) b.maintenance = true;
        b.minimum = @max(b.minimum, r.minimum_sets);
        b.maximum = @min(b.maximum, r.maximum_sets orelse 64);
        if (b.minimum > b.maximum) return conflict(.incompatible_sets, id);
        if (r.exercise_id) |bytes| {
            const exercise = try model.Id.parse(bytes);
            if (b.exercise) |prior| if (!prior.eql(exercise)) return conflict(.incompatible_exercises, id);
            if (slots[i].selection == .fixed and !slots[i].selection.fixed.eql(exercise))
                return conflict(.incompatible_exercises, id);
            b.exercise = exercise;
        }
    }
    return applyPolicy(arena, intent, slots, facts, managed, limits[0..slots.len], has_priority);
}

fn applyPolicy(
    arena: std.mem.Allocator,
    source: Intent,
    slots: []model.Slot,
    constraints: model.SessionConstraints,
    managed: []const model.Id,
    limits: []const Bounds,
    has_priority: bool,
) !Resolution {
    var intent = source;
    var facts = constraints;
    var delegated = [_]bool{false} ** solver.max_slots;
    for (managed) |id| {
        const i = find(slots, id) orelse return error.InvalidGoalSlots;
        if (delegated[i]) return error.InvalidGoalSlots;
        delegated[i] = true;
    }
    const decisions = try arena.alloc(Decision, slots.len);
    const pins = try arena.alloc(model.SlotExercise, slots.len);
    const configured = try arena.alloc(model.Id, slots.len);
    const preserved = try arena.alloc(model.Id, slots.len);
    var n: usize = 0;
    var changed: usize = 0;
    var kept: usize = 0;
    var required: usize = 0;
    for (slots, 0..) |*slot, i| {
        const b = limits[i];
        if (slot.presence == .required) required += 1;
        if (b.exercise) |exercise| {
            pins[n] = .{ .slot_id = slot.id, .exercise_id = exercise };
            n += 1;
        }
        if (slot.ordering.priority_tier == 0 and has_priority)
            slot.ordering.priority_tier = b.priority orelse 128;
        if (delegated[i]) try slot.progression.method.validate(solver.max_catalog_exercises);
        const use_defaults = delegated[i] and configure(slot, b, intent.defaults);
        const accepted = switch (slot.progression.method) {
            inline else => |method| method.state != null,
        };
        decisions[i] = .{
            .slot_id = slot.id,
            .purpose = if (b.practice) .practice else if (b.maintenance) .maintenance else if (b.priority != null) .priority else .program,
            .prescription_source = if (use_defaults) .goal_policy else if (accepted) .accepted_state else .program,
            .required = slot.presence == .required,
            .minimum_sets = b.minimum,
            .maximum_sets = b.maximum,
        };
        if (use_defaults) {
            configured[changed] = slot.id;
            changed += 1;
        } else {
            preserved[kept] = slot.id;
            kept += 1;
        }
    }
    if (required > (constraints.maximum_exercises orelse solver.max_slots))
        return .{ .conflict = .{ .code = .mandatory_capacity } };
    facts.slot_exercises = pins[0..n];
    intent.decisions = decisions;
    intent.effective_target_minutes = facts.short_session_minutes;
    intent.configured_slots = configured[0..changed];
    intent.preserved_slots = preserved[0..kept];
    return .{ .resolved = .{ .intent = intent, .slots = slots, .constraints = facts } };
}

test "secondary weights share a bounded vote and tie order is independent of input" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const strength = profile.Goal{ .family = .strength, .weight = 1 };
    const fitness = profile.Goal{ .family = .general_fitness, .weight = 1 };
    const primary = profile.Goal{ .family = .powerlifting_practice };
    const mixed = try normalize(arena.allocator(), .{
        .primary = primary,
        .secondary = &.{ strength, fitness },
    }, null);
    try t.expect(mixed.secondary_blend);
    try t.expectEqual(5, mixed.defaults.?.reps);
    try t.expectEqual(4, mixed.defaults.?.sets);
    try t.expectEqual(.dynamic_rir, mixed.defaults.?.progression);
    const tied = try normalize(arena.allocator(), .{ .secondary = &.{ strength, fitness } }, null);
    try t.expectEqual(.rep_target, tied.defaults.?.progression);
    const inactive = try normalize(arena.allocator(), .{
        .secondary = &.{.{ .family = .strength, .weight = 0 }},
    }, null);
    try t.expect(inactive.defaults == null);
    try t.expectError(error.UnsupportedGoal, normalize(arena.allocator(), .{
        .primary = .{ .family = .limited_equipment },
    }, null));
}

test "requirements keep aligned provenance at maximum bounds and reject excess input" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    var items = [_]profile.GoalRequirement{.{ .slot_id = "a", .kind = .practice }} ** (profile.max_items + 1);
    items[1].maximum_sets = 65535;
    var sources = [_]profile.Source{.program} ** profile.max_items;
    sources[1] = .session;
    const input = profile.GoalSet{ .requirements = items[0..profile.max_items] };
    const result = try normalize(arena.allocator(), input, .{ .requirements = &sources });
    try t.expectEqual(.session, result.sources.?.requirements[0]);
    try t.expectEqual(65535, result.goals.requirements[0].maximum_sets.?);
    try t.expectError(error.InvalidGoalSources, normalize(arena.allocator(), input, .{}));
    try t.expectError(error.InvalidGoals, normalize(arena.allocator(), .{ .requirements = &items }, null));
}
