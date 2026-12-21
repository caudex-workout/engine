// Project the accepted session onto a tracking template. Keep the original
// prescription (including lane configs and input state) for evaluateProgram.
function accepted({ outcome }) {
  if ("rejected" in outcome) throw new Error(JSON.stringify(outcome.rejected));
  return outcome.accepted;
}

function apply(engine, snapshot, action, fields, completedAt) {
  const [workout] = snapshot.workouts;
  const result = engine.applyTrackingCommand({
    schemaVersion: 1, snapshot,
    command: { [action]: {
      metadata: { commandId: `${workout.id}-${workout.revision}`, occurredAt: completedAt },
      scope: workout.scope, workoutId: workout.id, expectedRevision: workout.revision,
      completedAt, ...fields,
    } },
  });
  accepted(result);
  return result.snapshot;
}

function log(engine, snapshot, membership, set, at) {
  // The fixture athlete performs exactly the prescribed work.
  return apply(engine, snapshot, "completeSet", {
    membershipId: membership.id, setId: set.id, actualMetrics: set.targetMetrics, status: "completed",
  }, at);
}

export function start(engine, prescription, id, asOf, scope = { hostScopeKey: "local", athleteId: "demo" }) {
  const exercises = prescription.exercises.map(({ exerciseId, sets }) => ({
    exerciseId, sets: sets.map(({ kind, targetMetrics }) => ({ kind, targetMetrics })),
  }));
  const workout = accepted(engine.instantiateTemplate({
    schemaVersion: 1, scope, createdAt: asOf,
    template: { schemaVersion: 1, id: `plan-${id}`, revision: 1, displayName: "Upper", exercises },
    catalog: exercises.map(({ exerciseId }) => ({ id: exerciseId })),
    ids: {
      workoutId: id,
      membershipIds: exercises.map((_, i) => `${id}-exercise-${i}`),
      setIds: exercises.flatMap(ex => ex.sets).map((_, i) => `${id}-set-${i}`),
    },
  }));
  const snapshot = {
    workouts: [workout], startReceipts: [],
    exerciseCatalog: exercises.map(({ exerciseId }) => ({ exerciseId, availability: "active" })),
  };
  const [first] = workout.exercises;
  return log(engine, snapshot, first, first.sets[0], asOf);
}

export function finish(engine, snapshot, completedAt) {
  for (const membership of snapshot.workouts[0].exercises) {
    for (const set of membership.sets) {
      if (set.status === "open") snapshot = log(engine, snapshot, membership, set, completedAt);
    }
  }
  const [workout] = apply(engine, snapshot, "completeWorkout", {}, completedAt).workouts;
  return accepted(engine.completeForEvaluation({
    schemaVersion: 1, workout,
    catalog: snapshot.exerciseCatalog.map(({ exerciseId }) => ({ id: exerciseId })),
  }));
}
