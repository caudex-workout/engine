import { readFile } from "node:fs/promises";
import { test, expect } from "../test.mjs";
import { stored } from "./playground.mjs";

async function journal(page) {
  await page.goto("./");
  const root = page.locator("#coach");
  const athlete = async () => (await stored(page))[0];
  const click = async name => {
    await root.getByRole("button", { name, exact: true }).click();
    await expect(root).not.toHaveAttribute("inert", "");
    await expect(root.getByRole("alert")).toHaveCount(0);
  };
  const open = name => root.getByText(name, { exact: true }).click();
  const equipment = async () => {
    await page.goto("./#settings");
    await open("Equipment & load increments");
  };
  return { root, athlete, click, open, equipment };
}

test("equipment and increments reach selection and the scheduled program", async ({ page }) => {
  const { root, athlete, click, open, equipment } = await journal(page);
  await root.getByRole("combobox", { name: "Program", exact: true }).selectOption("full-body");
  await click("Create athlete & start guided program");
  await equipment();
  await root.getByRole("checkbox", { name: "Cable", exact: true }).uncheck();
  await root.getByRole("checkbox", { name: "Adjustable bench", exact: true }).uncheck();
  await root.getByLabel("Barbell increment (lb)", { exact: true }).fill("10");
  await click("Save equipment");
  await page.reload();
  await open("Equipment & load increments");
  await expect(root.getByRole("checkbox", { name: "Cable", exact: true })).not.toBeChecked();
  await expect(root.getByLabel("Barbell increment (lb)", { exact: true })).toHaveValue("10");
  await page.goto("./#exercises");
  await root.getByLabel("Search exercises", { exact: true }).fill("Incline Dumbbell Press");
  const incline = root.locator("summary").filter({ hasText: /^Incline Dumbbell Press$/ });
  await expect(incline).toHaveCount(1);
  await root.getByRole("combobox", { name: "Availability", exact: true }).selectOption({ label: "My equipment" });
  await expect(incline).toHaveCount(0);
  await page.goto("./#today");
  await click("Generate workout");
  const state = await athlete();
  const request = state.log.findLast(e => e.operation === "recommendProgram").input;
  const equipmentItems = request.athleteProfile.locations[0].equipment;
  expect(equipmentItems.map(e => e.equipmentId)).not.toContain("cable");
  const increment = { amount: "10", unit: "lb" };
  expect(equipmentItems.find(e => e.equipmentId === "barbell").minimumLoadIncrement).toEqual(increment);
  const squat = request.program.exercises.find(e => e.exerciseId === "squat");
  expect(squat.progression.methodology.config.loadIncrement).toEqual(increment);
  const target = state.preview.result.recommendation.exercises.find(e => e.exerciseId === "squat").sets[0];
  expect(Number(target.targetMetrics.find(m => m.code === "load").value.amount)).toBe(50);
});

test("a custom lift progresses by its equipment increment without enrolling in a program", async ({ page }) => {
  const { root, athlete, click, open, equipment } = await journal(page);
  await click("Track without a program");
  await equipment();
  await root.getByRole("checkbox", { name: "Adjustable bench", exact: true }).uncheck();
  await root.getByLabel("Barbell increment (lb)", { exact: true }).fill("10");
  await root.getByLabel("Dumbbell increment (lb)", { exact: true }).fill("2.5");
  await click("Save equipment");
  await page.goto("./#exercises");
  await open("New custom exercise");
  const name = "Garage dumbbell press";
  await root.getByLabel("Exercise name", { exact: true }).fill(name);
  await root.getByRole("combobox", { name: "Primary muscle", exact: true }).selectOption("chest");
  await open("Secondary muscles");
  for (const name of ["Shoulders", "Triceps"]) await root.getByRole("checkbox", { name, exact: true }).check();
  await open("Modalities");
  await root.getByRole("checkbox", { name: "Cardio", exact: true }).check();
  await open("Equipment setup 1");
  await root.getByRole("checkbox", { name: "Barbell", exact: true }).check();
  await root.getByRole("checkbox", { name: "Adjustable bench", exact: true }).check();
  await click("Add alternative setup");
  await root.getByRole("checkbox", { name: "Dumbbell", exact: true }).check();
  await root.getByRole("checkbox", { name: "Flat bench", exact: true }).check();
  await click("Create exercise");
  const [lift] = (await athlete()).customExercises;
  const inspect = async () => {
    await page.goto("./#exercises");
    await root.getByLabel("Search exercises", { exact: true }).fill(name);
    await open(name);
  };
  await inspect();
  await click("Start with this exercise");
  await root.getByLabel("Load (lb)", { exact: true }).fill("30");
  await root.getByLabel("Reps", { exact: true }).fill("12");
  await click("Record set");
  for (let i = 0; i < 2; i++) {
    await click("Add set");
    await click("Record set");
  }
  await click("Finish workout");
  const [entry] = (await athlete()).entries;
  expect(entry.completion.exercises[0].exerciseId).toBe(lift.id);
  expect(entry.extras[0].knowledge).toEqual(lift.knowledge);
  await page.goto("./#progress");
  for (const credit of ["Chest · 3", "Shoulders · 1.5", "Triceps · 1.5"]) {
    await expect(root.getByText(credit, { exact: true })).toBeVisible();
  }
  // Barbell + flat bench is a cross-pair. Neither setup is complete.
  await equipment();
  await root.getByRole("checkbox", { name: "Dumbbell", exact: true }).uncheck();
  await click("Save equipment");
  await inspect();
  await expect(root.getByRole("button", { name: "Suggest next load" })).toHaveCount(0);
  await root.getByRole("combobox", { name: "Availability", exact: true }).selectOption("yes");
  await expect(root).toContainText("No matches");
  await equipment();
  await root.getByRole("checkbox", { name: "Dumbbell", exact: true }).check();
  await click("Save equipment");
  await inspect();
  await click("Suggest next load");
  await expect(root).toContainText("32.5 lb");
  await click("Start with suggested sets");
  const started = await athlete();
  const workout = started.tracking.snapshot.workouts[0];
  expect(workout.origin).toBe("recommendation");
  expect(workout.exercises[0].exerciseId).toBe(lift.id);
  expect(workout.exercises[0].sets).toHaveLength(3);
  await expect(root.getByLabel("Load (lb)", { exact: true })).toHaveValue("32.5");
  await expect(root.getByLabel("Reps", { exact: true })).toHaveValue("8");
  for (let i = 0; i < 3; i++) await click("Record set");
  await click("Finish workout");
  const after = await athlete();
  expect(after.entries[0]).toEqual(entry);
  expect(after.entries[1].prescription.exercises[0].exerciseId).toBe(lift.id);
  expect(after.planning).toBeUndefined();
  await page.goto("./#settings");
  const download = page.waitForEvent("download");
  await click("Export backup");
  const path = await (await download).path();
  expect(JSON.parse(await readFile(path, "utf8")).version).toBe(2);
  page.once("dialog", dialog => dialog.accept());
  await click("Delete athlete");
  page.once("dialog", dialog => dialog.accept());
  await root.getByLabel("Restore backup").setInputFiles(path);
  await expect.poll(async () => (await athlete())?.customExercises).toEqual([lift]);
  expect((await athlete()).entries).toEqual(after.entries);
});

test("a barbell alone cannot satisfy the guided bench slot", async ({ page }) => {
  const { root, athlete, click } = await journal(page);
  await root.getByRole("combobox", { name: "Program", exact: true }).selectOption("full-body");
  await click("Create athlete & start guided program");
  const before = await athlete();
  await root.getByRole("combobox", { name: "Unavailable today" }).selectOption("flat-bench");
  await root.getByRole("button", { name: "Generate workout" }).click();
  await expect(root.getByRole("alert")).toContainText("Check today’s time and equipment");
  const after = await athlete();
  expect(after.preview).toBeUndefined();
  expect(after.planning).toEqual(before.planning);
});
