//! Point-in-time projections retain the native policy results and their evidence.
const std = @import("std");
const training = @import("training.zig");
const capability = @import("capability.zig");
const volume = @import("volume.zig");
const recovery = @import("recovery.zig");
const windows = @import("analytics_window.zig");
const Id = training.Id;

pub const max_points = 1024;
pub const Range = struct { low_grams: u32, high_grams: u32, samples: u32 };

pub const Point = struct {
    id: Id,
    origin: enum { recorded, recomputed } = .recorded,
    strength: ?capability.Estimate = null,
    muscle_volume: volume.State,
    readiness: recovery.State,

    /// Observed spread of contributing estimates, not a confidence interval.
    pub fn e1rmRange(self: Point) !?Range {
        const strength = self.strength orelse return null;
        if (strength.evidence.len > capability.max_evidence) return error.TooManyEntries;
        var range = Range{ .low_grams = std.math.maxInt(u32), .high_grams = 0, .samples = 0 };
        for (strength.evidence) |row| {
            if (row.weight == 0) continue;
            const grams = row.e1rm_grams orelse return error.InvalidSnapshot;
            range.low_grams = @min(range.low_grams, grams);
            range.high_grams = @max(range.high_grams, grams);
            range.samples += 1;
        }
        return if (range.samples == 0) null else range;
    }
};

pub const Target = struct {
    version: u32 = 1,
    exercise_id: Id,
    target_reps: u8,
    target_rir: u8,
    transfer: ?capability.Transfer = null,
    observations: []const @import("athlete_profile.zig").CapabilityObservation = &.{},
};

pub const Request = struct {
    id: Id,
    as_of: training.Timestamp,
    catalog: training.ExerciseCatalog,
    history: training.HistorySnapshot,
    strength: ?Target = null,
    volume_policy: volume.CreditPolicy = .firstParty(),
    recovery_policy: recovery.Policy = .firstParty(),
    observations: []const recovery.Observation = &.{},
    conditioning: []const recovery.ConditioningEvidence = &.{},
    external: @import("activity.zig").Input = .{},
    targets: []const volume.Target = &.{},
};

pub const OwnedPoint = struct {
    arena: std.heap.ArenaAllocator,
    point: Point,

    pub fn deinit(self: *OwnedPoint) void {
        self.arena.deinit();
        self.* = undefined;
    }
};

/// The arena owns derived arrays. Source identifiers and timestamps borrow the request.
pub fn recompute(allocator: std.mem.Allocator, request: Request) !OwnedPoint {
    var arena = std.heap.ArenaAllocator.init(allocator);
    errdefer arena.deinit();
    const a = arena.allocator();
    try validate(a, request);
    const strength = if (request.strength) |target| try capability.estimate(a, .{
        .version = target.version,
        .exercise_id = target.exercise_id,
        .target_reps = target.target_reps,
        .target_rir = target.target_rir,
        .as_of = request.as_of,
        .catalog = request.catalog,
        .history = request.history,
        .observations = target.observations,
        .transfer = target.transfer,
    }) else null;
    // Both child arenas allocate from the point arena and share its lifetime.
    const credit = try volume.calculate(a, .{
        .catalog = request.catalog,
        .history = request.history,
        .policy = request.volume_policy,
        .targets = request.targets,
    });
    const readiness = try recovery.evaluate(a, .{
        .as_of = request.as_of,
        .catalog = request.catalog,
        .history = request.history,
        .volume_state = credit.state,
        .observations = request.observations,
        .conditioning = request.conditioning,
        .external = request.external,
        .policy = request.recovery_policy,
    });
    return .{ .arena = arena, .point = .{
        .id = request.id,
        .origin = .recomputed,
        .strength = strength,
        .muscle_volume = credit.state,
        .readiness = readiness.state,
    } };
}

fn validate(a: std.mem.Allocator, r: Request) !void {
    _ = try Id.parse(r.id.bytes);
    _ = try Id.parse(r.volume_policy.id.bytes);
    _ = try training.Timestamp.parse(r.as_of.bytes);
    if (r.catalog.exercises.len > 512 or r.history.workouts.len > 256 or
        r.volume_policy.qualifying_set_kinds.len > 32 or r.targets.len > volume.max_muscles or
        r.observations.len > recovery.max_observations) return error.TooManyEntries;
    for (r.volume_policy.qualifying_set_kinds) |kind| _ = try Id.parse(kind.bytes);
    for (r.targets) |target| _ = try Id.parse(target.muscle_id.bytes);
    for (r.observations) |o| {
        if (o.subject == .muscle) _ = try Id.parse(o.subject.muscle.bytes);
        _ = try Id.parse(o.id.bytes);
        _ = try training.Timestamp.parse(o.observed_at.bytes);
    }
    for (r.catalog.exercises, 0..) |ex, i| {
        _ = try Id.parse(ex.id.bytes);
        if (ex.muscle_contributions.len > volume.max_muscles) return error.TooManyMuscles;
        for (ex.muscle_contributions) |c| _ = try Id.parse(c.muscle_id.bytes);
        for (r.catalog.exercises[0..i]) |prev| if (prev.id.eql(ex.id)) return error.DuplicateExercise;
    }
    var sets: std.StringHashMapUnmanaged(void) = .empty;
    var remaining_sets: usize = capability.max_evidence;
    var remaining_exercises: usize = capability.max_evidence;
    for (r.history.workouts, 0..) |w, i| {
        _ = try Id.parse(w.id.bytes);
        for (r.history.workouts[0..i]) |prev| if (prev.id.eql(w.id)) return error.DuplicateWorkout;
        const start = try training.Timestamp.parse(w.started_at.bytes);
        const end = try training.Timestamp.parse(w.completed_at.bytes);
        if (start.unixSeconds() > end.unixSeconds()) return error.InvalidWorkoutTime;
        if (end.unixSeconds() > r.as_of.unixSeconds()) return error.FutureEvidence;
        if (w.exercises.len > remaining_exercises) return error.TooManyEntries;
        remaining_exercises -= w.exercises.len;
        sets.clearRetainingCapacity();
        for (w.exercises) |ex| {
            _ = try Id.parse(ex.exercise_id.bytes);
            if (ex.sets.len > remaining_sets) return error.TooManyEntries;
            remaining_sets -= ex.sets.len;
            for (ex.sets) |set| {
                // Recovery joins volume contributions back to the exact source set.
                const id = try Id.parse((set.id orelse return error.MissingSetId).bytes);
                if ((try sets.getOrPut(a, id.bytes)).found_existing) return error.DuplicateSet;
                if (set.actual_metrics.len > 32) return error.TooManyMetrics;
                _ = try Id.parse(set.kind.bytes);
                for (set.actual_metrics) |m| _ = try Id.parse(m.code.bytes);
                if (set.completed_at) |at| _ = try training.Timestamp.parse(at.bytes);
            }
        }
    }
}

pub const Row = *const Point;
pub const Result = struct { rows: []const Row, total: u32 };

const Entry = struct {
    index: u16,
    at: i64,

    fn less(points: []const Point, lhs: Entry, rhs: Entry) bool {
        if (lhs.at != rhs.at) return lhs.at < rhs.at;
        return std.mem.lessThan(u8, points[lhs.index].id.bytes, points[rhs.index].id.bytes);
    }
};

/// Rows borrow the original points and their nested evidence.
pub fn query(
    points: []const Point,
    window: windows.Window,
    pagination: windows.Page,
    output: []Row,
) !Result {
    if (!window.valid() or !pagination.valid()) return error.InvalidQuery;
    if (points.len > max_points) return error.TooManyEntries;
    var entries: [max_points]Entry = undefined;
    var n: usize = 0;
    for (points, 0..) |p, index| {
        _ = try Id.parse(p.id.bytes);
        const at = (try training.Timestamp.parse(p.readiness.as_of.bytes)).unixSeconds();
        if (!window.contains(at)) continue;
        const v = p.muscle_volume;
        const r = p.readiness;
        _ = try Id.parse(v.policy_id.bytes);
        _ = try Id.parse(r.policy_id.bytes);
        if (v.policy_version == 0 or r.policy_version == 0 or
            !r.source_volume_policy_id.eql(v.policy_id) or
            r.source_volume_policy_version != v.policy_version) return error.InvalidSnapshot;
        if (p.strength) |s| {
            if (s.version == 0 or s.evidence.len > capability.max_evidence) return error.InvalidSnapshot;
        }
        if (v.muscles.len > volume.max_muscles or v.contributions.len > volume.max_contributions or
            r.muscles.len > volume.max_muscles + recovery.max_observations or
            r.systemic.factors.len > recovery.max_factors) return error.InvalidSnapshot;
        for (r.muscles) |muscle| if (muscle.factors.len > recovery.max_factors) return error.InvalidSnapshot;
        entries[n] = .{ .index = @intCast(index), .at = at };
        n += 1;
    }
    std.mem.sort(Entry, entries[0..n], points, Entry.less);
    for (entries[0..n], 0..) |entry, i| {
        if (i > 0 and entry.at == entries[i - 1].at and
            points[entry.index].id.eql(points[entries[i - 1].index].id)) return error.DuplicateSnapshot;
    }
    const start = @min(n, pagination.offset);
    const count = @min(n - start, pagination.limit);
    if (output.len < count) return error.OutputLimitReached;
    for (entries[start..][0..count], 0..) |entry, i| output[i] = &points[entry.index];
    return .{ .rows = output[0..count], .total = @intCast(n) };
}

test "snapshots retain recorded policies and evidence across replay and pagination" {
    const at = try training.Timestamp.parse("2026-02-15T00:00:00Z");
    const bench = Id{ .bytes = "bench" };
    const pec = Id{ .bytes = "pec" };
    const set = training.CompletedSet{
        .id = .{ .bytes = "set-1" },
        .status = .completed,
        .kind = .{ .bytes = "working" },
        .actual_metrics = &.{
            .{ .code = .{ .bytes = "load" }, .value = .{ .value = .{ .mantissa = 100, .scale = 0 }, .unit = .kg } },
            .{ .code = .{ .bytes = "repetitions" }, .value = .{ .value = .{ .mantissa = 5, .scale = 0 }, .unit = .count } },
            .{ .code = .{ .bytes = "rir" }, .value = .{ .value = .{ .mantissa = 1, .scale = 0 }, .unit = .rir } },
        },
    };
    var request = Request{
        .id = .{ .bytes = "a" },
        .catalog = .{ .exercises = &.{.{
            .id = bench,
            .knowledge = .{ .loadingMode = .external_load },
            .muscle_contributions = &.{.{ .muscle_id = pec, .role = .primary }},
        }} },
        .history = .{ .workouts = &.{.{
            .started_at = at,
            .completed_at = at,
            .id = .{ .bytes = "workout" },
            .exercises = &.{.{ .exercise_id = bench, .sets = &.{set} }},
        }} },
        .as_of = at,
        .strength = .{ .exercise_id = bench, .target_reps = 5, .target_rir = 1 },
    };
    var historical = try recompute(std.testing.allocator, request);
    defer historical.deinit();
    var recorded = historical.point;
    recorded.origin = .recorded;
    request.id = .{ .bytes = "b" };
    request.volume_policy = .{ .id = .{ .bytes = "custom" }, .version = 2, .primary_credit = 500_000 };
    var replay = try recompute(std.testing.allocator, request);
    defer replay.deinit();
    try std.testing.expectEqual(1_000_000, recorded.muscle_volume.find(pec).?.completed_credit);
    try std.testing.expectEqual(500_000, replay.point.muscle_volume.find(pec).?.completed_credit);
    try std.testing.expectEqual(2, replay.point.readiness.source_volume_policy_version);
    try std.testing.expect(replay.point.muscle_volume.contributions[0].set_id.?.eql(set.id.?));
    try std.testing.expectEqual(120_000, (try replay.point.e1rmRange()).?.low_grams);
    try std.testing.expectEqualStrings("workout", replay.point.strength.?.evidence[0].source_id);

    const window = windows.Window{ .start = at.unixSeconds(), .end = at.unixSeconds() + 1 };
    const points = [_]Point{ replay.point, recorded };
    var output: [2]Row = undefined;
    const all = try query(&points, window, .{}, &output);
    try std.testing.expectEqual(.recorded, all.rows[0].origin);
    var single: [1]Row = undefined;
    const last = try query(&points, window, .{ .offset = 1, .limit = 1 }, &single);
    try std.testing.expectEqual(2, last.total);
    try std.testing.expect(last.rows[0].id.eql(all.rows[1].id));
    try std.testing.expectError(error.DuplicateSnapshot, query(&.{ recorded, recorded }, window, .{}, &output));
    var invalid = request;
    var workout = request.history.workouts[0];
    var repeated = [_]training.CompletedSet{ set, set };
    workout.exercises = &.{.{ .exercise_id = bench, .sets = &repeated }};
    invalid.history.workouts = &.{workout};
    try std.testing.expectError(error.DuplicateSet, recompute(std.testing.allocator, invalid));
    repeated[1].id = null;
    try std.testing.expectError(error.MissingSetId, recompute(std.testing.allocator, invalid));
    request.as_of = try training.Timestamp.parse("2026-02-14T00:00:00Z");
    try std.testing.expectError(error.FutureEvidence, recompute(std.testing.allocator, request));
}

test "snapshots bound points before access and exclude the end instant" {
    const at = try training.Timestamp.parse("2026-02-15T00:00:00Z");
    var empty = try recompute(std.testing.allocator, .{
        .id = .{ .bytes = "empty" },
        .as_of = at,
        .catalog = .{ .exercises = &.{} },
        .history = .{},
    });
    defer empty.deinit();
    try std.testing.expect(try empty.point.e1rmRange() == null);
    const points = try std.testing.allocator.alloc(Point, max_points + 1);
    defer std.testing.allocator.free(points);
    @memset(points, empty.point);
    const before = windows.Window{ .start = at.unixSeconds() - 1, .end = at.unixSeconds() };
    for ([_]usize{ max_points - 1, max_points }) |n| {
        try std.testing.expectEqual(0, (try query(points[0..n], before, .{}, &.{})).total);
    }
    try std.testing.expectError(error.TooManyEntries, query(points, before, .{}, &.{}));
    const now = windows.Window{ .start = before.end, .end = before.end + 1 };
    try std.testing.expectError(error.OutputLimitReached, query(points[0..1], now, .{}, &.{}));
    points[0].readiness.source_volume_policy_version += 1;
    try std.testing.expectError(error.InvalidSnapshot, query(points[0..1], now, .{}, &.{}));
}
