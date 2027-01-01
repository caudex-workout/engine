//! Compile a bounded, data-only program into shared scheduling and composition inputs.
const program_planning = @import("../program_planning.zig");
const author_schedule = @import("author_schedule.zig");
const std = @import("std");
const c = @import("../canonical.zig");
const definition = @import("definition.zig");
const lifecycle = @import("lifecycle.zig");
const mesocycle = @import("mesocycle.zig");
const session = @import("../adaptive_session.zig");
const training = @import("../training.zig");
const volume = @import("../volume.zig");
const plan = @import("../planning/problem.zig");
const policy = @import("../progression/policy.zig");
const hypertrophy = @import("hypertrophy.zig");
const profile = @import("../athlete_profile.zig");
const Id = training.Id;
const SetBudget = @import("../session_composer.zig").SetBudget;
const Allocator = std.mem.Allocator;

pub const Compiled = struct {
    document: c.ProgramDefinitionDocument,
    program: definition.ProgramDefinition,
    targets: []const volume.Target,
};
pub const Result = union(enum) { invalid: c.ValidationIssue, compiled: Compiled };
pub const Saved = struct {
    definition: c.ProgramDefinitionDocument,
    instance: lifecycle.ProgramInstance,
    state: lifecycle.ProgramState,
};
pub const Prepare = struct {
    schemaVersion: u32 = 1,
    saved: Saved,
    catalogId: []const u8,
    catalogVersion: u32,
    snapshot: session.ObservationRequest,
    constraints: plan.SessionConstraints = .{},
    durations: []const hypertrophy.CandidateDurationEstimate = &.{},
    localDate: ?c.ProgramLocalDate = null,
};
pub const Prepared = struct {
    compose: session.ComposeRequest,
    on_completion: lifecycle.ProgramStateProposal,
};

pub const translateGoalSet = @import("goal_translation.zig").translateGoalSet;
pub const strategy_id = "caudex.declarative";
const root = "/definition";
const max_items = 256;

fn eq(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}

// Referenced through the public programs module in the C facade.
// zwanzig-disable-next-line: unused-decl
pub fn isAuthored(doc: c.ProgramDefinitionDocument) bool {
    if (doc.authoring != null or eq(doc.strategy.id, strategy_id)) return true;
    for (doc.blocks) |block| {
        if (block.defaultPolicy != null or block.deload != null) return true;
        for (block.sessionRoles) |role| {
            if (role.defaultPolicy != null or role.adaptiveBudget != null) return true;
            for (role.items) |item| {
                if (item == .dynamic and item.dynamic.poolId != null) return true;
                switch (item) {
                    inline else => |v| if (v.policy != null or v.optional != null) return true,
                }
            }
        }
    }
    return false;
}

const Builder = struct {
    arena: Allocator,
    issue: c.ValidationIssue = undefined,
    count: usize = 0,

    fn path(self: *Builder, comptime fmt: []const u8, args: anytype) ![]const u8 {
        return std.fmt.allocPrint(self.arena, fmt, args);
    }

    fn fail(self: *Builder, at: []const u8, code: []const u8, message: []const u8) error{InvalidDefinition} {
        self.issue = .{ .path = at, .code = code, .message = message, .severity = .@"error" };
        return error.InvalidDefinition;
    }

    fn field(self: *Builder, at: []const u8, suffix: []const u8) ![]const u8 {
        return self.path("{s}/{s}", .{ at, suffix });
    }

    fn id(self: *Builder, bytes: []const u8, at: []const u8) !Id {
        return Id.parse(bytes) catch return self.fail(at, "program.id", "Expected a nonempty UTF-8 ID of at most 200 bytes.");
    }

    fn ids(self: *Builder, values: []const []const u8, at: []const u8, limit: usize) ![]const Id {
        if (values.len > limit) return self.fail(at, "program.limit", "Too many references.");
        const result = try self.arena.alloc(Id, values.len);
        for (values, 0..) |v, i| {
            const where = try self.path("{s}/{d}", .{ at, i });
            result[i] = try self.id(v, where);
            for (result[0..i]) |prior| if (result[i].eql(prior))
                return self.fail(where, "program.duplicate", "Duplicate reference.");
        }
        return result;
    }

    fn checkPolicy(self: *Builder, value: c.ProgramPolicy, at: []const u8) !void {
        if (value.stateId) |s| _ = try self.id(s, try self.field(at, "stateId"));
        const config = value.config;
        if ((config.family == .fixed_double or config.family == .dynamic_double) and config.maximum <= config.target)
            return self.fail(try self.field(at, "config/maximum"), "program.rep_range", "The maximum must exceed the starting repetition target.");
        policy.validateConfig(config) catch return self.fail(try self.field(at, "config/family"), "program.policy_incompatible", "This progression family cannot use the supplied mode, loads, effort or sets.");
    }

    fn assignment(self: *Builder, direct: ?c.ProgramPolicy, legacy: ?c.ProgressionAssignment, at: []const u8, key: []const u8) !?c.ProgramPolicy {
        if (direct) |value| {
            if (legacy != null) return self.fail(at, "program.policy_ambiguous", "Specify only one assignment per level.");
            try self.checkPolicy(value, try self.field(at, key));
            return value;
        }
        const source = legacy orelse return null;
        const base = try self.field(at, if (eq(key, "policy")) "progression" else "defaultProgression");
        const m = source.methodology;
        if (!eq(m.id, policy.methodology_id) or m.configVersion != 1 or
            (m.versionRequirement != null and !eq(m.versionRequirement.?, "0.1.0")))
            return self.fail(try self.field(base, "methodology"), "program.version", "Expected caudex.exercise-policy v1.");
        if (source.state != null) return self.fail(try self.field(base, "state"), "program.state", "Supply accepted state separately.");
        const config = std.json.parseFromValueLeaky(policy.Config, self.arena, m.config, .{}) catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            return self.fail(try self.field(base, "methodology/config"), "program.policy_incompatible", "Invalid exercise policy.");
        };
        const result = c.ProgramPolicy{ .stateId = source.stateId, .config = config };
        try self.checkPolicy(result, try self.field(base, "methodology"));
        return result;
    }

    fn selection(self: *Builder, value: c.ProgramSessionItem, options: c.ProgramAuthoring, at: []const u8, config: policy.Config) !plan.Selection {
        if (value == .fixed) return .{ .fixed = try self.id(value.fixed.exerciseId, try self.field(at, "exerciseId")) };
        const slot = value.dynamic;
        var pool = slot.pool;
        if (slot.poolId) |key| {
            const where = try self.field(at, "poolId");
            if (pool.exerciseIds.len != 0 or pool.exerciseFamilyIds.len != 0)
                return self.fail(where, "program.pool_ambiguous", "Choose a named or inline pool.");
            for (options.pools) |p| {
                if (eq(p.id, key)) {
                    pool.exerciseIds = p.exerciseIds;
                    break;
                }
            } else return self.fail(where, "program.pool_unknown", "Unknown named exercise pool.");
        }
        const r = slot.requirements;
        const req = try self.field(at, "requirements");
        if (r.progressionRequirement) |kind| {
            const compatible = switch (kind) {
                .externally_loadable_repetitions => config.mode == .external and config.family != .timed,
                .repetitions => config.family != .timed,
                .duration => config.family == .timed,
                .distance => false,
            };
            if (!compatible) return self.fail(try self.field(req, "progressionRequirement"), "program.policy_incompatible", "The slot and progression track different metrics.");
        }
        if (r.requiredExerciseIds.len != 0) {
            if (pool.exerciseIds.len != 0 or pool.exerciseFamilyIds.len != 0)
                return self.fail(try self.field(req, "requiredExerciseIds"), "program.pool_ambiguous", "Use only one candidate universe.");
            pool.exerciseIds = r.requiredExerciseIds;
        }
        const exercises = try self.ids(pool.exerciseIds, try self.field(at, "pool/exerciseIds"), 32);
        const families = try self.ids(pool.exerciseFamilyIds, try self.field(at, "pool/exerciseFamilyIds"), 32);
        return .{ .adaptive = .{
            .universe = if (exercises.len + families.len == 0) .catalog else .{ .allowlist = .{ .exercise_ids = exercises, .family_ids = families } },
            .requirements = .{
                .muscles = .{ .ids = try self.ids(r.targetMuscleIds, try self.field(req, "targetMuscleIds"), 32) },
                .movement_patterns = .{ .ids = try self.ids(r.movementPatternIds, try self.field(req, "movementPatternIds"), 32) },
                .exercise_families = .{ .ids = try self.ids(r.exerciseFamilyIds, try self.field(req, "exerciseFamilyIds"), 32) },
                .equipment = .{ .ids = try self.ids(r.requiredEquipmentIds, try self.field(req, "requiredEquipmentIds"), 32), .mode = .all },
                .excluded_exercise_ids = try self.ids(r.excludedExerciseIds, try self.field(req, "excludedExerciseIds"), 32),
            },
        } };
    }

    fn item(self: *Builder, value: c.ProgramSessionItem, options: c.ProgramAuthoring, role_id: Id, inherited: ?c.ProgramPolicy, at: []const u8) !definition.Item {
        switch (value) {
            inline else => |v| {
                const slot = try self.id(v.id, try self.field(at, "id"));
                const assignment_value = (try self.assignment(v.policy, v.progression, at, "policy")) orelse inherited orelse
                    return self.fail(try self.field(at, "policy"), "program.policy_missing", "Assign an exercise policy or inherited default.");
                const state = assignment_value.stateId orelse try self.path("{s}/{s}", .{ role_id.bytes, slot.bytes });
                if (value == .fixed and v.optional == true and (value.fixed.anchor == .required or value.fixed.anchor == .block))
                    return self.fail(try self.field(at, "optional"), "program.anchor", "An anchored lift cannot be optional.");
                return .{
                    .id = slot,
                    .presence = if (v.optional orelse false) .optional else .required,
                    .selection = try self.selection(value, options, at, assignment_value.config),
                    .progression = .{ .state_id = try self.id(state, try self.field(at, "policy/stateId")), .method = .{ .policy = .{ .config = assignment_value.config } } },
                    .ordering = .{
                        .priority_tier = v.ordering.priorityTier,
                        .before_slot_ids = try self.ids(v.ordering.beforeItemIds, try self.field(at, "ordering/beforeItemIds"), 16),
                        .after_slot_ids = try self.ids(v.ordering.afterItemIds, try self.field(at, "ordering/afterItemIds"), 16),
                    },
                };
            },
        }
    }

    fn role(self: *Builder, source: c.ProgramSessionRoleDefinition, options: c.ProgramAuthoring, inherited: ?c.ProgramPolicy, at: []const u8) !definition.Role {
        const role_id = try self.id(source.id, try self.field(at, "id"));
        if (source.items.len == 0 or source.items.len > 16 or self.count + source.items.len > max_items)
            return self.fail(try self.field(at, "items"), "program.limit", "Supply 1-16 slots per role and at most 256 slots overall.");
        self.count += source.items.len;
        const context = source.trainingContext;
        if (source.configuration != null or context.exercisePreferences.len != 0 or context.restrictions.len != 0 or
            context.requiredExerciseIds.len != 0 or context.excludedExerciseIds.len != 0 or context.musclePriorities.len != 0)
            return self.fail(at, "program.unsupported", "Use role musclePriorities and goals. Supply runtime restrictions through constraints.");
        if (source.expectedDurationMinutes == 0) return self.fail(try self.field(at, "expectedDurationMinutes"), "program.duration", "Duration must be positive.");
        const defaults = (try self.assignment(source.defaultPolicy, source.defaultProgression, at, "defaultPolicy")) orelse inherited;
        const items = try self.arena.alloc(definition.Item, source.items.len);
        var required = false;
        for (source.items, 0..) |v, i| {
            const where = try self.path("{s}/items/{d}/{s}", .{ at, i, @tagName(v) });
            items[i] = try self.item(v, options, role_id, defaults, where);
            if (items[i].presence == .required) required = true;
            for (items[0..i]) |prior| if (items[i].id.eql(prior.id))
                return self.fail(try self.field(where, "id"), "program.duplicate", "Slot IDs must be unique.");
        }
        if (!required) return self.fail(try self.field(at, "items"), "program.required", "At least one slot must be required.");
        try self.order(items, source.items, at);
        try self.checkPriorities(source.musclePriorities, try self.field(at, "musclePriorities"));
        if (source.adaptiveBudget) |spec| {
            const where = try self.field(at, "adaptiveBudget");
            const budget = toBudget(spec) catch return self.fail(where, "program.budget", "Invalid slot or muscle ID.");
            if (!budget.valid()) return self.fail(where, "program.budget", "Use positive set bounds spanning at most eight trials and a positive marginal duration.");
            for (options.muscleTargets) |target| {
                if (eq(spec.muscleId, target.muscleId)) break;
            } else return self.fail(try self.field(where, "muscleId"), "program.target_unknown", "Reference a declared muscle target.");
            for (items) |candidate| {
                if (!candidate.id.eql(budget.slot_id)) continue;
                const lane = candidate.progression orelse
                    return self.fail(where, "program.policy_incompatible", "A budget requires a progression policy.");
                const config = lane.method.policy.config;
                if (budget.minimum_sets > policy.setCount(config, null))
                    return self.fail(try self.field(where, "minimumSets"), "program.policy_incompatible", "The policy ceiling cannot meet this minimum.");
                break;
            } else return self.fail(try self.field(where, "slotId"), "program.slot_unknown", "Reference an existing slot.");
        }
        const resolved = try self.goals(options.goals, context.goals, at);
        for (resolved.goals.requirements) |r| {
            for (items) |candidate| {
                if (eq(candidate.id.bytes, r.slot_id)) break;
            } else return self.fail(try self.field(at, "trainingContext/goals/requirements"), "program.slot_unknown", "A goal references a missing slot.");
        }
        return .{ .id = role_id, .name = source.displayName orelse source.id, .purpose = source.description, .items = items, .expected_duration_minutes = source.expectedDurationMinutes };
    }

    fn goals(self: *Builder, global: c.GoalSet, local: c.GoalSet, at: []const u8) !profile.Resolved {
        const where = try self.field(at, "trainingContext/goals");
        const base = translateGoalSet(self.arena, global) catch |err| {
            if (err == error.OutOfMemory) return err;
            return self.fail(root ++ "/authoring/goals", "program.goals", "Invalid goal set.");
        };
        const layer = translateGoalSet(self.arena, local) catch |err| {
            if (err == error.OutOfMemory) return err;
            return self.fail(where, "program.goals", "Invalid role goals.");
        };
        for ([_]profile.GoalSet{ base, layer }, 0..) |g, i| {
            const prefix = if (i == 0) root ++ "/authoring/goals" else where;
            if (!profile.validGoals(g)) return self.fail(prefix, "program.goals", "Invalid goal set.");
            if (g.primary) |primary| if (primary.family == .custom or primary.family == .limited_equipment)
                return self.fail(try self.field(prefix, "primary/id"), "program.goal_unknown", "Specify a supported outcome and use equipmentMode for equipment.");
            for (g.secondary, 0..) |secondary, j| if (secondary.family == .custom or secondary.family == .limited_equipment)
                return self.fail(try self.path("{s}/secondary/{d}/id", .{ prefix, j }), "program.goal_unknown", "Unsupported secondary goal.");
        }
        const resolved = profile.resolve(self.arena, .{ .id = "definition" }, .{ .goals = base }, .{ .goals = layer }, .{}) catch |err| {
            if (err == error.OutOfMemory) return err;
            return self.fail(where, "program.goals", "Invalid or conflicting goal layers.");
        };
        return resolved.value;
    }

    fn checkPriorities(self: *Builder, values: []const c.MusclePriority, at: []const u8) !void {
        if (values.len > 16) return self.fail(at, "program.limit", "At most 16 muscle priorities.");
        for (values, 0..) |v, i| {
            const where = try self.path("{s}/{d}", .{ at, i });
            _ = try self.id(v.muscleId, try self.field(where, "muscleId"));
            if (v.weight == 0) return self.fail(try self.field(where, "weight"), "program.weight", "Weights must be positive.");
            for (values[0..i]) |p| if (eq(p.muscleId, v.muscleId))
                return self.fail(where, "program.duplicate", "Duplicate muscle priority.");
        }
    }

    fn order(self: *Builder, items: []const definition.Item, source: []const c.ProgramSessionItem, at: []const u8) !void {
        var edges = [_]u16{0} ** 16;
        for (items, 0..) |v, i| {
            for ([_][]const Id{ v.ordering.before_slot_ids, v.ordering.after_slot_ids }, 0..) |refs, direction| {
                for (refs, 0..) |ref, j| {
                    const index = for (items, 0..) |candidate, k| {
                        if (candidate.id.eql(ref)) break k;
                    } else return self.fail(try self.path("{s}/items/{d}/{s}/ordering/{s}/{d}", .{ at, i, @tagName(source[i]), if (direction == 0) "beforeItemIds" else "afterItemIds", j }), "program.slot_unknown", "Unknown ordering reference.");
                    const from = if (direction == 0) i else index;
                    const to = if (direction == 0) index else i;
                    edges[from] |= @as(u16, 1) << @intCast(to);
                }
            }
        }
        for (0..items.len) |k| for (0..items.len) |i| {
            if (edges[i] & (@as(u16, 1) << @intCast(k)) != 0) edges[i] |= edges[k];
        };
        for (0..items.len) |i| if (edges[i] & (@as(u16, 1) << @intCast(i)) != 0)
            return self.fail(try self.path("{s}/items/{d}/{s}/ordering", .{ at, i, @tagName(source[i]) }), "program.cycle", "Cyclic slot ordering.");
    }

    fn block(self: *Builder, source: c.ProgramBlockDefinition, options: c.ProgramAuthoring, at: []const u8) !definition.Block {
        const block_id = try self.id(source.id, try self.field(at, "id"));
        if (source.configuration != null) return self.fail(try self.field(at, "configuration"), "program.unsupported", "Opaque configuration is unsupported.");
        if (source.sessionRoles.len == 0 or source.sessionRoles.len > definition.max_roles_per_block)
            return self.fail(try self.field(at, "sessionRoles"), "program.limit", "Supply 1-64 roles.");
        const defaults = (try self.assignment(source.defaultPolicy, source.defaultProgression, at, "defaultPolicy")) orelse options.defaultPolicy;
        try self.checkPriorities(source.musclePriorities, try self.field(at, "musclePriorities"));
        const roles = try self.arena.alloc(definition.Role, source.sessionRoles.len);
        var lanes: [max_items]Id = undefined;
        var count: usize = 0;
        for (source.sessionRoles, 0..) |r, i| {
            const where = try self.path("{s}/sessionRoles/{d}", .{ at, i });
            roles[i] = try self.role(r, options, defaults, where);
            for (roles[0..i]) |prior| if (roles[i].id.eql(prior.id))
                return self.fail(try self.field(where, "id"), "program.duplicate", "Duplicate role ID.");
            for (roles[i].items, 0..) |v, j| {
                const progression = v.progression orelse
                    return self.fail(where, "program.policy_incompatible", "A slot requires a progression policy.");
                const lane = progression.state_id;
                for (lanes[0..count]) |other| if (lane.eql(other))
                    return self.fail(try self.path("{s}/items/{d}/{s}", .{ where, j, @tagName(r.items[j]) }), "program.duplicate", "Assign unique progression lane IDs in a block.");
                lanes[count] = lane;
                count += 1;
            }
        }
        const schedule = try author_schedule.translate(self.arena, source.schedule, roles, try self.field(at, "schedule"), &self.issue);
        if (source.microcycleCount == 0 or @as(u64, source.microcycleCount) * definition.scheduleLength(schedule) > std.math.maxInt(u32))
            return self.fail(try self.field(at, "microcycleCount"), "program.limit", "Invalid block length.");
        var result = definition.Block{
            .id = block_id,
            .name = source.displayName orelse source.id,
            .roles = roles,
            .schedule = schedule,
            .length = .{ .completed_microcycles = source.microcycleCount },
            .phase = @enumFromInt(@intFromEnum(source.phase)),
            .phase_semantic = source.phaseSemantic,
            .next_block_id = if (source.nextBlockId) |next| try self.id(next, try self.field(at, "nextBlockId")) else null,
        };
        if (result.phase == .deload)
            return self.fail(try self.field(at, "phase"), "program.deload", "Use the block deload rule to describe the position and prescription change.");
        if (source.deload) |d| {
            if (d.microcycle >= source.microcycleCount or count > mesocycle.max_assignments)
                return self.fail(try self.field(at, "deload"), "program.deload", "Choose a position inside a non-deload block with at most 64 lanes.");
            const assignments = try self.arena.alloc(mesocycle.Assignment, count);
            for (assignments, lanes[0..count]) |*a, lane| a.* = .{ .lane_id = lane, .set_ceiling = d.setCeiling, .rir = d.targetRir };
            const steps = try self.arena.alloc(mesocycle.Step, 1);
            steps[0] = .{ .start = 0, .phase = result.phase, .targets = .{} };
            result.mesocycle = .{ .steps = steps, .scheduled_at = d.microcycle, .deload = .{ .assignments = assignments } };
            if (!mesocycle.valid(result, result.mesocycle.?))
                return self.fail(try self.field(at, "deload"), "program.policy_incompatible", "The deload must be valid for every lane.");
        }
        if (result.mesocycle == null and result.phase != .base) {
            const steps = try self.arena.alloc(mesocycle.Step, 1);
            steps[0] = .{ .start = 0, .phase = result.phase, .targets = .{} };
            result.mesocycle = .{ .steps = steps };
        }
        return result;
    }

    fn targets(self: *Builder, options: c.ProgramAuthoring, source: Id, version: u32) ![]const volume.Target {
        if (options.muscleTargets.len > volume.max_muscles) return self.fail(root ++ "/authoring/muscleTargets", "program.limit", "Too many muscle targets.");
        const result = try self.arena.alloc(volume.Target, options.muscleTargets.len);
        for (options.muscleTargets, 0..) |target, i| {
            const at = try self.path(root ++ "/authoring/muscleTargets/{d}", .{i});
            const muscle = try self.id(target.muscleId, try self.field(at, "muscleId"));
            for (result[0..i]) |previous| if (muscle.eql(previous.muscle_id))
                return self.fail(at, "program.duplicate", "Duplicate muscle target.");
            result[i] = .{
                .muscle_id = muscle,
                .minimum = @as(u64, target.minimumSets) * volume.units_per_set,
                .preferred_minimum = @as(u64, target.preferredSets) * volume.units_per_set,
                .hard_cap = if (target.maximumSets) |n| @as(u64, n) * volume.units_per_set else null,
                .desired_exposures = target.desiredExposures,
                .source = .{ .kind = .program_strategy, .id = source, .version = version },
            };
            if (!volume.validTarget(result[i]) or target.desiredExposures == 0)
                return self.fail(at, "program.target", "Order the set bounds and specify positive exposures.");
        }
        return result;
    }

    fn build(self: *Builder, doc: c.ProgramDefinitionDocument) !Compiled {
        if (doc.schemaVersion != 1) return self.fail(root ++ "/schemaVersion", "program.version", "Expected document schema 1.");
        if (!eq(doc.strategy.id, strategy_id)) return self.fail(root ++ "/strategy/id", "program.strategy", "Expected caudex.declarative.");
        if (doc.strategy.configVersion != 1) return self.fail(root ++ "/strategy/configVersion", "program.version", "Expected strategy configuration 1.");
        if (doc.strategy.versionRequirement) |v| if (!eq(v, "0.1.0"))
            return self.fail(root ++ "/strategy/versionRequirement", "program.version", "Expected strategy version 0.1.0.");
        if (!emptyObject(doc.strategy.config)) return self.fail(root ++ "/strategy/config", "program.unsupported", "Use an empty strategy configuration and typed authoring fields.");
        const options = doc.authoring orelse return self.fail(root ++ "/authoring", "program.authoring", "Supply declarative authoring options.");
        _ = try self.id(options.catalogId, root ++ "/authoring/catalogId");
        if (options.catalogVersion == 0) return self.fail(root ++ "/authoring/catalogVersion", "program.version", "Pin a positive catalog version.");
        if (options.policyVersion != 1) return self.fail(root ++ "/authoring/policyVersion", "program.version", "Unsupported exercise policy version.");
        if (options.defaultPolicy) |p| try self.checkPolicy(p, root ++ "/authoring/defaultPolicy");
        const program_id = try self.id(doc.id, root ++ "/id");
        const version = std.fmt.parseUnsigned(u32, doc.version, 10) catch
            return self.fail(root ++ "/version", "program.version", "Expected a positive canonical integer string.");
        if (version == 0 or doc.version[0] == '0' or std.mem.indexOfNone(u8, doc.version, "0123456789") != null)
            return self.fail(root ++ "/version", "program.version", "Expected a positive canonical integer string.");
        if (doc.displayName.len == 0) return self.fail(root ++ "/displayName", "program.name", "Provide a display name.");
        if (options.pools.len > 32) return self.fail(root ++ "/authoring/pools", "program.limit", "At most 32 pools.");
        for (options.pools, 0..) |pool, i| {
            const at = try self.path(root ++ "/authoring/pools/{d}", .{i});
            _ = try self.id(pool.id, try self.field(at, "id"));
            for (options.pools[0..i]) |prior| if (eq(prior.id, pool.id))
                return self.fail(at, "program.duplicate", "Duplicate pool ID.");
            if (pool.exerciseIds.len == 0) return self.fail(at, "program.pool_empty", "A named pool needs at least one exercise.");
            _ = try self.ids(pool.exerciseIds, try self.field(at, "exerciseIds"), 32);
        }
        const muscle_targets = try self.targets(options, program_id, version);
        if (doc.blocks.len == 0 or doc.blocks.len > definition.max_blocks)
            return self.fail(root ++ "/blocks", "program.limit", "Supply 1-32 blocks.");
        const blocks = try self.arena.alloc(definition.Block, doc.blocks.len);
        for (doc.blocks, 0..) |b, i| {
            const at = try self.path(root ++ "/blocks/{d}", .{i});
            blocks[i] = try self.block(b, options, at);
            for (blocks[0..i]) |prior| if (blocks[i].id.eql(prior.id))
                return self.fail(try self.field(at, "id"), "program.duplicate", "Duplicate block ID.");
        }
        var normalized = doc;
        normalized.configurationFingerprint = "";
        const digest = try fingerprint(self.arena, normalized);
        if (!eq(doc.configurationFingerprint, "auto") and !eq(doc.configurationFingerprint, digest))
            return self.fail(root ++ "/configurationFingerprint", "program.fingerprint", "The pinned document has changed.");
        normalized.configurationFingerprint = digest;
        const program = definition.ProgramDefinition{
            .id = program_id,
            .version = version,
            .display_name = doc.displayName,
            .description = doc.description,
            .fingerprint = digest,
            .source = strategy_id,
            .strategy = .adaptive_hypertrophy,
            .blocks = blocks,
        };
        try self.transitions(program);
        var storage: [64]definition.Issue = undefined;
        const issues = definition.validate(program, &storage) catch return self.fail(root, "program.invalid", "Too many validation issues.");
        if (issues.len != 0) return self.fail(issues[0].path, issues[0].code, issues[0].message);
        return .{ .program = program, .document = normalized, .targets = muscle_targets };
    }

    fn transitions(self: *Builder, program: definition.ProgramDefinition) !void {
        for (0..program.blocks.len) |start| {
            var seen = [_]bool{false} ** definition.max_blocks;
            var i = start;
            while (i < program.blocks.len) {
                seen[i] = true;
                const next = if (program.blocks[i].next_block_id) |key|
                    definition.findBlockIndex(program, key) orelse return self.fail(try self.path(root ++ "/blocks/{d}/nextBlockId", .{i}), "program.block_unknown", "Unknown successor block.")
                else
                    i + 1;
                if (next < program.blocks.len and seen[next])
                    return self.fail(try self.path(root ++ "/blocks/{d}/nextBlockId", .{i}), "program.cycle", "Cyclic block transition.");
                i = next;
            }
        }
    }
};

fn toBudget(spec: c.ProgramAdaptiveBudget) !SetBudget {
    return .{
        .slot_id = try Id.parse(spec.slotId),
        .muscle_id = try Id.parse(spec.muscleId),
        .minimum_sets = spec.minimumSets,
        .maximum_sets = spec.maximumSets,
        .minutes_per_set = spec.minutesPerSet,
    };
}

fn emptyObject(value: std.json.Value) bool {
    return value == .object and value.object.count() == 0;
}

fn fingerprint(arena: Allocator, document: c.ProgramDefinitionDocument) ![]const u8 {
    const output = try arena.alloc(u8, 64);
    const buffer = try arena.alloc(u8, 1024 * 1024);
    defer arena.free(buffer);
    var writer = std.Io.Writer.fixed(buffer);
    std.json.Stringify.value(document, .{}, &writer) catch return error.OutputLimitReached;
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(writer.buffered(), &digest, .{});
    @memcpy(output, &std.fmt.bytesToHex(digest, .lower));
    return output;
}

/// Results borrow the document and caller's arena. Validation returns the first
/// structural issue in document order. Equipment is checked only by composition.
pub fn compile(arena: Allocator, document: c.ProgramDefinitionDocument) !Result {
    var builder = Builder{ .arena = arena };
    const result = builder.build(document) catch |err| switch (err) {
        error.InvalidDefinition => return .{ .invalid = builder.issue },
        else => return err,
    };
    return .{ .compiled = result };
}

pub fn instantiate(arena: Allocator, input: c.ProgramInstantiationRequest) !Saved {
    const result = try compile(arena, input.definition);
    if (result == .invalid) return error.InvalidDefinition;
    const compiled = result.compiled;
    if (input.schemaVersion != 1) return error.UnsupportedVersion;
    if (!emptyObject(input.configuration) or input.strategyState != null) return error.InvalidRequest;
    if (input.startedOn) |date| if (!program_planning.validDate(date)) return error.InvalidRequest;
    const instance = lifecycle.ProgramInstance{
        .id = try Id.parse(input.instanceId),
        .athlete_id = try Id.parse(input.athleteId),
        .definition = definition.reference(compiled.program),
        .started_on = input.startedOn,
        .lifecycle = switch (input.lifecycle) {
            .planned => .created,
            .active => .active,
            else => return error.InvalidRequest,
        },
    };
    return .{ .definition = compiled.document, .instance = instance, .state = lifecycle.initialState(instance) };
}

pub fn prepare(arena: Allocator, input: Prepare) !Prepared {
    if (input.schemaVersion != 1) return error.UnsupportedVersion;
    if (input.durations.len > hypertrophy.max_duration_estimates) return error.InvalidRequest;
    try session.validate(input.snapshot);
    try session.validate(input.constraints);
    try session.validate(input.durations);
    const saved = input.saved;
    try session.validate(saved.instance);
    try session.validate(saved.state);
    if (eq(saved.definition.configurationFingerprint, "auto")) return error.StateMismatch;
    const result = try compile(arena, saved.definition);
    if (result != .compiled) return error.InvalidDefinition;
    const compiled = result.compiled;
    const options = compiled.document.authoring orelse return error.InvalidDefinition;
    if (saved.state.block_index >= compiled.program.blocks.len) return error.InvalidCursor;
    const block = compiled.program.blocks[saved.state.block_index];
    const length = definition.scheduleLength(block.schedule);
    const position = @as(u64, saved.state.microcycle_index) * length + saved.state.session_cursor;
    if (saved.state.microcycle_index >= block.length.completed_microcycles or
        saved.state.session_cursor >= length or position != saved.state.block_completed_occurrences or
        position > saved.state.completed_occurrences) return error.InvalidCursor;
    if (!eq(input.catalogId, options.catalogId) or input.catalogVersion != options.catalogVersion)
        return error.StateMismatch;
    if (input.snapshot.targets.len != 0) return error.InvalidRequest;
    const local: ?lifecycle.LocalDate = if (input.localDate) |date| blk: {
        if (!program_planning.validDate(date.isoDate)) return error.InvalidRequest;
        break :blk .{ .iso_date = date.isoDate, .weekday = @enumFromInt(@intFromEnum(date.weekday)) };
    } else null;
    const planned = try lifecycle.resolvePlannedSession(try arena.alloc(u8, lifecycle.max_occurrence_id_bytes), try arena.alloc(plan.Slot, 16), compiled.program, saved.instance, saved.state, local);
    const intent = planned.intent;
    const source = compiled.document.blocks[saved.state.block_index];
    const role = for (source.sessionRoles) |r| {
        if (eq(r.id, intent.role_id.bytes)) break r;
    } else return error.InvalidDefinition;
    var builder = Builder{ .arena = arena };
    const resolved = try builder.goals(options.goals, role.trainingContext.goals, root);
    var goals = resolved.goals;
    var sources = resolved.goal_sources;
    if (goals.target_minutes == null and role.expectedDurationMinutes != null) {
        goals.target_minutes = role.expectedDurationMinutes;
        sources.target_minutes = .program;
    }
    const weights = if (role.musclePriorities.len != 0) role.musclePriorities else source.musclePriorities;
    const priorities = try arena.alloc(hypertrophy.MusclePriority, weights.len);
    for (weights, priorities) |p, *dest| dest.* = .{
        .muscle_id = try Id.parse(p.muscleId),
        .weight = p.weight orelse switch (p.priority) {
            .emphasize => 4,
            .balanced => 3,
            .maintain => 2,
            .deprioritize => 1,
        },
    };
    var snapshot = input.snapshot;
    snapshot.targets = compiled.targets;
    return .{
        .compose = .{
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
            .snapshot = snapshot,
            .priorities = priorities,
            .constraints = input.constraints,
            .durations = input.durations,
            .goals = goals,
            .goal_sources = sources,
            .budget = if (role.adaptiveBudget != null and planned.block_phase != .deload)
                try toBudget(role.adaptiveBudget.?)
            else
                null,
        },
        .on_completion = try lifecycle.proposeAdvancement(compiled.program, saved.state, planned, .completed),
    };
}
