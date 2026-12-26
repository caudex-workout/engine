//! Independent operations over borrowed host snapshots. Keep source values and
//! caller storage alive and immutable for the lifetime of any returned view.
const std = @import("std");
const caudex = @import("caudex");
const t = @import("caudex_tracking");
const protocol = @import("caudex_tracking_protocol");
const workflows = @import("root.zig");

pub const timer = t.timer;
pub const copySet = t.copy.prepare;
pub const convert = t.copy.convert;
pub const loading = caudex.load_math.inventory.solve;
pub const records = caudex.history.analytics.query;
pub const previous = caudex.history.lastCompletedExercise;
pub const startTemplate = workflows.instantiateTemplate;
pub const logSet = t.logSet;
pub const finish = t.endWorkout;
pub const completeForHistory = workflows.completeForHistory;

pub fn annotate(
    snapshot: t.LifecycleSnapshot,
    command: t.AnnotateCommand,
    exercises: []t.ExerciseMembership,
    issues: []t.Issue,
) t.DecisionError!t.CommandResult {
    return t.applyCommand(snapshot, .{ .annotate = command }, exercises, &.{}, issues);
}

pub fn savedWorkout(
    workouts: []const t.Workout,
    query: t.ReadWorkoutQuery,
) !t.ReadWorkoutResult {
    if (workouts.len > protocol.max_workouts) return error.SnapshotLimitExceeded;
    try validateScope(query.scope);
    _ = try t.Id.parse(query.workout_id.bytes);
    return t.readWorkout(.{ .workouts = workouts }, query);
}

/// Select from a host-scoped library. An edited template supersedes earlier
/// revisions only for future starts.
pub fn selectTemplate(
    templates: []const workflows.WorkoutTemplate,
    id: t.Id,
) !?workflows.WorkoutTemplate {
    if (templates.len > max_templates) return error.SnapshotLimitExceeded;
    _ = try t.Id.parse(id.bytes);
    var selected: ?workflows.WorkoutTemplate = null;
    for (templates) |template| {
        if (!template.id.eql(id)) continue;
        if (selected == null or template.revision > selected.?.revision) selected = template;
    }
    return selected;
}

pub const max_templates = 10_000;
pub const max_aliases = 128;

/// Match managed ID, name or alias prefixes, ordered by ID regardless of input
/// order. Output must be disjoint from the supplied catalog.
pub fn searchExercises(
    snapshot: t.CatalogSnapshot,
    query: t.SearchExercisesQuery,
    output: []t.ManagedExercise,
) !t.SearchExercisesResult {
    if (snapshot.exercises.len > protocol.max_catalog_entries) return error.SnapshotLimitExceeded;
    if (query.max_results == 0 or query.max_results > 100 or query.text.len == 0 or
        query.text.len > 200 or !std.unicode.utf8ValidateSlice(query.text) or
        t.Id.parse(query.host_scope_key.bytes) catch null == null)
        return .{ .rejected = .{
            .code = t.issue_codes.catalog_invalid_query,
            .category = .validation,
            .severity = .@"error",
            .message = "Supply a host scope, 1–200 bytes of search text and a limit of 1–100.",
        } };
    if (output.len < query.max_results) return error.OutputBufferTooSmall;
    var count: usize = 0;
    for (snapshot.exercises) |entry| {
        if (!entry.host_scope_key.eql(query.host_scope_key) or
            (!query.include_archived and entry.availability == .archived)) continue;
        const exercise = entry.exercise;
        _ = try t.Id.parse(exercise.id);
        if (exercise.aliases.len > max_aliases) return error.SnapshotLimitExceeded;
        if (!matches(exercise, query.text)) continue;
        // Keep only the lowest requested IDs. The result limit bounds shifts.
        var pos = count;
        while (pos > 0 and std.mem.lessThan(u8, exercise.id, output[pos - 1].exercise.id)) pos -= 1;
        if (pos == query.max_results) continue;
        count = @min(count + 1, query.max_results);
        std.mem.copyBackwards(t.ManagedExercise, output[pos + 1 .. count], output[pos .. count - 1]);
        output[pos] = entry;
    }
    return .{ .found = output[0..count] };
}

fn matches(exercise: t.canonical.Exercise, text: []const u8) bool {
    if (std.ascii.startsWithIgnoreCase(exercise.id, text) or
        std.ascii.startsWithIgnoreCase(exercise.name orelse "", text)) return true;
    for (exercise.aliases) |alias| if (std.ascii.startsWithIgnoreCase(alias, text)) return true;
    return false;
}

/// Same whole-second recency and ID tie break as history.lastCompletedExercise.
/// Return the tracked source so membership IDs, side and annotations survive.
pub fn lastPerformance(
    workouts: []const t.Workout,
    query: t.LastPerformanceQuery,
) !t.LastPerformanceResult {
    if (workouts.len > protocol.max_workouts) return error.SnapshotLimitExceeded;
    try validateScope(query.scope);
    _ = try t.Id.parse(query.exercise_id.bytes);
    var latest: ?t.Workout = null;
    for (workouts) |workout| {
        if (workout.status != .completed or !t.scopesEqual(workout.scope, query.scope)) continue;
        if (workout.exercises.len > t.max_exercises_per_workout) return error.SnapshotLimitExceeded;
        for (workout.exercises) |member| {
            if (!member.exercise_id.eql(query.exercise_id)) continue;
            _ = try t.Id.parse(workout.id.bytes);
            const completed = workout.completed_at orelse return error.InvalidTimestamp;
            const time = (try t.Timestamp.parse(completed.bytes)).unixSeconds();
            if (latest) |prior| {
                const seconds = (prior.completed_at orelse return error.InvalidTimestamp).unixSeconds();
                if (time < seconds or (time == seconds and
                    !std.mem.lessThan(u8, workout.id.bytes, prior.id.bytes))) break;
            }
            latest = workout;
            break;
        }
    }
    if (latest) |workout| return .{ .found = workout };
    return .{ .not_found = .{
        .code = t.issue_codes.workout_not_found,
        .category = .not_found,
        .severity = .@"error",
        .message = "No completed performance matched the exercise.",
    } };
}

fn validateScope(scope: t.Scope) !void {
    _ = try t.Id.parse(scope.host_scope_key.bytes);
    if (scope.athlete_id) |athlete| _ = try t.Id.parse(athlete.bytes);
}
