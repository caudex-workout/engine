const std = @import("std");
const testing = std.testing;
const Id = @import("../primitives.zig").Id;
const definition = @import("definition.zig");
const lifecycle = @import("lifecycle.zig");
const phase = @import("mesocycle.zig");
const intent = @import("intent.zig");
const programming = @import("../programming.zig");
const planning = @import("../planning/root.zig");
const volume = @import("../volume.zig");
const policy = @import("../progression/policy.zig");

fn id(comptime bytes: []const u8) Id {
    return Id.parse(bytes) catch unreachable;
}
fn kg(amount: []const u8) @import("../canonical.zig").Measurement {
    return .{ .amount = amount, .unit = "kg" };
}
fn target(muscle: Id, sets: u64) volume.Target {
    return .{ .muscle_id = muscle, .preferred_minimum = sets * volume.units_per_set, .preferred_maximum = (sets + 1) * volume.units_per_set, .hard_cap = (sets + 2) * volume.units_per_set, .source = .{ .kind = .block, .id = id("emphasis") } };
}
const chest = id("chest");
const delt = id("side-delt");
const bench = id("bench");
const raise = id("raise");
const priorities = [_]volume.Target{ target(chest, 4), target(delt, 3) };
const items = [_]definition.Item{
    .{ .id = bench, .selection = .{ .fixed = bench }, .progression = .{
        .state_id = bench,
        .method = .{ .policy = .{ .config = .{
            .family = .percentage,
            .workingSets = 4,
            .referenceLoad = kg("100"),
            .loadIncrement = kg("1"),
        } } },
    } },
    .{ .id = raise, .selection = .{ .adaptive = .{ .universe = .{ .allowlist = .{
        .exercise_ids = &.{ id("cable"), id("dumbbell") },
    } } } }, .progression = .{
        .state_id = raise,
        .method = .{ .policy = .{ .config = .{
            .family = .dynamic_rir,
            .workingSets = 3,
            .initialLoad = kg("10"),
            .loadIncrement = kg("1"),
        } } },
    } },
};
const steps = [_]phase.Step{
    .{ .start = 0, .phase = .accumulation, .targets = .{ .volume_targets = &priorities, .assignments = &.{.{ .lane_id = raise, .rir = 3 }} } },
    .{ .start = 2, .phase = .specialization, .targets = .{ .volume_targets = &priorities, .assignments = &.{.{ .lane_id = raise, .rir = 1 }} } },
};
const light = phase.Targets{
    .volume_targets = &.{ target(chest, 2), target(delt, 1) },
    .assignments = &.{ .{ .lane_id = bench, .load_percentage = 60, .set_ceiling = 2 }, .{ .lane_id = raise, .rir = 5, .set_ceiling = 1 } },
};
const block = definition.Block{
    .id = id("emphasis"),
    .name = "Emphasis",
    .length = .{ .completed_microcycles = 6 },
    .schedule = .{ .rotation = .{ .role_ids = &.{id("upper")} } },
    .roles = &.{.{ .id = id("upper"), .name = "Upper", .items = &items }},
    .mesocycle = .{ .steps = &steps, .scheduled_at = 5, .deload = light, .allow_early = true, .modified = .{ .assignments = &.{.{ .lane_id = bench, .set_ceiling = 3 }} } },
};
fn programFor(blocks: []const definition.Block) definition.ProgramDefinition {
    return .{ .id = id("program"), .version = 1, .display_name = "Program", .fingerprint = "fixture", .blocks = blocks, .strategy = .adaptive_hypertrophy };
}
fn instanceFor(program: definition.ProgramDefinition) lifecycle.ProgramInstance {
    return .{ .id = id("run"), .athlete_id = id("athlete"), .definition = definition.reference(program), .lifecycle = .active };
}
const Storage = struct {
    bytes: [200]u8 = undefined,
    slots: [2]intent.Slot = undefined,
    fn preview(self: *Storage, program: definition.ProgramDefinition, state: lifecycle.ProgramState) !lifecycle.ResolvedSession {
        return lifecycle.resolvePlannedSession(&self.bytes, &self.slots, program, instanceFor(program), state, null);
    }
};
const as_of = "2026-10-01T12:00:00Z";

test "six weeks prescribe fixed bench and variable accessories then maintain accepted bench state" {
    var maintenance = block;
    maintenance.id = id("maintain");
    maintenance.length = .manual;
    maintenance.mesocycle = .{ .steps = &.{.{ .start = 0, .phase = .maintenance, .targets = .{ .volume_targets = &.{target(chest, 3)} } }} };
    const program = programFor(&.{ block, maintenance });
    var state = lifecycle.initialState(instanceFor(program));
    var storage = Storage{};
    const accepted = programming.StateProposal{ .state_id = bench, .method_id = policy.methodology_id, .state = .{ .policy = .{ .data = .{ .exerciseId = "bench", .family = .percentage, .mode = .external, .load = kg("110"), .target = 8, .workingSets = 4 } } } };
    for ([_][]const u8{ "3", "3", "1", "1", "1", "5", "2" }, 0..) |rir, week| {
        const preview = try storage.preview(program, state);
        const again = try storage.preview(program, state);
        try testing.expectEqual(week, state.revision);
        try testing.expectEqualDeep(preview.intent.phase, again.intent.phase);
        storage.slots[0] = try lifecycle.carryLane(storage.slots[0], accepted);
        const accessory = if (week % 2 == 0) id("dumbbell") else id("cable");
        var objectives: [8]planning.problem.Objective = undefined;
        const catalog = @import("../training.zig").ExerciseCatalog{ .exercises = &.{
            .{ .id = bench, .muscle_contributions = &.{.{ .muscle_id = chest, .role = .primary }} },
            .{ .id = accessory, .muscle_contributions = &.{.{ .muscle_id = delt, .role = .primary }} },
        } };
        var targets: [2]volume.Target = undefined;
        const resolved = try phase.resolveVolume(again.intent, .{}, .{
            .as_of = try .parse(as_of),
            .window = state.microcycle_index,
        }, &targets);
        var observed = try volume.calculate(testing.allocator, .{
            .catalog = catalog,
            .targets = resolved.volume_targets,
            .scope = .{ .program_window = .{ .instance_id = state.instance_id, .block_id = again.intent.block_id, .microcycle_index = state.microcycle_index } },
        });
        defer observed.deinit();
        try testing.expectError(error.InvalidConstraints, programming.buildPlanningProblem(
            again.intent,
            .{ .catalog = catalog, .as_of = try .parse(as_of) },
            resolved,
            .{ .objectives = &objectives, .duration_estimates = &.{} },
        ));
        const problem = try programming.buildPlanningProblem(again.intent, .{
            .catalog = catalog,
            .volume_context = .{ .state = observed.state, .policy = resolved.volume_policy },
            .as_of = try .parse(as_of),
        }, resolved, .{ .objectives = &objectives, .duration_estimates = &.{} });
        var fixed = planning.FixedWorkspace{};
        var workspace = try fixed.workspace(problem, .{});
        var result = try programming.recommendPlannedSession(testing.allocator, problem, .{}, &workspace, .{});
        try testing.expect(result == .resolved);
        defer result.resolved.prescription.deinit();
        try testing.expectEqualDeep(again.intent.phase, result.resolved.plan.origin.phase);
        const exercises = result.resolved.prescription.recommendation.exercises;
        const press = exercises[0];
        try testing.expectEqualStrings("bench", press.exerciseId);
        try testing.expectEqualStrings(accessory.bytes, exercises[1].exerciseId);
        try testing.expectEqual(@as(usize, if (week == 5) 2 else 4), press.sets.len);
        try testing.expectEqualStrings(if (week == 5) "66" else "88", press.sets[0].targetMetrics[0].value.amount);
        try testing.expectEqualStrings(rir, exercises[1].sets[0].targetMetrics[2].value.amount);
        try testing.expectEqual(@as(usize, if (week == 6) 1 else 2), again.intent.volume_targets.len);
        try testing.expect(again.intent.volume_targets[0].muscle_id.eql(chest));
        const proposal = try lifecycle.proposeAdvancement(program, state, again, .completed);
        if (week == 5) try testing.expectEqual(phase.Phase.maintenance, proposal.to_phase.?.phase);
        state = lifecycle.acceptAdvancement(state, proposal) orelse return error.TestExpectedNonNull;
        try testing.expect(lifecycle.acceptAdvancement(state, proposal) == null);
        try testing.expectError(error.StateMismatch, lifecycle.proposeAdvancement(program, state, again, .completed));
    }
    try testing.expectEqual(80, items[0].progression.?.method.policy.config.loadPercentage);
    try testing.expect(items[0].progression.?.method.policy.state == null);
}

test "early decision is optional and replaces exactly one scheduled deload" {
    for (std.enums.values(enum { reject, accept, disabled, modified })) |scenario| {
        var authored = block;
        if (scenario == .disabled) {
            const cycle = if (authored.mesocycle) |*value| value else return error.TestExpectedNonNull;
            cycle.scheduled_at = null;
            cycle.modified = null;
        }
        const program = programFor(&.{authored});
        var state = lifecycle.initialState(instanceFor(program));
        var storage = Storage{};
        for (0..6) |week| {
            var planned = try storage.preview(program, state);
            if (week == 2 or (week == 5 and scenario == .modified)) {
                const advisory = try lifecycle.fatigueAdvisory(program, state, planned, .substantially_fatigued);
                try testing.expectEqual(if (week == 2) lifecycle.Advisory.consider_early_deload else .review_fatigue, advisory);
                try testing.expectEqual(lifecycle.Advisory.none, try lifecycle.fatigueAdvisory(program, state, planned, .unknown));
                const p = try lifecycle.proposeDeload(program, state, planned, if (week == 2) .early else .modified);
                if ((scenario == .accept and week == 2) or week == 5) {
                    state = lifecycle.acceptAdvancement(state, p) orelse return error.TestExpectedNonNull;
                    try testing.expectEqual(week, state.completed_occurrences);
                    try testing.expectError(error.StateMismatch, lifecycle.proposeAdvancement(program, state, planned, .completed));
                    planned = try storage.preview(program, state);
                    try testing.expectError(error.InvalidCursor, lifecycle.proposeDeload(program, state, planned, .early));
                }
            }
            const expected: phase.Source = switch (scenario) {
                .accept => if (week == 2) .early else .authored,
                .reject => if (week == 5) .scheduled else .authored,
                .disabled => .authored,
                .modified => if (week == 5) .modified else .authored,
            };
            try testing.expectEqual(expected, planned.intent.phase.?.source);
            if (expected == .modified) try testing.expectEqual(3, storage.slots[0].progression.method.policy.config.setBudget.?);
            const proposal = try lifecycle.proposeAdvancement(program, state, planned, .completed);
            const json = try std.json.Stringify.valueAlloc(testing.allocator, proposal, .{});
            defer testing.allocator.free(json);
            const decoded = try std.json.parseFromSlice(lifecycle.ProgramStateProposal, testing.allocator, json, .{});
            defer decoded.deinit();
            try testing.expectEqualDeep(proposal, decoded.value);
            state = lifecycle.acceptAdvancement(state, proposal) orelse return error.TestExpectedNonNull;
        }
        try testing.expect(state.complete);
    }
}

test "phase targets take accepted changes, then athlete preferences under all hard limits" {
    const program = programFor(&.{block});
    const state = lifecycle.initialState(instanceFor(program));
    var storage = Storage{};
    const planned = try storage.preview(program, state);
    const unit = volume.units_per_set;
    var changed = priorities[0];
    changed.preferred_minimum = 5 * unit;
    changed.preferred_maximum = 6 * unit;
    const now = try @import("../primitives.zig").Timestamp.parse(as_of);
    const accepted = @import("../adaptation.zig").State{
        .instance_id = state.instance_id,
        .original = priorities[0],
        .target = changed,
        .config = .{},
        .revision = 1,
        .consumed_through = 2,
        .evaluated_at = now,
        .last_window = 0,
        .window_spent = unit,
        .last_delta = unit,
        .last_action = .accept,
        .effective_window = 0,
        .expires_after_window = null,
    };
    var inputs = phase.VolumeInputs{ .as_of = now, .window = 0, .accepted = &.{accepted} };
    var targets: [2]volume.Target = undefined;
    _ = try phase.resolveVolume(planned.intent, .{}, inputs, &targets);
    try testing.expectEqual(5 * unit, targets[0].preferred_minimum.?);
    var athlete = target(chest, 9);
    athlete.source.kind = .athlete_override;
    inputs.athlete_overrides = &.{athlete};
    _ = try phase.resolveVolume(planned.intent, .{}, inputs, &targets);
    try testing.expectEqual(6 * unit, targets[0].preferred_minimum.?);
    try testing.expectEqual(.athlete_override, targets[0].source.kind);
    inputs.temporary_limits = &.{.{ .muscle_id = chest, .hard_cap = 2 * unit, .source_id = id("travel") }};
    _ = try phase.resolveVolume(planned.intent, .{ .volume_targets = &.{target(delt, 1)} }, inputs, &targets);
    try testing.expectEqual(2 * unit, targets[0].preferred_maximum.?);
    try testing.expectEqual(.temporary_adjustment, targets[0].source.kind);
    try testing.expectEqualStrings("travel", targets[0].source.id.bytes);
    try testing.expectEqual(3 * unit, targets[1].hard_cap.?);
    try testing.expectEqual(4 * unit, priorities[0].preferred_minimum.?);
    try testing.expectError(error.OutputTooSmall, phase.resolveVolume(planned.intent, .{}, inputs, targets[0..1]));
}

test "occurrence steps support rolling transitions and reject incompatible carry or restored cursors" {
    var rolling = block;
    rolling.length = .manual;
    rolling.schedule = .{ .rotation = .{ .role_ids = &.{ id("upper"), id("upper") } } };
    rolling.mesocycle = .{ .position = .occurrence, .steps = &.{
        .{ .start = 0, .phase = .transition, .targets = .{} },
        .{ .start = 1, .phase = .recovery, .targets = .{ .assignments = &.{.{
            .lane_id = bench,
            .replacement = .{ .state_id = id("fresh"), .method = .{ .policy = .{ .config = .{ .family = .rep_target, .mode = .bodyweight } } } },
        }} } },
    } };
    const program = programFor(&.{rolling});
    var state = lifecycle.initialState(instanceFor(program));
    var storage = Storage{};
    const first = try storage.preview(program, state);
    try testing.expectError(error.InvalidCursor, lifecycle.proposeDeload(program, state, first, .early));
    const proposal = try lifecycle.proposeAdvancement(program, state, first, .completed);
    try testing.expectEqual(phase.Phase.transition, proposal.from_phase.?.phase);
    try testing.expectEqual(phase.Phase.recovery, proposal.to_phase.?.phase);
    state = lifecycle.acceptAdvancement(state, proposal) orelse return error.TestExpectedNonNull;
    const second = try storage.preview(program, state);
    try testing.expectEqual(0, state.microcycle_index);
    try testing.expectEqualStrings("fresh", second.intent.slots[0].progression.state_id.bytes);
    try testing.expectError(error.StateMismatch, lifecycle.carryLane(second.intent.slots[0], .{
        .state_id = bench,
        .method_id = policy.methodology_id,
        .state = .{ .policy = .{
            .data = .{ .exerciseId = "bench", .family = .percentage, .mode = .external, .load = kg("100"), .target = 8, .workingSets = 4 },
        } },
    }));
    state.block_completed_occurrences = 0;
    try testing.expectError(error.InvalidCursor, storage.preview(program, state));
}

test "phase bounds, ordering, invalid policy targets and duplicate assignments" {
    var rolling = block;
    rolling.length = .manual;
    var sequence: [phase.max_steps + 1]phase.Step = undefined;
    for (&sequence, 0..) |*step, i| step.* = .{ .start = @intCast(i), .phase = .maintenance, .targets = .{} };
    for ([_]usize{ phase.max_steps - 1, phase.max_steps, phase.max_steps + 1 }) |count| {
        try testing.expectEqual(count <= phase.max_steps, phase.valid(rolling, .{ .steps = sequence[0..count] }));
    }
    sequence[1].start = 0;
    try testing.expect(!phase.valid(rolling, .{ .steps = sequence[0..2] }));
    try testing.expect(!phase.valid(block, .{ .steps = &steps, .scheduled_at = 6, .deload = light }));
    try testing.expect(!phase.valid(block, .{ .steps = &steps, .scheduled_at = 5 }));
    var assignments: [phase.max_assignments + 1]phase.Assignment = undefined;
    var roles: [5]definition.Role = undefined;
    var lanes: [5][16]definition.Item = undefined;
    var names: [80][8]u8 = undefined;
    for (&roles, 0..) |*role, i| {
        for (&lanes[i], 0..) |*item, j| {
            const n = i * 16 + j;
            const name = try Id.parse(try std.fmt.bufPrint(&names[n], "s{d}", .{n}));
            item.* = items[1];
            item.id = name;
            if (item.progression) |*value| value.state_id = name else return error.TestExpectedNonNull;
            if (n < assignments.len) assignments[n] = .{ .lane_id = name, .rir = 1 };
        }
        role.* = .{ .name = "role", .id = lanes[i][0].id, .items = &lanes[i] };
    }
    rolling.roles = &roles;
    for ([_]usize{ phase.max_assignments - 1, phase.max_assignments, phase.max_assignments + 1 }) |count| {
        sequence[0].targets.assignments = assignments[0..count];
        try testing.expectEqual(count <= phase.max_assignments, phase.valid(rolling, .{ .steps = sequence[0..1] }));
    }
    sequence[0].targets.assignments = assignments[0..2];
    assignments[1] = assignments[0];
    try testing.expect(!phase.valid(rolling, .{ .steps = sequence[0..1] }));
    sequence[0].targets.assignments = assignments[0..1];
    assignments[0].rir = 11;
    try testing.expect(!phase.valid(rolling, .{ .steps = sequence[0..1] }));
}

test "plateau deload remains subject to program policy and revision acceptance" {
    const program = programFor(&.{block});
    const state = lifecycle.initialState(instanceFor(program));
    var storage = Storage{};
    const planned = try storage.preview(program, state);
    var report = @import("plateaus.zig").Report{
        .instance_id = state.instance_id,
        .revision = state.revision,
        .findings = &.{},
        .systemic = true,
        .count = 1,
    };
    report.options[0] = .consider_deload;
    const proposal = try report.proposeDeload(program, state, planned);
    const next = lifecycle.acceptAdvancement(state, proposal) orelse return error.TestExpectedNonNull;
    try testing.expectEqual(phase.Intervention.early, next.deload_decision.?.intervention);
    try testing.expectEqual(state.session_cursor, next.session_cursor);
    try testing.expectError(error.StaleProposal, report.proposeDeload(program, next, planned));
}
