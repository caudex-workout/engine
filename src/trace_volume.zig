const std = @import("std");
const adaptation = @import("adaptation.zig");
const volume = @import("volume.zig");
const trace = @import("trace.zig");

fn anchor(b: *trace.Builder, target: volume.Target) ?[]const u8 {
    const value = target.preferred_minimum orelse target.preferred_maximum orelse return null;
    return b.number(value);
}

pub fn policyFor(config: adaptation.Config) trace.Policy {
    return trace.policy(switch (config.policy) {
        .hypertrophy => "caudex.adaptation.hypertrophy",
        .fixed => "caudex.adaptation.fixed",
    }, config.version);
}

/// Record the actual decision and the evidence selected by adaptation.project.
/// The accepted state, when present, must be the output of adaptation.resolve.
pub fn record(
    b: *trace.Builder,
    input: adaptation.Inputs,
    proposal: adaptation.Proposal,
    accepted: ?adaptation.State,
) void {
    const muscle = proposal.current.muscle_id.bytes;
    const policy = policyFor(input.config);
    const trend = evidence(b, input, proposal, policy);
    const frequency = proposal.decision == .redistribute;
    const before = if (frequency) b.number(proposal.current.desired_exposures.?) else anchor(b, proposal.current);
    const after = if (frequency) b.number(proposal.proposed.desired_exposures.?) else anchor(b, proposal.proposed);
    const unit = if (frequency) "exposures" else "set_credit";
    const target = b.source("target", proposal.current.source.id.bytes);
    const decision = b.add(.{
        .stage = .proposal,
        .code = switch (proposal.decision) {
            inline else => |value| "volume." ++ @tagName(value),
        },
        .reason = @tagName(proposal.reason),
        .muscle_id = muscle,
        .policy = policy,
        .before = before,
        .after = after,
        .unit = unit,
        .parent = trend,
        .source = target,
        .unavailable = target == null,
    });
    if (accepted) |state| {
        _ = b.add(.{
            .stage = if (state.last_action == .override) .host_override else .realized,
            .code = switch (state.last_action) {
                inline else => |value| "volume." ++ @tagName(value),
            },
            .muscle_id = muscle,
            .policy = policy,
            .before = after,
            .after = if (frequency) b.number(state.target.desired_exposures.?) else anchor(b, state.target),
            .unit = unit,
            .parent = decision,
        });
    }
    if (b.detail) observations(b, input, proposal.evidence, trend, policy);
}

fn evidence(
    b: *trace.Builder,
    input: adaptation.Inputs,
    proposal: adaptation.Proposal,
    policy: trace.Policy,
) ?u16 {
    const muscle = proposal.current.muscle_id.bytes;
    const ev = proposal.evidence;
    var parent: ?u16 = null;
    inline for (.{ "local", "systemic" }) |scope| {
        const estimate = @field(ev, scope);
        parent = b.add(.{
            .stage = .inference,
            .code = "readiness." ++ scope,
            .muscle_id = if (comptime std.mem.eql(u8, scope, "local")) muscle else null,
            .policy = trace.policy(input.source.recovery_id.bytes, input.source.recovery_version),
            .after = if (estimate.readiness) |n| b.number(n) else null,
            .unit = "readiness_millionths",
            .confidence = estimate.confidence,
            .unavailable = estimate.readiness == null,
            .parent = parent,
        });
    }
    const run: struct { []const u8, u8 } = switch (proposal.reason) {
        .poor_tolerance => .{ "volume.adverse_run", ev.adverse_run },
        .productive => .{ "volume.productive_run", ev.productive_run },
        .demanding_exposures => .{ "volume.demanding_run", ev.demanding_run },
        .uncertain_readiness, .local_readiness, .insufficient_stimulus => .{ "volume.favorable_run", ev.favorable_run },
        else => if (proposal.requested_delta < 0)
            .{ "volume.adverse_run", ev.adverse_run }
        else
            .{ "volume.comparable", ev.comparable },
    };
    return b.add(.{
        .stage = .inference,
        .code = run[0],
        .muscle_id = muscle,
        .policy = policy,
        .after = b.number(run[1]),
        .unit = "exposures",
        .unavailable = ev.new_exposures == 0,
        .parent = parent,
    });
}

fn observations(
    b: *trace.Builder,
    input: adaptation.Inputs,
    ev: adaptation.Evidence,
    trend: ?u16,
    policy: trace.Policy,
) void {
    const credit = trace.policy(input.source.credit_id.bytes, input.source.credit_version);
    for (input.exposures[ev.first_new_index..], ev.first_new_index..) |exposure, index| {
        const source = b.source("workout", exposure.workout_id.bytes);
        const workout = b.add(.{
            .stage = .observation,
            .code = "volume.exposure",
            .reason = @tagName(exposure.attribution),
            .muscle_id = input.target.muscle_id.bytes,
            .policy = credit,
            .before = b.number(exposure.volume.prescribed_credit),
            .after = b.number(exposure.volume.completed_credit),
            .unit = "set_credit",
            .parent = trend,
            .source = source,
            .unavailable = source == null,
        }) orelse return;
        // Revision order within a workout has no bearing on the inference.
        var active: [adaptation.max_feedback_per_exposure]*const adaptation.Feedback = undefined;
        var count: usize = 0;
        for (exposure.feedback, 0..) |*report, j| {
            if (ev.active_reports[index] & (@as(u16, 1) << @intCast(j)) == 0) continue;
            active[count] = report;
            count += 1;
        }
        std.mem.sort(*const adaptation.Feedback, active[0..count], {}, struct {
            fn less(_: void, a: *const adaptation.Feedback, c: *const adaptation.Feedback) bool {
                return std.mem.lessThan(u8, a.id.bytes, c.id.bytes);
            }
        }.less);
        for (active[0..count]) |report| {
            const feedback = b.source("feedback", report.id.bytes);
            _ = b.add(.{
                .stage = .observation,
                .code = "volume.feedback",
                .reason = @tagName(report.timing),
                .muscle_id = input.target.muscle_id.bytes,
                .policy = policy,
                .after = b.number(report.revision),
                .unit = "revision",
                .parent = workout,
                .source = feedback,
                .unavailable = feedback == null,
            }) orelse return;
        }
    }
}

const test_unit = volume.units_per_set;
const test_time = @import("primitives.zig").Timestamp{ .bytes = "2026-10-25T12:00:00Z" };

fn example() adaptation.Inputs {
    const chest = @import("primitives.zig").Id{ .bytes = "chest" };
    const good: adaptation.Readiness = .{ .readiness = 850_000, .confidence = .moderate };
    return .{
        .instance_id = .{ .bytes = "program" },
        .window = 1,
        .as_of = test_time,
        .target = .{
            .muscle_id = chest,
            .preferred_minimum = 3 * test_unit,
            .preferred_maximum = 4 * test_unit,
            .source = .{ .kind = .program_strategy, .id = .{ .bytes = "plan" } },
        },
        .config = .{ .minimum_exposures = 1, .favorable_required = 1 },
        .exposures = &.{.{
            .sequence = 1,
            .window = 1,
            .workout_id = .{ .bytes = "bench" },
            .completed_at = test_time,
            .performance = .met,
            .attribution = .comparable,
            .volume = .{
                .muscle_id = chest,
                .prescribed_credit = 3 * test_unit,
                .completed_credit = 3 * test_unit,
            },
            .feedback = &.{
                .{ .id = .{ .bytes = "report" }, .observed_at = test_time, .timing = .delayed, .stimulus = .high },
                .{ .id = .{ .bytes = "report" }, .revision = 2, .observed_at = test_time, .timing = .delayed, .stimulus = .low },
            },
        }},
        .local = good,
        .systemic = good,
    };
}

test "uncertain recovery holds favorable volume and records only active feedback" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    var b = try trace.Builder.init(arena.allocator(), true);
    var input = example();
    input.local = .{};
    const proposal = try adaptation.evaluate(input);
    record(&b, input, proposal, null);
    const nodes = b.nodes.items;
    try t.expectEqual(6, nodes.len);
    try t.expect(nodes[0].unavailable);
    try t.expectEqualStrings("1", nodes[2].after.?);
    try t.expectEqualStrings("volume.defer_change", nodes[3].code);
    try t.expectEqualStrings("uncertain_readiness", nodes[3].reason.?);
    try t.expectEqualStrings(nodes[3].before.?, nodes[3].after.?);
    try t.expectEqualStrings("volume.feedback", nodes[5].code);
    try t.expectEqualStrings("2", nodes[5].after.?);
    try t.expectEqual(4, nodes[5].parent.?);
}

test "resolved override retains the original increase and source policy" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    var b = try trace.Builder.init(arena.allocator(), false);
    const input = example();
    const proposal = try adaptation.evaluate(input);
    const state = try adaptation.resolve(input, proposal, .{
        .action = .override,
        .delta = test_unit / 2,
    });
    record(&b, input, proposal, state);
    const nodes = b.nodes.items;
    try t.expectEqual(5, nodes.len);
    try t.expectEqualStrings("volume.increase", nodes[3].code);
    try t.expectEqualStrings("4000000", nodes[3].after.?);
    try t.expectEqualStrings("caudex.adaptation.hypertrophy", nodes[3].policy.id);
    try t.expectEqual(.host_override, nodes[4].stage);
    try t.expectEqualStrings("volume.override", nodes[4].code);
    try t.expectEqualStrings(nodes[3].after.?, nodes[4].before.?);
    try t.expectEqualStrings("3500000", nodes[4].after.?);
    try t.expectEqual(3, nodes[4].parent.?);
}

test "equivalent report permutations preserve graph order" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    var input = example();
    var exposure = input.exposures[0];
    const active = exposure.feedback[1];
    var other = active;
    other.id.bytes = "another";
    var reports = [_]adaptation.Feedback{ active, other, active };
    exposure.feedback = &reports;
    input.exposures = @as(*const [1]adaptation.Exposure, &exposure);
    var first = try trace.Builder.init(arena.allocator(), true);
    record(&first, input, try adaptation.evaluate(input), null);
    std.mem.swap(adaptation.Feedback, &reports[0], &reports[1]);
    var second = try trace.Builder.init(arena.allocator(), true);
    record(&second, input, try adaptation.evaluate(input), null);
    try t.expectEqual(4, first.sources.items.len);
    try t.expectEqualDeep(try first.finish(), try second.finish());
}
