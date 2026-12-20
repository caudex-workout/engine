const std = @import("std");
const workflow = @import("caudex").adaptive_workflow;
const training = @import("caudex").training;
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
    const method = @import("caudex").progression.Method{ .policy = .{ .config = .{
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
    try t.expect(concise.trace.?.nodes.len < nodes.len);
    try expectSameJson(a, plain.result, concise.result);
    const session = detailed.result.object.get("session").?.object;
    for (trace.sources, 0..) |source, i| {
        for (trace.sources[0..i]) |prior| {
            try t.expect(!std.mem.eql(u8, source.kind, prior.kind) or
                !std.mem.eql(u8, source.id, prior.id));
        }
        if (!std.mem.eql(u8, source.kind, "explanation")) continue;
        for (session.get("explanations").?.array.items) |explanation| {
            if (std.mem.eql(u8, explanation.object.get("id").?.string, source.id)) break;
        } else return error.MissingExplanation;
    }
    for (nodes, 0..) |node, index| {
        if (node.parent) |parent| try t.expect(parent < index);
        if (node.source) |source| try t.expect(source < trace.sources.len);
    }
    const target = try find(nodes, "volume.target", null, null);
    try t.expectEqualStrings("chest", nodes[target].muscle_id.?);
    inline for (.{ "bench", "fly" }, .{ "fixed", "optimized" }) |name, kind| {
        const selection = try find(nodes, "planning.selection." ++ kind, name, null);
        try expectAncestor(nodes, selection, target);
        const sets = try find(nodes, "prescription.sets", name, null);
        try expectAncestor(nodes, sets, selection);
        try t.expectEqualStrings("2", nodes[sets].after.?);
        const load = try find(nodes, "prescription.metric", name, "load");
        try expectAncestor(nodes, load, sets);
        try t.expectEqualStrings("40", nodes[load].after.?);
        try t.expectEqualStrings("kg", nodes[load].unit.?);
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
    const failure = impossible.trace.?.nodes;
    _ = try find(failure, "planning.infeasible", null, "required_slot_has_no_eligible_candidate");
    _ = try find(failure, "planning.excluded", "fly", "excluded");

    var optional = input.slots[1];
    optional.presence = .optional;
    input.slots = &.{ input.slots[0], optional };
    const reduced = try run(a, input, "detailed");
    const omission = try find(reduced.trace.?.nodes, "planning.slot.optional_omitted", null, "no_eligible_candidate");
    try t.expectEqualStrings("accessory", reduced.trace.?.nodes[omission].slot_id.?);
}
