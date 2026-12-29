import { test, expect } from "../test.mjs";
import { stored } from "./playground.mjs";

async function proposal(page) {
  await page.goto("./");
  const coach = page.locator("#coach");
  const click = async name => {
    await coach.getByRole("button", { name, exact: true }).click();
    await expect(coach).not.toHaveAttribute("inert", "");
    await expect(coach.getByRole("alert")).toHaveCount(0);
  };
  await click("Create athlete & start guided program");
  await click("Generate workout");
  const [before] = await stored(page);
  async function add() {
    await coach.getByText("Add exercise", { exact: true }).filter({ visible: true }).click();
    await coach.getByLabel("Search exercises").fill("Dumbbell calf raise");
    await coach.getByLabel("Exercise to add").selectOption("dumbbell-calf-raise");
    await click("Add exercise");
  }
  return { coach, click, add, before };
}

test("preview edits survive additions, removal, reload and canceled changes without starting", async ({ page }) => {
  const { coach, click, add, before } = await proposal(page);
  const first = coach.locator("article").first();
  await first.getByText("Edit targets", { exact: true }).click();
  await first.getByLabel("Set 1 reps").fill("17");
  await add();
  await page.reload();
  await expect(coach.getByRole("heading", { name: "Dumbbell calf raise" })).toBeVisible();
  await expect(first.getByLabel("Set 1 reps")).toHaveValue("17");
  await click("Remove exercise");
  await expect(coach.getByRole("heading", { name: "Dumbbell calf raise" })).toHaveCount(0);
  const [edited] = await stored(page);
  expect(edited.preview.result).toEqual(before.preview.result);
  expect(edited.tracking).toBeUndefined();
  expect(edited.planning).toEqual(before.planning);
  await click("Change constraints");
  const [canceled] = await stored(page);
  expect(canceled.preview).toBeUndefined();
  expect(canceled.workoutId).toBeUndefined();
  expect(canceled.lanes).toEqual(before.lanes);
});

test("substitutions and extras start once after a failed write and retain the original prescription", async ({ page }) => {
  const { coach, click, add, before } = await proposal(page);
  await add();
  const extra = coach.locator("article").last();
  await extra.getByText("Edit targets", { exact: true }).click();
  await extra.getByLabel("Reps", { exact: true }).first().fill("19");
  const first = coach.locator("article").first();
  await first.locator("summary").filter({ hasText: "Swap exercise" }).click();
  await first.getByLabel("Search alternatives").fill("Dumbbell lunge");
  await first.getByRole("combobox", { name: "Replacement", exact: true }).selectOption("dumbbell-lunge");
  await click("Swap exercise");
  await page.reload();
  await expect(first.getByRole("heading")).toHaveText("Dumbbell lunge");
  const previous = await stored(page);
  await page.evaluate(() => {
    const put = IDBObjectStore.prototype.put;
    IDBObjectStore.prototype.put = function (...args) {
      if (this.name !== "athletes") return put.apply(this, args);
      IDBObjectStore.prototype.put = put;
      throw new DOMException("Test storage limit", "QuotaExceededError");
    };
  });
  await coach.getByRole("button", { name: "Accept & start" }).click();
  await expect(coach.getByRole("alert")).toContainText(/not saved/i);
  expect(await stored(page)).toEqual(previous);
  await click("Accept & start");
  await page.reload();
  await expect(coach.getByRole("button", { name: "Record set", exact: true })).toBeVisible();
  const [after] = await stored(page);
  const [workout] = after.tracking.snapshot.workouts;
  const original = before.preview.result.recommendation.exercises;
  expect(after.preview.result).toEqual(before.preview.result);
  expect(workout.prescription.map(e => e.exerciseId)).toEqual(original.map(e => e.exerciseId));
  expect(workout.exercises.map(e => e.exerciseId)).toEqual([
    "dumbbell-lunge", ...original.slice(1).map(e => e.exerciseId), "dumbbell-calf-raise",
  ]);
  expect(workout.exercises[0].substitutedFrom).toBe(original[0].exerciseId);
  expect(workout.exercises.at(-1).sets[0].targetMetrics).toContainEqual({
    code: "repetitions", value: { amount: "19", unit: "count" },
  });
});

test("a timed preview addition keeps its own programming and never receives program credit", async ({ page }) => {
  const { coach, click, before } = await proposal(page);
  await coach.locator("summary").filter({ hasText: "Add exercise" }).click();
  await coach.getByLabel("Search exercises").fill("Plank");
  await coach.getByLabel("Exercise to add").selectOption("free-exercise-db:Plank");
  await click("Add exercise");
  const extra = coach.locator("article").last();
  await expect(extra).toContainText("Starter targets");
  await extra.getByText("Edit targets", { exact: true }).click();
  await extra.getByLabel("Duration seconds").first().fill("45");
  await click("Save preview edits");
  await page.reload();
  await expect(extra).toContainText("Your target · 0:45");
  await click("Accept & start");
  const [active] = await stored(page);
  const [workout] = active.tracking.snapshot.workouts;
  const plank = workout.exercises.at(-1);
  expect(active.training.independent[plank.id].programming.stateId).toBe("extra:" + plank.exerciseId);
  expect(active.training.dynamic[plank.sets[0].id].targetMetrics[0].value.amount).toBe("30");
  expect(plank.sets[0].targetMetrics[0].value.amount).toBe("45");
  for (const exercise of workout.exercises) for (const set of exercise.sets) await click("Record set");
  await click("Finish & review");
  await click("Save workout");
  const [after] = await stored(page);
  expect(after.entries[0].prescription).toEqual(before.preview.result.recommendation);
  expect(after.entries[0].completion.exercises.at(-1).sets[0].actualMetrics[0].value.amount).toBe("45");
  expect(after.lanes["extra:" + plank.exerciseId]).toBeUndefined();
});
