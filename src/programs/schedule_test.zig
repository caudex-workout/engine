const std = @import("std");
const testing = std.testing;
const Id = @import("../primitives.zig").Id;
const definition = @import("definition.zig");
const lifecycle = @import("lifecycle.zig");
const schedule = @import("schedule.zig");
const composer = @import("../session_composer.zig");
const profile = @import("../athlete_profile.zig");

fn id(comptime bytes: []const u8) Id {
    return Id.parse(bytes) catch unreachable;
}

fn item(comptime name: []const u8, optional: bool) definition.Item {
    return .{
        .id = id(name),
        .presence = if (optional) .optional else .required,
        .selection = .{ .fixed = id(name) },
        .progression = .{ .state_id = id(name), .method = .{ .policy = .{ .config = .{
            .family = .percentage,
            .workingSets = 3,
            .referenceLoad = .{ .amount = "100", .unit = "kg" },
            .loadIncrement = .{ .amount = "1", .unit = "kg" },
        } } } },
    };
}
const role = id("upper");
const roles = [_]definition.Role{.{ .id = role, .name = "Upper", .items = &.{ item("press", false), item("row", true) } }};
const program = definition.ProgramDefinition{
    .id = id("program"),
    .version = 1,
    .display_name = "Training",
    .fingerprint = "v1",
    .blocks = &.{
        .{ .id = id("base"), .name = "Base", .length = .{ .completed_occurrences = 1 }, .roles = &roles, .schedule = .{ .fixed_weekdays = .{ .entries = &.{.{ .weekday = .monday, .role_id = role }} } } },
        .{ .id = id("next"), .name = "Next", .length = .manual, .roles = &roles, .schedule = .{ .rotation = .{ .role_ids = &.{role} } }, .mesocycle = .{ .steps = &.{.{ .start = 0, .phase = .maintenance, .targets = .{} }} } },
    },
};
const instance = lifecycle.ProgramInstance{ .id = id("run"), .athlete_id = id("athlete"), .definition = definition.reference(program), .lifecycle = .active };
const initial = lifecycle.initialState(instance);
const moved = schedule.Request{ .original_date = "2026-08-10", .offered_date = "2026-08-12" };
const Storage = struct {
    bytes: [200]u8 = undefined,
    slots: [2]@import("intent.zig").Slot = undefined,
    fn preview(self: *Storage, state: lifecycle.ProgramState, request: schedule.Request) !schedule.Continuation {
        return schedule.resolve(&self.bytes, &self.slots, program, instance, state, request);
    }
};

test "miss Monday, shorten Wednesday, accept once and resume next block after ten days" {
    var a = Storage{};
    var b = Storage{};
    const monday = try a.preview(initial, .{ .original_date = moved.original_date, .offered_date = moved.original_date });
    const wednesday = try b.preview(initial, moved);
    try testing.expect(monday.planned.occurrence.id.eql(wednesday.planned.occurrence.id));
    try testing.expectEqual(2, wednesday.day_offset);
    var hotel = try profile.resolve(testing.allocator, .{ .id = "athlete" }, .{}, .{
        .available_minutes = 30,
        .equipment = .{ .override = &.{ "dumbbell", "rack" } },
    }, .{ .equipment = .{ .removals = &.{"rack"} } });
    defer hotel.deinit();
    var request = composer.ContinuationRequest{
        .context = .{ .as_of = try .parse("2026-08-12T10:00:00-04:00"), .catalog = .{ .exercises = &.{
            .{ .id = id("press"), .equipment_ids = &.{id("dumbbell")} },
            .{ .id = id("row"), .equipment_ids = &.{id("dumbbell")} },
        } } },
        .availability = hotel.value,
        .policy = .{ .duration_estimates = &.{
            .{ .slot_id = id("press"), .exercise_id = id("press"), .minutes = 20 },
            .{ .slot_id = id("row"), .exercise_id = id("row"), .minutes = 15 },
        } },
    };
    var result = try wednesday.compose(testing.allocator, request);
    defer result.deinit();
    try testing.expect(result.composition == .constrained);
    const plan = result.composition.constrained.plan;
    try testing.expectEqual(1, plan.slots.len);
    try testing.expect(plan.slots[0].exercise_id.eql(id("press")));
    try testing.expectEqual(1, plan.omitted_slots.len);
    request.context.catalog.exercises = &.{.{ .id = id("press"), .equipment_ids = &.{id("rack")} }};
    var unavailable = try wednesday.compose(testing.allocator, request);
    defer unavailable.deinit();
    try testing.expect(unavailable.composition == .unsatisfiable);
    request.context.as_of = try .parse("2026-08-10T10:00:00Z");
    try testing.expectError(error.InvalidDate, wednesday.compose(testing.allocator, request));

    for ([_]schedule.Choice{ .defer_session, .partial, .extra }) |choice| {
        const held = try wednesday.propose(program, initial, choice);
        try testing.expect(lifecycle.acceptAdvancement(initial, held) == null);
    }
    const proposal = try wednesday.propose(program, initial, .{ .fulfilled = id("workout") });
    const accepted = lifecycle.acceptAdvancement(initial, proposal) orelse return error.TestExpectedNonNull;
    try testing.expectEqual(1, accepted.block_index);
    try testing.expect(lifecycle.acceptAdvancement(accepted, proposal) == null);
    try testing.expectError(error.StateMismatch, wednesday.propose(program, accepted, .{ .fulfilled = id("workout") }));
    var rotation_storage = Storage{};
    const immediately = try rotation_storage.preview(accepted, .{
        .original_date = moved.offered_date,
        .offered_date = moved.offered_date,
    });
    const next = try a.preview(accepted, .{ .original_date = moved.offered_date, .offered_date = "2026-08-22" });
    try testing.expectEqual(10, next.day_offset);
    try testing.expectEqualDeep(immediately.planned.intent.phase, next.planned.intent.phase);
    try testing.expect(immediately.planned.occurrence.id.eql(next.planned.occurrence.id));
    try testing.expectEqual(.maintenance, next.planned.block_phase);
    try testing.expectEqual(0, next.planned.intent.phase.?.index);
    try testing.expect(!next.planned.occurrence.id.eql(wednesday.planned.occurrence.id));
    try testing.expectEqual(2, next.planned.intent.slots.len);
}

test "unavailable dates allow deferral and explicit skip but cannot consume completed work" {
    var storage = Storage{};
    var request = moved;
    for ([_]schedule.Availability{ .illness, .absent, .blackout, .occupied }) |reason| {
        request.availability = reason;
        const blocked = try storage.preview(initial, request);
        try testing.expectEqual(reason, blocked.availability);
        try testing.expectError(error.DateUnavailable, blocked.compose(testing.allocator, .{
            .context = .{ .as_of = try .parse("2026-08-12T10:00:00Z"), .catalog = .{ .exercises = &.{} } },
        }));
        try testing.expectError(error.DateUnavailable, blocked.propose(program, initial, .{ .fulfilled = id("workout") }));
        try testing.expect((try blocked.propose(program, initial, .defer_session)).outcome == .no_change);
        try testing.expect((try blocked.propose(program, initial, .skip)).outcome == .advance);
    }
    request.original_date = "2026-02-29";
    try testing.expectError(error.InvalidDate, storage.preview(initial, request));
    request.original_date = "2026-08-11";
    try testing.expectError(error.NoScheduledSession, storage.preview(initial, request));
}

test "acceptance rechecks occupied dates, stale revisions and duplicate ledger identities" {
    var a = Storage{};
    var b = Storage{};
    var version: [10]u8 = undefined;
    var next_version: [10]u8 = undefined;
    const first = try a.preview(initial, moved);
    try testing.expect(try schedule.accept(&version, program, initial, first, .extra, &.{}) == null);
    const accepted = (try schedule.accept(&version, program, initial, first, .{ .substitute = id("extra") }, &.{})) orelse return error.TestExpectedNonNull;
    try testing.expectEqual(.completed, accepted.entry.record.status);
    try testing.expectError(error.StateMismatch, schedule.accept(&next_version, program, accepted.state, first, .{ .fulfilled = id("workout") }, &.{accepted.entry}));
    const request = schedule.Request{ .original_date = moved.offered_date, .offered_date = moved.offered_date };
    const preview = try b.preview(accepted.state, request);
    try testing.expectError(error.DateUnavailable, schedule.accept(&next_version, program, accepted.state, preview, .{ .fulfilled = id("workout") }, &.{accepted.entry}));
    const later = try b.preview(accepted.state, .{ .original_date = moved.offered_date, .offered_date = "2026-08-22" });
    try testing.expectError(error.AlreadyConsumed, schedule.accept(&next_version, program, accepted.state, later, .{ .substitute = id("extra") }, &.{accepted.entry}));
    var with_history = request;
    with_history.history = &.{accepted.entry};
    try testing.expectEqual(.occupied, (try b.preview(accepted.state, with_history)).availability);
    var conflicting = accepted.entry;
    const replay_id = preview.planned.occurrence.id.bytes[0..64].*;
    conflicting.record.occurrenceId = &replay_id;
    with_history.history = &.{conflicting};
    try testing.expectError(error.AlreadyConsumed, b.preview(accepted.state, with_history));
    with_history.history = &.{accepted.entry};
    try testing.expectError(error.InvalidHistory, a.preview(initial, .{
        .original_date = moved.original_date,
        .offered_date = moved.offered_date,
        .history = with_history.history,
    }));
    const skipped = (try schedule.accept(&next_version, program, initial, first, .skip, &.{})) orelse return error.TestExpectedNonNull;
    try testing.expectEqual(.skipped, skipped.entry.record.status);
    try testing.expect(skipped.entry.performed_on == null);
}

test "bounded ledger accepts revision gaps and rejects duplicate records" {
    var entries: [schedule.max_history + 1]schedule.HistoryEntry = undefined;
    var ids: [entries.len][12]u8 = undefined;
    for (&entries, &ids, 0..) |*entry, *bytes, index| {
        entry.* = .{ .performed_on = null, .record = .{
            .definition = .{ .id = "program", .version = "1", .configurationFingerprint = "v1" },
            .instanceId = "run",
            .roleId = "upper",
            .blockId = "base",
            .occurrenceId = try std.fmt.bufPrint(bytes, "id-{d}", .{index}),
            .beforeRevision = index * 2,
            .afterRevision = index * 2 + 1,
            .status = .skipped,
        } };
    }
    var state = initial;
    state.revision = entries.len * 2;
    var storage = Storage{};
    var request = moved;
    for ([_]usize{ schedule.max_history - 1, schedule.max_history }) |count| {
        request.history = entries[0..count];
        _ = try storage.preview(state, request);
    }
    request.history = &entries;
    try testing.expectError(error.HistoryTooLong, storage.preview(state, request));
    entries[1].record.occurrenceId = entries[0].record.occurrenceId;
    request.history = entries[0..2];
    try testing.expectError(error.InvalidHistory, storage.preview(state, request));
}
