const std = @import("std");
const t = std.testing;
const p = @import("primitives.zig");
const programming = @import("programming.zig");
const equipment = programming.equipment;
const execution = @import("execution.zig");
const inventory = @import("load_math.zig").inventory;
const training = @import("training.zig");
const when = p.Timestamp{ .bytes = "2026-12-19T12:00:00Z" };
const bar = p.Id{ .bytes = "barbell" };
const bench = p.Id{ .bytes = "bench" };
const lane = p.Id{ .bytes = "main" };
fn lb(value: i64) p.Measurement {
    return .{ .value = .{ .mantissa = value, .scale = 0 }, .unit = .lb };
}
const stock = [_]inventory.Plate{
    .{ .weight = lb(45), .count = 2 },                                                     .{ .weight = lb(25), .count = 2 },
    .{ .weight = .{ .value = .{ .mantissa = 25, .scale = 1 }, .unit = .lb }, .count = 2 },
};
const binding = equipment.Binding{ .equipment_id = bar, .slot_id = lane, .constraint = .{ .inventory = .{ .semantics = .total, .equipment = .{ .barbell = .{ .bar = lb(45), .plates = &stock } } } } };
const slot = programming.ExerciseSlot{
    .exercise_id = bench,
    .slot_id = lane,
    .state_id = lane,
    .progression = .{ .policy = .{ .config = .{
        .family = .load_increment,
        .initialLoad = .{ .amount = "187.3", .unit = "lb" },
        .loadIncrement = .{ .amount = "1", .unit = "lb" },
    } } },
};
const request = programming.RecommendationRequest{
    .as_of = when,
    .slots = &.{slot},
    .catalog = .{ .exercises = &.{.{ .id = bench, .equipment_ids = &.{bar} }} },
    .available_equipment_ids = &.{bar},
    .load_equipment = &.{binding},
};

test "equipment snapshot governs working sets, ramps and evaluation after inventory changes" {
    var items = stock;
    var selected = binding;
    selected.constraint.inventory.equipment.barbell.plates = &items;
    var input = request;
    input.load_equipment = (&selected)[0..1];
    var result = try programming.recommendFixedSession(t.allocator, input);
    defer result.deinit();
    items[0].count = 0;
    try t.expectEqualStrings(equipment.strategy_id, result.recommendation.programming.?.strategy.id);
    try t.expect(result.recommendation.exercises[0].programming.?.config.object.contains("initialLoad"));
    const load = result.loads[0][0];
    try t.expectEqual(.eq, try inventory.compare(load.requested, .{ .value = try .parse("187.3"), .unit = .lb }));
    try t.expectEqual(185, load.solution.effective.value.mantissa);
    try t.expectEqual(2, load.solution.plates().len);
    try t.expectEqualStrings("185", result.recommendation.exercises[0].sets[0].targetMetrics[0].value.amount);
    var session = try execution.build(t.allocator, result.recommendation, .{ .exercises = &.{.{ .demand = .heavy }} });
    defer session.deinit();
    const sets = session.plan.recommendation.exercises[0].sets;
    try t.expectEqual(3, sets.len);
    try t.expectEqualStrings("50", sets[0].targetMetrics[1].value.amount);
    try t.expectEqualStrings("140", sets[1].targetMetrics[1].value.amount);
    try t.expectEqual(2, session.plan.steps[1].ramp_load.?.solution.plates().len);
    const actuals = [_]training.Metric{
        .{ .code = try .parse("load"), .value = lb(185) },
        .{ .code = try .parse("repetitions"), .value = .{ .value = try .parse("8"), .unit = .count } },
    };
    var evaluated = try programming.evaluateFixedSession(t.allocator, result.recommendation, .{
        .id = try .parse("done"),
        .started_at = when,
        .completed_at = when,
        .exercises = &.{.{ .exercise_id = bench, .sets = &.{.{ .kind = try .parse("working"), .actual_metrics = &actuals, .status = .completed }} }},
    });
    defer evaluated.deinit();
    try t.expectEqualStrings("progression.policy.progress_blocked", evaluated.evaluation.explanations[0].code);
}

test "invalid bindings and unachievable equipment do not fall back to legacy rounding" {
    var input = request;
    var selected = binding;
    input.load_equipment = (&selected)[0..1];
    selected.equipment_id = try .parse("unavailable");
    try t.expectError(error.EquipmentUnavailable, programming.recommendFixedSession(t.allocator, input));
    selected = binding;
    selected.constraint.max_candidates = 1;
    try t.expectError(error.LoadSearchExhausted, programming.recommendFixedSession(t.allocator, input));
    selected = binding;
    selected.constraint.ceiling = lb(40);
    try t.expectError(error.LoadCeiling, programming.recommendFixedSession(t.allocator, input));
    selected = binding;
    selected.constraint.inventory.equipment.barbell.plates = &.{};
    var result = try programming.recommendFixedSession(t.allocator, input);
    defer result.deinit();
    var session = try execution.build(t.allocator, result.recommendation, .{ .exercises = &.{.{ .demand = .heavy }} });
    defer session.deinit();
    try t.expect(session.plan.omitted_ramps);
    try t.expectEqual(1, session.plan.steps.len);
    try t.expectEqualStrings("45", session.plan.recommendation.exercises[0].sets[0].targetMetrics[0].value.amount);
}

test "assisted primers increase assistance and retain the displayed stack setting" {
    var assisted = slot;
    assisted.progression.policy.config.mode = .assisted;
    if (assisted.progression.policy.config.initialLoad) |*value| value.amount = "20" else return error.TestExpectedNonNull;
    const stack = try p.Id.parse("stack");
    const grid = equipment.Binding{
        .slot_id = lane,
        .equipment_id = stack,
        .constraint = .{ .inventory = .{ .semantics = .assistance, .equipment = .{ .stack = .{
            .selections = &.{ lb(40), lb(50), lb(60) },
            .ratio = .{ .numerator = 1, .denominator = 2 },
        } } } },
    };
    var result = try programming.recommendFixedSession(t.allocator, .{
        .as_of = when,
        .slots = (&assisted)[0..1],
        .catalog = .{ .exercises = &.{.{ .id = bench }} },
        .available_equipment_ids = &.{stack},
        .load_equipment = &.{grid},
    });
    defer result.deinit();
    var session = try execution.build(t.allocator, result.recommendation, .{ .exercises = &.{.{ .demand = .heavy }} });
    defer session.deinit();
    try t.expectEqual(3, session.plan.steps.len);
    try t.expectEqual(60, session.plan.steps[0].ramp_load.?.solution.displayed.value.mantissa);
    try t.expectEqual(25, session.plan.steps[1].ramp_load.?.solution.effective.value.mantissa);
    try t.expectEqualStrings("assistance", session.plan.recommendation.exercises[0].sets[0].targetMetrics[1].code);
}

test "catalog scope and load-bearing equipment must agree with the binding" {
    var input = request;
    input.catalog = .{ .exercises = &.{.{ .id = bench, .knowledge = .{ .trackingDimensions = &.{.{ .metricCode = "load", .scope = .per_hand }} } }} };
    try t.expectError(error.IncompatibleProgression, programming.recommendFixedSession(t.allocator, input));
    input.catalog = .{ .exercises = &.{.{ .id = bench, .knowledge = .{ .equipmentRequirements = &.{.{ .equipmentId = "rack", .role = .load_bearing }} } }} };
    input.available_equipment_ids = &.{ bar, try .parse("rack") };
    try t.expectError(error.IncompatibleProgression, programming.recommendFixedSession(t.allocator, input));
}

test "mixed lanes retain explicit unbound entries and reject mismatched snapshot slots" {
    var other = slot;
    other.slot_id = try .parse("other");
    other.state_id = other.slot_id;
    var input = request;
    input.slots = &.{ other, slot };
    var owned = try programming.recommendFixedSession(t.allocator, input);
    defer owned.deinit();
    try t.expectEqual(0, owned.loads[0].len);
    try t.expectEqual(1, owned.loads[1].len);
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const grids = try equipment.read(arena.allocator(), owned.recommendation);
    try t.expect(grids[0] == null and grids[1] != null);
    var tampered = owned.recommendation;
    tampered.exercises = &.{ owned.recommendation.exercises[1], owned.recommendation.exercises[0] };
    try t.expectError(error.InvalidInventory, equipment.read(arena.allocator(), tampered));
}

test "custom exercise prescription binds load only within a complete available setup" {
    var input = request;
    input.catalog = .{ .exercises = &.{.{ .id = bench, .knowledge = .{
        .equipmentConfigurations = &.{ &.{ "barbell", "bench" }, &.{ "cable", "handle" } },
        .modalities = &.{ "strength", "conditioning" },
        .loadingMode = .external_load,
    } }} };
    try t.expectError(error.EquipmentUnavailable, programming.recommendFixedSession(t.allocator, input));
    input.available_equipment_ids = &.{ bar, try .parse("cable"), try .parse("handle") };
    try t.expectError(error.EquipmentUnavailable, programming.recommendFixedSession(t.allocator, input));
    input.available_equipment_ids = &.{ bar, bench };
    var result = try programming.recommendFixedSession(t.allocator, input);
    defer result.deinit();
    try t.expectEqualStrings("185", result.recommendation.exercises[0].sets[0].targetMetrics[0].value.amount);
}
