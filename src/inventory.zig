//! Exact, allocation-free equipment queries. All requested loads, limits and
//! results use the exercise's effective mass unit and numeric direction.
//! Less assistance therefore means progress, but still uses an at-most query.
const std = @import("std");
const p = @import("primitives.zig");
const Mass = p.Measurement;

pub const max_plate_types = 16;
pub const max_selections = 256;
pub const max_candidates = 65_536;
pub const Semantics = enum { total, per_hand, per_side, assistance };
pub const Mode = enum { nearest, at_most, at_least };
pub const Reason = enum { no_match, ceiling, missing_pair };
pub const Error = error{ InvalidInventory, InvalidQuery, IncompatibleUnit, Overflow, InexactRatio };

/// Count is the number of individual pieces owned. In a solution it is
/// the number mounted on EACH side.
pub const Plate = struct { weight: Mass, count: u16 };
pub const Barbell = struct {
    bar: Mass,
    collar_per_side: ?Mass = null,
    plates: []const Plate,
};

/// Effective resistance = displayed selection × numerator / denominator.
/// An unrepresentable fraction fails explicitly rather than being rounded.
pub const Ratio = struct {
    numerator: u16 = 1,
    denominator: u16 = 1,

    fn apply(self: Ratio, value: u128) Error!u128 {
        if (self.denominator == 0 or self.numerator == 0) return error.InvalidInventory;
        const remainder = value % self.denominator * self.numerator;
        if (remainder % self.denominator != 0) return error.InexactRatio;
        const whole = try std.math.mul(u128, value / self.denominator, self.numerator);
        return std.math.add(u128, whole, remainder / self.denominator);
    }
};

pub const Equipment = union(enum) {
    barbell: Barbell,
    dumbbells: []const Plate,
    stack: struct { selections: []const Mass, ratio: Ratio = .{} },
    /// Includes step zero (unloaded starting resistance) through steps.
    machine: struct { start: Mass, increment: Mass, steps: u16, ratio: Ratio = .{} },
};
pub const Inventory = struct { semantics: Semantics, equipment: Equipment };
pub const Query = struct {
    requested: Mass,
    mode: Mode = .nearest,
    ceiling: ?Mass = null,
    max_candidates: u32 = max_candidates,
};
pub const Solution = struct {
    requested: Mass,
    effective: Mass,
    displayed: Mass,
    semantics: Semantics,
    ceiling_limited: bool = false,
    per_side: [max_plate_types]Plate = @splat(.{
        .weight = .{ .unit = .g, .value = .{ .mantissa = 0, .scale = 0 } },
        .count = 0,
    }),
    plate_types: u8 = 0,

    pub fn plates(self: *const Solution) []const Plate {
        return self.per_side[0..self.plate_types];
    }
};
pub const Result = union(enum) { resolved: Solution, infeasible: Reason, exhausted };

// One atom is 10^-18 of the supplied unit. Even maxInt(i64) × 10^18
// fits u128. Accumulating pieces and applying ratios still need checks.
fn atoms(mass: Mass, unit: p.Unit) Error!u128 {
    if (mass.unit != unit or unit.dimension() != .mass) return error.IncompatibleUnit;
    if (mass.value.mantissa < 0 or mass.value.scale > p.Decimal.max_scale) return error.InvalidInventory;
    const raw: u128 = @intCast(mass.value.mantissa);
    return raw * std.math.pow(u128, 10, p.Decimal.max_scale - mass.value.scale);
}

fn measurement(value: u128, unit: p.Unit) Error!Mass {
    var raw = value;
    var scale = p.Decimal.max_scale;
    while (scale > 0 and raw % 10 == 0) : (scale -= 1) raw /= 10;
    const mantissa = std.math.cast(i64, raw) orelse return error.Overflow;
    return .{ .unit = unit, .value = .{ .mantissa = mantissa, .scale = scale } };
}

pub fn compare(a: Mass, b: Mass) Error!std.math.Order {
    return std.math.order(try atoms(a, a.unit), try atoms(b, a.unit));
}

const Candidate = struct {
    effective: u128,
    displayed: u128,
    counts: [max_plate_types]u16 = @splat(0),
    pieces: u32 = 0,
};

const Search = struct {
    query: Query,
    target: u128,
    ceiling: ?u128,
    best: ?Candidate = null,
    blocked_distance: ?u128 = null,
    above_machine: bool = false,
    examined: u32 = 0,

    fn consider(self: *Search, candidate: Candidate) error{Exhausted}!void {
        if (self.examined == self.query.max_candidates) return error.Exhausted;
        self.examined += 1;
        const amount = candidate.effective;
        switch (self.query.mode) {
            .nearest => {},
            .at_least => if (amount < self.target) return,
            .at_most => if (amount > self.target) return,
        }
        if (self.ceiling) |limit| {
            if (amount > limit) {
                const gap = distance(amount, self.target);
                self.blocked_distance = @min(gap, self.blocked_distance orelse gap);
                return;
            }
        }
        if (self.best) |current| {
            const left = distance(amount, self.target);
            const right = distance(current.effective, self.target);
            if (left > right) return;
            // Match legacy half-up ties, then minimize the number of plates
            // and prefer the heaviest denominations regardless of input order.
            if (left == right) {
                if (amount < current.effective) return;
                if (amount == current.effective) {
                    if (candidate.pieces > current.pieces) return;
                    if (candidate.pieces == current.pieces and
                        std.mem.order(u16, &candidate.counts, &current.counts) != .gt) return;
                }
            }
        }
        self.best = candidate;
    }
};

fn distance(a: u128, b: u128) u128 {
    return @max(a, b) - @min(a, b);
}

const Denomination = struct {
    weight: u128,
    count: u16,

    fn heavier(_: void, a: Denomination, b: Denomination) bool {
        return a.weight > b.weight;
    }
};

/// Combine equal denominations before counting pairs, including differently
/// scaled decimal representations of the same weight.
fn collect(items: []const Plate, storage: []Denomination, unit: p.Unit) Error![]Denomination {
    if (items.len > storage.len) return error.InvalidInventory;
    for (items, 0..) |item, i| {
        const weight = try atoms(item.weight, unit);
        if (weight == 0) return error.InvalidInventory;
        storage[i] = .{ .weight = weight, .count = item.count };
    }
    std.mem.sort(Denomination, storage[0..items.len], {}, Denomination.heavier);
    var n: usize = 0;
    for (storage[0..items.len]) |item| {
        if (n != 0 and storage[n - 1].weight == item.weight) {
            storage[n - 1].count = try std.math.add(u16, storage[n - 1].count, item.count);
        } else {
            storage[n] = item;
            n += 1;
        }
    }
    return storage[0..n];
}

const SearchError = Error || error{Exhausted};

fn bars(search: *Search, barbell: Barbell, side: bool, stock: []const Denomination) SearchError!void {
    const unit = search.query.requested.unit;
    const bar = try atoms(barbell.bar, unit);
    if (bar == 0) return error.InvalidInventory;
    const collar = if (barbell.collar_per_side) |mass| try atoms(mass, unit) else 0;
    // Three input masses fit u128 even at maxInt(i64) × 10^18 each.
    const base = bar + 2 * collar;
    if (side and base % 2 != 0) return error.InexactRatio;
    var candidate = Candidate{ .effective = if (side) base / 2 else base, .displayed = 0 };
    // Mixed-radix counter, with one digit per denomination in pairs.
    // Maintaining the sum avoids rescanning every piece on every candidate.
    while (true) {
        candidate.displayed = candidate.effective;
        try search.consider(candidate);
        for (stock, 0..) |item, i| {
            const step = if (side) item.weight else item.weight * 2;
            if (candidate.counts[i] < item.count / 2) {
                candidate.counts[i] += 1;
                candidate.pieces += 1;
                candidate.effective = try std.math.add(u128, candidate.effective, step);
                break;
            }
            // These pieces were previously added with checked arithmetic.
            candidate.effective -= step * candidate.counts[i];
            candidate.pieces -= candidate.counts[i];
            candidate.counts[i] = 0;
        } else break;
    }
}

fn enumerate(search: *Search, inventory: Inventory, stock: []const Denomination) SearchError!void {
    const unit = search.query.requested.unit;
    switch (inventory.equipment) {
        .barbell => |barbell| {
            if (inventory.semantics != .total and inventory.semantics != .per_side)
                return error.InvalidInventory;
            try bars(search, barbell, inventory.semantics == .per_side, stock);
        },
        .dumbbells => {
            if (inventory.semantics != .total and inventory.semantics != .per_hand)
                return error.InvalidInventory;
            for (stock) |item| {
                if (item.count < 2) continue;
                const amount = if (inventory.semantics == .total) item.weight * 2 else item.weight;
                try search.consider(.{ .displayed = item.weight, .effective = amount });
            }
        },
        .stack => |stack| {
            if (stack.selections.len > max_selections) return error.InvalidInventory;
            _ = try stack.ratio.apply(0);
            // Validate the entire vector before a budget can interrupt ranking.
            var candidates: [max_selections]struct { displayed: u128, effective: u128 } = undefined;
            for (stack.selections, 0..) |mass, i| {
                const displayed = try atoms(mass, unit);
                candidates[i] = .{ .displayed = displayed, .effective = try stack.ratio.apply(displayed) };
            }
            for (candidates[0..stack.selections.len]) |item| {
                try search.consider(.{ .displayed = item.displayed, .effective = item.effective });
            }
        },
        .machine => |machine| {
            const start = try atoms(machine.start, unit);
            const step = try atoms(machine.increment, unit);
            if (step == 0) return error.InvalidInventory;
            const effective_start = try machine.ratio.apply(start);
            const effective_step = try machine.ratio.apply(step);
            const span = try std.math.mul(u128, machine.steps, effective_step);
            search.above_machine = search.target > try std.math.add(u128, effective_start, span);
            for (0..@as(usize, machine.steps) + 1) |i| {
                try search.consider(.{
                    .displayed = try std.math.add(u128, start, try std.math.mul(u128, i, step)),
                    .effective = try std.math.add(u128, effective_start, try std.math.mul(u128, i, effective_step)),
                });
            }
        },
    }
}

/// Validate every inventory row without searching the combinations. A zero
/// budget stops enumeration immediately after structural and unit checks.
pub fn validate(inventory: Inventory) Error!void {
    const unit: p.Unit = switch (inventory.equipment) {
        .barbell => |barbell| barbell.bar.unit,
        .dumbbells => |pairs| if (pairs.len == 0) .kg else pairs[0].weight.unit,
        .stack => |stack| if (stack.selections.len == 0) .kg else stack.selections[0].unit,
        .machine => |machine| machine.start.unit,
    };
    _ = try solve(inventory, .{
        .requested = .{ .unit = unit, .value = .{ .mantissa = 0, .scale = 0 } },
        .max_candidates = 0,
    });
}

/// A partial search has no winning solution. Query bounds count complete
/// configurations, including candidates later filtered out by mode or ceiling.
pub fn solve(inventory: Inventory, query: Query) Error!Result {
    if (query.max_candidates > max_candidates or query.requested.value.mantissa < 0 or
        query.requested.value.scale > p.Decimal.max_scale) return error.InvalidQuery;
    const unit = query.requested.unit;
    var search = Search{
        .query = query,
        .target = try atoms(query.requested, unit),
        .ceiling = if (query.ceiling) |limit| try atoms(limit, unit) else null,
    };
    var storage: [max_selections]Denomination = undefined;
    const stock: []const Denomination = switch (inventory.equipment) {
        .barbell => |barbell| try collect(barbell.plates, storage[0..max_plate_types], unit),
        .dumbbells => |items| try collect(items, &storage, unit),
        else => &.{},
    };
    enumerate(&search, inventory, stock) catch |err| switch (err) {
        error.Exhausted => return .exhausted,
        else => |failure| return failure,
    };
    const best = search.best orelse {
        if (search.blocked_distance != null) return .{ .infeasible = .ceiling };
        if (inventory.equipment == .dumbbells and search.examined == 0)
            return .{ .infeasible = .missing_pair };
        if (inventory.equipment == .machine and query.mode == .at_least)
            return .{ .infeasible = .ceiling };
        return .{ .infeasible = .no_match };
    };
    var solution = Solution{
        .requested = query.requested,
        .semantics = inventory.semantics,
        .effective = try measurement(best.effective, unit),
        .displayed = try measurement(best.displayed, unit),
        // Every blocked candidate is above every eligible one, so equal
        // distance would have won the standard higher-load tie break.
        .ceiling_limited = search.above_machine or
            (search.ceiling != null and search.target > search.ceiling.?) or
            (search.blocked_distance != null and
                search.blocked_distance.? <= distance(best.effective, search.target)),
    };
    if (inventory.equipment == .barbell) {
        for (stock, 0..) |item, i| {
            if (best.counts[i] == 0) continue;
            solution.per_side[solution.plate_types] = .{
                .weight = try measurement(item.weight, unit),
                .count = best.counts[i],
            };
            solution.plate_types += 1;
        }
    }
    return .{ .resolved = solution };
}

test {
    _ = @import("inventory_test.zig");
}
