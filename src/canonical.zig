const std = @import("std");

pub const Measurement = struct {
    amount: []const u8,
    unit: []const u8,
};

pub const Metric = struct {
    code: []const u8,
    value: Measurement,
};

pub const MuscleRole = enum {
    primary,
    secondary,
    stabilizer,
    custom,
};

pub const MuscleContribution = struct {
    muscleId: []const u8,
    role: MuscleRole,
    weight: ?[]const u8 = null,
};

pub const KnowledgeAuthority = enum {
    source_provided,
    caudex_curated,
    mechanically_derived,
    host_provided,
    unknown,
};

pub const KnowledgeEvidence = struct {
    authority: KnowledgeAuthority,
    sourceId: ?[]const u8 = null,
    version: ?[]const u8 = null,
    confidence: enum { low, moderate, high, unknown } = .unknown,
};

pub const EquipmentRequirement = struct {
    equipmentId: []const u8,
    equipmentFamilyId: ?[]const u8 = null,
    requirement: enum { required, optional, one_of } = .required,
    role: enum { load_bearing, support, setup, other } = .other,
    alternativeGroup: ?[]const u8 = null,
};

pub const TrackingDimension = struct {
    metricCode: []const u8,
    requirement: enum { required, optional } = .required,
    scope: enum { total, per_side, per_hand, left_right_independent } = .total,
};

pub const ProgressionCapabilities = struct {
    externalLoad: ?bool = null,
    repetitions: ?bool = null,
    percentageOneRepMax: ?bool = null,
    effortTarget: ?bool = null,
    amrap: ?bool = null,
    failureTraining: ?bool = null,
    duration: ?bool = null,
    distance: ?bool = null,
    assistanceReduction: ?bool = null,
};

pub const ExerciseRelationships = struct {
    variantOf: ?[]const u8 = null,
    variantIds: []const []const u8 = &.{},
    substituteIds: []const []const u8 = &.{},
    similarExerciseIds: []const []const u8 = &.{},
    sharedProgressionStateIds: []const []const u8 = &.{},
};

/// The compact, replayable projection of programming-relevant exercise facts.
/// Catalog-only content such as instructions and media deliberately stays out.
pub const ExerciseKnowledge = struct {
    schemaVersion: u32 = 1,
    familyId: ?[]const u8 = null,
    variantDimensions: []const struct {
        dimension: []const u8,
        value: []const u8,
    } = &.{},
    movementPatterns: []const []const u8 = &.{},
    structuralType: ?enum { compound, isolation, isometric, locomotor, conditioning, mobility, other } = null,
    laterality: ?enum { bilateral, unilateral, alternating, independent_bilateral, not_applicable, unknown } = null,
    repetitionSemantics: ?enum { total, per_side, alternating_total, left_right_independent, not_applicable, unknown } = null,
    equipmentRequirements: []const EquipmentRequirement = &.{},
    /// Alternatives of complete setups. Each inner set is conjunctive.
    equipmentConfigurations: []const []const []const u8 = &.{},
    /// Descriptive classifications only. Tracking and progression remain explicit.
    modalities: []const []const u8 = &.{},

    trackingDimensions: []const TrackingDimension = &.{},
    loadingMode: ?enum { external_load, bodyweight, bodyweight_plus_load, assisted_bodyweight, repetitions_only, duration, distance, load_duration, distance_duration, machine_load, other } = null,
    progressionCapabilities: ?ProgressionCapabilities = null,
    restrictionTags: []const []const u8 = &.{},
    relationships: ExerciseRelationships = .{},
    skillLevel: ?enum { beginner_friendly, intermediate, advanced_technical, highly_technical, unknown } = null,
    stabilityDemand: ?enum { externally_stabilized, supported, free, highly_unstable, unknown } = null,
    setupBurden: ?enum { trivial, low, moderate, high, unknown } = null,
    fatigue: ?struct {
        localMuscular: ?enum { low, moderate, high, unknown } = null,
        axial: ?enum { low, moderate, high, unknown } = null,
        systemic: ?enum { low, moderate, high, unknown } = null,
        grip: ?enum { low, moderate, high, unknown } = null,
        cardiorespiratory: ?enum { low, moderate, high, unknown } = null,
        technical: ?enum { low, moderate, high, unknown } = null,
    } = null,
    evidence: []const KnowledgeEvidence = &.{},

    // Keep existing encoded snapshots and program fingerprints byte-stable.
    pub fn jsonStringify(self: ExerciseKnowledge, writer: *std.json.Stringify) !void {
        try writer.beginObject();
        inline for (std.meta.fields(ExerciseKnowledge)) |field| {
            const value = @field(self, field.name);
            const extension = comptime std.mem.eql(u8, field.name, "equipmentConfigurations") or
                std.mem.eql(u8, field.name, "modalities");
            const omit = if (extension) value.len == 0 else @typeInfo(field.type) == .optional and !writer.options.emit_null_optional_fields and value == null;
            if (!omit) {
                try writer.objectField(field.name);
                try writer.write(value);
            }
        }
        try writer.endObject();
    }
};

pub const Exercise = struct {
    id: []const u8,
    name: ?[]const u8 = null,
    equipmentIds: []const []const u8 = &.{},
    movementTags: []const []const u8 = &.{},
    muscleContributions: []const MuscleContribution = &.{},
    unilateral: ?bool = null,
    aliases: []const []const u8 = &.{},
    attributes: ?std.json.Value = null,
    /// Authoritative when present. Legacy fields remain a compatibility
    /// projection and are consulted only for concepts absent from knowledge.
    knowledge: ?ExerciseKnowledge = null,
};

/// Role-driven exercise selection request.  These wire types intentionally
/// mirror the deterministic selector while keeping the public JSON boundary
/// independent of implementation pointers and IDs.
pub const ExerciseSelectionRole = struct {
    targetMuscles: []const []const u8 = &.{},
    movementPatterns: []const []const u8 = &.{},
    exerciseFamilies: []const []const u8 = &.{},
    fixedExerciseId: ?[]const u8 = null,
    progressionRequirement: ?enum { externally_loadable_repetitions, repetitions, duration, distance } = null,
    requiredLaterality: ?bool = null,
    requiredStructuralType: ?enum { compound, isolation, isometric, locomotor, conditioning, mobility, other } = null,
};

pub const ExerciseSelectionPolicy = struct {
    preferredExercises: []const []const u8 = &.{},
    dislikedExercises: []const []const u8 = &.{},
    excludedExercises: []const []const u8 = &.{},
    continuity: enum { dynamic, sticky, fixed, novelty_biased } = .dynamic,
    preferredFamilyIds: []const []const u8 = &.{},
    dislikePenalty: i32 = 12,
    preferenceBonus: i32 = 24,
    continuityBonus: i32 = 20,
    noveltyBonus: i32 = 8,
    overlapPenalty: i32 = 18,
};

pub const ExerciseSelectionContext = struct {
    preferenceReview: ?@import("programs/preferences.zig").Ranking = null,
    availableEquipmentIds: ?[]const []const u8 = null,
    excludedRestrictionIds: []const []const u8 = &.{},
    excludedExerciseIds: []const []const u8 = &.{},
    recentExerciseIds: []const []const u8 = &.{},
    alreadySelectedExerciseIds: []const []const u8 = &.{},
    alreadySelectedFamilyIds: []const []const u8 = &.{},
    policy: ExerciseSelectionPolicy = .{},
};

pub const ExerciseSelectionRequest = struct {
    schemaVersion: u32 = 1,
    role: ExerciseSelectionRole,
    catalog: []const Exercise,
    context: ExerciseSelectionContext = .{},
    alternativeLimit: u16 = 8,
    rejectionLimit: u16 = 32,
};

pub const ExerciseSubstitutionRequest = struct {
    schemaVersion: u32 = 1,
    exerciseId: []const u8,
    role: ExerciseSelectionRole = .{},
    catalog: []const Exercise,
    context: ExerciseSelectionContext = .{},
    alternativeLimit: u16 = 8,
    rejectionLimit: u16 = 32,
};

pub const ExerciseSelectionScore = struct {
    targetMatch: i32 = 0,
    movementMatch: i32 = 0,
    familyMatch: i32 = 0,
    preference: i32 = 0,
    continuity: i32 = 0,
    novelty: i32 = 0,
    overlap: i32 = 0,
    equipmentConvenience: i32 = 0,
    substitutionSimilarity: i32 = 0,
    total: i64 = 0,
};

pub const ExerciseSelectionCandidate = struct {
    exerciseId: []const u8,
    name: ?[]const u8 = null,
    score: ExerciseSelectionScore,
    reasons: []const enum { target_match, movement_match, family_match, preference, dislike, continuity, novelty, overlap, equipment_convenience, substitution_similarity } = &.{},
};

pub const ExerciseSelectionRejected = struct {
    exerciseId: []const u8,
    reason: enum { excluded, fixed_conflict, equipment_unavailable, restriction, progression_incompatible, movement_missing, muscle_missing, family_missing, laterality_mismatch, structural_type_mismatch },
};

pub const ExerciseSelectionResult = struct {
    schemaVersion: u32 = 1,
    selected: ?ExerciseSelectionCandidate = null,
    alternatives: []const ExerciseSelectionCandidate = &.{},
    rejected: []const ExerciseSelectionRejected = &.{},
    unsatisfiable: bool,
    conflict: ?enum { fixed_exercise_missing, source_exercise_missing } = null,
    progressionStateTransfer: enum { not_applicable, independent } = .not_applicable,
};

pub const Goal = struct {
    /// Built-in IDs include hypertrophy, strength, general-fitness,
    /// muscular-endurance, powerlifting-practice, limited-equipment, and
    /// maintenance. Namespaced host strategy IDs are also valid.
    id: []const u8,
    weight: ?u16 = null,
};

pub const GoalSources = struct {
    primary: ResolvedSource = .engine_default,
    secondary: ResolvedSource = .engine_default,
    bodyCompositionObjective: ResolvedSource = .engine_default,
    equipmentMode: ResolvedSource = .engine_default,
    targetMinutes: ResolvedSource = .engine_default,
    requirements: []const ResolvedSource = &.{},
};

pub const EquipmentMode = enum { unrestricted, bodyweight_only, limited_equipment };
pub const GoalRequirementKind = enum { priority, maintenance, practice };
pub const GoalRequirement = struct {
    slotId: []const u8,
    kind: GoalRequirementKind,
    minimumSets: u16 = 1,
    maximumSets: ?u16 = null,
    exerciseId: ?[]const u8 = null,
    weight: u16 = 1,
};

pub const GoalSet = struct {
    equipmentMode: ?EquipmentMode = null,
    targetMinutes: ?u16 = null,
    requirements: ?[]const GoalRequirement = null,
    primary: ?Goal = null,
    secondary: []const Goal = &.{},
    bodyCompositionObjective: ?[]const u8 = null,
};

pub const Experience = struct {
    resistanceTraining: ?enum { novice, intermediate, advanced } = null,
    consistentMonths: ?u16 = null,
    technicalLiftFamiliarity: ?enum { unfamiliar, learning, familiar, proficient } = null,
    exercises: []const struct {
        exerciseId: []const u8,
        familiarity: enum { unfamiliar, learning, familiar, proficient },
    } = &.{},
};

pub const SchedulePreference = struct {
    preferredSessionsPerWeek: ?u8 = null,
    minimumSessionsPerWeek: ?u8 = null,
    maximumSessionsPerWeek: ?u8 = null,
    preferredDays: []const enum { monday, tuesday, wednesday, thursday, friday, saturday, sunday } = &.{},
    cadence: enum { unspecified, fixed_weekdays, rolling } = .unspecified,
    preferRestBetweenSessions: ?bool = null,
};

pub const DurationPreference = struct {
    preferredMinutes: ?u16 = null,
    acceptableMinimumMinutes: ?u16 = null,
    acceptableMaximumMinutes: ?u16 = null,
    hardMaximumMinutes: ?u16 = null,
};

pub const UnitPreferences = struct {
    load: ?enum { kilograms, pounds } = null,
    bodyweight: ?enum { kilograms, pounds } = null,
    distance: ?enum { meters, kilometers, feet, miles } = null,
};

pub const Preference = struct {
    targetKind: enum { exercise, exercise_family, movement_pattern, equipment_category },
    targetId: []const u8,
    level: enum { preferred, deprioritized, excluded, required },
};

pub const MusclePriority = struct {
    muscleId: []const u8,
    priority: enum { emphasize, balanced, maintain, deprioritize },
    weight: ?u16 = null,
};

pub const Restriction = struct {
    id: []const u8,
    targetKind: enum { exercise, exercise_family, movement_pattern, restriction_tag, equipment },
    targetId: []const u8,
};

pub const EquipmentItem = struct {
    equipmentId: []const u8,
    minimumLoadIncrement: ?Measurement = null,
};

pub const TrainingLocation = struct {
    id: []const u8,
    name: ?[]const u8 = null,
    equipment: []const EquipmentItem = &.{},
    metadata: ?std.json.Value = null,
};

pub const CapabilityObservation = struct {
    id: []const u8,
    kind: enum { recent_performance, estimated_one_rep_max, assistance_capacity, exercise_familiarity, benchmark, custom },
    exerciseId: ?[]const u8 = null,
    value: ?Measurement = null,
    observedAt: []const u8,
    provenance: enum { athlete_reported, host_observed, device_supplied, imported, unknown } = .unknown,
    customKindId: ?[]const u8 = null,
};

/// Explicit persistent training intent. It is neither an account nor derived
/// athlete state, and it never owns progression-method state.
pub const AthleteProfile = struct {
    schemaVersion: u32 = 1,
    id: []const u8,
    revision: u64 = 0,
    displayName: ?[]const u8 = null,
    goals: GoalSet = .{},
    experience: Experience = .{},
    schedule: SchedulePreference = .{},
    duration: DurationPreference = .{},
    units: UnitPreferences = .{},
    exercisePreferences: []const Preference = &.{},
    musclePriorities: []const MusclePriority = &.{},
    restrictions: []const Restriction = &.{},
    locations: []const TrainingLocation = &.{},
    capabilityObservations: []const CapabilityObservation = &.{},
    metadata: ?std.json.Value = null,
};

pub const SetStatus = enum {
    completed,
    partial,
    skipped,
    failed,
};

pub const CompletedSet = struct {
    id: ?[]const u8 = null,
    kind: []const u8,
    actualMetrics: []const Metric,
    targetMetrics: []const Metric = &.{},
    completedAt: ?[]const u8 = null,
    status: SetStatus,
};

pub const CompletedExercise = struct {
    exerciseId: []const u8,
    sets: []const CompletedSet,
    tags: []const []const u8 = &.{},
    notes: ?[]const u8 = null,
};

pub const CompletedWorkout = struct {
    id: []const u8,
    startedAt: []const u8,
    completedAt: []const u8,
    exercises: []const CompletedExercise,
};

pub const TemplateSet = struct {
    kind: ?[]const u8 = null,
    targetMetrics: []const Metric = &.{},
};

pub const TemplateExercise = struct {
    exerciseId: []const u8,
    sets: []const TemplateSet = &.{},
    notes: ?[]const u8 = null,
    tags: []const []const u8 = &.{},
};

pub const WorkoutTemplate = struct {
    schemaVersion: u32,
    id: []const u8,
    displayName: []const u8,
    description: ?[]const u8 = null,
    exercises: []const TemplateExercise,
    notes: ?[]const u8 = null,
    tags: []const []const u8 = &.{},
    revision: u64,
};

pub const HistorySnapshot = struct {
    workouts: []const CompletedWorkout = &.{},
    summaries: ?std.json.Value = null,
};

pub const ReadinessObservation = struct {
    id: []const u8,
    dimension: enum { overall, fatigue, sleep_quality, pain, soreness },
    subjectId: ?[]const u8 = null,
    value: u8,
    scaleMaximum: u8,
    observedAt: []const u8,
    provenance: enum { athlete_reported, host_observed, device_supplied, imported, unknown } = .athlete_reported,
};

pub const EquipmentDelta = struct {
    override: ?[]const []const u8 = null,
    additions: []const []const u8 = &.{},
    removals: []const []const u8 = &.{},
};

/// Facts and constraints scoped only to the recommendation being made.
pub const TrainingContext = struct {
    locationId: ?[]const u8 = null,
    equipment: EquipmentDelta = .{},
    availableMinutes: ?u32 = null,
    hardMaximumMinutes: ?u32 = null,
    goals: GoalSet = .{},
    preferences: []const Preference = &.{},
    restrictions: []const Restriction = &.{},
    minExercises: ?u16 = null,
    maxExercises: ?u16 = null,
    maxSets: ?u16 = null,
    excludedExerciseIds: []const []const u8 = &.{},
    requiredExerciseIds: []const []const u8 = &.{},
    readiness: []const ReadinessObservation = &.{},
};

pub const ContextLayer = struct {
    locationId: ?[]const u8 = null,
    equipment: EquipmentDelta = .{},
    availableMinutes: ?u16 = null,
    hardMaximumMinutes: ?u16 = null,
    goals: GoalSet = .{},
    preferences: []const Preference = &.{},
    restrictions: []const Restriction = &.{},
    excludedExerciseIds: []const []const u8 = &.{},
    requiredExerciseIds: []const []const u8 = &.{},
    clearReadiness: bool = false,
    readiness: []const ReadinessObservation = &.{},
};

pub const ContextResolutionRequest = struct {
    schemaVersion: u32,
    profile: AthleteProfile,
    program: ProgramTrainingContext = .{},
    session: ContextLayer = .{},
    request: ContextLayer = .{},
};

pub const ContextResolutionResult = struct {
    schemaVersion: u32 = 1,
    resolved: ?ResolvedTrainingContext = null,
    issues: []const struct { code: []const u8, path: []const u8, message: []const u8, exerciseId: ?[]const u8 = null },
};

pub const ProgramTrainingContext = struct {
    goals: GoalSet = .{},
    exercisePreferences: []const Preference = &.{},
    musclePriorities: []const MusclePriority = &.{},
    restrictions: []const Restriction = &.{},
    requiredExerciseIds: []const []const u8 = &.{},
    excludedExerciseIds: []const []const u8 = &.{},
};

pub const MethodologyRef = struct {
    id: []const u8,
    versionRequirement: ?[]const u8 = null,
    configVersion: u32,
    config: std.json.Value,
};

pub const MethodologyState = struct {
    schemaVersion: u32,
    data: std.json.Value,
};

/// A program strategy owns session-level intent and composition. Methodology
/// references nested beneath exercise slots remain exercise progression
/// implementations; this additive model leaves the v0.1 single-methodology
/// request unchanged.
pub const ProgramStrategyRef = struct {
    id: []const u8,
    versionRequirement: ?[]const u8 = null,
    configVersion: u32,
    config: std.json.Value,
};

pub const ProgramState = struct {
    schemaVersion: u32,
    data: std.json.Value,
};

pub const ProgressionAssignment = struct {
    stateId: []const u8,
    methodology: MethodologyRef,
    state: ?MethodologyState = null,
};

pub const ProgramExerciseSlot = struct {
    slotId: []const u8,
    exerciseId: []const u8,
    progression: ProgressionAssignment,
};

pub const ProgramPlan = struct {
    strategy: ProgramStrategyRef,
    state: ?ProgramState = null,
    exercises: []const ProgramExerciseSlot,
    trainingContext: ProgramTrainingContext = .{},
};

/// Identifies how a serialized program definition entered the host's catalog.
/// The definition remains fully embedded regardless of provenance so custom
/// definitions and discontinued built-in presets remain replayable.
pub const ProgramDefinitionSource = struct {
    kind: enum { built_in_preset, host_custom, imported },
    id: ?[]const u8 = null,
    version: ?[]const u8 = null,
};

pub const ProgramWeekday = enum { monday, tuesday, wednesday, thursday, friday, saturday, sunday };

pub const ProgramFrequencyTarget = struct {
    sessions: u8,
    days: u16,
};

pub const ProgramWeekdayScheduleEntry = struct {
    weekday: ProgramWeekday,
    roleId: []const u8,
};

pub const ProgramDatedScheduleEntry = struct {
    localDate: []const u8,
    roleId: []const u8,
};

pub const ProgramSchedule = union(enum) {
    rotation: struct {
        roleIds: []const []const u8,
        frequency: ?ProgramFrequencyTarget = null,
    },
    fixedWeekdays: struct { entries: []const ProgramWeekdayScheduleEntry },
    frequencyTargeted: struct {
        roleIds: []const []const u8,
        target: ProgramFrequencyTarget,
    },
    explicitDates: struct { entries: []const ProgramDatedScheduleEntry },
    hybrid: struct {
        roleIds: []const []const u8,
        target: ProgramFrequencyTarget,
        preferredWeekdays: []const ProgramWeekday = &.{},
    },
};

pub const ProgramItemOrdering = struct {
    priorityTier: u8 = 0,
    beforeItemIds: []const []const u8 = &.{},
    afterItemIds: []const []const u8 = &.{},
};

pub const ProgramSlotRequirements = struct {
    targetMuscleIds: []const []const u8 = &.{},
    movementPatternIds: []const []const u8 = &.{},
    exerciseFamilyIds: []const []const u8 = &.{},
    requiredExerciseIds: []const []const u8 = &.{},
    excludedExerciseIds: []const []const u8 = &.{},
    requiredEquipmentIds: []const []const u8 = &.{},
    progressionRequirement: ?enum { externally_loadable_repetitions, repetitions, duration, distance } = null,
};

pub const ProgramExercisePool = struct {
    exerciseIds: []const []const u8 = &.{},
    exerciseFamilyIds: []const []const u8 = &.{},
};

pub const ProgramPolicy = struct {
    stateId: ?[]const u8 = null,
    config: @import("progression/policy.zig").Config,
};
pub const ProgramNamedPool = struct {
    id: []const u8,
    exerciseIds: []const []const u8,
};
pub const ProgramDeload = struct {
    microcycle: u32,
    setCeiling: u8 = 1,
    targetRir: ?u8 = null,
};
pub const ProgramMuscleTarget = struct {
    muscleId: []const u8,
    minimumSets: u16 = 0,
    preferredSets: u16,
    maximumSets: ?u16 = null,
    desiredExposures: u16 = 1,
};
pub const ProgramAuthoring = struct {
    catalogId: []const u8,
    catalogVersion: u32,
    policyVersion: u32 = 1,
    defaultPolicy: ?ProgramPolicy = null,
    pools: []const ProgramNamedPool = &.{},
    goals: GoalSet = .{},
    muscleTargets: []const ProgramMuscleTarget = &.{},
};

pub const ProgramSessionItem = union(enum) {
    fixed: struct {
        id: []const u8,
        exerciseId: []const u8,
        anchor: enum { none, preferred, required, block } = .none,
        optional: ?bool = null,
        policy: ?ProgramPolicy = null,
        progression: ?ProgressionAssignment = null,
        ordering: ProgramItemOrdering = .{},
    },
    dynamic: struct {
        id: []const u8,
        requirements: ProgramSlotRequirements = .{},
        poolId: ?[]const u8 = null,
        pool: ProgramExercisePool = .{},
        optional: ?bool = null,
        policy: ?ProgramPolicy = null,
        progression: ?ProgressionAssignment = null,
        ordering: ProgramItemOrdering = .{},
    },
};

pub const ProgramAdaptiveBudget = struct {
    slotId: []const u8,
    muscleId: []const u8,
    minimumSets: u8,
    maximumSets: u8,
    minutesPerSet: u16,
};

pub const ProgramSessionRoleDefinition = struct {
    adaptiveBudget: ?ProgramAdaptiveBudget = null,
    id: []const u8,
    displayName: ?[]const u8 = null,
    description: ?[]const u8 = null,
    items: []const ProgramSessionItem,
    defaultPolicy: ?ProgramPolicy = null,
    defaultProgression: ?ProgressionAssignment = null,
    musclePriorities: []const MusclePriority = &.{},
    expectedDurationMinutes: ?u16 = null,
    trainingContext: ProgramTrainingContext = .{},
    configuration: ?std.json.Value = null,
};

pub const ProgramBlockDefinition = struct {
    id: []const u8,
    displayName: ?[]const u8 = null,
    description: ?[]const u8 = null,
    microcycleCount: u32,
    deload: ?ProgramDeload = null,
    phase: enum { base, accumulation, intensification, realization, deload, custom } = .base,
    phaseSemantic: ?[]const u8 = null,
    schedule: ProgramSchedule,
    sessionRoles: []const ProgramSessionRoleDefinition,
    musclePriorities: []const MusclePriority = &.{},
    defaultPolicy: ?ProgramPolicy = null,
    defaultProgression: ?ProgressionAssignment = null,
    nextBlockId: ?[]const u8 = null,
    configuration: ?std.json.Value = null,
};

/// Immutable, serializable program structure. Runtime state is held by a
/// ProgramInstanceDocument and ProgramPlanningState instead of this value.
pub const ProgramDefinitionDocument = struct {
    schemaVersion: u32 = 1,
    id: []const u8,
    version: []const u8,
    displayName: []const u8,
    description: ?[]const u8 = null,
    strategy: ProgramStrategyRef,
    configurationFingerprint: []const u8,
    source: ?ProgramDefinitionSource = null,
    blocks: []const ProgramBlockDefinition,
    authoring: ?ProgramAuthoring = null,
};

/// Pins an instance, state, occurrence, or intent to exact definition bytes.
pub const ProgramDefinitionReference = struct {
    id: []const u8,
    version: []const u8,
    configurationFingerprint: []const u8,
};

pub const ProgramInstanceLifecycle = enum {
    planned,
    active,
    paused,
    completed,
    abandoned,
};

/// Athlete-specific activation of an immutable program definition.
pub const ProgramInstanceDocument = struct {
    schemaVersion: u32 = 1,
    id: []const u8,
    athleteId: []const u8,
    definition: ProgramDefinitionReference,
    startedOn: ?[]const u8 = null,
    lifecycle: ProgramInstanceLifecycle,
    configuration: std.json.Value,
};

/// Explicit host-persisted cursor used to derive the next session intent.
pub const ProgramPlanningState = struct {
    schemaVersion: u32 = 1,
    instanceId: []const u8,
    definition: ProgramDefinitionReference,
    revision: u64,
    blockIndex: u32,
    microcycleIndex: u32,
    sessionCursor: u32,
    completedOccurrenceCount: u64,
    completed: bool = false,
    strategyState: ?ProgramState = null,
};

pub const ProgramOccurrenceStatus = enum {
    upcoming,
    due,
    overdue,
    completed,
    skipped,
    partial,
    abandoned,
};

/// Immutable ledger record for one planned session occurrence and the state
/// revision transition it consumed.
pub const ProgramOccurrenceRecord = struct {
    schemaVersion: u32 = 1,
    instanceId: []const u8,
    definition: ProgramDefinitionReference,
    blockId: []const u8,
    roleId: []const u8,
    occurrenceId: []const u8,
    status: ProgramOccurrenceStatus,
    beforeRevision: u64,
    afterRevision: u64,
};

/// Complete serializable input for instantiating the next planned workout.
pub const PlannedSessionIntentDocument = struct {
    schemaVersion: u32 = 1,
    instanceId: []const u8,
    definition: ProgramDefinitionReference,
    blockId: []const u8,
    roleId: []const u8,
    occurrenceId: []const u8,
    scheduledDate: ?[]const u8 = null,
    scheduleStatus: ProgramOccurrenceStatus = .upcoming,
    planningStateRevision: u64,
    program: ProgramPlan,
};

/// Pure validation operation over an immutable program-definition snapshot.
pub const ProgramDefinitionValidationRequest = struct {
    schemaVersion: u32 = 1,
    definition: ProgramDefinitionDocument,
};

pub const ProgramDefinitionValidationResult = struct {
    normalizedDefinition: ?ProgramDefinitionDocument = null,
    schemaVersion: u32 = 1,
    valid: bool,
    issues: []const ValidationIssue,
};

/// Host-supplied identities used to instantiate a definition. No identity,
/// date, or configuration value is generated by the engine.
pub const ProgramInstantiationRequest = struct {
    schemaVersion: u32 = 1,
    definition: ProgramDefinitionDocument,
    instanceId: []const u8,
    athleteId: []const u8,
    startedOn: ?[]const u8 = null,
    lifecycle: ProgramInstanceLifecycle = .planned,
    configuration: std.json.Value,
    strategyState: ?ProgramState = null,
};

pub const ProgramInstantiationResult = struct {
    schemaVersion: u32 = 1,
    instance: ProgramInstanceDocument,
    state: ProgramPlanningState,
};

/// Local calendar interpretation supplied explicitly by the host. The core
/// never reads a clock or infers a time zone.
pub const ProgramLocalDate = struct {
    isoDate: []const u8,
    weekday: ProgramWeekday,
};

pub const ProgramSnapshotRequest = struct {
    schemaVersion: u32 = 1,
    definition: ProgramDefinitionDocument,
    instance: ProgramInstanceDocument,
    state: ProgramPlanningState,
};

pub const ProgramSnapshotResult = struct {
    schemaVersion: u32 = 1,
    valid: bool,
};

pub const ProgramAcceptanceRequest = struct {
    schemaVersion: u32 = 1,
    advancement: ProgramAdvancementRequest,
    proposal: ProgramStateProposalDocument,
};

pub const ProgramResolutionRequest = struct {
    schemaVersion: u32 = 1,
    definition: ProgramDefinitionDocument,
    instance: ProgramInstanceDocument,
    state: ProgramPlanningState,
    localDate: ?ProgramLocalDate = null,
    catalog: []const Exercise = &.{},
};

pub const ProgramAdvancementStatus = enum { completed, skipped };

pub const ProgramAdvancementRequest = struct {
    schemaVersion: u32 = 1,
    definition: ProgramDefinitionDocument,
    instance: ProgramInstanceDocument,
    state: ProgramPlanningState,
    intent: PlannedSessionIntentDocument,
    status: ProgramAdvancementStatus,
    nextStrategyState: ?ProgramState = null,
};

/// A successor state is only a proposal. The expected revision allows a host
/// to perform its own optimistic acceptance check before persistence.
pub const ProgramStateProposalDocument = struct {
    schemaVersion: u32 = 1,
    instanceId: []const u8,
    definition: ProgramDefinitionReference,
    expectedRevision: u64,
    nextState: ProgramPlanningState,
    occurrence: ProgramOccurrenceRecord,
};

pub const ProgramRecommendationRequest = struct {
    schemaVersion: u32,
    asOf: []const u8,
    program: ProgramPlan,
    catalog: []const Exercise,
    athleteProfile: ?AthleteProfile = null,
    history: HistorySnapshot = .{},
    trainingContext: TrainingContext = .{},
};

/// Explicit, replayable input to the bounded whole-session planner.  This is
/// intentionally a data-only boundary; hosts may construct it from a
/// resolved program occurrence without exposing planner implementation types.
pub const CompositionSlot = struct {
    id: []const u8,
    presence: enum { required, optional } = .required,
    selection: union(enum) {
        fixed: struct { exerciseId: []const u8 },
        dynamic: struct {
            exerciseIds: []const []const u8 = &.{},
            familyIds: []const []const u8 = &.{},
            muscleIds: []const []const u8 = &.{},
            movementPatternIds: []const []const u8 = &.{},
            equipmentIds: []const []const u8 = &.{},
            excludedExerciseIds: []const []const u8 = &.{},
        },
    },
    progression: ProgressionAssignment,
    priorityTier: u8 = 0,
    beforeSlotIds: []const []const u8 = &.{},
    afterSlotIds: []const []const u8 = &.{},
};

pub const CompositionIntent = struct {
    definitionId: []const u8,
    definitionVersion: u32,
    definitionFingerprint: []const u8,
    instanceId: []const u8,
    occurrenceId: []const u8,
    blockId: []const u8,
    roleId: []const u8,
    planningStateRevision: u64,
    strategy: enum { fixed, adaptive_hypertrophy } = .fixed,
    slots: []const CompositionSlot,
};

pub const CompositionConstraints = struct {
    availableEquipmentIds: []const []const u8 = &.{},
    requiredExerciseIds: []const []const u8 = &.{},
    excludedExerciseIds: []const []const u8 = &.{},
    excludedFamilyIds: []const []const u8 = &.{},
    excludedMovementPatternIds: []const []const u8 = &.{},
    excludedRestrictionTagIds: []const []const u8 = &.{},
    excludedEquipmentIds: []const []const u8 = &.{},
    minimumExercises: ?u8 = null,
    maximumExercises: ?u8 = null,
    availableMinutes: ?u16 = null,
    hardMaximumMinutes: ?u16 = null,
    targetDurationMinutes: ?u16 = null,
    unknownDurationPolicy: enum { allow, reject } = .allow,
};

pub const CompositionDurationEstimate = struct {
    slotId: []const u8,
    exerciseId: []const u8,
    minutes: ?u16 = null,
    activity: ?struct {
        sets: u16,
        activeSeconds: u16,
        restSeconds: u16,
        setupSeconds: u16,
        transitionSeconds: u16,
    } = null,
};

pub const VolumePolicy = struct {
    id: []const u8 = "caudex.contribution-sets",
    version: u32 = 1,
    mode: enum { role_credit, catalog_weight, direct_only } = .role_credit,
    primaryCredit: u64 = 1_000_000,
    secondaryCredit: u64 = 500_000,
    stabilizerCredit: u64 = 0,
    customCredit: u64 = 0,
    countPartial: bool = false,
    countFailed: bool = false,
    qualifyingSetKinds: []const []const u8 = &.{ "working", "top", "backoff" },
    maximumCreditPerMusclePerSet: u64 = 1_000_000,
};

pub const VolumeScope = union(enum) {
    allHistory: struct {},
    interval: struct { from: []const u8, through: []const u8 },
    programWindow: struct { instanceId: []const u8, blockId: []const u8, microcycleIndex: u32 },
};

pub const VolumeTargetSource = struct {
    kind: enum { program_template, program_strategy, block, athlete_override, temporary_adjustment },
    id: []const u8,
    version: ?u32 = null,
};

pub const VolumeTarget = struct {
    muscleId: []const u8,
    minimum: ?u64 = null,
    preferredMinimum: ?u64 = null,
    preferredMaximum: ?u64 = null,
    hardCap: ?u64 = null,
    desiredExposures: ?u16 = null,
    priorityWeight: ?u16 = null,
    source: VolumeTargetSource,
};

pub const VolumePrescribedSet = struct { id: ?[]const u8 = null, kind: []const u8 };
pub const VolumePrescribedExercise = struct { exerciseId: []const u8, sets: []const VolumePrescribedSet };
pub const VolumePrescribedWorkout = struct {
    id: []const u8,
    scheduledAt: []const u8,
    exercises: []const VolumePrescribedExercise,
};

pub const VolumeCalculateRequest = struct {
    schemaVersion: u32 = 1,
    catalog: []const Exercise,
    history: HistorySnapshot = .{},
    prescribedWorkouts: []const VolumePrescribedWorkout = &.{},
    targets: []const VolumeTarget = &.{},
    policy: VolumePolicy = .{},
    scope: VolumeScope = .{ .allHistory = .{} },
};

pub const VolumeRemaining = struct {
    required: ?u64 = null,
    preferred: ?u64 = null,
    maximumAdditional: ?u64 = null,
};

pub const VolumeObservation = struct {
    muscleId: []const u8,
    prescribedRawSets: u32,
    completedRawSets: u32,
    directRawSets: u32,
    indirectRawSets: u32,
    prescribedCredit: u64,
    completedCredit: u64,
    prescribedExposureCount: u16,
    exposureCount: u16,
    remainingExposures: ?u16 = null,
    lastExposure: ?[]const u8 = null,
    target: ?VolumeTarget = null,
    remaining: VolumeRemaining,
    excessAbovePreferred: u64,
    status: enum { no_target, below_minimum, below_preferred, within_preferred, above_preferred, within_limits, at_hard_cap, above_hard_cap },
};

pub const VolumeContribution = struct {
    phase: enum { prescribed, completed },
    muscleId: []const u8,
    workoutId: []const u8,
    exerciseId: []const u8,
    setId: ?[]const u8 = null,
    role: MuscleRole,
    credit: u64,
};

pub const VolumeState = struct {
    policyId: []const u8,
    policyVersion: u32,
    scope: VolumeScope,
    muscles: []const VolumeObservation,
    contributions: []const VolumeContribution,
};

pub const VolumeProposedWork = struct { exerciseId: []const u8, setCount: u16, kind: []const u8 = "working" };
pub const VolumeEstimateRequest = struct {
    schemaVersion: u32 = 1,
    catalog: []const Exercise,
    work: []const VolumeProposedWork,
    policy: VolumePolicy = .{},
};
pub const VolumeImpact = struct { muscleId: []const u8, rawSets: u32, credit: u64 };
pub const VolumeEstimateResult = struct { policyId: []const u8, policyVersion: u32, muscles: []const VolumeImpact };

pub const SessionRankingPolicy = struct {
    id: []const u8,
    version: u32,
    config: i32,
};

pub const CompositionRequest = struct {
    ranker: ?SessionRankingPolicy = null,
    schemaVersion: u32 = 1,
    asOf: []const u8,
    intent: CompositionIntent,
    catalog: []const Exercise,
    constraints: CompositionConstraints = .{},
    durationEstimates: []const CompositionDurationEstimate = &.{},
    history: HistorySnapshot = .{},
    preferences: []const Preference = &.{},
    musclePriorities: []const MusclePriority = &.{},
    volumeState: ?VolumeState = null,
    volumePolicy: ?VolumePolicy = null,
    candidateLimitPerSlot: u8 = 8,
    beamWidth: u16 = 256,
};

pub const CompositionScore = struct { program: i64, training: i64, preference: i64 };
pub const CompositionAlternative = struct {
    exerciseId: []const u8,
    localRank: u16,
    estimatedDurationMinutes: ?u16 = null,
    score: CompositionScore,
    rankedLowerBecause: enum { lower_score, deterministic_tie_break, global_assignment_tradeoff },
};
pub const CompositionSelectionMetadata = struct {
    slotId: []const u8,
    exerciseId: []const u8,
    position: u8,
    selectionKind: enum { fixed, optimized },
    eligibleCandidateCount: ?u16 = null,
    localRank: ?u16 = null,
    estimatedDurationMinutes: ?u16 = null,
    score: CompositionScore,
    alternatives: []const CompositionAlternative = &.{},
};
pub const CompositionOmission = struct {
    slotId: []const u8,
    reason: enum { optimizer_tradeoff, no_eligible_candidate },
};
pub const CompositionDecisionReason = struct {
    code: []const u8,
    subjectKind: enum { session, slot, exercise, selection },
    slotId: ?[]const u8 = null,
    exerciseId: ?[]const u8 = null,
    contribution: CompositionScore,
};
pub const CompositionIntentOrigin = struct {
    definitionId: []const u8,
    definitionVersion: u32,
    definitionFingerprint: []const u8,
    instanceId: []const u8,
    occurrenceId: []const u8,
    blockId: []const u8,
    roleId: []const u8,
    planningStateRevision: u64,
    strategy: enum { fixed, adaptive_hypertrophy },
};

pub const CompositionPlan = struct {
    utilization: ?@import("planning/problem.zig").Utilization = null,
    problemFingerprint: []const u8,
    exercises: []const ExerciseRecommendation,
    omittedSlotIds: []const []const u8 = &.{},
    estimatedDurationMinutes: ?u32 = null,
    requiredSlotCount: u8,
    targetSlotCount: u8,
    optionalSlotCount: u8,
    composedSlotCount: u8,
    omittedOptionalSlotCount: u8,
    selectionMetadata: []const CompositionSelectionMetadata = &.{},
    omittedReasons: []const CompositionOmission = &.{},
    decisionReasons: []const CompositionDecisionReason = &.{},
    intentOrigin: CompositionIntentOrigin,
};
pub const CompositionMetadata = struct {
    ranker: ?SessionRankingPolicy = null,
    engineVersion: []const u8,
    schemaVersion: u32 = 1,
    composer: ResolvedComponent,
    inputFingerprint: []const u8,
    resultFingerprint: []const u8,
};
pub const CompositionSuccess = struct {
    plan: CompositionPlan,
    recommendation: SessionRecommendation,
    explanations: []const Explanation = &.{},
    metadata: CompositionMetadata,
};
pub const CompositionConstrained = CompositionSuccess;
pub const CompositionUnsatisfiable = struct { problemFingerprint: []const u8, violations: []const std.json.Value };
pub const CompositionInvalid = struct { code: []const u8 };
pub const CompositionSearchExhausted = struct { problemFingerprint: []const u8, exploredStateCount: u32 };
pub const CompositionResult = union(enum) {
    successful: CompositionSuccess,
    constrained: CompositionConstrained,
    unsatisfiable: CompositionUnsatisfiable,
    invalid: CompositionInvalid,
    searchExhausted: CompositionSearchExhausted,
};

pub const RecommendationRequest = struct {
    schemaVersion: u32,
    asOf: []const u8,
    methodology: MethodologyRef,
    methodologyState: ?MethodologyState = null,
    catalog: []const Exercise,
    athleteProfile: ?AthleteProfile = null,
    history: HistorySnapshot = .{},
    trainingContext: TrainingContext = .{},
    alternativeLimit: u16 = 0,
    tieBreakSeed: ?[]const u8 = null,
};

pub const EvaluationRequest = struct {
    schemaVersion: u32,
    asOf: []const u8,
    methodology: MethodologyRef,
    methodologyState: ?MethodologyState = null,
    catalog: []const Exercise,
    athleteProfile: ?AthleteProfile = null,
    history: HistorySnapshot = .{},
    completedWorkout: CompletedWorkout,
};

pub const Severity = enum {
    info,
    warning,
    @"error",
};

pub const ValidationIssue = struct {
    code: []const u8,
    path: []const u8,
    message: []const u8,
    severity: Severity,
    parameters: ?std.json.Value = null,
    suggestion: ?[]const u8 = null,
};

pub const ExplanationSubject = struct {
    exerciseId: ?[]const u8 = null,
    setIndex: ?u32 = null,
};

pub const EvidenceRef = struct {
    path: []const u8,
};

pub const Explanation = struct {
    id: []const u8,
    code: []const u8,
    category: []const u8,
    summary: []const u8,
    subject: ?ExplanationSubject = null,
    evidence: []const EvidenceRef = &.{},
    parameters: ?std.json.Value = null,
    ruleId: ?[]const u8 = null,
    severity: Severity,
};

pub const SetRecommendation = struct {
    technique: ?@import("progression/policy.zig").Technique = null,
    kind: []const u8,
    targetMetrics: []const Metric,
    restDuration: ?Measurement = null,
    explanationRefs: []const []const u8 = &.{},
};

pub const ExerciseRecommendation = struct {
    exerciseId: []const u8,
    sets: []const SetRecommendation,
    substitutionGroup: ?[]const u8 = null,
    explanationRefs: []const []const u8 = &.{},
    programming: ?ExerciseProgrammingProvenance = null,
};

pub const ResolvedComponent = struct {
    id: []const u8,
    version: []const u8,
    configVersion: u32,
};

pub const ResolvedSource = enum { engine_default, athlete_profile, program, location_profile, session, explicit_request };
pub const ResolvedRestriction = struct { value: Restriction, source: ResolvedSource };
pub const ResolvedPreference = struct { value: Preference, source: ResolvedSource };
pub const ResolvedMusclePriority = struct { value: MusclePriority, source: ResolvedSource };
pub const ResolvedExerciseConstraint = struct { exerciseId: []const u8, source: ResolvedSource };

/// Minimal deterministic projection captured with the recommendation. It is
/// sufficient to explain/replay decisions without consulting a mutable profile.
pub const ResolvedTrainingContext = struct {
    schemaVersion: u32 = 1,
    athleteProfileId: []const u8,
    athleteProfileRevision: u64,
    athleteProfileFingerprint: []const u8,
    goals: GoalSet,
    goalSources: ?GoalSources = null,
    experience: Experience,
    schedule: SchedulePreference,
    preferredDuration: DurationPreference,
    availableMinutes: ?u16 = null,
    hardMaximumMinutes: ?u16 = null,
    units: UnitPreferences,
    locationId: ?[]const u8 = null,
    availableEquipmentIds: []const []const u8,
    preferences: []const ResolvedPreference,
    restrictions: []const ResolvedRestriction,
    musclePriorities: []const ResolvedMusclePriority,
    requiredExercises: []const ResolvedExerciseConstraint,
    excludedExercises: []const ResolvedExerciseConstraint,
    readinessSource: ?ResolvedSource = null,
    readiness: []const ReadinessObservation,
    capabilityObservations: []const CapabilityObservation,
};

pub const ExerciseProgrammingProvenance = struct {
    slotId: []const u8,
    stateId: []const u8,
    progression: ResolvedComponent,
    config: std.json.Value,
    inputState: ?MethodologyState = null,
};

pub const SessionProgrammingProvenance = struct {
    strategy: ResolvedComponent,
    config: std.json.Value,
    inputState: ?ProgramState = null,
    resolvedTrainingContext: ?ResolvedTrainingContext = null,
};

pub const SessionRecommendation = struct {
    title: ?[]const u8 = null,
    estimatedDuration: ?Measurement = null,
    exercises: []const ExerciseRecommendation,
    programming: ?SessionProgrammingProvenance = null,
    resolvedTrainingContext: ?ResolvedTrainingContext = null,
};

pub const ExerciseEvaluation = struct {
    exerciseId: []const u8,
    outcome: []const u8,
    explanationRefs: []const []const u8 = &.{},
    stateId: ?[]const u8 = null,
    progression: ?ResolvedComponent = null,
};

pub const PerformanceEvaluation = struct {
    outcome: []const u8,
    exercises: []const ExerciseEvaluation,
};

pub const ResolvedMethodology = struct {
    id: []const u8,
    version: []const u8,
    configVersion: u32,
};

pub const ResultMetadata = struct {
    engineVersion: []const u8,
    schemaVersion: u32,
    methodology: ResolvedMethodology,
    inputFingerprint: []const u8,
    resultFingerprint: []const u8,
};

pub const RecommendationResult = struct {
    ok: bool,
    recommendation: ?SessionRecommendation = null,
    alternatives: []const SessionRecommendation = &.{},
    nextMethodologyState: ?MethodologyState = null,
    explanations: []const Explanation = &.{},
    warnings: []const ValidationIssue = &.{},
    issues: []const ValidationIssue = &.{},
    metadata: ResultMetadata,
};

pub const EvaluationResult = struct {
    ok: bool,
    evaluation: ?PerformanceEvaluation = null,
    nextMethodologyState: ?MethodologyState = null,
    explanations: []const Explanation = &.{},
    warnings: []const ValidationIssue = &.{},
    issues: []const ValidationIssue = &.{},
    metadata: ResultMetadata,
};

pub const ProgramEvaluationRequest = struct {
    schemaVersion: u32,
    asOf: []const u8,
    recommendation: SessionRecommendation,
    catalog: []const Exercise,
    athleteProfile: ?AthleteProfile = null,
    history: HistorySnapshot = .{},
    completedWorkout: CompletedWorkout,
};

pub const ProgressionStateProposal = struct {
    stateId: []const u8,
    progression: ResolvedComponent,
    state: MethodologyState,
};

pub const ProgramResultMetadata = struct {
    engineVersion: []const u8,
    schemaVersion: u32,
    programStrategy: ResolvedComponent,
    inputFingerprint: []const u8,
    resultFingerprint: []const u8,
};

pub const ProgramRecommendationResult = struct {
    ok: bool,
    recommendation: ?SessionRecommendation = null,
    explanations: []const Explanation = &.{},
    warnings: []const ValidationIssue = &.{},
    issues: []const ValidationIssue = &.{},
    metadata: ProgramResultMetadata,
};

pub const ProgramEvaluationResult = struct {
    ok: bool,
    evaluation: ?PerformanceEvaluation = null,
    nextProgramState: ?ProgramState = null,
    progressionStateProposals: []const ProgressionStateProposal = &.{},
    explanations: []const Explanation = &.{},
    warnings: []const ValidationIssue = &.{},
    issues: []const ValidationIssue = &.{},
    metadata: ProgramResultMetadata,
};
