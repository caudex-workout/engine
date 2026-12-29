import type {
  ActiveWorkout,
  ClockProvider,
  CompletionConversionResult,
  Exercise,
  IdProvider,
  JsonValue,
  Metric,
  OrchestrationPersistence,
  SetResult,
  TrackingCommand,
  TrackingEffort,
  TrackingCommandResult,
  TrackingSnapshot,
  TrackedWorkout,
  WorkflowRecoveryRecord,
} from "./index.ts";
import { metrics as setMetrics } from "./measurements.ts";

export interface ActiveWorkoutDependencies {
  clock: ClockProvider;
  ids: IdProvider;
  persistence?: Partial<OrchestrationPersistence>;
  applyTracking(snapshot: TrackingSnapshot, command: TrackingCommand): TrackingCommandResult;
  convertCompletion(workout: TrackedWorkout, catalog: Exercise[]): CompletionConversionResult;
  persistSnapshot(hostScopeKey: string, workoutId: string, snapshot: TrackingSnapshot, expectedRevision: number | null): Promise<void>;
  runtimeError(message: string): Error;
  trackingRejected(issues: import("./index.ts").TrackingIssue[]): Error;
}

export function createActiveWorkout(
  initialSnapshot: TrackingSnapshot,
  workoutId: string,
  catalog: Exercise[],
  dependencies: ActiveWorkoutDependencies,
): ActiveWorkout {
  let current = initialSnapshot;
  const currentWorkout = (): TrackedWorkout => {
    const workout = current.workouts?.find((candidate) => candidate.id === workoutId);
    if (!workout) throw dependencies.runtimeError(`Active workout "${workoutId}" is absent from its snapshot.`);
    return workout;
  };
  let saving = false;
  const apply = async (command: TrackingCommand): Promise<TrackedWorkout> => {
    if (saving) throw dependencies.runtimeError("Await the pending workout change before editing again.");
    const before = currentWorkout();
    const result = dependencies.applyTracking(current, command);
    if ("rejected" in result.outcome) throw dependencies.trackingRejected(result.outcome.rejected.issues);
    saving = true;
    try {
      await dependencies.persistSnapshot(before.scope.hostScopeKey, workoutId, result.snapshot, before.revision);
      current = result.snapshot;
      return result.outcome.accepted.workout;
    } finally {
      saving = false;
    }
  };
  const revision = () => ({
    metadata: { commandId: dependencies.ids.next("command"), occurredAt: dependencies.clock.now() },
    scope: currentWorkout().scope, workoutId, expectedRevision: currentWorkout().revision,
  });
  return {
    pause: () => apply({ pauseWorkout: revision() }),
    resume: () => apply({ resumeWorkout: revision() }),
    abandon: () => apply({ abandonWorkout: revision() }),
    cancel: () => apply({ cancelWorkout: { ...revision(), cancelledAt: dependencies.clock.now() } }),
    swapExercise: (membershipId, exerciseId) => apply({ swapExercise: { ...revision(), membershipId, exerciseId } }),
    duplicateSet: (membershipId, setId, newSetId, anchor) => apply({ duplicateSet: { ...revision(), membershipId, setId, newSetId, anchor } }),
    reorderSet: (membershipId, setId, anchor) => apply({ reorderSet: { ...revision(), membershipId, setId, anchor } }),
    reviseSet: (input) => apply({ reviseSet: { ...input, ...revision() } }),
    annotate: (annotations, membershipId) => apply({ annotate: { ...revision(), annotations, membershipId } }),
    get snapshot() { return current; },
    get workout() { return currentWorkout(); },
    async completeSet(
      inputOrSetId: string | { effort?: TrackingEffort; membershipId: string; setId: string; actual: Metric[]; status?: "completed" | "partial" | "failed" },
      result?: SetResult,
    ) {
      const workout = currentWorkout();
      let membershipId: string;
      let setId: string;
      let actual: Metric[];
      let status: "completed" | "partial" | "failed";
      if (typeof inputOrSetId === "string") {
        setId = inputOrSetId;
        const memberships = (workout.exercises ?? []).filter((membership) => membership.sets?.some((set) => set.id === setId));
        if (memberships.length !== 1) throw dependencies.trackingRejected(setLookupError(workoutId, setId, memberships.length));
        membershipId = memberships[0].id;
        const trackedSet = memberships[0].sets?.find((set) => set.id === setId);
        if (trackedSet?.status !== "open") {
          throw dependencies.trackingRejected([{
            code: "tracking.set_not_open", category: "conflict", severity: "error",
            message: `Set "${setId}" cannot be completed because its status is "${trackedSet?.status}".`,
            relatedIds: [workoutId, membershipId, setId],
          }]);
        }
        actual = setMetrics(result ?? {});
        status = result?.status ?? "completed";
      } else {
        ({ membershipId, setId } = inputOrSetId);
        actual = inputOrSetId.actual;
        status = inputOrSetId.status ?? "completed";
      }
      return apply({ completeSet: {
        metadata: { commandId: dependencies.ids.next("command"), occurredAt: dependencies.clock.now() },
        scope: workout.scope, workoutId, expectedRevision: workout.revision, membershipId, setId,
        effort: typeof inputOrSetId === "string" ? undefined : inputOrSetId.effort,
        actualMetrics: actual, status, completedAt: dependencies.clock.now(),
      } });
    },
    async complete() {
      const workout = currentWorkout();
      if (workout.status !== "completed") {
        await apply({ completeWorkout: {
          metadata: { commandId: dependencies.ids.next("command"), occurredAt: dependencies.clock.now() },
          scope: workout.scope, workoutId, expectedRevision: workout.revision, completedAt: dependencies.clock.now(),
        } });
      }
      const converted = dependencies.convertCompletion(currentWorkout(), catalog);
      if ("rejected" in converted.outcome) throw dependencies.trackingRejected(converted.outcome.rejected);
      const completed = converted.outcome.accepted;
      if (dependencies.persistence?.appendCompletedWorkout || dependencies.persistence?.saveWorkflowRecovery) {
        const recovery: WorkflowRecoveryRecord = {
          hostScopeKey: workout.scope.hostScopeKey, workflowId: `completion:${workoutId}`,
          kind: "workout_completion", status: "pending", idempotencyKey: workoutId,
          payload: completed as unknown as JsonValue, updatedAt: dependencies.clock.now(),
        };
        await dependencies.persistence.saveWorkflowRecovery?.(recovery);
        await dependencies.persistence.appendCompletedWorkout?.(workout.scope.hostScopeKey, completed, currentWorkout().timing);
        await dependencies.persistence.saveWorkflowRecovery?.({ ...recovery, status: "completed", updatedAt: dependencies.clock.now() });
      }
      return completed;
    },
  };
}

function setLookupError(workoutId: string, setId: string, matches: number): import("./index.ts").TrackingIssue[] {
  return [{
    code: matches === 0 ? "tracking.set_not_found" : "tracking.set_ambiguous",
    category: matches === 0 ? "not_found" : "conflict", severity: "error",
    message: matches === 0
      ? `Set "${setId}" is not part of workout "${workoutId}".`
      : `Set "${setId}" occurs more than once in workout "${workoutId}".`,
    relatedIds: [workoutId, setId],
  }];
}
