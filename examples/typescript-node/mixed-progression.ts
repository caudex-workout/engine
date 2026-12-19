import {
  createCaudex, type ExercisePolicyConfig, type ProgramExerciseSlot,
  type ProgramRecommendationRequest, type SessionRecommendation,
} from "@caudex-workout/engine";

const kg = (amount: string) => ({ amount, unit: "kg" });
function lane(exerciseId: string, config: ExercisePolicyConfig): ProgramExerciseSlot {
  return {
    slotId: exerciseId, exerciseId,
    progression: {
      stateId: `upper-${exerciseId}`,
      methodology: { id: "caudex.exercise-policy", configVersion: 1, config },
    },
  };
}

const request: ProgramRecommendationRequest = {
  schemaVersion: 1, asOf: "2026-08-04T12:00:00Z",
  catalog: [
    { id: "bench" }, { id: "fly" },
    { id: "pull-up", knowledge: { schemaVersion: 1, loadingMode: "assisted_bodyweight",
      progressionCapabilities: { externalLoad: false, assistanceReduction: true, repetitions: true } } },
    { id: "hold", knowledge: { schemaVersion: 1, loadingMode: "duration",
      progressionCapabilities: { externalLoad: false, repetitions: false, duration: true } } },
  ],
  program: {
    strategy: { id: "caudex.fixed-session", configVersion: 1, config: {} },
    exercises: [
      lane("bench", { family: "top_backoff", workingSets: 3, initialLoad: kg("80"), loadIncrement: kg("2") }),
      lane("fly", { family: "fixed_double", workingSets: 3, setBudget: 1, initialLoad: kg("10"),
        loadIncrement: kg("1"), technique: { kind: "drop_set", segments: [{ repetitions: 5, loadPercentage: 75 }] } }),
      lane("pull-up", { family: "load_increment", mode: "assisted", initialLoad: kg("20"), loadIncrement: kg("2") }),
      lane("hold", { family: "timed", mode: "bodyweight", target: 30, maximum: 60 }),
    ],
  },
};

const engine = await createCaudex();
function prescribe() {
  const result = engine.recommendProgram(request);
  if (!result.ok) throw new Error(JSON.stringify(result.issues));
  return result.recommendation;
}
function targets(session: SessionRecommendation, id: string) {
  return session.exercises.find(exercise => exercise.exerciseId === id)!.sets;
}
try {
  const first = prescribe();
  if (targets(first, "bench")[0].kind !== "top" || targets(first, "bench").length !== 3 ||
      targets(first, "fly").length !== 1 || targets(first, "fly")[0].technique?.segments.length !== 1) {
    throw new Error("Unexpected set structure");
  }
  // Simulate hitting every parent set. Technique segments are not additional working sets.
  const evaluation = engine.evaluateProgram({
    schemaVersion: 1, asOf: "2026-08-04T13:00:00Z", recommendation: first, catalog: request.catalog,
    completedWorkout: {
      id: "upper-1", startedAt: request.asOf, completedAt: "2026-08-04T13:00:00Z",
      exercises: first.exercises.map(({ exerciseId, sets }) => ({
        exerciseId, sets: sets.map(({ kind, targetMetrics }) => ({ kind, actualMetrics: targetMetrics, status: "completed" })),
      })),
    },
  });
  if (!evaluation.ok) throw new Error(JSON.stringify(evaluation.issues));
  const before = prescribe();
  if (JSON.stringify(before) !== JSON.stringify(first)) throw new Error("Proposal mutated input");

  // The host accepts by stable lane identity, even after reordering.
  const accepted = new Map(evaluation.progressionStateProposals.map(({ stateId, state }) => [stateId, state]));
  for (const { progression } of request.program.exercises.reverse()) {
    progression.state = accepted.get(progression.stateId);
  }
  const after = prescribe();
  for (const [id, code, amount] of [
    ["bench", "load", "82"], ["fly", "repetitions", "9"],
    ["pull-up", "assistance", "18"], ["hold", "duration", "31"],
  ]) {
    const actual = targets(after, id)[0].targetMetrics.find(metric => metric.code === code);
    if (actual?.value.amount !== amount) throw new Error(`Expected ${id} ${code} to change to ${amount}`);
  }
  console.log(JSON.stringify({ before, after }));
} finally {
  engine.dispose();
}
