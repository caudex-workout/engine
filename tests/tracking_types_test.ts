import type {
  Caudex, PrescribedExercise, TrackingCommand, TrackingCommandRequest, TrackedWorkout,
} from "@caudex-workout/engine";

const at = "2026-08-04T12:00:00Z";
const workout = {
  metadata: { commandId: "cmd", occurredAt: at },
  scope: { hostScopeKey: "host" },
  workoutId: "workout",
};
const revision = { ...workout, expectedRevision: 1 };
const membership = { ...revision, membershipId: "membership" };
const set = { ...membership, setId: "set" };
const anchor = { end: {} };
const actualMetrics = [{ code: "load", value: { amount: "12.50", unit: "kg" } }];
const commands = [
  { startWorkout: { ...workout, startedAt: at } },
  { addExercise: { ...membership, exerciseId: "squat", anchor } },
  { removeExercise: membership },
  { reorderExercise: { ...membership, anchor: { after: "previous" } } },
  { addSet: { ...set, kind: "working", anchor, targetMetrics: actualMetrics } },
  { completeSet: { ...set, actualMetrics, status: "partial", completedAt: at,
    effort: { side: "left", segments: [{ actualMetrics }] } } },
  { skipSet: { ...set, at } },
  { reopenSet: set },
  { removeSet: set },
  { reorderSet: { ...set, anchor: { before: "other" } } },
  { completeWorkout: { ...revision, completedAt: at } },
] satisfies TrackingCommand[];

declare const engine: Caudex;
engine.applyTrackingBatch({ schemaVersion: 1, snapshot: {}, commands });
const prescription: PrescribedExercise[] = [{
  membershipId: "membership", exerciseId: "squat", tags: ["barbell"],
  sets: [{ setId: "set", kind: "working", targetMetrics: actualMetrics }],
}];
declare const tracked: TrackedWorkout;
const amount: string | undefined = tracked.prescription?.[0].sets?.[0].targetMetrics?.[0].value.amount;
engine.applyTrackingCommand({
  schemaVersion: 1, snapshot: { workouts: [{ ...tracked, prescription }] }, command: commands[0],
});

// A host can narrow a previously untyped request with a schema-backed guard.
declare const legacy: unknown;
declare function isCommandRequest(input: unknown): input is TrackingCommandRequest;
if (isCommandRequest(legacy)) engine.applyTrackingCommand(legacy);

// @ts-expect-error Starting a workout requires a start timestamp.
const noStart: TrackingCommand = { startWorkout: workout };
// @ts-expect-error An exercise needs a position.
const noAnchor: TrackingCommand = { addExercise: { ...membership, exerciseId: "squat" } };
// @ts-expect-error Set revisions require both membership and set IDs.
const noSet: TrackingCommand = { reopenSet: membership };
// @ts-expect-error Skipping uses at, not completedAt.
const noSkipTime: TrackingCommand = { skipSet: { ...set, completedAt: at } };
// @ts-expect-error Completion cannot skip a set.
const skipped: TrackingCommand = { completeSet: { ...set, actualMetrics, completedAt: at, status: "skipped" } };
// @ts-expect-error A prescription uses setId, not the live set's id.
const wrongId: PrescribedExercise = { ...prescription[0], sets: [{ id: "s", kind: "working" }] };
// @ts-expect-error Arbitrary JSON no longer qualifies as a prescription.
const wrongPrescription: TrackedWorkout = { ...tracked, prescription: ["squat"] };
