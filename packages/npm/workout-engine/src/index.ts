import type { PreferenceRanking, PreferenceReviewResult, PreferenceReviewRequest } from "../types/preferences.js";
import type {
  AdaptiveRequest,
  AdaptiveRequestOperation,
  AdaptiveResult,
  AdaptiveResponse,
  AdaptiveProgramsPlateausRequest,
  AdaptivePlateauReview,
  AdaptiveAthleteProfileGoal,
  AdaptiveAthleteProfileGoalSet,
  AdaptiveAthleteProfileGoalSources,
  AdaptiveCanonicalProgramDefinitionValidationRequest,
  AdaptiveCanonicalProgramDefinitionValidationResult,
  AdaptiveCanonicalProgramInstantiationRequest,
  AdaptiveCanonicalProgramInstantiationResult,
  AdaptiveCanonicalProgramSnapshotRequest,
  AdaptiveCanonicalProgramSnapshotResult,
  AdaptiveCanonicalProgramResolutionRequest,
  AdaptiveCanonicalPlannedSessionIntentDocument,
  AdaptiveCanonicalProgramAdvancementRequest,
  AdaptiveCanonicalProgramStateProposalDocument,
  AdaptiveCanonicalProgramAcceptanceRequest,
  AdaptiveCanonicalProgramPlanningState,
  AdaptiveProgramsVisitRequest,
  AdaptiveProgramsVisitResponse,
  AdaptiveProgramsCompilerPrepare,
  AdaptiveProgramsCompilerPrepared,
  AdaptiveProgramsCompilerSaved,
} from "../types/adaptation.js";
export type * from "../types/adaptation.js";
export type * from "../types/preferences.js";

type CompositionFailureTag = "bounds" | "goal_conflict" | "volume_conflict" | "unsatisfiable" | "search_exhausted";
type AdaptiveTags = {
  observe: "observed";
  prepare: "prepared";
  evaluate: "proposal";
  resolve: "accepted";
  compose: "session" | CompositionFailureTag;
  compare: "comparison" | CompositionFailureTag;
  estimate: "capability";
  program_library: "program_library";
  check_bounds: "bounds";
  plateau_rows: "plateau_rows";
  plateau_review: "plateau_review";
  plan_loads: "loads";
};
type ResultWithTag<Tag extends string> = Tag extends string ? Extract<AdaptiveResult, Record<Tag, unknown>> : never;
export type AdaptiveResponseFor<Op extends AdaptiveRequestOperation> = Omit<AdaptiveResponse, "result"> & {
  result: Op extends unknown ? ResultWithTag<"invalid" | AdaptiveTags[keyof Op & keyof AdaptiveTags]> : never;
};

export type JsonPrimitive = string | number | boolean | null;
export type JsonValue = JsonPrimitive | JsonValue[] | { [key: string]: JsonValue };
export type JsonObject = { [key: string]: JsonValue };

export interface Measurement {
  amount: string;
  unit: string;
}

export {
  CaudexMeasurementError,
  kg,
  lb,
  load,
  meters,
  metrics,
  minutes,
  reps,
  rir,
  rpe,
  seconds,
  type DecimalInput,
  type MassMeasurement,
} from "./measurements.ts";
import { type DecimalInput, type MassMeasurement } from "./measurements.ts";
import { createProgramFacade } from "./application.ts";
import { createActiveWorkout } from "./active-workout.ts";
import { initializeWasm, type WasmExports } from "./wasm-runtime.ts";

export interface Metric {
  code: string;
  value: Measurement;
}

export interface MuscleContribution {
  muscleId: string;
  role: "primary" | "secondary" | "stabilizer" | "custom";
  weight?: string;
}

export type KnowledgeAuthority =
  | "source_provided"
  | "caudex_curated"
  | "mechanically_derived"
  | "host_provided"
  | "unknown";

export type KnowledgeConfidence = "low" | "moderate" | "high" | "unknown";

export interface KnowledgeEvidence {
  authority: KnowledgeAuthority;
  sourceId?: string;
  version?: string;
  confidence?: KnowledgeConfidence;
}

export interface EquipmentRequirement {
  equipmentId: string;
  equipmentFamilyId?: string;
  requirement?: "required" | "optional" | "one_of";
  role?: "load_bearing" | "support" | "setup" | "other";
  alternativeGroup?: string;
}

export interface TrackingDimension {
  metricCode: string;
  requirement?: "required" | "optional";
  scope?: "total" | "per_side" | "per_hand" | "left_right_independent";
}

export interface ProgressionCapabilities {
  externalLoad?: boolean;
  repetitions?: boolean;
  percentageOneRepMax?: boolean;
  effortTarget?: boolean;
  amrap?: boolean;
  failureTraining?: boolean;
  duration?: boolean;
  distance?: boolean;
  assistanceReduction?: boolean;
}

export interface ExerciseRelationships {
  variantOf?: string;
  variantIds?: string[];
  substituteIds?: string[];
  similarExerciseIds?: string[];
  sharedProgressionStateIds?: string[];
}

export interface ExerciseVariantDimension {
  dimension: string;
  value: string;
}

export interface ExerciseFatigue {
  localMuscular?: "low" | "moderate" | "high" | "unknown";
  axial?: "low" | "moderate" | "high" | "unknown";
  systemic?: "low" | "moderate" | "high" | "unknown";
  grip?: "low" | "moderate" | "high" | "unknown";
  cardiorespiratory?: "low" | "moderate" | "high" | "unknown";
  technical?: "low" | "moderate" | "high" | "unknown";
}

/** Compact, replayable programming facts; instructions and media stay catalog-side. */
export interface ExerciseKnowledge {
  schemaVersion?: 1;
  familyId?: string;
  variantDimensions?: ExerciseVariantDimension[];
  movementPatterns?: string[];
  structuralType?: "compound" | "isolation" | "isometric" | "locomotor" | "conditioning" | "mobility" | "other";
  laterality?: "bilateral" | "unilateral" | "alternating" | "independent_bilateral" | "not_applicable" | "unknown";
  repetitionSemantics?: "total" | "per_side" | "alternating_total" | "left_right_independent" | "not_applicable" | "unknown";
  /** Each configuration is complete. All IDs in any one configuration must be available. */
  equipmentConfigurations?: string[][];
  /** Descriptive only. Loading mode and tracking dimensions govern performance. */
  modalities?: string[];
  equipmentRequirements?: EquipmentRequirement[];
  trackingDimensions?: TrackingDimension[];
  loadingMode?: "external_load" | "bodyweight" | "bodyweight_plus_load" | "assisted_bodyweight" | "repetitions_only" | "duration" | "distance" | "load_duration" | "distance_duration" | "machine_load" | "other";
  progressionCapabilities?: ProgressionCapabilities;
  restrictionTags?: string[];
  relationships?: ExerciseRelationships;
  skillLevel?: "beginner_friendly" | "intermediate" | "advanced_technical" | "highly_technical" | "unknown";
  stabilityDemand?: "externally_stabilized" | "supported" | "free" | "highly_unstable" | "unknown";
  setupBurden?: "trivial" | "low" | "moderate" | "high" | "unknown";
  fatigue?: ExerciseFatigue;
  evidence?: KnowledgeEvidence[];
}

export interface Exercise {
  id: string;
  name?: string;
  equipmentIds?: string[];
  movementTags?: string[];
  muscleContributions?: MuscleContribution[];
  unilateral?: boolean;
  aliases?: string[];
  attributes?: JsonValue;
  knowledge?: ExerciseKnowledge;
}

/** The intent a ranked exercise must satisfy. Empty criteria are intentionally unconstrained. */
export interface ExerciseSelectionRole {
  targetMuscles?: string[];
  movementPatterns?: string[];
  exerciseFamilies?: string[];
  fixedExerciseId?: string;
  progressionRequirement?: "externally_loadable_repetitions" | "repetitions" | "duration" | "distance";
  requiredLaterality?: boolean;
  requiredStructuralType?: ExerciseKnowledge["structuralType"];
}

export type ExerciseSelectionContinuity = "dynamic" | "sticky" | "fixed" | "novelty_biased";
export interface ExerciseSelectionPolicy {
  preferredExercises?: string[];
  dislikedExercises?: string[];
  excludedExercises?: string[];
  continuity?: ExerciseSelectionContinuity;
  preferredFamilyIds?: string[];
  dislikePenalty?: number;
  preferenceBonus?: number;
  continuityBonus?: number;
  noveltyBonus?: number;
  overlapPenalty?: number;
}
export interface ExerciseSelectionContext {
  preferenceReview?: PreferenceRanking;
  availableEquipmentIds?: string[];
  excludedRestrictionIds?: string[];
  excludedExerciseIds?: string[];
  recentExerciseIds?: string[];
  alreadySelectedExerciseIds?: string[];
  alreadySelectedFamilyIds?: string[];
  policy?: ExerciseSelectionPolicy;
}
export interface ExerciseSelectionRequest {
  schemaVersion?: 1;
  role: ExerciseSelectionRole;
  catalog: Exercise[];
  context?: ExerciseSelectionContext;
  alternativeLimit?: number;
  rejectionLimit?: number;
}
export interface ExerciseSubstitutionRequest extends Omit<ExerciseSelectionRequest, "role"> {
  exerciseId: string;
  role?: ExerciseSelectionRole;
}
export interface ExerciseSelectionScore {
  targetMatch: number;
  movementMatch: number;
  familyMatch: number;
  preference: number;
  continuity: number;
  novelty: number;
  overlap: number;
  equipmentConvenience: number;
  substitutionSimilarity: number;
  total: number;
}
export type ExerciseSelectionReason = "target_match" | "movement_match" | "family_match" | "preference" | "dislike" | "continuity" | "novelty" | "overlap" | "equipment_convenience" | "substitution_similarity";
export type ExerciseEligibilityReason = "excluded" | "fixed_conflict" | "equipment_unavailable" | "restriction" | "progression_incompatible" | "movement_missing" | "muscle_missing" | "family_missing" | "laterality_mismatch" | "structural_type_mismatch";
export interface ExerciseSelectionCandidate { exerciseId: string; name?: string; score: ExerciseSelectionScore; reasons: ExerciseSelectionReason[] }
export interface ExerciseSelectionRejected { exerciseId: string; reason: ExerciseEligibilityReason }
export interface ExerciseSelectionResult {
  schemaVersion: 1;
  selected: ExerciseSelectionCandidate | null;
  alternatives: ExerciseSelectionCandidate[];
  rejected: ExerciseSelectionRejected[];
  unsatisfiable: boolean;
  conflict?: "fixed_exercise_missing" | "source_exercise_missing";
  progressionStateTransfer?: "not_applicable" | "independent";
}

export interface CompletedSet {
  id?: string;
  kind: string;
  actualMetrics: Metric[];
  targetMetrics?: Metric[];
  completedAt?: string;
  status: "completed" | "partial" | "skipped" | "failed";
}

export interface CompletedExercise {
  exerciseId: string;
  sets: CompletedSet[];
  tags?: string[];
  notes?: string;
}

export interface CompletedWorkout {
  id: string;
  startedAt: string;
  completedAt: string;
  exercises: CompletedExercise[];
}

export interface MethodologyRef<TConfig = JsonValue> {
  id: string;
  versionRequirement?: string;
  configVersion: number;
  config: TConfig;
}

export {
  MethodologyConfigError,
  methodologies,
  type AdvancementCriteria,
  type BackoffCalculation,
  type DoubleProgressionConfig,
  type DoubleProgressionExerciseOverride,
  type DoubleProgressionHypertrophyOptions,
  type DoubleProgressionMethodology,
  type FailureAction,
  type FailurePolicy,
  type LoadRounding,
  type RepRange,
  type RpeTopSetBackoffConfig,
  type RpeTopSetBackoffMethodology,
  type RoundingMode,
} from "./methodologies.ts";

export {
  ProgramDefinitionError,
  acceptProgramAdvancement,
  acceptCheckedProgramAdvancement,
  validateProgramSnapshot,
  defineProgram,
  instantiateProgram,
  programs,
  proposeProgramAdvancement,
  resolveNextSession,
  validateProgram,
  type DynamicProgramSlot,
  type FixedProgramSlot,
  type FixedWeekdayProgramSchedule,
  type FrequencyTargetedProgramSchedule,
  type ExplicitDatesProgramSchedule,
  type HybridProgramSchedule,
  type PlannedSessionIntent,
  type ProgramBlock,
  type ProgramDefinition,
  type ProgramDefinitionInput,
  type ProgramDefinitionReference,
  type ProgramDefinitionSource,
  type ProgramInstance,
  type ProgramInstanceLifecycle,
  type ProgramOccurrence,
  type ProgramOccurrenceRecord,
  type ProgramSchedule,
  type ProgramSessionRole,
  type ProgramSlot,
  type ProgramState,
  type ProgramStateProposal,
  type ProgramValidationResult,
  type ProgramWeekday,
  type RollingProgramSchedule,
  type StructuralPresetOptions,
} from "./programs.ts";
import type {
  ProgramDefinition,
  ProgramInstance,
  ProgramOccurrenceRecord,
  ProgramState,
} from "./programs.ts";

export interface MethodologyState {
  schemaVersion: number;
  data: JsonValue;
}

/** Opaque state owned by the selected program-composition strategy. */
export interface ProgramStrategyState {
  schemaVersion: number;
  data: JsonValue;
}

export interface ProgramStrategyRef<TConfig = JsonValue> {
  id: string;
  versionRequirement?: string;
  configVersion: number;
  config: TConfig;
}

export interface ProgressionAssignment<TConfig = JsonValue> {
  /** Stable program-slot/lane identity; it is intentionally not exerciseId. */
  stateId: string;
  methodology: MethodologyRef<TConfig>;
  state?: MethodologyState;
}

export interface ProgramExerciseSlot<TConfig = JsonValue> {
  slotId: string;
  exerciseId: string;
  progression: ProgressionAssignment<TConfig>;
}

export interface ProgramRecommendationRequest {
  schemaVersion: 1;
  asOf: string;
  program: {
    strategy: ProgramStrategyRef;
    state?: ProgramStrategyState;
    exercises: ProgramExerciseSlot[];
    trainingContext?: ProgramTrainingContext;
  };
  catalog: Exercise[];
  athleteProfile?: AthleteProfile;
  history?: { workouts?: CompletedWorkout[]; summaries?: JsonValue };
  trainingContext?: TrainingContext;
}

export type CompositionSlotPresence = "required" | "optional";
export type CompositionSelection =
  | { fixed: { exerciseId: string } }
  | { dynamic: { exerciseIds?: string[]; familyIds?: string[]; muscleIds?: string[]; movementPatternIds?: string[]; equipmentIds?: string[]; excludedExerciseIds?: string[] } };
export interface CompositionSlot<TConfig = JsonValue> {
  id: string;
  presence?: CompositionSlotPresence;
  selection: CompositionSelection;
  progression: ProgressionAssignment<TConfig>;
  priorityTier?: number;
  beforeSlotIds?: string[];
  afterSlotIds?: string[];
}
export interface CompositionIntent {
  definitionId: string;
  definitionVersion: number;
  definitionFingerprint: string;
  instanceId: string;
  occurrenceId: string;
  blockId: string;
  roleId: string;
  planningStateRevision: number;
  strategy?: "fixed" | "adaptive_hypertrophy";
  slots: CompositionSlot[];
}
export interface CompositionConstraints {
  availableEquipmentIds?: string[];
  requiredExerciseIds?: string[];
  excludedExerciseIds?: string[];
  excludedFamilyIds?: string[];
  excludedMovementPatternIds?: string[];
  excludedRestrictionTagIds?: string[];
  excludedEquipmentIds?: string[];
  minimumExercises?: number;
  maximumExercises?: number;
  availableMinutes?: number;
  hardMaximumMinutes?: number;
  targetDurationMinutes?: number;
  unknownDurationPolicy?: "allow" | "reject";
}
export type CompositionDurationEstimate = { slotId: string; exerciseId: string } & (
  | { minutes: number; activity?: never }
  | { minutes?: never; activity: { sets: number; activeSeconds: number; restSeconds: number; setupSeconds: number; transitionSeconds: number } }
);
export interface SessionRankingPolicy { id: string; version: number; config: number }
export interface CompositionRequest {
  ranker?: SessionRankingPolicy;
  schemaVersion?: 1;
  asOf: string;
  intent: CompositionIntent;
  catalog: Exercise[];
  constraints?: CompositionConstraints;
  durationEstimates?: CompositionDurationEstimate[];
  history?: { workouts?: CompletedWorkout[]; summaries?: JsonValue };
  preferences?: ExercisePreference[];
  musclePriorities?: MusclePriority[];
  volumeState?: MuscleVolumeState;
  volumePolicy?: VolumeCreditPolicy;
  candidateLimitPerSlot?: number;
  beamWidth?: number;
}
export interface CompositionScore { program: number; training: number; preference: number }
export interface CompositionAlternative { exerciseId: string; localRank: number; estimatedDurationMinutes?: number; score: CompositionScore; rankedLowerBecause: "lower_score" | "deterministic_tie_break" | "global_assignment_tradeoff" }
export interface CompositionSelectionMetadata { slotId: string; exerciseId: string; position: number; selectionKind: "fixed" | "optimized"; eligibleCandidateCount?: number; localRank?: number; estimatedDurationMinutes?: number; score: CompositionScore; alternatives?: CompositionAlternative[] }
export interface CompositionOmission { slotId: string; reason: "optimizer_tradeoff" | "no_eligible_candidate" }
export interface CompositionDecisionReason { code: string; subjectKind: "session" | "slot" | "exercise" | "selection"; slotId?: string; exerciseId?: string; contribution: CompositionScore }
export interface CompositionIntentOrigin { definitionId: string; definitionVersion: number; definitionFingerprint: string; instanceId: string; occurrenceId: string; blockId: string; roleId: string; planningStateRevision: number; strategy: "fixed" | "adaptive_hypertrophy" }
export interface CompositionPlan {
  utilization?: { remainingMinutes: number; reason: "program_complete" | "eligibility" | "assignment_tradeoff" | "mixed_constraints" };
  problemFingerprint: string;
  exercises: SessionRecommendation["exercises"];
  omittedSlotIds?: string[];
  estimatedDurationMinutes?: number;
  requiredSlotCount: number;
  targetSlotCount: number;
  optionalSlotCount: number;
  composedSlotCount: number;
  omittedOptionalSlotCount: number;
  selectionMetadata?: CompositionSelectionMetadata[];
  omittedReasons?: CompositionOmission[];
  decisionReasons?: CompositionDecisionReason[];
  intentOrigin: CompositionIntentOrigin;
}
export interface CompositionMetadata { ranker?: SessionRankingPolicy; engineVersion: string; schemaVersion: number; composer: ResolvedComponent; inputFingerprint: string; resultFingerprint: string }
export interface CompositionSuccess { plan: CompositionPlan; recommendation: SessionRecommendation; explanations?: Explanation[]; metadata: CompositionMetadata }
export type CompositionResult =
  | { successful: CompositionSuccess }
  | { constrained: CompositionSuccess }
  | { unsatisfiable: { problemFingerprint: string; violations: JsonValue[] } }
  | { invalid: { code: string } }
  | { searchExhausted: { problemFingerprint: string; exploredStateCount: number } };

export type GoalId = "hypertrophy" | "strength" | "general-fitness" | "muscular-endurance" | "powerlifting-practice" | "limited-equipment" | "maintenance" | (string & {});
export interface Goal { id: GoalId; weight?: number }
export interface GoalRequirement {
  slotId: string;
  kind: "priority" | "maintenance" | "practice";
  minimumSets?: number;
  maximumSets?: number;
  exerciseId?: string;
  weight?: number;
}
export interface GoalSet {
  primary?: Goal;
  secondary?: Goal[];
  bodyCompositionObjective?: string;
  equipmentMode?: "unrestricted" | "bodyweight_only" | "limited_equipment";
  targetMinutes?: number;
  requirements?: GoalRequirement[];
}
export interface GoalSources {
  primary: ContextSource;
  secondary: ContextSource;
  bodyCompositionObjective: ContextSource;
  equipmentMode: ContextSource;
  targetMinutes: ContextSource;
  requirements: ContextSource[];
}
export type Familiarity = "unfamiliar" | "learning" | "familiar" | "proficient";
export interface Experience {
  resistanceTraining?: "novice" | "intermediate" | "advanced";
  consistentMonths?: number;
  technicalLiftFamiliarity?: Familiarity;
  exercises?: Array<{ exerciseId: string; familiarity: Familiarity }>;
}
export interface SchedulePreference {
  preferredSessionsPerWeek?: number;
  minimumSessionsPerWeek?: number;
  maximumSessionsPerWeek?: number;
  preferredDays?: Array<"monday" | "tuesday" | "wednesday" | "thursday" | "friday" | "saturday" | "sunday">;
  cadence?: "unspecified" | "fixed_weekdays" | "rolling";
  preferRestBetweenSessions?: boolean;
}
export interface DurationPreference { preferredMinutes?: number; acceptableMinimumMinutes?: number; acceptableMaximumMinutes?: number; hardMaximumMinutes?: number }
export interface UnitPreferences { load?: "kilograms" | "pounds"; bodyweight?: "kilograms" | "pounds"; distance?: "meters" | "kilometers" | "feet" | "miles" }
export type PreferenceTargetKind = "exercise" | "exercise_family" | "movement_pattern" | "equipment_category";
export type PreferenceLevel = "preferred" | "deprioritized" | "excluded" | "required";
export interface ExercisePreference { targetKind: PreferenceTargetKind; targetId: string; level: PreferenceLevel }
export interface MusclePriority { muscleId: string; priority: "emphasize" | "balanced" | "maintain" | "deprioritize"; weight?: number }
export interface TrainingRestriction { id: string; targetKind: "exercise" | "exercise_family" | "movement_pattern" | "restriction_tag" | "equipment"; targetId: string }
export interface EquipmentItem { equipmentId: string; minimumLoadIncrement?: Measurement }
export interface TrainingLocation { id: string; name?: string; equipment?: EquipmentItem[]; metadata?: JsonValue }
export interface CapabilityObservation {
  id: string; kind: "recent_performance" | "estimated_one_rep_max" | "assistance_capacity" | "exercise_familiarity" | "benchmark" | "custom";
  exerciseId?: string; value?: Measurement; observedAt: string;
  provenance?: "athlete_reported" | "host_observed" | "device_supplied" | "imported" | "unknown"; customKindId?: string;
}
export interface AthleteProfile {
  schemaVersion?: 1; id: string; revision?: number; displayName?: string; goals?: GoalSet; experience?: Experience;
  schedule?: SchedulePreference; duration?: DurationPreference; units?: UnitPreferences;
  exercisePreferences?: ExercisePreference[]; musclePriorities?: MusclePriority[]; restrictions?: TrainingRestriction[];
  locations?: TrainingLocation[]; capabilityObservations?: CapabilityObservation[]; metadata?: JsonValue;
}
export interface ReadinessObservation {
  id: string; dimension: "overall" | "fatigue" | "sleep_quality" | "pain" | "soreness"; subjectId?: string;
  value: number; scaleMaximum: number; observedAt: string;
  provenance?: "athlete_reported" | "host_observed" | "device_supplied" | "imported" | "unknown";
}
export interface EquipmentDelta { override?: string[]; additions?: string[]; removals?: string[] }
export interface TrainingContext {
  locationId?: string; equipment?: EquipmentDelta; availableMinutes?: number; hardMaximumMinutes?: number; goals?: GoalSet;
  preferences?: ExercisePreference[]; restrictions?: TrainingRestriction[]; minExercises?: number; maxExercises?: number; maxSets?: number;
  excludedExerciseIds?: string[]; requiredExerciseIds?: string[]; readiness?: ReadinessObservation[];
}
export type ContextSource = "engine_default" | "athlete_profile" | "program" | "location_profile" | "session" | "explicit_request";
export interface ProgramTrainingContext {
  goals?: GoalSet; exercisePreferences?: ExercisePreference[]; musclePriorities?: MusclePriority[]; restrictions?: TrainingRestriction[];
  requiredExerciseIds?: string[]; excludedExerciseIds?: string[];
}
/** Empty or absent readiness inherits. Use clearReadiness to discard prior observations. */
export type TrainingContextLayer = Omit<TrainingContext, "minExercises" | "maxExercises" | "maxSets"> & {
  clearReadiness?: boolean;
};
export interface TrainingContextRequest {
  schemaVersion?: 1;
  profile: AthleteProfile;
  program?: ProgramTrainingContext;
  session?: TrainingContextLayer;
  request?: TrainingContextLayer;
}
export interface TrainingContextResult {
  schemaVersion: 1;
  resolved?: ResolvedTrainingContext & { goalSources: GoalSources; readinessSource: ContextSource };
  issues: Array<{ code: string; path: string; message: string; exerciseId?: string }>;
}

export interface ResolvedTrainingContext {
  schemaVersion: 1; athleteProfileId: string; athleteProfileRevision: number; athleteProfileFingerprint: string;
  goals: GoalSet; goalSources?: GoalSources; experience: Experience; schedule: SchedulePreference; preferredDuration: DurationPreference;
  availableMinutes?: number; hardMaximumMinutes?: number; units: UnitPreferences; locationId?: string;
  availableEquipmentIds: string[];
  preferences: Array<{ value: ExercisePreference; source: ContextSource }>;
  restrictions: Array<{ value: TrainingRestriction; source: ContextSource }>;
  musclePriorities: Array<{ value: MusclePriority; source: ContextSource }>;
  requiredExercises: Array<{ exerciseId: string; source: ContextSource }>;
  excludedExercises: Array<{ exerciseId: string; source: ContextSource }>;
  readiness: ReadinessObservation[]; capabilityObservations: CapabilityObservation[];
}

/** Defines explicit host-owned profile state without inventing missing values. */
export function defineAthleteProfile(profile: AthleteProfile): AthleteProfile {
  if (!profile.id) throw new TypeError("Athlete profile id is required.");
  return structuredClone({ schemaVersion: 1, revision: 0, ...profile });
}

export interface AthleteProfileDiff { fromRevision: number; toRevision: number; changedFields: string[] }
export function diffAthleteProfiles(before: AthleteProfile, after: AthleteProfile): AthleteProfileDiff {
  if (before.id !== after.id) throw new TypeError("Athlete profile IDs must match to compute a diff.");
  const fields: Array<keyof AthleteProfile> = ["goals", "experience", "schedule", "duration", "units", "exercisePreferences", "musclePriorities", "restrictions", "locations", "capabilityObservations"];
  return { fromRevision: before.revision ?? 0, toRevision: after.revision ?? 0, changedFields: fields.filter((field) => JSON.stringify(before[field]) !== JSON.stringify(after[field])) };
}

/** Legacy local helper. Empty request readiness clears and duplicate overrides are preserved. */
export function resolveTrainingContext(
  profileInput: AthleteProfile,
  session: TrainingContext = {},
  program: ProgramTrainingContext = {},
  request: TrainingContext = {},
): ResolvedTrainingContext {
  const profile = defineAthleteProfile(profileInput);
  const locationId = request.locationId ?? session.locationId;
  const location = locationId === undefined ? undefined : profile.locations?.find((candidate) => candidate.id === locationId);
  if (locationId !== undefined && !location) throw new TypeError(`Unknown training location: ${locationId}`);
  for (const layer of [session.equipment, request.equipment]) {
    for (const id of layer?.additions ?? []) if (layer?.removals?.includes(id)) throw new TypeError(`Equipment is both added and removed: ${id}`);
  }
  let equipment = [...(request.equipment?.override ?? session.equipment?.override ?? location?.equipment?.map((item) => item.equipmentId) ?? [])];
  const applyEquipment = (delta?: EquipmentDelta) => {
    if (delta?.override) equipment = [...delta.override];
    equipment = equipment.filter((id) => !delta?.removals?.includes(id));
    for (const id of delta?.additions ?? []) if (!equipment.includes(id)) equipment.push(id);
  };
  applyEquipment(session.equipment); applyEquipment(request.equipment);
  const sourced = <T>(source: ContextSource, values: readonly T[] | undefined) => (values ?? []).map((value) => ({ value: structuredClone(value), source }));
  const requiredExercises = [
    ...(profile.exercisePreferences ?? []).filter((item) => item.targetKind === "exercise" && item.level === "required").map((item) => ({ exerciseId: item.targetId, source: "athlete_profile" as const })),
    ...(program.requiredExerciseIds ?? []).map((exerciseId) => ({ exerciseId, source: "program" as const })),
    ...(session.requiredExerciseIds ?? []).map((exerciseId) => ({ exerciseId, source: "session" as const })),
    ...(request.requiredExerciseIds ?? []).map((exerciseId) => ({ exerciseId, source: "explicit_request" as const })),
  ];
  const excludedExercises = [
    ...(profile.exercisePreferences ?? []).filter((item) => item.targetKind === "exercise" && item.level === "excluded").map((item) => ({ exerciseId: item.targetId, source: "athlete_profile" as const })),
    ...(program.excludedExerciseIds ?? []).map((exerciseId) => ({ exerciseId, source: "program" as const })),
    ...(session.excludedExerciseIds ?? []).map((exerciseId) => ({ exerciseId, source: "session" as const })),
    ...(request.excludedExerciseIds ?? []).map((exerciseId) => ({ exerciseId, source: "explicit_request" as const })),
  ];
  for (const required of requiredExercises) if (excludedExercises.some((item) => item.exerciseId === required.exerciseId)) throw new TypeError(`Exercise is both required and excluded: ${required.exerciseId}`);
  const goalLayers: Array<[ContextSource, GoalSet | undefined]> = [
    ["athlete_profile", profile.goals], ["program", program.goals],
    ["session", session.goals], ["explicit_request", request.goals],
  ];
  const goalSources: GoalSources = {
    primary: "engine_default", secondary: "engine_default", bodyCompositionObjective: "engine_default",
    equipmentMode: "engine_default", targetMinutes: "engine_default", requirements: [],
  };
  const requirements: GoalRequirement[] = [];
  const goals: GoalSet = { secondary: [], requirements };
  for (const [source, layer] of goalLayers) {
    if (!layer) continue;
    if (layer.primary) { goals.primary = layer.primary; goalSources.primary = source; }
    if (layer.secondary?.length) { goals.secondary = layer.secondary; goalSources.secondary = source; }
    if (layer.bodyCompositionObjective !== undefined) {
      goals.bodyCompositionObjective = layer.bodyCompositionObjective;
      goalSources.bodyCompositionObjective = source;
    }
    if (layer.equipmentMode !== undefined) {
      goals.equipmentMode = layer.equipmentMode;
      goalSources.equipmentMode = source;
    }
    if (layer.targetMinutes !== undefined) {
      goals.targetMinutes = layer.targetMinutes;
      goalSources.targetMinutes = source;
    }
    if ((layer.secondary?.length ?? 0) > 128 || requirements.length + (layer.requirements?.length ?? 0) > 128)
      throw new TypeError("Too many secondary goals or combined slot requirements.");
    for (const item of layer.requirements ?? []) {
      requirements.push({ ...item, minimumSets: item.minimumSets ?? 1, weight: item.weight ?? 1 });
      goalSources.requirements.push(source);
    }
  }
  const rank = (source: ContextSource) => goalLayers.findIndex(([name]) => source === name);
  if (rank(goalSources.primary) > rank(goalSources.secondary)) {
    goals.secondary = goals.secondary?.filter(item => item.id !== goals.primary?.id);
  }
  const revision = profile.revision ?? 0;
  return {
    schemaVersion: 1, athleteProfileId: profile.id, athleteProfileRevision: revision,
    athleteProfileFingerprint: `profile:${profile.id}:${revision}`,
    goals: structuredClone(goals), goalSources, experience: structuredClone(profile.experience ?? {}), schedule: structuredClone(profile.schedule ?? {}),
    preferredDuration: structuredClone(profile.duration ?? {}), availableMinutes: request.availableMinutes ?? session.availableMinutes,
    hardMaximumMinutes: request.hardMaximumMinutes ?? request.availableMinutes ?? session.hardMaximumMinutes ?? session.availableMinutes ?? profile.duration?.hardMaximumMinutes,
    units: structuredClone(profile.units ?? {}), locationId, availableEquipmentIds: equipment,
    preferences: [...sourced("athlete_profile", profile.exercisePreferences), ...sourced("program", program.exercisePreferences), ...sourced("session", session.preferences), ...sourced("explicit_request", request.preferences)],
    restrictions: [...sourced("athlete_profile", profile.restrictions), ...sourced("program", program.restrictions), ...sourced("session", session.restrictions), ...sourced("explicit_request", request.restrictions)],
    musclePriorities: [...sourced("athlete_profile", profile.musclePriorities), ...sourced("program", program.musclePriorities)],
    requiredExercises, excludedExercises, readiness: structuredClone(request.readiness ?? session.readiness ?? []),
    capabilityObservations: structuredClone(profile.capabilityObservations ?? []),
  };
}

function adaptiveGoal(goal: Goal): AdaptiveAthleteProfileGoal {
  const weight = goal.weight;
  switch (goal.id) {
    case "hypertrophy": return { family: { hypertrophy: {} }, weight };
    case "strength": return { family: { strength: {} }, weight };
    case "general-fitness": return { family: { general_fitness: {} }, weight };
    case "muscular-endurance": return { family: { muscular_endurance: {} }, weight };
    case "powerlifting-practice": return { family: { powerlifting_practice: {} }, weight };
    case "limited-equipment": return { family: { limited_equipment: {} }, weight };
    case "maintenance": return { family: { maintenance: {} }, weight };
    default: return { family: { custom: goal.id }, weight };
  }
}

/** Project resolved canonical intent into an adaptive composition request. */
export function toAdaptiveGoals(context: ResolvedTrainingContext): {
  goals: AdaptiveAthleteProfileGoalSet;
  goal_sources?: AdaptiveAthleteProfileGoalSources;
} {
  const { goals, goalSources } = context;
  return {
    goals: {
      primary: goals.primary && adaptiveGoal(goals.primary),
      secondary: goals.secondary?.map(adaptiveGoal),
      body_composition_objective: goals.bodyCompositionObjective,
      equipment_mode: goals.equipmentMode,
      target_minutes: goals.targetMinutes,
      requirements: goals.requirements?.map(item => ({
        slot_id: item.slotId, kind: item.kind, exercise_id: item.exerciseId,
        minimum_sets: item.minimumSets, maximum_sets: item.maximumSets, weight: item.weight,
      })),
    },
    goal_sources: goalSources && {
      primary: goalSources.primary,
      secondary: goalSources.secondary,
      body_composition_objective: goalSources.bodyCompositionObjective,
      equipment_mode: goalSources.equipmentMode,
      target_minutes: goalSources.targetMinutes,
      requirements: [...goalSources.requirements],
    },
  };
}

export interface RecommendationRequest {
  schemaVersion: 1;
  asOf: string;
  methodology: MethodologyRef<unknown>;
  methodologyState?: MethodologyState;
  catalog: Exercise[];
  athleteProfile?: AthleteProfile;
  history?: {
    workouts?: CompletedWorkout[];
    summaries?: JsonValue;
  };
  trainingContext?: TrainingContext;
  alternativeLimit?: number;
  tieBreakSeed?: string;
}

export interface EvaluationRequest {
  schemaVersion: 1;
  asOf: string;
  methodology: MethodologyRef<unknown>;
  methodologyState?: MethodologyState;
  catalog: Exercise[];
  athleteProfile?: AthleteProfile;
  history?: { workouts?: CompletedWorkout[]; summaries?: JsonValue };
  completedWorkout: CompletedWorkout;
}

export type Severity = "info" | "warning" | "error";

export interface ValidationIssue {
  code: string;
  path: string;
  message: string;
  severity: Severity;
  parameters?: JsonObject & {
    rule?: string;
    sourceId?: string;
    workoutId?: string;
    exerciseId?: string;
    slotId?: string;
    stateId?: string;
  };
  suggestion?: string;
}

export interface Explanation {
  id: string;
  code: string;
  category: string;
  summary: string;
  subject?: { exerciseId?: string; setIndex?: number };
  evidence?: Array<{ path: string }>;
  parameters?: JsonValue;
  ruleId?: string;
  severity: Severity;
}

/** Exercise-local configuration for caudex.exercise-policy v1. */
export type ExercisePolicyConfig = {
  family: "dynamic_rir" | "rep_target" | "load_increment" | "rep_increment" | "set_increment"
    | "fixed_double" | "dynamic_double" | "percentage" | "strength_rpe" | "top_backoff" | "amrap" | "timed";
  mode?: "external" | "bodyweight" | "assisted" | "weighted";
  workingSets?: number;
  setBudget?: number;
  target?: number;
  maximum?: number;
  initialLoad?: { amount: string; unit: string };
  loadIncrement?: { amount: string; unit: string };
  referenceLoad?: { amount: string; unit: string };
  loadPercentage?: number;
  backoffPercentage?: number;
  targetRir?: number;
  targetRpeWhole?: number;
  technique?: ExerciseTechnique;
};

export type ExerciseTechnique = {
  kind: "drop_set" | "myoreps" | "rest_pause";
  segments: Array<{ repetitions: number; loadPercentage?: number; restSeconds?: number }>;
};

export interface SetRecommendation {
  technique?: ExerciseTechnique;
  kind: string;
  targetMetrics: Metric[];
  restDuration?: Measurement;
  explanationRefs?: string[];
}

export interface SessionRecommendation {
  title?: string;
  estimatedDuration?: Measurement;
  exercises: Array<{
    exerciseId: string;
    sets: SetRecommendation[];
    substitutionGroup?: string;
    explanationRefs?: string[];
    programming?: ExerciseProgrammingProvenance;
  }>;
  resolvedTrainingContext?: ResolvedTrainingContext;
  programming?: {
    strategy: ResolvedComponent;
    config: JsonValue;
    inputState?: ProgramStrategyState;
    resolvedTrainingContext?: ResolvedTrainingContext;
  };
}

export interface ResolvedComponent {
  id: string;
  version: string;
  configVersion: number;
}

export interface ExerciseProgrammingProvenance {
  slotId: string;
  stateId: string;
  progression: ResolvedComponent;
  config: JsonValue;
  inputState?: MethodologyState;
}

export interface ResultMetadata {
  engineVersion: string;
  schemaVersion: number;
  methodology: {
    id: string;
    version: string;
    configVersion: number;
  };
  inputFingerprint: string;
  resultFingerprint: string;
}

interface ProgrammingResultCommon {
  explanations?: Explanation[];
  warnings?: ValidationIssue[];
  metadata: ResultMetadata;
}

export type RecommendationResult = ProgrammingResultCommon & (
  | {
      ok: true;
      recommendation: SessionRecommendation;
      alternatives?: SessionRecommendation[];
      nextMethodologyState?: MethodologyState;
      issues?: never;
    }
  | {
      ok: false;
      recommendation?: never;
      alternatives?: never;
      nextMethodologyState?: never;
      issues: ValidationIssue[];
    }
);

export interface ExerciseEvaluation {
  exerciseId: string;
  outcome: string;
  explanationRefs?: string[];
}

export interface PerformanceEvaluation {
  outcome: string;
  exercises: ExerciseEvaluation[];
}

export type EvaluationResult = ProgrammingResultCommon & (
  | { ok: true; evaluation: PerformanceEvaluation; nextMethodologyState?: MethodologyState; issues?: never }
  | { ok: false; evaluation?: never; nextMethodologyState?: never; issues: ValidationIssue[] }
);

export interface ProgramEvaluationRequest {
  schemaVersion: 1;
  asOf: string;
  recommendation: SessionRecommendation;
  catalog: Exercise[];
  athleteProfile?: AthleteProfile;
  history?: { workouts?: CompletedWorkout[]; summaries?: JsonValue };
  completedWorkout: CompletedWorkout;
}

export interface ProgramResultMetadata {
  engineVersion: string;
  schemaVersion: number;
  programStrategy: ResolvedComponent;
  inputFingerprint: string;
  resultFingerprint: string;
}

export type ProgramRecommendationResult =
  | { ok: true; recommendation: SessionRecommendation; explanations?: Explanation[]; warnings?: ValidationIssue[]; metadata: ProgramResultMetadata; issues?: never }
  | { ok: false; recommendation?: never; explanations?: Explanation[]; warnings?: ValidationIssue[]; issues: ValidationIssue[]; metadata: ProgramResultMetadata };

export interface ProgressionStateProposal {
  stateId: string;
  progression: ResolvedComponent;
  state: MethodologyState;
}

export type ProgramEvaluationResult =
  | { ok: true; evaluation: PerformanceEvaluation; nextProgramState?: ProgramStrategyState; progressionStateProposals: ProgressionStateProposal[]; explanations?: Explanation[]; warnings?: ValidationIssue[]; metadata: ProgramResultMetadata; issues?: never }
  | { ok: false; evaluation?: never; nextProgramState?: never; progressionStateProposals?: never; explanations?: Explanation[]; warnings?: ValidationIssue[]; issues: ValidationIssue[]; metadata: ProgramResultMetadata };

export type TrackingWorkoutStatus = "active" | "paused" | "completed" | "cancelled" | "abandoned";
export type TrackingSetStatus = "open" | "completed" | "partial" | "failed" | "skipped";
export type TrackingAvailability = "active" | "archived";

export interface TrackingIssue {
  code: string;
  category: "validation" | "not_found" | "conflict";
  severity: "warning" | "error";
  path?: string;
  message: string;
  relatedIds?: string[];
}

export interface TrackingAnnotations {
  notes?: string;
  extensions?: Array<{ namespace: string; value: string }>;
}
export interface TrackingEffort {
  side?: "left" | "right" | "both";
  segments?: Array<{ actualMetrics: Metric[] }>;
}
export type TrackingGroup = { id: string; kind: "superset" | "circuit" };
export type SetAnchor = { beginning: Record<string, never> } | { end: Record<string, never> } | { before: string } | { after: string };
export interface TrackedSet {
  effort?: TrackingEffort;
  group?: TrackingGroup;
  duplicatedFrom?: string;
  id: string;
  kind: string;
  targetMetrics?: Metric[];
  actualMetrics?: Metric[];
  status: TrackingSetStatus;
  recordedAt?: string;
}

export interface ExerciseMembership {
  annotations?: TrackingAnnotations;
  substitutedFrom?: string;
  id: string;
  exerciseId: string;
  sets?: TrackedSet[];
}

export interface PrescribedSet {
  setId: string;
  kind: string;
  targetMetrics?: Metric[];
}

export interface PrescribedExercise {
  membershipId: string;
  exerciseId: string;
  sets?: PrescribedSet[];
  notes?: string;
  tags?: string[];
}

export interface TrackedWorkout {
  annotations?: TrackingAnnotations;
  id: string;
  scope: { hostScopeKey: string; athleteId?: string };
  revision: number;
  status: TrackingWorkoutStatus;
  /** Measured through the last lifecycle transition. Absent on legacy snapshots. */
  timing?: { elapsedMs: number; activeMs: number };
  startedAt: string;
  completedAt?: string;
  exercises?: ExerciseMembership[];
  origin?: "manual" | "template" | "recommendation";
  provenance?: JsonValue;
  prescription?: PrescribedExercise[];
}

export interface TrackingSnapshot {
  workouts?: TrackedWorkout[];
  startReceipts?: JsonValue[];
  exerciseCatalog?: Array<{ exerciseId: string; availability: TrackingAvailability }>;
}

export interface WorkoutRevision {
  metadata: { commandId: string; occurredAt: string };
  scope: TrackedWorkout["scope"];
  workoutId: string;
  expectedRevision: number;
}
type MembershipRevision = WorkoutRevision & { membershipId: string };
type SetRevision = MembershipRevision & { setId: string };
type SetPlan = SetRevision & { kind: string; targetMetrics?: Metric[]; group?: TrackingGroup };

export type TrackingCommand =
  | { startWorkout: Omit<WorkoutRevision, "expectedRevision"> & { startedAt: string } }
  | { addExercise: MembershipRevision & { exerciseId: string; anchor: SetAnchor } }
  | { removeExercise: MembershipRevision }
  | { reorderExercise: MembershipRevision & { anchor: SetAnchor } }
  | { addSet: SetPlan & { anchor: SetAnchor } }
  | { completeSet: SetRevision & {
      actualMetrics: Metric[];
      status?: "completed" | "partial" | "failed";
      completedAt: string;
      effort?: TrackingEffort;
    } }
  | { skipSet: SetRevision & { at: string } }
  | { reopenSet: SetRevision }
  | { removeSet: SetRevision }
  | { reorderSet: SetRevision & { anchor: SetAnchor } }
  | { completeWorkout: WorkoutRevision & { completedAt: string } }
  | { cancelWorkout: WorkoutRevision & { cancelledAt: string } }
  | { swapExercise: MembershipRevision & { exerciseId: string } }
  | { duplicateSet: SetRevision & { newSetId: string; anchor: SetAnchor } }
  | { reviseSet: SetPlan }
  | { annotate: WorkoutRevision & { membershipId?: string; annotations: TrackingAnnotations } }
  | { pauseWorkout: WorkoutRevision }
  | { resumeWorkout: WorkoutRevision }
  | { abandonWorkout: WorkoutRevision };

export interface TrackingCommandRequest {
  schemaVersion: 1;
  snapshot: TrackingSnapshot;
  command: TrackingCommand;
}

export interface TrackingBatchRequest {
  schemaVersion: 1;
  snapshot: TrackingSnapshot;
  commands: TrackingCommand[];
}

export type TrackingCommandOutcome =
  | { accepted: { commandId: string; disposition: "applied" | "replayed"; workout: TrackedWorkout; warnings?: TrackingIssue[] } }
  | { rejected: { commandId: string; issues: TrackingIssue[] } };

export interface TrackingCommandResult {
  schemaVersion: 1;
  outcome: TrackingCommandOutcome;
  snapshot: TrackingSnapshot;
}

export interface TrackingBatchResult {
  schemaVersion: 1;
  applied: boolean;
  outcomes: TrackingCommandOutcome[];
  snapshot: TrackingSnapshot;
  issues?: TrackingIssue[];
}

export interface WorkoutTemplateDocument {
  schemaVersion: 1;
  id: string;
  displayName: string;
  description?: string;
  exercises: Array<{ exerciseId: string; sets?: Array<{ kind?: string; targetMetrics?: Metric[] }>; notes?: string; tags?: string[] }>;
  notes?: string;
  tags?: string[];
  revision: number;
}

export interface InstantiationIds {
  workoutId: string;
  membershipIds: string[];
  setIds: string[];
}

export interface RecommendationInstantiationRequest {
  schemaVersion: 1;
  recommendationResult: RecommendationResult;
  catalog: Exercise[];
  scope: { hostScopeKey: string; athleteId?: string };
  ids: InstantiationIds;
  createdAt: string;
  acceptedRecommendationId: string;
  methodologyStateRevision?: string;
  methodologyStateFingerprint?: string;
}

export interface TemplateInstantiationRequest {
  schemaVersion: 1;
  template: WorkoutTemplateDocument;
  catalog: Exercise[];
  scope: { hostScopeKey: string; athleteId?: string };
  ids: InstantiationIds;
  createdAt: string;
}

export interface CompletionConversionRequest {
  schemaVersion: 1;
  workout: TrackedWorkout;
  catalog: Exercise[];
}

export type InstantiationResult = { schemaVersion: 1; outcome: { accepted: TrackedWorkout } | { rejected: TrackingIssue[] } };
export type CompletionConversionResult = { schemaVersion: 1; outcome: { accepted: CompletedWorkout } | { rejected: TrackingIssue[] } };

export type MethodologyOperation = "recommend" | "evaluate" | "validateConfig" | "validateState";
export type MethodologyFieldType = "integer" | "exactDecimal" | "measurement" | "enumeration" | "object" | "array" | "identifier";
export interface MethodologyFieldDescriptor {
  name: string;
  description: string;
  fieldType: MethodologyFieldType;
  required: boolean;
  defaultJson?: string;
  minimum?: string;
  maximum?: string;
  exactDecimal?: boolean;
  unitDimension?: string;
  enumChoices?: string[];
  deprecated?: boolean;
}
export interface MethodologyDescriptor {
  id: string;
  displayName: string;
  description: string;
  methodologyVersion: string;
  configurationSchemaVersion: number;
  stateSchemaVersion: number;
  supportedOperations: MethodologyOperation[];
  fields: MethodologyFieldDescriptor[];
  configurationSchemaRef: string;
  stateSchemaRef: string;
  deprecated?: boolean;
}
export interface ProgramPresetDescriptor {
  id: string;
  displayName: string;
  description: string;
  definitionVersion: string;
  scheduleKind: "rotation" | "fixed_weekday";
  frequency: { minimumSessionsPerWeek: number; maximumSessionsPerWeek: number };
  goals: string[];
  deprecated: boolean;
}

export interface DiscoveryRegistry {
  schemaVersion: 1;
  methodologies: MethodologyDescriptor[];
  progressionMethods: MethodologyDescriptor[];
  programStrategies: ProgramStrategyDescriptor[];
  programPresets: ProgramPresetDescriptor[];
  rankingPolicies: SessionRankingPolicy[];
  supportedOperations: string[];
}
export interface ProgramStrategyDescriptor {
  id: string;
  displayName: string;
  description: string;
  strategyVersion: string;
  configurationSchemaVersion: number;
  stateSchemaVersion: number;
  supportedOperations: MethodologyOperation[];
  configurationSchemaRef: string;
  stateSchemaRef?: string;
}
export type MethodologyValidationResult =
  | { schemaVersion: 1; valid: true; issues: [] }
  | { schemaVersion: 1; valid: false; issues: ValidationIssue[] };

export type InitializationErrorCode =
  | "wasm_load_failed"
  | "wasm_compile_failed"
  | "abi_mismatch"
  | "missing_export"
  | "runtime_create_failed";

export class CaudexInitializationError extends Error {
  readonly code: InitializationErrorCode;
  readonly cause?: unknown;

  constructor(code: InitializationErrorCode, message: string, cause?: unknown) {
    super(message);
    this.name = "CaudexInitializationError";
    this.code = code;
    this.cause = cause;
  }
}

export class CaudexRuntimeError extends Error {
  readonly status?: number;

  constructor(message: string, status?: number) {
    super(message);
    this.name = "CaudexRuntimeError";
    this.status = status;
  }
}

export class CaudexTrackingRejectedError extends Error {
  readonly issues: TrackingIssue[];
  constructor(issues: TrackingIssue[]) {
    super(issues[0]?.message ?? "The tracking command was rejected.");
    this.name = "CaudexTrackingRejectedError";
    this.issues = issues;
  }
}

export interface ClockProvider { now(): string }
export interface IdProvider { next(kind: "workout" | "membership" | "set" | "command" | "acceptedRecommendation"): string }
export interface ActiveWorkoutRecord { hostScopeKey: string; athleteId?: string; workoutId: string; snapshot: TrackingSnapshot }
export interface ActiveWorkoutPersistence {
  loadActiveWorkout(hostScopeKey: string, workoutId: string): Promise<ActiveWorkoutRecord | null>;
  saveActiveWorkout(record: ActiveWorkoutRecord, expectedRevision: number | null): Promise<void>;
}
export interface MethodologyStateAcceptancePersistence {
  compareAndSetState(change: {
    key: { hostScopeKey: string; methodologyId: string };
    expectedRevision: string | null;
    methodologyVersion: string;
    nextState: MethodologyState;
    updatedAt: string;
  }): Promise<unknown>;
}

export interface OrchestrationPersistence {
  loadAthleteProfile?(key: { hostScopeKey: string; athleteProfileId: string }): Promise<{ profile: AthleteProfile } | null>;
  loadCatalog(input: { hostScopeKey: string; asOf: string }): Promise<readonly Exercise[]>;
  loadHistory(input: { hostScopeKey: string; through: string }): Promise<{
    workouts: readonly CompletedWorkout[];
    summaries?: JsonValue;
  }>;
  loadState(input: { hostScopeKey: string; methodologyId: string }): Promise<{
    state: MethodologyState;
    revision: string;
  } | null>;
  appendAcceptedRecommendation(record: {
    id: string;
    hostScopeKey: string;
    acceptedAt: string;
    result: RecommendationResult | ProgramRecommendationResult;
  }): Promise<void>;
  appendCompletedWorkout(hostScopeKey: string, workout: CompletedWorkout, timing?: TrackedWorkout["timing"]): Promise<void>;
  loadWorkflowRecovery(hostScopeKey: string, workflowId: string): Promise<WorkflowRecoveryRecord | null>;
  saveWorkflowRecovery(record: WorkflowRecoveryRecord): Promise<void>;
}

export interface WorkflowRecoveryRecord {
  hostScopeKey: string;
  workflowId: string;
  kind: string;
  status: "pending" | "completed";
  idempotencyKey: string;
  payload: JsonValue;
  updatedAt: string;
}

/** UTF-8 byte limits including the import wrapper, execution envelope and result respectively. */
export const portableTransferLimits = Object.freeze({
  maxDocumentBytes: 4_194_304,
  maxRequestBytes: 4_195_328,
  maxResultBytes: 1_048_576,
});

export interface PortableCatalogReference {
  hostScopeKey: string;
  exerciseId: string;
  catalogId?: string;
  catalogVersion?: string;
}
export interface PortableCustomExerciseRecord { hostScopeKey: string; exercise: Exercise }
export interface PortableTemplateRecord { hostScopeKey: string; template: WorkoutTemplateDocument }
export interface PortableAthleteProfileRecord { hostScopeKey: string; profile: AthleteProfile }
export interface PortableProgramDefinitionRecord { hostScopeKey: string; definition: ProgramDefinition }
export interface PortableProgramInstanceRecord {
  hostScopeKey: string;
  instance: ProgramInstance;
  planningState?: ProgramState;
}
export interface PortableProgramOccurrenceRecord { hostScopeKey: string; occurrence: ProgramOccurrenceRecord }
export interface PortableCompletedWorkoutRecord { hostScopeKey: string; workout: CompletedWorkout; timing?: TrackedWorkout["timing"] }
export interface PortableAcceptedRecommendationRecord {
  id: string;
  hostScopeKey: string;
  acceptedAt: string;
  result: RecommendationResult;
}
export interface PortableAcceptedProgramRecommendationRecord {
  id: string;
  hostScopeKey: string;
  acceptedAt: string;
  result: ProgramRecommendationResult;
}
export interface PortableProgressionStateRecord {
  hostScopeKey: string;
  stateId: string;
  progressionId: string;
  progressionVersion: string;
  state: MethodologyState;
  revision: string;
  updatedAt: string;
}
export interface PortableProgramStateRecord {
  hostScopeKey: string;
  programId: string;
  strategyId: string;
  strategyVersion: string;
  state: ProgramStrategyState;
  revision: string;
  updatedAt: string;
}
export interface PortableMethodologyStateRecord {
  hostScopeKey: string;
  methodologyId: string;
  methodologyVersion: string;
  state: MethodologyState;
  revision: string;
  updatedAt: string;
}
export interface PortableDocument {
  schemaVersion: 1;
  exportedAt: string;
  catalogReferences?: PortableCatalogReference[];
  customExercises?: PortableCustomExerciseRecord[];
  templates?: PortableTemplateRecord[];
  athleteProfiles?: PortableAthleteProfileRecord[];
  programDefinitions?: PortableProgramDefinitionRecord[];
  programInstances?: PortableProgramInstanceRecord[];
  programOccurrences?: PortableProgramOccurrenceRecord[];
  activeWorkouts?: ActiveWorkoutRecord[];
  completedWorkouts?: PortableCompletedWorkoutRecord[];
  acceptedRecommendations?: PortableAcceptedRecommendationRecord[];
  acceptedProgramRecommendations?: PortableAcceptedProgramRecommendationRecord[];
  methodologyStates?: PortableMethodologyStateRecord[];
  progressionStates?: PortableProgressionStateRecord[];
  programStates?: PortableProgramStateRecord[];
  workflowRecovery?: WorkflowRecoveryRecord[];
}
export type PortableImportMode = "merge" | "replace";
export type PortableConflictPolicy = "reject" | "keepExisting" | "overwrite";
export interface PortableImportRequest {
  schemaVersion: 1;
  mode: PortableImportMode;
  conflictPolicy: PortableConflictPolicy;
  dryRun?: boolean;
  document: PortableDocument;
}
export interface PortableIssue {
  code: string;
  path: string;
  message: string;
  severity: "warning" | "error";
}
export interface PortableCounts {
  catalogReferences: number;
  customExercises: number;
  templates: number;
  athleteProfiles: number;
  programDefinitions: number;
  programInstances: number;
  programOccurrences: number;
  activeWorkouts: number;
  completedWorkouts: number;
  acceptedRecommendations: number;
  acceptedProgramRecommendations: number;
  methodologyStates: number;
  progressionStates: number;
  programStates: number;
  workflowRecovery: number;
}
export interface PortableImportPlan {
  schemaVersion: 1;
  valid: boolean;
  dryRun: boolean;
  mode: PortableImportMode;
  conflictPolicy: PortableConflictPolicy;
  counts: PortableCounts;
  issues: PortableIssue[];
}
export type PortableExportResult = {
  schemaVersion: 1;
  outcome: { accepted: PortableDocument } | { rejected: PortableIssue[] };
};

export interface CreateCaudexOptions {
  wasm?: WebAssembly.Module | BufferSource;
  wasmUrl?: string | URL;
  fetch?: typeof globalThis.fetch;
  clock?: ClockProvider;
  ids?: IdProvider;
  persistence?: Partial<ActiveWorkoutPersistence & MethodologyStateAcceptancePersistence & OrchestrationPersistence>;
}

export interface ActiveWorkout {
  readonly snapshot: TrackingSnapshot;
  readonly workout: TrackedWorkout;
  pause(): Promise<TrackedWorkout>;
  resume(): Promise<TrackedWorkout>;
  abandon(): Promise<TrackedWorkout>;
  cancel(): Promise<TrackedWorkout>;
  swapExercise(membershipId: string, exerciseId: string): Promise<TrackedWorkout>;
  duplicateSet(membershipId: string, setId: string, newSetId: string, anchor: SetAnchor): Promise<TrackedWorkout>;
  reorderSet(membershipId: string, setId: string, anchor: SetAnchor): Promise<TrackedWorkout>;
  reviseSet(input: { membershipId: string; setId: string; kind: string; targetMetrics?: Metric[]; group?: TrackingGroup }): Promise<TrackedWorkout>;
  annotate(annotations: TrackingAnnotations, membershipId?: string): Promise<TrackedWorkout>;
  completeSet(setId: string, result: SetResult): Promise<TrackedWorkout>;
  completeSet(input: { effort?: TrackingEffort; membershipId: string; setId: string; actual: Metric[]; status?: "completed" | "partial" | "failed" }): Promise<TrackedWorkout>;
  complete(): Promise<CompletedWorkout>;
}

export interface SetResult {
  reps?: number;
  load?: MassMeasurement;
  rpe?: DecimalInput;
  rir?: DecimalInput;
  metrics?: readonly Metric[];
  status?: "completed" | "partial" | "failed";
}

export interface ProgramOptions {
  catalog: readonly Exercise[];
  methodology: MethodologyRef<unknown>;
  hostScopeKey: string;
  athleteProfile?: AthleteProfile;
  history?: RecommendationRequest["history"];
  methodologyState?: MethodologyState;
  methodologyStateRevision?: string | null;
}

export interface RecommendationOptions {
  asOf?: string;
  trainingContext?: TrainingContext;
  alternativeLimit?: number;
  tieBreakSeed?: string;
}

export interface Program {
  recommend(options?: RecommendationOptions): RecommendationResult;
  startWorkout(result: RecommendationResult, options?: { acceptedRecommendationId?: string }): Promise<ActiveWorkout>;
  reloadWorkout(workoutId: string): Promise<ActiveWorkout | null>;
  /** Replaces the host-authoritative history used by subsequent calls. */
  replaceHistory(history: RecommendationRequest["history"]): void;
  /** Adds or replaces one completed workout in the retained history snapshot. */
  appendCompletedWorkout(workout: CompletedWorkout): void;
  evaluate(completedWorkout: CompletedWorkout, options?: { asOf?: string; history?: EvaluationRequest["history"] }): EvaluationResult;
  acceptState(evaluation: EvaluationResult): Promise<unknown>;
}

/** Fixed-point credit units: one millionth of a set-equivalent. */
export type VolumeUnits = number;
export type VolumePolicyMode = "role_credit" | "catalog_weight" | "direct_only";
export interface VolumeCreditPolicy {
  id?: string;
  version?: number;
  mode?: VolumePolicyMode;
  primaryCredit?: VolumeUnits;
  secondaryCredit?: VolumeUnits;
  stabilizerCredit?: VolumeUnits;
  customCredit?: VolumeUnits;
  countPartial?: boolean;
  countFailed?: boolean;
  qualifyingSetKinds?: string[];
  maximumCreditPerMusclePerSet?: VolumeUnits;
}
export type VolumeScope =
  | { allHistory: {} }
  | { interval: { from: string; through: string } }
  | { programWindow: { instanceId: string; blockId: string; microcycleIndex: number } };
export interface VolumeTargetSource { kind: "program_template" | "program_strategy" | "block" | "athlete_override" | "temporary_adjustment"; id: string; version?: number }
export interface VolumeTarget {
  muscleId: string;
  minimum?: VolumeUnits;
  preferredMinimum?: VolumeUnits;
  preferredMaximum?: VolumeUnits;
  hardCap?: VolumeUnits;
  desiredExposures?: number;
  priorityWeight?: number;
  source: VolumeTargetSource;
}
export interface PrescribedVolumeSet { id?: string; kind: string }
export interface PrescribedVolumeExercise { exerciseId: string; sets: PrescribedVolumeSet[] }
export interface PrescribedVolumeWorkout { id: string; scheduledAt: string; exercises: PrescribedVolumeExercise[] }
export interface VolumeCalculateRequest {
  schemaVersion?: 1;
  catalog: Exercise[];
  history?: { workouts?: CompletedWorkout[]; summaries?: JsonValue };
  prescribedWorkouts?: PrescribedVolumeWorkout[];
  targets?: VolumeTarget[];
  policy?: VolumeCreditPolicy;
  scope?: VolumeScope;
}
export interface VolumeProposedWork { exerciseId: string; setCount: number; kind?: string }
export interface VolumeEstimateRequest {
  schemaVersion?: 1;
  catalog: Exercise[];
  work: VolumeProposedWork[];
  policy?: VolumeCreditPolicy;
}
export interface VolumeContribution { phase: "prescribed" | "completed"; muscleId: string; workoutId: string; exerciseId: string; setId?: string; role: MuscleContribution["role"]; credit: VolumeUnits }
export type VolumeStatus = "no_target" | "below_minimum" | "below_preferred" | "within_preferred" | "above_preferred" | "within_limits" | "at_hard_cap" | "above_hard_cap";
export interface VolumeRemaining { required: VolumeUnits | null; preferred: VolumeUnits | null; maximumAdditional: VolumeUnits | null }
export interface MuscleVolumeObservation {
  muscleId: string; prescribedRawSets: number; completedRawSets: number; directRawSets: number; indirectRawSets: number;
  prescribedCredit: VolumeUnits; completedCredit: VolumeUnits; prescribedExposureCount: number; exposureCount: number;
  remainingExposures: number | null; lastExposure?: string; target?: VolumeTarget; remaining: VolumeRemaining; excessAbovePreferred: VolumeUnits; status: VolumeStatus;
}
export interface MuscleVolumeState { policyId: string; policyVersion: number; scope: VolumeScope; muscles: MuscleVolumeObservation[]; contributions: VolumeContribution[] }
export interface VolumeEstimateImpact { policyId: string; policyVersion: number; muscles: Array<{ muscleId: string; rawSets: number; credit: VolumeUnits }> }

export interface RuntimeFacade {
  recommend(request: RecommendationRequest): RecommendationResult;
  resolveTrainingContext(request: TrainingContextRequest): TrainingContextResult;
  rankExercises(request: ExerciseSelectionRequest): ExerciseSelectionResult;
  findSubstitutes(request: ExerciseSubstitutionRequest): ExerciseSelectionResult;
  composeSession(request: CompositionRequest): CompositionResult;
  evaluate(request: EvaluationRequest): EvaluationResult;
  recommendProgram(request: ProgramRecommendationRequest): ProgramRecommendationResult;
  evaluateProgram(request: ProgramEvaluationRequest): ProgramEvaluationResult;
  applyTrackingCommand(request: TrackingCommandRequest): TrackingCommandResult;
  applyTrackingBatch(request: TrackingBatchRequest): TrackingBatchResult;
  instantiateRecommendation(request: RecommendationInstantiationRequest): InstantiationResult;
  instantiateTemplate(request: TemplateInstantiationRequest): InstantiationResult;
  completeForEvaluation(request: CompletionConversionRequest): CompletionConversionResult;
  calculateVolume(request: VolumeCalculateRequest): MuscleVolumeState;
  estimateVolume(request: VolumeEstimateRequest): VolumeEstimateImpact;
  validateProgramDefinition(request: AdaptiveCanonicalProgramDefinitionValidationRequest): AdaptiveCanonicalProgramDefinitionValidationResult;
  /** Instantiate a caudex.declarative program, returning its pinned document and initial cursor. */
  instantiateProgram(request: AdaptiveCanonicalProgramInstantiationRequest): AdaptiveProgramsCompilerSaved;
  instantiateClassicProgram(request: AdaptiveCanonicalProgramInstantiationRequest): AdaptiveCanonicalProgramInstantiationResult;
  validateProgramSnapshot(request: AdaptiveCanonicalProgramSnapshotRequest): AdaptiveCanonicalProgramSnapshotResult;
  resolvePlannedSession(request: AdaptiveCanonicalProgramResolutionRequest): AdaptiveCanonicalPlannedSessionIntentDocument;
  proposeProgramAdvancement(request: AdaptiveCanonicalProgramAdvancementRequest): AdaptiveCanonicalProgramStateProposalDocument;
  acceptProgramAdvancement(request: AdaptiveCanonicalProgramAcceptanceRequest): AdaptiveCanonicalProgramPlanningState;
  programVisit(request: AdaptiveProgramsVisitRequest): AdaptiveProgramsVisitResponse;
  prepareProgram(request: AdaptiveProgramsCompilerPrepare): AdaptiveProgramsCompilerPrepared;
  adaptVolume<Op extends AdaptiveRequestOperation>(request: Omit<AdaptiveRequest, "operation"> & { operation: Op }): AdaptiveResponseFor<Op>;
  reviewPlateaus(request: AdaptiveProgramsPlateausRequest): AdaptivePlateauReview;
  reviewPreferences(request: PreferenceReviewRequest): PreferenceReviewResult;
}

export interface WorkflowFacade {
  recommend(request: RecommendationRequest): RecommendationResult;
  recommendFromPersistence(input: Omit<RecommendationRequest, "catalog" | "history" | "methodologyState" | "athleteProfile"> & {
    hostScopeKey: string; athleteProfileId?: string;
  }): Promise<RecommendationResult>;
  startRecommendation(result: RecommendationResult, input: {
    catalog: Exercise[]; scope: { hostScopeKey: string; athleteId?: string };
    acceptedRecommendationId?: string; methodologyStateRevision?: string; methodologyStateFingerprint?: string;
  }): Promise<ActiveWorkout>;
  startTemplate(template: WorkoutTemplateDocument, input: {
    catalog: Exercise[]; scope: { hostScopeKey: string; athleteId?: string };
  }): Promise<ActiveWorkout>;
  reloadActiveWorkout(input: { hostScopeKey: string; workoutId: string; catalog: Exercise[] }): Promise<ActiveWorkout | null>;
  evaluateCompletion(request: EvaluationRequest): EvaluationResult;
  evaluateCompletionFromPersistence(input: Omit<EvaluationRequest, "catalog" | "history" | "methodologyState"> & {
    hostScopeKey: string;
  }): Promise<EvaluationResult>;
  acceptProposedState(evaluation: EvaluationResult, input: { hostScopeKey: string; expectedRevision: string | null }): Promise<unknown>;
}

export interface Caudex {
  /** Direct deterministic operations over complete canonical request snapshots. */
  readonly runtime: RuntimeFacade;
  /** Binds stable host context while constructing complete requests for every engine call. */
  createProgram(options: ProgramOptions): Program;
  recommendSession(request: RecommendationRequest): RecommendationResult;
  resolveTrainingContext(request: TrainingContextRequest): TrainingContextResult;
  rankExercises(request: ExerciseSelectionRequest): ExerciseSelectionResult;
  findSubstitutes(request: ExerciseSubstitutionRequest): ExerciseSelectionResult;
  composeSession(request: CompositionRequest): CompositionResult;
  startComposedWorkout(result: CompositionResult, input: { catalog: Exercise[]; scope: { hostScopeKey: string; athleteId?: string }; acceptedRecommendationId?: string }): Promise<ActiveWorkout>;
  evaluatePerformance(request: EvaluationRequest): EvaluationResult;
  recommendProgram(request: ProgramRecommendationRequest): ProgramRecommendationResult;
  evaluateProgram(request: ProgramEvaluationRequest): ProgramEvaluationResult;
  startProgramWorkout(result: ProgramRecommendationResult, input: { catalog: Exercise[]; scope: { hostScopeKey: string; athleteId?: string }; acceptedRecommendationId?: string }): Promise<ActiveWorkout>;
  applyTrackingCommand(request: TrackingCommandRequest): TrackingCommandResult;
  applyTrackingBatch(request: TrackingBatchRequest): TrackingBatchResult;
  instantiateRecommendation(request: RecommendationInstantiationRequest): InstantiationResult;
  instantiateTemplate(request: TemplateInstantiationRequest): InstantiationResult;
  completeForEvaluation(request: CompletionConversionRequest): CompletionConversionResult;
  calculateVolume(request: VolumeCalculateRequest): MuscleVolumeState;
  estimateVolume(request: VolumeEstimateRequest): VolumeEstimateImpact;
  validateProgramDefinition(request: AdaptiveCanonicalProgramDefinitionValidationRequest): AdaptiveCanonicalProgramDefinitionValidationResult;
  /** Instantiate a caudex.declarative program, returning its pinned document and initial cursor. */
  instantiateProgram(request: AdaptiveCanonicalProgramInstantiationRequest): AdaptiveProgramsCompilerSaved;
  instantiateClassicProgram(request: AdaptiveCanonicalProgramInstantiationRequest): AdaptiveCanonicalProgramInstantiationResult;
  validateProgramSnapshot(request: AdaptiveCanonicalProgramSnapshotRequest): AdaptiveCanonicalProgramSnapshotResult;
  resolvePlannedSession(request: AdaptiveCanonicalProgramResolutionRequest): AdaptiveCanonicalPlannedSessionIntentDocument;
  proposeProgramAdvancement(request: AdaptiveCanonicalProgramAdvancementRequest): AdaptiveCanonicalProgramStateProposalDocument;
  acceptProgramAdvancement(request: AdaptiveCanonicalProgramAcceptanceRequest): AdaptiveCanonicalProgramPlanningState;
  programVisit(request: AdaptiveProgramsVisitRequest): AdaptiveProgramsVisitResponse;
  prepareProgram(request: AdaptiveProgramsCompilerPrepare): AdaptiveProgramsCompilerPrepared;
  adaptVolume<Op extends AdaptiveRequestOperation>(request: Omit<AdaptiveRequest, "operation"> & { operation: Op }): AdaptiveResponseFor<Op>;
  reviewPlateaus(request: AdaptiveProgramsPlateausRequest): AdaptivePlateauReview;
  reviewPreferences(request: PreferenceReviewRequest): PreferenceReviewResult;
  listMethodologies(): DiscoveryRegistry;
  describeMethodology(id: string): MethodologyDescriptor;
  listCapabilities(): DiscoveryRegistry;
  validateMethodologyConfiguration(input: { methodologyId: string; configurationSchemaVersion: number; config: JsonValue }): MethodologyValidationResult;
  validateMethodologyState(input: { methodologyId: string; configurationSchemaVersion: number; config: JsonValue; state: MethodologyState }): MethodologyValidationResult;
  exportPortable(document: PortableDocument): PortableExportResult;
  validatePortableImport(request: PortableImportRequest): PortableImportPlan;
  readonly workflows: WorkflowFacade;
  dispose(): void;
}

const STATUS_INVALID_REQUEST = 3;
const STATUS_UNSUPPORTED_VERSION = 4;
const STATUS_UNSUPPORTED_METHODOLOGY = 5;
const STATUS_OUTPUT_LIMIT_REACHED = 6;
const STATUS_INSUFFICIENT_OUTPUT = 7;
const STATUS_INPUT_LIMIT_REACHED = 8;

function boundaryError(operation: string, status: number): CaudexRuntimeError {
  if (operation === "exportPortable" || operation === "validatePortableImport") {
    const { maxDocumentBytes, maxRequestBytes, maxResultBytes } = portableTransferLimits;
    if (status === STATUS_INPUT_LIMIT_REACHED) {
      return new CaudexRuntimeError(
        `The ${operation} input exceeds the ${maxDocumentBytes}-byte payload or ` +
        `${maxRequestBytes}-byte request limit.`, status,
      );
    }
    if (status === STATUS_OUTPUT_LIMIT_REACHED) {
      return new CaudexRuntimeError(
        `The ${operation} result exceeds the ${maxResultBytes}-byte limit. Keep the original.`,
        status,
      );
    }
  }
  return new CaudexRuntimeError(
    `The canonical ${operation} request was rejected by the runtime boundary.`, status,
  );
}

export async function createCaudex(
  options: CreateCaudexOptions = {},
): Promise<Caudex> {
  const { exports, runtime } = await initializeWasm(
    options,
    (code, message, cause) => new CaudexInitializationError(code, message, cause),
  );
  return createFacade(exports, runtime, options);
}

// Accepted state is replayed verbatim. Never silently round a revision, credit, or ID.
function checkInteger(operation: string, value: unknown): unknown {
  if (typeof value === "number" && !Number.isSafeInteger(value)) {
    throw new CaudexRuntimeError(`${operation} requires safe integer numbers.`, STATUS_INVALID_REQUEST);
  }
  return value;
}

function createFacade(exports: WasmExports, runtime: number, options: CreateCaudexOptions): Caudex {
  let disposed = false;
  const clock = options.clock ?? { now: () => new Date().toISOString() };
  const ids = options.ids ?? { next: (kind: string) => `${kind}-${secureRandomId()}` };
  const persistence = options.persistence;
  const volatileActiveWorkouts = new Map<string, ActiveWorkoutRecord>();
  const execute = <Request, Result>(
    request: Request,
    operation: "recommend" | "evaluate" | "recommendProgram" | "evaluateProgram" | "composeSession" | "resolveTrainingContext" | "rankExercises" | "findSubstitutes" | "validateProgramDefinition" | "instantiateProgram" | "prepareProgram" | "validateProgramSnapshot" | "acceptProgramAdvancement" | "programVisit" | "resolvePlannedSession" | "proposeProgramAdvancement" | "applyTrackingCommand" | "applyTrackingBatch" | "instantiateRecommendation" | "instantiateTemplate" | "completeForEvaluation" | "calculateVolume" | "estimateVolume" | "adaptVolume" | "reviewPreferences" | "listMethodologies" | "describeMethodology" | "validateMethodologyConfig" | "validateMethodologyState" | "listCapabilities" | "exportPortable" | "validatePortableImport",
  ): Result => {
    if (disposed) {
      throw new CaudexRuntimeError("The Caudex runtime has been disposed.");
    }
    const programmingResult = operation === "recommend" || operation === "evaluate" ||
      operation === "recommendProgram" || operation === "evaluateProgram";
    if (request === null || typeof request !== "object" || Array.isArray(request)) {
      return statusResult(operation, request, STATUS_INVALID_REQUEST) as Result;
    }
    // Missing assignments cannot be decoded into the required Zig slot shape.
    if (operation === "recommendProgram") {
      const slots = (request as Partial<ProgramRecommendationRequest>).program?.exercises;
      const missing = Array.isArray(slots) ? slots.findIndex(slot => !slot?.progression?.methodology) : -1;
      if (missing >= 0) return statusResult(operation, request, STATUS_INVALID_REQUEST, {
        code: "progression.assignment_missing", path: `/program/exercises/${missing}/progression`,
        severity: "error", message: "Every exercise slot requires a progression assignment.",
      }) as Result;
    }
    let requestBytes: Uint8Array;
    const numberContext = operation === "adaptVolume" ? "Adaptive volume"
      : operation === "reviewPreferences" ? "Preference review"
      : operation === "validateProgramDefinition" || operation === "instantiateProgram" || operation === "prepareProgram"
      ? "Program authoring" : operation;
    const validateNumber = (_key: string, value: unknown) => checkInteger(numberContext, value);
    try {
      const envelope = {
        schemaVersion: 1, operation, payload: request,
        diagnostics: programmingResult || undefined,
      };
      requestBytes = new TextEncoder().encode(JSON.stringify(envelope, validateNumber));
    } catch (cause) {
      if (cause instanceof CaudexRuntimeError) throw cause;
      if (programmingResult || operation === "composeSession") {
        return statusResult(operation, request, STATUS_INVALID_REQUEST) as Result;
      }
      throw new CaudexRuntimeError(`The ${operation} request is not JSON serializable.`, STATUS_INVALID_REQUEST);
    }

    if ((operation === "exportPortable" || operation === "validatePortableImport") &&
        requestBytes.length > portableTransferLimits.maxRequestBytes) {
      throw boundaryError(operation, STATUS_INPUT_LIMIT_REACHED);
    }
    const requestPointer = exports.caudex_wasm_alloc(requestBytes.length);
    const requiredPointer = exports.caudex_wasm_alloc(4);
    if (requestPointer === 0 || requiredPointer === 0) {
      if (requiredPointer !== 0) exports.caudex_wasm_free(requiredPointer, 4);
      if (requestPointer !== 0) {
        exports.caudex_wasm_free(requestPointer, requestBytes.length);
      }
      throw new CaudexRuntimeError("WebAssembly request allocation failed.");
    }
    try {
      new Uint8Array(
        exports.memory.buffer,
        requestPointer,
        requestBytes.length,
      ).set(requestBytes);
      new Uint8Array(exports.memory.buffer, requiredPointer, 4).fill(0);
      const sizingStatus = exports.caudex_runtime_execute(
        runtime,
        requestPointer,
        requestBytes.length,
        0,
        0,
        requiredPointer,
      );
      if (sizingStatus !== STATUS_INSUFFICIENT_OUTPUT) {
        return statusResult(operation, request, sizingStatus) as Result;
      }
      const resultLength = new DataView(exports.memory.buffer).getUint32(requiredPointer, true);
      const resultPointer = exports.caudex_wasm_alloc(resultLength);
      if (resultPointer === 0) throw new CaudexRuntimeError("WebAssembly result allocation failed.");
      const status = exports.caudex_runtime_execute(runtime, requestPointer, requestBytes.length, resultPointer, resultLength, requiredPointer);
      if (status !== 0) {
        exports.caudex_wasm_free(resultPointer, resultLength);
        return statusResult(operation, request, status) as Result;
      }
      const resultBytes = new Uint8Array(
        exports.memory.buffer,
        resultPointer,
        resultLength,
      );
      try {
        return JSON.parse(new TextDecoder().decode(resultBytes), validateNumber) as Result;
      } finally {
        exports.caudex_wasm_free(resultPointer, resultLength);
      }
    } catch (cause) {
      if (cause instanceof CaudexRuntimeError) throw cause;
      throw new CaudexRuntimeError(
        "The WebAssembly runtime returned an unreadable result.",
      );
    } finally {
      exports.caudex_wasm_free(requiredPointer, 4);
      exports.caudex_wasm_free(requestPointer, requestBytes.length);
    }
  };
  const persistSnapshot = async (hostScopeKey: string, workoutId: string, snapshot: TrackingSnapshot, expectedRevision: number | null): Promise<void> => {
    const record = { hostScopeKey, workoutId, snapshot };
    if (persistence?.saveActiveWorkout) {
      await persistence.saveActiveWorkout(record, expectedRevision);
    }
    volatileActiveWorkouts.set(`${hostScopeKey}/${workoutId}`, structuredClone(record));
  };
  const activeWorkout = (snapshot: TrackingSnapshot, workoutId: string, catalog: Exercise[]): ActiveWorkout =>
    createActiveWorkout(snapshot, workoutId, catalog, {
      clock,
      ids,
      persistence,
      applyTracking: (current, command) => execute(
        { schemaVersion: 1, snapshot: current, command },
        "applyTrackingCommand",
      ),
      convertCompletion: (workout, workoutCatalog) => execute(
        { schemaVersion: 1, workout, catalog: workoutCatalog },
        "completeForEvaluation",
      ),
      persistSnapshot,
      runtimeError: (message) => new CaudexRuntimeError(message),
      trackingRejected: (issues) => new CaudexTrackingRejectedError(issues),
    });
  const runtimeFacade: RuntimeFacade = {
    recommend: (request) => execute(request, "recommend"),
    resolveTrainingContext: (request) =>
      execute({ schemaVersion: 1, ...request }, "resolveTrainingContext"),
    rankExercises: (request) => execute<ExerciseSelectionRequest, ExerciseSelectionResult>(request, "rankExercises"),
    findSubstitutes: (request) => execute<ExerciseSubstitutionRequest, ExerciseSelectionResult>(request, "findSubstitutes"),
    composeSession: (request) => execute<CompositionRequest, CompositionResult>(request, "composeSession"),
    evaluate: (request) => execute(request, "evaluate"),
    recommendProgram: (request) => execute(request, "recommendProgram"),
    evaluateProgram: (request) => execute(request, "evaluateProgram"),
    applyTrackingCommand: (request) => execute(request, "applyTrackingCommand"),
    applyTrackingBatch: (request) => execute(request, "applyTrackingBatch"),
    instantiateRecommendation: (request) => execute(request, "instantiateRecommendation"),
    instantiateTemplate: (request) => execute(request, "instantiateTemplate"),
    completeForEvaluation: (request) => execute(request, "completeForEvaluation"),
    calculateVolume: (request) => execute<VolumeCalculateRequest, MuscleVolumeState>(request, "calculateVolume"),
    reviewPreferences: (request) => execute<PreferenceReviewRequest, PreferenceReviewResult>(request, "reviewPreferences"),
    validateProgramDefinition: (request) => execute(request, "validateProgramDefinition"),
    instantiateProgram(request) {
      // Fixed-session instantiation has a different result contract on the C wire.
      if (request.definition?.strategy?.id !== "caudex.declarative") {
        throw new CaudexRuntimeError("Expected a caudex.declarative program definition.", STATUS_INVALID_REQUEST);
      }
      return execute(request, "instantiateProgram");
    },
    instantiateClassicProgram(request) {
      if (request.definition?.strategy?.id !== "caudex.fixed-session") {
        throw new CaudexRuntimeError("Expected a caudex.fixed-session program definition.", STATUS_INVALID_REQUEST);
      }
      return execute(request, "instantiateProgram");
    },
    validateProgramSnapshot: (request) => execute(request, "validateProgramSnapshot"),
    resolvePlannedSession: (request) => execute(request, "resolvePlannedSession"),
    proposeProgramAdvancement: (request) => execute(request, "proposeProgramAdvancement"),
    acceptProgramAdvancement: (request) => execute(request, "acceptProgramAdvancement"),
    programVisit: (request) => execute(request, "programVisit"),
    prepareProgram: (request) => execute(request, "prepareProgram"),
    adaptVolume: <Op extends AdaptiveRequestOperation>(request: Omit<AdaptiveRequest, "operation"> & { operation: Op }) =>
      execute<AdaptiveRequest, AdaptiveResponseFor<Op>>(request, "adaptVolume"),
    reviewPlateaus(request) {
      const { result } = runtimeFacade.adaptVolume({ version: 1, operation: { plateau_review: request } });
      if ("plateau_review" in result) return result.plateau_review;
      if ("invalid" in result) throw new CaudexRuntimeError("Invalid plateau review: " + result.invalid, STATUS_INVALID_REQUEST);
      throw new CaudexRuntimeError("Unexpected plateau review response.");
    },
    estimateVolume: (request) => execute<VolumeEstimateRequest, VolumeEstimateImpact>(request, "estimateVolume"),
  };
  const facade: Caudex = {
    runtime: runtimeFacade,
    createProgram(programOptions) {
      return createProgramFacade(programOptions, {
        clock,
        runtime: runtimeFacade,
        workflows: facade.workflows,
        hasStatePersistence: Boolean(persistence?.compareAndSetState),
        runtimeError: (message) => new CaudexRuntimeError(message),
      });
    },
    recommendSession(request) {
      return execute<RecommendationRequest, RecommendationResult>(
        request,
        "recommend",
      );
    },
    resolveTrainingContext: runtimeFacade.resolveTrainingContext,
    rankExercises(request) {
      return execute<ExerciseSelectionRequest, ExerciseSelectionResult>(request, "rankExercises");
    },
    findSubstitutes(request) {
      return execute<ExerciseSubstitutionRequest, ExerciseSelectionResult>(request, "findSubstitutes");
    },
    composeSession(request) {
      return execute<CompositionRequest, CompositionResult>(request, "composeSession");
    },
    startComposedWorkout(result, input) {
      const composed = "successful" in result ? result.successful
        : "constrained" in result ? result.constrained
        : null;
      if (!composed) throw new CaudexRuntimeError("A successful or constrained composition is required.");
      return facade.workflows.startRecommendation({
        ok: true,
        recommendation: composed.recommendation,
        explanations: composed.explanations,
        metadata: {
          engineVersion: composed.metadata.engineVersion,
          schemaVersion: composed.metadata.schemaVersion,
          methodology: {
            id: composed.metadata.composer.id,
            version: composed.metadata.composer.version,
            configVersion: composed.metadata.composer.configVersion,
          },
          inputFingerprint: composed.metadata.inputFingerprint,
          resultFingerprint: composed.metadata.resultFingerprint,
        },
      }, input);
    },
    evaluatePerformance(request) {
      return execute<EvaluationRequest, EvaluationResult>(
        request,
        "evaluate",
      );
    },
    recommendProgram(request) {
      return execute<ProgramRecommendationRequest, ProgramRecommendationResult>(request, "recommendProgram");
    },
    evaluateProgram(request) {
      return execute<ProgramEvaluationRequest, ProgramEvaluationResult>(request, "evaluateProgram");
    },
    async startProgramWorkout(result, input) {
      if (!result.ok) throw new CaudexRuntimeError("A rejected program recommendation cannot start a workout.");
      const acceptedRecommendationId = input.acceptedRecommendationId ?? ids.next("acceptedRecommendation");
      const membershipIds = result.recommendation.exercises.map(() => ids.next("membership"));
      const setIds = result.recommendation.exercises.flatMap((exercise) => exercise.sets.map(() => ids.next("set")));
      const compatibilityResult: RecommendationResult = {
        ok: true,
        recommendation: result.recommendation,
        explanations: result.explanations,
        warnings: result.warnings,
        metadata: {
          engineVersion: result.metadata.engineVersion,
          schemaVersion: result.metadata.schemaVersion,
          methodology: result.metadata.programStrategy,
          inputFingerprint: result.metadata.inputFingerprint,
          resultFingerprint: result.metadata.resultFingerprint,
        },
      };
      const instantiated = execute<RecommendationInstantiationRequest, InstantiationResult>({
        schemaVersion: 1, recommendationResult: compatibilityResult, catalog: input.catalog, scope: input.scope,
        ids: { workoutId: ids.next("workout"), membershipIds, setIds },
        createdAt: clock.now(), acceptedRecommendationId,
      }, "instantiateRecommendation");
      if ("rejected" in instantiated.outcome) throw new CaudexTrackingRejectedError(instantiated.outcome.rejected);
      const snapshot: TrackingSnapshot = { workouts: [instantiated.outcome.accepted], startReceipts: [], exerciseCatalog: input.catalog.map((exercise) => ({ exerciseId: exercise.id, availability: "active" })) };
      await persistence?.appendAcceptedRecommendation?.({ id: acceptedRecommendationId, hostScopeKey: input.scope.hostScopeKey, acceptedAt: instantiated.outcome.accepted.startedAt, result });
      await persistSnapshot(input.scope.hostScopeKey, instantiated.outcome.accepted.id, snapshot, null);
      return activeWorkout(snapshot, instantiated.outcome.accepted.id, input.catalog);
    },
    applyTrackingCommand(request) {
      return execute<TrackingCommandRequest, TrackingCommandResult>(request, "applyTrackingCommand");
    },
    applyTrackingBatch(request) {
      return execute<TrackingBatchRequest, TrackingBatchResult>(request, "applyTrackingBatch");
    },
    instantiateRecommendation(request) {
      return execute<RecommendationInstantiationRequest, InstantiationResult>(request, "instantiateRecommendation");
    },
    instantiateTemplate(request) {
      return execute<TemplateInstantiationRequest, InstantiationResult>(request, "instantiateTemplate");
    },
    completeForEvaluation(request) {
      return execute<CompletionConversionRequest, CompletionConversionResult>(request, "completeForEvaluation");
    },
    calculateVolume(request) {
      return execute<VolumeCalculateRequest, MuscleVolumeState>(request, "calculateVolume");
    },
    validateProgramDefinition: runtimeFacade.validateProgramDefinition,
    instantiateProgram: runtimeFacade.instantiateProgram,
    instantiateClassicProgram: runtimeFacade.instantiateClassicProgram,
    validateProgramSnapshot: runtimeFacade.validateProgramSnapshot,
    resolvePlannedSession: runtimeFacade.resolvePlannedSession,
    proposeProgramAdvancement: runtimeFacade.proposeProgramAdvancement,
    acceptProgramAdvancement: runtimeFacade.acceptProgramAdvancement,
    programVisit: runtimeFacade.programVisit,
    prepareProgram: runtimeFacade.prepareProgram,
    adaptVolume: runtimeFacade.adaptVolume,
    reviewPlateaus: runtimeFacade.reviewPlateaus,
    reviewPreferences: runtimeFacade.reviewPreferences,
    estimateVolume(request) {
      return execute<VolumeEstimateRequest, VolumeEstimateImpact>(request, "estimateVolume");
    },
    listMethodologies() {
      return execute<{ schemaVersion: 1 }, DiscoveryRegistry>({ schemaVersion: 1 }, "listMethodologies");
    },
    describeMethodology(id) {
      const result = execute<{ schemaVersion: 1; id: string }, { schemaVersion: 1; methodology: MethodologyDescriptor }>({ schemaVersion: 1, id }, "describeMethodology");
      return result.methodology;
    },
    listCapabilities() {
      return execute<{ schemaVersion: 1 }, DiscoveryRegistry>({ schemaVersion: 1 }, "listCapabilities");
    },
    validateMethodologyConfiguration(input) {
      return execute<typeof input & { schemaVersion: 1 }, MethodologyValidationResult>({ schemaVersion: 1, ...input }, "validateMethodologyConfig");
    },
    validateMethodologyState(input) {
      return execute<typeof input & { schemaVersion: 1 }, MethodologyValidationResult>({ schemaVersion: 1, ...input }, "validateMethodologyState");
    },
    exportPortable(document) {
      return execute<PortableDocument, PortableExportResult>(document, "exportPortable");
    },
    validatePortableImport(request) {
      return execute<PortableImportRequest, PortableImportPlan>(request, "validatePortableImport");
    },
    workflows: {
      recommend(request) {
        return execute<RecommendationRequest, RecommendationResult>(request, "recommend");
      },
      async recommendFromPersistence(input) {
        if (!persistence?.loadCatalog || !persistence.loadHistory) {
          throw new CaudexRuntimeError("Catalog and history persistence capabilities are required.");
        }
        if (input.athleteProfileId && !persistence.loadAthleteProfile) throw new CaudexRuntimeError("Athlete-profile persistence is required when athleteProfileId is supplied.");
        const [catalog, history, stateRecord, profileRecord] = await Promise.all([
          persistence.loadCatalog({ hostScopeKey: input.hostScopeKey, asOf: input.asOf }),
          persistence.loadHistory({ hostScopeKey: input.hostScopeKey, through: input.asOf }),
          persistence.loadState?.({
            hostScopeKey: input.hostScopeKey,
            methodologyId: input.methodology.id,
          }) ?? Promise.resolve(null),
          input.athleteProfileId ? persistence.loadAthleteProfile?.({ hostScopeKey: input.hostScopeKey, athleteProfileId: input.athleteProfileId }) : Promise.resolve(null),
        ]);
        const { hostScopeKey: _, athleteProfileId: __, ...request } = input;
        return execute<RecommendationRequest, RecommendationResult>({
          ...request,
          catalog: [...catalog],
          history: { ...history, workouts: [...(history.workouts ?? [])] },
          methodologyState: stateRecord?.state,
          ...(input.athleteProfileId ? { athleteProfile: profileRecord?.profile } : {}),
        }, "recommend");
      },
      async startRecommendation(result, input) {
        const acceptedRecommendationId = input.acceptedRecommendationId ?? ids.next("acceptedRecommendation");
        const workflowId = `recommendation:${acceptedRecommendationId}`;
        const existing = await persistence?.loadWorkflowRecovery?.(input.scope.hostScopeKey, workflowId);
        if (existing) {
          const recovered = parseInstantiationRecovery(existing);
          if (existing.status === "pending") {
            await persistence?.appendAcceptedRecommendation?.({
              id: acceptedRecommendationId,
              hostScopeKey: input.scope.hostScopeKey,
              acceptedAt: recovered.workout.startedAt,
              result,
            });
            await persistSnapshot(input.scope.hostScopeKey, recovered.workout.id, recovered.snapshot, null);
            await persistence?.saveWorkflowRecovery?.({ ...existing, status: "completed", updatedAt: clock.now() });
          }
          return activeWorkout(recovered.snapshot, recovered.workout.id, input.catalog);
        }
        const recommendation = result.recommendation;
        const membershipIds = recommendation?.exercises.map(() => ids.next("membership")) ?? [];
        const setIds = recommendation?.exercises.flatMap((exercise) => exercise.sets.map(() => ids.next("set"))) ?? [];
        const instantiated = execute<RecommendationInstantiationRequest, InstantiationResult>({
          schemaVersion: 1,
          recommendationResult: result,
          catalog: input.catalog,
          scope: input.scope,
          ids: { workoutId: ids.next("workout"), membershipIds, setIds },
          createdAt: clock.now(),
          acceptedRecommendationId,
          methodologyStateRevision: input.methodologyStateRevision,
          methodologyStateFingerprint: input.methodologyStateFingerprint,
        }, "instantiateRecommendation");
        if ("rejected" in instantiated.outcome) throw new CaudexTrackingRejectedError(instantiated.outcome.rejected);
        const snapshot: TrackingSnapshot = {
          workouts: [instantiated.outcome.accepted],
          startReceipts: [],
          exerciseCatalog: input.catalog.map((exercise) => ({ exerciseId: exercise.id, availability: "active" })),
        };
        const recovery: WorkflowRecoveryRecord = {
          hostScopeKey: input.scope.hostScopeKey,
          workflowId,
          kind: "recommendation_instantiation",
          status: "pending",
          idempotencyKey: acceptedRecommendationId,
          payload: { workout: instantiated.outcome.accepted, snapshot } as unknown as JsonValue,
          updatedAt: clock.now(),
        };
        await persistence?.saveWorkflowRecovery?.(recovery);
        await persistence?.appendAcceptedRecommendation?.({
          id: acceptedRecommendationId,
          hostScopeKey: input.scope.hostScopeKey,
          acceptedAt: instantiated.outcome.accepted.startedAt,
          result,
        });
        await persistSnapshot(input.scope.hostScopeKey, instantiated.outcome.accepted.id, snapshot, null);
        await persistence?.saveWorkflowRecovery?.({ ...recovery, status: "completed", updatedAt: clock.now() });
        return activeWorkout(snapshot, instantiated.outcome.accepted.id, input.catalog);
      },
      async startTemplate(template, input) {
        const membershipIds = template.exercises.map(() => ids.next("membership"));
        const setIds = template.exercises.flatMap((exercise) => (exercise.sets ?? []).map(() => ids.next("set")));
        const instantiated = execute<TemplateInstantiationRequest, InstantiationResult>({
          schemaVersion: 1,
          template,
          catalog: input.catalog,
          scope: input.scope,
          ids: { workoutId: ids.next("workout"), membershipIds, setIds },
          createdAt: clock.now(),
        }, "instantiateTemplate");
        if ("rejected" in instantiated.outcome) throw new CaudexTrackingRejectedError(instantiated.outcome.rejected);
        const snapshot: TrackingSnapshot = {
          workouts: [instantiated.outcome.accepted],
          startReceipts: [],
          exerciseCatalog: input.catalog.map((exercise) => ({ exerciseId: exercise.id, availability: "active" })),
        };
        await persistSnapshot(input.scope.hostScopeKey, instantiated.outcome.accepted.id, snapshot, null);
        return activeWorkout(snapshot, instantiated.outcome.accepted.id, input.catalog);
      },
      async reloadActiveWorkout(input) {
        const record = persistence?.loadActiveWorkout
          ? await persistence.loadActiveWorkout(input.hostScopeKey, input.workoutId)
          : volatileActiveWorkouts.get(`${input.hostScopeKey}/${input.workoutId}`) ?? null;
        return record ? activeWorkout(record.snapshot, record.workoutId, input.catalog) : null;
      },
      evaluateCompletion(request) {
        return execute<EvaluationRequest, EvaluationResult>(request, "evaluate");
      },
      async evaluateCompletionFromPersistence(input) {
        if (!persistence?.loadCatalog || !persistence.loadHistory) {
          throw new CaudexRuntimeError("Catalog and history persistence capabilities are required.");
        }
        const [catalog, history, stateRecord] = await Promise.all([
          persistence.loadCatalog({ hostScopeKey: input.hostScopeKey, asOf: input.asOf }),
          persistence.loadHistory({ hostScopeKey: input.hostScopeKey, through: input.asOf }),
          persistence.loadState?.({
            hostScopeKey: input.hostScopeKey,
            methodologyId: input.methodology.id,
          }) ?? Promise.resolve(null),
        ]);
        const { hostScopeKey: _, ...request } = input;
        return execute<EvaluationRequest, EvaluationResult>({
          ...request,
          catalog: [...catalog],
          history: { ...history, workouts: [...(history.workouts ?? [])] },
          methodologyState: stateRecord?.state,
        }, "evaluate");
      },
      async acceptProposedState(evaluation, input) {
        if (!evaluation.ok || !evaluation.nextMethodologyState) {
          throw new CaudexRuntimeError("The evaluation has no methodology-state proposal to accept.");
        }
        if (!persistence?.compareAndSetState) {
          throw new CaudexRuntimeError("No methodology-state persistence capability was supplied.");
        }
        return persistence.compareAndSetState({
          key: { hostScopeKey: input.hostScopeKey, methodologyId: evaluation.metadata.methodology.id },
          expectedRevision: input.expectedRevision,
          methodologyVersion: evaluation.metadata.methodology.version,
          nextState: evaluation.nextMethodologyState,
          updatedAt: clock.now(),
        });
      },
    },
    dispose() {
      if (!disposed) {
        exports.caudex_wasm_runtime_destroy(runtime);
        disposed = true;
      }
    },
  };
  return facade;
}

function secureRandomId(): string {
  const crypto = globalThis.crypto;
  if (!crypto?.randomUUID) throw new CaudexRuntimeError("Secure platform randomness is unavailable; inject an ID provider.");
  return crypto.randomUUID();
}

function parseInstantiationRecovery(record: WorkflowRecoveryRecord): {
  workout: TrackedWorkout;
  snapshot: TrackingSnapshot;
} {
  if (record.kind !== "recommendation_instantiation") {
    throw new CaudexRuntimeError("The workflow recovery record has an unexpected kind.");
  }
  try {
    const value = record.payload as {
      workout?: TrackedWorkout;
      snapshot?: TrackingSnapshot;
    };
    if (!value.workout?.id || !Array.isArray(value.snapshot?.workouts)) {
      throw new Error("missing workout snapshot");
    }
    return { workout: value.workout, snapshot: value.snapshot };
  } catch {
    throw new CaudexRuntimeError("The workflow recovery record is malformed.");
  }
}

function statusResult(
  operation: string, request: unknown, status: number, shapeIssue?: ValidationIssue,
): CompositionResult | RecommendationResult | ProgramRecommendationResult {
  const invalid = status === STATUS_INVALID_REQUEST;
  const unsupported = status === STATUS_UNSUPPORTED_VERSION;
  if (!invalid && !unsupported && status !== STATUS_UNSUPPORTED_METHODOLOGY) throw boundaryError(operation, status);
  const code = invalid ? "protocol.invalid_request" : unsupported ? "protocol.unsupported_version" : "methodology.unsupported";
  if (operation === "composeSession") return { invalid: { code } };
  const program = operation === "recommendProgram" || operation === "evaluateProgram";
  if (!program && operation !== "recommend" && operation !== "evaluate") throw boundaryError(operation, status);

  // A malformed request may lack even the reference needed for failure metadata.
  const input = request as {
    program?: ProgramRecommendationRequest["program"];
    recommendation?: ProgramEvaluationRequest["recommendation"];
    methodology?: RecommendationRequest["methodology"];
  } | null;
  const reference = program ? input?.program?.strategy ?? input?.recommendation?.programming?.strategy : input?.methodology;
  const component = {
    id: typeof reference?.id === "string" ? reference.id : "unresolved",
    version: "unresolved",
    configVersion: Number.isSafeInteger(reference?.configVersion) ? reference!.configVersion : 0,
  };
  const metadata = { engineVersion: "unresolved", schemaVersion: 1, inputFingerprint: "", resultFingerprint: "" };
  const message = invalid ? "The canonical request is invalid." : unsupported
    ? "A requested protocol or methodology version is unsupported."
    : "The requested methodology is not compiled into this runtime.";
  const issues: ValidationIssue[] = [shapeIssue ?? { code, path: "/", message, severity: "error" }];
  return program
    ? { ok: false, explanations: [], warnings: [], issues, metadata: { ...metadata, programStrategy: component } }
    : { ok: false, explanations: [], warnings: [], issues, metadata: { ...metadata, methodology: component } };
}
