const std = @import("std");
const tracking = @import("caudex_tracking");

const scope: tracking.Scope = .{ .host_scope_key = .{ .bytes = "model-scope" } };

const Reference = struct {
    applied_workouts: usize = 0,
    replayed_commands: usize = 0,

    fn apply(self: *Reference, replay: bool) void {
        if (replay) self.replayed_commands += 1 else self.applied_workouts += 1;
    }
};

fn startCommand(index: u8) tracking.StartWorkoutCommand {
    return .{
        .metadata = .{
            .command_id = .{ .bytes = if (index == 0) "model-start-0" else "model-start-1" },
            .occurred_at = .{ .bytes = "2026-08-08T12:00:00Z" },
        },
        .scope = scope,
        .workout_id = .{ .bytes = if (index == 0) "model-workout-0" else "model-workout-1" },
        .started_at = .{ .bytes = "2026-08-08T12:00:00Z" },
    };
}

test "bounded reference model agrees with reducer for replay and revisions" {
    var reference = Reference{};
    var workouts: [2]tracking.Workout = undefined;
    var receipts: [2]tracking.StartReceipt = undefined;
    var count: usize = 0;
    var issues: [2]tracking.Issue = undefined;

    const first = startCommand(0);
    const applied = try tracking.startWorkout(.{}, first, &issues);
    try std.testing.expectEqual(tracking.CommandDisposition.applied, applied.accepted.disposition);
    reference.apply(false);
    workouts[count] = applied.accepted.workout;
    receipts[count] = .{ .command = first, .accepted = applied.accepted };
    count += 1;
    try std.testing.expectEqual(reference.applied_workouts, count);
    try std.testing.expectEqual(@as(u64, 1), workouts[0].revision);

    const replayed = try tracking.startWorkout(.{ .workouts = workouts[0..count], .start_receipts = receipts[0..count] }, first, &issues);
    try std.testing.expectEqual(tracking.CommandDisposition.replayed, replayed.accepted.disposition);
    reference.apply(true);
    try std.testing.expectEqual(@as(usize, 1), reference.applied_workouts);
    try std.testing.expectEqual(@as(usize, 1), reference.replayed_commands);
    try std.testing.expectEqual(@as(u64, 1), replayed.accepted.workout.revision);

    const second = startCommand(1);
    const second_result = try tracking.startWorkout(.{ .workouts = workouts[0..count] }, second, &issues);
    try std.testing.expectEqual(tracking.CommandDisposition.applied, second_result.accepted.disposition);
    reference.apply(false);
    try std.testing.expectEqual(@as(usize, 2), reference.applied_workouts);
    try std.testing.expectEqual(@as(u64, 1), second_result.accepted.workout.revision);
}

test "all five-step pause resume abandon and stale edit traces follow the lifecycle table" {
    const start = startCommand(0);
    var issues: [1]tracking.Issue = undefined;
    const initial = (try tracking.startWorkout(.{}, start, &issues)).accepted.workout;
    // Columns are pause, resume, abandon, and stale abandon. Null means rejection.
    const State = enum { active, paused, abandoned };
    const transitions = [3][4]?State{
        .{ .paused, null, .abandoned, null },
        .{ null, .active, .abandoned, null },
        .{ null, null, null, null },
    };
    const statuses = [_]tracking.WorkoutStatus{ .active, .paused, .abandoned };
    const ids = [_][]const u8{ "a", "b", "c", "d", "e" };
    for (0..1024) |trace| {
        var remaining = trace;
        var state: State = .active;
        var revision: u64 = 1;
        var current = initial;
        for (ids) |id| {
            const action = remaining % 4;
            remaining /= 4;
            const edit: tracking.SessionCommand = .{
                .scope = scope,
                .workout_id = start.workout_id,
                .expected_revision = if (action == 3) revision - 1 else revision,
                .metadata = .{ .command_id = .{ .bytes = id }, .occurred_at = start.started_at },
            };
            const command: tracking.Command = switch (action) {
                0 => .{ .pause_workout = edit },
                1 => .{ .resume_workout = edit },
                else => .{ .abandon_workout = edit },
            };
            const result = try tracking.applyCommand(.{ .workouts = &.{current} }, command, &.{}, &.{}, &issues);
            if (transitions[@intFromEnum(state)][action]) |next| {
                try std.testing.expect(result == .accepted);
                current = result.accepted.workout;
                state = next;
                revision += 1;
            } else {
                try std.testing.expect(result == .rejected);
                const expected = if (action == 3 and state != .abandoned) tracking.issue_codes.revision_conflict else tracking.issue_codes.workout_not_active;
                try std.testing.expectEqualStrings(expected, result.rejected.issues[0].code);
            }
            try std.testing.expectEqual(statuses[@intFromEnum(state)], current.status);
            try std.testing.expectEqual(revision, current.revision);
            try std.testing.expectEqual(state == .abandoned, current.completed_at != null);
        }
    }
}
