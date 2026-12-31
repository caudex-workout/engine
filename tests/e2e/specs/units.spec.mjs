import { test, expect } from "../test.mjs";
import { stored } from "./playground.mjs";

test("library loads and increments keep their kilogram policy values across display changes", async ({ page }) => {
  await page.goto("./");
  const coach = page.locator("#coach");
  async function click(name) {
    await coach.getByRole("button", { name, exact: true }).click();
    await expect(coach).not.toHaveAttribute("inert", "");
  }
  await click("Track without a program");
  await page.goto("./#program");
  await expect(coach.getByRole("heading", { name: "Built-in rotations" })).toBeVisible();
  await coach.getByLabel("Built-in program").selectOption("full_body_2");
  await coach.getByLabel("Equipment kit").selectOption("barbell");
  const field = label => coach.getByLabel(label, { exact: true });
  await expect(field("Main load (lb)")).toHaveValue("44.092");
  await expect(field("Assistance load (lb)")).toHaveValue("11.023");
  await expect(field("Increment (lb)")).toHaveValue("5.512");
  await field("Increment (lb)").fill("0.001");
  await click("Preview rotation");
  await expect(coach.getByRole("alert")).toContainText("increment (lb)");
  await field("Main load (lb)").fill("50");
  await field("Assistance load (lb)").fill("15");
  await field("Increment (lb)").fill("2.5");
  await click("Preview rotation");
  await click("Start rotation workout");
  const [active] = await stored(page);
  const weights = { main: 22.68, support: 6.804, step: 1.134 };
  expect(active.training.rotation).toMatchObject(weights);
  const lifts = active.training.rotation.prescription.exercises;
  for (const lift of lifts) {
    expect(lift.programming.config.loadIncrement).toEqual({ amount: "1.134", unit: "kg" });
  }
  const before = Number(await field("Load (lb)").inputValue());
  await click("Increase load");
  expect(Number(await field("Load (lb)").inputValue())).toBeCloseTo(before + 2.5, 3);
  await click("Decrease load");
  for (const lift of lifts) for (const set of lift.sets) await click("Record set");
  await click("Finish workout");
  await page.goto("./#program");
  await click("Complete scheduled visit");
  const [saved] = await stored(page);
  expect(saved.entries[0].rotation.evaluation.ok).toBe(true);
  for (const unit of ["kg", "lb", "kg", "lb"]) {
    await page.goto("./#settings");
    await coach.getByLabel("Display loads").first().selectOption(unit);
    await click("Save preferences");
    await page.goto("./#program");
    await page.reload();
    const values = unit === "kg" ? ["22.68", "6.804", "1.134"] : ["50", "15", "2.5"];
    for (const [i, name] of ["Main load", "Assistance load", "Increment"].entries()) {
      await expect(field(name + " (" + unit + ")")).toHaveValue(values[i]);
    }
  }
  await click("Preview rotation");
  await click("Start rotation workout");
  const [resumed] = await stored(page);
  expect(resumed.training.rotation).toMatchObject(weights);
  expect(resumed.entries).toEqual(saved.entries);
});

test("saving a template after a unit switch preserves the exact unedited source load", async ({ page }) => {
  await page.goto("./");
  const coach = page.locator("#coach");
  async function click(name) {
    await coach.getByRole("button", { name, exact: true }).click();
    await expect(coach).not.toHaveAttribute("inert", "");
    await expect(coach.getByRole("alert")).toHaveCount(0);
  }
  const open = name => coach.locator("summary").filter({ hasText: name }).first().click();
  await click("Track without a program");
  await page.goto("./#exercises");
  await coach.getByLabel("Search exercises", { exact: true }).fill("Incline Dumbbell Press");
  await open("Incline Dumbbell Press");
  await open(/^Add to template$/);
  await coach.getByLabel("New template name", { exact: true }).fill("Garage day");
  await click("Add to template");
  await page.goto("./#templates");
  await open("Incline Dumbbell Press");
  await coach.getByLabel("Target load (lb)").fill("32.5");
  await click("Save targets");
  await page.goto("./#settings");
  await coach.getByLabel("Display loads").first().selectOption("kg");
  await click("Save preferences");
  await page.goto("./#templates");
  await open("Incline Dumbbell Press");
  await expect(coach.getByLabel("Target load (kg)")).toHaveValue("14.74");
  await coach.getByLabel("Target reps").fill("8");
  await click("Save targets");
  const [athlete] = await stored(page);
  expect(athlete.templates[0].exercises[0].sets[0].targetMetrics).toContainEqual({
    code: "load", value: { amount: "32.5", unit: "lb" },
  });
});
