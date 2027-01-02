const std = @import("std");
const t = std.testing;
const c = @import("../canonical.zig");
const compiler = @import("compiler.zig");
const lifecycle = @import("lifecycle.zig");
const training = @import("../training.zig");

const day = c.ProgramSessionRoleDefinition{
    .id = "push",
    .items = &.{.{ .fixed = .{ .id = "main", .exerciseId = "push-up" } }},
    .adaptiveBudget = .{ .slotId = "main", .muscleId = "chest", .minimumSets = 2, .maximumSets = 4, .minutesPerSet = 2 },
};

fn block(id: []const u8) c.ProgramBlockDefinition {
    return .{
        .id = id,
        .microcycleCount = 2,
        .schedule = .{ .rotation = .{ .roleIds = &.{"push"} } },
        .sessionRoles = &.{day},
        .phase = .accumulation,
        .deload = .{ .microcycle = 1, .targetRir = 5 },
    };
}

fn document(blocks: []const c.ProgramBlockDefinition) c.ProgramDefinitionDocument {
    return .{
        .id = "custom",
        .version = "7",
        .displayName = "Custom",
        .configurationFingerprint = "auto",
        .strategy = .{ .id = compiler.strategy_id, .configVersion = 1, .config = .{ .object = .empty } },
        .authoring = .{
            .catalogId = "home",
            .catalogVersion = 2,
            .defaultPolicy = .{ .config = .{ .family = .dynamic_rir, .mode = .bodyweight, .workingSets = 4 } },
            .muscleTargets = &.{.{ .muscleId = "chest", .preferredSets = 3 }},
        },
        .blocks = blocks,
    };
}

test "compiled adaptive policy yields to scheduled deload and transitions into the next phase" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var blocks = [_]c.ProgramBlockDefinition{ block("base"), block("peak") };
    blocks[0].nextBlockId = "peak";
    blocks[1].phase = .realization;
    blocks[1].deload = null;
    const saved = try compiler.instantiate(a, .{
        .definition = document(&blocks),
        .athleteId = "person",
        .instanceId = "run",
        .lifecycle = .active,
        .configuration = .{ .object = .empty },
    });
    var input = compiler.Prepare{
        .saved = saved,
        .catalogId = "home",
        .catalogVersion = 2,
        .snapshot = .{ .as_of = try training.Timestamp.parse("2026-01-01T00:00:00Z"), .catalog = .{ .exercises = &.{} } },
    };
    const first = try compiler.prepare(a, input);
    try t.expectEqual(.accumulation, first.compose.origin.phase.?.phase);
    try t.expectEqual(4, first.compose.budget.?.maximum_sets);
    input.saved.state = lifecycle.acceptAdvancement(input.saved.state, first.on_completion) orelse return error.TestExpectedNonNull;
    const lighter = try compiler.prepare(a, input);
    try t.expectEqual(.deload, lighter.compose.origin.phase.?.phase);
    try t.expect(lighter.compose.budget == null);
    try t.expectEqual(1, lighter.compose.slots[0].progression.method.policy.config.setBudget.?);
    input.saved.state = lifecycle.acceptAdvancement(input.saved.state, lighter.on_completion) orelse return error.TestExpectedNonNull;
    const peak = try compiler.prepare(a, input);
    try t.expectEqual(.realization, peak.compose.origin.phase.?.phase);
    try t.expectEqualStrings("peak", peak.compose.origin.block_id.bytes);
    input.saved.definition.displayName = "changed";
    try t.expectError(error.InvalidDefinition, compiler.prepare(a, input));
    input.saved.definition.configurationFingerprint = "auto";
    try t.expectError(error.StateMismatch, compiler.prepare(a, input));
}

test "implicit block edges and transitive slot ordering cannot hide cycles" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    var blocks = [_]c.ProgramBlockDefinition{ block("a"), block("b") };
    blocks[1].nextBlockId = "a";
    const cycle = (try compiler.compile(arena.allocator(), document(&blocks))).invalid;
    try t.expectEqualStrings("program.cycle", cycle.code);
    try t.expectEqualStrings("/definition/blocks/1/nextBlockId", cycle.path);
    blocks[1].nextBlockId = null;
    blocks[0].sessionRoles = &.{.{ .id = "push", .items = &.{
        .{ .fixed = .{ .id = "a", .exerciseId = "one", .ordering = .{ .beforeItemIds = &.{"b"} } } },
        .{ .fixed = .{ .id = "b", .exerciseId = "two", .ordering = .{ .beforeItemIds = &.{"c"} } } },
        .{ .fixed = .{ .id = "c", .exerciseId = "three", .ordering = .{ .beforeItemIds = &.{"a"} } } },
    } }};
    const order = (try compiler.compile(arena.allocator(), document(&blocks))).invalid;
    try t.expectEqualStrings("program.cycle", order.code);
    try t.expectEqualStrings("/definition/blocks/0/sessionRoles/0/items/0/fixed/ordering", order.path);
}

test "checked authored skip restores terminal state and rejects stale or forged successors" {
    const visit = @import("visit.zig");
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const saved = try compiler.instantiate(a, .{
        .definition = document(&.{block("base")}),
        .athleteId = "person",
        .instanceId = "run",
        .lifecycle = .active,
        .configuration = .{ .object = .empty },
    });
    var request = visit.Request{ .source = .{ .authored = saved }, .action = .propose, .disposition = .skipped };
    const first = try visit.execute(a, request);
    try t.expectEqual(.skipped, first.occurrence.?.status);
    try t.expectEqualStrings("program.transition.explicit_skip", first.proposal.?.explanation_code);
    request.action = .accept;
    request.proposal = first.proposal;
    request.proposal.?.outcome.advance.complete = true;
    try t.expectError(error.StateMismatch, visit.execute(a, request));
    request.proposal = first.proposal;
    request.disposition = .completed;
    try t.expectError(error.StateMismatch, visit.execute(a, request));
    request.disposition = .skipped;
    request.source.authored.state = (try visit.execute(a, request)).state;
    try t.expectError(error.StateMismatch, visit.execute(a, request));
    request.action = .propose;
    request.proposal = null;
    const second = try visit.execute(a, request);
    request.source.authored.state = second.proposal.?.outcome.advance;
    try t.expectError(error.InvalidCursor, visit.execute(a, request));
    request.action = .validate;
    request.disposition = null;
    try t.expect((try visit.execute(a, request)).state.complete);
    request.source.authored.state.complete = false;
    try t.expectError(error.InvalidCursor, visit.execute(a, request));
    try t.expectEqual(0, saved.state.revision);
}

test "visit checks policy lanes against the resolved role before accepting progression" {
    const visit = @import("visit.zig");
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const saved = try compiler.instantiate(a, .{
        .definition = document(&.{block("base")}),
        .athleteId = "person",
        .instanceId = "run",
        .lifecycle = .active,
        .configuration = .{ .object = .empty },
    });
    const lane = visit.Lane{
        .stateId = "push/main",
        .state = .{ .data = .{
            .exerciseId = "push-up",
            .family = .dynamic_rir,
            .mode = .bodyweight,
            .target = 9,
            .workingSets = 4,
        } },
    };
    var lanes = [_]visit.Lane{ lane, lane };
    var request = visit.Request{
        .source = .{ .authored = saved },
        .action = .propose,
        .disposition = .completed,
        .lanes = lanes[0..1],
    };
    request.proposal = (try visit.execute(a, request)).proposal;
    request.action = .accept;
    try t.expectEqual(1, (try visit.execute(a, request)).state.revision);
    request.lanes = &lanes;
    try t.expectError(error.StateMismatch, visit.execute(a, request));
    request.lanes = lanes[0..1];
    lanes[0].state.data.target = 0;
    try t.expectError(error.InvalidState, visit.execute(a, request));
    lanes[0] = lane;
    lanes[0].state.data.exerciseId = "unrelated";
    try t.expectError(error.StateMismatch, visit.execute(a, request));
    lanes[0] = lane;
    lanes[0].stateId = "other/main";
    try t.expectError(error.StateMismatch, visit.execute(a, request));
}
