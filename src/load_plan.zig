//! Resolve one visit before issuing targets. IDs and requests borrow the
//! input. Formatted amounts and decisions live in the caller's arena.
const std = @import("std");
const p = @import("primitives.zig");
const inventory = @import("inventory.zig");
const Mass = @import("canonical.zig").Measurement;
pub const Scope = enum { total, per_hand, per_side, assistance, left_right_independent };
pub const Grid = struct {
    id: []const u8,
    min: ?Mass = null,
    max: ?Mass = null,
    step: ?Mass = null,
};
pub const Target = struct { code: enum { load, assistance }, value: Mass };
pub const Lane = struct {
    setups: []const []const []const u8,
    targets: []const Target,
    scope: ?Scope = null,
    kilogram_millis: bool = false,
};
pub const Request = struct {
    available: []const []const u8,
    grids: []const Grid,
    lanes: []const Lane,
};
pub const Decision = struct {
    requested: Mass,
    effective: Mass,
    scope: Scope,
    reason: enum { exact, minimum, ceiling, rounded },
};
pub const Selection = struct {
    setup: []const []const u8,
    equipmentId: ?[]const u8,
    decisions: []const Decision,
};

fn parse(value: Mass) !p.Measurement {
    if (value.amount.len > 40) return error.InvalidQuery;
    const unit = p.Unit.parse(value.unit) catch return error.IncompatibleUnit;
    if (unit != .kg and unit != .lb) return error.IncompatibleUnit;
    const decimal = p.Decimal.parse(value.amount) catch return error.InvalidQuery;
    if (decimal.mantissa < 0) return error.InvalidQuery;
    return .{ .unit = unit, .value = decimal };
}

const has = @import("training.zig").containsString;
fn choose(lane: Lane, available: []const []const u8) ![]const []const u8 {
    if (lane.setups.len > 32) return error.InvalidInput;
    for (lane.setups) |setup| {
        if (setup.len > 32) return error.InvalidInput;
        for (setup) |id| _ = try p.Id.parse(id);
    }
    outer: for (lane.setups) |setup| {
        for (setup) |id| {
            if (!has(available, id) and !(std.mem.eql(u8, id, "plates") and has(available, "barbell"))) continue :outer;
        }
        return setup;
    }
    return error.EquipmentUnavailable;
}

fn resolve(arena: std.mem.Allocator, target: Target, grid: inventory.Grid, scope: Scope, grams: bool) !Decision {
    const requested = try parse(target.value);
    const effective = if (grams) try inventory.projectGridMillis(grid, requested) else try inventory.projectGrid(grid, requested);
    var buffer: [64]u8 = undefined;
    return .{
        .requested = target.value,
        .effective = .{ .amount = try arena.dupe(u8, try effective.value.format(&buffer)), .unit = effective.unit.code() },
        .scope = if (target.code == .assistance) .assistance else scope,
        .reason = if (try inventory.compare(effective, requested) == .eq) .exact else if (grid.min != null and
            try inventory.gridOrder(requested, grid.min.?) == .lt) .minimum else if (grid.max != null and
            try inventory.gridOrder(requested, grid.max.?) == .gt) .ceiling else .rounded,
    };
}

pub fn plan(arena: std.mem.Allocator, request: Request) ![]const Selection {
    if (request.lanes.len > 64 or request.available.len > 128 or request.grids.len > 64) return error.InvalidInput;
    for (request.available) |id| _ = try p.Id.parse(id);
    var grids: [64]inventory.Grid = undefined;
    for (request.grids, 0..) |entry, i| {
        _ = try p.Id.parse(entry.id);
        for (request.grids[0..i]) |prior| if (std.mem.eql(u8, prior.id, entry.id)) return error.InvalidInventory;
        grids[i] = .{
            .min = if (entry.min) |v| try parse(v) else null,
            .max = if (entry.max) |v| try parse(v) else null,
            .step = if (entry.step) |v| try parse(v) else null,
        };
    }
    var remaining: usize = 1024;
    const output = try arena.alloc(Selection, request.lanes.len);
    for (request.lanes, output) |lane, *selection| {
        if (lane.targets.len > remaining) return error.InvalidInput;
        remaining -= lane.targets.len;
        const setup = try choose(lane, request.available);
        var grid: inventory.Grid = .{};
        var source: ?[]const u8 = null;
        outer: for (setup) |raw| {
            const id = if (std.mem.eql(u8, raw, "plates")) "barbell" else raw;
            if (!has(request.available, id)) continue;
            for (request.grids, 0..) |entry, i| {
                if (!std.mem.eql(u8, entry.id, id)) continue;
                source = entry.id;
                grid = grids[i];
                break :outer;
            }
        }
        const configured = grid.min != null or grid.max != null or grid.step != null;
        const scope = lane.scope orelse if (std.mem.eql(u8, source orelse "", "dumbbell")) Scope.per_hand else Scope.total;
        if (configured and scope == .left_right_independent) return error.UnsupportedGrid;
        const decisions = try arena.alloc(Decision, lane.targets.len);
        for (lane.targets, decisions) |target, *decision| decision.* = try resolve(arena, target, grid, scope, lane.kilogram_millis and configured);
        selection.* = .{ .setup = setup, .equipmentId = source, .decisions = decisions };
    }
    return output;
}

fn checkVisit(allocator: std.mem.Allocator) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const request: Request = .{
        .available = &.{"dumbbell"},
        .grids = &.{.{ .id = "dumbbell", .min = .{ .amount = "10", .unit = "lb" }, .max = .{ .amount = "18", .unit = "lb" }, .step = .{ .amount = "5", .unit = "lb" } }},
        .lanes = &.{.{ .setups = &.{ &.{"machine"}, &.{"dumbbell"} }, .targets = &.{
            .{ .code = .load, .value = .{ .amount = "5", .unit = "lb" } },
            .{ .code = .assistance, .value = .{ .amount = "20", .unit = "lb" } },
        } }},
    };
    const lanes = try plan(arena.allocator(), request);
    const t = std.testing;
    try t.expectEqualStrings("dumbbell", lanes[0].equipmentId.?);
    const decisions = lanes[0].decisions;
    try t.expectEqual(.minimum, decisions[0].reason);
    try t.expectEqual(.per_hand, decisions[0].scope);
    try t.expectEqualStrings("10", decisions[0].effective.amount);
    try t.expectEqual(.ceiling, decisions[1].reason);
    try t.expectEqual(.assistance, decisions[1].scope);
    try t.expectEqualStrings("15", decisions[1].effective.amount);
    try t.expectEqualStrings("20", request.lanes[0].targets[1].value.amount);
}

test "visit decisions preserve scope and input through allocation failures" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, checkVisit, .{});
}

test "visit rejects unsupported scopes and excessive work" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const lane: Lane = .{ .setups = &.{&.{"machine"}}, .scope = .left_right_independent, .targets = &.{} };
    var input: Request = .{ .available = &.{"machine"}, .grids = &.{.{ .id = "machine", .step = .{ .amount = "1", .unit = "kg" } }}, .lanes = &.{lane} };
    try std.testing.expectError(error.UnsupportedGrid, plan(arena.allocator(), input));
    input.lanes = &([_]Lane{lane} ** 65);
    try std.testing.expectError(error.InvalidInput, plan(arena.allocator(), input));
}
