import { createCaudex, type AdaptiveInputs, type AdaptiveComposeRequest,
  type AdaptiveTrainingCompletedWorkout, type AdaptiveVolumePrescribedWorkout,
  type AdaptiveRequestOperation } from "@caudex-workout/engine";
import fixture from "../browser/adaptive.json" with { type: "json" };

const { evaluate, compose, workouts, prescribed } = fixture as {
  evaluate: AdaptiveInputs;
  compose: AdaptiveComposeRequest;
  workouts: AdaptiveTrainingCompletedWorkout[];
  prescribed: AdaptiveVolumePrescribedWorkout[];
};

const engine = await createCaudex();
function run<Op extends AdaptiveRequestOperation>(operation: Op) {
  const response = engine.adaptVolume({ version: 1, operation, detail: "concise" });
  const { result } = response;
  if ("invalid" in result) throw new Error(result.invalid, { cause: response });
  if ("search_exhausted" in result) throw new Error("Search budget exhausted", { cause: response });
  if ("unsatisfiable" in result) throw new Error("No feasible session", { cause: response });
  if ("bounds" in result || "goal_conflict" in result || "volume_conflict" in result) {
    throw new Error("Review the planning constraints", { cause: response });
  }
  return result;
}

try {
  const history = { workouts };
  const evidence = run({ prepare: {
    snapshot: { ...compose.snapshot, history, prescribed },
    instance_id: evaluate.instance_id, window: evaluate.window,
    muscle_id: evaluate.target.muscle_id,
    exposures: evaluate.exposures.map(({ sequence, window, workout_id, performance, attribution, feedback }) =>
      ({ sequence, window, workout_id, performance, attribution, feedback })),
  } });
  if (!("prepared" in evidence)) throw new Error(JSON.stringify(evidence));
  const inputs = evidence.prepared;
  const decision = run({ evaluate: inputs });
  if (!("proposal" in decision)) throw new Error(JSON.stringify(decision));
  const { proposal } = decision;
  console.log(proposal.decision, proposal.reason, proposal.evidence);
  // Compare two branches from the same immutable snapshot. Persist only the
  // chosen result in a real host, conditional on the current state revision.
  for (const action of ["reject", "accept"] as const) {
    const choice = run({ resolve: { inputs, proposal, choice: { action } } });
    if (!("accepted" in choice)) throw new Error(JSON.stringify(choice));
    const planned = run({ compose: { ...compose, prior_history: history, accepted: [choice.accepted] } });
    if (!("session" in planned)) throw new Error(JSON.stringify(planned));
    const { realization, prescription } = planned.session;
    console.log(action, realization, prescription.exercises.map(exercise => exercise.sets.map(set => set.kind)));
    if (realization?.actual_sets !== (action === "accept" ? 4 : 3)) throw new Error("Unexpected set budget");
  }
} finally {
  engine.dispose();
}
