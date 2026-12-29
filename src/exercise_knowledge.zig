//! Deterministic queries over host-supplied exercise knowledge.

const std = @import("std");
const canonical = @import("canonical.zig");
const training = @import("training.zig");
const policy = @import("progression/policy.zig");

pub const ProgressionRequirement = enum {
    externally_loadable_repetitions,
    repetitions,
    duration,
    distance,
};

pub const Compatibility = enum { compatible, incompatible, unknown };

pub const Query = struct {
    muscle_id: ?training.Id = null,
    movement_pattern_id: ?training.Id = null,
    available_equipment_ids: ?[]const training.Id = null,
    progression_requirement: ?ProgressionRequirement = null,
    excluded_restriction_ids: []const training.Id = &.{},
};

pub const Mismatch = enum {
    muscle_not_targeted,
    movement_pattern_missing,
    required_equipment_unavailable,
    progression_incompatible,
    movement_restriction,
};

pub const MatchResult = struct {
    matches: bool,
    mismatches: []const Mismatch,
};

/// Evaluates composable exercise constraints in stable rule order. Unknown
/// optional knowledge is permissive except for positive taxonomy filters,
/// which cannot be proven without the requested classification.
pub fn match(
    exercise: training.Exercise,
    query: Query,
    mismatch_storage: []Mismatch,
) error{OutputTooSmall}!MatchResult {
    var count: usize = 0;
    if (query.muscle_id) |muscle| {
        for (exercise.muscle_contributions) |contribution| {
            if (contribution.muscle_id.eql(muscle)) break;
        } else try appendMismatch(mismatch_storage, &count, .muscle_not_targeted);
    }
    if (query.movement_pattern_id) |pattern| {
        if (!hasMovementPattern(exercise, pattern.bytes))
            try appendMismatch(mismatch_storage, &count, .movement_pattern_missing);
    }
    if (query.available_equipment_ids) |available| {
        if (!requiredEquipmentSatisfied(exercise, available))
            try appendMismatch(mismatch_storage, &count, .required_equipment_unavailable);
    }
    if (query.progression_requirement) |requirement| {
        if (progressionCompatibility(exercise, requirement) == .incompatible)
            try appendMismatch(mismatch_storage, &count, .progression_incompatible);
    }
    for (query.excluded_restriction_ids) |restriction| {
        if (hasRestriction(exercise, restriction.bytes)) {
            try appendMismatch(mismatch_storage, &count, .movement_restriction);
            break;
        }
    }
    return .{ .matches = count == 0, .mismatches = mismatch_storage[0..count] };
}

pub fn progressionCompatibility(
    exercise: training.Exercise,
    requirement: ProgressionRequirement,
) Compatibility {
    const knowledge = exercise.knowledge orelse return .unknown;
    const capabilities = knowledge.progressionCapabilities orelse return .unknown;
    return switch (requirement) {
        .externally_loadable_repetitions => combine(
            capabilities.externalLoad,
            capabilities.repetitions,
        ),
        .repetitions => fromOptional(capabilities.repetitions),
        .duration => fromOptional(capabilities.duration),
        .distance => fromOptional(capabilities.distance),
    };
}

pub fn policyRequirement(config: policy.Config) ProgressionRequirement {
    if (config.family == .timed) return .duration;
    return switch (config.mode) {
        .bodyweight, .assisted => .repetitions,
        .external, .weighted => .externally_loadable_repetitions,
    };
}

/// Missing catalog facts remain permissive. A known load must have the same
/// meaning as the policy's load, especially when less assistance is harder.
pub fn policyCompatibility(exercise: training.Exercise, config: policy.Config) Compatibility {
    const knowledge = exercise.knowledge orelse return .unknown;
    if (knowledge.loadingMode) |mode| {
        const matches = if (config.family == .timed)
            mode == .duration or mode == .distance_duration or mode == .load_duration or
                mode == .bodyweight
        else switch (config.mode) {
            .bodyweight => mode == .bodyweight or mode == .repetitions_only,
            .assisted => mode == .assisted_bodyweight,
            .weighted => mode == .bodyweight_plus_load,
            .external => mode == .external_load or mode == .machine_load,
        };
        if (!matches and mode != .other) return .incompatible;
    }
    const capabilities = knowledge.progressionCapabilities orelse return .unknown;
    const base = progressionCompatibility(exercise, policyRequirement(config));
    if (base == .incompatible) return .incompatible;
    const extra = [_]?bool{
        if (config.mode == .assisted) capabilities.assistanceReduction else true,
        if (config.family == .percentage or config.family == .amrap)
            capabilities.percentageOneRepMax
        else
            true,
        if (config.family == .amrap) capabilities.amrap else true,
        if (config.family == .dynamic_rir or config.family == .strength_rpe)
            capabilities.effortTarget
        else
            true,
    };
    var result = base;
    for (extra) |flag| {
        if (flag == false) return .incompatible;
        if (flag == null) result = .unknown;
    }
    return result;
}

/// Every filter applies to the same complete setup, preventing combinations
/// assembled from unrelated alternatives.
pub const SetupFilter = struct {
    available: ?[]const training.Id = null,
    excluded: []const training.Id = &.{},
    required: []const training.Id = &.{},
    require_any: bool = false,

    fn availableId(self: SetupFilter, id: []const u8, family: ?[]const u8) bool {
        for (self.excluded) |excluded| {
            if (std.mem.eql(u8, id, excluded.bytes)) return false;
            if (family) |value| if (std.mem.eql(u8, value, excluded.bytes)) return false;
        }
        const available = self.available orelse return true;
        for (available) |item| if (std.mem.eql(u8, item.bytes, id)) return true;
        return false;
    }

    /// A requested implement (or family) must itself be usable. Another
    /// member of the same one_of group can satisfy inventory but not this pin.
    pub fn matchesRule(self: SetupFilter, exercise: training.Exercise, id: []const u8) bool {
        var binding = false;
        if (exercise.knowledge) |knowledge| {
            for (knowledge.equipmentRequirements) |rule| {
                if (rule.requirement == .optional) continue;
                binding = true;
                const family_match = if (rule.equipmentFamilyId) |family| std.mem.eql(u8, family, id) else false;
                if ((family_match or std.mem.eql(u8, rule.equipmentId, id)) and
                    self.availableId(rule.equipmentId, rule.equipmentFamilyId)) return true;
            }
        }
        if (!binding) for (exercise.equipment_ids) |item| {
            if (std.mem.eql(u8, item.bytes, id)) return self.availableId(id, null);
        };
        return false;
    }

    pub fn matches(self: SetupFilter, setup: []const []const u8) bool {
        if (setup.len == 0 or setup.len > 32) return false;
        for (setup) |id| if (!self.availableId(id, null)) return false;
        for (self.required) |id| {
            if (training.containsString(setup, id.bytes)) {
                if (self.require_any) return true;
            } else if (!self.require_any) return false;
        }
        return !self.require_any or self.required.len == 0;
    }

    pub fn find(self: SetupFilter, setups: []const []const []const u8) ?[]const []const u8 {
        if (setups.len > 16) return null;
        for (setups) |setup| if (self.matches(setup)) return setup;
        return null;
    }
};

pub fn requiredEquipmentSatisfied(
    exercise: training.Exercise,
    available: []const training.Id,
) bool {
    return equipmentAllowed(exercise, available, &.{});
}

pub fn equipmentAllowed(exercise: training.Exercise, available: []const training.Id, excluded: []const training.Id) bool {
    const filter = SetupFilter{ .available = available, .excluded = excluded };
    if (exercise.knowledge) |knowledge| {
        if (knowledge.equipmentConfigurations.len != 0) {
            return knowledge.equipmentRequirements.len == 0 and filter.find(knowledge.equipmentConfigurations) != null;
        }
        var has_structured_requirements = false;
        for (knowledge.equipmentRequirements, 0..) |requirement, index| {
            if (requirement.requirement == .one_of) {
                const group = requirement.alternativeGroup orelse return false;
                for (knowledge.equipmentRequirements[0..index]) |prior| {
                    if (prior.requirement == .one_of and
                        std.mem.eql(u8, prior.alternativeGroup orelse "", group)) break;
                } else {
                    has_structured_requirements = true;
                    for (knowledge.equipmentRequirements) |alternative| {
                        if (alternative.requirement != .one_of or
                            !std.mem.eql(u8, alternative.alternativeGroup orelse "", group)) continue;
                        if (filter.availableId(alternative.equipmentId, alternative.equipmentFamilyId)) break;
                    } else return false;
                }
                continue;
            }
            if (requirement.requirement != .required) continue;
            has_structured_requirements = true;
            if (!filter.availableId(requirement.equipmentId, requirement.equipmentFamilyId)) return false;
        }
        if (has_structured_requirements) return true;
    }
    for (exercise.equipment_ids) |required| {
        if (!filter.availableId(required.bytes, null)) return false;
    }
    return true;
}

pub fn movementPatterns(exercise: training.Exercise) []const []const u8 {
    if (exercise.knowledge) |knowledge| if (knowledge.movementPatterns.len != 0)
        return knowledge.movementPatterns;
    return &.{};
}

pub fn hasMovementPattern(exercise: training.Exercise, pattern_id: []const u8) bool {
    if (exercise.knowledge) |knowledge| if (knowledge.movementPatterns.len != 0) {
        for (knowledge.movementPatterns) |candidate| {
            if (std.mem.eql(u8, candidate, pattern_id)) return true;
        }
        return false;
    };
    for (exercise.movement_tags) |candidate| {
        if (std.mem.eql(u8, candidate.bytes, pattern_id)) return true;
    }
    return false;
}

pub fn hasRestriction(exercise: training.Exercise, restriction_id: []const u8) bool {
    const knowledge = exercise.knowledge orelse return false;
    for (knowledge.restrictionTags) |candidate| {
        if (std.mem.eql(u8, candidate, restriction_id)) return true;
    }
    return false;
}

pub fn relationshipIds(
    exercise: training.Exercise,
    kind: enum { variants, substitutes, similar, shared_progression_state },
) []const []const u8 {
    const knowledge = exercise.knowledge orelse return &.{};
    return switch (kind) {
        .variants => knowledge.relationships.variantIds,
        .substitutes => knowledge.relationships.substituteIds,
        .similar => knowledge.relationships.similarExerciseIds,
        .shared_progression_state => knowledge.relationships.sharedProgressionStateIds,
    };
}

fn combine(left: ?bool, right: ?bool) Compatibility {
    if (left == false or right == false) return .incompatible;
    if (left == true and right == true) return .compatible;
    return .unknown;
}

fn fromOptional(value: ?bool) Compatibility {
    if (value) |known| return if (known) .compatible else .incompatible;
    return .unknown;
}

fn appendMismatch(storage: []Mismatch, count: *usize, mismatch: Mismatch) error{OutputTooSmall}!void {
    if (count.* == storage.len) return error.OutputTooSmall;
    storage[count.*] = mismatch;
    count.* += 1;
}

test "explicit duration-only capability rejects load and repetition progression" {
    const exercise = training.Exercise{
        .id = try .parse("plank"),
        .knowledge = canonical.ExerciseKnowledge{
            .progressionCapabilities = .{ .externalLoad = false, .repetitions = false, .duration = true },
        },
    };
    try std.testing.expectEqual(
        Compatibility.incompatible,
        progressionCompatibility(exercise, .externally_loadable_repetitions),
    );
}

test "structured multi-equipment requirements are authoritative" {
    const requirements = [_]canonical.EquipmentRequirement{
        .{ .equipmentId = "dumbbell", .role = .load_bearing },
        .{ .equipmentId = "adjustable-bench", .role = .support },
    };
    const exercise = training.Exercise{
        .id = try .parse("incline-dumbbell-press"),
        .knowledge = .{ .equipmentRequirements = &requirements },
    };
    const dumbbell = [_]training.Id{try .parse("dumbbell")};
    const complete = [_]training.Id{ try .parse("adjustable-bench"), try .parse("dumbbell") };
    try std.testing.expect(!requiredEquipmentSatisfied(exercise, &dumbbell));
    try std.testing.expect(requiredEquipmentSatisfied(exercise, &complete));
}

test "query reports deterministic reasons" {
    const exercise = training.Exercise{
        .id = try .parse("plank"),
        .knowledge = .{
            .movementPatterns = &.{"trunk-anti-extension"},
            .restrictionTags = &.{"floor-access"},
            .progressionCapabilities = .{ .externalLoad = false, .repetitions = false, .duration = true },
        },
    };
    var mismatches: [5]Mismatch = undefined;
    const result = try match(exercise, .{
        .movement_pattern_id = try .parse("horizontal-push"),
        .progression_requirement = .externally_loadable_repetitions,
        .excluded_restriction_ids = &.{try .parse("floor-access")},
    }, &mismatches);
    try std.testing.expectEqualDeep(
        &[_]Mismatch{ .movement_pattern_missing, .progression_incompatible, .movement_restriction },
        result.mismatches,
    );
}

test "policy compatibility respects loading direction and required evidence" {
    const assisted = training.Exercise{
        .id = try .parse("assisted"),
        .knowledge = .{
            .loadingMode = .assisted_bodyweight,
            .progressionCapabilities = .{
                .repetitions = true,
                .assistanceReduction = true,
                .externalLoad = false,
            },
        },
    };
    try std.testing.expectEqual(Compatibility.compatible, policyCompatibility(assisted, .{
        .family = .load_increment,
        .mode = .assisted,
    }));
    try std.testing.expectEqual(Compatibility.incompatible, policyCompatibility(assisted, .{
        .family = .load_increment,
        .mode = .weighted,
    }));
    const press = training.Exercise{
        .id = try .parse("press"),
        .knowledge = .{ .progressionCapabilities = .{
            .externalLoad = true,
            .repetitions = true,
            .effortTarget = false,
            .percentageOneRepMax = false,
        } },
    };
    for ([_]policy.Family{ .strength_rpe, .dynamic_rir, .percentage, .amrap }) |family| {
        try std.testing.expectEqual(Compatibility.incompatible, policyCompatibility(press, .{ .family = family }));
    }
    const timed = policy.Config{ .family = .timed, .mode = .bodyweight };
    try std.testing.expectEqual(Compatibility.compatible, policyCompatibility(.{
        .id = try .parse("plank"),
        .knowledge = .{ .loadingMode = .duration, .progressionCapabilities = .{ .duration = true } },
    }, timed));
    try std.testing.expectEqual(Compatibility.unknown, policyCompatibility(.{ .id = press.id }, timed));
}

test "equipment alternatives are complete setups and descriptive modalities do not grant capabilities" {
    const ex = training.Exercise{
        .id = try .parse("custom:press"),
        .equipment_ids = &.{try .parse("barbell")},
        .knowledge = .{
            .equipmentConfigurations = &.{ &.{ "barbell", "bench" }, &.{ "cable", "handle" } },
            .modalities = &.{ "strength", "conditioning" },
            .progressionCapabilities = .{ .externalLoad = true, .repetitions = true, .duration = false },
        },
    };
    const bar = try training.Id.parse("barbell");
    const bench = try training.Id.parse("bench");
    const cable = try training.Id.parse("cable");
    const handle = try training.Id.parse("handle");
    try std.testing.expect(requiredEquipmentSatisfied(ex, &.{ bar, bench }));
    try std.testing.expect(requiredEquipmentSatisfied(ex, &.{ cable, handle }));
    try std.testing.expect(!requiredEquipmentSatisfied(ex, &.{bar}));
    try std.testing.expect(!requiredEquipmentSatisfied(ex, &.{ bar, handle }));
    try std.testing.expect(!requiredEquipmentSatisfied(ex, &.{ cable, bench }));
    try std.testing.expectEqual(.incompatible, progressionCompatibility(ex, .duration));
    try std.testing.expectEqual(.compatible, progressionCompatibility(ex, .externally_loadable_repetitions));
    const optional = training.Exercise{ .id = ex.id, .equipment_ids = &.{bar}, .knowledge = .{
        .equipmentRequirements = &.{.{ .equipmentId = "straps", .requirement = .optional }},
    } };
    try std.testing.expect(requiredEquipmentSatisfied(optional, &.{bar}));
    try std.testing.expect(!requiredEquipmentSatisfied(optional, &.{try .parse("unknown")}));
}

test "conflicting classifications and equivalent configurations are rejected" {
    const id = try training.Id.parse("press");
    for ([_]canonical.ExerciseKnowledge{
        .{ .modalities = &.{ "strength", "strength" } },
        .{ .equipmentConfigurations = &.{&.{}} },
        .{ .equipmentConfigurations = &.{&.{ "bench", "bench" }} },
        .{ .equipmentConfigurations = &.{ &.{ "bench", "bar" }, &.{ "bar", "bench" } } },
        .{ .equipmentConfigurations = &.{&.{"bar"}}, .equipmentRequirements = &.{.{ .equipmentId = "bench" }} },
    }) |k| try std.testing.expect(!training.validKnowledge(.{ .id = id, .knowledge = k }));
    try std.testing.expect(!training.validKnowledge(.{ .id = id, .muscle_contributions = &.{
        .{ .muscle_id = id, .role = .primary }, .{ .muscle_id = id, .role = .secondary },
    } }));
}

test "bounded setup validation and independent one_of exclusions" {
    const id = try training.Id.parse("press");
    var items: [33][]const u8 = undefined;
    inline for (0..items.len) |i| items[i] = std.fmt.comptimePrint("item-{d}", .{i});
    var setups: [17][]const []const u8 = undefined;
    for (&setups, 0..) |*setup, i| setup.* = items[i..][0..1];
    for (15..18) |n| {
        try std.testing.expectEqual(n <= 16, training.validKnowledge(.{ .id = id, .knowledge = .{ .equipmentConfigurations = setups[0..n] } }));
        try std.testing.expectEqual(n <= 16, training.validKnowledge(.{ .id = id, .knowledge = .{ .modalities = items[0..n] } }));
    }
    for (31..34) |n| {
        try std.testing.expectEqual(n <= 32, training.validKnowledge(.{ .id = id, .knowledge = .{ .equipmentConfigurations = &.{items[0..n]} } }));
    }
    const exercise = training.Exercise{ .id = id, .knowledge = .{ .equipmentRequirements = &.{
        .{ .equipmentId = "bar", .requirement = .one_of, .alternativeGroup = "load" },
        .{ .equipmentId = "dumbbell", .requirement = .one_of, .alternativeGroup = "load" },
        .{ .equipmentId = "bench" },
        .{ .equipmentId = "straps", .requirement = .optional },
    } } };
    const available = [_]training.Id{ try .parse("bar"), try .parse("dumbbell"), try .parse("bench") };
    try std.testing.expect(equipmentAllowed(exercise, &available, &.{ try .parse("bar"), try .parse("straps") }));
    try std.testing.expect(!equipmentAllowed(exercise, &available, available[0..2]));
    try std.testing.expect(!equipmentAllowed(exercise, &available, available[2..]));
}
