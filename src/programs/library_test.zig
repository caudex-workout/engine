const std = @import("std");
const t = std.testing;
const library = @import("library.zig");
const lifecycle = @import("lifecycle.zig");
const workflow = @import("../adaptive_workflow.zig");
const training = @import("../training.zig");
const recovery = @import("../recovery.zig");
const catalog = library.catalog;
const Arena = std.heap.ArenaAllocator;
const now = training.Timestamp.parse("2026-01-04T12:00:00Z") catch unreachable;

fn example(arena: *Arena, selection: library.Selection) !library.Instantiate {
    const response = try library.execute(arena.allocator(), .{ .example = selection });
    try t.expect(response == .example);
    return response.example;
}

fn instantiate(arena: *Arena, request: library.Instantiate) !library.Snapshot {
    const response = try library.execute(arena.allocator(), .{ .instantiate = request });
    try t.expect(response == .saved);
    return response.saved;
}

fn prepare(
    arena: *Arena,
    saved: library.Snapshot,
    observations: []const recovery.Observation,
) !library.Prepared {
    const response = try library.execute(arena.allocator(), .{ .prepare = .{
        .saved = saved,
        .as_of = now,
        .observations = observations,
    } });
    try t.expect(response == .prepared);
    return response.prepared;
}

fn compose(arena: *Arena, prepared: library.Prepared) !workflow.Session {
    const result = try workflow.execute(arena, .{
        .version = 1,
        .operation = .{ .compose = prepared.compose },
    });
    if (result != .session) {
        std.debug.print("Failed to compose {s}/{s}: {s}\n", .{
            prepared.compose.origin.definition_id.bytes,
            prepared.compose.origin.role_id.bytes,
            if (result == .invalid) result.invalid else @tagName(result),
        });
        return error.ExpectedSession;
    }
    try t.expect(prepared.on_completion.occurrence_id.eql(result.session.plan.origin.occurrence_id));
    return result.session;
}

test "every listed preset and supported equipment variant completes a rotation" {
    try verifyRotations(1);
    try verifyRotations(2);
}

fn verifyRotations(version: u32) !void {
    var root = Arena.init(t.allocator);
    defer root.deinit();
    const entries = (try library.execute(root.allocator(), .list)).entries;
    try t.expectEqual(11, entries.len);
    for (entries, 0..) |entry, index| {
        for (entries[0..index]) |prior| try t.expect(prior.id != entry.id);
        try t.expect(entry.version == 1 and entry.equipment.len > 0 and entry.rotation_length > 0);
        try t.expect(entry.applicability.len > 0 and entry.trade_off.len > 0);
        for (entry.equipment) |equipment| {
            var arena = Arena.init(t.allocator);
            defer arena.deinit();
            const selection = library.Selection{
                .id = entry.id,
                .version = version,
                .equipment = equipment,
            };
            const selected = (try library.execute(arena.allocator(), .{ .select = selection })).selected;
            try t.expectEqual(entry.id, selected.id);
            try t.expectEqual(version, selected.version);
            var saved = try instantiate(&arena, try example(&arena, selection));
            try t.expectEqual(version, saved.program.version);
            try t.expectEqual(entry.rotation_length, saved.program.blocks[0].roles.len);
            try t.expectEqual(0, saved.state.revision);
            for (0..entry.rotation_length) |cursor| {
                const prepared = try prepare(&arena, saved, &.{});
                const session = try compose(&arena, prepared);
                try t.expectEqual(cursor, session.plan.origin.planning_state_revision);
                const role = saved.program.blocks[0].roles[cursor];
                try t.expect(session.plan.origin.role_id.eql(role.id));
                try t.expectEqual(0, session.plan.omitted_slots.len);
                try t.expectEqual(prepared.compose.slots.len, session.prescription.exercises.len);
                for (session.prescription.exercises) |exercise| {
                    try t.expect(exercise.sets.len > 0);
                    const exercise_id = try training.Id.parse(exercise.exerciseId);
                    try t.expect(saved.catalog.find(exercise_id) != null);
                    if (equipment == .travel) {
                        for (exercise.sets) |set| for (set.targetMetrics) |metric|
                            try t.expect(!std.mem.eql(u8, metric.code, "load"));
                    }
                }
                if (entry.id == .adaptive_hypertrophy) {
                    try t.expect(prepared.compose.snapshot.targets.len > 0);
                    try t.expect(session.realization != null);
                }
                saved.state = lifecycle.acceptAdvancement(saved.state, prepared.on_completion) orelse
                    return error.RejectedAdvancement;
                try t.expect(lifecycle.acceptAdvancement(saved.state, prepared.on_completion) == null);
            }
            try t.expectEqual(entry.rotation_length, saved.state.completed_occurrences);
            try t.expectEqual(1, saved.state.microcycle_index);
        }
    }
}

test "library reports the specific prerequisite that prevented instantiation" {
    var arena = Arena.init(t.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var request = try example(&arena, .{ .id = .intermediate_strength_hypertrophy });
    request.history = .{};
    const history = (try library.execute(allocator, .{ .instantiate = request })).missing;
    try t.expectEqual(.history, history.code);
    try t.expectEqual(1, history.minimum.?);
    request = try example(&arena, .{ .id = .powerlifting, .equipment = .barbell });
    const absent = request.available_equipment_ids[0];
    request.available_equipment_ids = request.available_equipment_ids[1..];
    const equipment = (try library.execute(allocator, .{ .instantiate = request })).missing;
    try t.expectEqual(.equipment, equipment.code);
    try t.expect(equipment.id.?.eql(absent));
    const unsupported = try library.execute(allocator, .{ .select = .{ .id = .powerlifting, .equipment = .travel } });
    try t.expectEqual(.equipment_mode, unsupported.missing.code);
    const stale = try library.execute(allocator, .{ .select = .{ .id = .novice_linear, .version = 999 } });
    try t.expectEqual(.version, stale.missing.code);
    request = try example(&arena, .{ .id = .full_body_2 });
    request.minutes = 0;
    try t.expectEqual(.minutes, (try library.execute(allocator, .{ .instantiate = request })).missing.code);
    request.minutes = null;
    request.accessory = .{
        .role_id = try training.Id.parse("unknown-role"),
        .exercise_id = try training.Id.parse("unknown-exercise"),
    };
    try t.expectEqual(.accessory, (try library.execute(allocator, .{ .instantiate = request })).missing.code);
}

test "specialization keeps the same primary lift through its scheduled deload" {
    try verifyDeload(1);
    try verifyDeload(2);
}

fn verifyDeload(version: u32) !void {
    var arena = Arena.init(t.allocator);
    defer arena.deinit();
    var saved = try instantiate(&arena, try example(&arena, .{ .id = .hypertrophy_specialization, .version = version }));
    var normal_minutes: u32 = 0;
    const block = saved.program.blocks[0];
    try t.expectEqual(3, block.mesocycle.?.scheduled_at.?);
    const primary = block.roles[0].items[0];
    try t.expect(primary.selection == .fixed);
    var normal_sets: usize = 0;
    for (0..3 * block.roles.len + 1) |i| {
        const prepared = try prepare(&arena, saved, &.{});
        const session = try compose(&arena, prepared);
        if (i % block.roles.len == 0) {
            const deload = i == 3 * block.roles.len;
            const phase = session.plan.origin.phase orelse return error.TestExpectedNonNull;
            try t.expectEqual(deload, phase.phase == .deload);
            if (deload) try t.expectEqual(.scheduled, phase.source);
            if (i == 0) normal_minutes = session.plan.metrics.estimated_duration_minutes.?;
            if (deload and version == 2)
                try t.expect(session.plan.metrics.estimated_duration_minutes.? < normal_minutes);
            for (session.plan.slots, session.prescription.exercises) |slot, exercise| {
                if (!slot.slot_id.eql(primary.id)) continue;
                try t.expectEqualStrings(primary.selection.fixed.bytes, exercise.exerciseId);
                if (i == 0) normal_sets = exercise.sets.len;
                if (deload) try t.expect(exercise.sets.len < normal_sets);
                break;
            } else return error.MissingPrimaryLift;
        }
        saved.state = lifecycle.acceptAdvancement(saved.state, prepared.on_completion) orelse return error.TestExpectedNonNull;
    }
}

test "rolling readiness selects a recovered muscle at the same accepted cursor" {
    var arena = Arena.init(t.allocator);
    defer arena.deinit();
    const saved = try instantiate(&arena, try example(&arena, .{ .id = .rolling_recovered }));
    const roles = saved.program.blocks[0].roles;
    try t.expect(!saved.focus[0].eql(saved.focus[1]));
    var evidence = [_]recovery.Observation{
        .{
            .id = try training.Id.parse("first"),
            .subject = .{ .muscle = saved.focus[0] },
            .kind = .subjective_readiness,
            .level = .very_high,
            .observed_at = now,
            .valid_for_seconds = 3600,
        },
        .{
            .id = try training.Id.parse("second"),
            .subject = .{ .muscle = saved.focus[1] },
            .kind = .subjective_readiness,
            .level = .very_low,
            .observed_at = now,
            .valid_for_seconds = 3600,
        },
    };
    const first = try prepare(&arena, saved, &evidence);
    try t.expectEqual(.readiness, first.selection);
    try t.expect((try compose(&arena, first)).plan.origin.role_id.eql(roles[0].id));
    std.mem.swap(recovery.Level, &evidence[0].level, &evidence[1].level);
    const second = try prepare(&arena, saved, &evidence);
    try t.expect((try compose(&arena, second)).plan.origin.role_id.eql(roles[1].id));
    try t.expectEqual(0, saved.state.revision);
    try t.expect(lifecycle.acceptAdvancement(saved.state, second.on_completion) != null);
    const visit = @import("visit.zig");
    var request = visit.Request{
        .source = .{ .recipe = saved },
        .action = .accept,
        .as_of = now,
        .observations = &evidence,
        .disposition = .completed,
        .proposal = second.on_completion,
    };
    const accepted = try visit.execute(arena.allocator(), request);
    try t.expect(accepted.occurrence.?.role_id.eql(roles[1].id));
    try t.expect(accepted.future_observations_required);
    request.proposal = first.on_completion;
    try t.expectError(error.StateMismatch, visit.execute(arena.allocator(), request));
}

test "accessory and time overrides leave shared defaults and saved session replay intact" {
    var arena = Arena.init(t.allocator);
    defer arena.deinit();
    var request = try example(&arena, .{ .id = .full_body_2, .equipment = .barbell });
    const original = try instantiate(&arena, request);
    const before = try compose(&arena, try prepare(&arena, original, &.{}));
    const bytes = try std.json.Stringify.valueAlloc(arena.allocator(), before, .{});
    const first_role = original.program.blocks[0].roles[0];
    const alternate = catalog.exerciseId(.barbell, .extension);
    for (before.prescription.exercises) |exercise|
        try t.expect(!std.mem.eql(u8, exercise.exerciseId, alternate));
    request.accessory = .{ .role_id = first_role.id, .exercise_id = try training.Id.parse(alternate) };
    request.minutes = 40;
    const custom = try instantiate(&arena, request);
    const prepared = try prepare(&arena, custom, &.{});
    try t.expectEqual(40, prepared.compose.constraints.hard_maximum_minutes.?);
    const changed = try compose(&arena, prepared);
    for (changed.prescription.exercises) |exercise| {
        if (std.mem.eql(u8, exercise.exerciseId, alternate)) break;
    } else return error.MissingAccessoryOverride;
    try t.expectEqualDeep(original.program.blocks[0].roles[1].items, custom.program.blocks[0].roles[1].items);
    try t.expect(!std.mem.eql(u8, original.program.fingerprint, custom.program.fingerprint));
    request.minutes = 28;
    const short = try instantiate(&arena, request);
    const trimmed = try compose(&arena, try prepare(&arena, short, &.{}));
    try t.expectEqual(1, trimmed.plan.omitted_slots.len);
    try t.expectEqual(3, trimmed.prescription.exercises.len);
    const fresh = try instantiate(&arena, try example(&arena, .{ .id = .full_body_2, .equipment = .barbell }));
    for ([_]library.Snapshot{ original, fresh }) |unchanged| {
        const replay = try compose(&arena, try prepare(&arena, unchanged, &.{}));
        try t.expectEqualStrings(bytes, try std.json.Stringify.valueAlloc(arena.allocator(), replay, .{}));
    }
}

test "invalid typed input and modified snapshot policy cannot masquerade as a replay" {
    var arena = Arena.init(t.allocator);
    defer arena.deinit();
    const request = try example(&arena, .{ .id = .full_body_2 });
    var saved = try instantiate(&arena, request);
    try t.expectError(error.InvalidInput, library.execute(arena.allocator(), .{ .prepare = .{
        .saved = saved,
        .as_of = .{ .bytes = "bad" },
    } }));
    saved.state.session_cursor = 1;
    try t.expectError(error.InvalidCursor, prepare(&arena, saved, &.{}));
    saved.state.session_cursor = 0;
    saved.behavior = .rolling;
    try t.expectError(error.StateMismatch, prepare(&arena, saved, &.{}));
    saved.behavior = .structured;
    saved.minutes += 1;
    try t.expectError(error.StateMismatch, prepare(&arena, saved, &.{}));
}

test "feedback preset uses host-accepted volume without changing its stored target" {
    try verifyFeedback(1);
    try verifyFeedback(2);
}

fn verifyFeedback(version: u32) !void {
    var arena = Arena.init(t.allocator);
    defer arena.deinit();
    const saved = try instantiate(&arena, try example(&arena, .{ .id = .adaptive_hypertrophy, .version = version }));
    var prepared = try prepare(&arena, saved, &.{});
    const before = try compose(&arena, prepared);
    const baseline = before.realization orelse return error.TestExpectedNonNull;
    const original = prepared.compose.snapshot.targets[0];
    const delta = @import("../volume.zig").units_per_set;
    var target = original;
    target.preferred_minimum.? += delta;
    target.preferred_maximum.? += delta;
    prepared.compose.accepted = &.{.{
        .instance_id = saved.instance.id,
        .original = original,
        .target = target,
        .config = .{},
        .revision = 1,
        .consumed_through = 2,
        .evaluated_at = now,
        .last_window = 0,
        .window_spent = delta,
        .last_delta = delta,
        .last_action = .accept,
        .effective_window = 0,
        .expires_after_window = null,
    }};
    const after = try compose(&arena, prepared);
    const adjusted = after.realization orelse return error.TestExpectedNonNull;
    try t.expectEqual(@as(u32, if (version == 1) 2 else 3), after.plan.metrics.estimated_duration_minutes.? - before.plan.metrics.estimated_duration_minutes.?);
    try t.expectEqual(baseline.actual_sets + 1, adjusted.actual_sets);
    const replay = try prepare(&arena, saved, &.{});
    try t.expectEqual(original.preferred_minimum, replay.compose.snapshot.targets[0].preferred_minimum);
}

test "v2 timing admits required work and the accessory at their respective thresholds" {
    var arena = Arena.init(t.allocator);
    defer arena.deinit();
    var request = try example(&arena, .{ .id = .full_body_2, .version = 2 });
    request.minutes = 26;
    const missing = (try library.execute(arena.allocator(), .{ .instantiate = request })).missing;
    try t.expectEqual(.minutes, missing.code);
    try t.expectEqual(27, missing.minimum.?);
    for ([_]u16{ 27, 28, 32, 33, 34, 45, 60 }) |minutes| {
        request.minutes = minutes;
        const saved = try instantiate(&arena, request);
        const prepared = try prepare(&arena, saved, &.{});
        const session = try compose(&arena, prepared);
        const fits = minutes >= 33;
        try t.expectEqual(@as(usize, if (fits) 4 else 3), session.prescription.exercises.len);
        try t.expectEqual(@as(u32, if (fits) 33 else 27), session.plan.metrics.estimated_duration_minutes.?);
        try t.expectEqualDeep(prepared.compose.durations, (try prepare(&arena, saved, &.{})).compose.durations);
    }
    request.accessory = .{
        .role_id = try training.Id.parse("squat-day"),
        .exercise_id = try training.Id.parse("barbell-lunge"),
    };
    const lunges = try compose(&arena, try prepare(&arena, try instantiate(&arena, request), &.{}));
    try t.expectEqual(34, lunges.plan.metrics.estimated_duration_minutes.?);
    request.accessory = null;
    request.selection.equipment = .travel;
    request.available_equipment_ids = &.{};
    const travel = try compose(&arena, try prepare(&arena, try instantiate(&arena, request), &.{}));
    try t.expect(travel.plan.metrics.estimated_duration_minutes.? < 33);
}

test "recipe visit skips without history or feasible budget and pins the kit" {
    var arena = Arena.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const visit = @import("visit.zig");
    const original = try example(&arena, .{ .id = .intermediate_strength_hypertrophy, .version = 2 });
    const source = library.VisitSelection{
        .selection = original.selection,
        .instance_id = original.instance_id,
        .athlete_id = original.athlete_id,
        .minutes = 1,
    };
    var request = visit.Request{ .source = .{ .selection = source }, .action = .propose, .disposition = .skipped };
    const first = try visit.execute(a, request);
    try t.expect(!first.future_observations_required);
    try t.expectEqual(.skipped, first.occurrence.?.status);
    request.proposal = first.proposal;
    request.action = .accept;
    const accepted = try visit.execute(a, request);
    try t.expectEqual(1, accepted.state.completed_occurrences);
    request.source.selection.state = accepted.state;
    try t.expectError(error.StateMismatch, visit.execute(a, request));
    request.source.selection.minutes = 60;
    request.action = .validate;
    request.proposal = null;
    request.disposition = null;
    try t.expectError(error.StateMismatch, visit.execute(a, request));
    request.source.selection = .{
        .selection = .{ .id = .full_body_2, .equipment = .barbell },
        .instance_id = original.instance_id,
        .athlete_id = original.athlete_id,
    };
    const validated = try visit.execute(a, request);
    request.source.selection.state = validated.state;
    request.source.selection.selection.equipment = .travel;
    try t.expectError(error.StateMismatch, visit.execute(a, request));
}

test "rolling skip replays the same history projection as preparation" {
    const visit = @import("visit.zig");
    var arena = Arena.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var input = try example(&arena, .{ .id = .rolling_recovered, .equipment = .barbell });
    input.history = try catalog.exampleHistory(a, .barbell);
    const saved = try instantiate(&arena, input);
    const prepared = try prepare(&arena, saved, &.{});
    var request = visit.Request{
        .source = .{ .selection = .{
            .selection = input.selection,
            .athlete_id = input.athlete_id,
            .instance_id = input.instance_id,
            .history = input.history,
            .state = saved.state,
        } },
        .action = .propose,
        .disposition = .skipped,
        .as_of = now,
    };
    const skipped = try visit.execute(a, request);
    try t.expect(skipped.future_observations_required);
    try t.expect(skipped.occurrence.?.id.eql(prepared.on_completion.occurrence_id));
    request.as_of = try training.Timestamp.parse("2025-12-01T12:00:00Z");
    try t.expectError(error.InvalidSnapshot, visit.execute(a, request));
    request.source.selection.history = .{};
    const unobserved = try visit.execute(a, request);
    try t.expect(unobserved.occurrence.?.role_id.eql(saved.program.blocks[0].roles[0].id));
}
