//! Host-selected, session-local equipment. Structural planning still selects
//! exercises by equipment ID. Only the selected lane consumes its load grid.
const std = @import("std");
const p = @import("primitives.zig");
const canonical = @import("canonical.zig");
const inventory_api = @import("load_math.zig").inventory;

pub const Error = error{
    LoadInfeasible,
    LoadCeiling,
    LoadSearchExhausted,
    InvalidInventory,
    IncompatibleUnit,
    Overflow,
};

pub const Decision = struct {
    requested: p.Measurement,
    solution: inventory_api.Solution,
    reason: enum { exact, rounded, ceiling, progress_blocked },

    pub fn measurement(self: Decision, allocator: std.mem.Allocator) !canonical.Measurement {
        const effective = self.solution.effective;
        var buffer: [64]u8 = undefined;
        return .{ .amount = try allocator.dupe(u8, try effective.value.format(&buffer)), .unit = effective.unit.code() };
    }
};

pub const Constraint = struct {
    inventory: inventory_api.Inventory,
    mode: inventory_api.Mode = .nearest,
    ceiling: ?p.Measurement = null,
    max_candidates: u32 = inventory_api.max_candidates,

    pub fn resolve(self: Constraint, requested: p.Measurement) Error!Decision {
        return self.resolveMode(requested, self.mode);
    }

    pub fn resolveMode(self: Constraint, requested: p.Measurement, mode: inventory_api.Mode) Error!Decision {
        const result = inventory_api.solve(self.inventory, .{
            .requested = requested,
            .mode = mode,
            .ceiling = self.ceiling,
            .max_candidates = self.max_candidates,
        }) catch |err| return switch (err) {
            error.IncompatibleUnit => error.IncompatibleUnit,
            error.Overflow => error.Overflow,
            else => error.InvalidInventory,
        };
        const solution = switch (result) {
            .resolved => |value| value,
            .infeasible => |reason| return if (reason == .ceiling) error.LoadCeiling else error.LoadInfeasible,
            .exhausted => return error.LoadSearchExhausted,
        };
        const exact = (inventory_api.compare(requested, solution.effective) catch return error.InvalidInventory) == .eq;
        return .{ .requested = requested, .solution = solution, .reason = if (solution.ceiling_limited) .ceiling else if (exact) .exact else .rounded };
    }
};

pub const Binding = struct {
    slot_id: p.Id,
    equipment_id: p.Id,
    constraint: Constraint,

    /// Explicit load-bearing roles take precedence over legacy equipment
    /// lists. A support item cannot supply a different movement's load grid.
    pub fn matches(self: Binding, exercise: @import("training.zig").Exercise) bool {
        if (exercise.knowledge) |knowledge| {
            const semantics = self.constraint.inventory.semantics;
            for (knowledge.trackingDimensions) |dimension| {
                if (!std.mem.eql(u8, dimension.metricCode, "load")) continue;
                const expected: inventory_api.Semantics = switch (dimension.scope) {
                    .total => .total,
                    .per_side => .per_side,
                    .per_hand => .per_hand,
                    .left_right_independent => return false,
                };
                if (semantics != expected) return false;
            }
            if (knowledge.equipmentConfigurations.len != 0) {
                for (knowledge.equipmentConfigurations) |setup| {
                    if (@import("training.zig").containsString(setup, self.equipment_id.bytes)) return true;
                }
                return false;
            }
            var has_bearing = false;
            for (knowledge.equipmentRequirements) |requirement| {
                if (requirement.role != .load_bearing) continue;
                has_bearing = true;
                if (std.mem.eql(u8, requirement.equipmentId, self.equipment_id.bytes)) return true;
            }
            if (has_bearing) return false;
            for (knowledge.equipmentRequirements) |requirement| {
                if (std.mem.eql(u8, requirement.equipmentId, self.equipment_id.bytes))
                    return requirement.role != .support and requirement.role != .setup;
            }
        }
        for (exercise.equipment_ids) |id| if (id.eql(self.equipment_id)) return true;
        return exercise.equipment_ids.len == 0;
    }
};

pub const strategy_id = "caudex.fixed-session.equipped";
pub const Snapshot = struct {
    slotId: []const u8,
    loadEquipment: Constraint,
    equipmentId: []const u8,
};

/// Inventories belong to the session, never to a method's versioned config.
/// Keep a positional entry even for unbound lanes so omissions are explicit.
pub fn read(allocator: std.mem.Allocator, session: canonical.SessionRecommendation) ![]const ?Constraint {
    const provenance = session.programming orelse return &.{};
    if (!std.mem.eql(u8, provenance.strategy.id, strategy_id)) return &.{};
    if (provenance.strategy.configVersion != 1 or !std.mem.eql(u8, provenance.strategy.version, "0.1.0"))
        return error.InvalidInventory;
    const entries = try field(provenance.config, "bindings");
    try bounded(entries, @import("programming.zig").max_exercises);
    if (entries.array.items.len != session.exercises.len) return error.InvalidInventory;
    const constraints = try allocator.alloc(?Constraint, session.exercises.len);
    for (entries.array.items, session.exercises, constraints) |entry, exercise, *output| {
        const method = exercise.programming orelse return error.InvalidInventory;
        output.* = if (entry == .null) null else try decode(allocator, entry, method.slotId);
    }
    return constraints;
}

fn decode(allocator: std.mem.Allocator, config: std.json.Value, slot: []const u8) !Constraint {
    const slot_id = try field(config, "slotId");
    if (slot_id != .string or slot_id.string.len > 200 or !std.mem.eql(u8, slot_id.string, slot)) return error.InvalidInventory;
    // Bound the only variable inventory arrays before the typed parser
    // allocates them, including when evaluating a host-restored snapshot.
    const identifier = try field(config, "equipmentId");
    if (identifier != .string) return error.InvalidInventory;
    _ = p.Id.parse(identifier.string) catch return error.InvalidInventory;
    const grid = try field(config, "loadEquipment");
    const stock = try field(try field(grid, "inventory"), "equipment");
    if (stock != .object or stock.object.count() != 1) return error.InvalidInventory;
    if (stock.object.get("barbell")) |bar|
        try bounded(try field(bar, "plates"), inventory_api.max_plate_types);
    if (stock.object.get("stack")) |stack|
        try bounded(try field(stack, "selections"), inventory_api.max_selections);
    if (stock.object.get("dumbbells")) |pairs|
        try bounded(pairs, inventory_api.max_selections);
    const result = std.json.parseFromValueLeaky(Snapshot, allocator, config, .{}) catch |err|
        return if (err == error.OutOfMemory) error.OutOfMemory else error.InvalidInventory;
    if (result.loadEquipment.max_candidates > inventory_api.max_candidates) return error.InvalidInventory;
    inventory_api.validate(result.loadEquipment.inventory) catch return error.InvalidInventory;
    return result.loadEquipment;
}

fn field(object: std.json.Value, key: []const u8) error{InvalidInventory}!std.json.Value {
    if (object != .object) return error.InvalidInventory;
    return object.object.get(key) orelse error.InvalidInventory;
}

fn bounded(rows: std.json.Value, limit: usize) error{InvalidInventory}!void {
    if (rows != .array or rows.array.items.len > limit) return error.InvalidInventory;
}
