const std = @import("std");
const t = std.testing;
const policy = @import("policy.zig");
const training = @import("../training.zig");
const equipment = @import("../equipment.zig");
const canonical = @import("../canonical.zig");
const inventory = @import("../load_math.zig").inventory;
const id = training.Id{ .bytes = "lane" };

fn kg(amount: i64) training.Measurement {
    return .{ .value = .{ .mantissa = amount, .scale = 0 }, .unit = .kg };
}

fn load(amount: []const u8) canonical.Measurement {
    return .{ .amount = amount, .unit = "kg" };
}

const pair = equipment.Constraint{ .inventory = .{ .semantics = .per_hand, .equipment = .{ .dumbbells = &.{
    .{ .weight = kg(10), .count = 2 }, .{ .weight = kg(15), .count = 2 }, .{ .weight = kg(20), .count = 1 },
} } } };
const assisted = equipment.Constraint{ .inventory = .{ .semantics = .assistance, .equipment = .{ .stack = .{
    .selections = &.{ kg(10), kg(15) },
} } } };

fn completion(a: std.mem.Allocator, config: policy.Config, state: ?policy.State, constraint: equipment.Constraint) !policy.Evaluation {
    const result = try policy.recommendWithEquipment(a, config, state, id, constraint);
    const sets = try a.alloc(training.CompletedSet, result.sets.len);
    for (result.sets, sets) |prescription, *set| {
        const metrics = try a.alloc(training.Metric, prescription.targetMetrics.len);
        for (metrics, prescription.targetMetrics) |*metric, target| {
            metric.* = .{
                .code = try .parse(target.code),
                .value = try @import("../load_math.zig").parseMeasurement(target.value),
            };
        }
        set.* = .{ .kind = try .parse(prescription.kind), .status = .completed, .actual_metrics = metrics };
    }
    return policy.evaluateWithEquipment(a, config, state, .{ .exercise_id = id, .sets = sets }, constraint);
}

test "assistance decreases and paired loads increase only on attainable changes" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_]equipment.Constraint{ pair, assisted }, [_]policy.Mode{ .external, .assisted }) |constraint, mode| {
        const pulling = mode == .assisted;
        var config = policy.Config{
            .family = .load_increment,
            .mode = mode,
            .initialLoad = load(if (pulling) "15" else "10"),
            .loadIncrement = load("1"),
        };
        var state: ?policy.State = null;
        for (0..6) |_| {
            const held = try completion(a, config, state, constraint);
            try t.expectEqual(.success, held.outcome);
            try t.expectEqualStrings("progression.policy.progress_blocked", held.code);
            try t.expectEqualStrings(config.initialLoad.?.amount, held.state.data.load.?.amount);
            state = held.state;
        }
        config.loadIncrement = load("5");
        const advanced = try completion(a, config, state, constraint);
        try t.expectEqualStrings(if (pulling) "10" else "15", advanced.state.data.load.?.amount);
        const limit = try completion(a, config, advanced.state, constraint);
        try t.expectEqualStrings("progression.policy.progress_blocked", limit.code);
        try t.expectEqualStrings(advanced.state.data.load.?.amount, limit.state.data.load.?.amount);
        try t.expectError(error.InvalidInventory, policy.recommendWithEquipment(a, config, state, id, if (pulling) pair else assisted));
    }
}

test "a clipped double-progression attempt does not restart repetitions" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const config = policy.Config{ .family = .fixed_double, .target = 8, .maximum = 9, .initialLoad = load("10"), .loadIncrement = load("5") };
    var constraint = pair;
    constraint.ceiling = kg(12);
    const at_max = try completion(a, config, null, constraint);
    try t.expectEqual(9, at_max.state.data.target);
    const held = try completion(a, config, at_max.state, constraint);
    try t.expectEqualStrings("progression.policy.ceiling", held.code);
    try t.expectEqual(9, held.state.data.target);
    const advanced = try completion(a, config, held.state, pair);
    try t.expectEqual(8, advanced.state.data.target);
    try t.expectEqualStrings("15", advanced.state.data.load.?.amount);
}

test "realized top determines backoffs and inventory, not quantum, rounds targets" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const config = policy.Config{
        .family = .top_backoff,
        .workingSets = 3,
        .initialLoad = load("12.6"),
        .loadIncrement = load("4"),
        .backoffPercentage = 80,
    };
    const result = try policy.recommendWithEquipment(a, config, null, id, pair);
    try t.expectEqual(3, result.decisions.len);
    try t.expectEqualStrings("15", result.sets[0].targetMetrics[0].value.amount);
    for (result.decisions[1..]) |backoff| {
        try t.expectEqual(.eq, try inventory.compare(kg(12), backoff.requested));
        try t.expectEqual(.eq, try inventory.compare(kg(10), backoff.solution.effective));
    }
    const evaluation = try completion(a, config, null, pair);
    try t.expectEqual(.success, evaluation.outcome);
    var constrained = pair;
    constrained.max_candidates = 1;
    try t.expectError(error.LoadSearchExhausted, policy.recommendWithEquipment(a, config, null, id, constrained));
}

test "percentage reference remains independent of displayed load and holds when rounding masks progress" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var config = policy.Config{ .family = .percentage, .referenceLoad = load("13"), .loadPercentage = 80, .loadIncrement = load("1") };
    const held = try completion(a, config, null, pair);
    try t.expectEqualStrings("13", held.state.data.load.?.amount);
    try t.expectEqualStrings("progression.policy.progress_blocked", held.code);
    config.loadIncrement = load("5");
    const advanced = try completion(a, config, held.state, pair);
    try t.expectEqualStrings("18", advanced.state.data.load.?.amount);
}

test "an equipped percentage-only drop must be executable as written" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var config = policy.Config{
        .family = .load_increment,
        .initialLoad = load("20"),
        .loadIncrement = load("1"),
        .technique = .{ .kind = .drop_set, .segments = &.{.{ .repetitions = 5, .loadPercentage = 75 }} },
    };
    const stack = equipment.Constraint{ .inventory = .{ .semantics = .total, .equipment = .{ .stack = .{
        .selections = &.{ kg(10), kg(15), kg(20) },
    } } } };
    _ = try policy.recommendWithEquipment(a, config, null, id, stack);
    config.technique = .{ .kind = .drop_set, .segments = &.{.{ .repetitions = 5, .loadPercentage = 80 }} };
    try t.expectError(error.LoadInfeasible, policy.recommendWithEquipment(a, config, null, id, stack));
}

test "zero assistance holds, and assisted top/backoff remains invalid" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const stack = equipment.Constraint{ .inventory = .{ .semantics = .assistance, .equipment = .{ .stack = .{
        .selections = &.{ kg(0), kg(5) },
    } } } };
    var config = policy.Config{ .family = .load_increment, .mode = .assisted, .initialLoad = load("0"), .loadIncrement = load("1") };
    const held = try completion(a, config, null, stack);
    try t.expectEqualStrings("progression.policy.progress_blocked", held.code);
    try t.expectEqualStrings("0", held.state.data.load.?.amount);
    config.family = .top_backoff;
    try t.expectError(error.InvalidConfig, policy.recommendWithEquipment(a, config, null, id, stack));
}
