import { createHash } from "node:crypto";
import { test, expect } from "../test.mjs";
import { stored } from "./playground.mjs";

async function setup(page) {
  const coach = page.locator("#coach");
  const click = async name => {
    await coach.getByRole("button", { name, exact: true }).click();
    await expect(coach).not.toHaveAttribute("inert", "");
    await expect(coach.getByRole("alert")).toHaveCount(0);
  };
  const select = (name, value) => coach.getByRole("combobox", { name, exact: true }).selectOption(value);
  const open = name => coach.getByText(name, { exact: true }).click();
  const search = text => coach.getByLabel("Search exercises", { exact: true }).fill(text);
  await page.goto("./");
  await click("Track without a program");
  await page.goto("./#exercises");
  await expect(coach.getByRole("heading", { name: "Exercises" })).toBeVisible();
  return { coach, click, select, open, search, athlete: async () => (await stored(page))[0] };
}

test("catalog filters intersect, exercise preferences govern selection and exclusions can be reversed", async ({ page }) => {
  const { coach, click, select, open, search, athlete } = await setup(page);
  await search("RDL");
  await expect(coach.getByText("Dumbbell Romanian deadlift", { exact: true })).toBeVisible();
  await search("incline db press");
  await expect(coach.getByText("Incline Dumbbell Press", { exact: true })).toBeVisible();
  await search("Incline_Dumbbell_Press");
  await select("Muscle group", "chest");
  await select("Movement pattern", "horizontal-push");
  await select("Modality", "external_load");
  await select("Equipment", "dumbbell");
  const name = "Incline Dumbbell Press";
  await expect(coach.getByText(name, { exact: true })).toBeVisible();
  await select("Equipment", "barbell");
  await expect(coach).toContainText("No matches");
  await click("Clear filters");
  await search(name);
  await open(name);
  await expect(coach.locator("details[open] li").first()).toBeVisible();
  await select("Preference", "preferred");
  await click("Save preference");
  await select("Show", "preferred");
  await open(name);
  const id = "free-exercise-db:Incline_Dumbbell_Press";
  expect((await athlete()).preferences[id]).toBe("preferred");
  await select("Preference", "excluded");
  await click("Save preference");
  await page.goto("./#today");
  await click("Start empty workout");
  await search(name);
  const picker = coach.getByLabel("Exercise to add");
  await expect(picker.locator('option[value="' + id + '"]')).toHaveCount(0);
  await expect(picker.getByRole("option", { name: "Hammer Grip Incline DB Bench Press" })).toHaveCount(1);
  await search("no matching exercise");
  await expect(picker).toBeDisabled();
  await page.goto("./#exercises");
  await select("Show", "excluded");
  await open(name);
  await expect(coach.getByRole("button", { name: "Add to workout" })).toHaveCount(0);
  await select("Preference", "");
  await click("Save preference");
  await click("Clear filters");
  await search(name);
  await open(name);
  await click("Add to workout");
  expect((await athlete()).tracking.snapshot.workouts[0].exercises[0].exerciseId).toBe(id);
});

test("custom identities survive edits, archived history keeps its original name and unused exercises can be deleted", async ({ page }) => {
  const { coach, click, select, open, search, athlete } = await setup(page);
  await open("New custom exercise");
  await coach.getByLabel("Exercise name", { exact: true }).fill("Half kneeling press");
  await coach.getByLabel("Aliases", { exact: true }).fill("HKP, Half-kneeling DB");
  await select("Primary muscle", "shoulders");
  await select("Exercise movement", "vertical-push");
  await open("Equipment setup 1");
  await coach.getByRole("checkbox", { name: "Dumbbell", exact: true }).check();
  await click("Create exercise");
  const [exercise] = (await athlete()).customExercises;
  expect(exercise.id).toMatch(/^custom:/);
  await page.goto("./#today");
  await click("Start empty workout");
  await search("hkp");
  await click("Suggestions");
  await expect(coach.getByLabel("Exercise to add")).toHaveValue(exercise.id);
  await click("Add exercise");
  await coach.getByLabel("Reps", { exact: true }).fill("9");
  await coach.getByLabel("Load (lb)").fill("30");
  await click("Record set");
  await click("Finish workout");
  const [entry] = (await athlete()).entries;
  expect(entry.completion.exercises[0].exerciseId).toBe(exercise.id);
  await page.goto("./#exercises");
  await search("Half kneeling DB");
  await open(exercise.name);
  await expect(coach).toContainText("Recent performance");
  await expect(coach).toContainText("9 reps");
  await open("Edit exercise");
  await expect(coach.getByRole("combobox", { name: "Primary muscle" })).toBeDisabled();
  await coach.getByLabel("Exercise name", { exact: true }).fill("Kneeling shoulder press");
  await click("Save changes");
  const [renamed] = (await athlete()).customExercises;
  expect(renamed.id).toBe(exercise.id);
  await open(renamed.name);
  await click("Archive exercise");
  await select("Show", "archived");
  await open(renamed.name);
  await expect(coach).toContainText("cannot be permanently deleted");
  await expect(coach.getByRole("button", { name: "Delete permanently" })).toHaveCount(0);
  await page.goto("./#history");
  await coach.locator("summary").filter({ hasText: "Completed" }).click();
  await expect(coach.getByRole("heading", { name: exercise.name })).toBeVisible();
  expect((await athlete()).entries[0]).toEqual(entry);
  await page.goto("./#progress");
  await expect(coach).toContainText("Shoulders");
  await expect(coach).toContainText("30 lb × 9");
  await page.goto("./#settings");
  const download = page.waitForEvent("download");
  await click("Export backup");
  const path = await (await download).path();
  page.once("dialog", dialog => dialog.accept());
  await click("Delete athlete");
  page.once("dialog", dialog => dialog.accept());
  await coach.getByLabel("Restore backup").setInputFiles(path);
  await expect.poll(async () => (await athlete())?.customExercises).toEqual([{ ...renamed, archived: true }]);
  expect((await athlete()).entries[0]).toEqual(entry);
  await page.goto("./#exercises");
  await open("New custom exercise");
  await coach.getByLabel("Exercise name", { exact: true }).fill("Unused test");
  await click("Create exercise");
  await open("Unused test");
  await click("Archive exercise");
  await open("Unused test");
  page.once("dialog", dialog => dialog.accept());
  await click("Delete permanently");
  expect((await athlete()).customExercises.map(item => item.id)).toEqual([exercise.id]);
  await expect.poll(() => page.evaluate(() => document.body.scrollWidth <= innerWidth)).toBe(true);
});

test("a missing support filters out a lift until the complete catalog is restored", async ({ page }) => {
  const { coach, click, open, search } = await setup(page);
  await page.goto("./#settings");
  await open("Equipment & load increments");
  await coach.getByRole("checkbox", { name: "Adjustable bench", exact: true }).uncheck();
  await click("Save equipment");
  await page.goto("./#today");
  await click("Start empty workout");
  await search("Incline Dumbbell Press");
  const match = coach.getByLabel("Exercise to add")
    .locator('option[value="free-exercise-db:Incline_Dumbbell_Press"]');
  await expect(match).toHaveCount(1);
  await click("My equipment");
  await expect(match).toHaveCount(0);
  await click("Suggestions");
  await expect(match).toHaveCount(0);
  await click("All exercises");
  await expect(match).toHaveCount(1);
  await expect(coach.getByLabel("Search exercises")).toHaveValue("Incline Dumbbell Press");
});

test("rank available exercises and substitute through the packaged engine", async ({ page }) => {
  const { coach, click, open, athlete } = await setup(page);
  await page.goto("./#today");
  await click("Start empty workout");
  await click("Suggestions");
  await expect(coach.getByLabel("Exercise to add")).toBeEnabled();
  await expect(coach).toContainText("compatible matches using your equipment");
  await coach.getByLabel("Search exercises", { exact: true }).fill("Bench press");
  await expect(coach.getByRole("button", { name: "Suggestions" })).toHaveAttribute("aria-pressed", "true");
  await click("All exercises");
  await coach.getByLabel("Exercise to add").selectOption("bench");
  await click("Add exercise");
  await open("Edit exercise & sets");
  const group = coach.getByRole("group", { name: "Choose a replacement" });
  const query = group.getByLabel("Search alternatives");
  const choice = group.getByRole("combobox", { name: "Replacement", exact: true });
  await expect(choice.locator('option[value="bench"]')).toHaveCount(0);
  await query.fill("squat");
  await choice.selectOption("squat");
  await query.fill("no such exercise");
  await expect(choice).toBeDisabled();
  await expect(choice).toHaveValue("");
  await expect(group.getByRole("status")).toContainText("No matches");
  await group.getByRole("button", { name: "Clear filters" }).click();
  await expect(query).toHaveValue("");
  await expect(choice).toBeEnabled();
  await click("Suggested alternatives");
  const replacement = await coach.getByRole("combobox", { name: "Replacement", exact: true }).inputValue();
  expect(replacement).toBeTruthy();
  expect(replacement).not.toBe("bench");
  await click("Swap exercise");
  expect((await athlete()).tracking.snapshot.workouts[0].exercises[0])
    .toMatchObject({ exerciseId: replacement, substitutedFrom: "bench" });
});

test("library preferences reach scheduled programming and invalidate conflicting previews", async ({ page }) => {
  await page.goto("./");
  const coach = page.locator("#coach");
  const click = async name => {
    await coach.getByRole("button", { name, exact: true }).click();
    await expect(coach).not.toHaveAttribute("inert", "");
  };
  await click("Create athlete & start guided program");
  const preference = async (name, level) => {
    await page.goto("./#exercises");
    await coach.getByLabel("Search exercises", { exact: true }).fill(name);
    await coach.getByText(name, { exact: true }).click();
    await coach.getByRole("combobox", { name: "Preference", exact: true }).selectOption(level);
    await click("Save preference");
    await page.goto("./#today");
  };
  await preference("Dumbbell fly", "preferred");
  await click("Generate workout");
  const [planned] = await stored(page);
  expect(planned.preview.result.recommendation.exercises.map(e => e.exerciseId)).toContain("db-fly");
  await preference("Bench press", "excluded");
  expect((await stored(page))[0].preview).toBeUndefined();
  await click("Generate workout");
  await expect(coach.getByRole("alert")).toContainText("Bench press is excluded");
  expect((await stored(page))[0].planning).toEqual(planned.planning);
});

test("custom setups, modalities and muscle roles survive authoring and filtering", async ({ page }) => {
  const { coach, click, select, open, athlete } = await setup(page);
  const name = "Twin setup press";
  const check = label => coach.getByRole("checkbox", { name: label, exact: true }).check();
  await open("New custom exercise");
  await coach.getByLabel("Exercise name", { exact: true }).fill(name);
  await select("Primary muscle", "chest");
  await open("Secondary muscles");
  await expect(coach.getByRole("checkbox", { name: "Chest" })).toBeDisabled();
  await check("Shoulders");
  await check("Triceps");
  await open("Modalities");
  await check("Powerlifting");
  await open("Equipment setup 1");
  await check("Barbell");
  await check("Flat bench");
  await click("Add alternative setup");
  await check("Dumbbell");
  await check("Adjustable bench");
  await click("Create exercise");
  const [lift] = (await athlete()).customExercises;
  expect(lift.knowledge.modalities).toEqual(expect.arrayContaining(["strength", "powerlifting"]));
  expect(lift.knowledge.loadingMode).toBe("external_load");
  expect(lift.knowledge.equipmentConfigurations).toEqual([
    ["barbell", "flat-bench"], ["dumbbell", "adjustable-bench"],
  ]);
  expect(lift.muscleContributions).toEqual([
    { muscleId: "caudex.muscle:chest", role: "primary" },
    { muscleId: "caudex.muscle:shoulders", role: "secondary" },
    { muscleId: "caudex.muscle:triceps", role: "secondary" },
  ]);
  await select("Equipment", "adjustable-bench");
  await select("Muscle group", "triceps");
  await select("Modality", "powerlifting");
  await select("Availability", "yes");
  await open(name);
  await expect(coach).toContainText("Barbell + Flat bench or Dumbbell + Adjustable bench");
  await open("Edit exercise");
  await open("Secondary muscles");
  await coach.getByRole("checkbox", { name: "Shoulders" }).uncheck();
  await select("Record performance", "distance_duration");
  await click("Save changes");
  const [edited] = (await athlete()).customExercises;
  expect(edited.muscleContributions).toEqual([lift.muscleContributions[0], lift.muscleContributions[2]]);
  expect(edited.knowledge.equipmentConfigurations).toEqual(lift.knowledge.equipmentConfigurations);
  expect(edited.knowledge.trackingDimensions.map(d => d.metricCode)).toEqual(["distance", "duration"]);
  expect(edited.knowledge.progressionCapabilities).toMatchObject({ externalLoad: false, duration: true });
  await select("Modality", "strength");
  await expect(coach.getByText(name, { exact: true })).toBeVisible();
  await select("Modality", "external_load");
  await expect(coach).toContainText("No matches");
  await select("Modality", "distance_duration");
  await open(name);
  await click("Start with this exercise");
  await coach.getByLabel("Distance (m)", { exact: true }).fill("200");
  await coach.getByLabel("Duration seconds", { exact: true }).fill("45");
  await click("Record set");
  await click("Finish workout");
  const [entry] = (await athlete()).entries;
  expect(entry.completion.exercises[0].sets[0].actualMetrics.map(m => m.code).sort()).toEqual(["distance", "duration"]);
  await page.goto("./#exercises");
  await open(name);
  await expect(coach.getByRole("button", { name: "Suggest next load" })).toHaveCount(0);
});

test("restore rejects conflicting custom facts and preserves legacy exercise definitions", async ({ page }) => {
  const { coach, click, select, open, athlete } = await setup(page);
  await open("New custom exercise");
  await coach.getByLabel("Exercise name", { exact: true }).fill("Legacy curl");
  await select("Primary muscle", "biceps");
  await click("Create exercise");
  const before = await athlete();
  await page.goto("./#settings");
  async function restore(exercise, version) {
    const data = { ...before, customExercises: [exercise] };
    const sha256 = createHash("sha256").update(JSON.stringify(data)).digest("hex");
    const backup = { format: "caudex-training", version, athlete: data, sha256 };
    await coach.getByLabel("Restore backup").setInputFiles({
      name: "custom.json", mimeType: "application/json", buffer: Buffer.from(JSON.stringify(backup)),
    });
    await expect(coach).not.toHaveAttribute("inert", "");
  }
  for (const corrupt of [
    item => item.muscleContributions.push({ ...item.muscleContributions[0], role: "secondary" }),
    item => item.knowledge.modalities.push("strength"),
    item => item.knowledge.equipmentConfigurations.push(["barbell", "flat-bench"], ["flat-bench", "barbell"]),
    item => { item.knowledge.progressionCapabilities.externalLoad = false; },
  ]) {
    const item = structuredClone(before.customExercises[0]);
    corrupt(item);
    await restore(item, 2);
    await expect(coach.getByRole("alert")).toContainText("backup");
    expect(await athlete()).toEqual(before);
  }
  const legacy = structuredClone(before.customExercises[0]);
  delete legacy.knowledge;
  legacy.equipmentIds = ["caudex.equipment:dumbbell"];
  page.once("dialog", dialog => dialog.accept());
  await restore(legacy, 1);
  await expect.poll(async () => (await athlete()).customExercises).toEqual([legacy]);
  await page.goto("./#exercises");
  await select("Availability", "yes");
  await select("Modality", "strength");
  await select("Equipment", "dumbbell");
  await open(legacy.name);
  await open("Edit exercise");
  await open("Equipment setup 1");
  await expect(coach.getByRole("checkbox", { name: "Dumbbell", exact: true })).toBeChecked();
});
