const std = @import("std");
const testing = std.testing;
const a = @import("history.zig").activity;
const snapshots = @import("analytics_snapshots.zig");
const p = @import("primitives.zig");

const start = p.Timestamp{ .bytes = "2026-08-22T11:00:00Z" };
const end = p.Timestamp{ .bytes = "2026-08-22T12:00:00Z" };
const costs = a.Costs{ .easy = 0, .moderate = 50000, .hard = 100000 };
const practice = a.Report{
    .source = .manual,
    .source_id = .{ .bytes = "coach" },
    .report_id = .{ .bytes = "1" },
    .revision = 1,
    .event = .{
        .activity_id = .{ .bytes = "practice" },
        .kind = .practice,
        .start = start,
        .end = end,
        .actual = .{ .seconds = 2700 },
        .intensity = .hard,
    },
};

fn request(reports: []const a.Report) snapshots.Request {
    return .{
        .id = .{ .bytes = "replay" },
        .as_of = end,
        .catalog = .{ .exercises = &.{} },
        .history = .{},
        .external = .{
            .reports = reports,
            .conditioning = true,
            .scheduling = true,
            .systemic = costs,
        },
    };
}

fn window() a.Window {
    return .{ .start = start.unixSeconds(), .end = end.unixSeconds() + 1 };
}

test "linked tracked ride owns both device reports and uncertain overlap remains inspectable" {
    var ride = practice;
    ride.source = .wearable;
    ride.source_id = try .parse("a");
    const ride_event = if (ride.event) |*value| value else return error.TestExpectedNonNull;
    ride_event.kind = .ride;
    ride_event.activity_id = try .parse("ride");
    ride_event.actual.watts = 200;
    var imported = ride;
    imported.source = .imported;
    imported.source_id = try .parse("b");
    var rows: [3]a.Decision = undefined;
    var reports = [_]a.Report{ practice, imported, ride };
    var r = request(&reports);
    _ = try a.project(r.external, window(), &rows);
    try testing.expectEqual(200, rows[0].history.?.watts.?);
    try testing.expectEqual(.duplicate, rows[1].reason);
    try testing.expectEqual(.ambiguous_overlap, rows[2].reason);
    try testing.expect(rows[2].related == &reports[2]);
    var once = try snapshots.recompute(testing.allocator, r);
    defer once.deinit();
    try testing.expectEqual(costs.hard, once.point.readiness.systemic.recent_training_stress);

    const workout = try p.Id.parse("tracked");
    if (reports[1].event) |*value| value.workout_id = workout else return error.TestExpectedNonNull;
    std.mem.reverse(a.Report, &reports);
    r.conditioning = &.{.{ .workout_id = workout, .observed_at = end, .joules = 540000 }};
    _ = try a.project(r.external, window(), &rows);
    try testing.expectEqual(.linked_workout, rows[0].reason);
    try testing.expectEqual(.linked_workout, rows[1].reason);
    try testing.expectEqual(.ambiguous_overlap, rows[2].reason);
    for (rows) |row| try testing.expect(row.history == null and row.demand == null);
    var linked = try snapshots.recompute(testing.allocator, r);
    defer linked.deinit();
    try testing.expectEqual(540000, linked.point.readiness.systemic.recent_training_stress);
    try testing.expectEqual(1, linked.point.readiness.systemic.factors.len);
}

test "manual practice is traceable, independent of duration and never muscle credit" {
    var r = request(&.{practice});
    var point = try snapshots.recompute(testing.allocator, r);
    defer point.deinit();
    const state = point.point.readiness;
    try testing.expectEqual(900000, state.systemic.readiness.?);
    try testing.expectEqual(.low, state.systemic.confidence);
    try testing.expectEqual(0, state.muscles.len);
    try testing.expectEqual(0, point.point.muscle_volume.contributions.len);
    const factor = state.systemic.factors[0];
    try testing.expectEqual(.external_activity, factor.code);
    try testing.expect(factor.activity_report == &r.external.reports[0]);
    var sparse = practice;
    if (sparse.event) |*value| value.intensity = null else return error.TestExpectedNonNull;
    r.external.reports = &.{sparse};
    var rows: [1]a.Decision = undefined;
    const result = try a.project(r.external, window(), &rows);
    try testing.expectEqual(.unknown_intensity, rows[0].demand_reason);
    try testing.expectEqual(2700, rows[0].history.?.seconds);
    try testing.expectEqual(.occupied, result.availability(.available));
    try testing.expectEqual(.illness, result.availability(.illness));
    var unknown = try snapshots.recompute(testing.allocator, r);
    defer unknown.deinit();
    try testing.expectEqual(.unknown, unknown.point.readiness.systemic.status);
    r.external = .{ .reports = &.{practice} };
    var disabled = try snapshots.recompute(testing.allocator, r);
    defer disabled.deinit();
    r.external = .{};
    var empty = try snapshots.recompute(testing.allocator, r);
    defer empty.deinit();
    try testing.expectEqualDeep(empty.point.readiness, disabled.point.readiness);
}

test "latest revision wins before filtering, including retractions and half-open boundaries" {
    var correction = practice;
    correction.revision = 2;
    const corrected_event = if (correction.event) |*value| value else return error.TestExpectedNonNull;
    corrected_event.end = try .parse("2026-08-22T13:00:00Z");
    var reports = [_]a.Report{ correction, practice };
    var r = request(&reports);
    var rows: [2]a.Decision = undefined;
    _ = try a.project(r.external, window(), &rows);
    try testing.expectEqual(.superseded, rows[1].reason);
    try testing.expect(rows[0].occupied and rows[0].history == null);
    var before = try snapshots.recompute(testing.allocator, r);
    defer before.deinit();
    try testing.expectEqual(.unknown, before.point.readiness.systemic.status);
    r.as_of = corrected_event.end;
    const boundary = r.as_of.unixSeconds();
    _ = try a.project(r.external, .{ .start = boundary, .end = boundary + 1 }, &rows);
    try testing.expect(!rows[0].occupied and rows[0].history != null);
    var after = try snapshots.recompute(testing.allocator, r);
    defer after.deinit();
    try testing.expectEqual(costs.hard, after.point.readiness.systemic.fatigue.?);
    reports[0].revision = 3;
    reports[0].event = null;
    _ = try a.project(r.external, window(), &rows);
    try testing.expectEqual(.retracted, rows[0].reason);
    var removed = try snapshots.recompute(testing.allocator, r);
    defer removed.deinit();
    try testing.expectEqual(.unknown, removed.point.readiness.systemic.status);
}

test "bounded reports reject invalid evidence and ambiguous revisions" {
    var rows: [2]a.Decision = undefined;
    const too_many: [a.max_reports + 1]a.Report = undefined;
    try testing.expectError(error.TooManyReports, a.project(.{ .reports = &too_many }, window(), &rows));
    const input = request(&.{ practice, practice }).external;
    try testing.expectError(error.OutputTooSmall, a.project(input, window(), rows[0..1]));
    try testing.expectError(error.DuplicateRevision, a.project(input, window(), &rows));
    var bad = practice;
    if (bad.event) |*value| value.actual.seconds = 3601 else return error.TestExpectedNonNull;
    try testing.expectError(error.InvalidSpan, a.project(request(&.{bad}).external, window(), &rows));
    var filtered = request(&.{practice}).external;
    filtered.minimum_confidence = .moderate;
    _ = try a.project(filtered, window(), &rows);
    try testing.expectEqual(.below_confidence, rows[0].reason);
}

test "conflicting live links fail and a retracted link no longer suppresses its peer" {
    var reports = [_]a.Report{ practice, practice };
    reports[1].source_id = try .parse("watch");
    if (reports[0].event) |*value| value.workout_id = try .parse("one") else return error.TestExpectedNonNull;
    if (reports[1].event) |*value| value.workout_id = try .parse("two") else return error.TestExpectedNonNull;
    const input = request(&reports).external;
    var rows: [2]a.Decision = undefined;
    try testing.expectError(error.ConflictingLinks, a.project(input, window(), &rows));
    if (reports[1].event) |*value| value.workout_id = null else return error.TestExpectedNonNull;
    reports[0].event = null;
    reports[0].revision += 1;
    _ = try a.project(input, window(), &rows);
    try testing.expectEqual(costs.hard, rows[1].demand.?);
}

test "systemic-only policy decays from completion and expires outside the evidence window" {
    var r = request(&.{practice});
    r.external.conditioning = false;
    r.external.scheduling = false;
    r.as_of = try .parse("2026-08-23T12:00:00Z");
    r.recovery_policy.evidence_window_seconds = 86400;
    var half = try snapshots.recompute(testing.allocator, r);
    defer half.deinit();
    try testing.expectEqual(50000, half.point.readiness.systemic.fatigue.?);
    r.as_of = try .parse("2026-08-23T12:00:01Z");
    var expired = try snapshots.recompute(testing.allocator, r);
    defer expired.deinit();
    try testing.expectEqual(.unknown, expired.point.readiness.systemic.status);
}
