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

test "load plans agree across direct execution and C ABI" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var runtime: ?*c.Runtime = null;
    try std.testing.expectEqual(c.Status.ok, c.caudex_runtime_create(&runtime));
    defer c.caudex_runtime_destroy(runtime);
    const handle = runtime orelse return error.MissingRuntime;
    for ([_][]const u8{ "barbell", "machine" }, 0..) |id, i| {
        const result = try compareAdaptive(handle, arena.allocator(), .{ .plan_loads = .{
            .available = .{id},
            .grids = .{.{ .id = "barbell", .step = .{ .amount = "5", .unit = "lb" } }},
            .lanes = .{.{ .setups = .{.{"plates"}}, .targets = .{.{ .code = "load", .value = .{ .amount = "12.5", .unit = "lb" } }} }},
        } });
        if (i == 0) {
            const lane = (try field(result.object, "loads")).array.items[0];
            const decision = (try field(lane.object, "decisions")).array.items[0];
            const effective = try field(decision.object, "effective");
            try std.testing.expectEqualStrings("15", (try field(effective.object, "amount")).string);
        } else try std.testing.expectEqualStrings("EquipmentUnavailable", (try field(result.object, "invalid")).string);
    }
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
        try std.testing.expect(!session.contains("dose"));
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
    _ = compose.object.orderedRemove("accepted");
    const policy = try std.json.parseFromSliceLeaky(std.json.Value, allocator,
        \\{"version":1,"window_step":10000000,"session_step":5000000,"cost_per_set":3000000}
    , .{});
    try compose.object.put(allocator, "dose_policy", policy);
    const scored = try compareAdaptive(handle, allocator, .{ .compose = compose });
    const session = (try field(scored.object, "session")).object;
    const dose = (try field(session, "dose")).object;
    try std.testing.expectEqual(14_000_000, (try field(dose, "net")).integer);
    try std.testing.expectEqual(13_000_000, (try field(dose, "closest_net")).integer);
    try std.testing.expectEqual(5_000_000, (try field(dose, "scored_credit")).integer);
    try std.testing.expectEqual(6_000_000, (try field(dose, "closest_achieved_credit")).integer);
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

test "portable executor distinguishes full envelope, short buffer and hard input limit" {
    const allocator = std.testing.allocator;
    var runtime: ?*c.Runtime = null;
    try std.testing.expectEqual(c.Status.ok, c.caudex_runtime_create(&runtime));
    defer c.caudex_runtime_destroy(runtime);

    const limit = 4 * 1024 * 1024 + 1024;
    const input = try allocator.alloc(u8, limit + 1);
    defer allocator.free(input);
    const request =
        \\{"schemaVersion":1,"operation":"exportPortable","payload":{"schemaVersion":1,
        \\"exportedAt":"2026-08-04T12:00:00Z"}}
    ;
    @memcpy(input[0..request.len], request);
    @memset(input[request.len..], ' ');
    var required: usize = 0;
    for ([_]usize{ limit - 1, limit }) |len| {
        try std.testing.expectEqual(c.Status.insufficient_output, c.caudex_runtime_execute(
            runtime,
            input.ptr,
            len,
            null,
            0,
            &required,
        ));
        try std.testing.expect(required > 1);
    }

    const output = try allocator.alloc(u8, required);
    defer allocator.free(output);
    @memset(output, 0xaa);
    try std.testing.expectEqual(c.Status.insufficient_output, c.caudex_runtime_execute(
        runtime,
        input.ptr,
        limit,
        output.ptr,
        output.len - 1,
        &required,
    ));
    try std.testing.expectEqual(output.len, required);
    try std.testing.expect(std.mem.allEqual(u8, output, 0xaa));
    try std.testing.expectEqual(c.Status.input_limit_reached, c.caudex_runtime_execute(
        runtime,
        input.ptr,
        limit + 1,
        output.ptr,
        output.len,
        &required,
    ));
    try std.testing.expectEqual(0, required);
    try std.testing.expect(std.mem.allEqual(u8, output, 0xaa));
    try std.testing.expectEqual(c.Status.ok, c.caudex_runtime_execute(
        runtime,
        input.ptr,
        limit,
        output.ptr,
        output.len,
        &required,
    ));
    try std.testing.expectEqual(output.len, required);
    const portable = @import("caudex_portable");
    const result = try std.json.parseFromSlice(portable.ExportResult, allocator, output, .{});
    defer result.deinit();
    try std.testing.expect(result.value.outcome == .accepted);
    try std.testing.expectEqualStrings("2026-08-04T12:00:00Z", result.value.outcome.accepted.exportedAt);
}

test "programming diagnostic survives repeated sizing and a short caller buffer" {
    const t = std.testing;
    const input = try std.Io.Dir.cwd().readFileAlloc(
        t.io,
        "fixtures/operations/incompatible-history-v1.json",
        t.allocator,
        .limited(4096),
    );
    defer t.allocator.free(input);
    const output = try checkSizedResult(input);
    defer t.allocator.free(output);
    const parsed = try std.json.parseFromSlice(std.json.Value, t.allocator, output, .{});
    defer parsed.deinit();
    const issue = (try field(parsed.value.object, "issues")).array.items[0].object;
    try t.expectEqualStrings("history.incompatible", (try field(issue, "code")).string);
    const parameters = (try field(issue, "parameters")).object;
    try t.expectEqualStrings("workout-103", (try field(parameters, "workoutId")).string);
    try t.expectEqualStrings("leg-extension", (try field(parameters, "exerciseId")).string);
}

test "context diagnostics never turn allocation failure into a profile rejection" {
    const profile = caudex.athlete_profile;
    var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = 0 });
    var issue: ?profile.Issue = null;
    try std.testing.expectError(error.InvalidContext, profile.resolveWithIssue(
        failing.allocator(),
        .{ .id = "" },
        .{},
        .{},
        .{},
        &issue,
    ));
    try std.testing.expectEqualStrings("profile.id_required", issue.?.code);
    try std.testing.expectError(error.OutOfMemory, profile.resolveWithIssue(
        failing.allocator(),
        .{ .id = "athlete" },
        .{},
        .{ .equipment = .{ .additions = &.{"bar"} } },
        .{},
        &issue,
    ));
    try std.testing.expect(issue == null);
}

fn checkSizedResult(input: []const u8) ![]u8 {
    const t = std.testing;
    var runtime: ?*c.Runtime = null;
    try t.expectEqual(c.Status.ok, c.caudex_runtime_create(&runtime));
    defer c.caudex_runtime_destroy(runtime);
    var required: usize = 0;
    try t.expectEqual(c.Status.insufficient_output, c.caudex_runtime_execute(
        runtime,
        input.ptr,
        input.len,
        null,
        0,
        &required,
    ));
    try t.expect(required > 0);
    const output = try t.allocator.alloc(u8, required);
    errdefer t.allocator.free(output);
    @memset(output, 0xaa);
    for ([_]usize{ 0, output.len - 1 }) |capacity| {
        try t.expectEqual(c.Status.insufficient_output, c.caudex_runtime_execute(
            runtime,
            input.ptr,
            input.len,
            output.ptr,
            capacity,
            &required,
        ));
        try t.expectEqual(output.len, required);
        try t.expect(std.mem.allEqual(u8, output, 0xaa));
    }
    try t.expectEqual(c.Status.ok, c.caudex_runtime_execute(
        runtime,
        input.ptr,
        input.len,
        output.ptr,
        output.len,
        &required,
    ));
    return output;
}

test "checked program operations preserve short buffers and return verified results" {
    const t = std.testing;
    for ([_][]const u8{
        "fixtures/operations/validate-program-snapshot-v1.json",
        "fixtures/operations/accept-program-advancement-v1.json",
        "fixtures/operations/program-visit-v1.json",
    }) |path| {
        const input = try std.Io.Dir.cwd().readFileAlloc(t.io, path, t.allocator, .limited(4096));
        defer t.allocator.free(input);
        var failing = t.FailingAllocator.init(std.heap.page_allocator, .{ .fail_index = 0 });
        var runtime = c.Runtime{ .debug_allocator = .init };
        runtime.debug_allocator.backing_allocator = failing.allocator();
        defer _ = runtime.debug_allocator.deinit();
        var required: usize = 99;
        try t.expectEqual(c.Status.out_of_memory, c.caudex_runtime_execute(
            &runtime,
            input.ptr,
            input.len,
            null,
            0,
            &required,
        ));
        try t.expectEqual(0, required);

        const output = try checkSizedResult(input);
        defer t.allocator.free(output);
        const result = try std.json.parseFromSlice(std.json.Value, t.allocator, output, .{});
        defer result.deinit();
        const object = result.value.object;
        if (object.get("valid")) |valid| {
            try t.expect(valid.bool);
        } else if (object.get("occurrence")) |record| {
            try t.expectEqualStrings("skipped", (try field(record.object, "status")).string);
        } else {
            try t.expect((try field(object, "completed")).bool);
        }
    }
}

test "context query returns attributed snapshots or field issues without partial writes" {
    const t = std.testing;
    inline for (.{ "", "-conflict" }) |suffix| {
        const base = "fixtures/operations/resolve-training-context" ++ suffix;
        const input = try std.Io.Dir.cwd().readFileAlloc(t.io, base ++ "-v1.json", t.allocator, .limited(4096));
        defer t.allocator.free(input);
        const expected = try std.Io.Dir.cwd().readFileAlloc(t.io, base ++ "-result-v1.json", t.allocator, .limited(4096));
        defer t.allocator.free(expected);
        const output = try checkSizedResult(input);
        defer t.allocator.free(output);
        try t.expectEqualStrings(std.mem.trimEnd(u8, expected, "\n"), output);
    }
}
