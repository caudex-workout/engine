//! Read-only projections over one accepted, corrected history snapshot.
const std = @import("std");
const t = @import("training.zig");
const capability = @import("capability.zig");
const bounds = @import("analytics_window.zig");
pub const Window = bounds.Window;
pub const Page = bounds.Page;
pub const occurrences = @import("analytics_occurrences.zig");
pub const snapshots = @import("analytics_snapshots.zig");
pub const max_entries = capability.max_evidence;

pub const Request = struct {
    history: t.HistorySnapshot,
    exercise: t.Exercise,
    window: Window,
    benchmark_reps: u32 = 1,
    /// Only sets with this exact assistance are comparable. Null selects unassisted work.
    assistance_grams: ?u32 = null,
};

pub const Source = struct {
    workout_id: []const u8,
    exercise_index: u16,
    set_index: u16,
    set_id: ?[]const u8,
    seconds: i64,
};

pub const Row = struct {
    source: Source,
    reps: u32,
    load_grams: ?u32,
    volume_gram_reps: ?u64,
    e1rm_grams: ?u32,
    rpe_tenths: ?u8,
    rir_tenths: ?u8,
    target_met: ?bool,

    fn before(_: void, a: Row, b: Row) bool {
        const x = a.source;
        const y = b.source;
        if (x.seconds != y.seconds) return x.seconds < y.seconds;
        const order = std.mem.order(u8, x.workout_id, y.workout_id);
        if (order != .eq) return order == .lt;
        if (x.exercise_index != y.exercise_index) return x.exercise_index < y.exercise_index;
        return x.set_index < y.set_index;
    }
};

pub const Velocity = struct {
    first: Row,
    last: Row,
    delta_grams: i64,
    elapsed_seconds: u64,
};

pub const Summary = struct {
    version: u32 = 1,
    capability_version: u32 = 1,
    exercise_id: []const u8,
    assistance_grams: ?u32,
    benchmark_reps: u32,
    window: Window,
    sets: u32 = 0,
    exposures: u32 = 0,
    loaded_sets: u32 = 0,
    total_reps: u64 = 0,
    total_gram_reps: u64 = 0,
    best_load: ?Row = null,
    best_reps: ?Row = null,
    best_volume: ?Row = null,
    benchmark: ?Row = null,
    e1rm_low: ?Row = null,
    e1rm_high: ?Row = null,
    estimate_exposures: u32 = 0,
    confidence: enum { unavailable, low, moderate, high } = .unavailable,
    velocity: ?Velocity = null,
    rpe: [101]u32 = @splat(0),
    rir: [101]u32 = @splat(0),
    targets: u32 = 0,
    targets_met: u32 = 0,

    pub fn weeklyFrequency(self: Summary) struct { numerator: u64, denominator: u64 } {
        return .{ .numerator = @as(u64, self.exposures) * 604800, .denominator = self.window.duration() };
    }

    fn add(self: *Summary, row: Row) void {
        self.sets += 1;
        self.total_reps += row.reps;
        if (self.best_reps == null or row.reps > self.best_reps.?.reps) self.best_reps = row;
        if (row.load_grams) |load| {
            self.loaded_sets += 1;
            self.total_gram_reps += row.volume_gram_reps.?;
            if (self.best_load == null or load > self.best_load.?.load_grams.?) self.best_load = row;
            if (self.best_volume == null or row.volume_gram_reps.? > self.best_volume.?.volume_gram_reps.?)
                self.best_volume = row;
            if (row.reps == self.benchmark_reps and
                (self.benchmark == null or load > self.benchmark.?.load_grams.?)) self.benchmark = row;
        }
        if (row.e1rm_grams) |mass| {
            if (self.e1rm_low == null or mass < self.e1rm_low.?.e1rm_grams.?) self.e1rm_low = row;
            if (self.e1rm_high == null or mass > self.e1rm_high.?.e1rm_grams.?) self.e1rm_high = row;
        }
        if (row.rpe_tenths) |n| self.rpe[n] += 1;
        if (row.rir_tenths) |n| self.rir[n] += 1;
        if (row.target_met) |met| {
            self.targets += 1;
            self.targets_met += @intFromBool(met);
        }
    }
};

const Metrics = struct {
    reps: ?u32 = null,
    load: ?u32 = null,
    assistance: ?u32 = null,
    rpe: ?u8 = null,
    rir: ?u8 = null,

    fn parse(metrics: []const t.Metric) !Metrics {
        if (metrics.len > 32) return error.TooManyMetrics;
        var result = Metrics{};
        for (metrics) |m| {
            const code = (try t.Id.parse(m.code.bytes)).bytes;
            const value = m.value;
            if (std.mem.eql(u8, code, "repetitions")) {
                if (result.reps != null or value.unit != .count) return error.InvalidMetric;
                result.reps = capability.whole(value) orelse return error.InvalidMetric;
                if (result.reps.? > 1000000) return error.InvalidMetric;
            } else if (std.mem.eql(u8, code, "load") or std.mem.eql(u8, code, "assistance")) {
                const field = if (std.mem.eql(u8, code, "load")) &result.load else &result.assistance;
                if (field.* != null) return error.InvalidMetric;
                field.* = if (value.value.mantissa == 0 and value.value.scale <= t.Decimal.max_scale and
                    value.unit.dimension() == .mass) 0 else capability.grams(value) orelse return error.InvalidMetric;
            } else if (std.mem.eql(u8, code, "rpe") or std.mem.eql(u8, code, "rir")) {
                const field = if (std.mem.eql(u8, code, "rpe")) &result.rpe else &result.rir;
                if (field.* != null or !std.mem.eql(u8, code, value.unit.code())) return error.InvalidMetric;
                const d = value.value;
                if (d.mantissa < 0 or d.scale > t.Decimal.max_scale) return error.InvalidMetric;
                const scale = std.math.pow(u128, 10, d.scale);
                const n = @as(u128, @intCast(d.mantissa)) * 10;
                if (n % scale != 0 or n / scale > 100) return error.InvalidMetric;
                field.* = @intCast(n / scale);
            }
        }
        return result;
    }

    fn meets(self: Metrics, target: Metrics) ?bool {
        if (target.reps == null and target.load == null and target.assistance == null) return null;
        if (target.load != null and self.load == null or
            target.assistance != null and self.assistance == null) return null;
        return self.reps.? >= (target.reps orelse 0) and
            (self.load orelse 0) >= (target.load orelse 0) and
            (self.assistance orelse 0) <= (target.assistance orelse std.math.maxInt(u32));
    }
};

fn collect(arena: std.mem.Allocator, r: Request) ![]Row {
    if (!r.window.valid() or r.benchmark_reps == 0 or r.benchmark_reps > 1000000)
        return error.InvalidQuery;
    _ = try t.Id.parse(r.exercise.id.bytes);
    if (r.assistance_grams) |g| {
        if (g > 10000000) return error.InvalidQuery;
    }
    if (r.history.workouts.len > max_entries) return error.TooManyEntries;
    // 4,096 sets × 10,000,000 grams × 1,000,000 reps fits u64.
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    var rows: std.ArrayList(Row) = .empty;
    var exercises: usize = 0;
    var sets: usize = 0;
    for (r.history.workouts) |w| {
        _ = try t.Id.parse(w.id.bytes);
        if ((try seen.getOrPut(arena, w.id.bytes)).found_existing) return error.DuplicateWorkout;
        const end = try t.Timestamp.parse(w.completed_at.bytes);
        const seconds = end.unixSeconds();
        if (end.before(try t.Timestamp.parse(w.started_at.bytes)))
            return error.InvalidWorkoutTime;
        if (w.exercises.len > max_entries - exercises) return error.TooManyEntries;
        exercises += w.exercises.len;
        for (w.exercises, 0..) |ex, i| {
            if (ex.sets.len > max_entries - sets) return error.TooManyEntries;
            sets += ex.sets.len;
            if (!r.window.contains(seconds) or !(try t.Id.parse(ex.exercise_id.bytes)).eql(r.exercise.id)) continue;
            for (ex.sets, 0..) |set, j| {
                if (set.status != .completed) continue;
                const kind = (try t.Id.parse(set.kind.bytes)).bytes;
                if (!std.mem.eql(u8, kind, "working") and !std.mem.eql(u8, kind, "top") and
                    !std.mem.eql(u8, kind, "backoff") and !std.mem.eql(u8, kind, "amrap") and
                    !std.mem.eql(u8, kind, "test")) continue;
                const m = try Metrics.parse(set.actual_metrics);
                const reps = m.reps orelse continue;
                if (reps == 0 or m.assistance != r.assistance_grams) continue;
                const target = try Metrics.parse(set.target_metrics);
                try rows.append(arena, .{
                    .source = .{
                        .workout_id = w.id.bytes,
                        .seconds = seconds,
                        .exercise_index = @intCast(i),
                        .set_index = @intCast(j),
                        .set_id = if (set.id) |id| (try t.Id.parse(id.bytes)).bytes else null,
                    },
                    .reps = reps,
                    .load_grams = m.load,
                    .volume_gram_reps = if (m.load) |g| @as(u64, g) * reps else null,
                    .e1rm_grams = capability.setEstimate(r.exercise, set),
                    .rpe_tenths = m.rpe,
                    .rir_tenths = m.rir,
                    .target_met = m.meets(target),
                });
            }
        }
    }
    std.mem.sort(Row, rows.items, {}, Row.before);
    return rows.items;
}

fn summarize(r: Request, rows: []const Row) Summary {
    var result = Summary{
        .exercise_id = r.exercise.id.bytes,
        .window = r.window,
        .benchmark_reps = r.benchmark_reps,
        .assistance_grams = r.assistance_grams,
    };
    const Peak = struct { row: Row, grams: u32 };
    var first: ?Peak = null;
    var i: usize = 0;
    while (i < rows.len) {
        const id = rows[i].source.workout_id;
        result.exposures += 1;
        var peak: ?Peak = null;
        while (i < rows.len and std.mem.eql(u8, rows[i].source.workout_id, id)) : (i += 1) {
            const row = rows[i];
            result.add(row);
            if (row.e1rm_grams) |mass| {
                if (peak) |previous| if (mass <= previous.grams) continue;
                peak = .{ .row = row, .grams = mass };
            }
        }
        const last = peak orelse continue;
        result.estimate_exposures += 1;
        const initial = first orelse {
            first = last;
            continue;
        };
        const elapsed = last.row.source.seconds - initial.row.source.seconds;
        if (elapsed > 0) result.velocity = .{
            .first = initial.row,
            .last = last.row,
            .delta_grams = @as(i64, last.grams) - initial.grams,
            .elapsed_seconds = @intCast(elapsed),
        };
    }
    result.confidence = switch (result.estimate_exposures) {
        0 => .unavailable,
        1 => .low,
        2...3 => .moderate,
        else => .high,
    };
    return result;
}

pub const Result = struct { summary: Summary, rows: []const Row };

/// Scratch is released on return. Output IDs borrow the accepted snapshot.
pub fn query(allocator: std.mem.Allocator, r: Request, page: Page, out: []Row) !Result {
    if (!page.valid()) return error.InvalidPage;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const rows = try collect(arena.allocator(), r);
    const start = @min(page.offset, rows.len);
    const count = @min(page.limit, rows.len - start);
    if (out.len < count) return error.OutputLimitReached;
    @memcpy(out[0..count], rows[start..][0..count]);
    return .{ .summary = summarize(r, rows), .rows = out[0..count] };
}

pub const Comparison = struct { baseline: Summary, current: Summary };

pub fn compare(allocator: std.mem.Allocator, r: Request, current: Window) !Comparison {
    if (!current.valid()) return error.InvalidQuery;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const baseline = summarize(r, try collect(arena.allocator(), r));
    _ = arena.reset(.free_all);
    var next = r;
    next.window = current;
    return .{ .baseline = baseline, .current = summarize(next, try collect(arena.allocator(), next)) };
}

test {
    _ = occurrences;
    _ = snapshots;
    _ = @import("analytics_test.zig");
}
