//! Response-local decision graph. All links point backward. Source identities
//! are interned separately so repeated sets need no copies of their evidence.
const std = @import("std");
const recovery = @import("recovery.zig");
const selection = @import("exercise_selection.zig");
const volume = @import("volume.zig");
const composer = @import("session_composer.zig");
const model = @import("planning/problem.zig");
const training = @import("training.zig");

pub const Detail = enum { concise, detailed };
pub const max_nodes = 512;
pub const max_sources = 128;
pub const Policy = struct { id: []const u8, version: u32, method_version: ?[]const u8 = null };
pub fn policy(id: []const u8, version: u32) Policy {
    return .{ .id = id, .version = version };
}
pub const Source = struct { kind: []const u8, id: []const u8 };
pub const Node = struct {
    stage: enum { observation, inference, proposal, host_override, realized },
    code: []const u8,
    reason: ?[]const u8 = null,
    policy: Policy,
    muscle_id: ?[]const u8 = null,
    slot_id: ?[]const u8 = null,
    exercise_id: ?[]const u8 = null,
    set_index: ?u16 = null,
    before: ?[]const u8 = null,
    after: ?[]const u8 = null,
    unit: ?[]const u8 = null,
    confidence: ?recovery.Confidence = null,
    parent: ?u16 = null,
    source: ?u16 = null,
    unavailable: bool = false,
    score: ?model.ScoreVector = null,
    direction: ?recovery.Direction = null,
};
pub const Graph = struct {
    version: u32 = 1,
    nodes: []const Node,
    sources: []const Source,
    truncated: bool,
};

/// Use an arena for the graph and formatted quantities. IDs borrow the
/// request and decision outputs until serialization or traversal finishes.
pub const Builder = struct {
    arena: std.mem.Allocator,
    nodes: std.ArrayList(Node) = .empty,
    sources: std.ArrayList(Source) = .empty,
    detail: bool,
    truncated: bool = false,
    failed: bool = false,

    pub fn init(arena: std.mem.Allocator, detail: bool) !Builder {
        return .{ .arena = arena, .detail = detail };
    }
    pub fn finish(b: *const Builder) !Graph {
        if (b.failed) return error.OutOfMemory;
        return .{ .nodes = b.nodes.items, .sources = b.sources.items, .truncated = b.truncated };
    }
    pub fn number(b: *Builder, value: anytype) []const u8 {
        if (b.nodes.items.len >= max_nodes) return "";
        return std.fmt.allocPrint(b.arena, "{d}", .{value}) catch {
            b.failed = true;
            return "";
        };
    }
    pub fn add(b: *Builder, node: Node) ?u16 {
        if (b.nodes.items.len >= max_nodes) {
            b.truncated = true;
            return null;
        }
        const index = b.nodes.items.len;
        b.nodes.append(b.arena, node) catch {
            b.failed = true;
            return null;
        };
        return @intCast(index);
    }
    pub fn source(b: *Builder, kind: []const u8, id: []const u8) ?u16 {
        for (b.sources.items, 0..) |s, i| {
            if (std.mem.eql(u8, kind, s.kind) and std.mem.eql(u8, id, s.id)) return @intCast(i);
        }
        if (b.sources.items.len >= max_sources) {
            b.truncated = true;
            return null;
        }
        b.sources.append(b.arena, .{ .kind = kind, .id = id }) catch {
            b.failed = true;
            return null;
        };
        return @intCast(b.sources.items.len - 1);
    }
};

fn factorLess(a: *const recovery.Factor, c: *const recovery.Factor) bool {
    inline for (.{ "observation_id", "workout_id" }) |field| {
        const left = if (@field(a, field)) |id| id.bytes else "";
        const right = if (@field(c, field)) |id| id.bytes else "";
        const order = std.mem.order(u8, left, right);
        if (order != .eq) return order == .lt;
    }
    if (a.code != c.code) return @intFromEnum(a.code) < @intFromEnum(c.code);
    if (a.direction != c.direction) return @intFromEnum(a.direction) < @intFromEnum(c.direction);
    return a.magnitude < c.magnitude;
}

fn readiness(b: *Builder, p: Policy, muscle: ?[]const u8, state: anytype, parent: ?u16) void {
    const root = b.add(.{
        .stage = .inference,
        .code = "recovery.readiness",
        .policy = p,
        .muscle_id = muscle,
        .reason = @tagName(state.status),
        .confidence = state.confidence,
        .after = if (state.readiness) |r| b.number(r) else null,
        .unit = "readiness_millionths",
        .unavailable = state.readiness == null,
        .parent = parent,
    });
    if (!b.detail) return;
    // Keep a canonical prefix even if observations arrive out of order.
    var factors: [16]*const recovery.Factor = undefined;
    var count: usize = 0;
    for (state.factors) |*item| {
        var index = count;
        while (index > 0 and factorLess(item, factors[index - 1])) : (index -= 1) {
            if (index < factors.len) factors[index] = factors[index - 1];
        }
        if (index < factors.len) factors[index] = item;
        count = @min(count + 1, factors.len);
    }
    if (count < state.factors.len) b.truncated = true;
    for (factors[0..count]) |factor| {
        const source = if (factor.observation_id) |id| b.source("observation", id.bytes) else if (factor.workout_id) |id| b.source("workout", id.bytes) else null;
        _ = b.add(.{
            .stage = .inference,
            .code = "recovery.factor",
            .policy = p,
            .muscle_id = muscle,
            .reason = @tagName(factor.code),
            .direction = factor.direction,
            .parent = root,
            .source = source,
            .unavailable = source == null,
            .after = b.number(factor.magnitude),
            .unit = "readiness_millionths",
        });
    }
}

pub fn observe(b: *Builder, state: recovery.State) void {
    const p = policy(state.policy_id.bytes, state.policy_version);
    readiness(b, p, null, state.systemic, null);
    for (state.muscles) |local| readiness(b, p, local.muscle_id.bytes, local, null);
}

fn prescribe(
    b: *Builder,
    slot: model.ResolvedSlot,
    exercise: @import("canonical.zig").ExerciseRecommendation,
    explanations: []const @import("canonical.zig").Explanation,
    parent: ?u16,
) void {
    const programming = exercise.programming orelse {
        b.truncated = true;
        return;
    };
    const method = programming.progression;
    const p = Policy{ .id = method.id, .version = method.configVersion, .method_version = method.version };
    var node = Node{
        .stage = .proposal,
        .code = "prescription.sets",
        .policy = p,
        .slot_id = slot.slot_id.bytes,
        .exercise_id = exercise.exerciseId,
        .parent = parent,
        .after = b.number(exercise.sets.len),
        .unit = "sets",
    };
    for (exercise.explanationRefs) |ref| {
        for (explanations) |ex| {
            if (!std.mem.eql(u8, ref, ex.id)) continue;
            node.source = b.source("explanation", ref);
            node.reason = ex.code;
            break;
        }
    }
    node.unavailable = node.source == null;
    node.parent = b.add(node);
    node.code = "prescription.metric";
    for (exercise.sets, 0..) |set, index| {
        if (!b.detail and index != 0) break;
        node.set_index = @intCast(index);
        for (set.targetMetrics) |metric| {
            node.reason = metric.code;
            node.after = metric.value.amount;
            node.unit = metric.value.unit;
            _ = b.add(node);
        }
    }
}

pub fn realization(b: *Builder, r: composer.Realization, parent: ?u16) void {
    const p = policy("caudex.session.set_budget", 1);
    const credit = b.add(.{
        .stage = .realized,
        .code = "volume.realized",
        .policy = p,
        .muscle_id = r.muscle_id.bytes,
        .slot_id = r.slot_id.bytes,
        .parent = parent,
        .before = b.number(r.requested_credit),
        .after = b.number(r.achieved_credit),
        .unit = "set_credit",
        .reason = @tagName(r.binding),
    });
    _ = b.add(.{
        .stage = .realized,
        .code = "volume.realized_sets",
        .policy = p,
        .muscle_id = r.muscle_id.bytes,
        .slot_id = r.slot_id.bytes,
        .parent = credit,
        .before = b.number(r.original_sets),
        .after = b.number(r.actual_sets),
        .unit = "sets",
        .reason = @tagName(r.binding),
    });
}

pub fn session(
    b: *Builder,
    s: *const composer.OwnedSession,
    facts: @import("adaptive_session.zig").Observed,
    input: @import("adaptive_session.zig").ComposeRequest,
) void {
    const planner = policy(s.plan.planner.id, s.plan.planner.version);
    if (s.hard_maximum_minutes) |cap| {
        _ = b.add(.{
            .stage = .realized,
            .code = "planning.duration",
            .reason = for (input.durations) |estimate| {
                if (estimate.activity != null) {
                    const utilization = s.plan.utilization(cap) orelse break null;
                    if (s.realization) |r| break @tagName(r.binding);
                    break @tagName(utilization.reason);
                }
            } else null,
            .policy = planner,
            .before = b.number(cap),
            .after = if (s.plan.metrics.estimated_duration_minutes) |m| b.number(m) else null,
            .unit = "minutes",
            .unavailable = s.plan.metrics.estimated_duration_minutes == null,
        });
    }
    const origin = s.plan.origin;
    var phase: ?u16 = null;
    if (origin.phase) |step| {
        phase = b.add(.{
            .stage = .proposal,
            .code = if (step.phase == .deload) "program.deload" else "program.phase",
            .policy = policy("caudex.mesocycle", step.version),
            .reason = @tagName(step.source),
            .source = b.source("program", origin.definition_id.bytes),
        });
    }
    var targets: [volume.max_muscles]?u16 = @splat(null);
    for (facts.volume.muscles, 0..) |row, i| {
        const target = row.target orelse continue;
        const value = target.preferred_minimum orelse target.preferred_maximum orelse target.minimum;
        const source = b.source("target", target.source.id.bytes);
        var basis = phase;
        for (input.accepted) |state| {
            if (!state.target.muscle_id.eql(row.muscle_id) or input.window < state.effective_window or
                input.window > (state.expires_after_window orelse std.math.maxInt(u32))) continue;
            basis = b.add(.{
                .stage = if (state.last_action == .override) .host_override else .realized,
                .code = "volume.accepted_state",
                .parent = phase,
                .reason = @tagName(state.last_action),
                .muscle_id = row.muscle_id.bytes,
                .after = b.number(state.revision),
                .unit = "revision",
                .policy = @import("trace_volume.zig").policyFor(state.config),
            });
        }
        targets[i] = b.add(.{
            .stage = if (target.source.kind == .athlete_override) .host_override else .proposal,
            .code = "volume.target",
            .reason = @tagName(target.source.kind),
            .parent = basis,
            .source = source,
            .unavailable = source == null,
            .muscle_id = row.muscle_id.bytes,
            .policy = policy(facts.volume.policy_id.bytes, facts.volume.policy_version),
            .before = b.number(row.completed_credit),
            .after = if (value) |v| b.number(v) else null,
            .unit = "set_credit",
        });
    }
    if (s.realization) |r| {
        for (facts.volume.muscles, 0..) |row, i| {
            if (!row.muscle_id.eql(r.muscle_id)) continue;
            var parent = targets[i];
            if (s.dose) |dose| {
                parent = b.add(.{
                    .stage = .inference,
                    .code = "volume.dose_net",
                    .reason = if (dose.search_exhausted) "search_limit" else @tagName(r.binding),
                    .policy = policy("caudex.session.dose", dose.policy.version),
                    .muscle_id = r.muscle_id.bytes,
                    .slot_id = r.slot_id.bytes,
                    .parent = parent,
                    .before = b.number(dose.closest_net),
                    .after = b.number(dose.net),
                    .unit = "utility",
                });
            }
            realization(b, r, parent);
        }
    }
    for (s.plan.slots, s.prescription.recommendation.exercises) |slot, exercise| {
        const entry = input.snapshot.catalog.find(slot.exercise_id) orelse {
            b.truncated = true;
            continue;
        };
        var parent = phase;
        var muscle: ?[]const u8 = null;
        for (facts.volume.muscles, 0..) |row, i| {
            const target = targets[i] orelse continue;
            for (entry.muscle_contributions) |part| {
                if (!row.muscle_id.eql(part.muscle_id)) continue;
                if (muscle == null) {
                    parent = target;
                    muscle = part.muscle_id.bytes;
                } else {
                    _ = b.add(.{
                        .stage = .inference,
                        .code = "volume.contribution",
                        .policy = planner,
                        .slot_id = slot.slot_id.bytes,
                        .exercise_id = exercise.exerciseId,
                        .muscle_id = part.muscle_id.bytes,
                        .parent = target,
                        .reason = @tagName(part.role),
                    });
                }
            }
        }
        const ranker = if (slot.selection_source == .optimized) s.plan.planner.ranker else null;
        const ranking = if (ranker) |ref|
            policy(ref.id.bytes, ref.version)
        else
            planner;
        const selected = b.add(.{
            .stage = .proposal,
            .code = s.plan.reasons[slot.reason_refs[0]].code.stableCode(),
            .policy = ranking,
            .parent = parent,
            .slot_id = slot.slot_id.bytes,
            .muscle_id = muscle,
            .exercise_id = exercise.exerciseId,
            .score = slot.score,
        });
        prescribe(b, slot, exercise, s.prescription.explanations, selected);
        if (!b.detail) continue;
        for (slot.alternatives) |alt| {
            _ = b.add(.{
                .stage = .inference,
                .code = "planning.alternative",
                .policy = ranking,
                .slot_id = slot.slot_id.bytes,
                .exercise_id = alt.exercise_id.bytes,
                .parent = selected,
                .reason = @tagName(alt.ranked_lower_because),
                .score = alt.score,
            });
        }
        if (slot.selection_source == .optimized and
            slot.selection_source.optimized.eligible_candidate_count > slot.alternatives.len + 1) b.truncated = true;
    }
    for (s.plan.omitted_slots) |slot| {
        _ = b.add(.{
            .stage = .realized,
            .code = "planning.slot.optional_omitted",
            .policy = planner,
            .slot_id = slot.slot_id.bytes,
            .reason = @tagName(slot.reason),
        });
    }
    exclusions(b, planner, s);
    observe(b, facts.recovery);
}

pub fn infeasible(b: *Builder, s: *const composer.OwnedUnsatisfiable) void {
    const planner = policy(s.failure.planner.id, s.failure.planner.version);
    for (s.failure.violations) |failure| {
        _ = b.add(.{
            .stage = .inference,
            .code = "planning.infeasible",
            .policy = planner,
            .reason = @tagName(failure),
            .slot_id = switch (failure) {
                .required_slot_has_no_eligible_candidate => |id| id.bytes,
                .volume_cap_prevents_required_slot => |cap| cap.slot_id.bytes,
                else => null,
            },
            .exercise_id = if (failure == .required_exercise_cannot_be_assigned)
                failure.required_exercise_cannot_be_assigned.bytes
            else
                null,
        });
    }
    exclusions(b, planner, s);
}

fn exclusions(b: *Builder, planner: Policy, s: anytype) void {
    if (b.detail) {
        if (s.rejections_truncated) b.truncated = true;
        for (s.rejections) |item| {
            _ = b.add(.{
                .stage = .inference,
                .code = "planning.excluded",
                .policy = planner,
                .slot_id = item.slot_id.bytes,
                .exercise_id = item.exercise_id.bytes,
                .reason = @tagName(item.reason),
            });
        }
    }
}

/// Record a role-preserving replacement from the actual selector output.
pub fn substitutes(b: *Builder, original: training.Id, result: selection.Result) void {
    const p = policy("caudex.exercise_selection", 1);
    const source = b.source("exercise", original.bytes);
    const root = b.add(.{
        .stage = .proposal,
        .code = "selection.substitution",
        .policy = p,
        .source = source,
        .unavailable = source == null or result.conflict != null,
        .exercise_id = if (result.selected) |c| c.exercise.id.bytes else null,
        .reason = if (result.conflict) |c| @tagName(c) else if (result.unsatisfiable) "no_eligible_candidate" else "independent",
    });
    if (!b.detail) return;
    if (result.selected) |c| for (c.reasonSlice()) |reason| {
        _ = b.add(.{
            .stage = .inference,
            .code = "selection.factor",
            .reason = @tagName(reason),
            .policy = p,
            .parent = root,
            .exercise_id = c.exercise.id.bytes,
        });
    };
    for (result.alternatives) |alt| {
        const tied = alt.score.total() == result.selected.?.score.total();
        _ = b.add(.{
            .stage = .inference,
            .code = "selection.alternative",
            .reason = if (tied) "deterministic_tie_break" else "lower_score",
            .policy = p,
            .parent = root,
            .exercise_id = alt.exercise.id.bytes,
            .after = b.number(alt.score.total()),
            .unit = "points",
        });
    }
    for (result.rejected) |item| {
        _ = b.add(.{
            .stage = .inference,
            .code = "selection.excluded",
            .reason = @tagName(item.reason),
            .policy = p,
            .parent = root,
            .exercise_id = item.exercise.id.bytes,
        });
    }
}

test "substitution separates comparison and exclusion and bounds retained sources" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    var b = try Builder.init(arena.allocator(), true);
    const original = try training.Id.parse("original");
    const excluded = try training.Id.parse("excluded");
    var candidates: [4]selection.Candidate = undefined;
    var rejected: [4]selection.Rejected = undefined;
    const result = try selection.findSubstitutes(.{
        .exercise = original,
        .context = .{ .excluded_exercise_ids = &.{excluded} },
        .catalog = .{ .exercises = &.{
            .{ .id = original }, .{ .id = excluded }, .{ .id = try .parse("b") }, .{ .id = try .parse("a") },
        } },
    }, &candidates, &rejected);
    substitutes(&b, original, result);
    const graph = try b.finish();
    try t.expectEqualStrings("a", graph.nodes[0].exercise_id.?);
    try t.expectEqualStrings("selection.excluded", graph.nodes[graph.nodes.len - 1].code);
    try t.expectEqualStrings("selection.alternative", graph.nodes[graph.nodes.len - 2].code);
    for (0..max_sources) |i| _ = b.source("workout", b.number(i));
    try t.expect(b.truncated);
    try t.expectEqual(max_sources, b.sources.items.len);
    for (0..max_nodes) |_| _ = b.add(.{ .stage = .observation, .code = "test", .policy = policy("test", 1) });
    try t.expectEqual(max_nodes, b.nodes.items.len);
}
