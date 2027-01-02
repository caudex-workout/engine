import type { PreferenceRanking, PreferenceReviewResult, PreferenceReviewRequest } from "./preferences.js";
import type {
  AdaptiveRequest,
  AdaptiveRequestOperation,
  AdaptiveResult,
  AdaptiveResponse,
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
} from "./adaptation.js";
export type * from "./adaptation.js";
export type * from "./preferences.js";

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
export { CaudexMeasurementError, kg, lb, load, meters, metrics, minutes, reps, rir, rpe, seconds, type DecimalInput, type MassMeasurement } from "./measurements.js";
import type { DecimalInput, MassMeasurement } from "./measurements.js";
import type { ProgramDefinition, ProgramInstance, ProgramOccurrenceRecord, ProgramState } from "./programs.js";

export interface Metric {
  code: string;
  value: Measurement;
}

export interface MuscleContribution {
  muscleId: string;
  role: "primary" | "secondary" | "stabilizer" | "custom";
  weight?: string;
}

export type KnowledgeAuthority = "source_provided" | "caudex_curated" | "mechanically_derived" | "host_provided" | "unknown";
export type KnowledgeConfidence = "low" | "moderate" | "high" | "unknown";
export interface KnowledgeEvidence { authority: KnowledgeAuthority; sourceId?: string; version?: string; confidence?: KnowledgeConfidence }
export interface EquipmentRequirement { equipmentId: string; equipmentFamilyId?: string; requirement?: "required" | "optional" | "one_of"; role?: "load_bearing" | "support" | "setup" | "other"; alternativeGroup?: string }
export interface TrackingDimension { metricCode: string; requirement?: "required" | "optional"; scope?: "total" | "per_side" | "per_hand" | "left_right_independent" }
export interface ProgressionCapabilities { externalLoad?: boolean; repetitions?: boolean; percentageOneRepMax?: boolean; effortTarget?: boolean; amrap?: boolean; failureTraining?: boolean; duration?: boolean; distance?: boolean; assistanceReduction?: boolean }
export interface ExerciseRelationships { variantOf?: string; variantIds?: string[]; substituteIds?: string[]; similarExerciseIds?: string[]; sharedProgressionStateIds?: string[] }
export interface ExerciseVariantDimension { dimension: string; value: string }
export interface ExerciseFatigue { localMuscular?: "low" | "moderate" | "high" | "unknown"; axial?: "low" | "moderate" | "high" | "unknown"; systemic?: "low" | "moderate" | "high" | "unknown"; grip?: "low" | "moderate" | "high" | "unknown"; cardiorespiratory?: "low" | "moderate" | "high" | "unknown"; technical?: "low" | "moderate" | "high" | "unknown" }
export interface ExerciseKnowledge {
  schemaVersion?: 1; familyId?: string; variantDimensions?: ExerciseVariantDimension[]; movementPatterns?: string[];
  structuralType?: "compound" | "isolation" | "isometric" | "locomotor" | "conditioning" | "mobility" | "other";
  laterality?: "bilateral" | "unilateral" | "alternating" | "independent_bilateral" | "not_applicable" | "unknown";
  repetitionSemantics?: "total" | "per_side" | "alternating_total" | "left_right_independent" | "not_applicable" | "unknown";
  /** Each configuration is complete. All IDs in any one configuration must be available. */
  equipmentConfigurations?: string[][];
  /** Descriptive only. Loading mode and tracking dimensions govern performance. */
  modalities?: string[];
  equipmentRequirements?: EquipmentRequirement[]; trackingDimensions?: TrackingDimension[];
  loadingMode?: "external_load" | "bodyweight" | "bodyweight_plus_load" | "assisted_bodyweight" | "repetitions_only" | "duration" | "distance" | "load_duration" | "distance_duration" | "machine_load" | "other";
  progressionCapabilities?: ProgressionCapabilities; restrictionTags?: string[]; relationships?: ExerciseRelationships;
  skillLevel?: "beginner_friendly" | "intermediate" | "advanced_technical" | "highly_technical" | "unknown";
  stabilityDemand?: "externally_stabilized" | "supported" | "free" | "highly_unstable" | "unknown";
  setupBurden?: "trivial" | "low" | "moderate" | "high" | "unknown"; fatigue?: ExerciseFatigue; evidence?: KnowledgeEvidence[];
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
export interface ExerciseSelectionRole { targetMuscles?: string[]; movementPatterns?: string[]; exerciseFamilies?: string[]; fixedExerciseId?: string; progressionRequirement?: "externally_loadable_repetitions" | "repetitions" | "duration" | "distance"; requiredLaterality?: boolean; requiredStructuralType?: ExerciseKnowledge["structuralType"] }
export type ExerciseSelectionContinuity = "dynamic" | "sticky" | "fixed" | "novelty_biased";
export interface ExerciseSelectionPolicy { preferredExercises?: string[]; dislikedExercises?: string[]; excludedExercises?: string[]; continuity?: ExerciseSelectionContinuity; preferredFamilyIds?: string[]; dislikePenalty?: number; preferenceBonus?: number; continuityBonus?: number; noveltyBonus?: number; overlapPenalty?: number }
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
export interface ExerciseSelectionRequest { schemaVersion?: 1; role: ExerciseSelectionRole; catalog: Exercise[]; context?: ExerciseSelectionContext; alternativeLimit?: number; rejectionLimit?: number }
export interface ExerciseSubstitutionRequest extends Omit<ExerciseSelectionRequest, "role"> { exerciseId: string; role?: ExerciseSelectionRole }
export interface ExerciseSelectionScore { targetMatch: number; movementMatch: number; familyMatch: number; preference: number; continuity: number; novelty: number; overlap: number; equipmentConvenience: number; substitutionSimilarity: number; total: number }
export type ExerciseSelectionReason = "target_match" | "movement_match" | "family_match" | "preference" | "dislike" | "continuity" | "novelty" | "overlap" | "equipment_convenience" | "substitution_similarity";
export type ExerciseEligibilityReason = "excluded" | "fixed_conflict" | "equipment_unavailable" | "restriction" | "progression_incompatible" | "movement_missing" | "muscle_missing" | "family_missing" | "laterality_mismatch" | "structural_type_mismatch";
export interface ExerciseSelectionCandidate { exerciseId: string; name?: string; score: ExerciseSelectionScore; reasons: ExerciseSelectionReason[] }
export interface ExerciseSelectionRejected { exerciseId: string; reason: ExerciseEligibilityReason }
export interface ExerciseSelectionResult { schemaVersion: 1; selected: ExerciseSelectionCandidate | null; alternatives: ExerciseSelectionCandidate[]; rejected: ExerciseSelectionRejected[]; unsatisfiable: boolean; conflict?: "fixed_exercise_missing" | "source_exercise_missing"; progressionStateTransfer?: "not_applicable" | "independent" }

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

export interface MethodologyState {
  schemaVersion: number;
  data: JsonValue;
}
/** Opaque state owned by the selected program-composition strategy. */
export interface ProgramStrategyState { schemaVersion: number; data: JsonValue }
export interface ProgramStrategyRef<TConfig = JsonValue> { id: string; versionRequirement?: string; configVersion: number; config: TConfig }
export interface ProgressionAssignment<TConfig = JsonValue> { stateId: string; methodology: MethodologyRef<TConfig>; state?: MethodologyState }
export interface ProgramExerciseSlot<TConfig = JsonValue> { slotId: string; exerciseId: string; progression: ProgressionAssignment<TConfig> }
export interface ProgramRecommendationRequest {
  schemaVersion: 1; asOf: string;
  program: { strategy: ProgramStrategyRef; state?: ProgramStrategyState; exercises: ProgramExerciseSlot[]; trainingContext?: ProgramTrainingContext };
  catalog: Exercise[]; athleteProfile?: AthleteProfile; history?: { workouts?: CompletedWorkout[]; summaries?: JsonValue }; trainingContext?: TrainingContext;
}
export type CompositionSlotPresence = "required" | "optional";
export type CompositionSelection =
  | { fixed: { exerciseId: string } }
  | { dynamic: { exerciseIds?: string[]; familyIds?: string[]; muscleIds?: string[]; movementPatternIds?: string[]; equipmentIds?: string[]; excludedExerciseIds?: string[] } };
export interface CompositionSlot<TConfig = JsonValue> { id: string; presence?: CompositionSlotPresence; selection: CompositionSelection; progression: ProgressionAssignment<TConfig>; priorityTier?: number; beforeSlotIds?: string[]; afterSlotIds?: string[] }
export interface CompositionIntent { definitionId: string; definitionVersion: number; definitionFingerprint: string; instanceId: string; occurrenceId: string; blockId: string; roleId: string; planningStateRevision: number; strategy?: "fixed" | "adaptive_hypertrophy"; slots: CompositionSlot[] }
export interface CompositionConstraints { availableEquipmentIds?: string[]; requiredExerciseIds?: string[]; excludedExerciseIds?: string[]; excludedFamilyIds?: string[]; excludedMovementPatternIds?: string[]; excludedRestrictionTagIds?: string[]; excludedEquipmentIds?: string[]; minimumExercises?: number; maximumExercises?: number; availableMinutes?: number; hardMaximumMinutes?: number; targetDurationMinutes?: number; unknownDurationPolicy?: "allow" | "reject" }
export type CompositionDurationEstimate = { slotId: string; exerciseId: string } & (
  | { minutes: number; activity?: never }
  | { minutes?: never; activity: { sets: number; activeSeconds: number; restSeconds: number; setupSeconds: number; transitionSeconds: number } }
);
export interface SessionRankingPolicy { id: string; version: number; config: number }
export interface CompositionRequest { ranker?: SessionRankingPolicy; schemaVersion?: 1; asOf: string; intent: CompositionIntent; catalog: Exercise[]; constraints?: CompositionConstraints; durationEstimates?: CompositionDurationEstimate[]; history?: { workouts?: CompletedWorkout[]; summaries?: JsonValue }; preferences?: ExercisePreference[]; musclePriorities?: MusclePriority[]; volumeState?: MuscleVolumeState; volumePolicy?: VolumeCreditPolicy; candidateLimitPerSlot?: number; beamWidth?: number }
export interface CompositionScore { program: number; training: number; preference: number }
export interface CompositionAlternative { exerciseId: string; localRank: number; estimatedDurationMinutes?: number; score: CompositionScore; rankedLowerBecause: "lower_score" | "deterministic_tie_break" | "global_assignment_tradeoff" }
export interface CompositionSelectionMetadata { slotId: string; exerciseId: string; position: number; selectionKind: "fixed" | "optimized"; eligibleCandidateCount?: number; localRank?: number; estimatedDurationMinutes?: number; score: CompositionScore; alternatives?: CompositionAlternative[] }
export interface CompositionOmission { slotId: string; reason: "optimizer_tradeoff" | "no_eligible_candidate" }
export interface CompositionDecisionReason { code: string; subjectKind: "session" | "slot" | "exercise" | "selection"; slotId?: string; exerciseId?: string; contribution: CompositionScore }
export interface CompositionIntentOrigin { definitionId: string; definitionVersion: number; definitionFingerprint: string; instanceId: string; occurrenceId: string; blockId: string; roleId: string; planningStateRevision: number; strategy: "fixed" | "adaptive_hypertrophy" }
export interface CompositionPlan {
  utilization?: { remainingMinutes: number; reason: "program_complete" | "eligibility" | "assignment_tradeoff" | "mixed_constraints" }; problemFingerprint: string; exercises: SessionRecommendation["exercises"]; omittedSlotIds?: string[]; estimatedDurationMinutes?: number; requiredSlotCount: number; targetSlotCount: number; optionalSlotCount: number; composedSlotCount: number; omittedOptionalSlotCount: number; selectionMetadata?: CompositionSelectionMetadata[]; omittedReasons?: CompositionOmission[]; decisionReasons?: CompositionDecisionReason[]; intentOrigin: CompositionIntentOrigin }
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
export interface Experience { resistanceTraining?: "novice" | "intermediate" | "advanced"; consistentMonths?: number; technicalLiftFamiliarity?: Familiarity; exercises?: Array<{ exerciseId: string; familiarity: Familiarity }> }
export interface SchedulePreference { preferredSessionsPerWeek?: number; minimumSessionsPerWeek?: number; maximumSessionsPerWeek?: number; preferredDays?: Array<"monday" | "tuesday" | "wednesday" | "thursday" | "friday" | "saturday" | "sunday">; cadence?: "unspecified" | "fixed_weekdays" | "rolling"; preferRestBetweenSessions?: boolean }
export interface DurationPreference { preferredMinutes?: number; acceptableMinimumMinutes?: number; acceptableMaximumMinutes?: number; hardMaximumMinutes?: number }
export interface UnitPreferences { load?: "kilograms" | "pounds"; bodyweight?: "kilograms" | "pounds"; distance?: "meters" | "kilometers" | "feet" | "miles" }
export type PreferenceTargetKind = "exercise" | "exercise_family" | "movement_pattern" | "equipment_category";
export type PreferenceLevel = "preferred" | "deprioritized" | "excluded" | "required";
export interface ExercisePreference { targetKind: PreferenceTargetKind; targetId: string; level: PreferenceLevel }
export interface MusclePriority { muscleId: string; priority: "emphasize" | "balanced" | "maintain" | "deprioritize"; weight?: number }
export interface TrainingRestriction { id: string; targetKind: "exercise" | "exercise_family" | "movement_pattern" | "restriction_tag" | "equipment"; targetId: string }
export interface EquipmentItem { equipmentId: string; minimumLoadIncrement?: Measurement }
export interface TrainingLocation { id: string; name?: string; equipment?: EquipmentItem[]; metadata?: JsonValue }
export interface CapabilityObservation { id: string; kind: "recent_performance" | "estimated_one_rep_max" | "assistance_capacity" | "exercise_familiarity" | "benchmark" | "custom"; exerciseId?: string; value?: Measurement; observedAt: string; provenance?: "athlete_reported" | "host_observed" | "device_supplied" | "imported" | "unknown"; customKindId?: string }
export interface AthleteProfile { schemaVersion?: 1; id: string; revision?: number; displayName?: string; goals?: GoalSet; experience?: Experience; schedule?: SchedulePreference; duration?: DurationPreference; units?: UnitPreferences; exercisePreferences?: ExercisePreference[]; musclePriorities?: MusclePriority[]; restrictions?: TrainingRestriction[]; locations?: TrainingLocation[]; capabilityObservations?: CapabilityObservation[]; metadata?: JsonValue }
export interface ReadinessObservation { id: string; dimension: "overall" | "fatigue" | "sleep_quality" | "pain" | "soreness"; subjectId?: string; value: number; scaleMaximum: number; observedAt: string; provenance?: "athlete_reported" | "host_observed" | "device_supplied" | "imported" | "unknown" }
export interface EquipmentDelta { override?: string[]; additions?: string[]; removals?: string[] }
export interface TrainingContext { locationId?: string; equipment?: EquipmentDelta; availableMinutes?: number; hardMaximumMinutes?: number; goals?: GoalSet; preferences?: ExercisePreference[]; restrictions?: TrainingRestriction[]; minExercises?: number; maxExercises?: number; maxSets?: number; excludedExerciseIds?: string[]; requiredExerciseIds?: string[]; readiness?: ReadinessObservation[] }
export interface ProgramTrainingContext { goals?: GoalSet; exercisePreferences?: ExercisePreference[]; musclePriorities?: MusclePriority[]; restrictions?: TrainingRestriction[]; requiredExerciseIds?: string[]; excludedExerciseIds?: string[] }
export type ContextSource = "engine_default" | "athlete_profile" | "program" | "location_profile" | "session" | "explicit_request";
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

export interface ResolvedTrainingContext { schemaVersion: 1; athleteProfileId: string; athleteProfileRevision: number; athleteProfileFingerprint: string; goals: GoalSet; goalSources?: GoalSources; experience: Experience; schedule: SchedulePreference; preferredDuration: DurationPreference; availableMinutes?: number; hardMaximumMinutes?: number; units: UnitPreferences; locationId?: string; availableEquipmentIds: string[]; preferences: Array<{ value: ExercisePreference; source: ContextSource }>; restrictions: Array<{ value: TrainingRestriction; source: ContextSource }>; musclePriorities: Array<{ value: MusclePriority; source: ContextSource }>; requiredExercises: Array<{ exerciseId: string; source: ContextSource }>; excludedExercises: Array<{ exerciseId: string; source: ContextSource }>; readiness: ReadinessObservation[]; capabilityObservations: CapabilityObservation[] }
export declare function defineAthleteProfile(profile: AthleteProfile): AthleteProfile;
export interface AthleteProfileDiff { fromRevision: number; toRevision: number; changedFields: string[] }
export declare function diffAthleteProfiles(before: AthleteProfile, after: AthleteProfile): AthleteProfileDiff;
export declare function toAdaptiveGoals(context: ResolvedTrainingContext): {
  goals: AdaptiveAthleteProfileGoalSet;
  goal_sources?: AdaptiveAthleteProfileGoalSources;
};
export declare function resolveTrainingContext(profile: AthleteProfile, session?: TrainingContext, program?: ProgramTrainingContext, request?: TrainingContext): ResolvedTrainingContext;

export interface RecommendationRequest {
  schemaVersion: 1;
  asOf: string;
  methodology: MethodologyRef<unknown>;
  methodologyState?: MethodologyState;
  catalog: Exercise[];
  athleteProfile?: AthleteProfile;
  history?: { workouts?: CompletedWorkout[]; summaries?: JsonValue };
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
  programming?: { strategy: ResolvedComponent; config: JsonValue; inputState?: ProgramStrategyState; resolvedTrainingContext?: ResolvedTrainingContext };
  resolvedTrainingContext?: ResolvedTrainingContext;
}
export interface ResolvedComponent { id: string; version: string; configVersion: number }
export interface ExerciseProgrammingProvenance { slotId: string; stateId: string; progression: ResolvedComponent; config: JsonValue; inputState?: MethodologyState }

export interface ResultMetadata {
  engineVersion: string;
  schemaVersion: number;
  methodology: { id: string; version: string; configVersion: number };
  inputFingerprint: string;
  resultFingerprint: string;
}

interface ProgrammingResultCommon {
  explanations?: Explanation[];
  warnings?: ValidationIssue[];
  metadata: ResultMetadata;
}
export type RecommendationResult = ProgrammingResultCommon & (
  | { ok: true; recommendation: SessionRecommendation; alternatives?: SessionRecommendation[]; nextMethodologyState?: MethodologyState; issues?: never }
  | { ok: false; recommendation?: never; alternatives?: never; nextMethodologyState?: never; issues: ValidationIssue[] }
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
export interface ProgramEvaluationRequest { schemaVersion: 1; asOf: string; recommendation: SessionRecommendation; catalog: Exercise[]; athleteProfile?: AthleteProfile; history?: { workouts?: CompletedWorkout[]; summaries?: JsonValue }; completedWorkout: CompletedWorkout }
export interface ProgramResultMetadata { engineVersion: string; schemaVersion: number; programStrategy: ResolvedComponent; inputFingerprint: string; resultFingerprint: string }
export type ProgramRecommendationResult =
  | { ok: true; recommendation: SessionRecommendation; explanations?: Explanation[]; warnings?: ValidationIssue[]; metadata: ProgramResultMetadata; issues?: never }
  | { ok: false; recommendation?: never; explanations?: Explanation[]; warnings?: ValidationIssue[]; issues: ValidationIssue[]; metadata: ProgramResultMetadata };
export interface ProgressionStateProposal { stateId: string; progression: ResolvedComponent; state: MethodologyState }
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
export interface TrackingCommandRequest { schemaVersion: 1; snapshot: TrackingSnapshot; command: TrackingCommand }
export interface TrackingBatchRequest { schemaVersion: 1; snapshot: TrackingSnapshot; commands: TrackingCommand[] }
export type TrackingCommandOutcome =
  | { accepted: { commandId: string; disposition: "applied" | "replayed"; workout: TrackedWorkout; warnings?: TrackingIssue[] } }
  | { rejected: { commandId: string; issues: TrackingIssue[] } };
export interface TrackingCommandResult { schemaVersion: 1; outcome: TrackingCommandOutcome; snapshot: TrackingSnapshot }
export interface TrackingBatchResult { schemaVersion: 1; applied: boolean; outcomes: TrackingCommandOutcome[]; snapshot: TrackingSnapshot; issues?: TrackingIssue[] }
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
export interface InstantiationIds { workoutId: string; membershipIds: string[]; setIds: string[] }
export interface RecommendationInstantiationRequest {
  schemaVersion: 1; recommendationResult: RecommendationResult; catalog: Exercise[];
  scope: { hostScopeKey: string; athleteId?: string }; ids: InstantiationIds; createdAt: string;
  acceptedRecommendationId: string; methodologyStateRevision?: string; methodologyStateFingerprint?: string;
}
export interface TemplateInstantiationRequest {
  schemaVersion: 1; template: WorkoutTemplateDocument; catalog: Exercise[];
  scope: { hostScopeKey: string; athleteId?: string }; ids: InstantiationIds; createdAt: string;
}
export interface CompletionConversionRequest { schemaVersion: 1; workout: TrackedWorkout; catalog: Exercise[] }
export type InstantiationResult = { schemaVersion: 1; outcome: { accepted: TrackedWorkout } | { rejected: TrackingIssue[] } };
export type CompletionConversionResult = { schemaVersion: 1; outcome: { accepted: CompletedWorkout } | { rejected: TrackingIssue[] } };
export type MethodologyOperation = "recommend" | "evaluate" | "validateConfig" | "validateState";
export type MethodologyFieldType = "integer" | "exactDecimal" | "measurement" | "enumeration" | "object" | "array" | "identifier";
export interface MethodologyFieldDescriptor {
  name: string; description: string; fieldType: MethodologyFieldType; required: boolean;
  defaultJson?: string; minimum?: string; maximum?: string; exactDecimal?: boolean;
  unitDimension?: string; enumChoices?: string[]; deprecated?: boolean;
}
export interface MethodologyDescriptor {
  id: string; displayName: string; description: string; methodologyVersion: string;
  configurationSchemaVersion: number; stateSchemaVersion: number;
  supportedOperations: MethodologyOperation[]; fields: MethodologyFieldDescriptor[];
  configurationSchemaRef: string; stateSchemaRef: string; deprecated?: boolean;
}
export interface ProgramStrategyDescriptor { id: string; displayName: string; description: string; strategyVersion: string; configurationSchemaVersion: number; stateSchemaVersion: number; supportedOperations: MethodologyOperation[]; configurationSchemaRef: string; stateSchemaRef?: string }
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

export interface DiscoveryRegistry { schemaVersion: 1; methodologies: MethodologyDescriptor[]; progressionMethods: MethodologyDescriptor[]; programStrategies: ProgramStrategyDescriptor[]; programPresets: ProgramPresetDescriptor[]; rankingPolicies: SessionRankingPolicy[]; supportedOperations: string[] }
export type MethodologyValidationResult = { schemaVersion: 1; valid: true; issues: [] } | { schemaVersion: 1; valid: false; issues: ValidationIssue[] };

export type InitializationErrorCode =
  | "wasm_load_failed"
  | "wasm_compile_failed"
  | "abi_mismatch"
  | "missing_export"
  | "runtime_create_failed";

export declare class CaudexInitializationError extends Error {
  readonly code: InitializationErrorCode;
  readonly cause?: unknown;
  constructor(code: InitializationErrorCode, message: string, cause?: unknown);
}

export declare class CaudexRuntimeError extends Error {
  readonly status?: number;
  constructor(message: string, status?: number);
}
export declare class CaudexTrackingRejectedError extends Error {
  readonly issues: TrackingIssue[];
  constructor(issues: TrackingIssue[]);
}
export interface ClockProvider { now(): string }
export interface IdProvider { next(kind: "workout" | "membership" | "set" | "command" | "acceptedRecommendation"): string }
export interface ActiveWorkoutRecord { hostScopeKey: string; athleteId?: string; workoutId: string; snapshot: TrackingSnapshot }
export interface ActiveWorkoutPersistence {
  loadActiveWorkout(hostScopeKey: string, workoutId: string): Promise<ActiveWorkoutRecord | null>;
  saveActiveWorkout(record: ActiveWorkoutRecord, expectedRevision: number | null): Promise<void>;
}
export interface MethodologyStateAcceptancePersistence {
  compareAndSetState(change: { key: { hostScopeKey: string; methodologyId: string }; expectedRevision: string | null; methodologyVersion: string; nextState: MethodologyState; updatedAt: string }): Promise<unknown>;
}
export interface OrchestrationPersistence {
  loadAthleteProfile?(key: { hostScopeKey: string; athleteProfileId: string }): Promise<{ profile: AthleteProfile } | null>;
  loadCatalog(input: { hostScopeKey: string; asOf: string }): Promise<readonly Exercise[]>;
  loadHistory(input: { hostScopeKey: string; through: string }): Promise<{ workouts: readonly CompletedWorkout[]; summaries?: JsonValue }>;
  loadState(input: { hostScopeKey: string; methodologyId: string }): Promise<{ state: MethodologyState; revision: string } | null>;
  appendAcceptedRecommendation(record: { id: string; hostScopeKey: string; acceptedAt: string; result: RecommendationResult | ProgramRecommendationResult }): Promise<void>;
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
export declare const portableTransferLimits: Readonly<{
  maxDocumentBytes: 4194304;
  maxRequestBytes: 4195328;
  maxResultBytes: 1048576;
}>;

export interface PortableCatalogReference { hostScopeKey: string; exerciseId: string; catalogId?: string; catalogVersion?: string }
export interface PortableCustomExerciseRecord { hostScopeKey: string; exercise: Exercise }
export interface PortableTemplateRecord { hostScopeKey: string; template: WorkoutTemplateDocument }
export interface PortableAthleteProfileRecord { hostScopeKey: string; profile: AthleteProfile }
export interface PortableProgramDefinitionRecord { hostScopeKey: string; definition: ProgramDefinition }
export interface PortableProgramInstanceRecord { hostScopeKey: string; instance: ProgramInstance; planningState?: ProgramState }
export interface PortableProgramOccurrenceRecord { hostScopeKey: string; occurrence: ProgramOccurrenceRecord }
export interface PortableCompletedWorkoutRecord { hostScopeKey: string; workout: CompletedWorkout; timing?: TrackedWorkout["timing"] }
export interface PortableAcceptedRecommendationRecord { id: string; hostScopeKey: string; acceptedAt: string; result: RecommendationResult }
export interface PortableMethodologyStateRecord { hostScopeKey: string; methodologyId: string; methodologyVersion: string; state: MethodologyState; revision: string; updatedAt: string }
export interface PortableAcceptedProgramRecommendationRecord { id: string; hostScopeKey: string; acceptedAt: string; result: ProgramRecommendationResult }
export interface PortableProgressionStateRecord { hostScopeKey: string; stateId: string; progressionId: string; progressionVersion: string; state: MethodologyState; revision: string; updatedAt: string }
export interface PortableProgramStateRecord { hostScopeKey: string; programId: string; strategyId: string; strategyVersion: string; state: ProgramStrategyState; revision: string; updatedAt: string }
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
export interface PortableImportRequest { schemaVersion: 1; mode: PortableImportMode; conflictPolicy: PortableConflictPolicy; dryRun?: boolean; document: PortableDocument }
export interface PortableIssue { code: string; path: string; message: string; severity: "warning" | "error" }
export interface PortableCounts { catalogReferences: number; customExercises: number; templates: number; athleteProfiles: number; programDefinitions: number; programInstances: number; programOccurrences: number; activeWorkouts: number; completedWorkouts: number; acceptedRecommendations: number; acceptedProgramRecommendations: number; methodologyStates: number; progressionStates: number; programStates: number; workflowRecovery: number }
export interface PortableImportPlan { schemaVersion: 1; valid: boolean; dryRun: boolean; mode: PortableImportMode; conflictPolicy: PortableConflictPolicy; counts: PortableCounts; issues: PortableIssue[] }
export type PortableExportResult = { schemaVersion: 1; outcome: { accepted: PortableDocument } | { rejected: PortableIssue[] } };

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
export interface SetResult { reps?: number; load?: MassMeasurement; rpe?: DecimalInput; rir?: DecimalInput; metrics?: readonly Metric[]; status?: "completed" | "partial" | "failed" }
export interface ProgramOptions { catalog: readonly Exercise[]; methodology: MethodologyRef<unknown>; hostScopeKey: string; athleteProfile?: AthleteProfile; history?: RecommendationRequest["history"]; methodologyState?: MethodologyState; methodologyStateRevision?: string | null }
export interface RecommendationOptions { asOf?: string; trainingContext?: TrainingContext; alternativeLimit?: number; tieBreakSeed?: string }
export interface Program {
  recommend(options?: RecommendationOptions): RecommendationResult;
  startWorkout(result: RecommendationResult, options?: { acceptedRecommendationId?: string }): Promise<ActiveWorkout>;
  reloadWorkout(workoutId: string): Promise<ActiveWorkout | null>;
  replaceHistory(history: RecommendationRequest["history"]): void;
  appendCompletedWorkout(workout: CompletedWorkout): void;
  evaluate(completedWorkout: CompletedWorkout, options?: { asOf?: string; history?: EvaluationRequest["history"] }): EvaluationResult;
  acceptState(evaluation: EvaluationResult): Promise<unknown>;
}
export type VolumeUnits = number;
export type VolumePolicyMode = "role_credit" | "catalog_weight" | "direct_only";
export interface VolumeCreditPolicy { id?: string; version?: number; mode?: VolumePolicyMode; primaryCredit?: VolumeUnits; secondaryCredit?: VolumeUnits; stabilizerCredit?: VolumeUnits; customCredit?: VolumeUnits; countPartial?: boolean; countFailed?: boolean; qualifyingSetKinds?: string[]; maximumCreditPerMusclePerSet?: VolumeUnits }
export type VolumeScope = { allHistory: {} } | { interval: { from: string; through: string } } | { programWindow: { instanceId: string; blockId: string; microcycleIndex: number } };
export interface VolumeTargetSource { kind: "program_template" | "program_strategy" | "block" | "athlete_override" | "temporary_adjustment"; id: string; version?: number }
export interface VolumeTarget { muscleId: string; minimum?: VolumeUnits; preferredMinimum?: VolumeUnits; preferredMaximum?: VolumeUnits; hardCap?: VolumeUnits; desiredExposures?: number; priorityWeight?: number; source: VolumeTargetSource }
export interface PrescribedVolumeSet { id?: string; kind: string }
export interface PrescribedVolumeExercise { exerciseId: string; sets: PrescribedVolumeSet[] }
export interface PrescribedVolumeWorkout { id: string; scheduledAt: string; exercises: PrescribedVolumeExercise[] }
export interface VolumeCalculateRequest { schemaVersion?: 1; catalog: Exercise[]; history?: { workouts?: CompletedWorkout[]; summaries?: JsonValue }; prescribedWorkouts?: PrescribedVolumeWorkout[]; targets?: VolumeTarget[]; policy?: VolumeCreditPolicy; scope?: VolumeScope }
export interface VolumeProposedWork { exerciseId: string; setCount: number; kind?: string }
export interface VolumeEstimateRequest { schemaVersion?: 1; catalog: Exercise[]; work: VolumeProposedWork[]; policy?: VolumeCreditPolicy }
export interface VolumeContribution { phase: "prescribed" | "completed"; muscleId: string; workoutId: string; exerciseId: string; setId?: string; role: MuscleContribution["role"]; credit: VolumeUnits }
export type VolumeStatus = "no_target" | "below_minimum" | "below_preferred" | "within_preferred" | "above_preferred" | "within_limits" | "at_hard_cap" | "above_hard_cap";
export interface VolumeRemaining { required: VolumeUnits | null; preferred: VolumeUnits | null; maximumAdditional: VolumeUnits | null }
export interface MuscleVolumeObservation { muscleId: string; prescribedRawSets: number; completedRawSets: number; directRawSets: number; indirectRawSets: number; prescribedCredit: VolumeUnits; completedCredit: VolumeUnits; prescribedExposureCount: number; exposureCount: number; remainingExposures: number | null; lastExposure?: string; target?: VolumeTarget; remaining: VolumeRemaining; excessAbovePreferred: VolumeUnits; status: VolumeStatus }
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
  reviewPreferences(request: PreferenceReviewRequest): PreferenceReviewResult;
}
export interface WorkflowFacade {
  recommend(request: RecommendationRequest): RecommendationResult;
  recommendFromPersistence(input: Omit<RecommendationRequest, "catalog" | "history" | "methodologyState" | "athleteProfile"> & { hostScopeKey: string; athleteProfileId?: string }): Promise<RecommendationResult>;
  startRecommendation(result: RecommendationResult, input: { catalog: Exercise[]; scope: { hostScopeKey: string; athleteId?: string }; acceptedRecommendationId?: string; methodologyStateRevision?: string; methodologyStateFingerprint?: string }): Promise<ActiveWorkout>;
  startTemplate(template: WorkoutTemplateDocument, input: { catalog: Exercise[]; scope: { hostScopeKey: string; athleteId?: string } }): Promise<ActiveWorkout>;
  reloadActiveWorkout(input: { hostScopeKey: string; workoutId: string; catalog: Exercise[] }): Promise<ActiveWorkout | null>;
  evaluateCompletion(request: EvaluationRequest): EvaluationResult;
  evaluateCompletionFromPersistence(input: Omit<EvaluationRequest, "catalog" | "history" | "methodologyState"> & { hostScopeKey: string }): Promise<EvaluationResult>;
  acceptProposedState(evaluation: EvaluationResult, input: { hostScopeKey: string; expectedRevision: string | null }): Promise<unknown>;
}

export interface Caudex {
  readonly runtime: RuntimeFacade;
  createProgram(options: ProgramOptions): Program;
  recommendSession(request: RecommendationRequest): RecommendationResult;
  resolveTrainingContext(request: TrainingContextRequest): TrainingContextResult;
  rankExercises(request: ExerciseSelectionRequest): ExerciseSelectionResult;
  findSubstitutes(request: ExerciseSubstitutionRequest): ExerciseSelectionResult;
  composeSession(request: CompositionRequest): CompositionResult;
  evaluatePerformance(request: EvaluationRequest): EvaluationResult;
  startComposedWorkout(result: CompositionResult, input: { catalog: Exercise[]; scope: { hostScopeKey: string; athleteId?: string }; acceptedRecommendationId?: string }): Promise<ActiveWorkout>;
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

export declare function createCaudex(options?: CreateCaudexOptions): Promise<Caudex>;

export {
  MethodologyConfigError,
  methodologies,
  type AdvancementCriteria,
  type BackoffCalculation,
  type DoubleProgressionConfig,
  type DoubleProgressionExerciseOverride,
  type DoubleProgressionMethodology,
  type DoubleProgressionHypertrophyOptions,
  type FailureAction,
  type FailurePolicy,
  type LoadRounding,
  type RepRange,
  type RpeTopSetBackoffConfig,
  type RpeTopSetBackoffMethodology,
  type RoundingMode,
} from "./methodologies.js";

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
} from "./programs.js";
