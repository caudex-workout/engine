//! Stable, UI-neutral discovery metadata for compiled methodologies.
//!
//! This module owns the descriptor data serialized by canonical, C, WASM, and
//! npm boundaries. Presentation layout remains a host concern.

const std = @import("std");
const canonical = @import("canonical.zig");
const diagnostics = @import("diagnostics.zig");
const double_progression = @import("double_progression.zig");
const rpe_top_set_backoff = @import("rpe_top_set_backoff.zig");

pub const schema_version: u32 = 1;
pub const max_validation_issues: usize = 128;

pub const Operation = enum {
    recommend,
    evaluate,
    validateConfig,
    validateState,
};

pub const FieldType = enum {
    integer,
    exactDecimal,
    measurement,
    enumeration,
    object,
    array,
    identifier,
};

pub const FieldDescriptor = struct {
    name: []const u8,
    description: []const u8,
    fieldType: FieldType,
    required: bool,
    defaultJson: ?[]const u8 = null,
    minimum: ?[]const u8 = null,
    maximum: ?[]const u8 = null,
    exactDecimal: bool = false,
    unitDimension: ?[]const u8 = null,
    enumChoices: []const []const u8 = &.{},
    deprecated: bool = false,
};

pub const MethodologyDescriptor = struct {
    id: []const u8,
    displayName: []const u8,
    description: []const u8,
    methodologyVersion: []const u8,
    configurationSchemaVersion: u32,
    stateSchemaVersion: u32,
    supportedOperations: []const Operation,
    fields: []const FieldDescriptor,
    configurationSchemaRef: []const u8,
    stateSchemaRef: []const u8,
    deprecated: bool = false,
};

pub const RegistryDescriptor = struct {
    schemaVersion: u32 = schema_version,
    methodologies: []const MethodologyDescriptor,
    /// Compatibility alias: v0.1 methodologies are exercise progression
    /// methods in the compositional programming architecture.
    progressionMethods: []const MethodologyDescriptor,
    programStrategies: []const ProgramStrategyDescriptor,
    rankingPolicies: []const canonical.SessionRankingPolicy = &.{},
    programPresets: []const ProgramPresetDescriptor,
    supportedOperations: []const []const u8,
};

pub const ProgramStrategyDescriptor = struct {
    id: []const u8,
    displayName: []const u8,
    description: []const u8,
    strategyVersion: []const u8,
    configurationSchemaVersion: u32,
    stateSchemaVersion: u32,
    supportedOperations: []const Operation,
    configurationSchemaRef: []const u8,
    stateSchemaRef: ?[]const u8 = null,
};

pub const ProgramPresetScheduleKind = enum {
    rotation,
    fixed_weekday,
};

pub const ProgramPresetFrequency = struct {
    minimumSessionsPerWeek: u8,
    maximumSessionsPerWeek: u8,
};

/// Stable metadata for a compiled program-definition builder. The complete
/// serializable definition is produced by that builder rather than duplicated
/// in discovery output.
pub const ProgramPresetDescriptor = struct {
    id: []const u8,
    displayName: []const u8,
    description: []const u8,
    definitionVersion: []const u8,
    scheduleKind: ProgramPresetScheduleKind,
    frequency: ProgramPresetFrequency,
    goals: []const []const u8,
    deprecated: bool = false,
};

const all_operations = [_]Operation{ .recommend, .evaluate, .validateConfig, .validateState };
const rpe_operations = [_]Operation{ .recommend, .validateConfig, .validateState };
/// Envelope tags in discovery order. The executor switches exhaustively on this type.
pub const ExecutionOperation = enum {
    recommend,
    evaluate,
    applyTrackingCommand,
    applyTrackingBatch,
    instantiateRecommendation,
    instantiateTemplate,
    completeForEvaluation,
    listMethodologies,
    describeMethodology,
    validateMethodologyConfig,
    validateMethodologyState,
    listCapabilities,
    composeSession,
    recommendProgram,
    evaluateProgram,
    validateProgramDefinition,
    instantiateProgram,
    prepareProgram,
    resolvePlannedSession,
    proposeProgramAdvancement,
    validateProgramSnapshot,
    acceptProgramAdvancement,
    programVisit,
    adaptVolume,
    reviewPreferences,
    rankExercises,
    findSubstitutes,
    calculateVolume,
    estimateVolume,
    exportPortable,
    validatePortableImport,
    resolveTrainingContext,
};

const canonical_operations = blk: {
    const fields = std.meta.fields(ExecutionOperation);
    var names: [fields.len][]const u8 = undefined;
    for (fields, 0..) |field, i| names[i] = field.name;
    break :blk names;
};

const rounding_choices = [_][]const u8{ "nearest", "up", "down" };
const hold_regress_choices = [_][]const u8{ "hold", "regress" };
const backoff_choices = [_][]const u8{ "percentage_of_top_set", "percentage_of_estimated_one_rep_max" };
const overshoot_choices = [_][]const u8{ "hold", "decrease_estimate" };
const undershoot_choices = [_][]const u8{ "hold", "increase_estimate" };
const formula_choices = [_][]const u8{"epley"};

const double_progression_fields = [_]FieldDescriptor{
    .{ .name = "repRange", .description = "Inclusive repetition range for working sets.", .fieldType = .object, .required = true },
    .{ .name = "repRange.min", .description = "Minimum target repetitions.", .fieldType = .integer, .required = true, .minimum = "1", .maximum = "65535" },
    .{ .name = "repRange.max", .description = "Maximum target repetitions.", .fieldType = .integer, .required = true, .minimum = "1", .maximum = "65535" },
    .{ .name = "workingSets", .description = "Number of prescribed working sets.", .fieldType = .integer, .required = true, .minimum = "1", .maximum = "64" },
    .{ .name = "advancementCriteria", .description = "Success thresholds used to advance load or repetitions.", .fieldType = .object, .required = true },
    .{ .name = "advancementCriteria.minimumSuccessfulSets", .description = "Minimum number of successful sets required to advance.", .fieldType = .integer, .required = true, .minimum = "1", .maximum = "64" },
    .{ .name = "advancementCriteria.minimumRepetitions", .description = "Minimum repetitions per successful set required to advance.", .fieldType = .integer, .required = true, .minimum = "1", .maximum = "65535" },
    .{ .name = "initialLoad", .description = "Initial load when history and methodology state have no value.", .fieldType = .measurement, .required = true, .exactDecimal = true, .unitDimension = "mass" },
    .{ .name = "loadIncrement", .description = "Exact load increase after successful progression.", .fieldType = .measurement, .required = true, .exactDecimal = true, .unitDimension = "mass" },
    .{ .name = "failurePolicy.onPartial", .description = "Action after a partial performance.", .fieldType = .enumeration, .required = true, .enumChoices = &hold_regress_choices },
    .{ .name = "failurePolicy.onFailure", .description = "Action after a failed performance.", .fieldType = .enumeration, .required = true, .enumChoices = &hold_regress_choices },
    .{ .name = "failurePolicy.regressionAmount", .description = "Exact load decrease when regression is selected.", .fieldType = .measurement, .required = true, .exactDecimal = true, .unitDimension = "mass" },
    .{ .name = "rounding.mode", .description = "Direction used to round prescribed loads.", .fieldType = .enumeration, .required = true, .enumChoices = &rounding_choices },
    .{ .name = "rounding.quantum", .description = "Exact available load increment.", .fieldType = .measurement, .required = true, .exactDecimal = true, .unitDimension = "mass" },
    .{ .name = "exerciseOverrides", .description = "Optional per-exercise configuration overrides.", .fieldType = .array, .required = false, .defaultJson = "[]" },
};

const rpe_fields = [_]FieldDescriptor{
    .{ .name = "initialEstimatedOneRepMax", .description = "Initial estimated one-repetition maximum.", .fieldType = .measurement, .required = true, .exactDecimal = true, .unitDimension = "mass" },
    .{ .name = "topSetRepetitions", .description = "Repetitions prescribed for the top set.", .fieldType = .integer, .required = true, .minimum = "1", .maximum = "65535" },
    .{ .name = "targetRpe", .description = "Exact target rating of perceived exertion.", .fieldType = .exactDecimal, .required = true, .minimum = "0", .maximum = "10", .exactDecimal = true, .unitDimension = "rpe" },
    .{ .name = "backoff.calculation", .description = "Reference used to calculate backoff load.", .fieldType = .enumeration, .required = true, .enumChoices = &backoff_choices },
    .{ .name = "backoff.percentage", .description = "Exact percentage used for backoff load.", .fieldType = .exactDecimal, .required = true, .minimum = "0", .maximum = "100", .exactDecimal = true, .unitDimension = "ratio" },
    .{ .name = "backoff.repetitions", .description = "Repetitions per backoff set.", .fieldType = .integer, .required = true, .minimum = "1", .maximum = "65535" },
    .{ .name = "backoff.setCount", .description = "Number of backoff sets.", .fieldType = .integer, .required = true, .minimum = "1", .maximum = "64" },
    .{ .name = "rounding.mode", .description = "Direction used to round prescribed loads.", .fieldType = .enumeration, .required = true, .enumChoices = &rounding_choices },
    .{ .name = "rounding.quantum", .description = "Exact available load increment.", .fieldType = .measurement, .required = true, .exactDecimal = true, .unitDimension = "mass" },
    .{ .name = "exertionPolicy.tolerance", .description = "Exact RPE tolerance before applying policy.", .fieldType = .exactDecimal, .required = true, .minimum = "0", .maximum = "10", .exactDecimal = true, .unitDimension = "rpe" },
    .{ .name = "exertionPolicy.onOvershoot", .description = "Action when observed exertion exceeds target.", .fieldType = .enumeration, .required = true, .enumChoices = &overshoot_choices },
    .{ .name = "exertionPolicy.onUndershoot", .description = "Action when observed exertion is below target.", .fieldType = .enumeration, .required = true, .enumChoices = &undershoot_choices },
    .{ .name = "exertionPolicy.estimateAdjustmentPercentage", .description = "Exact percentage used to adjust the estimate.", .fieldType = .exactDecimal, .required = true, .minimum = "0", .maximum = "100", .exactDecimal = true, .unitDimension = "ratio" },
    .{ .name = "estimationFormula", .description = "Formula used to estimate one-repetition maximum.", .fieldType = .enumeration, .required = true, .enumChoices = &formula_choices },
};

pub const descriptors = [_]MethodologyDescriptor{
    .{
        .id = double_progression.methodology_id,
        .displayName = "Double progression",
        .description = "Progress repetitions within a range, then advance load after the configured success criteria are met.",
        .methodologyVersion = "0.1.0",
        .configurationSchemaVersion = double_progression.config_version,
        .stateSchemaVersion = double_progression.state_schema_version,
        .supportedOperations = &all_operations,
        .fields = &double_progression_fields,
        .configurationSchemaRef = "schemas/methodologies/double-progression-config-v1.schema.json",
        .stateSchemaRef = "schemas/methodologies/double-progression-state-v1.schema.json",
    },
    .{
        .id = rpe_top_set_backoff.methodology_id,
        .displayName = "RPE top set and backoff",
        .description = "Prescribe an RPE-targeted top set and deterministic percentage-based backoff work.",
        .methodologyVersion = "0.1.0",
        .configurationSchemaVersion = rpe_top_set_backoff.config_version,
        .stateSchemaVersion = rpe_top_set_backoff.state_schema_version,
        .supportedOperations = &rpe_operations,
        .fields = &rpe_fields,
        .configurationSchemaRef = "schemas/methodologies/rpe-top-set-backoff-config-v1.schema.json",
        .stateSchemaRef = "schemas/methodologies/rpe-top-set-backoff-state-v1.schema.json",
    },
};

const program_operations = [_]Operation{ .recommend, .evaluate, .validateConfig, .validateState };
pub const program_strategy_descriptors = [_]ProgramStrategyDescriptor{.{
    .id = "caudex.fixed-session",
    .displayName = "Fixed session",
    .description = "Preserves an explicit ordered set of exercise slots and dispatches each slot to its assigned progression method.",
    .strategyVersion = "0.1.0",
    .configurationSchemaVersion = 1,
    .stateSchemaVersion = 1,
    .supportedOperations = &program_operations,
    .configurationSchemaRef = "schemas/program-strategies/fixed-session-config-v1.schema.json",
}};

const hypertrophy_goals = [_][]const u8{"hypertrophy"};

pub const program_preset_descriptors = [_]ProgramPresetDescriptor{
    .{
        .id = "caudex.asynchronous-upper-lower",
        .displayName = "Asynchronous upper/lower",
        .description = "Alternates upper- and lower-body sessions in a rolling rotation without assigning calendar weekdays.",
        .definitionVersion = "1.0.0",
        .scheduleKind = .rotation,
        .frequency = .{ .minimumSessionsPerWeek = 4, .maximumSessionsPerWeek = 4 },
        .goals = &hypertrophy_goals,
    },
    .{
        .id = "caudex.fixed-weekday-upper-lower",
        .displayName = "Fixed-weekday upper/lower",
        .description = "Provides four upper- and lower-body roles for hosts that assign them to fixed weekdays.",
        .definitionVersion = "1.0.0",
        .scheduleKind = .fixed_weekday,
        .frequency = .{ .minimumSessionsPerWeek = 4, .maximumSessionsPerWeek = 4 },
        .goals = &hypertrophy_goals,
    },
    .{
        .id = "caudex.ppl-rotation",
        .displayName = "Push/pull/legs rotation",
        .description = "Cycles push, pull, and legs roles continuously at a host-selected frequency.",
        .definitionVersion = "1.0.0",
        .scheduleKind = .rotation,
        .frequency = .{ .minimumSessionsPerWeek = 3, .maximumSessionsPerWeek = 6 },
        .goals = &hypertrophy_goals,
    },
    .{
        .id = "caudex.structured-hypertrophy-block",
        .displayName = "Structured hypertrophy block",
        .description = "A four-session hypertrophy block with explicit microcycle and session-role structure.",
        .definitionVersion = "1.0.0",
        .scheduleKind = .rotation,
        .frequency = .{ .minimumSessionsPerWeek = 4, .maximumSessionsPerWeek = 4 },
        .goals = &hypertrophy_goals,
    },
};

const policy = @import("progression/policy.zig");

fn choices(comptime T: type) []const []const u8 {
    const fields = @typeInfo(T).@"enum".fields;
    const Values = struct {
        const names = blk: {
            var result: [fields.len][]const u8 = undefined;
            for (fields, 0..) |field, i| result[i] = field.name;
            break :blk result;
        };
    };
    return &Values.names;
}

const progression_descriptors = descriptors ++ [_]MethodologyDescriptor{.{
    .id = policy.methodology_id,
    .displayName = "Exercise policy",
    .description = "Exercise-local targets, effort, load and duration within an assigned session lane.",
    .methodologyVersion = "0.1.0",
    .configurationSchemaVersion = policy.config_version,
    .stateSchemaVersion = policy.state_schema_version,
    .supportedOperations = &program_operations,
    .configurationSchemaRef = "schemas/methodologies/exercise-policy-config-v1.schema.json",
    .stateSchemaRef = "schemas/methodologies/exercise-policy-state-v1.schema.json",
    .fields = &.{
        .{ .name = "family", .description = "Rule for prescription and progression.", .fieldType = .enumeration, .required = true, .enumChoices = choices(policy.Family) },
        .{ .name = "mode", .description = "How resistance changes difficulty.", .fieldType = .enumeration, .required = false, .enumChoices = choices(policy.Mode) },
        .{ .name = "workingSets", .description = "Initial parent set count.", .fieldType = .integer, .required = false, .minimum = "1", .maximum = "32" },
        .{ .name = "setBudget", .description = "Temporary cap on working sets.", .fieldType = .integer, .required = false, .minimum = "1", .maximum = "32" },
        .{ .name = "target", .description = "Initial repetitions or seconds.", .fieldType = .integer, .required = false },
        .{ .name = "maximum", .description = "Upper progression target.", .fieldType = .integer, .required = false },
        .{ .name = "initialLoad", .description = "Starting resistance or assistance.", .fieldType = .measurement, .required = false, .exactDecimal = true, .unitDimension = "mass" },
        .{ .name = "referenceLoad", .description = "Percentage or AMRAP reference.", .fieldType = .measurement, .required = false, .exactDecimal = true, .unitDimension = "mass" },
        .{ .name = "loadIncrement", .description = "Rounding quantum and load step.", .fieldType = .measurement, .required = false, .exactDecimal = true, .unitDimension = "mass" },
        .{ .name = "loadPercentage", .description = "Percent of reference load.", .fieldType = .integer, .required = false },
        .{ .name = "backoffPercentage", .description = "Percent of top load.", .fieldType = .integer, .required = false },
        .{ .name = "targetRir", .description = "Target repetitions in reserve.", .fieldType = .integer, .required = false },
        .{ .name = "targetRpeWhole", .description = "Target perceived exertion.", .fieldType = .integer, .required = false },
        .{ .name = "technique", .description = "Optional segments of the last parent set.", .fieldType = .object, .required = false },
    },
}};

const builtin_ranker = @import("planning/problem.zig").builtin_ranker;
const ranking_policies = [_]canonical.SessionRankingPolicy{.{
    .id = builtin_ranker.id.bytes,
    .version = builtin_ranker.version,
    .config = builtin_ranker.config,
}};

pub fn registry() RegistryDescriptor {
    return .{
        .methodologies = &descriptors,
        .progressionMethods = &progression_descriptors,
        .programStrategies = &program_strategy_descriptors,
        .rankingPolicies = &ranking_policies,
        .programPresets = &program_preset_descriptors,
        .supportedOperations = &canonical_operations,
    };
}

pub fn find(id: []const u8) ?*const MethodologyDescriptor {
    for (&progression_descriptors) |*descriptor| {
        if (std.mem.eql(u8, descriptor.id, id)) return descriptor;
    }
    return null;
}

pub fn findProgramPreset(id: []const u8) ?*const ProgramPresetDescriptor {
    for (&program_preset_descriptors) |*descriptor| {
        if (std.mem.eql(u8, descriptor.id, id)) return descriptor;
    }
    return null;
}

pub const Config = union(enum) {
    policy: policy.Config,
    doubleProgression: double_progression.Config,
    rpeTopSetBackoff: rpe_top_set_backoff.Config,
};

pub const State = union(enum) {
    policy: struct { config: policy.Config, state: policy.State },
    doubleProgression: struct { config: double_progression.Config, state: double_progression.State },
    rpeTopSetBackoff: struct { config: rpe_top_set_backoff.Config, state: rpe_top_set_backoff.State },
};

pub fn validateConfig(value: Config, issue_storage: []canonical.ValidationIssue) diagnostics.IssueWriter.AppendError![]const canonical.ValidationIssue {
    var issues: diagnostics.IssueWriter = .init(issue_storage);
    switch (value) {
        .policy => |config| policy.validateConfig(config) catch try issues.append(.{
            .code = "progression.policy.invalid_config",
            .path = "/config",
            .message = "Invalid exercise policy configuration or load reference.",
            .severity = .@"error",
        }),
        .doubleProgression => |config| try double_progression.validateConfig(config, &issues),
        .rpeTopSetBackoff => |config| try rpe_top_set_backoff.validateConfig(config, &issues),
    }
    return issues.items();
}

pub fn validateState(value: State, issue_storage: []canonical.ValidationIssue) diagnostics.IssueWriter.AppendError![]const canonical.ValidationIssue {
    var issues: diagnostics.IssueWriter = .init(issue_storage);
    switch (value) {
        .policy => |input| policy.validateState(input.config, input.state) catch try issues.append(.{
            .code = "progression.policy.invalid_state",
            .path = "/state",
            .message = "State is incompatible with this exercise policy.",
            .severity = .@"error",
        }),
        .doubleProgression => |input| try double_progression.validateState(input.config, input.state, &issues),
        .rpeTopSetBackoff => |input| try rpe_top_set_backoff.validateState(input.config, input.state, &issues),
    }
    return issues.items();
}

test "descriptors and typed validation share methodology sources" {
    try std.testing.expectEqual(@as(usize, 2), registry().methodologies.len);
    try std.testing.expectEqual(3, registry().progressionMethods.len);
    try std.testing.expectEqual(@typeInfo(policy.Family).@"enum".fields.len, find(policy.methodology_id).?.fields[0].enumChoices.len);
    const descriptor = find(double_progression.methodology_id) orelse return error.TestExpectedNonNull;
    try std.testing.expectEqual(double_progression.config_version, descriptor.configurationSchemaVersion);
    try std.testing.expect(descriptor.fields.len >= 10);
    try std.testing.expect(find("missing") == null);
}

test "program preset discovery exposes stable schedule and frequency metadata" {
    try std.testing.expectEqual(@as(usize, 4), registry().programPresets.len);
    const asynchronous = findProgramPreset("caudex.asynchronous-upper-lower") orelse return error.TestExpectedNonNull;
    try std.testing.expectEqual(ProgramPresetScheduleKind.rotation, asynchronous.scheduleKind);
    try std.testing.expectEqual(@as(u8, 4), asynchronous.frequency.minimumSessionsPerWeek);
    const fixed = findProgramPreset("caudex.fixed-weekday-upper-lower") orelse return error.TestExpectedNonNull;
    try std.testing.expectEqual(ProgramPresetScheduleKind.fixed_weekday, fixed.scheduleKind);
    const ppl = findProgramPreset("caudex.ppl-rotation") orelse return error.TestExpectedNonNull;
    try std.testing.expectEqual(@as(u8, 3), ppl.frequency.minimumSessionsPerWeek);
    try std.testing.expectEqual(@as(u8, 6), ppl.frequency.maximumSessionsPerWeek);
    try std.testing.expectEqualStrings("hypertrophy", ppl.goals[0]);
    try std.testing.expect(findProgramPreset("missing") == null);
}
