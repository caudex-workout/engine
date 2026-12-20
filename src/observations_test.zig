const std = @import("std");
const t = std.testing;
const o = @import("observations.zig");
const p = @import("primitives.zig");
const recovery = @import("recovery.zig");
const profile = @import("athlete_profile.zig");
const athlete = p.Id{ .bytes = "athlete" };
const at = p.Timestamp{ .bytes = "2026-08-01T12:00:00Z" };
const later = p.Timestamp{ .bytes = "2026-08-01T13:00:00Z" };
const policy = recovery.Policy.firstParty();
const kg = p.Measurement{ .unit = .kg, .value = .{ .mantissa = 45359237, .scale = 6 } };
const weight = o.Report{
    .athlete_id = athlete,
    .id = .{ .bytes = "scale" },
    .observed_at = at,
    .source = .device_supplied,
    .value = .{ .bodyweight = kg },
    .valid_for_seconds = 7200,
};

test "as-of weight, equivalent units, corrections and absent mass" {
    var rows: [4]o.Decision = undefined;
    var correction = weight;
    correction.revision = 2;
    correction.observed_at = later;
    correction.applies_from = at;
    correction.value.bodyweight.value = .{ .mantissa = 50, .scale = 0 };
    var pounds = weight;
    pounds.id.bytes = "other";
    pounds.value.bodyweight = .{ .unit = .lb, .value = .{ .mantissa = 100, .scale = 0 } };
    const before = try o.project(athlete, at, policy, &.{ correction, pounds, weight }, &rows, &.{});
    try t.expectEqual(45359, before.bodyweight_grams.?);
    try t.expectEqual(.future, rows[0].reason);
    try t.expectEqual(.duplicate, rows[2].reason);
    try t.expectEqual(90718, (try before.totalGrams(.{ .added = kg })).?);
    try t.expectEqual(0, (try before.totalGrams(.{ .assistance = kg })).?);
    const after = try o.project(athlete, later, policy, &.{ weight, correction }, &rows, &.{});
    try t.expectEqual(50000, after.bodyweight_grams.?);
    try t.expectEqual(.superseded, rows[1].reason);
    const absent = try o.project(athlete, at, policy, &.{}, &rows, &.{});
    try t.expectEqual(null, try absent.totalGrams(.unloaded));
    try t.expectError(error.InvalidRevision, o.project(athlete, at, policy, &.{ weight, weight }, &rows, &.{}));
    try t.expectError(error.WrongAthlete, o.project(.{ .bytes = "other" }, at, policy, &.{weight}, &rows, &.{}));
}

test "conflicting sleep counts once, soreness expires, restrictions survive high readiness" {
    var context = try profile.resolve(t.allocator, .{ .id = athlete.bytes, .restrictions = &.{.{ .id = "avoid", .target_kind = .exercise, .target_id = "squat" }} }, .{}, .{ .readiness = &.{
        .{ .id = "ready", .dimension = .overall, .subject_id = "chest", .value = 10, .scale_maximum = 10, .observed_at = at.bytes },
        .{ .id = "sore", .dimension = .soreness, .subject_id = "quad", .value = 10, .scale_maximum = 10, .observed_at = at.bytes },
    } }, .{});
    defer context.deinit();
    var ready = try o.Report.fromContext(athlete, context.value.readiness[0], 7200);
    ready.confidence = .high;
    var sore = try o.Report.fromContext(athlete, context.value.readiness[1], 3599);
    sore.confidence = .high;
    var device = try o.Report.fromCanonical(athlete, .{ .id = "device", .dimension = .sleep_quality, .value = 10, .scaleMaximum = 10, .observedAt = at.bytes, .provenance = .device_supplied }, 7200);
    device.confidence = .high;
    var manual = try o.Report.fromCanonical(athlete, .{ .id = "manual", .dimension = .sleep_quality, .value = 0, .scaleMaximum = 10, .observedAt = at.bytes }, 7200);
    manual.confidence = .high;
    var rows: [4]o.Decision = undefined;
    var output: [4]recovery.Observation = undefined;
    const local = try o.project(athlete, at, policy, &.{sore}, &rows, &output);
    try t.expectEqualStrings("quad", local.observations[0].subject.muscle.bytes);
    for ([_][4]o.Report{ .{ ready, sore, manual, device }, .{ device, manual, sore, ready } }) |reports| {
        const projection = try o.project(athlete, later, policy, &reports, &rows, &output);
        try t.expectEqual(2, projection.observations.len);
        try t.expectEqual(.very_low, output[0].level);
        try t.expect(rows[0].conflicting);
        try t.expect(output[0].uncertain);
        try t.expectEqual(.low, rows[0].confidence);
        try t.expectEqual(.expired, rows[2].reason);
        try t.expectEqual(.conflict, rows[3].reason);
        var state = try recovery.evaluate(t.allocator, .{
            .as_of = later,
            .catalog = .{ .exercises = &.{} },
            .history = .{},
            .volume_state = .{ .policy_id = @import("volume.zig").CreditPolicy.firstParty().id, .policy_version = 1, .scope = .all_history, .muscles = &.{}, .contributions = &.{} },
            .observations = projection.observations,
        });
        defer state.deinit();
        const pair = @import("adaptation.zig").fromRecovery(state.state, .{ .bytes = "quad" });
        try t.expectEqual(.low, pair.systemic.confidence);
        try t.expectEqual(800_000, pair.systemic.readiness.?);
        try t.expectEqual(.highly_ready, state.state.find(.{ .bytes = "chest" }).?.status);
        try t.expectEqual(null, pair.local.readiness);
        try t.expectEqual(1, context.value.restrictions.len);
    }
}

test "unsupported evidence remains inspectable and projection is bounded" {
    var body = weight;
    body.value = .{ .body_fat = .{ .basis_points = 0, .method = .{ .bytes = "impedance" } } };
    var rows: [1]o.Decision = undefined;
    const result = try o.project(athlete, at, policy, &.{body}, &rows, &.{});
    try t.expectEqual(.unsupported, rows[0].reason);
    try t.expectEqualStrings("impedance", rows[0].report.value.body_fat.method.bytes);
    try t.expectEqual(0, result.observations.len);
    try t.expectError(error.OutputTooSmall, o.project(athlete, at, policy, &.{body}, &.{}, &.{}));
    try t.expectError(error.TooManyReports, o.project(athlete, at, policy, &(.{body} ** (o.max_reports + 1)), &rows, &.{}));
}

test "a pending correction replaces once and expiry never restores the predecessor" {
    var original = try o.Report.fromCanonical(athlete, .{ .id = "sleep", .dimension = .sleep_quality, .value = 4, .scaleMaximum = 4, .observedAt = at.bytes }, 7200);
    original.confidence = .high;
    var correction = original;
    correction.revision = 2;
    correction.applies_from = later;
    correction.valid_for_seconds = 1;
    correction.value.readiness.value = 0;
    var rows: [2]o.Decision = undefined;
    var output: [1]recovery.Observation = undefined;
    const reports = [_]o.Report{ correction, original };
    _ = try o.project(athlete, at, policy, &reports, &rows, &output);
    try t.expectEqual(.pending, rows[0].reason);
    try t.expectEqual(.very_high, output[0].level);
    _ = try o.project(athlete, later, policy, &reports, &rows, &output);
    try t.expectEqual(.superseded, rows[1].reason);
    try t.expectEqual(.very_low, output[0].level);
    try t.expect(!output[0].uncertain);
    const expired = try o.project(athlete, try .parse("2026-08-01T13:00:02Z"), policy, &reports, &rows, &output);
    try t.expectEqual(0, expired.observations.len);
    try t.expectEqual(.expired, rows[0].reason);
    try t.expectEqual(.superseded, rows[1].reason);
    correction.value.readiness.scaleMaximum = 0;
    try t.expectError(error.InvalidReport, o.project(athlete, later, policy, &.{correction}, &rows, &output));
}
