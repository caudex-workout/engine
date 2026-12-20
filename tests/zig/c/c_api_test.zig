const std = @import("std");
const caudex = @import("caudex");
const c = @import("caudex_c_api");

fn compareAdaptive(runtime: *c.Runtime, allocator: std.mem.Allocator, operation: anytype) !std.json.Value {
    const payload = .{ .version = 1, .operation = operation };
    const bytes = try std.json.Stringify.valueAlloc(allocator, payload, .{});
    const direct = try caudex.adaptive_workflow.run(allocator, bytes);
    const request = try std.json.Stringify.valueAlloc(allocator, .{
        .schemaVersion = 1,
        .operation = "adaptVolume",
        .payload = payload,
    }, .{});
    var required: usize = 0;
    try std.testing.expectEqual(c.Status.insufficient_output, c.caudex_runtime_execute(
        runtime,
        request.ptr,
        request.len,
        null,
        0,
        &required,
    ));
    try std.testing.expectEqual(direct.len, required);
    const response = try allocator.alloc(u8, required);
    try std.testing.expectEqual(c.Status.ok, c.caudex_runtime_execute(
        runtime,
        request.ptr,
        request.len,
        response.ptr,
        response.len,
        &required,
    ));
    try std.testing.expectEqualStrings(direct, response);
    const decoded = try std.json.parseFromSliceLeaky(std.json.Value, allocator, response, .{});
    return decoded.object.get("result").?;
}

test "programming limits and warnings agree across direct execution and C ABI" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var runtime: ?*c.Runtime = null;
    try std.testing.expectEqual(c.Status.ok, c.caudex_runtime_create(&runtime));
    defer c.caudex_runtime_destroy(runtime);

    for ([_][]const u8{ "9", "10", "11" }, 0..) |amount, index| {
        const result = try compareAdaptive(runtime.?, arena.allocator(), .{ .check_bounds = .{
            .policy = .{ .max_repetitions = 10, .warn_repetitions = 9 },
            .exercises = .{.{
                .exercise_id = "row",
                .sets = .{.{
                    .kind = "working",
                    .targetMetrics = .{.{
                        .code = "repetitions",
                        .value = .{ .amount = amount, .unit = "count" },
                    }},
                }},
            }},
        } });
        const report = result.object.get("bounds").?.object;
        try std.testing.expectEqual(index < 2, report.get("valid").?.bool);
        const issues = report.get("diagnostics").?.array.items;
        if (index == 0) {
            try std.testing.expectEqual(0, issues.len);
            continue;
        }
        const issue = issues[0].object;
        try std.testing.expectEqualStrings(if (index == 1) "warning" else "hard", issue.get("severity").?.string);
        try std.testing.expectEqualStrings(amount, issue.get("requested").?.string);
        try std.testing.expectEqualStrings(if (index == 1) "9" else "10", issue.get("allowed").?.string);
    }
}

test "adaptive volume agrees byte for byte across direct execution and C ABI" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var runtime: ?*c.Runtime = null;
    try std.testing.expectEqual(c.Status.ok, c.caudex_runtime_create(&runtime));
    defer c.caudex_runtime_destroy(runtime);
    const bytes = try std.Io.Dir.cwd().readFileAlloc(
        std.testing.io,
        "examples/browser/adaptive.json",
        allocator,
        .limited(1024 * 1024),
    );
    const sample = try std.json.parseFromSliceLeaky(std.json.Value, allocator, bytes, .{});
    const inputs = sample.object.get("evaluate").?;
    const evaluation = try compareAdaptive(runtime.?, allocator, .{ .evaluate = inputs });
    const proposal = evaluation.object.get("proposal").?;
    try std.testing.expectEqualStrings("increase", proposal.object.get("decision").?.string);
    try std.testing.expectEqual(@as(i64, 1_000_000), proposal.object.get("effective_delta").?.integer);
    const evidence = proposal.object.get("evidence").?.object;
    const masks = evidence.get("active_reports").?.array.items;
    try std.testing.expectEqual(@as(i64, 3), masks[0].integer);
    try std.testing.expectEqual(@as(i64, 3), masks[1].integer);
    try std.testing.expectEqual(@as(i64, 2), evidence.get("favorable_run").?.integer);
    const accepted = try compareAdaptive(runtime.?, allocator, .{ .resolve = .{
        .inputs = inputs,
        .proposal = proposal,
        .choice = .{ .action = "accept" },
    } });
    const state = accepted.object.get("accepted").?;
    const rejected = try compareAdaptive(runtime.?, allocator, .{ .resolve = .{
        .inputs = inputs,
        .proposal = proposal,
        .choice = .{ .action = "reject" },
    } });
    try std.testing.expect(rejected.object.contains("accepted"));
    var current = inputs;
    try current.object.put(allocator, "state", state);
    const stale = try compareAdaptive(runtime.?, allocator, .{ .resolve = .{
        .inputs = current,
        .proposal = proposal,
        .choice = .{ .action = "accept" },
    } });
    try std.testing.expectEqualStrings("StaleProposal", stale.object.get("invalid").?.string);
    var compose = sample.object.get("compose").?;
    const observed = try compareAdaptive(runtime.?, allocator, .{ .observe = compose.object.get("snapshot").? });
    try std.testing.expect(observed.object.contains("observed"));
    const choices = [_]std.json.Value{ state, rejected.object.get("accepted").? };
    for (choices, [_]i64{ 4, 3 }) |choice, expected| {
        var states = std.json.Array.init(allocator);
        try states.append(choice);
        try compose.object.put(allocator, "accepted", .{ .array = states });
        const result = try compareAdaptive(runtime.?, allocator, .{ .compose = compose });
        const session = result.object.get("session").?.object;
        const realization = session.get("realization").?.object;
        try std.testing.expectEqual((expected + 3) * 1_000_000, realization.get("achieved_credit").?.integer);
        const exercises = session.get("prescription").?.object.get("exercises").?.array.items;
        for (exercises) |exercise| {
            if (!std.mem.eql(u8, exercise.object.get("exerciseId").?.string, "fly")) continue;
            try std.testing.expectEqual(@as(usize, @intCast(expected)), exercise.object.get("sets").?.array.items.len);
            break;
        } else return error.MissingAccessory;
    }
}

test "adaptive volume rejects malformed requests before producing caller output" {
    var runtime: ?*c.Runtime = null;
    try std.testing.expectEqual(c.Status.ok, c.caudex_runtime_create(&runtime));
    defer c.caudex_runtime_destroy(runtime);
    const request =
        \\{"schemaVersion":1,"operation":"adaptVolume","payload":{"version":1,"operation":{}}}
    ;
    var required: usize = 1;
    try std.testing.expectEqual(c.Status.invalid_request, c.caudex_runtime_execute(
        runtime,
        request.ptr,
        request.len,
        null,
        0,
        &required,
    ));
    try std.testing.expectEqual(@as(usize, 0), required);
}

test {
    _ = @import("trace_test.zig");
}
