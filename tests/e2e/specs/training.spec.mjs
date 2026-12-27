import { test, expect } from "../test.mjs";
import { stored } from "./playground.mjs";

async function training(page) {
  await page.goto("./");
  const coach = page.locator("#coach");
  const click = async name => {
    await coach.getByRole("button", { name, exact: true }).click();
    await expect(coach).not.toHaveAttribute("inert", "");
    await expect(coach.getByRole("alert")).toHaveCount(0);
  };
  await click("Create athlete");
  return { coach, click, workout: async () => (await stored(page))[0].tracking.snapshot.workouts[0] };
}

test("pause, reorder, swap, skip and correct a prescribed workout", async ({ page }) => {
  const { coach, click, workout } = await training(page);
  await click("Generate workout");
  await click("Accept & start");
  const first = await workout();
  const [press, fly] = first.exercises;
  await coach.getByLabel("Current exercise").selectOption(fly.id);
  const edit = coach.getByText("Edit exercise & sets", { exact: true });
  await edit.click();
  const other = fly.exerciseId === "fly" ? "db-fly" : "fly";
  await coach.getByLabel("Replacement").selectOption(other);
  await click("Swap exercise");
  expect((await workout()).exercises[1]).toMatchObject({ exerciseId: other, substitutedFrom: fly.exerciseId });
  await edit.click();
  await click("Move exercise up");
  expect((await workout()).exercises.map(e => e.id)).toEqual([fly.id, press.id]);
  await click("Add set");
  await edit.click();
  await click("Move set up");
  const sets = (await workout()).exercises[0].sets;
  expect(sets.at(-1).id).toBe(fly.sets.at(-1).id);
  await edit.click();
  await click("Remove set");
  await click("Record set");
  const deadline = (await stored(page))[0].training.restUntil;
  await click("+15s");
  await click("Pause");
  await page.reload();
  await expect(coach.getByText("Resume workout")).toBeVisible();
  expect((await workout()).status).toBe("paused");
  expect((await stored(page))[0].training.restUntil).toBe(deadline + 15000);
  await click("Resume workout");
  await click("Skip rest");
  await coach.locator('.set-list [data-status="completed"]').click();
  await coach.getByLabel("Reps", { exact: true }).fill("6");
  await click("Save correction");
  const corrected = (await workout()).exercises[0].sets[0];
  expect(corrected.actualMetrics).toContainEqual({ code: "repetitions", value: { amount: "6", unit: "count" } });
  await edit.click();
  await click("Skip remaining sets");
  expect((await workout()).exercises[0].sets.slice(1).every(s => s.status === "skipped")).toBe(true);
  for (const set of press.sets) await click("Record set");
  await click("Finish & review");
  await click("Keep previous loads & advance");
  const [after] = await stored(page);
  expect(after.entries[0].completion.exercises[0]).toMatchObject({ exerciseId: other });
  expect(after.planning.state.revision).toBe(1);
});

test("unplanned catalog work survives restart without consuming the next prescription", async ({ page }) => {
  const { coach, click, workout } = await training(page);
  const [before] = await stored(page);
  await click("Start empty workout");
  await coach.getByLabel("Search exercises").fill("incline dumbbell press");
  await click("Add exercise");
  const [exercise] = (await workout()).exercises;
  expect(exercise.exerciseId).toBe("free-exercise-db:Incline_Dumbbell_Press");
  await coach.getByLabel("Load (lb)").fill("30");
  await coach.getByLabel("Reps", { exact: true }).fill("10");
  await coach.getByLabel("RIR", { exact: true }).fill("2");
  await click("Record set");
  await page.reload();
  await click("Add set");
  await expect(coach.getByLabel("Reps", { exact: true })).toHaveValue("10");
  await click("Record set");
  await click("Finish workout");
  const [after] = await stored(page);
  expect(after.planning).toEqual(before.planning);
  expect(after.entries).toHaveLength(1);
  const logged = after.entries[0].completion.exercises[0];
  expect(logged.exerciseId).toBe(exercise.exerciseId);
  expect(logged.sets).toHaveLength(2);
  expect(logged.sets[1].actualMetrics).toContainEqual({ code: "rir", value: { amount: "2", unit: "rir" } });
});

test("edited kilogram loads stay in history and can be evaluated in the program unit", async ({ page }) => {
  await page.goto("./");
  const coach = page.locator("#coach");
  await coach.getByLabel("Display loads").selectOption("kg");
  const click = async name => {
    await coach.getByRole("button", { name, exact: true }).click();
    await expect(coach).not.toHaveAttribute("inert", "");
    await expect(coach.getByRole("alert")).toHaveCount(0);
  };
  await click("Create athlete");
  await click("Generate workout");
  await click("Accept & start");
  const input = coach.getByLabel("Load (kg)", { exact: true });
  await input.fill("45");
  await click("Start rest");
  await expect(input).toHaveValue("45");
  const count = (await stored(page))[0].tracking.snapshot.workouts[0].exercises.flatMap(e => e.sets).length;
  for (let i = 0; i < count; i++) await click("Record set");
  await click("Finish & review");
  const { pending } = (await stored(page))[0];
  expect(pending.completion.exercises[0].sets[0].actualMetrics).toContainEqual({
    code: "load", value: { amount: "45", unit: "kg" },
  });
  expect(pending.evaluation.ok).toBe(true);
  await click("Accept progression & advance");
  expect(Object.keys((await stored(page))[0].lanes)).toContain("bench");
});
