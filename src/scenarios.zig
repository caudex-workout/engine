//! Independent, single-delta previews. No proposal is resolved here.
const std = @import("std");
const workflow = @import("adaptive_workflow.zig");
const inputs = @import("adaptive_session.zig");
const model = @import("planning/problem.zig");
const solver = @import("planning/solver.zig");
const selection = @import("exercise_selection.zig");
const volume = @import("volume.zig");
const trace = @import("trace.zig");
const Id = model.Id;
const Priority = @import("programs/hypertrophy.zig").MusclePriority;
const Allocator = std.mem.Allocator;
const Session = workflow.Session;
const Compose = inputs.ComposeRequest;

pub const max_scenarios = 8;
pub const Request = struct { version: u32, baseline: Compose, scenarios: []const Scenario };
pub const Scenario = struct {
    id: Id,
    delta: Delta,
    substitution: ?Substitution = null,

    fn less(_: void, a: Scenario, b: Scenario) bool {
        return std.mem.lessThan(u8, a.id.bytes, b.id.bytes);
    }
};
pub const Delta = union(enum) {
    budget_minutes: u16,
    extra_minutes: u16,
    station_lost: Id,
    priority: Priority,
    exclude: Id,
};
pub const Substitution = struct {
    slot_id: Id,
    exercise_id: Id,
    progression: @import("progression/root.zig").Lane,
    load_equipment: ?@import("equipment.zig").Binding = null,
};
pub const Comparison = struct {
    baseline: Session,
    baseline_constraints: model.SessionConstraints,
    alternatives: []const Session,
    scenarios: []const Preview,

    pub fn select(self: Comparison, id: Id) ?Session {
        for (self.scenarios) |preview| {
            if (!preview.id.eql(id) or preview.outcome != .plan) continue;
            const index = preview.outcome.plan;
            if (index > self.alternatives.len) return null;
            var selected = if (index == 0) self.baseline else self.alternatives[index - 1];
            if (preview.evidence) |evidence| {
                selected.plan = evidence.plan;
                selected.goal_intent = evidence.goal_intent;
                selected.realization = evidence.realization;
                selected.dose = evidence.dose;
                selected.explanations = evidence.explanations;
            }
            return selected;
        }
        return null;
    }
};
pub const Preview = struct {
    id: Id,
    delta: Delta,
    outcome: Outcome,
    diff: ?Diff = null,
    evidence: ?Evidence = null,
};
/// Equal prescriptions can have different planner fingerprints, competitors
/// or binding constraints. Retain those facts when sharing a prescription.
pub const Evidence = struct {
    plan: model.ResolvedSessionPlan,
    goal_intent: ?@import("programs/goals.zig").Intent,
    realization: ?@import("session_composer.zig").Realization,
    dose: ?@import("session_composer.zig").DoseDecision = null,
    explanations: []const @import("canonical.zig").Explanation,

    pub fn jsonStringify(self: Evidence, writer: *std.json.Stringify) !void {
        try inputs.stringifyExtension(self, writer, "dose");
    }
};
pub const Outcome = union(enum) {
    plan: u8,
    invalid: []const u8,
    unsatisfiable: model.InfeasiblePlan,
    search_exhausted: model.SearchExhausted,
    load_infeasible: []const u8,
    load_search_exhausted,
    bounds: @import("bounds.zig").Report,
    goal_conflict: @import("programs/goals.zig").Conflict,
    volume_conflict: @import("session_composer.zig").VolumeConflict,
};
pub const Work = struct { exercise_id: Id, position: u8, sets: u16 };
pub const SlotDiff = struct {
    slot_id: Id,
    before: ?Work,
    after: ?Work,
    reason: enum { added, omitted, still_omitted, replaced, resized, reordered, fixed_retained, optimizer_retained },
};
pub const Diff = struct {
    slots: []const SlotDiff,
    before_minutes: ?u32,
    after_minutes: ?u32,
    before_credit: []const volume.Impact,
    after_credit: []const volume.Impact,
    constraints: model.SessionConstraints,
    unmet: []const model.OmittedSlot,
    problem_fingerprint: []const u8,
};

fn appendId(a: Allocator, ids: []const Id, id: Id) ![]const Id {
    for (ids) |existing| if (existing.eql(id)) return ids;
    if (ids.len >= solver.max_constraint_ids) return error.TooManyConstraints;
    return std.mem.concat(a, Id, &.{ ids, &.{id} });
}

fn substitute(a: Allocator, input: *Compose, scenario: Scenario, sub: Substitution, builder: ?*trace.Builder) !void {
    const slots = try a.dupe(model.Slot, input.slots);
    for (slots) |item| {
        if (item.progression.state_id.eql(sub.progression.state_id)) return error.SharedProgression;
    }
    const slot = for (slots) |*item| {
        if (item.id.eql(sub.slot_id)) break item;
    } else return error.UnknownSlot;
    if (slot.selection != .fixed) return error.ExpectedFixedSlot;
    const original = slot.selection.fixed;
    const catalog = input.snapshot.catalog;
    const source = catalog.find(original) orelse return error.UnknownExercise;
    const lost = switch (scenario.delta) {
        .station_lost => |id| solver.hasEquipment(source.*, id),
        .exclude => |id| original.eql(id),
        else => false,
    };
    if (!lost) return error.UnrelatedSubstitution;
    var candidates: [1]selection.Candidate = undefined;
    const ranked = try selection.findSubstitutes(.{
        .exercise = original,
        .catalog = catalog,
        .role = .{ .fixed_exercise_id = sub.exercise_id, .progression_requirement = sub.progression.method.requirement() },
        .alternative_limit = 0,
        .rejection_limit = 0,
    }, &candidates, &.{});
    if (builder) |b| trace.substitutes(b, original, ranked);
    if (ranked.selected == null) return error.InvalidSubstitute;
    slot.selection = .{ .fixed = sub.exercise_id };
    slot.progression = sub.progression;
    input.slots = slots;
    if (sub.load_equipment) |binding| {
        if (!binding.slot_id.eql(sub.slot_id)) return error.InvalidInventory;
        const bindings = try a.dupe(@TypeOf(binding), input.load_equipment);
        for (bindings) |*old| {
            if (old.slot_id.eql(sub.slot_id)) {
                old.* = binding;
                input.load_equipment = bindings;
                break;
            }
        } else input.load_equipment = try std.mem.concat(a, @TypeOf(binding), &.{ bindings, &.{binding} });
    }
}

fn adjusted(a: Allocator, base: Compose, scenario: Scenario, builder: ?*trace.Builder) !Compose {
    var input = base;
    const c = &input.constraints;
    switch (scenario.delta) {
        .budget_minutes => |minutes| c.short_session_minutes = if (minutes == 0) return error.InvalidDuration else minutes,
        .extra_minutes => |extra| {
            if (extra == 0) return error.InvalidDuration;
            const goal = if (base.goals) |goals| goals.target_minutes else null;
            const minutes = c.short_session_minutes orelse goal orelse c.hard_maximum_minutes orelse return error.MissingDuration;
            c.short_session_minutes = try std.math.add(u16, minutes, extra);
        },
        .station_lost => |id| {
            for (base.snapshot.catalog.exercises) |exercise| {
                if (solver.hasEquipment(exercise, id)) break;
            } else return error.UnknownStation;
            c.excluded_equipment_ids = try appendId(a, c.excluded_equipment_ids, id);
        },
        .exclude => |id| {
            if (base.snapshot.catalog.find(id) == null) return error.UnknownExercise;
            c.excluded_exercise_ids = try appendId(a, c.excluded_exercise_ids, id);
        },
        .priority => |priority| {
            const priorities = try a.dupe(Priority, base.priorities);
            for (priorities) |*item| {
                if (item.muscle_id.eql(priority.muscle_id)) {
                    item.* = priority;
                    input.priorities = priorities;
                    break;
                }
            } else input.priorities = try std.mem.concat(a, Priority, &.{ priorities, &.{priority} });
        },
    }
    if (scenario.substitution) |sub| try substitute(a, &input, scenario, sub, builder);
    return input;
}

fn work(session: *const Session, id: Id) ?Work {
    for (session.plan.slots, session.prescription.exercises) |slot, exercise| {
        if (slot.slot_id.eql(id)) return .{ .exercise_id = slot.exercise_id, .position = slot.position, .sets = @intCast(exercise.sets.len) };
    }
    return null;
}

fn changes(a: Allocator, input: Compose, base: *const Session, next: *const Session, before: []const volume.Impact, after: []const volume.Impact) !Diff {
    const slots = try a.alloc(SlotDiff, input.slots.len);
    for (slots, input.slots) |*row, slot| {
        const left = work(base, slot.id);
        const right = work(next, slot.id);
        row.* = .{
            .slot_id = slot.id,
            .before = left,
            .after = right,
            .reason = if (left == null)
                (if (right == null) .still_omitted else .added)
            else if (right == null)
                .omitted
            else if (!left.?.exercise_id.eql(right.?.exercise_id))
                .replaced
            else if (left.?.sets != right.?.sets)
                .resized
            else if (left.?.position != right.?.position)
                .reordered
            else if (slot.selection == .fixed)
                .fixed_retained
            else
                .optimizer_retained,
        };
    }
    return .{
        .slots = slots,
        .before_minutes = base.plan.metrics.estimated_duration_minutes,
        .after_minutes = next.plan.metrics.estimated_duration_minutes,
        .before_credit = before,
        .after_credit = after,
        .constraints = input.constraints,
        .unmet = next.plan.omitted_slots,
        .problem_fingerprint = next.plan.problem_fingerprint,
    };
}

fn failure(code: []const u8) Outcome {
    if (std.mem.eql(u8, code, "LoadSearchExhausted")) return .load_search_exhausted;
    if (std.mem.eql(u8, code, "EquipmentUnavailable") or std.mem.eql(u8, code, "LoadInfeasible") or std.mem.eql(u8, code, "LoadCeiling")) return .{ .load_infeasible = code };
    return .{ .invalid = code };
}

fn key(a: Allocator, session: *const Session) ![]const u8 {
    // Keep lane provenance and exact loads. Different search paths can yield
    // identical work, so the problem fingerprint belongs to the preview.
    var ids: [solver.max_slots]Id = undefined;
    for (session.plan.slots, 0..) |slot, i| ids[i] = slot.slot_id;
    return std.json.Stringify.valueAlloc(a, .{ .ids = ids[0..session.plan.slots.len], .prescription = session.prescription }, .{});
}

pub fn compare(a: Allocator, request: Request, builder: ?*trace.Builder, comptime compose: anytype) !workflow.Result {
    if (request.version != 1 or request.scenarios.len == 0 or request.scenarios.len > max_scenarios) return error.InvalidScenarios;
    try inputs.validate(request.baseline);
    const ordered = try a.dupe(Scenario, request.scenarios);
    for (ordered, 0..) |scenario, i| {
        try inputs.validate(scenario.id);
        for (ordered[0..i]) |prior| if (scenario.id.eql(prior.id)) return error.InvalidScenarios;
    }
    std.mem.sort(Scenario, ordered, {}, Scenario.less);
    var before: []const volume.Impact = &.{};
    const result = try compose(a, request.baseline, builder, &before);
    if (result != .session) return result;
    const alternatives = try a.alloc(Session, ordered.len);
    const previews = try a.alloc(Preview, ordered.len);
    var keys: [max_scenarios + 1][]const u8 = undefined;
    keys[0] = try key(a, &result.session);
    var count: u8 = 0;
    for (ordered, previews) |scenario, *preview| {
        preview.* = .{ .id = scenario.id, .delta = scenario.delta, .outcome = .{ .invalid = "InvalidInput" } };
        inputs.validate(scenario) catch |err| {
            preview.outcome = failure(@errorName(err));
            continue;
        };
        if (builder) |b| _ = b.add(.{ .stage = .inference, .code = "scenario.begin", .reason = @tagName(scenario.delta), .policy = trace.policy("caudex.scenarios", 1), .source = b.source("scenario", scenario.id.bytes) });
        const input = adjusted(a, request.baseline, scenario, builder) catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            preview.outcome = failure(@errorName(err));
            continue;
        };
        var after: []const volume.Impact = &.{};
        const output = compose(a, input, builder, &after) catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            preview.outcome = failure(@errorName(err));
            continue;
        };
        preview.outcome = switch (output) {
            .session => |*session| blk: {
                preview.diff = try changes(a, input, &result.session, session, before, after);
                const bytes = try key(a, session);
                for (keys[0 .. count + 1], 0..) |existing, i| {
                    if (!std.mem.eql(u8, existing, bytes)) continue;
                    preview.evidence = .{
                        .plan = session.plan,
                        .goal_intent = session.goal_intent,
                        .realization = session.realization,
                        .dose = session.dose,
                        .explanations = session.explanations,
                    };
                    break :blk .{ .plan = @intCast(i) };
                }
                alternatives[count] = session.*;
                count += 1;
                keys[count] = bytes;
                break :blk .{ .plan = count };
            },
            .invalid => |code| failure(code),
            inline .bounds, .unsatisfiable, .search_exhausted, .goal_conflict, .volume_conflict => |v, tag| @unionInit(Outcome, @tagName(tag), v),
            else => unreachable,
        };
    }
    return .{ .comparison = .{ .baseline = result.session, .baseline_constraints = request.baseline.constraints, .alternatives = alternatives[0..count], .scenarios = previews } };
}
