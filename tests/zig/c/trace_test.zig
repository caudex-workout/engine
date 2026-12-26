const std = @import("std");
const caudex = @import("caudex");
const workflow = caudex.adaptive_workflow;
const training = caudex.training;
const t = std.testing;

fn chestExercise(name: []const u8) !training.Exercise {
    return .{
        .id = try .parse(name),
        .muscle_contributions = &.{.{ .muscle_id = .{ .bytes = "chest" }, .role = .primary }},
    };
}

// Read the same JSON projection a host needs. Keep the ordinary result opaque
// so the comparison covers provenance and explanations as well as the sets.
const View = struct {
    result: std.json.Value,
    trace: ?workflow.trace.Graph = null,
};
const Node = workflow.trace.Node;

fn run(a: std.mem.Allocator, input: workflow.ComposeRequest, detail: ?[]const u8) !View {
    const request = try std.json.Stringify.valueAlloc(a, .{
        .version = 1,
        .operation = .{ .compose = input },
        .detail = detail,
    }, .{ .emit_null_optional_fields = false });
    const response = try workflow.run(a, request);
    return std.json.parseFromSliceLeaky(View, a, response, .{ .ignore_unknown_fields = true });
}

fn expectSameJson(a: std.mem.Allocator, expected: anytype, actual: anytype) !void {
    try t.expectEqualStrings(
        try std.json.Stringify.valueAlloc(a, expected, .{}),
        try std.json.Stringify.valueAlloc(a, actual, .{}),
    );
}

fn find(nodes: []const Node, code: []const u8, exercise: ?[]const u8, reason: ?[]const u8) !usize {
    for (nodes, 0..) |node, index| {
        if (!std.mem.eql(u8, node.code, code)) continue;
        if (exercise) |id| if (!std.mem.eql(u8, node.exercise_id orelse "", id)) continue;
        if (reason) |why| if (!std.mem.eql(u8, node.reason orelse "", why)) continue;
        return index;
    }
    return error.MissingDecision;
}

fn expectAncestor(nodes: []const Node, child: usize, ancestor: usize) !void {
    var current = child;
    while (nodes[current].parent) |parent| {
        try t.expect(parent < current);
        if (parent == ancestor) return;
        current = parent;
    }
    return error.UnlinkedDecision;
}

test "portable trace joins chest target, fixed and ranked work, and exact prescriptions" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const id = training.Id.parse;
    const bench = try id("bench");
    const fly = try id("fly");
    const accessory = try id("accessory");
    const excluded = try id("pec-deck");
    const method = caudex.progression.Method{ .policy = .{ .config = .{
        .family = .dynamic_rir,
        .workingSets = 2,
        .initialLoad = .{ .amount = "40", .unit = "kg" },
        .loadIncrement = .{ .amount = "2", .unit = "kg" },
    } } };
    const catalog = [_]training.Exercise{
        try chestExercise("bench"), try chestExercise("fly"),
        try chestExercise("press"), try chestExercise("pec-deck"),
    };
    var input = workflow.ComposeRequest{
        .origin = .{
            .definition_id = try id("program"),
            .definition_version = 1,
            .definition_fingerprint = "fixture",
            .instance_id = try id("athlete"),
            .occurrence_id = try id("today"),
            .block_id = try id("block"),
            .role_id = try id("upper"),
            .planning_state_revision = 1,
        },
        .window = 1,
        .slots = &.{
            .{
                .id = bench,
                .selection = .{ .fixed = bench },
                .progression = .{ .state_id = bench, .method = method },
            },
            .{
                .id = accessory,
                .selection = .{ .adaptive = .{
                    .universe = .{ .allowlist = .{ .exercise_ids = &.{ fly, try id("press"), excluded } } },
                    .preferred = .{ .exercise_ids = &.{fly} },
                } },
                .progression = .{ .state_id = accessory, .method = method },
            },
        },
        .constraints = .{ .excluded_exercise_ids = &.{excluded} },
        .snapshot = .{
            .as_of = try .parse("2026-01-01T12:00:00Z"),
            .catalog = .{ .exercises = &catalog },
            .targets = &.{.{
                .muscle_id = try id("chest"),
                .preferred_minimum = 4_000_000,
                .source = .{ .kind = .program_strategy, .id = try id("program"), .version = 1 },
            }},
        },
    };
    const plain = try run(a, input, null);
    try t.expect(plain.trace == null);
    try t.expect(plain.result.object.contains("session"));
    const detailed = try run(a, input, "detailed");
    try expectSameJson(a, plain.result, detailed.result);
    const trace = detailed.trace orelse return error.MissingTrace;
    try t.expect(!trace.truncated);
    const nodes = trace.nodes;
    const concise = try run(a, input, "concise");
    try t.expect((concise.trace orelse return error.MissingTrace).nodes.len < nodes.len);
    try expectSameJson(a, plain.result, concise.result);
    const session = (detailed.result.object.get("session") orelse return error.MissingField).object;
    for (trace.sources, 0..) |source, i| {
        for (trace.sources[0..i]) |prior| {
            try t.expect(!std.mem.eql(u8, source.kind, prior.kind) or
                !std.mem.eql(u8, source.id, prior.id));
        }
        if (!std.mem.eql(u8, source.kind, "explanation")) continue;
        for ((session.get("explanations") orelse return error.MissingField).array.items) |explanation| {
            if (std.mem.eql(u8, (explanation.object.get("id") orelse return error.MissingField).string, source.id)) break;
        } else return error.MissingExplanation;
    }
    for (nodes, 0..) |node, index| {
        if (node.parent) |parent| try t.expect(parent < index);
        if (node.source) |source| try t.expect(source < trace.sources.len);
    }
    const target = try find(nodes, "volume.target", null, null);
    try t.expectEqualStrings("chest", nodes[target].muscle_id orelse return error.MissingTraceValue);
    inline for (.{ "bench", "fly" }, .{ "fixed", "optimized" }) |name, kind| {
        const selection = try find(nodes, "planning.selection." ++ kind, name, null);
        try expectAncestor(nodes, selection, target);
        const sets = try find(nodes, "prescription.sets", name, null);
        try expectAncestor(nodes, sets, selection);
        try t.expectEqualStrings("2", nodes[sets].after orelse return error.MissingTraceValue);
        const load = try find(nodes, "prescription.metric", name, "load");
        try expectAncestor(nodes, load, sets);
        try t.expectEqualStrings("40", nodes[load].after orelse return error.MissingTraceValue);
        try t.expectEqualStrings("kg", nodes[load].unit orelse return error.MissingTraceValue);
        _ = try find(nodes, "prescription.metric", name, "repetitions");
        _ = try find(nodes, "prescription.metric", name, "rir");
    }
    _ = try find(nodes, "planning.alternative", "press", "lower_score");
    _ = try find(nodes, "planning.excluded", "pec-deck", "excluded");
    input.snapshot.catalog.exercises = &.{ catalog[3], catalog[2], catalog[1], catalog[0] };
    const replay = try run(a, input, "detailed");
    try expectSameJson(a, trace, replay.trace);

    input.constraints.excluded_exercise_ids = &.{ fly, try id("press"), excluded };
    const impossible = try run(a, input, "detailed");
    try t.expect(impossible.result.object.contains("unsatisfiable"));
    const failure = (impossible.trace orelse return error.MissingTrace).nodes;
    _ = try find(failure, "planning.infeasible", null, "required_slot_has_no_eligible_candidate");
    _ = try find(failure, "planning.excluded", "fly", "excluded");

    var optional = input.slots[1];
    optional.presence = .optional;
    input.slots = &.{ input.slots[0], optional };
    const reduced = try run(a, input, "detailed");
    const reduced_nodes = (reduced.trace orelse return error.MissingTrace).nodes;
    const omission = try find(reduced_nodes, "planning.slot.optional_omitted", null, "no_eligible_candidate");
    try t.expectEqualStrings("accessory", reduced_nodes[omission].slot_id orelse return error.MissingSlot);
}

const Compare = workflow.scenarios.Request;

fn direct(arena: *std.heap.ArenaAllocator, input: workflow.ComposeRequest) !workflow.Session {
    const result = try workflow.execute(arena, .{ .version = 1, .operation = .{ .compose = input } });
    try t.expect(result == .session);
    return result.session;
}

fn compare(arena: *std.heap.ArenaAllocator, request: Compare) !workflow.scenarios.Comparison {
    const result = try workflow.execute(arena, .{ .version = 1, .operation = .{ .compare = request } });
    try t.expect(result == .comparison);
    return result.comparison;
}

test "counterfactuals share a baseline, respect hard caps and match independent composition" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const id = training.Id.parse;
    const bench = try id("bench");
    const fly = try id("fly");
    const press = try id("press");
    const station = try id("bench-station");
    const accessory = try id("accessory");
    const priority = caudex.programs.hypertrophy.MusclePriority{ .muscle_id = try id("chest"), .weight = 5 };
    const method = caudex.progression.Method{ .policy = .{ .config = .{
        .family = .dynamic_rir,
        .workingSets = 2,
        .initialLoad = .{ .amount = "40", .unit = "kg" },
        .loadIncrement = .{ .amount = "2", .unit = "kg" },
    } } };
    var main = method;
    main.policy.state = .{ .data = .{
        .exerciseId = bench.bytes,
        .family = .dynamic_rir,
        .mode = .external,
        .load = .{ .amount = "56", .unit = "kg" },
        .target = 8,
        .workingSets = 2,
    } };
    var lift = try chestExercise("bench");
    lift.equipment_ids = &.{station};
    const replacement = caudex.progression.Lane{ .state_id = press, .method = method };
    const input = workflow.ComposeRequest{
        .origin = .{
            .definition_id = try id("program"),
            .definition_version = 1,
            .definition_fingerprint = "fixture",
            .instance_id = try id("athlete"),
            .occurrence_id = try id("today"),
            .block_id = try id("block"),
            .role_id = try id("upper"),
            .planning_state_revision = 1,
        },
        .window = 1,
        .slots = &.{
            .{ .id = bench, .selection = .{ .fixed = bench }, .progression = .{ .state_id = bench, .method = main } },
            .{
                .id = accessory,
                .presence = .optional,
                .selection = .{ .adaptive = .{
                    .universe = .{ .allowlist = .{ .exercise_ids = &.{ fly, press } } },
                    .preferred = .{ .exercise_ids = &.{fly} },
                } },
                .progression = .{ .state_id = accessory, .method = method },
            },
        },
        .constraints = .{ .available_equipment_ids = &.{station}, .short_session_minutes = 40, .hard_maximum_minutes = 40 },
        .durations = &.{
            .{ .slot_id = bench, .exercise_id = bench, .minutes = 25 },
            .{ .slot_id = bench, .exercise_id = press, .minutes = 25 },
            .{ .slot_id = accessory, .exercise_id = fly, .minutes = 15 },
            .{ .slot_id = accessory, .exercise_id = press, .minutes = 15 },
        },
        .snapshot = .{
            .as_of = try .parse("2026-01-01T12:00:00Z"),
            .catalog = .{ .exercises = &.{ lift, try chestExercise("fly"), try chestExercise("press") } },
            .targets = &.{.{
                .muscle_id = priority.muscle_id,
                .preferred_minimum = 4_000_000,
                .source = .{ .kind = .program_strategy, .id = try id("program"), .version = 1 },
            }},
        },
    };
    const before = try std.json.Stringify.valueAlloc(a, input, .{});
    const request = Compare{ .version = 1, .baseline = input, .scenarios = &.{
        .{ .id = try id("a-short"), .delta = .{ .budget_minutes = 30 } },
        .{ .id = try id("b-extra"), .delta = .{ .extra_minutes = 15 } },
        .{ .id = try id("c-lost"), .delta = .{ .station_lost = station } },
        .{ .id = try id("d-priority"), .delta = .{ .priority = priority } },
        .{ .id = try id("e-exclude"), .delta = .{ .exclude = fly } },
        .{ .id = try id("f-swap"), .delta = .{ .station_lost = station }, .substitution = .{
            .slot_id = bench,
            .exercise_id = press,
            .progression = replacement,
        } },
        .{ .id = try id("g-short"), .delta = .{ .budget_minutes = 29 } },
        .{ .id = try id("h-invalid"), .delta = .{ .budget_minutes = 0 } },
    } };
    const result = try compare(&arena, request);
    try expectSameJson(a, try direct(&arena, input), result.baseline);
    try t.expectEqual(8, result.scenarios.len);
    try t.expectEqual(3, result.alternatives.len);
    const rows = result.scenarios;
    try t.expect(rows[2].outcome == .unsatisfiable);
    try t.expect(rows[7].outcome == .invalid);
    try t.expect(result.select(rows[2].id) == null);
    try t.expect(result.select(try id("other")) == null);
    try t.expectEqual(rows[0].outcome.plan, rows[6].outcome.plan);
    try t.expectEqual(0, rows[1].outcome.plan);
    try t.expectEqual(0, rows[3].outcome.plan);
    const short = rows[0].diff orelse return error.MissingDiff;
    try t.expectEqual(40, short.before_minutes orelse return error.MissingTraceValue);
    try t.expectEqual(25, short.after_minutes orelse return error.MissingTraceValue);
    try t.expectEqual(4_000_000, short.before_credit[0].credit);
    try t.expectEqual(2_000_000, short.after_credit[0].credit);
    try t.expectEqual(2, short.slots.len);
    try t.expectEqual(1, short.unmet.len);
    try t.expect(short.unmet[0].slot_id.eql(accessory));
    try t.expectEqual(30, short.constraints.short_session_minutes orelse return error.MissingTraceValue);
    try t.expectEqual(40, short.constraints.hard_maximum_minutes orelse return error.MissingTraceValue);
    for (short.slots) |slot| {
        if (slot.slot_id.eql(accessory)) {
            try t.expectEqual(2, (slot.before orelse return error.MissingSlot).sets);
            try t.expect(slot.after == null);
            try t.expectEqual(.omitted, slot.reason);
        } else try t.expect((slot.after orelse return error.MissingSlot).exercise_id.eql(bench));
    }
    var swap = input.slots[0];
    swap.selection = .{ .fixed = press };
    swap.progression = replacement;
    for (rows) |row| {
        if (row.outcome != .plan) continue;
        var adjusted = input;
        const scenario = for (request.scenarios) |item| {
            if (row.id.eql(item.id)) break item;
        } else return error.UnknownScenario;
        switch (scenario.delta) {
            .budget_minutes => |minutes| adjusted.constraints.short_session_minutes = minutes,
            .extra_minutes => |minutes| adjusted.constraints.short_session_minutes = 40 + minutes,
            .priority => adjusted.priorities = &.{priority},
            .exclude => adjusted.constraints.excluded_exercise_ids = &.{fly},
            .station_lost => {
                adjusted.constraints.excluded_equipment_ids = &.{station};
                adjusted.slots = &.{ swap, input.slots[1] };
            },
        }
        const expected = try direct(&arena, adjusted);
        const actual = result.select(row.id) orelse return error.MissingPlan;
        try expectSameJson(a, expected, actual);
    }
    var reordered = request;
    const reversed = try a.dupe(@TypeOf(request.scenarios[0]), request.scenarios);
    std.mem.reverse(@TypeOf(request.scenarios[0]), reversed);
    reordered.scenarios = reversed;
    try expectSameJson(a, result, try compare(&arena, reordered));
    try t.expectEqualStrings(before, try std.json.Stringify.valueAlloc(a, input, .{}));

    try expectEquipmentAndLimits(&arena, request, bench, station);
    try expectScenarioIsolation(&arena, request, result, bench);
}

fn expectEquipmentAndLimits(arena: *std.heap.ArenaAllocator, request: Compare, bench: training.Id, station: training.Id) !void {
    const a = arena.allocator();
    const input = request.baseline;
    var equipped = request;
    equipped.scenarios = request.scenarios[0..1];
    equipped.baseline.load_equipment = &.{.{
        .slot_id = bench,
        .equipment_id = station,
        .constraint = .{ .inventory = .{ .semantics = .total, .equipment = .{ .barbell = .{
            .bar = .{ .value = try .parse("55"), .unit = .kg },
            .plates = &.{},
        } } } },
    }};
    const loaded = try compare(arena, equipped);
    const exercise = loaded.alternatives[0].prescription.exercises[0];
    try t.expectEqualStrings("55", exercise.sets[0].targetMetrics[0].value.amount);
    const wire = try std.json.Stringify.valueAlloc(a, .{
        .version = 1,
        .operation = .{ .compare = equipped },
    }, .{ .emit_null_optional_fields = false });
    const response = try workflow.run(a, wire);
    const view = try std.json.parseFromSliceLeaky(View, a, response, .{ .ignore_unknown_fields = true });
    try expectSameJson(a, loaded, view.result.object.get("comparison") orelse return error.MissingComparison);

    var capped = request;
    capped.baseline.constraints.short_session_minutes = 30;
    capped.baseline.constraints.hard_maximum_minutes = 30;
    capped.scenarios = request.scenarios[1..2];
    const limited = try compare(arena, capped);
    try t.expectEqual(1, limited.baseline.plan.slots.len);
    try t.expectEqual(0, limited.scenarios[0].outcome.plan);
    capped.baseline.constraints.hard_maximum_minutes = 45;
    const expanded = try compare(arena, capped);
    try t.expectEqual(2, expanded.alternatives[0].plan.slots.len);

    var narrow = request;
    narrow.scenarios = request.scenarios[4..5];
    narrow.baseline.options.beam_width = 1;
    var slower = input.durations[3];
    slower.minutes = 30;
    narrow.baseline.durations = &.{ input.durations[0], input.durations[1], input.durations[2], slower };
    try t.expect((try compare(arena, narrow)).scenarios[0].outcome == .search_exhausted);
}

fn expectScenarioIsolation(arena: *std.heap.ArenaAllocator, request: Compare, result: workflow.scenarios.Comparison, bench: training.Id) !void {
    const a = arena.allocator();
    const id = training.Id.parse;
    var shared = request.scenarios[5];
    if (shared.substitution) |*substitution| {
        substitution.progression.state_id = bench;
    } else return error.MissingSubstitution;
    var refused = request;
    refused.scenarios = &.{shared};
    const conflict = try compare(arena, refused);
    try t.expectEqualStrings("SharedProgression", conflict.scenarios[0].outcome.invalid);
    try t.expect(conflict.select(shared.id) == null);

    var isolated = request;
    isolated.baseline.constraints.short_session_minutes = std.math.maxInt(u16);
    isolated.scenarios = &.{
        .{ .id = try id("a"), .delta = .{ .exclude = .{ .bytes = "" } } },
        .{ .id = try id("b"), .delta = .{ .extra_minutes = 1 } },
        request.scenarios[4],
    };
    const mixed = try compare(arena, isolated);
    try t.expect(mixed.scenarios[0].outcome == .invalid);
    try t.expectEqualStrings("Overflow", mixed.scenarios[1].outcome.invalid);
    try t.expect(mixed.scenarios[2].outcome == .plan);

    const traced = try workflow.explain(arena, .{
        .version = 1,
        .detail = .detailed,
        .operation = .{ .compare = request },
    });
    try expectSameJson(a, result, traced.result.comparison);
    _ = try find((traced.trace orelse return error.MissingTrace).nodes, "selection.substitution", "press", "independent");

    var invalid = request;
    invalid.version = 2;
    try t.expectError(error.InvalidScenarios, compare(arena, invalid));
    invalid.version = 1;
    invalid.scenarios = &.{};
    try t.expectError(error.InvalidScenarios, compare(arena, invalid));
    invalid.scenarios = &.{ request.scenarios[0], request.scenarios[0] };
    try t.expectError(error.InvalidScenarios, compare(arena, invalid));
    var ninth = request.scenarios[0];
    ninth.id = try id("ninth");
    invalid.scenarios = try std.mem.concat(a, @TypeOf(ninth), &.{ request.scenarios, &.{ninth} });
    try t.expectError(error.InvalidScenarios, compare(arena, invalid));
}
