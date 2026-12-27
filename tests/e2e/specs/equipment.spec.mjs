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
  await click("Create athlete");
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
  await root.getByLabel("Dumbbell increment (lb)", { exact: true }).fill("2.5");
  await click("Save equipment");
  await page.goto("./#exercises");
  await open("New custom exercise");
  const name = "Garage dumbbell press";
  await root.getByLabel("Exercise name", { exact: true }).fill(name);
  await root.getByRole("combobox", { name: "Exercise equipment", exact: true }).selectOption("dumbbell");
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
});
