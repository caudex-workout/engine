const std = @import("std");
const caudex = @import("caudex");
const c = @import("caudex_c_api");

fn field(object: std.json.ObjectMap, name: []const u8) !std.json.Value {
    return object.get(name) orelse {
        std.debug.print("Missing result field '{s}'\n", .{name});
        return error.MissingField;
    };
}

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
    return field(decoded.object, "result");
}

test "programming limits and warnings agree across direct execution and C ABI" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var runtime: ?*c.Runtime = null;
    try std.testing.expectEqual(c.Status.ok, c.caudex_runtime_create(&runtime));
    defer c.caudex_runtime_destroy(runtime);
    const handle = runtime orelse return error.MissingRuntime;

    for ([_][]const u8{ "9", "10", "11" }, 0..) |amount, index| {
        const result = try compareAdaptive(handle, arena.allocator(), .{ .check_bounds = .{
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
        const report = (try field(result.object, "bounds")).object;
        try std.testing.expectEqual(index < 2, (try field(report, "valid")).bool);
        const issues = (try field(report, "diagnostics")).array.items;
        if (index == 0) {
            try std.testing.expectEqual(0, issues.len);
            continue;
        }
        try std.testing.expect(issues.len > 0);
        const issue = issues[0].object;
        try std.testing.expectEqualStrings(if (index == 1) "warning" else "hard", (try field(issue, "severity")).string);
        try std.testing.expectEqualStrings(amount, (try field(issue, "requested")).string);
        try std.testing.expectEqualStrings(if (index == 1) "9" else "10", (try field(issue, "allowed")).string);
    }
}

test "adaptive volume agrees byte for byte across direct execution and C ABI" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var runtime: ?*c.Runtime = null;
    try std.testing.expectEqual(c.Status.ok, c.caudex_runtime_create(&runtime));
    defer c.caudex_runtime_destroy(runtime);
    const handle = runtime orelse return error.MissingRuntime;
    const bytes = try std.Io.Dir.cwd().readFileAlloc(
        std.testing.io,
        "examples/browser/adaptive.json",
        allocator,
        .limited(1024 * 1024),
    );
    const sample = try std.json.parseFromSliceLeaky(std.json.Value, allocator, bytes, .{});
    const inputs = try field(sample.object, "evaluate");
    const evaluation = try compareAdaptive(handle, allocator, .{ .evaluate = inputs });
    const proposal = try field(evaluation.object, "proposal");
    try std.testing.expectEqualStrings("increase", (try field(proposal.object, "decision")).string);
    try std.testing.expectEqual(@as(i64, 1_000_000), (try field(proposal.object, "effective_delta")).integer);
    const evidence = (try field(proposal.object, "evidence")).object;
    const masks = (try field(evidence, "active_reports")).array.items;
    try std.testing.expect(masks.len >= 2);
    try std.testing.expectEqual(@as(i64, 3), masks[0].integer);
    try std.testing.expectEqual(@as(i64, 3), masks[1].integer);
    try std.testing.expectEqual(@as(i64, 2), (try field(evidence, "favorable_run")).integer);
    const accepted = try compareAdaptive(handle, allocator, .{ .resolve = .{
        .inputs = inputs,
        .proposal = proposal,
        .choice = .{ .action = "accept" },
    } });
    const state = try field(accepted.object, "accepted");
    const rejected = try compareAdaptive(handle, allocator, .{ .resolve = .{
        .inputs = inputs,
        .proposal = proposal,
        .choice = .{ .action = "reject" },
    } });
    try std.testing.expect(rejected.object.contains("accepted"));
    var current = inputs;
    try current.object.put(allocator, "state", state);
    const stale = try compareAdaptive(handle, allocator, .{ .resolve = .{
        .inputs = current,
        .proposal = proposal,
        .choice = .{ .action = "accept" },
    } });
    try std.testing.expectEqualStrings("StaleProposal", (try field(stale.object, "invalid")).string);
    var compose = try field(sample.object, "compose");
    const observed = try compareAdaptive(handle, allocator, .{ .observe = try field(compose.object, "snapshot") });
    try std.testing.expect(observed.object.contains("observed"));
    const choices = [_]std.json.Value{ state, try field(rejected.object, "accepted") };
    for (choices, [_]i64{ 4, 3 }) |choice, expected| {
        var states = std.json.Array.init(allocator);
        try states.append(choice);
        try compose.object.put(allocator, "accepted", .{ .array = states });
        const result = try compareAdaptive(handle, allocator, .{ .compose = compose });
        const session = (try field(result.object, "session")).object;
        const realization = (try field(session, "realization")).object;
        try std.testing.expectEqual((expected + 3) * 1_000_000, (try field(realization, "achieved_credit")).integer);
        const prescription = (try field(session, "prescription")).object;
        const exercises = (try field(prescription, "exercises")).array.items;
        for (exercises) |exercise| {
            if (!std.mem.eql(u8, (try field(exercise.object, "exerciseId")).string, "fly")) continue;
            try std.testing.expectEqual(@as(usize, @intCast(expected)), (try field(exercise.object, "sets")).array.items.len);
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

test "profile-free fixed sessions enforce program exclusions only on selected slots" {
    var runtime: ?*c.Runtime = null;
    try std.testing.expectEqual(c.Status.ok, c.caudex_runtime_create(&runtime));
    defer c.caudex_runtime_destroy(runtime);
    for ([_][]const u8{ "row", "press", "row" }) |excluded| {
        const request = try std.json.Stringify.valueAlloc(std.testing.allocator, .{
            .schemaVersion = 1,
            .operation = "recommendProgram",
            .payload = .{
                .schemaVersion = 1,
                .asOf = "2026-08-10T12:00:00Z",
                .catalog = .{ .{ .id = "press" }, .{ .id = "row" } },
                .program = .{
                    .strategy = .{ .id = "caudex.fixed-session", .configVersion = 1, .config = struct {}{} },
                    .trainingContext = .{ .excludedExerciseIds = .{excluded} },
                    .exercises = .{.{
                        .slotId = "primary",
                        .exerciseId = "press",
                        .progression = .{
                            .stateId = "press-state",
                            .methodology = .{
                                .id = "caudex.rpe-top-set-backoff",
                                .configVersion = 1,
                                .config = .{
                                    .initialEstimatedOneRepMax = .{ .amount = "100", .unit = "kg" },
                                    .topSetRepetitions = 5,
                                    .targetRpe = "8",
                                    .backoff = .{ .calculation = "percentage_of_top_set", .percentage = "90", .repetitions = 8, .setCount = 1 },
                                    .rounding = .{ .mode = "nearest", .quantum = .{ .amount = "1", .unit = "kg" } },
                                    .exertionPolicy = .{ .tolerance = "0.5", .onOvershoot = "decrease_estimate", .onUndershoot = "increase_estimate", .estimateAdjustmentPercentage = "2.5" },
                                    .estimationFormula = "epley",
                                },
                            },
                        },
                    }},
                },
            },
        }, .{});
        defer std.testing.allocator.free(request);
        var required: usize = 1;
        const status = c.caudex_runtime_execute(runtime, request.ptr, request.len, null, 0, &required);
        const blocked = std.mem.eql(u8, excluded, "press");
        try std.testing.expectEqual(if (blocked) c.Status.invalid_request else c.Status.insufficient_output, status);
        try std.testing.expectEqual(blocked, required == 0);
    }
}
