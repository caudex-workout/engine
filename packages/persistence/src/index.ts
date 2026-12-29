import type {
  AthleteProfile,
  CompletedWorkout,
  TrackedWorkout,
  Exercise,
  JsonValue,
  MethodologyState,
  RecommendationResult,
  TrackingSnapshot,
  WorkoutTemplateDocument,
  PortableDocument,
  PortableImportPlan,
  PortableImportRequest,
  ProgramDefinition,
  ProgramInstance,
  ProgramOccurrenceRecord as ProgramOccurrence,
  ProgramState,
} from "@caudex-workout/engine";

export const PERSISTENCE_CONTRACT_VERSION = 5;

export interface AthleteProfileKey { hostScopeKey: string; athleteProfileId: string }
export interface AthleteProfileRecord { key: AthleteProfileKey; profile: AthleteProfile }
export interface CompareAndSetAthleteProfile { key: AthleteProfileKey; expectedRevision: number | null; nextProfile: AthleteProfile }
export interface AthleteProfileStore {
  loadAthleteProfile(key: AthleteProfileKey): Promise<AthleteProfileRecord | null>;
  compareAndSetAthleteProfile(change: CompareAndSetAthleteProfile): Promise<AthleteProfileRecord>;
}

/** Immutable identity of one versioned, host-scoped program definition. */
export interface ProgramDefinitionKey {
  hostScopeKey: string;
  definitionId: string;
  definitionVersion: string;
}

export interface ProgramDefinitionRecord {
  key: ProgramDefinitionKey;
  definition: ProgramDefinition;
}

export interface ProgramDefinitionStore {
  loadProgramDefinition(key: ProgramDefinitionKey): Promise<ProgramDefinitionRecord | null>;
  /** Creates a definition version. Reusing a scoped key is always a conflict. */
  putProgramDefinition(record: ProgramDefinitionRecord): Promise<ProgramDefinitionRecord>;
}

export interface ProgramInstanceKey {
  hostScopeKey: string;
  instanceId: string;
}

/** The instance and accepted planning state are stored atomically. */
export interface ProgramInstanceRecord {
  key: ProgramInstanceKey;
  instance: ProgramInstance;
  planningState: ProgramState | null;
}

export interface CompareAndSetProgramInstance {
  record: ProgramInstanceRecord;
  /** Null creates only an absent instance; otherwise matches planningState.revision. */
  expectedRevision: number | null;
}

export interface ProgramInstanceStore {
  loadProgramInstance(key: ProgramInstanceKey): Promise<ProgramInstanceRecord | null>;
  compareAndSetProgramInstance(change: CompareAndSetProgramInstance): Promise<ProgramInstanceRecord>;
}

export interface ProgramOccurrenceKey {
  hostScopeKey: string;
  instanceId: string;
  occurrenceId: string;
}

export interface ProgramOccurrenceRecord {
  key: ProgramOccurrenceKey;
  occurrence: ProgramOccurrence;
}

export interface ProgramOccurrenceStore {
  loadProgramOccurrence(key: ProgramOccurrenceKey): Promise<ProgramOccurrenceRecord | null>;
  /** Appends immutable occurrence evidence; duplicate scoped keys conflict. */
  appendProgramOccurrence(record: ProgramOccurrenceRecord): Promise<ProgramOccurrenceRecord>;
}

export interface CatalogScope {
  hostScopeKey: string;
  asOf: string;
}

export interface HistoryQuery {
  hostScopeKey: string;
  through: string;
  exerciseIds?: readonly string[];
}

export interface HistorySnapshot {
  workouts: readonly CompletedWorkout[];
  summaries?: JsonValue;
}

export interface MethodologyStateKey {
  hostScopeKey: string;
  methodologyId: string;
}

export interface MethodologyStateRecord {
  key: MethodologyStateKey;
  methodologyVersion: string;
  state: MethodologyState;
  revision: string;
  updatedAt: string;
}

export interface CompareAndSetMethodologyState {
  key: MethodologyStateKey;
  expectedRevision: string | null;
  methodologyVersion: string;
  nextState: MethodologyState;
  updatedAt: string;
}

export interface CatalogSource {
  loadCatalog(scope: CatalogScope): Promise<readonly Exercise[]>;
}

export interface HistorySource {
  loadHistory(query: HistoryQuery): Promise<HistorySnapshot>;
}

export interface MethodologyStateStore {
  loadState(key: MethodologyStateKey): Promise<MethodologyStateRecord | null>;
  compareAndSetState(
    change: CompareAndSetMethodologyState,
  ): Promise<MethodologyStateRecord>;
}

export interface AcceptedRecommendationRecord {
  id: string;
  hostScopeKey: string;
  acceptedAt: string;
  result: RecommendationResult;
}

export interface RecommendationJournal {
  appendAcceptedRecommendation(
    record: AcceptedRecommendationRecord,
  ): Promise<void>;
}

export interface CompletedWorkoutSink {
  appendCompletedWorkout(
    hostScopeKey: string,
    workout: CompletedWorkout,
    timing?: TrackedWorkout["timing"],
  ): Promise<void>;
}

export interface ActiveWorkoutRecord {
  hostScopeKey: string;
  athleteId?: string;
  workoutId: string;
  snapshot: TrackingSnapshot;
}

export interface ActiveWorkoutStore {
  loadActiveWorkout(hostScopeKey: string, workoutId: string): Promise<ActiveWorkoutRecord | null>;
  saveActiveWorkout(record: ActiveWorkoutRecord, expectedRevision: number | null): Promise<void>;
}

export interface WorkoutTemplateRecord {
  hostScopeKey: string;
  template: WorkoutTemplateDocument;
}

export interface WorkoutTemplateStore {
  loadTemplate(hostScopeKey: string, templateId: string): Promise<WorkoutTemplateRecord | null>;
  saveTemplate(record: WorkoutTemplateRecord, expectedRevision: number | null): Promise<void>;
}

export interface WorkflowRecoveryRecord {
  hostScopeKey: string;
  workflowId: string;
  kind: "recommendation_start" | "workout_completion" | "state_acceptance" | string;
  status: "pending" | "completed";
  idempotencyKey: string;
  payload: JsonValue;
  updatedAt: string;
}

export interface WorkflowRecoveryStore {
  loadWorkflowRecovery(hostScopeKey: string, workflowId: string): Promise<WorkflowRecoveryRecord | null>;
  saveWorkflowRecovery(record: WorkflowRecoveryRecord): Promise<void>;
}

export interface PortableExportQuery {
  hostScopeKey: string;
  exportedAt: string;
}

export interface PortableDataStore {
  exportPortable(query: PortableExportQuery): Promise<PortableDocument>;
  importPortable(request: PortableImportRequest): Promise<PortableImportPlan>;
}

export type PersistenceAdapterErrorCode =
  | "unavailable"
  | "invalid_data"
  | "unsupported_version"
  | "operation_failed";

export class PersistenceAdapterError extends Error {
  readonly code: PersistenceAdapterErrorCode;
  readonly operation: string;
  readonly cause?: unknown;

  constructor(
    code: PersistenceAdapterErrorCode,
    operation: string,
    message: string,
    cause?: unknown,
  ) {
    super(message);
    this.name = "PersistenceAdapterError";
    this.code = code;
    this.operation = operation;
    this.cause = cause;
  }
}

export class PersistenceConflictError extends Error {
  readonly key: MethodologyStateKey;
  readonly expectedRevision: string | null;
  readonly actualRevision: string | null;

  constructor(
    key: MethodologyStateKey,
    expectedRevision: string | null,
    actualRevision: string | null,
  ) {
    super("The methodology state changed after the snapshot was loaded.");
    this.name = "PersistenceConflictError";
    this.key = key;
    this.expectedRevision = expectedRevision;
    this.actualRevision = actualRevision;
  }
}

export class PersistenceRevisionConflictError extends Error {
  readonly resource: "active_workout" | "workout_template" | "athlete_profile" | "program_instance";
  readonly id: string;
  readonly expectedRevision: number | null;
  readonly actualRevision: number | null;

  constructor(resource: "active_workout" | "workout_template" | "athlete_profile" | "program_instance", id: string, expectedRevision: number | null, actualRevision: number | null) {
    super(`The ${resource.replace("_", " ")} revision changed after it was loaded.`);
    this.name = "PersistenceRevisionConflictError";
    this.resource = resource;
    this.id = id;
    this.expectedRevision = expectedRevision;
    this.actualRevision = actualRevision;
  }
}
