import { test, expect } from "../test.mjs";
import { athlete, openPlayground } from "./playground.mjs";

test("catalog-backed example evaluates a complete prescription without recommendation-only fields",
  async ({ page }) => {
    // Previously the unbounded source projection failed recommendation. Open sets
    // then blocked conversion and trainingContext made the evaluation invalid.
    await page.clock.setFixedTime(new Date(athlete.asOf));
    await openPlayground(page);
    const { schemaVersion, methodology, history, asOf, athleteProfile, trainingContext } = athlete;
    const { completion, evaluation } = await page.evaluate(async request => {
      const example = await import("./dist/indexeddb-workout.js");
      return example.runPersistedWorkout(request);
    }, {
      schemaVersion, methodology, history, asOf, athleteProfile,
      trainingContext: { ...trainingContext, equipment: { additions: ["free-exercise-db.equipment:dumbbell", "caudex.equipment:adjustable-bench"] } },
    });
    const exerciseId = "free-exercise-db:Incline_Dumbbell_Press";
    expect(completion.exercises[0].exerciseId).toBe(exerciseId);
    expect(evaluation.evaluation.outcome).toBe("advanced");
    expect(evaluation.nextMethodologyState.data.exercises).toMatchObject([
      { exerciseId, targetRepetitions: 9 },
    ]);
  });
