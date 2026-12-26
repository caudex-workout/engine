//! Programming choices applied to realized sets. No history mutation or implicit rounding.
const std = @import("std");
const c = @import("canonical.zig");
const p = @import("primitives.zig");
const progression = @import("progression/policy.zig");

pub const Jump = struct {
    exercise_id: []const u8,
    baseline: c.Measurement,
    maximum_increase: c.Measurement,
    assistance: bool = false,
};
pub const Policy = struct {
    max_repetitions: u16 = 100,
    warn_repetitions: ?u16 = null,
    max_sets: u16 = progression.max_sets,
    max_session_sets: u16 = 256,
    jumps: []const Jump = &.{},
};
pub const Exercise = struct { exercise_id: []const u8, sets: []const c.SetRecommendation };
pub const Request = struct { policy: Policy = .{}, exercises: []const Exercise };
pub const Code = enum {
    invalid_policy,
    invalid_exercise,
    invalid_metric,
    incompatible_technique,
    repetitions_limit,
    sets_limit,
    session_limit,
    effort_scale,
    load_jump,
    missing_load,
};
pub const Diagnostic = struct {
    code: Code,
    path: []const u8,
    requested: []const u8,
    allowed: []const u8,
    severity: enum { warning, hard },
    policy: []const u8 = "caudex.programming-bounds.v1",
};
pub const Report = struct { truncated: bool = false, valid: bool, diagnostics: []const Diagnostic };

// At most 18 decimal places and a signed 64-bit mantissa. Even the sum
// of two normalized magnitudes fits in i128.
const one: i128 = 1_000_000_000_000_000_000;
fn amount(m: c.Measurement) ?i128 {
    if (m.amount.len > 40) return null;
    const d = p.Decimal.parse(m.amount) catch return null;
    if (d.mantissa < 0) return null;
    var n: i128 = d.mantissa;
    for (d.scale..p.Decimal.max_scale) |_| n *= 10;
    return n;
}
fn eq(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}
fn mass(unit: []const u8) bool {
    const parsed = p.Unit.parse(unit) catch return false;
    return parsed.dimension() == .mass;
}

const Check = struct {
    arena: std.mem.Allocator,
    truncated: bool = false,
    issues: std.ArrayList(Diagnostic) = .empty,
    i: usize = 0,
    j: usize = 0,
    metric: usize = 0,

    fn issue(self: *Check, code: Code, field: []const u8, requested: []const u8, allowed: []const u8) !Report {
        const path = if (field[0] == '/') field else if (eq(field, "load") or eq(field, "assistance") or eq(field, "rpe") or eq(field, "rir") or eq(field, "duration") or eq(field, "repetitions"))
            try std.fmt.allocPrint(self.arena, "/exercises/{d}/sets/{d}/targetMetrics/{d}/value/amount", .{ self.i, self.j, self.metric })
        else
            try std.fmt.allocPrint(self.arena, "/exercises/{d}/sets/{d}/{s}", .{ self.i, self.j, field });
        try self.issues.append(self.arena, .{ .code = code, .path = path, .requested = requested, .allowed = allowed, .severity = .hard });
        return .{ .truncated = self.truncated, .valid = false, .diagnostics = self.issues.items };
    }
    fn number(self: *Check, n: anytype) ![]const u8 {
        return std.fmt.allocPrint(self.arena, "{d}", .{n});
    }
    fn checkSet(self: *Check, set: c.SetRecommendation, policy: Policy, jump: ?Jump) !?Report {
        if (set.targetMetrics.len == 0 or set.targetMetrics.len > 8)
            return try self.issue(.invalid_metric, "targetMetrics", try self.number(set.targetMetrics.len), "1..8");
        _ = p.Id.parse(set.kind) catch return try self.issue(.invalid_metric, "kind", "invalid", "set kind");
        var rep_index: usize = 0;
        var reps: ?u64 = null;
        var timed = false;
        var loaded = false;
        var assisted = false;
        var effort = false;
        var amrap = false;
        for (set.targetMetrics, 0..) |m, k| {
            self.metric = k;
            if (m.code.len > 32 or m.value.unit.len > 16) return try self.issue(.invalid_metric, "targetMetrics", "oversized", "bounded code and unit");
            const v = m.value;
            const n = amount(v) orelse return try self.issue(.invalid_metric, "targetMetrics", if (v.amount.len > 40) "oversized" else v.amount, "nonnegative decimal");
            for (set.targetMetrics[0..k]) |prior| if (eq(m.code, prior.code))
                return try self.issue(.invalid_metric, "targetMetrics", m.code, "unique metric");
            if (eq(m.code, "repetitions")) {
                if (!eq(v.unit, "count") or n == 0 or @rem(n, one) != 0 or n > 65535 * one)
                    return try self.issue(.invalid_metric, "repetitions", v.amount, "1..65535 count");
                rep_index = k;
                reps = @intCast(@divExact(n, one));
            } else if (eq(m.code, "duration")) {
                if (!eq(v.unit, "s") or n == 0) return try self.issue(.invalid_metric, "duration", v.amount, "positive seconds");
                timed = true;
            } else if (eq(m.code, "rpe") or eq(m.code, "rir")) {
                const rpe = eq(m.code, "rpe");
                if (effort or !eq(v.unit, m.code) or n > 10 * one or (rpe and n < one))
                    return try self.issue(.effort_scale, m.code, v.amount, if (rpe) "1..10" else "0..10");
                effort = true;
            } else if (eq(m.code, "load") or eq(m.code, "assistance")) {
                assisted = eq(m.code, "assistance");
                if (loaded or !mass(v.unit) or (!assisted and n == 0))
                    return try self.issue(.invalid_metric, "load", v.amount, "one mass in g, kg or lb");
                loaded = true;
                if (jump) |rule| {
                    if (assisted != rule.assistance) return try self.issue(.invalid_metric, "targetMetrics", m.code, if (rule.assistance) "assistance" else "load");
                    if (!eq(v.unit, rule.baseline.unit))
                        return try self.issue(.invalid_metric, "targetMetrics", v.unit, rule.baseline.unit);
                    const base = amount(rule.baseline) orelse
                        return try self.issue(.invalid_policy, "/policy/jumps", "invalid mass", "same-unit nonnegative masses");
                    const delta = amount(rule.maximum_increase) orelse
                        return try self.issue(.invalid_policy, "/policy/jumps", "invalid mass", "same-unit nonnegative masses");
                    const limit = if (assisted) @max(0, base - delta) else base + delta;
                    if (if (assisted) n < limit else n > limit)
                        return try self.issue(.load_jump, m.code, v.amount, try self.decimal(limit));
                }
            } else if (eq(m.code, "amrap") and eq(v.unit, "count") and n == one) {
                amrap = true;
            } else return try self.issue(.invalid_metric, "targetMetrics", m.code, "programming metric");
        }
        if (jump != null and !loaded) return try self.issue(.missing_load, "targetMetrics", "absent", "required");
        if (timed and (amrap or loaded or effort)) return try self.issue(.invalid_metric, "targetMetrics", "mixed duration and strength", "duration only");
        if (timed == (reps != null)) return try self.issue(.invalid_metric, "targetMetrics", "ambiguous", "repetitions or duration");
        self.metric = rep_index;
        var total = reps orelse 0;
        if (set.technique) |technique| {
            progression.validateTechnique(technique, if (assisted) .assisted else if (loaded) .external else .bodyweight, timed) catch
                return try self.issue(.incompatible_technique, "technique", @tagName(technique.kind), "compatible segments");
            for (technique.segments) |segment| total += segment.repetitions;
        }
        if (total > policy.max_repetitions) return try self.issue(.repetitions_limit, "repetitions", try self.number(total), try self.number(policy.max_repetitions));
        if (policy.warn_repetitions) |warn| if (total > warn) {
            if (self.issues.items.len == 32) {
                self.truncated = true;
                return null;
            }
            _ = try self.issue(.repetitions_limit, "repetitions", try self.number(total), try self.number(warn));
            self.issues.items[self.issues.items.len - 1].severity = .warning;
        };
        return null;
    }

    fn decimal(self: *Check, n: i128) ![]const u8 {
        const fraction = @rem(n, one);
        if (fraction == 0) return self.number(@as(u128, @intCast(@divTrunc(n, one))));
        const s = try std.fmt.allocPrint(self.arena, "{d}.{d:0>18}", .{ @as(u128, @intCast(@divTrunc(n, one))), @as(u64, @intCast(fraction)) });
        return std.mem.trimEnd(u8, s, "0");
    }
};

/// Validate host limits before starting candidate search.
pub fn checkPolicy(arena: std.mem.Allocator, policy: Policy) !Report {
    var ctx = Check{ .arena = arena };
    if (policy.max_sets == 0 or policy.max_sets > 65) return ctx.issue(.invalid_policy, "/policy/max_sets", try ctx.number(policy.max_sets), "1..65");
    if (policy.max_session_sets == 0 or policy.max_session_sets > 256) return ctx.issue(.invalid_policy, "/policy/max_session_sets", try ctx.number(policy.max_session_sets), "1..256");
    if (policy.max_repetitions == 0) return ctx.issue(.invalid_policy, "/policy/max_repetitions", "0", "1..65535");
    if ((policy.warn_repetitions orelse 0) > policy.max_repetitions) return ctx.issue(.invalid_policy, "/policy/warn_repetitions", try ctx.number(policy.warn_repetitions.?), try ctx.number(policy.max_repetitions));
    if (policy.jumps.len > 16) return ctx.issue(.invalid_policy, "/policy/jumps", try ctx.number(policy.jumps.len), "16");
    for (policy.jumps, 0..) |rule, i| {
        _ = p.Id.parse(rule.exercise_id) catch return ctx.issue(.invalid_policy, "/policy/jumps", "invalid id", "exercise id");
        if (!mass(rule.baseline.unit) or !eq(rule.baseline.unit, rule.maximum_increase.unit) or amount(rule.baseline) == null or amount(rule.maximum_increase) == null)
            return ctx.issue(.invalid_policy, "/policy/jumps", "invalid mass", "same-unit nonnegative masses");
        for (policy.jumps[0..i]) |prior| if (eq(prior.exercise_id, rule.exercise_id))
            return ctx.issue(.invalid_policy, "/policy/jumps", rule.exercise_id, "unique exercise");
    }
    return .{ .valid = true, .diagnostics = &.{} };
}

/// Diagnostics borrow the supplied arena and request. Stop at the first hard failure.
pub fn check(arena: std.mem.Allocator, request: Request) !Report {
    var ctx = Check{ .arena = arena };
    const policy = request.policy;
    const configuration = try checkPolicy(arena, policy);
    if (!configuration.valid) return configuration;
    if (request.exercises.len == 0 or request.exercises.len > 18)
        return ctx.issue(.invalid_exercise, "/exercises", try ctx.number(request.exercises.len), "1..18");
    var count: usize = 0;
    for (request.exercises, 0..) |exercise, i| {
        ctx.i = i;
        _ = p.Id.parse(exercise.exercise_id) catch return ctx.issue(.invalid_exercise, "/exercises", "invalid id", "exercise id");
        const jump = for (policy.jumps) |rule| {
            if (eq(rule.exercise_id, exercise.exercise_id)) break rule;
        } else null;
        if (exercise.sets.len == 0 or exercise.sets.len > policy.max_sets)
            return ctx.issue(.sets_limit, try std.fmt.allocPrint(arena, "/exercises/{d}/sets", .{i}), try ctx.number(exercise.sets.len), try ctx.number(policy.max_sets));
        count += exercise.sets.len;
        if (count > policy.max_session_sets) return ctx.issue(.session_limit, "/exercises", try ctx.number(count), try ctx.number(policy.max_session_sets));
        for (exercise.sets, 0..) |set, j| {
            ctx.j = j;
            if (try ctx.checkSet(set, policy, jump)) |failure| return failure;
        }
    }
    return .{ .truncated = ctx.truncated, .valid = true, .diagnostics = ctx.issues.items };
}

pub fn realized(arena: std.mem.Allocator, policy: Policy, exercises: []const c.ExerciseRecommendation) !Report {
    var rows: [18]Exercise = undefined;
    if (exercises.len > rows.len) return error.ExerciseLimitReached;
    for (exercises, 0..) |exercise, i| rows[i] = .{ .exercise_id = exercise.exerciseId, .sets = exercise.sets };
    return check(arena, .{ .policy = policy, .exercises = rows[0..exercises.len] });
}

test "exact decimal limits, reverse assistance, effort scales and conflicting choices" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var metrics = [_]c.Metric{
        .{ .code = "repetitions", .value = .{ .unit = "count", .amount = "10" } },
        .{ .code = "assistance", .value = .{ .unit = "kg", .amount = "7.5" } },
        .{ .code = "rir", .value = .{ .unit = "rir", .amount = "10" } },
    };
    var sets = [_]c.SetRecommendation{.{ .kind = "working", .targetMetrics = &metrics }};
    const rows = [_]Exercise{.{ .exercise_id = "pull", .sets = &sets }};
    var request = Request{ .exercises = &rows, .policy = .{ .max_repetitions = 10, .warn_repetitions = 9, .jumps = &.{.{ .exercise_id = "pull", .assistance = true, .baseline = .{ .unit = "kg", .amount = "10" }, .maximum_increase = .{ .unit = "kg", .amount = "2.5" } }} } };
    const exact = try check(a, request);
    try std.testing.expect(exact.valid);
    try std.testing.expectEqual(.warning, exact.diagnostics[0].severity);
    metrics[1].value.amount = "7.499999999999999999";
    const crossed = try check(a, request);
    try std.testing.expectEqual(.load_jump, crossed.diagnostics[0].code);
    try std.testing.expectEqualStrings("7.5", crossed.diagnostics[0].allowed);
    metrics[1].value.amount = "7.5";
    metrics[2].value.amount = "11";
    try std.testing.expectEqual(.effort_scale, (try check(a, request)).diagnostics[0].code);
    metrics[2] = .{ .code = "rpe", .value = .{ .unit = "rpe", .amount = "0" } };
    try std.testing.expectEqual(.effort_scale, (try check(a, request)).diagnostics[0].code);
    metrics[2].value.amount = "1";
    sets[0].technique = .{ .kind = .drop_set, .segments = &.{.{ .repetitions = 1, .loadPercentage = 50 }} };
    try std.testing.expectEqual(.incompatible_technique, (try check(a, request)).diagnostics[0].code);
    sets[0].technique = .{ .kind = .rest_pause, .segments = &.{.{ .repetitions = 1, .restSeconds = 15 }} };
    try std.testing.expectEqual(.repetitions_limit, (try check(a, request)).diagnostics[0].code);
    request.policy.warn_repetitions = 11;
    try std.testing.expectEqual(.invalid_policy, (try check(a, request)).diagnostics[0].code);
    request.policy.warn_repetitions = null;
    metrics[0].value.amount = "9223372036854775807";
    try std.testing.expectEqual(.invalid_metric, (try check(a, request)).diagnostics[0].code);
}
