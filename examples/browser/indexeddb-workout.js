// Browser-only workflow example with a single accepted recommendation per profile.
import { createCaudex } from "@caudex-workout/engine";
import { IndexedDbPersistenceAdapter } from "@caudex-workout/persistence-indexeddb";
import { records, project } from "@caudex-workout/exercise-catalog";

const scope = { hostScopeKey: "browser-profile" };

function pressCatalog() {
  // This recommendation needs only a small canonical projection of the source catalog.
  const press = records.find((record) => record.id === "free-exercise-db:Incline_Dumbbell_Press");
  const { id, name, equipmentIds, movementTags, muscleContributions, knowledge } = project(press);
  return [{ id, name, equipmentIds, movementTags, muscleContributions, knowledge }];
}

async function withPersistence(operation) {
  const persistence = new IndexedDbPersistenceAdapter({ databaseName: "caudex-browser-example" });
  let caudex;
  try {
    caudex = await createCaudex({ persistence });
    return await operation(caudex, persistence);
  } finally {
    caudex?.dispose();
    persistence.close();
  }
}

export function startPersistedWorkout(request) {
  return withPersistence(async (caudex, persistence) => {
    const catalog = request.catalog ?? pressCatalog();
    await persistence.replaceCatalog(scope, catalog);
    const recommendation = caudex.workflows.recommend({ ...request, catalog });
    if (!recommendation.ok) throw new Error(JSON.stringify(recommendation.issues));
    const active = await caudex.workflows.startRecommendation(recommendation, {
      catalog, scope, acceptedRecommendationId: "accepted-browser-example-1",
    });
    const firstExercise = active.workout.exercises[0];
    const firstSet = firstExercise.sets[0];
    await active.completeSet({
      membershipId: firstExercise.id, setId: firstSet.id, actual: firstSet.targetMetrics,
    });
    return active.workout;
  });
}

export function finishPersistedWorkout(request, workoutId) {
  return withPersistence(async (caudex, persistence) => {
    const catalog = await persistence.loadCatalog(scope);
    const resumed = await caudex.workflows.reloadActiveWorkout({ ...scope, workoutId, catalog });
    if (!resumed) throw new Error("active workout was not durable");
    // Simulate following the remaining prescription. Open sets cannot be evaluated.
    for (const exercise of resumed.workout.exercises) {
      for (const set of exercise.sets) {
        if (set.status !== "open") continue;
        await resumed.completeSet({
          membershipId: exercise.id, setId: set.id, actual: set.targetMetrics,
        });
      }
    }
    const completion = await resumed.complete();
    const { schemaVersion, methodology, methodologyState, athleteProfile } = request;
    const evaluation = caudex.workflows.evaluateCompletion({
      schemaVersion, methodology, methodologyState, athleteProfile,
      asOf: completion.completedAt, catalog, history: { workouts: [completion] },
      completedWorkout: completion,
    });
    if (evaluation.ok && evaluation.nextMethodologyState) {
      await caudex.workflows.acceptProposedState(evaluation, { ...scope, expectedRevision: null });
    }
    return { completion, evaluation };
  });
}

export async function runPersistedWorkout(request) {
  const active = await startPersistedWorkout(request);
  return finishPersistedWorkout(request, active.id);
}

export { mountAthlete } from "./athlete.js";
