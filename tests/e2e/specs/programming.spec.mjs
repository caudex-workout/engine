import { test, expect } from "../test.mjs";
import { openPlayground, output } from "./playground.mjs";

test.beforeEach(async ({ page }) => openPlayground(page));

test("only acceptance advances a preview and restarting resets the rotation", async ({ page }) => {
  const program = () => output(page, "#program-output");
  const preview = await program();
  expect(preview.nextIntent).toMatchObject({ roleId: "upper", planningStateRevision: 0 });
  expect(preview.acceptedState.completedOccurrenceCount).toBe(0);
  await page.locator("#program-advance").click();
  const advanced = await program();
  expect(advanced.lastProposal.expectedRevision).toBe(0);
  expect(advanced.acceptedState).toEqual(advanced.lastProposal.nextState);
  expect(advanced.acceptedState.completedOccurrenceCount).toBe(1);
  expect(advanced.nextIntent).toMatchObject({ roleId: "lower", planningStateRevision: 1 });
  await page.locator("#program-start").click();
  expect(await program()).toEqual(preview);

  await page.locator("#program-example").selectOption("weekdays");
  expect((await program()).definition.blocks[0].schedule.kind).toBe("fixed_weekdays");
  await page.locator("#program-example").selectOption("block");
  for (let i = 0; i < 14; i++) await page.locator("#program-advance").click();
  expect((await program()).nextIntent).toMatchObject({ phase: "deload", planningStateRevision: 14 });
});

test("skipped sets do not earn credit and projected indirect work receives half credit",
  async ({ page }) => {
    const { state, estimate } = await output(page, "#volume-output");
    expect(state.muscles.find(m => m.muscleId === "chest")).toMatchObject({
      prescribedCredit: 3_000_000, completedCredit: 2_000_000, exposureCount: 1,
      remaining: { required: 6_000_000 }, status: "below_minimum",
    });
    expect(estimate.muscles).toEqual(expect.arrayContaining([
      { muscleId: "chest", rawSets: 3, credit: 3_000_000 },
      { muscleId: "triceps", rawSets: 3, credit: 1_500_000 },
    ]));
    await expect(page.locator("#volume-estimate")).toContainText("Triceps +1.5 sets");
  });

for (const [stimulus, action, minutes, decision, reason, sets, requested, binding] of [
  ["low", "accept", "45", "increase", "insufficient_stimulus", 4, 7, "exact"],
  ["low", "reject", "45", "increase", "insufficient_stimulus", 3, 6, "exact"],
  ["low", "accept", "32", "increase", "insufficient_stimulus", 3, 7, "time_limit"],
  ["moderate", "accept", "45", "maintain", "productive", 3, 6, "exact"],
  ["", "accept", "45", "defer_change", "insufficient_evidence", 3, 6, "exact"],
]) {
  test(`adaptation with ${stimulus || "no"} feedback, ${action}, ${minutes} minutes`,
    async ({ page }) => {
      await page.locator("#adapt-stimulus").selectOption(stimulus);
      await page.locator("#adapt-choice").selectOption(action);
      await page.locator("#adapt-time").selectOption(minutes);
      await page.locator("#adapt-run").click();
      await expect(page.locator("#adapt-summary")).toContainText(`→ ${sets} fly sets`);
      const { proposal, session } = await output(page, "#adapt-output");
      expect(proposal).toMatchObject({ decision, reason });
      expect(session.realization).toMatchObject({
        binding, original_sets: 3, actual_sets: sets,
        requested_credit: requested * 1_000_000, achieved_credit: (sets + 3) * 1_000_000,
      });
      // This developer fixture deliberately supplies legacy minute estimates.
      // The athlete journal can opt into activity timing without repricing it.
      expect(session.plan.metrics.estimated_duration_minutes).toBe(20 + 4 * sets);
      expect(session.prescription.exercises.find(e => e.exerciseId === "fly").sets).toHaveLength(sets);
    });
}
