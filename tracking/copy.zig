//! Borrowed set drafts and display conversions. The source measurement remains
//! authoritative for logging, history, and equipment resolution.
const std = @import("std");
const caudex = @import("caudex");
const t = @import("root.zig");
const Unit = caudex.primitives.Unit;
const Dimension = t.canonical.TrackingDimension;

pub const max_dimensions = 32;
pub const LoadScope = @FieldType(Dimension, "scope");

/// Display-only conversion, rounding half away from zero at the requested scale.
pub fn convert(value: t.Measurement, unit: Unit, scale: u8) !t.Measurement {
    if (value.unit.dimension() != unit.dimension()) return error.IncompatibleUnit;
    if (value.value.scale > t.Decimal.max_scale or scale > t.Decimal.max_scale)
        return error.InvalidScale;

    // i64 magnitudes times at most 10^8, and denominators at most 10^26.
    // Emit fractional digits one at a time to avoid overflowing a scaled numerator.
    const numerator = @as(u128, @abs(value.value.mantissa)) * factor(value.unit);
    const denominator = std.math.pow(u128, 10, value.value.scale) * factor(unit);
    var amount = numerator / denominator;
    var remainder = numerator % denominator;
    for (0..scale) |_| {
        if (amount > std.math.maxInt(u64)) return error.Overflow;
        remainder *= 10;
        amount = amount * 10 + remainder / denominator;
        remainder %= denominator;
    }
    if (remainder * 2 >= denominator) amount += 1;
    const signed: i128 = @intCast(amount);
    const result = if (value.value.mantissa < 0) -signed else signed;
    return .{ .unit = unit, .value = .{
        .mantissa = std.math.cast(i64, result) orelse return error.Overflow,
        .scale = scale,
    } };
}

fn factor(unit: Unit) u128 {
    return switch (unit) {
        // Hundred-thousandths of a gram, millimeters, or seconds.
        .g => 100_000,
        .kg => 100_000_000,
        .lb => 45_359_237,
        .m => 1000,
        .km => 1_000_000,
        .mi => 1_609_344,
        .min => 60,
        else => 1,
    };
}

pub const Draft = struct {
    exercise_id: t.Id,
    set: t.TrackedSet,
    /// Side is a hint for the next completion. Open sets have no actual effort.
    side: ?t.Side,
    load_scope: ?LoadScope,
    display_load: ?t.Measurement,

    /// Apply through tracking.applyCommand for revision and workout-wide ID checks.
    pub fn addCommand(
        self: Draft,
        workout: t.Workout,
        membership_id: t.Id,
        metadata: t.CommandMetadata,
        anchor: t.SetAnchor,
    ) !t.AddSetCommand {
        if (workout.exercises.len > t.max_exercises_per_workout) return error.TooManyExercises;
        for (workout.exercises) |member| {
            if (!member.id.eql(membership_id)) continue;
            if (!member.exercise_id.eql(self.exercise_id)) return error.ExerciseMismatch;
            return .{
                .metadata = metadata,
                .scope = workout.scope,
                .workout_id = workout.id,
                .expected_revision = workout.revision,
                .membership_id = membership_id,
                .set_id = self.set.id,
                .kind = self.set.kind,
                .target_metrics = self.set.target_metrics,
                .anchor = anchor,
            };
        }
        return error.MembershipNotFound;
    }
};

/// Copies actuals when available, otherwise targets, as exact borrowed targets.
/// The host supplies the fresh identity. Only the display load changes units.
pub fn prepare(
    exercise: t.canonical.Exercise,
    source: t.ExerciseMembership,
    set_id: t.Id,
    new_set_id: t.Id,
    preferences: caudex.athlete_profile.UnitPreferences,
) !Draft {
    const exercise_id = try t.Id.parse(exercise.id);
    if (!exercise_id.eql(source.exercise_id)) return error.ExerciseMismatch;
    _ = try t.Id.parse(set_id.bytes);
    _ = try t.Id.parse(new_set_id.bytes);
    if (source.sets.len > t.max_sets_per_exercise) return error.TooManySets;
    var found: ?t.TrackedSet = null;
    for (source.sets) |set| {
        if (set.id.eql(new_set_id)) return error.SetIdConflict;
        if (set.id.eql(set_id)) found = set;
    }
    const selected = found orelse return error.SetNotFound;
    _ = try t.Id.parse(selected.kind.bytes);
    const metrics = if (selected.actual_metrics.len != 0)
        selected.actual_metrics
    else
        selected.target_metrics;
    if (!t.validMetrics(metrics)) return error.InvalidMetrics;

    var scope: ?LoadScope = null;
    if (exercise.knowledge) |knowledge| {
        if (knowledge.schemaVersion != 1) return error.UnsupportedKnowledgeVersion;
        if (knowledge.trackingDimensions.len > max_dimensions) return error.TooManyDimensions;
        for (knowledge.trackingDimensions) |dimension| {
            if (!std.mem.eql(u8, dimension.metricCode, t.metric_codes.load)) continue;
            if (scope != null) return error.AmbiguousLoad;
            scope = dimension.scope;
        }
    }
    var display: ?t.Measurement = null;
    for (metrics) |metric| {
        if (!std.mem.eql(u8, metric.code.bytes, t.metric_codes.load)) continue;
        if (display != null) return error.AmbiguousLoad;
        const unit: Unit = if (preferences.load) |choice| switch (choice) {
            .kilograms => .kg,
            .pounds => .lb,
        } else metric.value.unit;
        display = if (unit == metric.value.unit) metric.value else try convert(metric.value, unit, 3);
    }
    return .{
        .exercise_id = exercise_id,
        .set = .{ .id = new_set_id, .kind = selected.kind, .target_metrics = metrics },
        .side = if (selected.effort) |effort| effort.side else null,
        .load_scope = scope,
        .display_load = display,
    };
}

test "copy unilateral work into an open set without changing per-hand mass" {
    const exercise = t.canonical.Exercise{ .id = "curl", .knowledge = .{
        .laterality = .unilateral,
        .trackingDimensions = &.{.{ .metricCode = "load", .scope = .per_hand }},
    } };
    const old = try t.Id.parse("old");
    const fresh = try t.Id.parse("fresh");
    const metrics = [_]t.Metric{
        .{ .code = try .parse("load"), .value = .{ .unit = .kg, .value = try .parse("10") } },
        .{ .code = try .parse("repetitions"), .value = .{ .unit = .count, .value = try .parse("8") } },
    };
    const member = t.ExerciseMembership{
        .id = try .parse("movement"),
        .exercise_id = try .parse("curl"),
        .annotations = .{ .notes = "private" },
        .sets = &.{.{
            .id = old,
            .kind = try .parse("working"),
            .actual_metrics = &metrics,
            .status = .completed,
            .recorded_at = try .parse("2026-01-01T00:00:00Z"),
            .effort = .{ .side = .left, .segments = &.{.{ .actual_metrics = &metrics }} },
            .group = .{ .id = try .parse("other"), .kind = .circuit },
        }},
    };
    const draft = try prepare(exercise, member, old, fresh, .{ .load = .pounds });
    try std.testing.expectEqual(.per_hand, draft.load_scope.?);
    try std.testing.expectEqual(.left, draft.side.?);
    try std.testing.expectEqual(.lb, draft.display_load.?.unit);
    try std.testing.expectEqual(try t.Decimal.parse("22.046"), draft.display_load.?.value);
    try std.testing.expectEqualDeep(t.TrackedSet{
        .id = fresh,
        .kind = try .parse("working"),
        .target_metrics = &metrics,
    }, draft.set);
    try std.testing.expectError(error.SetIdConflict, prepare(exercise, member, old, old, .{}));
    const at = try t.Timestamp.parse("2026-01-02T00:00:00Z");
    const workout = t.Workout{
        .scope = .{ .host_scope_key = try .parse("host") },
        .id = try .parse("new-workout"),
        .status = .active,
        .started_at = at,
        .revision = 1,
        .exercises = &.{.{ .id = member.id, .exercise_id = member.exercise_id }},
    };
    const add = try draft.addCommand(workout, member.id, .{
        .command_id = try .parse("add"),
        .occurred_at = at,
    }, .end);
    var members: [1]t.ExerciseMembership = undefined;
    var sets: [1]t.TrackedSet = undefined;
    var issues: [1]t.Issue = undefined;
    const result = try t.applyCommand(.{ .workouts = &.{workout} }, .{ .add_set = add }, &members, &sets, &issues);
    const copied = result.accepted.workout.exercises[0];
    try std.testing.expect(copied.annotations == null);
    try std.testing.expectEqualDeep(draft.set, copied.sets[0]);
}

test "copy open per-side targets without doubling or converting the stored load" {
    const exercise = t.canonical.Exercise{ .id = "press", .knowledge = .{
        .trackingDimensions = &.{.{ .metricCode = "load", .scope = .per_side }},
    } };
    const old = try t.Id.parse("old");
    const member = t.ExerciseMembership{
        .id = try .parse("movement"),
        .exercise_id = try .parse("press"),
        .sets = &.{.{
            .id = old,
            .kind = try .parse("working"),
            .target_metrics = &.{.{
                .code = try .parse("load"),
                .value = .{ .unit = .lb, .value = try .parse("100") },
            }},
        }},
    };
    const draft = try prepare(exercise, member, old, try .parse("new"), .{ .load = .kilograms });
    try std.testing.expectEqual(.per_side, draft.load_scope.?);
    try std.testing.expectEqual(try t.Decimal.parse("45.359"), draft.display_load.?.value);
    try std.testing.expectEqualDeep(member.sets[0].target_metrics, draft.set.target_metrics);
}

test "display conversion rounds once and rejects overflow and unrelated dimensions" {
    const pound = t.Measurement{ .unit = .lb, .value = try .parse("1") };
    try std.testing.expectEqual(try t.Decimal.parse("453.59237"), (try convert(pound, .g, 5)).value);
    try std.testing.expectError(error.IncompatibleUnit, convert(pound, .km, 2));
    try std.testing.expectError(error.InvalidScale, convert(pound, .kg, 19));
    const huge = t.Measurement{ .unit = .kg, .value = try .parse("9223372036854775807") };
    try std.testing.expectError(error.Overflow, convert(huge, .g, 18));
    const mile = t.Measurement{ .unit = .mi, .value = try .parse("1") };
    try std.testing.expectEqual(try t.Decimal.parse("1609.344"), (try convert(mile, .m, 3)).value);
    const seconds = t.Measurement{ .unit = .s, .value = try .parse("30") };
    try std.testing.expectEqual(try t.Decimal.parse("1"), (try convert(seconds, .min, 0)).value);
}

test "copy checks knowledge version, dimension bounds and ambiguous load scope" {
    const old = try t.Id.parse("old");
    const fresh = try t.Id.parse("fresh");
    const member = t.ExerciseMembership{
        .id = try .parse("member"),
        .exercise_id = try .parse("curl"),
        .sets = &.{.{ .id = old, .kind = try .parse("working") }},
    };
    var exercise = t.canonical.Exercise{ .id = "curl", .knowledge = .{ .schemaVersion = 2 } };
    try std.testing.expectError(error.UnsupportedKnowledgeVersion, prepare(exercise, member, old, fresh, .{}));
    var dimensions: [max_dimensions + 1]Dimension = undefined;
    inline for (0..dimensions.len) |i| {
        dimensions[i] = .{ .metricCode = std.fmt.comptimePrint("metric-{d}", .{i}) };
    }
    for (max_dimensions - 1..max_dimensions + 1) |n| {
        exercise.knowledge = .{ .trackingDimensions = dimensions[0..n] };
        _ = try prepare(exercise, member, old, fresh, .{});
    }
    exercise.knowledge = .{ .trackingDimensions = &dimensions };
    try std.testing.expectError(error.TooManyDimensions, prepare(exercise, member, old, fresh, .{}));
    exercise.knowledge = .{ .trackingDimensions = &.{
        .{ .metricCode = "load", .scope = .per_hand },
        .{ .metricCode = "load", .scope = .total },
    } };
    try std.testing.expectError(error.AmbiguousLoad, prepare(exercise, member, old, fresh, .{}));
}
