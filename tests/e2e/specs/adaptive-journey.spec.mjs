import { test, expect } from "../test.mjs";
import { stored } from "./playground.mjs";

const reps = metrics => Number(metrics.find(m => m.code === "repetitions").value.amount);
const targets = athlete => athlete.preview.result.recommendation.exercises
  .find(e => e.exerciseId === "bench").sets.map(set => reps(set.targetMetrics));

test("actual reps drive next bench targets and correcting a miss reverses the increase", async ({ page }) => {
  await page.clock.setFixedTime(new Date("2026-06-01T09:00:00Z"));
  await page.goto("./");
  const coach = page.locator("#coach");
  const athlete = async () => (await stored(page))[0];
  const click = async name => {
    await coach.getByRole("button", { name, exact: true }).click();
    await expect(coach).not.toHaveAttribute("inert", "");
    await expect(coach.getByRole("alert")).toHaveCount(0);
  };
  await coach.getByText("Schedule, exercises & progression", { exact: true }).first().click();
  await coach.getByLabel("Program progression").selectOption("double");
  await click("Create athlete & start guided program");
  await page.goto("./#settings");
  await coach.getByText("Schedule, exercises & progression", { exact: true }).first().click();
  await coach.getByLabel("Fly preference").selectOption("none");
  await click("Save preferences");
  await page.goto("./#today");
  await click("Generate workout");
  const initial = await athlete();
  const original = targets(initial);
  expect(original).toEqual([8, 8, 8]);
  const goal = original[0];
  await coach.getByText("Edit targets", { exact: true }).click();
  await coach.getByLabel("Set 1 reps").fill(String(goal - 1));
  await click("Accept & start");
  const actual = coach.getByLabel("Reps", { exact: true });
  await expect(actual).toHaveValue(String(goal - 1));
  await actual.fill(String(goal + 2));
  await click("Record set");
  await click("Record set");
  await click("Record set");
  await click("Finish & review");
  const review = await athlete();
  expect(review.lanes).toEqual({});
  await click("Save workout");
  await page.reload();
  const saved = await athlete();
  const [entry] = saved.entries;
  expect(entry.prescription).toEqual(initial.preview.result.recommendation);
  expect(reps(entry.tracked.exercises[0].sets[0].targetMetrics)).toBe(goal - 1);
  expect(entry.completion.exercises[0].sets.map(s => reps(s.actualMetrics))).toEqual([goal + 2, goal, goal]);
  expect(saved.lanes["bench-double"].data.exercises[0].targetRepetitions).toBe(goal + 1);
  await click("Generate workout");
  await click("Accept volume");
  const advanced = await athlete();
  expect(targets(advanced)).toEqual(original.map(n => n + 1));

  await page.goto("./#history");
  await coach.locator("summary").filter({ hasText: "Completed" }).click();
  await coach.getByText("Correct a set", { exact: true }).click();
  await actual.fill(String(goal - 3));
  let warning;
  page.once("dialog", dialog => {
    warning = dialog.message();
    return dialog.accept();
  });
  await click("Save correction");
  expect(warning).toContain("before this workout for Bench press");
  expect(warning).not.toContain("bench-double");
  await page.reload();
  const corrected = await athlete();
  expect(corrected.planning).toEqual(advanced.planning);
  expect(corrected.preview).toBeUndefined();
  expect(corrected.lanes).toEqual({});
  expect(corrected.entries).toHaveLength(1);
  expect(corrected.entries[0].completion.exercises[0].sets.map(s => reps(s.actualMetrics)))
    .toEqual([goal - 3, goal, goal]);
  await page.goto("./#today");
  await click("Generate workout");
  await click("Accept volume");
  const reconciled = await athlete();
  expect(reconciled.preview.historyWarning).toBeUndefined();
  expect(targets(reconciled)).toEqual(original);
  const replay = reconciled.log.findLast(event => event.operation === "recommendProgram").input.history.workouts;
  expect(replay).toHaveLength(1);
  const first = replay[0].exercises[0].sets[0];
  expect(reps(first.targetMetrics)).toBe(goal);
  expect(reps(first.actualMetrics)).toBe(goal - 3);
  expect(reps(reconciled.entries[0].completion.exercises[0].sets[0].targetMetrics)).toBe(goal - 1);
  await click("Accept & start");
  await page.reload();
  await expect(actual).toHaveValue(String(goal));
  const continued = await athlete();
  expect(continued.tracking.snapshot.workouts[0].exercises[0].sets.map(s => reps(s.targetMetrics)))
    .toEqual(original);
  expect(continued.entries[0].completion).toEqual(corrected.entries[0].completion);
});

test("an accepted RPE target survives a switch to double progression and back", async ({ page }) => {
  await page.goto("./");
  const coach = page.locator("#coach");
  const click = async name => {
    await coach.getByRole("button", { name, exact: true }).click();
    await expect(coach).not.toHaveAttribute("inert", "");
    await expect(coach.getByRole("alert")).toHaveCount(0);
  };
  await coach.getByText("Schedule, exercises & progression", { exact: true }).first().click();
  await click("Create athlete & start guided program");
  await page.goto("./#settings");
  await coach.getByText("Schedule, exercises & progression", { exact: true }).first().click();
  await coach.getByLabel("Fly preference").selectOption("none");
  await click("Save preferences");
  await page.goto("./#today");
  await click("Generate workout");
  await click("Accept & start");
  for (let i = 0; i < 3; i++) await click("Record set");
  await click("Finish & review");
  await click("Save workout");
  const [saved] = await stored(page);
  expect(saved.lanes.bench.data.exercises[0].estimatedOneRepMax).toBeTruthy();
  await page.goto("./#exercises");
  await coach.getByLabel("Search exercises").fill("Bench press");
  await coach.locator("summary").filter({ hasText: /^Bench press$/ }).first().click();
  await expect(coach.getByLabel("Bench press starting max (lb)")).toHaveValue("135");
  await coach.getByLabel("Progression for Bench press").selectOption("rpe");
  await click("Save progression");
  const [explicit] = await stored(page);
  expect(explicit.config.guidedPolicies.upper.overrides.bench).toBe("rpe");
  expect(explicit.config.progressions).toEqual(saved.config.progressions);
  expect(explicit.planning).toEqual(saved.planning);
  await coach.locator("summary").filter({ hasText: /^Bench press$/ }).first().click();
  await coach.getByLabel("Progression for Bench press").selectOption("");
  await click("Save progression");
  await page.goto("./#settings");
  const method = coach.getByRole("combobox", { name: "Program progression" });
  for (const value of ["double", "rpe"]) {
    await method.selectOption(value);
    await expect(coach.getByRole("spinbutton", { name: /starting max/ })).toHaveCount(0);
    page.once("dialog", dialog => dialog.accept());
    await click("Save preferences");
    expect((await stored(page))[0].lanes).toEqual(saved.lanes);
  }
  await page.goto("./#today");
  await click("Generate workout");
  const [resumed] = await stored(page);
  const request = resumed.log.findLast(event => event.operation === "recommendProgram").input;
  expect(request.program.exercises[0].progression.state).toEqual(saved.lanes.bench);
});
