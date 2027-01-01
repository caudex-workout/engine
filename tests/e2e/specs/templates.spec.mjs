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

test("distance targets survive template restore and start with exact meter amounts", async ({ page }) => {
  const { coach, click, open, athlete } = await journal(page);
  await page.goto("./#templates");
  await coach.getByLabel("New template name", { exact: true }).fill("Bike intervals");
  await click("Create template");
  await open(/^Add exercise$/);
  await coach.getByLabel("Search exercises").fill("Air Bike");
  await click("Add exercise");
  await open("Air Bike");
  await coach.getByLabel("Target distance (m)").fill("245.50");
  await click("Save targets");
  await page.reload();
  await click("Start template");
  const [workout] = (await athlete()).tracking.snapshot.workouts;
  expect(workout.exercises[0].sets[0].targetMetrics).toEqual([
    { code: "distance", value: { amount: "245.50", unit: "m" } },
  ]);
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

test("save a varied workout, edit a copy and retain the original and history", async ({ page }) => {
  const { coach, click, open, athlete } = await journal(page);
  await click("Start empty workout");
  await coach.getByLabel("Exercise to add").selectOption("squat");
  await click("Add exercise");
  await open("Edit exercise & sets");
  await coach.getByLabel("Set type").selectOption("warmup");
  await expect(coach.getByText("Edit exercise & sets").locator("..")).not.toHaveAttribute("open", "");
  const load = coach.getByLabel("Load (lb)", { exact: true });
  const reps = coach.getByLabel("Reps", { exact: true });
  await load.fill("45");
  await reps.fill("10");
  await click("Record set");
  await click("Add set");
  await load.fill("135");
  await reps.fill("5");
  await coach.getByLabel("RPE", { exact: true }).fill("8");
  await click("Record set");
  await click("Finish workout");
  const [entry] = (await athlete()).entries;
  await page.goto("./#progress");
  await expect(coach).toContainText("Heaviest set · 135 lb × 5");
  await expect(coach).toContainText(/Estimated max · [\d.]+ lb/);

  await page.goto("./#history");
  await open("Manual workout");
  await open("Create template from workout");
  await coach.getByLabel("New template name").fill("Squat day");
  await click("Save as template");
  await coach.getByRole("link", { name: "View templates" }).click();
  const [original] = (await athlete()).templates;
  expect(original.exercises[0].sets).toEqual(entry.completion.exercises[0].sets.map(set => ({
    kind: set.kind, targetMetrics: set.actualMetrics,
  })));
  await open("Manage template");
  await coach.getByLabel("Copy name").fill("Light day");
  await click("Duplicate template");
  const copy = coach.locator("article").filter({ hasText: "Light day" });
  await copy.locator("summary").filter({ hasText: "Barbell squat" }).click();
  await copy.getByLabel("Edit targets for").selectOption("set1");
  await copy.getByLabel("Target load (lb)").fill("95");
  await click("Save targets");
  await copy.getByText("Manage template").click();
  await copy.getByLabel("Template name", { exact: true }).fill("Recovery day");
  await click("Rename template");
  await page.reload();
  const [unchanged, revised] = (await athlete()).templates;
  expect(unchanged).toEqual(original);
  expect(revised.id).not.toBe(original.id);
  expect(revised.displayName).toBe("Recovery day");
  expect(revised.exercises[0].sets[0]).toEqual(original.exercises[0].sets[0]);
  expect(revised.exercises[0].sets[1].targetMetrics).toContainEqual({
    code: "load", value: { amount: "95", unit: "lb" },
  });
  await coach.locator("article").filter({ hasText: "Recovery day" }).getByText("Manage template").click();
  page.once("dialog", dialog => dialog.accept());
  await click("Delete template");
  const saved = await athlete();
  expect(saved.templates).toEqual([original]);
  expect(saved.entries).toEqual([entry]);
});

test("move arrows follow the selected exercise and set across template and workout saves", async ({ page }) => {
  const { coach, click, open, search, athlete } = await journal(page);
  const button = name => coach.getByRole("button", { name, exact: true });
  const press = "Incline Dumbbell Press";
  const hinge = "Dumbbell Romanian deadlift";
  await search(press);
  await open(/^Add to template$/);
  await coach.getByRole("textbox", { name: "New template name", exact: true }).fill("Pair");
  await click("Add to template");
  await coach.getByRole("link", { name: "View templates" }).click();
  await search(hinge);
  await open(/^Add to template$/);
  await click("Add to template");
  await coach.getByRole("link", { name: "View templates" }).click();
  const [first, second] = (await athlete()).templates[0].exercises;
  await open(press);
  await expect(button("Move exercise up")).toHaveCount(0);
  await expect(button("Move exercise down")).toHaveText("↓");
  await click("Move exercise down");
  await expect(coach.locator("summary").filter({ hasText: press })).toBeFocused();
  await page.reload();
  expect((await athlete()).templates[0].exercises).toEqual([second, first]);
  await open(press);
  await expect(button("Move exercise down")).toHaveCount(0);
  await expect(button("Move exercise up")).toHaveText("↑");
  await click("Start template");
  const edit = coach.getByText("Edit exercise & sets", { exact: true });
  await edit.click();
  await expect(button("Move exercise up")).toHaveCount(0);
  await expect(button("Move exercise down")).toHaveText("↓");
  await click("Move exercise down");
  await expect(edit).toBeFocused();
  await click("Add set");
  const workout = async () => (await athlete()).tracking.snapshot.workouts[0];
  const [original, added] = (await workout()).exercises[1].sets;
  await edit.click();
  await expect(button("Move exercise down")).toHaveCount(0);
  await expect(button("Move set down")).toHaveCount(0);
  await expect(button("Move set up")).toHaveText("↑");
  await click("Move set up");
  await expect(edit).toBeFocused();
  await page.reload();
  const { exercises } = await workout();
  expect(exercises.map(e => e.exerciseId)).toEqual([first.exerciseId, second.exerciseId]);
  expect(exercises[1].sets.map(s => s.id)).toEqual([added.id, original.id]);
  await edit.click();
  await expect(button("Move set up")).toHaveCount(0);
  await expect(button("Move set down")).toHaveText("↓");
});

test("template pickers cancel, append and swap without changing a started copy", async ({ page }) => {
  const { coach, click, open, athlete } = await journal(page);
  await page.goto("./#exercises");
  await open("New custom exercise");
  await coach.getByLabel("Exercise name", { exact: true }).fill("Garage bench");
  await coach.getByLabel("Primary muscle").selectOption("chest");
  const check = name => coach.getByRole("checkbox", { name, exact: true }).check();
  await open("Secondary muscles");
  await check("Triceps");
  await open("Modalities");
  await check("Powerlifting");
  await open("Equipment setup 1");
  await check("Barbell");
  await check("Flat bench");
  await click("Create exercise");
  const [custom] = (await athlete()).customExercises;
  await page.goto("./#templates");
  await coach.getByLabel("New template name", { exact: true }).fill("Pair");
  await click("Create template");
  await open(/^Add exercise$/);
  await coach.getByLabel("Exercise to add").selectOption("squat");
  await coach.getByRole("spinbutton", { name: "Sets", exact: true }).fill("2");
  await click("Add exercise");
  await open("Barbell squat");
  await coach.getByLabel("Edit targets for").selectOption("set1");
  await coach.getByLabel("Target reps").fill("8");
  await click("Save targets");
  const [before] = (await athlete()).templates;
  await click("Start template");
  const started = (await athlete()).tracking.snapshot.workouts[0];
  await page.goto("./#templates");
  await open(/^Add exercise$/);
  await coach.getByLabel("Search exercises").fill("Garage bench");
  await click("My equipment");
  await expect(coach.getByLabel("Exercise to add")).toHaveValue(custom.id);
  await click("Cancel");
  expect((await athlete()).templates).toEqual([before]);
  await open(/^Add exercise$/);
  await coach.getByLabel("Search exercises").fill("Garage bench");
  await click("Suggestions");
  await click("Add exercise");
  await open("Barbell squat");
  await open(/^Swap exercise$/);
  await coach.getByRole("combobox", { name: "Replacement", exact: true }).selectOption("row");
  await click("Swap exercise");
  await page.reload();
  const saved = await athlete();
  expect(saved.templates[0].revision).toBe(before.revision + 2);
  expect(saved.templates[0].exercises).toEqual([
    { exerciseId: "row", sets: before.exercises[0].sets },
    { exerciseId: custom.id, sets: [{ kind: "working", targetMetrics: [] }] },
  ]);
  expect(saved.tracking.snapshot.workouts[0]).toEqual(started);
  expect(saved.customExercises).toEqual([custom]);
});
