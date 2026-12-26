const std = @import("std");
const t = std.testing;
const c = @import("conditioning.zig");
const d = @import("programs/definition.zig");
const life = @import("programs/lifecycle.zig");
const execution = @import("execution.zig");

const intervals: c.Prescription = .{
    .repetitions = 4,
    .work = .{ .seconds = 240 },
    .recovery = .{ .seconds = 180 },
};

test "recovery only between efforts and bounded expansion" {
    var buf: [c.max_phases]c.Phase = undefined;
    var options = c.Options{ .prescription = intervals };
    const plan = try c.schedule(null, .{}, null, options, &buf);
    try t.expectEqual(1500, plan.total_seconds);
    try t.expectEqual(7, plan.phases.len);
    options.prescription.warmup = .{ .seconds = 300 };
    options.prescription.cooldown = .{ .seconds = 120 };
    const full = try c.schedule(null, .{}, null, options, &buf);
    try t.expectEqual(1920, full.total_seconds);
    try t.expectEqual(.warmup, buf[0].kind);
    try t.expectEqual(.work, buf[7].kind);
    try t.expectEqual(.cooldown, buf[8].kind);
    for ([_]u8{ 63, 64 }) |n| {
        options.prescription.repetitions = n;
        try t.expectEqual(2 * n + 1, (try options.prescription.expand(&buf)).len);
    }
    try t.expectError(error.OutputTooSmall, options.prescription.expand(buf[0..128]));
    for ([_]u8{ 0, 1, 65 }) |n| {
        options.prescription.repetitions = n;
        try t.expectError(error.InvalidIntervals, options.prescription.expand(&buf));
    }
    options.prescription = intervals;
    options.prescription.recovery = null;
    try t.expectError(error.InvalidIntervals, options.prescription.expand(&buf));
}

test "steady ride resolves without a strength lane and protects priority work under a cap" {
    const ride = try @import("primitives.zig").Id.parse("ride");
    var options: c.Options = .{ .prescription = .{ .work = .{ .seconds = 1200 } }, .priority_lift = try .parse("squat") };
    var roles = [_]d.Role{.{ .id = ride, .name = "Ride", .items = &.{}, .conditioning = options }};
    const program: d.ProgramDefinition = .{
        .id = try .parse("base"),
        .version = 1,
        .display_name = "Base",
        .fingerprint = "ride-v1",
        .blocks = &.{.{ .id = try .parse("block"), .name = "Block", .length = .manual, .schedule = .{ .rotation = .{ .role_ids = &.{ride} } }, .roles = &roles }},
    };
    const instance: life.ProgramInstance = .{ .id = try .parse("one"), .athlete_id = try .parse("a"), .definition = d.reference(program), .lifecycle = .active };
    var id: [200]u8 = undefined;
    var buf: [1]c.Phase = undefined;
    const resolved = try life.resolvePlannedSession(&id, &.{}, program, instance, life.initialState(instance), null);
    const steady = try c.scheduleRole(resolved, .{ .hard_maximum_minutes = 20 }, null, &buf);
    try t.expect(steady.conflict == null);
    try t.expect(steady.occurrence_id.?.eql(resolved.occurrence.id));
    if (roles[0].conditioning) |*value| value.prescription.work.seconds = 0 else return error.TestExpectedNonNull;
    var issues: [4]d.Issue = undefined;
    try t.expectEqualStrings("program.role.invalid_conditioning", (try d.validate(program, &issues))[0].code);
    roles[0].conditioning = null;
    try t.expect((try d.validate(program, &issues)).len > 0);
    var strength = try execution.build(t.allocator, .{ .exercises = &.{.{
        .exerciseId = "squat",
        .sets = &.{.{ .kind = "working", .targetMetrics = &.{} }},
    }} }, .{ .exercises = &.{.{ .active_seconds = 60 }} });
    defer strength.deinit();
    const mixed = try c.schedule(null, .{ .hard_maximum_minutes = 20 }, strength.plan, options, &buf);
    try t.expectEqual(1260, mixed.conflict.?.time_budget.required_seconds);
    try t.expectEqual(60, mixed.conditioning_start_seconds);
    options.priority_lift = try .parse("press");
    const first = try c.schedule(null, .{ .hard_maximum_minutes = 21 }, strength.plan, options, &buf);
    try t.expect(first.conflict == null);
    try t.expectEqual(1200, first.strength_start_seconds);
    var capped = try execution.build(t.allocator, strength.plan.source, .{
        .exercises = &.{.{ .active_seconds = 60 }},
        .budget_seconds = 60,
    });
    defer capped.deinit();
    const tight = try c.schedule(null, .{ .hard_maximum_minutes = 30 }, capped.plan, options, &buf);
    try t.expectEqual(60, tight.conflict.?.time_budget.available_seconds);
    try t.expectEqual(1260, tight.conflict.?.time_budget.required_seconds);
    const off = try c.schedule(null, .{}, strength.plan, null, &.{});
    try t.expectEqual(60, off.total_seconds);
    try t.expectEqual(0, off.phases.len);
    try t.expectEqualDeep(strength.plan, off.strength.?);
}

test "partial work uses measured values only and pace comparisons are exact" {
    var buf: [1]c.Assessment = undefined;
    const phases = [_]c.Phase{.{ .kind = .work, .target = .{
        .seconds = 240,
        .meters = 1000,
        .watts = 200,
        .seconds_per_km = 240,
        .zone = .{ .min_bpm = 130, .max_bpm = 155 },
    } }};
    var actual = c.Actual{ .seconds = 90, .meters = 0 };
    try t.expectEqual(null, actual.pace());
    const partial = try c.evaluate(&phases, &.{.{ .status = .partial, .actual = actual }}, &buf);
    try t.expectEqual(90, partial.actual_seconds);
    try t.expectEqual(1, partial.partial_efforts);
    try t.expectEqual(0, partial.measured_joules);
    try t.expectEqual(.unknown, buf[0].zone);
    try t.expectEqual(.unknown, buf[0].pace);
    try t.expectEqual(.missed, buf[0].distance);
    actual = .{ .seconds = 240, .meters = 999, .bpm = 155, .watts = 201 };
    try t.expectEqual(240, actual.pace().?);
    const done = try c.evaluate(&phases, &.{.{ .status = .completed, .actual = actual }}, &buf);
    try t.expectEqual(.missed, buf[0].pace);
    try t.expectEqual(.met, buf[0].zone);
    try t.expectEqual(.met, buf[0].power);
    try t.expectEqual(48240, done.evidence(try .parse("ride"), try .parse("2026-10-01T10:00:00Z")).?.joules);
    try t.expectError(error.InvalidLog, c.evaluate(&phases, &.{.{ .status = .open, .actual = actual }}, &buf));
    try t.expectError(error.InvalidLog, c.evaluate(&phases, &.{.{ .status = .partial }}, &buf));
}
