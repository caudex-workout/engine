//! Exercise-local estimates from explicit snapshots. No readiness adjustment or state writes.
const std = @import("std");
const training = @import("training.zig");
const profile = @import("athlete_profile.zig");
const canonical = @import("canonical.zig");
const knowledge = @import("exercise_knowledge.zig");
const eq = std.mem.eql;

pub const max_evidence = 4096;
pub const Transfer = struct { source_id: training.Id, percent: u8 };
pub const Request = struct {
    version: u32 = 1,
    exercise_id: training.Id,
    target_reps: u8,
    target_rir: u8,
    as_of: training.Timestamp,
    catalog: training.ExerciseCatalog,
    history: training.HistorySnapshot = .{},
    observations: []const profile.CapabilityObservation = &.{},
    transfer: ?Transfer = null,
    accept_reference: bool = false,
};
pub const Reason = enum {
    included,
    missing_effort,
    partial,
    failed,
    skipped,
    unsupported_kind,
    incompatible_load,
    invalid_metrics,
    unusual_reps,
    unrelated,
    same_session,
    outlier,
    future,
    expired,
};
pub const Evidence = struct {
    source_id: []const u8,
    exercise_id: ?[]const u8,
    exercise_index: ?u16 = null,
    set_index: ?u16 = null,
    age_days: u32,
    transferred: bool,
    e1rm_grams: ?u32 = null,
    weight: u32 = 0,
    reason: Reason,
};
pub const Calibration = struct {
    sets: u8 = 1,
    repetitions: u8 = 5,
    stop_at_rir: u8 = 3,
    requires_acceptance: bool = true,
};
pub const Estimate = struct {
    version: u32 = 1,
    exercise_id: training.Id,
    target_reps: u8,
    target_rir: u8,
    min_reps: u8 = 1,
    max_reps: u8,
    evidence: []const Evidence,
    confidence: enum { low, moderate, high } = .low,
    trend: enum { unknown, stable, rising, falling } = .unknown,
    stale: bool = false,
    newest_age_days: ?u32 = null,
    e1rm_grams: ?u32 = null,
    target_low_grams: ?u32 = null,
    target_high_grams: ?u32 = null,
    calibration: ?Calibration = null,
    reference_load: ?canonical.Measurement = null,
};

fn compatible(ex: training.Exercise) bool {
    if (ex.knowledge) |k| {
        if (k.loadingMode == .other or k.schemaVersion != 1) return false;
    }
    return knowledge.policyCompatibility(ex, .{ .family = .percentage }) != .incompatible;
}

fn related(a: training.Exercise, b: training.Exercise) bool {
    const x = a.knowledge orelse return false;
    const y = b.knowledge orelse return false;
    if (x.loadingMode != y.loadingMode or x.repetitionSemantics != y.repetitionSemantics or
        x.laterality != y.laterality) return false;
    if (x.familyId) |f| if (y.familyId) |g| {
        if (f.len > 0 and f.len <= 200 and eq(u8, f, g)) return true;
    };
    for ([_]training.Exercise{ a, b }, [_]training.Id{ b.id, a.id }) |ex, other| {
        const variants = knowledge.relationshipIds(ex, .variants);
        if (variants.len > 512) return false;
        for (variants) |id| if (eq(u8, id, other.bytes)) return true;
    }
    return eq(u8, x.relationships.variantOf orelse "", b.id.bytes) or
        eq(u8, y.relationships.variantOf orelse "", a.id.bytes);
}

fn divisor(d: training.Decimal) ?u128 {
    if (d.scale > training.Decimal.max_scale or d.mantissa < 0) return null;
    return std.math.pow(u128, 10, d.scale);
}

// At most an i64 mantissa times 100,000,000. Round once to the nearest gram.
pub fn grams(m: training.Measurement) ?u32 {
    const scale = divisor(m.value) orelse return null;
    const factor: u128 = switch (m.unit) {
        .g => 100000,
        .kg => 100000000,
        .lb => 45359237,
        else => return null,
    };
    const amount = (@as(u128, @intCast(m.value.mantissa)) * factor + scale * 50000) / (scale * 100000);
    return if (amount == 0 or amount > 10000000) null else @intCast(amount);
}

pub fn whole(m: training.Measurement) ?u32 {
    const scale = divisor(m.value) orelse return null;
    const n: u128 = @intCast(m.value.mantissa);
    return if (n % scale == 0) std.math.cast(u32, n / scale) else null;
}

fn include(e: *Evidence, mass: u32, quality: u32, request: Request) void {
    const percent: u64 = if (e.transferred) blk: {
        const transfer = request.transfer orelse {
            e.reason = .unrelated;
            return;
        };
        break :blk transfer.percent;
    } else 100;
    const mapped = (@as(u64, mass) * percent + 50) / 100;
    if (mapped == 0) {
        e.reason = .incompatible_load;
        return;
    }
    e.e1rm_grams = @intCast(mapped);
    const freshness: u32 = if (e.age_days <= 14) 4 else if (e.age_days <= 42) 2 else 1;
    e.weight = quality * freshness * @as(u32, if (e.transferred) 1 else 4);
}

/// Score one comparable set before session selection, aging and outlier filtering.
/// The caller supplies the exercise definition and bounded metrics from accepted history.
pub fn setEstimate(exercise: training.Exercise, set: training.CompletedSet) ?u32 {
    if (!compatible(exercise) or set.actual_metrics.len > 32) return null;
    var projection: Projection = .{};
    _ = project(&projection, set);
    return projection.grams;
}

const Projection = struct { grams: ?u32 = null, reps: u32 = 0, quality: u32 = 0 };

fn score(e: *Evidence, set: training.CompletedSet, request: Request) Reason {
    var projection: Projection = .{};
    const reason = project(&projection, set);
    const mass = projection.grams orelse return reason;
    const n = projection.reps;
    const proximity = 13 - @max(n, request.target_reps) + @min(n, request.target_reps);
    include(e, mass, projection.quality * proximity, request);
    return if (e.weight == 0) .incompatible_load else reason;
}

fn project(result: *Projection, set: training.CompletedSet) Reason {
    switch (set.status) {
        .failed => return .failed,
        .skipped => return .skipped,
        else => {},
    }
    const kind = set.kind.bytes;
    if (!eq(u8, kind, "working") and !eq(u8, kind, "top") and !eq(u8, kind, "backoff") and
        !eq(u8, kind, "amrap") and !eq(u8, kind, "test")) return .unsupported_kind;
    var load: ?u32 = null;
    var reps: ?u32 = null;
    var rir: ?u32 = null;
    for (set.actual_metrics) |m| {
        const code = m.code.bytes;
        if (eq(u8, code, "assistance")) return .incompatible_load;
        if (eq(u8, code, "load")) {
            if (load != null) return .invalid_metrics;
            load = grams(m.value) orelse return .incompatible_load;
        } else if (eq(u8, code, "repetitions")) {
            if (reps != null or m.value.unit != .count) return .invalid_metrics;
            reps = whole(m.value) orelse return .invalid_metrics;
        } else if (eq(u8, code, "rir") or eq(u8, code, "rpe")) {
            if (rir != null or !eq(u8, code, m.value.unit.code())) return .invalid_metrics;
            const effort = whole(m.value) orelse return .invalid_metrics;
            if (effort > 10) return .invalid_metrics;
            rir = if (m.value.unit == .rir) effort else 10 - effort;
            if (rir.? > 4) return .invalid_metrics;
        }
    }
    const n = reps orelse return .invalid_metrics;
    if (n == 0 or n > 12 or n + (rir orelse 0) > 12) return .unusual_reps;
    const mass = load orelse return .invalid_metrics;
    const effective = n + (rir orelse 0);
    const projected = if (effective == 1) mass else (mass * (30 + effective) + 15) / 30;
    const quality: u32 = if (set.status == .partial) 1 else if (rir == null) 2 else 4;
    result.* = .{ .grams = projected, .reps = n, .quality = quality };
    return if (set.status == .partial) .partial else if (rir == null) .missing_effort else .included;
}

fn base(request: Request, source: []const u8, exercise: ?[]const u8, time: training.Timestamp, allowed: bool) Evidence {
    const age = request.as_of.unixSeconds() - time.unixSeconds();
    const days: u32 = @intCast(@divTrunc(@max(age, 0), 86400));
    const id = exercise orelse "";
    const transfer = if (request.transfer) |t| eq(u8, t.source_id.bytes, id) else false;
    return .{
        .source_id = source,
        .exercise_id = exercise,
        .age_days = days,
        .transferred = transfer,
        .reason = if (!transfer and !eq(u8, id, request.exercise_id.bytes)) .unrelated else if (!allowed) .incompatible_load else if (age < 0) .future else if (days > 180) .expired else .included,
    };
}

fn collect(arena: std.mem.Allocator, r: Request, allowed: bool) ![]Evidence {
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    var rows: std.ArrayList(Evidence) = .empty;
    var entries: usize = 0;
    for (r.history.workouts) |w| {
        _ = try training.Id.parse(w.id.bytes);
        if ((try seen.getOrPut(arena, w.id.bytes)).found_existing) return error.DuplicateWorkout;
        const time = try training.Timestamp.parse(w.completed_at.bytes);
        const start = try training.Timestamp.parse(w.started_at.bytes);
        if (start.unixSeconds() > time.unixSeconds()) return error.InvalidWorkoutTime;
        if (w.exercises.len > max_evidence - entries) return error.TooManyEntries;
        entries += w.exercises.len;
        var best: ?usize = null;
        for (w.exercises, 0..) |ex, i| {
            _ = try training.Id.parse(ex.exercise_id.bytes);
            if (ex.sets.len > max_evidence - rows.items.len) return error.TooManyEntries;
            for (ex.sets, 0..) |set, j| {
                if (set.actual_metrics.len > 32) return error.TooManyMetrics;
                var e = base(r, w.id.bytes, ex.exercise_id.bytes, time, allowed);
                e.exercise_index = @intCast(i);
                e.set_index = @intCast(j);
                if (e.reason == .included) e.reason = score(&e, set, r);
                try rows.append(arena, e);
                if (e.weight == 0) continue;
                const index = rows.items.len - 1;
                if (best) |previous| {
                    const replace = e.weight > rows.items[previous].weight;
                    const dropped = &rows.items[if (replace) previous else index];
                    dropped.weight = 0;
                    dropped.reason = .same_session;
                    if (!replace) continue;
                }
                best = index;
            }
        }
    }
    seen.clearRetainingCapacity();
    if (r.observations.len > max_evidence - rows.items.len) return error.TooManyEntries;
    for (r.observations) |o| {
        _ = try training.Id.parse(o.id);
        if (o.exercise_id) |id| _ = try training.Id.parse(id);
        if ((try seen.getOrPut(arena, o.id)).found_existing) return error.DuplicateObservation;
        var e = base(r, o.id, o.exercise_id, try .parse(o.observed_at), allowed);
        if (e.reason == .included) {
            if (o.kind != .estimated_one_rep_max) {
                e.reason = if (o.kind == .assistance_capacity) .incompatible_load else .unsupported_kind;
            } else {
                const m = o.value orelse return error.InvalidObservation;
                if (m.amount.len > 40 or m.unit.len > 2) return error.InvalidObservation;
                const parsed = try @import("load_math.zig").parseMeasurement(.{ .amount = m.amount, .unit = m.unit });
                if (grams(parsed)) |g| include(&e, g, 24, r) else e.reason = .incompatible_load;
            }
        }
        try rows.append(arena, e);
    }
    return rows.items;
}

fn validate(r: Request) !bool {
    if (r.version != 1) return error.UnsupportedVersion;
    if (r.target_reps == 0 or r.target_reps > 12 or r.target_rir > 4 or
        r.target_reps + r.target_rir > 12) return error.InvalidTarget;
    if (r.catalog.exercises.len > 512 or r.history.workouts.len > 256 or
        r.observations.len > profile.max_items) return error.TooManyEntries;
    _ = try training.Timestamp.parse(r.as_of.bytes);
    _ = try training.Id.parse(r.exercise_id.bytes);
    for (r.catalog.exercises, 0..) |ex, i| {
        _ = try training.Id.parse(ex.id.bytes);
        for (r.catalog.exercises[0..i]) |other| if (ex.id.eql(other.id)) return error.DuplicateExercise;
    }
    const target = r.catalog.find(r.exercise_id) orelse return error.UnknownExercise;
    if (r.transfer) |t| {
        _ = try training.Id.parse(t.source_id.bytes);
        const source = r.catalog.find(t.source_id) orelse return error.InvalidTransfer;
        if (t.percent == 0 or t.percent > 200 or t.source_id.eql(r.exercise_id) or
            !compatible(source.*) or !compatible(target.*) or !related(source.*, target.*))
            return error.InvalidTransfer;
    }
    return compatible(target.*);
}

// Use an unweighted median before applying freshness so a single recent mistake
// cannot erase a cluster of older, consistent observations.
fn filter(arena: std.mem.Allocator, rows: []Evidence) !void {
    var values: std.ArrayList(u32) = .empty;
    for (rows) |e| if (e.weight != 0 and !e.transferred) {
        try values.append(arena, e.e1rm_grams orelse continue);
    };
    if (values.items.len < 3) {
        for (rows) |e| if (e.weight != 0 and e.transferred) {
            try values.append(arena, e.e1rm_grams orelse continue);
        };
    }
    const n = values.items.len;
    if (n < 3) return;
    std.mem.sort(u32, values.items, {}, std.sort.asc(u32));
    const median = (values.items[n / 2] + values.items[(n - 1) / 2]) / 2;
    for (rows) |*e| {
        if (e.weight == 0) continue;
        const value = e.e1rm_grams orelse continue;
        if (value * 5 < median * 4 or value * 5 > median * 6) {
            e.reason = .outlier;
            e.weight = 0;
        }
    }
}

const Average = struct {
    sum: u64 = 0,
    weight: u64 = 0,
    fn add(self: *Average, grams_value: u32, weight: u32) void {
        // At most 4096 terms of 28 million grams times 832.
        self.sum += @as(u64, grams_value) * weight;
        self.weight += weight;
    }
    fn mean(self: Average) u32 {
        return @intCast((self.sum + self.weight / 2) / self.weight);
    }
};

fn summarize(out: *Estimate) void {
    var total: Average = .{};
    var oldest: u32 = 0;
    var min: u32 = std.math.maxInt(u32);
    var max: u32 = 0;
    var reliable: usize = 0;
    var rejected = false;
    var fresh_direct = false;
    for (out.evidence) |e| {
        if (e.reason == .outlier or e.reason == .failed) rejected = true;
        if (e.weight == 0) continue;
        const value = e.e1rm_grams orelse continue;
        total.add(value, e.weight);
        oldest = @max(oldest, e.age_days);
        out.newest_age_days = @min(out.newest_age_days orelse e.age_days, e.age_days);
        min = @min(min, value);
        max = @max(max, value);
        if (!e.transferred and e.reason == .included and e.age_days <= 42 and e.set_index != null) {
            reliable += 1;
            if (e.age_days <= 14) fresh_direct = true;
        }
    }
    const newest = out.newest_age_days orelse return;
    out.stale = newest > 42;
    const mean = total.mean();
    out.e1rm_grams = mean;
    if (oldest != newest) {
        var early: Average = .{};
        var late: Average = .{};
        for (out.evidence) |e| {
            if (e.weight == 0) continue;
            const value = e.e1rm_grams orelse continue;
            if (e.age_days > (oldest + newest) / 2) early.add(value, e.weight) else late.add(value, e.weight);
        }
        const before = early.mean();
        const after = late.mean();
        out.trend = if (after * 100 > before * 103) .rising else if (after * 100 < before * 97) .falling else .stable;
    }
    const spread = max - min;
    if (reliable >= 2 and spread * 10 <= mean and !rejected)
        out.confidence = if (reliable >= 3 and fresh_direct and spread * 20 <= mean) .high else .moderate;
    const margin: u64 = switch (out.confidence) {
        .high => 5,
        .moderate => 10,
        .low => 20,
    };
    const effective = out.target_reps + out.target_rir;
    const denominator: u64 = if (effective == 1) 30 else 30 + effective;
    const low = @min(@as(u64, mean) * (100 - margin), @as(u64, min) * 100);
    const high = @max(@as(u64, mean) * (100 + margin), @as(u64, max) * 100);
    out.target_low_grams = @intCast(low * 30 / (100 * denominator));
    out.target_high_grams = @intCast((high * 30 + 100 * denominator - 1) / (100 * denominator));
}

/// Allocate scratch and results in a caller-owned arena. Source IDs borrow the request.
pub fn estimate(arena: std.mem.Allocator, request: Request) !Estimate {
    const allowed = try validate(request);
    const rows = try collect(arena, request, allowed);
    try filter(arena, rows);
    var out = Estimate{
        .exercise_id = request.exercise_id,
        .target_reps = request.target_reps,
        .target_rir = request.target_rir,
        .max_reps = 12 - request.target_rir,
        .evidence = rows,
    };
    summarize(&out);
    if (out.confidence == .low) {
        if (allowed) out.calibration = .{};
    } else if (request.accept_reference) {
        const mean = out.e1rm_grams orelse return out;
        var d = training.Decimal{ .mantissa = mean, .scale = 3 };
        while (d.scale > 0 and @mod(d.mantissa, 10) == 0) {
            d.mantissa = @divExact(d.mantissa, 10);
            d.scale -= 1;
        }
        var buf: [40]u8 = undefined;
        out.reference_load = .{ .amount = try arena.dupe(u8, try d.format(&buf)), .unit = "kg" };
    }
    return out;
}

test {
    _ = @import("capability_test.zig");
}
