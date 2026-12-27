import { test, expect } from "../test.mjs";
import { stored } from "./playground.mjs";

async function journal(page) {
  await page.goto("./");
  const coach = page.locator("#coach");
  const click = async name => {
    await coach.getByRole("button", { name, exact: true }).click();
    await expect(coach).not.toHaveAttribute("inert", "");
    await expect(coach.getByRole("alert")).toHaveCount(0);
  };
  const open = label => coach.locator("summary").filter({ hasText: label }).first().click();
  const search = async name => {
    await page.goto("./#exercises");
    await coach.getByLabel("Search exercises", { exact: true }).fill(name);
    await open(name);
  };
  await click("Track without a program");
  return { coach, open, click, search, athlete: async () => (await stored(page))[0] };
}

test("add library exercises to a template and start independent, revisioned copies", async ({ page }) => {
  const { coach, click, open, search, athlete } = await journal(page);
  await coach.getByRole("link", { name: "Templates", exact: true }).click();
  await coach.getByLabel("New template name", { exact: true }).fill("Quick circuit");
  await click("Create template");
  await search("Incline Dumbbell Press");
  await open(/^Add to template$/);
  await coach.getByRole("spinbutton", { name: "Sets", exact: true }).fill("2");
  await click("Add to template");
  await coach.getByRole("link", { name: "View templates" }).click();
  await open("Incline Dumbbell Press");
  await coach.getByLabel("Target reps").fill("8");
  await coach.getByLabel("Target load (lb)").fill("32.5");
  await click("Save targets");
  await page.reload();
  const [template] = (await athlete()).templates;
  expect(template.exercises[0].sets).toHaveLength(2);
  await click("Start template");
  const first = (await athlete()).tracking.snapshot.workouts[0];
  expect(first.origin).toBe("template");
  expect(first.provenance.template).toEqual({ templateId: template.id, templateRevision: template.revision });
  expect(first.exercises[0].sets.map(s => s.status)).toEqual(["open", "open"]);
  await expect(coach.getByLabel("Load (lb)")).toHaveValue("32.5");
  await expect(coach.getByLabel("Reps", { exact: true })).toHaveValue("8");
  await coach.getByLabel("Reps", { exact: true }).fill("7");
  await click("Record set");
  await click("Record set");
  await click("Finish workout");
  const [entry] = (await athlete()).entries;
  expect(entry.tracked.provenance).toEqual(first.provenance);
  expect(entry.completion.exercises[0].sets[0].actualMetrics).toContainEqual({
    code: "repetitions", value: { amount: "7", unit: "count" },
  });
  await page.goto("./#templates");
  await click("Start template");
  const second = (await athlete()).tracking.snapshot.workouts[0];
  expect(second.id).not.toBe(first.id);
  expect(second.exercises[0].id).not.toBe(first.exercises[0].id);
  expect(second.exercises[0].sets[0].id).not.toBe(first.exercises[0].sets[0].id);
  expect(second.exercises[0].sets[0].targetMetrics).toEqual(first.exercises[0].sets[0].targetMetrics);
  page.once("dialog", dialog => dialog.accept());
  await click("Abandon workout");
  await page.goto("./#templates");
  await open("Incline Dumbbell Press");
  await click("Remove from template");
  expect((await athlete()).templates[0].exercises).toEqual([]);
  expect((await athlete()).entries).toEqual([entry]);
});

test("archiving custom work keeps its template reference and blocks new starts", async ({ page }) => {
  const { coach, click, open, search, athlete } = await journal(page);
  await page.goto("./#exercises");
  await open("New custom exercise");
  await coach.getByLabel("Exercise name", { exact: true }).fill("Garage lever press");
  await click("Create exercise");
  await search("Garage lever press");
  await open(/^Add to template$/);
  await coach.getByRole("textbox", { name: "New template name", exact: true }).fill("Garage day");
  await click("Add to template");
  const [custom] = (await athlete()).customExercises;
  const [template] = (await athlete()).templates;
  expect(template.exercises[0].exerciseId).toBe(custom.id);
  await search("Garage lever press");
  await click("Archive exercise");
  await page.goto("./#templates");
  await expect(coach).toContainText("Archived");
  await expect(coach.getByRole("button", { name: "Start template" })).toBeDisabled();
  expect((await athlete()).templates).toEqual([template]);
  await page.goto("./#exercises");
  await coach.getByRole("combobox", { name: "Show", exact: true }).selectOption("archived");
  await open("Garage lever press");
  await click("Restore exercise");
  await page.goto("./#templates");
  await click("Start template");
  expect((await athlete()).tracking.snapshot.workouts[0].exercises[0].exerciseId).toBe(custom.id);
});
