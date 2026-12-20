const std = @import("std");
const t = std.testing;
const inv = @import("inventory.zig");
const p = @import("primitives.zig");

fn lb(amount: []const u8) p.Measurement {
    return .{ .unit = .lb, .value = p.Decimal.parse(amount) catch unreachable };
}

fn expectLoad(expected: []const u8, actual: p.Measurement) !void {
    try t.expectEqual(.eq, try inv.compare(lb(expected), actual));
}

const plates = [_]inv.Plate{
    .{ .weight = lb("25"), .count = 2 },
    .{ .weight = lb("2.5"), .count = 2 },
    .{ .weight = lb("45"), .count = 2 },
};
const bar = inv.Inventory{ .semantics = .total, .equipment = .{ .barbell = .{
    .bar = lb("45"),
    .plates = &plates,
} } };

test "finite barbell nearest, upper, lower and exact symmetric breakdown" {
    const nearest = (try inv.solve(bar, .{ .requested = lb("187.3") })).resolved;
    try expectLoad("187.3", nearest.requested);
    try expectLoad("185", nearest.effective);
    try t.expectEqual(2, nearest.plates().len);
    const up = (try inv.solve(bar, .{ .requested = lb("187.3"), .mode = .at_least })).resolved;
    try expectLoad("190", up.effective);
    try t.expectEqual(3, up.plates().len);
    for (up.plates(), [_][]const u8{ "45", "25", "2.5" }) |plate, expected| {
        try expectLoad(expected, plate.weight);
        try t.expectEqual(1, plate.count);
    }
    const down = (try inv.solve(bar, .{ .requested = lb("189.9"), .mode = .at_most })).resolved;
    try expectLoad("185", down.effective);
    try t.expectEqual(.no_match, (try inv.solve(bar, .{ .requested = lb("44"), .mode = .at_most })).infeasible);
    try t.expectEqual(.no_match, (try inv.solve(bar, .{ .requested = lb("191"), .mode = .at_least })).infeasible);
    try expectLoad("45", (try inv.solve(bar, .{ .requested = lb("44") })).resolved.effective);
}

test "collars, microplates, pooled mates, unmatched weights and per-side loads" {
    var setup = bar;
    setup.equipment.barbell.collar_per_side = lb("0.5");
    setup.equipment.barbell.plates = &.{
        .{ .weight = lb("0.125"), .count = 1 },
        .{ .weight = lb("0.1250"), .count = 1 },
        .{ .weight = lb("45"), .count = 1 },
    };
    const total = (try inv.solve(setup, .{ .requested = lb("136") })).resolved;
    try expectLoad("46.25", total.effective);
    try t.expectEqual(1, total.plates().len);
    try expectLoad("0.125", total.plates()[0].weight);
    setup.semantics = .per_side;
    try expectLoad("23.125", (try inv.solve(setup, .{ .requested = lb("68") })).resolved.effective);
}

test "ties prefer higher then fewer pieces then heaviest independently of input order" {
    try expectLoad("190", (try inv.solve(bar, .{ .requested = lb("187.5") })).resolved.effective);
    var setup = bar;
    var stock = [_]inv.Plate{
        .{ .weight = lb("10"), .count = 4 },
        .{ .weight = lb("15"), .count = 2 },
        .{ .weight = lb("5"), .count = 2 },
        .{ .weight = lb("20"), .count = 2 },
    };
    setup.equipment.barbell.plates = &stock;
    const fewest = (try inv.solve(setup, .{ .requested = lb("85") })).resolved;
    try t.expectEqual(1, fewest.plates().len);
    try expectLoad("20", fewest.plates()[0].weight);
    setup.equipment.barbell.plates = stock[0..3];
    for (0..2) |_| {
        const result = (try inv.solve(setup, .{ .requested = lb("85") })).resolved;
        try expectLoad("15", result.plates()[0].weight);
        std.mem.reverse(inv.Plate, stock[0..3]);
    }
}

test "a partial bounded search never returns its provisional best" {
    for ([_]u32{ 0, 1, 7 }) |budget| {
        const result = try inv.solve(bar, .{ .requested = lb("45"), .max_candidates = budget });
        try t.expect(result == .exhausted);
    }
    try expectLoad("45", (try inv.solve(bar, .{ .requested = lb("45"), .max_candidates = 8 })).resolved.effective);
    try t.expectError(error.InvalidQuery, inv.solve(bar, .{ .requested = lb("45"), .max_candidates = inv.max_candidates + 1 }));
}

test "finite dumbbell pairs require a mate and distinguish each from total" {
    var pair = inv.Inventory{ .semantics = .per_hand, .equipment = .{ .dumbbells = &.{
        .{ .weight = lb("10"), .count = 1 },
    } } };
    try t.expectEqual(.missing_pair, (try inv.solve(pair, .{ .requested = lb("10") })).infeasible);
    pair.equipment.dumbbells = &.{
        .{ .weight = lb("10"), .count = 2 },
        .{ .weight = lb("15"), .count = 1 },
    };
    try expectLoad("10", (try inv.solve(pair, .{ .requested = lb("15") })).resolved.effective);
    pair.semantics = .total;
    const total = (try inv.solve(pair, .{ .requested = lb("15") })).resolved;
    try expectLoad("10", total.displayed);
    try expectLoad("20", total.effective);
    pair.semantics = .per_side;
    try t.expectError(error.InvalidInventory, inv.validate(pair));
}

test "assisted stack handles exact ratio, numeric direction and a hard ceiling" {
    var stack = inv.Inventory{ .semantics = .assistance, .equipment = .{ .stack = .{
        .selections = &.{ lb("35"), lb("20"), lb("27.5") },
        .ratio = .{ .numerator = 1, .denominator = 2 },
    } } };
    const down = (try inv.solve(stack, .{ .requested = lb("14"), .mode = .at_most })).resolved;
    try expectLoad("13.75", down.effective);
    try expectLoad("27.5", down.displayed);
    const limited = try inv.solve(stack, .{ .requested = lb("14"), .mode = .at_least, .ceiling = lb("15") });
    try t.expectEqual(.ceiling, limited.infeasible);
    stack.equipment.stack.ratio.denominator = 3;
    try t.expectError(error.InexactRatio, inv.validate(stack));
    stack.equipment.stack.ratio.denominator = 0;
    try t.expectError(error.InvalidInventory, inv.validate(stack));
}

test "machine starts at a nonzero offset and never exceeds the last step" {
    const machine = inv.Inventory{ .semantics = .total, .equipment = .{ .machine = .{
        .start = lb("7.5"),
        .increment = lb("3.125"),
        .steps = 4,
    } } };
    try expectLoad("10.625", (try inv.solve(machine, .{ .requested = lb("10") })).resolved.effective);
    try expectLoad("20", (try inv.solve(machine, .{ .requested = lb("23") })).resolved.effective);
    try t.expectEqual(.ceiling, (try inv.solve(machine, .{ .requested = lb("23"), .mode = .at_least })).infeasible);
    try expectLoad("16.875", (try inv.solve(machine, .{ .requested = lb("23"), .ceiling = lb("19") })).resolved.effective);
}

test "inventory bounds and candidate limits include their endpoints" {
    const pieces = [_]inv.Plate{.{ .weight = lb("5"), .count = 0 }} ** (inv.max_selections + 1);
    const selections = [_]p.Measurement{lb("5")} ** (inv.max_selections + 1);
    var setup = bar;
    for (inv.max_plate_types - 1..inv.max_plate_types + 2) |n| {
        setup.equipment.barbell.plates = pieces[0..n];
        if (n > inv.max_plate_types) try t.expectError(error.InvalidInventory, inv.validate(setup)) else try inv.validate(setup);
    }
    for (inv.max_selections - 1..inv.max_selections + 2) |n| {
        const stack = inv.Inventory{ .semantics = .total, .equipment = .{ .stack = .{ .selections = selections[0..n] } } };
        const pairs = inv.Inventory{ .semantics = .per_hand, .equipment = .{ .dumbbells = pieces[0..n] } };
        for ([_]inv.Inventory{ stack, pairs }) |item| {
            if (n > inv.max_selections) try t.expectError(error.InvalidInventory, inv.validate(item)) else try inv.validate(item);
        }
    }
    const machine = inv.Inventory{ .semantics = .total, .equipment = .{ .machine = .{
        .start = lb("1"),
        .increment = lb("1"),
        .steps = 65535,
    } } };
    try t.expect((try inv.solve(machine, .{ .requested = lb("1"), .max_candidates = inv.max_candidates - 1 })) == .exhausted);
    try expectLoad("65536", (try inv.solve(machine, .{ .requested = lb("65536") })).resolved.effective);
}

test "invalid units, negative values and arithmetic errors are distinct from infeasibility" {
    var wrong = lb("10");
    wrong.unit = .kg;
    try t.expectError(error.IncompatibleUnit, inv.solve(bar, .{ .requested = wrong }));
    wrong.unit = .count;
    try t.expectError(error.IncompatibleUnit, inv.solve(bar, .{ .requested = lb("10"), .ceiling = wrong }));
    try t.expectError(error.InvalidQuery, inv.solve(bar, .{ .requested = lb("-1") }));
    var setup = bar;
    setup.equipment.barbell.plates = &.{.{ .weight = lb("0"), .count = 2 }};
    try t.expectError(error.InvalidInventory, inv.validate(setup));
    setup.equipment.barbell.plates = &.{.{ .weight = lb("9223372036854775807"), .count = 100 }};
    try t.expectError(error.Overflow, inv.solve(setup, .{ .requested = lb("45") }));
}

test "ceiling explanations distinguish a blocked tie, a distant candidate and physical maximum" {
    const tied = try inv.solve(bar, .{ .requested = lb("187.5"), .ceiling = lb("188") });
    try t.expect(tied.resolved.ceiling_limited);
    try expectLoad("185", tied.resolved.effective);
    const closer = try inv.solve(bar, .{ .requested = lb("187.3"), .ceiling = lb("188") });
    try t.expect(!closer.resolved.ceiling_limited);
    const machine = inv.Inventory{ .semantics = .assistance, .equipment = .{ .machine = .{
        .start = lb("10"),
        .increment = lb("5"),
        .steps = 2,
        .ratio = .{ .denominator = 2 },
    } } };
    const clipped = try inv.solve(machine, .{ .requested = lb("11") });
    try t.expect(clipped.resolved.ceiling_limited);
    try expectLoad("10", clipped.resolved.effective);
    try expectLoad("20", clipped.resolved.displayed);
}

test "extreme assembled weights and unrepresentable side fractions fail safely" {
    var setup = bar;
    const max = lb("9223372036854775807");
    setup.equipment.barbell = .{ .bar = max, .collar_per_side = max, .plates = &.{} };
    try t.expectError(error.Overflow, inv.solve(setup, .{ .requested = max }));
    setup.semantics = .per_side;
    try t.expectError(error.Overflow, inv.solve(setup, .{ .requested = max }));
    setup.equipment.barbell.bar = lb("0.000000000000000001");
    try t.expectError(error.InexactRatio, inv.solve(setup, .{ .requested = max }));
    const machine = inv.Inventory{ .semantics = .total, .equipment = .{ .machine = .{
        .start = max,
        .increment = max,
        .steps = 65535,
    } } };
    try t.expectError(error.Overflow, inv.validate(machine));
}

test "small finite barbell matches independent exhaustive numeric search across all modes" {
    var setup = bar;
    setup.equipment.barbell.plates = &.{
        .{ .weight = lb("3"), .count = 5 },
        .{ .weight = lb("7"), .count = 6 },
        .{ .weight = lb("1"), .count = 1 },
    };
    for ([_]inv.Mode{ .nearest, .at_most, .at_least }) |mode| {
        for (40..106) |target| {
            var best: ?usize = null;
            var gap: usize = std.math.maxInt(usize);
            for (0..3) |small| {
                for (0..4) |large| {
                    const amount = 45 + 6 * small + 14 * large;
                    if (amount > 90) continue;
                    if (mode == .at_least and amount < target) continue;
                    if (mode == .at_most and amount > target) continue;
                    const delta = @max(target, amount) - @min(target, amount);
                    if (delta < gap or (delta == gap and amount > best.?)) {
                        best = amount;
                        gap = delta;
                    }
                }
            }
            const result = try inv.solve(setup, .{
                .requested = .{ .unit = .lb, .value = .{ .mantissa = @intCast(target), .scale = 0 } },
                .mode = mode,
                .ceiling = lb("90"),
            });
            if (best) |expected| {
                try t.expectEqual(@as(i64, @intCast(expected)), result.resolved.effective.value.mantissa);
                var assembled: i64 = 45;
                for (result.resolved.plates()) |piece| {
                    try t.expect(piece.weight.value.mantissa != 1);
                    assembled += 2 * piece.weight.value.mantissa * piece.count;
                }
                try t.expectEqual(@as(i64, @intCast(expected)), assembled);
            } else try t.expect(result == .infeasible);
        }
    }
}
