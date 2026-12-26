const std = @import("std");
const testing = std.testing;
const p = @import("plateaus.zig");
const Id = @import("../primitives.zig").Id;
const analytics = @import("../analytics.zig");

fn id(comptime bytes: []const u8) Id {
    return Id.parse(bytes) catch unreachable;
}

// Five reps at RPE 9 give a v1 capability estimate of 120% of external load.
fn row(comptime n: u32, kg: u32, met: bool) analytics.Row {
    return .{
        .source = .{
            .workout_id = std.fmt.comptimePrint("workout-{d}", .{n}),
            .seconds = n * 86400,
            .exercise_index = 0,
            .set_index = 0,
            .set_id = null,
        },
        .reps = 5,
        .load_grams = kg * 1000,
        .volume_gram_reps = kg * 5000,
        .e1rm_grams = kg * 1200,
        .rpe_tenths = 90,
        .rir_tenths = null,
        .target_met = met,
    };
}

fn observation(comptime n: u32, kg: u32, met: bool) p.Observation {
    return .{
        .revision = n,
        .row = row(n, kg, met),
        .technique = id("paused"),
        .equipment = id("barbell"),
    };
}

const misses = [_]p.Observation{
    observation(1, 100, true),
    observation(2, 100, false),
    observation(3, 100, false),
};
const decline = [_]p.Observation{
    observation(1, 100, true),
    observation(2, 95, true),
    observation(3, 94, true),
};
const improving = [_]p.Observation{
    observation(1, 90, true),
    observation(2, 95, true),
    observation(3, 100, true),
};
fn lift(comptime name: []const u8, observations: []const p.Observation) p.Lift {
    return .{
        .exercise_id = id(name),
        .observations = observations,
        .adherence = .{ .numerator = 3, .denominator = 3 },
    };
}
fn request(lifts: []const p.Lift) p.Request {
    return .{ .instance_id = id("run"), .revision = 3, .lifts = lifts };
}
fn offers(report: *const p.Report, action: p.Action) bool {
    return std.mem.indexOfScalar(p.Action, report.ranked(), action) != null;
}

test "one bad workout and intentional maintenance do not establish persistence" {
    var observations = improving;
    observations[2] = observation(3, 75, false);
    const input = request(&.{lift("bench", &observations)});
    var findings: [1]p.Finding = undefined;
    try testing.expectEqual(0, (try p.evaluate(input, &findings)).count);
    observations = misses;
    for (&observations) |*o| o.phase = .maintenance;
    try testing.expectEqual(0, (try p.evaluate(input, &findings)).count);
    try testing.expectEqual(.maintenance, findings[0].reason);
    observations[2].phase = .deload;
    try testing.expectEqual(0, (try p.evaluate(input, &findings)).count);
    try testing.expectEqual(.deload, findings[0].reason);
}

test "comparable misses are local, traceable and respect fixed continuity" {
    var observations = misses;
    observations[1].row.rpe_tenths = null;
    observations[1].row.rir_tenths = 10;
    var lifts = [_]p.Lift{ lift("bench", &observations), lift("row", &improving) };
    const input = request(&lifts);
    var findings: [2]p.Finding = undefined;
    const report = try p.evaluate(input, &findings);
    try testing.expect(!report.systemic);
    try testing.expect(report.exercise_id.?.eql(id("bench")));
    try testing.expectEqual(.improving, findings[1].reason);
    try testing.expectEqual(.persistent, findings[0].reason);
    try testing.expectEqual(2, findings[0].misses);
    try testing.expectEqual(0, findings[0].declines);
    try testing.expectEqualDeep(misses[0].row.source, findings[0].baseline.?);
    try testing.expectEqualDeep(misses[2].row.source, findings[0].latest.?);
    try testing.expect(offers(&report, .hold));
    try testing.expect(!offers(&report, .swap_or_rotate));
    try testing.expectError(error.InvalidChoice, report.recordAccepted(.swap_or_rotate));
    lifts[0].continuity = .dynamic;
    const dynamic = try p.evaluate(input, &findings);
    try testing.expect(offers(&dynamic, .swap_or_rotate));
    for (dynamic.ranked(), 0..) |option, i| {
        try testing.expect(std.mem.indexOfScalar(p.Action, dynamic.ranked()[0..i], option) == null);
    }
}

test "two equivalent-effort declines and reliable fatigue produce one program review" {
    var input = request(&.{ lift("bench", &decline), lift("row", &decline) });
    var findings: [2]p.Finding = undefined;
    input.systemic = .{ .readiness = 300_000, .confidence = .low };
    try testing.expect(!(try p.evaluate(input, &findings)).systemic);
    input.systemic.confidence = .moderate;
    const report = try p.evaluate(input, &findings);
    try testing.expect(report.systemic);
    try testing.expectEqual(null, report.exercise_id);
    try testing.expectEqual(2, findings[0].declines);
    try testing.expectEqual(0, findings[0].misses);
    try testing.expectEqual(.consider_deload, report.ranked()[0]);
    try testing.expect(!offers(&report, .swap_or_rotate));
    try testing.expect(!offers(&report, .switch_progression));
    input.accepted = try report.recordAccepted(.consider_deload);
    try testing.expectEqual(0, (try p.evaluate(input, &findings)).count);
}

test "accepted intervention consumes prior misses and fresh healthy sessions resolve it" {
    const history = misses ++ [_]p.Observation{
        observation(4, 95, true), observation(5, 100, true), observation(6, 105, true),
    };
    var lifts = [_]p.Lift{lift("bench", history[0..3])};
    var input = request(&lifts);
    var findings: [1]p.Finding = undefined;
    const report = try p.evaluate(input, &findings);
    input.accepted = try report.recordAccepted(.hold);
    try testing.expectEqual(3, input.accepted.?.through_revision);
    for (3..6) |n| {
        input.revision = n;
        lifts[0].observations = history[0..n];
        try testing.expectEqual(0, (try p.evaluate(input, &findings)).count);
    }
    input.revision = 6;
    lifts[0].observations = &history;
    try testing.expectEqual(0, (try p.evaluate(input, &findings)).count);
    try testing.expectEqual(.resolved, findings[0].reason);
    try testing.expectEqualDeep(history[3].row.source, findings[0].baseline.?);
}

test "workload, fatigue and configured load jumps rank different interventions" {
    var observations = decline;
    var lifts = [_]p.Lift{lift("bench", &observations)};
    const input = request(&lifts);
    var findings: [1]p.Finding = undefined;
    try testing.expectEqual(.reduce_load, (try p.evaluate(input, &findings)).ranked()[0]);
    for (observations[1..]) |*o| {
        o.row.target_met = false;
        o.step = .{ .increment_grams = 5001, .load_grams = 100000 };
    }
    try testing.expectEqual(.switch_progression, (try p.evaluate(input, &findings)).ranked()[0]);
    try testing.expect(findings[0].excessive_step);
    for (observations[1..]) |*o| {
        if (o.step) |*value| value.increment_grams = 5000 else return error.TestExpectedNonNull;
        o.workload = .{ .completed = 12000, .ceiling = 10000 };
    }
    try testing.expectEqual(.reduce_volume, (try p.evaluate(input, &findings)).ranked()[0]);
    try testing.expect(findings[0].excessive_workload);
    try testing.expect(!findings[0].excessive_step);
    observations = decline;
    lifts[0].local = .{ .readiness = 300_000, .confidence = .high };
    try testing.expectEqual(.reduce_volume, (try p.evaluate(input, &findings)).ranked()[0]);
    try testing.expect(findings[0].local_fatigue);
}

test "incomparable contexts and low adherence explain apparent stalls" {
    var observations = misses;
    var lifts = [_]p.Lift{lift("bench", &observations)};
    const input = request(&lifts);
    var findings: [1]p.Finding = undefined;
    for ([_]p.Reason{
        .changed_equipment, .changed_technique, .changed_assistance, .incomparable_effort,
    }) |reason| {
        observations = misses;
        switch (reason) {
            .changed_equipment => observations[2].equipment = id("machine"),
            .changed_technique => observations[2].technique = id("touch-and-go"),
            .changed_assistance => observations[2].assistance_grams = 0,
            .incomparable_effort => observations[2].row.rpe_tenths = 80,
            else => unreachable,
        }
        const report = try p.evaluate(input, &findings);
        try testing.expectEqual(reason, findings[0].reason);
        try testing.expect(!offers(&report, .reduce_load));
    }
    observations = misses;
    lifts[0].adherence = .{ .numerator = 2, .denominator = 3 };
    try testing.expectEqual(0, (try p.evaluate(input, &findings)).count);
    try testing.expectEqual(.low_adherence, findings[0].reason);
    lifts[0].adherence = null;
    try testing.expectEqual(0, (try p.evaluate(input, &findings)).count);
    try testing.expectEqual(.unknown_adherence, findings[0].reason);
}

test "unavailable estimates allow benchmark review without inventing a decline" {
    var observations = improving;
    for (&observations) |*o| o.row.e1rm_grams = null;
    const input = request(&.{lift("bench", &observations)});
    var findings: [1]p.Finding = undefined;
    const report = try p.evaluate(input, &findings);
    try testing.expectEqual(.insufficient_capability, findings[0].reason);
    try testing.expectEqualSlices(p.Action, &.{.request_benchmark}, report.ranked());
    for (observations[1..]) |*o| o.row.target_met = false;
    try testing.expectEqual(.hold, (try p.evaluate(input, &findings)).ranked()[0]);
    try testing.expectEqual(0, findings[0].declines);
}

test "reject malformed evidence, unsupported policy, duplicate lifts and short storage" {
    var observations = misses;
    const bench = lift("bench", &observations);
    var input = request(&.{bench});
    var findings: [2]p.Finding = undefined;
    try testing.expectError(error.OutputLimitReached, p.evaluate(input, findings[0..0]));
    try testing.expectError(error.InvalidEvidence, p.evaluate(request(&.{ bench, bench }), &findings));
    input.policy.version = 2;
    try testing.expectError(error.InvalidPolicy, p.evaluate(input, &findings));
    input.policy = .{ .persistence = 1 };
    try testing.expectError(error.InvalidPolicy, p.evaluate(input, &findings));
    input.policy = .{};
    observations[1].row.source.workout_id = observations[0].row.source.workout_id;
    try testing.expectError(error.InvalidEvidence, p.evaluate(input, &findings));
    observations = misses;
    observations[2].revision = 4;
    try testing.expectError(error.InvalidEvidence, p.evaluate(input, &findings));
    observations[2].revision = 2;
    try testing.expectError(error.InvalidEvidence, p.evaluate(input, &findings));
    observations = misses;
    observations[2].row.rpe_tenths = 101;
    try testing.expectError(error.InvalidEvidence, p.evaluate(input, &findings));
}

test "bounded observations and lift collections accept capacity and reject one more" {
    var observations: [p.max_observations + 1]p.Observation = undefined;
    inline for (&observations, 1..) |*o, n| o.* = observation(n, 100, true);
    var lifts: [p.max_lifts + 1]p.Lift = undefined;
    inline for (&lifts, 0..) |*l, n| {
        l.* = lift(std.fmt.comptimePrint("lift-{d}", .{n}), observations[0..p.max_observations]);
    }
    var input = request(lifts[0..p.max_lifts]);
    input.revision = observations.len;
    var findings: [p.max_lifts + 1]p.Finding = undefined;
    try testing.expectEqual(p.max_lifts, (try p.evaluate(input, &findings)).findings.len);
    input.lifts = &lifts;
    try testing.expectError(error.TooMuchEvidence, p.evaluate(input, &findings));
    input.lifts = lifts[0..1];
    lifts[0].observations = &observations;
    try testing.expectError(error.TooMuchEvidence, p.evaluate(input, &findings));
}

test "longer cooldown delays reassessment and an ongoing problem can recur" {
    const history = misses ++ [_]p.Observation{
        observation(4, 95, true),  observation(5, 95, false),
        observation(6, 95, false), observation(7, 95, false),
    };
    var lifts = [_]p.Lift{lift("bench", history[0..3])};
    var input = request(&lifts);
    input.policy.cooldown = 4;
    var findings: [1]p.Finding = undefined;
    input.accepted = try (try p.evaluate(input, &findings)).recordAccepted(.hold);
    input.revision = 6;
    lifts[0].observations = history[0..6];
    try testing.expectEqual(0, (try p.evaluate(input, &findings)).count);
    try testing.expectEqual(.cooldown, findings[0].reason);
    input.revision = 7;
    lifts[0].observations = &history;
    const recurrent = try p.evaluate(input, &findings);
    try testing.expectEqual(.persistent, findings[0].reason);
    try testing.expectEqual(3, findings[0].misses);
    try testing.expectEqual(7, (try recurrent.recordAccepted(.hold)).through_revision);
    input.accepted.?.instance_id = id("other");
    try testing.expectError(error.InvalidEvidence, p.evaluate(input, &findings));
}

test "a recent peak survives earlier improvement but effort drift breaks comparison" {
    var history = [_]p.Observation{
        observation(1, 80, true), observation(2, 100, true),
        observation(3, 94, true), observation(4, 93, true),
    };
    var input = request(&.{lift("bench", &history)});
    input.revision = 4;
    var findings: [1]p.Finding = undefined;
    try testing.expectEqual(.reduce_load, (try p.evaluate(input, &findings)).ranked()[0]);
    try testing.expectEqualDeep(history[1].row.source, findings[0].baseline.?);
    history[1].row.rpe_tenths = 85;
    history[2].row.rpe_tenths = 95;
    try testing.expectEqual(0, (try p.evaluate(input, &findings)).count);
    try testing.expectEqual(.incomparable_effort, findings[0].reason);
}

test "unknown targets or one hit cannot clear repeated misses" {
    var history = misses ++ [_]p.Observation{
        observation(4, 100, false), observation(5, 100, false), observation(6, 100, true),
    };
    var lifts = [_]p.Lift{lift("bench", history[0..3])};
    var input = request(&lifts);
    var findings: [1]p.Finding = undefined;
    input.accepted = try (try p.evaluate(input, &findings)).recordAccepted(.hold);
    input.revision = 6;
    lifts[0].observations = &history;
    _ = try p.evaluate(input, &findings);
    try testing.expect(findings[0].reason != .resolved);
    for (history[3..]) |*o| o.row.target_met = null;
    _ = try p.evaluate(input, &findings);
    try testing.expect(findings[0].reason != .resolved);
}

test "flat performance below the original decline cutoff has not recovered" {
    var history = decline ++ [_]p.Observation{
        observation(4, 90, true), observation(5, 90, true), observation(6, 90, true),
    };
    var lifts = [_]p.Lift{lift("bench", history[0..3])};
    var input = request(&lifts);
    var findings: [1]p.Finding = undefined;
    input.accepted = try (try p.evaluate(input, &findings)).recordAccepted(.reduce_load);
    input.revision = 6;
    lifts[0].observations = &history;
    _ = try p.evaluate(input, &findings);
    try testing.expectEqual(.stable, findings[0].reason);
    history[4] = observation(5, 96, true);
    history[5] = observation(6, 97, true);
    _ = try p.evaluate(input, &findings);
    try testing.expectEqual(.resolved, findings[0].reason);
    for (history[3..]) |*o| o.equipment = id("machine");
    _ = try p.evaluate(input, &findings);
    try testing.expect(findings[0].reason != .resolved);
}
