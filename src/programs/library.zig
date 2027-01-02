//! Versioned first-party programs. Instances own a frozen definition, independent
//! of later catalog selections. All outputs borrow the input or caller's arena.
const std = @import("std");
pub const catalog = @import("catalog.zig");
const definition = @import("definition.zig");
const lifecycle = @import("lifecycle.zig");
const mesocycle = @import("mesocycle.zig");
const training = @import("../training.zig");
const workflow = @import("../adaptive_session.zig");
const recovery = @import("../recovery.zig");
const volume = @import("../volume.zig");
const planner = @import("../planning/problem.zig");
const Id = training.Id;
const CandidateDurationEstimate = @import("hypertrophy.zig").CandidateDurationEstimate;

pub const Selection = struct {
    id: catalog.Preset,
    version: u32 = 1,
    equipment: ?catalog.Equipment = null,
};
pub const Accessory = struct { role_id: Id, exercise_id: Id };
pub const Instantiate = struct {
    selection: Selection,
    instance_id: Id,
    athlete_id: Id,
    available_equipment_ids: []const Id,
    history: training.HistorySnapshot = .{},
    accessory: ?Accessory = null,
    minutes: ?u16 = null,
};
pub const Snapshot = struct {
    program: definition.ProgramDefinition,
    instance: lifecycle.ProgramInstance,
    state: lifecycle.ProgramState,
    catalog: training.ExerciseCatalog,
    equipment_ids: []const Id,
    history: training.HistorySnapshot,
    focus: []const Id,
    minutes: u16,
    behavior: enum { structured, rolling, feedback },
};
pub const Prepare = struct {
    saved: Snapshot,
    as_of: training.Timestamp,
    observations: []const recovery.Observation = &.{},
};
pub const Prepared = struct {
    compose: workflow.ComposeRequest,
    on_completion: lifecycle.ProgramStateProposal,
    selection: enum { scheduled, readiness },
};
pub const Request = union(enum) {
    list,
    select: Selection,
    example: Selection,
    instantiate: Instantiate,
    prepare: Prepare,
};
pub const Missing = struct {
    code: enum { version, equipment_mode, equipment, history, accessory, minutes },
    id: ?Id = null,
    minimum: ?u16 = null,
};
pub const Response = union(enum) {
    entries: []const catalog.Entry,
    selected: catalog.Entry,
    example: Instantiate,
    saved: Snapshot,
    prepared: Prepared,
    missing: Missing,
};

pub fn execute(arena: std.mem.Allocator, request: Request) !Response {
    try workflow.validate(request);
    const selection = switch (request) {
        .list => return .{ .entries = &catalog.entries },
        .select, .example => |s| s,
        .instantiate => |input| input.selection,
        .prepare => |input| return .{ .prepared = try prepare(arena, input) },
    };
    var entry = catalog.lookup(selection.id);
    // Version 2 changes the timing policy only. Keep existing selections and
    // snapshots on their original costs, including omitted-version requests.
    if (selection.version != 1 and selection.version != 2)
        return .{ .missing = .{ .code = .version } };
    entry.version = selection.version;
    const mode = selection.equipment orelse entry.default_equipment;
    if (std.mem.indexOfScalar(catalog.Equipment, entry.equipment, mode) == null)
        return .{ .missing = .{ .code = .equipment_mode } };
    if (request == .select) return .{ .selected = entry };
    if (request == .example) return .{ .example = .{
        .selection = selection,
        .instance_id = try Id.parse("example-run"),
        .athlete_id = try Id.parse("example-athlete"),
        .available_equipment_ids = catalog.equipmentIds(mode),
        .history = if (entry.minimum_history == 0) .{} else try catalog.exampleHistory(arena, mode),
    } };
    return instantiate(arena, request.instantiate, entry, mode);
}

fn contains(ids: []const Id, id: Id) bool {
    for (ids) |item| if (item.eql(id)) return true;
    return false;
}

fn checkHistory(exercises: training.ExerciseCatalog, history: training.HistorySnapshot) !u16 {
    if (history.workouts.len > 256) return error.InvalidSnapshot;
    var issues: [1]training.ValidationIssue = undefined;
    if ((try training.validate(exercises, history, &issues)).len != 0) return error.InvalidSnapshot;
    var count: u16 = 0;
    for (history.workouts, 0..) |workout, i| {
        if (workout.started_at.unixSeconds() > workout.completed_at.unixSeconds()) return error.InvalidSnapshot;
        for (history.workouts[0..i]) |prior| if (prior.id.eql(workout.id)) return error.InvalidSnapshot;
        exercise: for (workout.exercises) |ex| {
            for (ex.sets) |set| if (set.status == .completed) {
                count += 1;
                break :exercise;
            };
        }
    }
    return count;
}

fn instantiate(arena: std.mem.Allocator, input: Instantiate, entry: catalog.Entry, mode: catalog.Equipment) !Response {
    const equipment = catalog.equipmentIds(mode);
    if (input.available_equipment_ids.len > 64) return error.InvalidInventory;
    for (equipment) |id| if (!contains(input.available_equipment_ids, id))
        return .{ .missing = .{ .code = .equipment, .id = id } };
    const exercises = try catalog.example(arena, mode);
    if (try checkHistory(exercises, input.history) < entry.minimum_history)
        return .{ .missing = .{ .code = .history, .minimum = entry.minimum_history } };
    return buildSnapshot(arena, input, entry, mode, exercises, .training);
}

/// Frozen recipe identity can be reconstructed without meeting today's
/// training prerequisites. History is optional evidence for rolling order.
pub const VisitSelection = struct {
    selection: Selection,
    instance_id: Id,
    athlete_id: Id,
    state: ?lifecycle.ProgramState = null,
    minutes: ?u16 = null,
    accessory: ?Accessory = null,
    history: training.HistorySnapshot = .{},
};

fn restore(arena: std.mem.Allocator, input: VisitSelection) !Snapshot {
    if (input.history.workouts.len > 256 or input.minutes == 0) return error.InvalidSnapshot;
    try workflow.validate(input);
    const response = try execute(arena, .{ .select = input.selection });
    if (response != .selected) return error.InvalidSnapshot;
    const entry = response.selected;
    const mode = input.selection.equipment orelse entry.default_equipment;
    const result = try buildSnapshot(arena, .{
        .selection = input.selection,
        .instance_id = input.instance_id,
        .athlete_id = input.athlete_id,
        .available_equipment_ids = &.{},
        .history = input.history,
        .accessory = input.accessory,
        .minutes = input.minutes,
    }, entry, mode, try catalog.example(arena, mode), .scheduling);
    if (result != .saved) return error.InvalidSnapshot;
    var saved = result.saved;
    if (input.state) |state| saved.state = state;
    try lifecycle.validateRun(saved.program, saved.instance, saved.state);
    return saved;
}

fn buildSnapshot(
    arena: std.mem.Allocator,
    input: Instantiate,
    entry: catalog.Entry,
    mode: catalog.Equipment,
    exercises: training.ExerciseCatalog,
    purpose: enum { training, scheduling },
) !Response {
    const equipment = catalog.equipmentIds(mode);
    const recipes = catalog.roles(entry.id);
    const minutes = input.minutes orelse entry.default_minutes;
    const roles = try arena.alloc(definition.Role, recipes.len);
    const ids = try arena.alloc(Id, recipes.len);
    const focus = try arena.alloc(Id, recipes.len);
    var applied = false;
    var minimum: u16 = 0;
    for (recipes, 0..) |recipe, i| {
        var required: u16 = 0;
        ids[i] = try Id.parse(recipe.id);
        focus[i] = try Id.parse(catalog.muscle(recipe.movements[0]));
        const items = try arena.alloc(definition.Item, recipe.movements.len);
        for (recipe.movements, 0..) |movement, j| {
            const optional = j + 1 == items.len;
            // Preserve v1's minimum-budget failure before validating overrides.
            if (purpose == .training and optional and entry.version == 1 and minutes < required)
                return .{ .missing = .{ .code = .minutes, .minimum = required } };
            var exercise = try Id.parse(catalog.exerciseId(mode, movement));
            if (input.accessory) |override| {
                if (optional and override.role_id.eql(ids[i])) {
                    exercise = override.exercise_id;
                    if (exercises.find(exercise) == null)
                        return .{ .missing = .{ .code = .accessory, .id = exercise } };
                    for (items[0..j]) |prior| if (prior.selection.fixed.eql(exercise))
                        return .{ .missing = .{ .code = .accessory, .id = exercise } };
                    applied = true;
                }
            }
            items[j] = try makeItem(arena, entry, mode, recipe.id, exercise, j, optional);
            if (purpose == .training and !optional) {
                const estimate = try slotEstimate(
                    entry.version,
                    exercises,
                    items[j].id,
                    exercise,
                    items[j].progression.?.method.policy.config,
                    j == 0,
                    false,
                );
                const cost = if (estimate.activity) |a| try a.minutes() else estimate.minutes;
                required = try std.math.add(u16, required, cost);
            }
        }
        minimum = @max(minimum, required);
        roles[i] = .{ .id = ids[i], .name = recipe.id, .items = items, .expected_duration_minutes = minutes };
    }
    if (minutes < minimum) return .{ .missing = .{ .code = .minutes, .minimum = minimum } };
    if (input.accessory != null and !applied)
        return .{ .missing = .{ .code = .accessory, .id = input.accessory.?.role_id } };
    return .{ .saved = try freeze(arena, input, entry, roles, ids, focus, minutes, exercises, equipment) };
}

fn slotEstimate(
    version: u32,
    exercises: training.ExerciseCatalog,
    slot: Id,
    id: Id,
    config: @import("../progression/policy.zig").Config,
    primary: bool,
    optional: bool,
) !CandidateDurationEstimate {
    if (version == 1) return .{
        .slot_id = slot,
        .exercise_id = id,
        .minutes = if (primary) 12 else 8,
    };
    const exercise = exercises.find(id) orelse return error.InvalidSnapshot;
    const barbell = contains(exercise.equipment_ids, try Id.parse("barbell"));
    const unloaded = exercise.equipment_ids.len == 0;
    const both_sides = contains(exercise.family_ids, try Id.parse("lunge")) or
        id.eql(try Id.parse("single-leg-calf-raise"));
    const setup: u16 = if (unloaded) 30 else if (barbell) 120 else 60;
    const timing = @import("../duration.zig").WorkTiming{
        .active_seconds = try std.math.mul(u16, config.target, if (both_sides) 6 else 3),
        .rest_seconds = if (config.target <= 5) 180 else if (primary) 150 else if (optional) 75 else 105,
        .setup_seconds = setup + @as(u16, if (primary and !unloaded) 180 else 0),
        .transition_seconds = if (primary) 0 else 60,
    };
    return .{
        .slot_id = slot,
        .exercise_id = id,
        .minutes = 0,
        .activity = .{
            .sets = @min(config.workingSets, config.setBudget orelse config.workingSets),
            .timing = timing,
        },
    };
}

fn makeItem(arena: std.mem.Allocator, entry: catalog.Entry, mode: catalog.Equipment, role: []const u8, exercise: Id, index: usize, optional: bool) !definition.Item {
    const primary = index == 0;
    const linear = entry.id == .novice_linear or
        (primary and (entry.id == .powerlifting or entry.id == .intermediate_strength_hypertrophy));
    const bodyweight = mode == .travel;
    const slot = if (optional) "accessory" else if (primary) "primary" else if (index == 1) "support" else "support-2";
    const lane = try std.fmt.allocPrint(arena, "{s}/{s}", .{ role, slot });
    const heavy = primary or (entry.id == .novice_linear and !optional);
    return .{
        .id = try Id.parse(slot),
        .presence = if (optional) .optional else .required,
        .ordering = .{ .priority_tier = @intCast(index) },
        .selection = .{ .fixed = exercise },
        .progression = .{
            .state_id = try Id.parse(lane),
            .method = .{ .policy = .{ .config = .{
                .family = if (!linear) .dynamic_rir else if (bodyweight) .rep_increment else .load_increment,
                .mode = if (bodyweight) .bodyweight else .external,
                .workingSets = if (heavy) entry.primary_sets else entry.accessory_sets,
                .target = if (heavy) entry.primary_reps else entry.accessory_reps,
                .initialLoad = if (bodyweight) null else .{ .amount = if (heavy) "20" else "5", .unit = "kg" },
                .loadIncrement = if (bodyweight) null else .{ .amount = "2.5", .unit = "kg" },
            } } },
        },
    };
}

fn specialization(arena: std.mem.Allocator, roles: []const definition.Role, at: u32) !mesocycle.Policy {
    var count: usize = 0;
    for (roles) |role| count += role.items.len;
    const assignments = try arena.alloc(mesocycle.Assignment, count);
    var i: usize = 0;
    for (roles) |role| for (role.items) |item| {
        assignments[i] = .{ .lane_id = (item.progression orelse return error.InvalidDefinition).state_id, .set_ceiling = 1, .rir = 5 };
        i += 1;
    };
    return .{
        .steps = &.{.{ .start = 0, .phase = .specialization, .targets = .{} }},
        .scheduled_at = at,
        .deload = .{ .assignments = assignments },
    };
}

fn freeze(arena: std.mem.Allocator, input: Instantiate, entry: catalog.Entry, roles: []const definition.Role, ids: []const Id, focus: []const Id, minutes: u16, exercises: training.ExerciseCatalog, equipment: []const Id) !Snapshot {
    const blocks = try arena.alloc(definition.Block, 1);
    const at = entry.scheduled_deload_microcycle;
    blocks[0] = .{
        .id = try Id.parse("training"),
        .name = entry.name,
        .roles = roles,
        .length = if (at) |n| .{ .completed_microcycles = n + 1 } else .manual,
        .mesocycle = if (at) |n| try specialization(arena, roles, n) else null,
        .schedule = .{ .rotation = .{ .role_ids = ids, .frequency = .{ .sessions = entry.sessions_per_week, .days = 7 } } },
    };
    var program = definition.ProgramDefinition{
        .id = try Id.parse(@tagName(entry.id)),
        .display_name = entry.name,
        .version = entry.version,
        .fingerprint = "",
        .source = "caudex.first-party",
        .strategy = .adaptive_hypertrophy,
        .blocks = blocks,
    };
    const behavior: @FieldType(Snapshot, "behavior") = switch (entry.id) {
        .rolling_recovered => .rolling,
        .adaptive_hypertrophy => .feedback,
        else => .structured,
    };
    program.fingerprint = try fingerprint(arena, program, equipment, focus, minutes, exercises, behavior);
    var issues: [1]definition.Issue = undefined;
    if ((try definition.validate(program, &issues)).len != 0) return error.InvalidDefinition;
    const instance = lifecycle.ProgramInstance{
        .id = input.instance_id,
        .athlete_id = input.athlete_id,
        .definition = definition.reference(program),
        .lifecycle = .active,
    };
    return .{
        .program = program,
        .instance = instance,
        .state = lifecycle.initialState(instance),
        .catalog = exercises,
        .equipment_ids = equipment,
        .history = input.history,
        .focus = focus,
        .minutes = minutes,
        .behavior = behavior,
    };
}

fn fingerprint(arena: std.mem.Allocator, program: definition.ProgramDefinition, equipment: []const Id, focus: []const Id, minutes: u16, exercises: training.ExerciseCatalog, behavior: @FieldType(Snapshot, "behavior")) ![]const u8 {
    var frozen = program;
    frozen.fingerprint = "";
    // Bound the encoded definition even for direct Zig callers. The host can
    // update history and accepted state independently of immutable policy.
    const result = try arena.alloc(u8, 64);
    const buffer = try arena.alloc(u8, 128 * 1024);
    defer arena.free(buffer);
    var writer = std.Io.Writer.fixed(buffer);
    std.json.Stringify.value(.{ frozen, equipment, focus, minutes, exercises, behavior }, .{}, &writer) catch
        return error.InvalidSnapshot;
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(writer.buffered(), &digest, .{});
    @memcpy(result, &std.fmt.bytesToHex(digest, .lower));
    return result;
}

fn checkSaved(arena: std.mem.Allocator, saved: Snapshot) !void {
    if (saved.program.blocks.len != 1 or (saved.program.version != 1 and saved.program.version != 2) or
        saved.catalog.exercises.len > 512 or saved.equipment_ids.len > 64 or
        saved.history.workouts.len > 256 or saved.minutes == 0) return error.InvalidSnapshot;
    const block = saved.program.blocks[0];
    if (block.schedule != .rotation or block.roles.len == 0 or block.roles.len > 7 or
        block.roles.len != saved.focus.len or block.schedule.rotation.role_ids.len != block.roles.len or
        saved.state.session_cursor >= block.roles.len) return error.InvalidSnapshot;
    for (block.roles, block.schedule.rotation.role_ids) |role, id| {
        if (!role.id.eql(id) or role.items.len == 0 or role.items.len > 4) return error.InvalidSnapshot;
        for (role.items) |item| {
            const lane = item.progression orelse return error.InvalidSnapshot;
            if (item.selection != .fixed or lane.method != .policy) return error.InvalidSnapshot;
        }
    }
    var issues: [64]definition.Issue = undefined;
    if ((try definition.validate(saved.program, &issues)).len != 0) return error.InvalidDefinition;
    try lifecycle.validateRun(saved.program, saved.instance, saved.state);
    const expected = try fingerprint(arena, saved.program, saved.equipment_ids, saved.focus, saved.minutes, saved.catalog, saved.behavior);
    if (!std.mem.eql(u8, expected, saved.program.fingerprint)) return error.StateMismatch;
}

// Rank from the accepted cursor so equal or absent evidence preserves rotation.
// Project the selected role only for this occurrence and its matching proposal.
fn rollingIndex(arena: std.mem.Allocator, input: Prepare) !usize {
    const saved = input.saved;
    const facts = try workflow.observe(arena, .{
        .as_of = input.as_of,
        .catalog = saved.catalog,
        .history = saved.history,
        .observations = input.observations,
    });
    var best: usize = saved.state.session_cursor;
    var highest: u32 = 0;
    for (0..saved.focus.len) |offset| {
        const i = (saved.state.session_cursor + offset) % saved.focus.len;
        const state = facts.recovery.find(saved.focus[i]);
        const score = if (state) |s| s.readiness orelse recovery.readiness_units / 2 else recovery.readiness_units / 2;
        if (score > highest) {
            best = i;
            highest = score;
        }
    }
    return best;
}

pub const VisitRun = struct {
    program: definition.ProgramDefinition,
    instance: lifecycle.ProgramInstance,
    state: lifecycle.ProgramState,
    rolling: bool = false,
};

/// Reconstruct the frozen snapshot or validate the supplied one before
/// applying the same optional readiness projection used by preparation.
pub fn visitRun(
    arena: std.mem.Allocator,
    source: union(enum) { recipe: Snapshot, selection: VisitSelection },
    as_of: ?training.Timestamp,
    observations: []const recovery.Observation,
) !VisitRun {
    if (observations.len > recovery.max_observations or
        (as_of == null and observations.len != 0)) return error.InvalidRequest;
    try workflow.validate(as_of);
    try workflow.validate(observations);
    const saved = switch (source) {
        .recipe => |snapshot| blk: {
            try workflow.validate(snapshot);
            try checkSaved(arena, snapshot);
            break :blk snapshot;
        },
        .selection => |selection| try restore(arena, selection),
    };
    return .{
        .program = if (as_of) |instant|
            (try project(arena, saved, instant, observations)).program
        else
            saved.program,
        .instance = saved.instance,
        .state = saved.state,
        .rolling = saved.behavior == .rolling,
    };
}

const Projection = struct { program: definition.ProgramDefinition, index: usize };

fn project(
    arena: std.mem.Allocator,
    saved: Snapshot,
    as_of: training.Timestamp,
    observations: []const recovery.Observation,
) !Projection {
    var program = saved.program;
    const cursor = saved.state.session_cursor;
    const index = if (saved.behavior == .rolling) try rollingIndex(arena, .{
        .saved = saved,
        .as_of = as_of,
        .observations = observations,
    }) else cursor;
    if (index != cursor) {
        const blocks = try arena.dupe(definition.Block, program.blocks);
        const rotation = &blocks[0].schedule.rotation;
        const ids = try arena.dupe(Id, rotation.role_ids);
        std.mem.swap(Id, &ids[index], &ids[cursor]);
        rotation.role_ids = ids;
        program.blocks = blocks;
    }
    return .{ .program = program, .index = index };
}

fn prepare(arena: std.mem.Allocator, input: Prepare) !Prepared {
    const saved = input.saved;
    if (input.observations.len > recovery.max_observations) return error.InvalidSnapshot;
    try checkSaved(arena, saved);
    const projected = try project(arena, saved, input.as_of, input.observations);
    const program = projected.program;
    const index = projected.index;
    const planned = try lifecycle.resolvePlannedSession(
        try arena.alloc(u8, lifecycle.max_occurrence_id_bytes),
        try arena.alloc(planner.Slot, 4),
        program,
        saved.instance,
        saved.state,
        null,
    );
    const intent = planned.intent;
    const durations = try arena.alloc(CandidateDurationEstimate, intent.slots.len);
    for (intent.slots, durations, 0..) |slot, *duration, i| {
        duration.* = try slotEstimate(
            program.version,
            saved.catalog,
            slot.id,
            slot.selection.fixed,
            slot.progression.method.policy.config,
            i == 0,
            slot.presence == .optional,
        );
    }
    var compose = workflow.ComposeRequest{
        .origin = .{
            .definition_id = intent.definition_id,
            .definition_version = intent.definition_version,
            .definition_fingerprint = intent.definition_fingerprint,
            .instance_id = intent.instance_id,
            .occurrence_id = intent.occurrence_id,
            .block_id = intent.block_id,
            .role_id = intent.role_id,
            .planning_state_revision = intent.planning_state_revision,
            .phase = intent.phase,
        },
        .window = saved.state.microcycle_index,
        .slots = intent.slots,
        .snapshot = .{ .as_of = input.as_of, .catalog = saved.catalog, .observations = input.observations },
        .prior_history = saved.history,
        .durations = durations,
        .constraints = .{
            .available_equipment_ids = saved.equipment_ids,
            .hard_maximum_minutes = saved.minutes,
            .bodyweight_only = saved.equipment_ids.len == 0,
        },
    };
    if (saved.behavior == .feedback) {
        const targets = try arena.alloc(volume.Target, 1);
        const primary = intent.slots[0];
        const count = primary.progression.method.policy.config.workingSets;
        if (count < 2) return error.InvalidDefinition;
        const muscle = saved.focus[index];
        targets[0] = .{
            .muscle_id = muscle,
            .preferred_minimum = @as(u64, count - 1) * volume.units_per_set,
            .preferred_maximum = @as(u64, count) * volume.units_per_set,
            .desired_exposures = 1,
            .source = .{ .kind = .program_strategy, .id = program.id, .version = program.version },
        };
        compose.snapshot.targets = targets;
        // The v2 feedback primary has ten reps plus 150 seconds of recovery
        // per additional set. Setup remains fixed across volume adjustments.
        compose.budget = .{
            .slot_id = primary.id,
            .muscle_id = muscle,
            .minimum_sets = 1,
            .maximum_sets = count,
            .minutes_per_set = if (program.version == 1) 2 else 3,
        };
    }
    return .{
        .compose = compose,
        .on_completion = try lifecycle.proposeAdvancement(program, saved.state, planned, .completed),
        .selection = if (saved.behavior == .rolling) .readiness else .scheduled,
    };
}
