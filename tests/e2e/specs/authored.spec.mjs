import { createHash } from "node:crypto";
import { test, expect } from "../test.mjs";
import { stored } from "./playground.mjs";

async function split(page, withCollections = false, recording = "external_load") {
  const coach = page.locator("#coach");
  const athlete = async () => (await stored(page))[0];
  const button = name => coach.getByRole("button", { name, exact: true });
  const click = async name => {
    await button(name).click();
    await expect(coach).not.toHaveAttribute("inert", "");
    await expect(coach.getByRole("alert")).toHaveCount(0);
  };
  const template = name => coach.locator("article").filter({
    has: page.getByRole("heading", { name, exact: true }),
  });
  async function create(name, exercise, reps, load) {
    await coach.getByLabel("New template name", { exact: true }).fill(name);
    await click("Create template");
    const panel = template(name);
    await panel.getByText("Add exercise", { exact: true }).click();
    await panel.getByLabel("Search exercises").fill(exercise);
    await panel.getByLabel("Exercise to add").selectOption({ label: exercise });
    await click("Add exercise");
    await panel.locator("summary").filter({ hasText: exercise }).click();
    await panel.getByLabel("Target reps").fill(reps);
    if (load) await panel.getByLabel("Target load (lb)").fill(load);
    await click("Save targets");
  }
  async function start(reps) {
    await click("Preview program workout");
    await click("Start program workout");
    await expect(coach.getByLabel("Reps", { exact: true })).toHaveValue(reps);
  }
  async function finish(decision) {
    await click("Record set");
    await click("Finish workout");
    await click(decision);
  }

  await page.goto("./");
  await expect(page.locator("#offline-status")).toContainText("Offline ready");
  await coach.getByLabel("Name", { exact: true }).fill("Rae");
  await click("Track without a program");
  await page.goto("./#exercises");
  const open = text => coach.locator("summary").filter({ hasText: text }).first().click();
  await open("New custom exercise");
  await coach.getByLabel("Exercise name", { exact: true }).fill("Bench cable fly");
  await coach.getByLabel("Record performance").selectOption(recording);
  await coach.getByRole("combobox", { name: "Primary muscle", exact: true }).selectOption("chest");
  await open("Secondary muscles");
  await coach.getByRole("checkbox", { name: "Shoulders", exact: true }).check();
  await open("Modalities");
  await coach.getByRole("checkbox", { name: "Cardio", exact: true }).check();
  await open("Equipment setup 1");
  for (const name of ["Cable", "Flat bench"]) {
    await coach.getByRole("checkbox", { name, exact: true }).check();
  }
  await click("Create exercise");
  if (withCollections) {
    await page.goto("./#settings");
    await open("Equipment & load increments");
    await click("New collection");
    const field = name => coach.getByLabel(name, { exact: true });
    await field("Collection name").fill("Studio");
    await field("Cable").check();
    await field("Flat bench").check();
    await click("Save equipment");
    await open("Equipment & load increments");
    await coach.getByRole("combobox", { name: "Inspect collection", exact: true }).selectOption({ label: "Studio" });
    await click("Duplicate collection");
    await field("Collection name").fill("Annex");
    await field("Flat bench").uncheck();
    await click("Save equipment");
  }
  await page.goto("./#templates");
  await create("Lower", "Bodyweight Squat", "8");
  await create("Upper", "Bench cable fly", "10", "20");
  await page.goto("./#program");
  await click("New program");
  await coach.getByLabel("Program name", { exact: true }).fill("My split");
  const { templates } = await athlete();
  for (const source of templates) {
    await coach.getByRole("combobox", { name: "Workout template", exact: true }).selectOption(source.id);
    await click("Add workout");
  }
  await coach.getByLabel("Bodyweight Squat targets").selectOption("adaptive");
  await click("Save program");
  const [program] = (await athlete()).authoredPrograms;
  expect(program.roles.map(r => r.template)).toEqual(templates);
  return { athlete, button, click, coach, template, start, finish, templates, program };
}

test("tracker v1 · offline split, limited equipment, correction, restore and undo",
  async ({ page, context }, info) => {
    test.setTimeout(60_000);
    const day = Date.UTC(2026, 11, 1, 15);
    await page.clock.setFixedTime(day);
    const { athlete, button, click, coach, template, start, finish, templates, program } = await split(page, true);
    const minutes = coach.getByLabel("Program time limit (min)");
    await minutes.fill("1");
    await button("Preview program workout").click();
    await expect(coach.getByRole("alert")).toContainText(/time limit/i);
    await expect(button("Start program workout")).toHaveCount(0);
    await minutes.fill("45");
    await start("8");

    // Editing the source affects neither the open session nor future visits to this definition.
    await page.goto("./#templates");
    const lower = template("Lower");
    await lower.locator("summary").filter({ hasText: "Bodyweight Squat" }).click();
    await lower.getByLabel("Target reps").fill("15");
    await click("Save targets");
    await page.goto("about:blank");
    await context.setOffline(true);
    expect((await page.goto("./#today")).fromServiceWorker()).toBe(true);
    await expect(coach.getByLabel("Reps", { exact: true })).toHaveValue("8");
    expect((await athlete()).authoredPrograms).toEqual([program]);
    await page.clock.setFixedTime(day + 60_000);
    await click("Pause");
    await page.reload();
    await page.clock.setFixedTime(day + 120_000);
    await click("Resume workout");
    await click("Add set");
    await expect(coach.getByLabel("Reps", { exact: true })).toHaveValue("8");
    await click("Remove set");
    await click("Record set");
    await coach.locator("summary").filter({ hasText: /^Add exercise$/ }).click();
    await coach.getByLabel("Search exercises").fill("Plank");
    await coach.getByLabel("Exercise to add").selectOption("free-exercise-db:Plank");
    await click("Add exercise");
    await click("Apply suggested targets");
    const draft = (await athlete()).tracking.snapshot.workouts[0];
    const plank = draft.exercises.at(-1);
    expect(plank.sets[0].targetMetrics).toEqual([
      { code: "duration", value: { amount: "30", unit: "s" } },
    ]);
    expect(plank.sets).toHaveLength(3);
    for (const index of plank.sets.keys()) {
      await page.clock.setFixedTime(day + 150_000 + index * 90_000);
      await click("Record set");
    }
    await click("Finish workout");
    await click("Count as extra workout");
    const held = await athlete();
    expect(held.config.name).toBe("Rae");
    const { activeMs, elapsedMs } = held.entries[0].tracked.timing;
    expect(elapsedMs - activeMs).toBe(60_000);
    expect(held.entries[0].completion.exercises).toHaveLength(2);
    await page.clock.setFixedTime(day + 2 * 86400000);
    await page.goto("./#upcoming");
    await expect(coach.getByRole("heading", { name: program.name })).toBeVisible();
    await expect(coach.getByRole("combobox", { name: /rotation/i })).toHaveCount(0);
    await expect(coach).toContainText("Next · Visit 1");
    await expect(coach).toContainText("Projected · Visit 2");
    await expect(coach).toContainText("Bench cable fly");
    expect(await athlete()).toEqual(held);
    await page.goto("./#program");
    await start("8");
    await finish("Complete scheduled visit");
    const [, first] = (await athlete()).entries;
    expect(first.rotation.accepted).toBe(true);
    expect(first.rotation.evaluation.progressionStateProposals[0].state.data.target).toBe(9);

    const gear = coach.getByLabel("Switch equipment");
    await page.clock.setFixedTime(day + 4 * 86400000);
    const [studio, annex] = held.collections;
    await gear.selectOption(annex.id);
    await expect(gear).toHaveValue(annex.id);
    await button("Preview program workout").click();
    await expect(coach.getByRole("alert")).toContainText(/equipment|cable/i);
    await expect(button("Start program workout")).toHaveCount(0);
    await gear.selectOption(studio.id);
    await expect(gear).toHaveValue(studio.id);
    await start("10");
    await expect(coach.getByLabel("Load (lb)", { exact: true })).toHaveValue("20");
    await finish("Complete scheduled visit");
    const upper = (await athlete()).entries.at(-1);
    const [custom] = (await athlete()).customExercises;
    expect(upper.rotation.catalog.find(item => item.id === custom.id)).toMatchObject({
      knowledge: custom.knowledge, muscleContributions: custom.muscleContributions,
    });
    expect(upper.prescription.exercises[0].sets[0].targetMetrics).toEqual(
      templates[1].exercises[0].sets[0].targetMetrics);
    await page.reload();
    await start("9");
    page.once("dialog", dialog => dialog.accept());
    await click("Abandon workout");

    await page.goto("./#history");
    await coach.locator("summary").filter({ hasText: /Completed.*Bodyweight Squat/ }).click();
    await coach.getByText("Correct a set", { exact: true }).click();
    await coach.getByRole("spinbutton", { name: "Reps", exact: true }).fill("6");
    page.once("dialog", dialog => dialog.accept());
    await click("Save correction");
    await page.reload();
    const [, corrected, later] = (await athlete()).entries;
    expect(corrected.rotation.superseded).toBe(true);
    expect(corrected.prescription).toEqual(first.prescription);
    expect(later.completion).toEqual(upper.completion);
    await page.goto("./#upcoming");
    await expect(coach).toContainText("Next · Visit 3");
    await expect(coach).toContainText("Bodyweight Squat · 1 set · first set 8 reps");
    await expect(coach).toContainText("Bench cable fly");
    await page.goto("./#progress");
    await expect(coach).toContainText("Chest · 1");
    await expect(coach).toContainText("Heaviest set · 20 lb × 10");
    await coach.getByRole("combobox", { name: "Exercise", exact: true })
      .selectOption(templates[0].exercises[0].exerciseId);
    await expect(coach.locator("article .bar").filter({ hasText: "6 reps" })).toHaveCount(1);
    await page.goto("./#settings");
    const saved = await athlete();
    const backup = info.outputPath("tracker-v1.json");
    const download = page.waitForEvent("download");
    await click("Export backup");
    await (await download).saveAs(backup);
    await page.goto("./#program");
    await start("8");
    await click("Pause");
    const displaced = await athlete();
    await page.goto("./#settings");
    page.once("dialog", dialog => dialog.accept());
    await coach.getByLabel("Restore backup").setInputFiles(backup);
    await expect.poll(async () => Boolean((await athlete()).training)).toBe(false);
    await page.reload();
    const restored = await athlete();
    expect(restored).toEqual({ ...saved, stamp: restored.stamp, revision: restored.revision });
    page.once("dialog", dialog => dialog.accept());
    await click("Undo last restore");
    await page.reload();
    const undone = await athlete();
    expect(undone).toEqual({ ...displaced, stamp: undone.stamp, revision: undone.revision });
    await page.goto("./#today");
    await click("Resume workout");
    await finish("Complete scheduled visit");
    expect((await athlete()).entries.at(-1).rotation.accepted).toBe(true);
  });

test("revising or deleting a split leaves its duplicate, prior visit and source templates independent",
  async ({ page }) => {
    const { athlete, click, coach, template, start, finish, templates, program } = await split(page);
    await start("8");
    await finish("Complete scheduled visit");
    const { entries } = await athlete();
    await click("Duplicate program");
    await click("Move workout up");
    await click("Save program");
    const [original, copy] = (await athlete()).authoredPrograms;
    expect(original).toEqual(program);
    expect(copy.id).not.toBe(program.id);
    expect(copy.roles).toEqual(program.roles.toReversed());

    await page.goto("./#templates");
    const lower = template("Lower");
    await lower.getByText("Manage template").click();
    await lower.getByLabel("Template name", { exact: true }).fill("Legs");
    await click("Rename template");
    await page.goto("./#program");
    await template(program.name).getByRole("button", { name: "Edit program" }).click();
    await click("Use latest revision");
    await expect(coach.getByLabel("Bodyweight Squat targets")).toHaveValue("inherit");
    await expect(coach.getByLabel("Default targets")).toHaveValue("fixed");
    page.once("dialog", dialog => dialog.accept());
    await click("Save program");
    const [edited, unchanged] = (await athlete()).authoredPrograms;
    expect(edited.id).not.toBe(program.id);
    expect(edited.roles[0].template.displayName).toBe("Legs");
    expect(unchanged).toEqual(copy);

    page.once("dialog", dialog => dialog.accept());
    await template(program.name).getByRole("button", { name: "Delete program" }).click();
    await expect(template(program.name)).toHaveCount(0);
    await page.reload();
    const saved = await athlete();
    expect(saved.authoredPrograms).toEqual([copy]);
    expect(saved.templates[1]).toEqual(templates[1]);
    expect(saved.entries).toEqual(entries);
    await start("10");
  });

test("repeating a mixed template keeps fixed targets and separate adaptive lanes per position",
  async ({ page }) => {
    const { athlete, click, coach, template, start, finish, templates } = await split(page);
    await page.goto("./#templates");
    const lower = template("Lower");
    await lower.getByText("Add exercise", { exact: true }).click();
    await lower.getByLabel("Search exercises").fill("Bench cable fly");
    await click("Add exercise");
    await lower.locator("summary").filter({ hasText: "Bench cable fly" }).click();
    await lower.getByRole("spinbutton", { name: "Target reps" }).fill("12");
    await lower.getByRole("spinbutton", { name: "Target load (lb)" }).fill("25");
    await click("Save targets");
    await page.goto("./#program");
    await click("Edit program");
    await click("Use latest revision");
    await coach.getByRole("button", { name: "Remove workout" }).last().click();
    await coach.getByRole("combobox", { name: "Workout template" }).selectOption(templates[0].id);
    await click("Add workout");
    for (const mode of await coach.getByLabel("Bodyweight Squat targets").all()) {
      await mode.selectOption("adaptive");
    }
    await click("Save program");
    for (let role = 0; role < 2; role++) {
      await start("8");
      await click("Record set");
      await expect(coach.getByLabel("Reps", { exact: true })).toHaveValue("12");
      await finish("Complete scheduled visit");
    }
    const lanes = (await athlete()).entries.map(({ rotation }) => {
      expect(rotation.accepted).toBe(true);
      expect(rotation.evaluation.progressionStateProposals).toHaveLength(1);
      return rotation.evaluation.progressionStateProposals[0].stateId;
    });
    expect(new Set(lanes).size).toBe(2);
    await start("9");
  });

test("deleting a program while training preserves the workout without offering obsolete advancement",
  async ({ page }) => {
    const { athlete, click, coach, start, finish, program } = await split(page);
    await start("8");
    await page.goto("./#program");
    page.once("dialog", dialog => dialog.accept());
    await click("Delete program");
    await page.goto("./#today");
    await finish("Keep workout in history");
    await page.reload();
    const saved = await athlete();
    expect(saved.authoredPrograms).toEqual([]);
    expect(saved.entries[0].rotation.selection.id).toBe(program.id);
    expect(saved.entries[0].rotation.decision).toBe("hold");
    expect(saved.entries[0].completion.exercises).toHaveLength(1);
    await expect(coach.getByText("Continue " + program.name)).toHaveCount(0);
  });

test("loaded adaptive targets progress from a custom exercise across rounds", async ({ page }) => {
  const { athlete, click, coach, start, finish } = await split(page);
  await click("Edit program");
  await coach.getByRole("button", { name: "Remove workout" }).first().click();
  await coach.getByLabel("Bench cable fly targets").selectOption("adaptive");
  await click("Save program");
  await start("10");
  await finish("Complete scheduled visit");
  const { rotation } = (await athlete()).entries[0];
  expect(rotation.accepted).toBe(true);
  await start("10");
  const load = await coach.getByLabel("Load (lb)", { exact: true }).inputValue();
  expect(Number(load)).toBeGreaterThan(20);
});

test("missing equipment does not prevent confirming a missed authored workout", async ({ page }) => {
  const { athlete, click, coach, start, finish } = await split(page, true);
  await start("8");
  await finish("Complete scheduled visit");
  const saved = await athlete();
  const gear = coach.getByLabel("Switch equipment");
  const annex = saved.collections.find(c => c.name === "Annex");
  await gear.selectOption(annex.id);
  await expect(gear).toHaveValue(annex.id);
  await page.goto("./#today");
  await coach.getByRole("button", { name: "Preview program workout" }).click();
  await expect(coach.getByRole("alert")).toContainText(/equipment|cable/i);
  page.once("dialog", dialog => dialog.accept());
  await click("Mark visit as missed");
  const after = await athlete();
  expect(after.entries).toHaveLength(2);
  expect(after.entries[0]).toEqual(saved.entries[0]);
  expect(after.entries[1].rotation).toMatchObject({
    missed: true, decision: "advance", proposal: { explanation_code: "program.transition.explicit_skip" }, before: saved.entries[0].rotation.next,
  });
  expect(after.entries[1].completion).toBeUndefined();
  await page.reload();
  await start("9");
});

test("a followed program keeps rest days, targets and position across preference edits", async ({ page }) => {
  const { athlete, click, coach, template, start, finish } = await split(page);
  await click("Edit program");
  await coach.getByRole("button", { name: "Remove workout" }).first().click();
  await coach.getByLabel("Programming strategy").selectOption("double");
  await coach.getByLabel("Default targets").selectOption("adaptive");
  await coach.getByLabel("Rest days after workout").selectOption("2");
  await click("Save program");
  const [definition] = (await athlete()).authoredPrograms;
  expect(definition).toMatchObject({ strategy: "double", roles: [{ restDays: 2, modes: ["adaptive"] }] });
  await template(definition.name).getByRole("button", { name: "Follow program" }).click();
  await expect(coach).not.toHaveAttribute("inert", "");
  await page.goto("./#today");
  const selected = await athlete();
  expect(selected.activeProgramId).toBe(definition.id);
  expect(selected.entries).toEqual([]);
  await expect(coach.getByRole("heading", { name: definition.name })).toBeVisible();
  await start("10");
  await finish("Complete scheduled visit");
  const [first] = (await athlete()).entries;
  expect(first.rotation.evaluation.progressionStateProposals[0].state.data.target).toBe(11);
  await page.goto("./#program");
  await expect(coach).toContainText("2 rest days before the next workout");
  await click("Finish rest day");
  await page.reload();
  await expect(coach).toContainText("1 rest day before the next workout");
  await expect(coach.getByRole("button", { name: "Preview program workout" })).toHaveCount(0);
  await click("Edit program");
  await coach.getByLabel("Program name", { exact: true }).fill("Once every three days");
  await coach.getByLabel("Default time limit (min)").fill("42");
  await click("Save program");
  const revised = await athlete();
  expect(revised.activeProgramId).toBe(definition.id);
  expect(revised.authoredPrograms[0]).toMatchObject({ id: definition.id, minutes: 42 });
  await page.goto("./#upcoming");
  await expect(coach).toContainText("Rest days before the next workout · 1");
  expect(await athlete()).toEqual(revised);
  await page.goto("./#program");
  await click("Finish rest day");
  await expect(coach.getByLabel("Program time limit (min)")).toHaveValue("42");
  await start("11");
  const resumed = await athlete();
  expect(resumed.entries).toHaveLength(1);
  expect(resumed.training.rotation.before).toEqual(first.rotation.next);
  expect(resumed.training.rotation.minutes).toBe(42);
});

test("a restored rotation replays the same visit after its source template is deleted",
  async ({ page }, info) => {
    const { athlete, click, coach, start, finish, template } = await split(page);
    await start("8");
    await finish("Complete scheduled visit");
    await page.goto("./#templates");
    await template("Upper").getByText("Manage template").click();
    page.once("dialog", dialog => dialog.accept());
    await click("Delete template");
    await page.goto("./#settings");
    const saved = await athlete();
    const backup = info.outputPath("program.json");
    const download = page.waitForEvent("download");
    await click("Export backup");
    await (await download).saveAs(backup);
    await page.goto("./#program");
    await expect(coach.getByText(/source deleted/)).toBeVisible();
    await start("10");
    await finish("Complete scheduled visit");
    const displaced = await athlete();
    const original = displaced.entries[1].rotation;
    expect(original.planner).toEqual({ model: "authored", version: 1 });
    await page.goto("./#settings");
    page.once("dialog", dialog => dialog.accept());
    await coach.getByLabel("Restore backup").setInputFiles(backup);
    await expect.poll(async () => (await athlete()).entries.length).toBe(1);
    const restored = await athlete();
    expect(restored).toEqual({ ...saved, stamp: restored.stamp, revision: restored.revision });
    await page.reload();
    page.once("dialog", dialog => dialog.accept());
    await click("Undo last restore");
    const undone = await athlete();
    expect(undone).toEqual({ ...displaced, stamp: undone.stamp, revision: undone.revision });
    page.once("dialog", dialog => dialog.accept());
    await coach.getByLabel("Restore backup").setInputFiles(backup);
    await expect.poll(async () => (await athlete()).entries.length).toBe(1);
    await page.goto("./#program");
    await start("10");
    const replay = (await athlete()).training.rotation;
    expect(replay.before).toEqual(original.before);
    expect(replay.next).toEqual(original.next);
    expect(replay.prescription).toEqual(original.prescription);
    await finish("Complete scheduled visit");
    await start("9");
  });

test("a legacy authored backup retains pinned workouts and accepted targets without a saved selection",
  async ({ page }) => {
    const { athlete, click, coach, start, finish, program } = await split(page);
    await start("8");
    await finish("Complete scheduled visit");
    const saved = await athlete();
    const data = structuredClone(saved);
    delete data.activeProgramId;
    delete data.entries[0].rotation.planner;
    delete data.entries[0].rotation.proposal;
    delete data.authoredPrograms[0].strategy;
    for (const role of data.authoredPrograms[0].roles) delete role.restDays;
    const sha256 = createHash("sha256").update(JSON.stringify(data)).digest("hex");
    const backup = { format: "caudex-training", version: 2, athlete: data, sha256 };
    await page.goto("./#settings");
    page.once("dialog", dialog => dialog.accept());
    await coach.getByLabel("Restore backup").setInputFiles({
      name: "legacy-program.json", mimeType: "application/json", buffer: Buffer.from(JSON.stringify(backup)),
    });
    await expect.poll(async () => (await athlete()).stamp).not.toBe(saved.stamp);
    await page.goto("./#program");
    await expect(coach).toContainText(program.name);
    await start("10");
    const resumed = await athlete();
    expect(resumed.training.rotation.before).toEqual(saved.entries[0].rotation.next);
    expect(resumed.entries).toEqual(data.entries);
    expect(resumed.training.rotation.planner).toEqual({ model: "authored", version: 1 });
    expect(resumed.config).toEqual(saved.config);
    await finish("Complete scheduled visit");
    await start("9");
  });

test("restore rejects mismatched program pins, modes, lanes and cursors before replacement",
  async ({ page }) => {
    const { athlete, coach, start, finish } = await split(page);
    await start("8");
    await finish("Complete scheduled visit");
    await page.goto("./#settings");
    const original = await athlete();
    for (const damage of [
      row => { row.entries[0].rotation.planner.model = "recipe"; },
      row => { row.entries[0].rotation.planner.version++; },
      row => { row.templates[0].exercises[0].exerciseId = "missing-lift"; },
      row => { row.authoredPrograms[0].roles[0].template.revision++; },
      row => {
        row.templates[0].exercises[0].sets[0].targetMetrics[0].value.amount = "12";
        row.authoredPrograms[0].roles[0].template = structuredClone(row.templates[0]);
      },
      row => { row.entries[0].rotation.members[0].sets = []; },
      row => { row.entries[0].rotation.next.definition.id.bytes = "wrong-program"; },
      row => { row.authoredPrograms[0].roles[1].modes[0] = "unknown"; },
      row => { row.authoredPrograms[0].defaultMode = "unknown"; },
      row => { row.authoredPrograms[0].strategy = "unknown"; },
      row => { row.authoredPrograms[0].roles[0].restDays = 8; },
      row => { row.authoredPrograms[0].roles[0].restDays = -1; },
      row => { row.authoredPrograms[0].minutes = 241; },
      row => { row.activeProgramId = "missing-program"; },
      row => { row.entries[0].rotation.restTaken = 8; },
      row => { row.authoredPrograms[0].roles[0].inherited[0] = true; },
      row => { row.entries[0].rotation.evaluation.progressionStateProposals[0].state.data.target = 0; },
      row => { row.entries[0].rotation.proposal.occurrence_id.bytes = "another-turn"; },
      row => { row.entries[0].rotation.proposal.explanation_code = "program.transition.explicit_skip"; },
      row => { row.entries.push(structuredClone(row.entries[0])); row.entries[1].completion.id += "-copy"; },
      row => { row.entries[0].rotation.next.session_cursor = 100; },
      row => { row.entries[0].rotation.next.session_cursor = 0; },
      row => { row.entries[0].rotation.next.microcycle_index++; },
      row => { row.authoredPrograms[0].roles[0].modes[0] = "fixed"; },
    ]) {
      const data = structuredClone(original);
      damage(data);
      const sha256 = createHash("sha256").update(JSON.stringify(data)).digest("hex");
      const backup = { format: "caudex-training", version: 2, athlete: data, sha256 };
      await coach.getByLabel("Restore backup").setInputFiles({
        name: "program.json", mimeType: "application/json", buffer: Buffer.from(JSON.stringify(backup)),
      });
      await expect(coach).not.toHaveAttribute("inert", "");
      await expect(coach.getByRole("alert")).toContainText("Invalid or incompatible Caudex backup");
      expect(await athlete()).toEqual(original);
    }
  });

test("a full rotation preserves timed and varied sets without proposing rep progression",
  async ({ page }) => {
    const { athlete, button, click, coach, template, templates } = await split(page);
    await page.goto("./#templates");
    const lower = template("Lower");
    const open = () => lower.locator("summary").filter({ hasText: "Bodyweight Squat" }).click();
    await open();
    await lower.getByRole("spinbutton", { name: "Sets", exact: true }).fill("2");
    await click("Save targets");
    await open();
    await lower.getByLabel("Edit targets for").selectOption("set1");
    await lower.getByLabel("Target reps").fill("");
    await lower.getByLabel("Target duration seconds").fill("45");
    await click("Save targets");
    const source = (await athlete()).templates[0];
    expect(source.exercises[0].sets[1].targetMetrics[0].code).toBe("duration");
    await page.goto("./#program");
    await click("Edit program");
    await click("Use latest revision");
    await expect(coach.getByLabel("Bodyweight Squat targets")).toHaveCount(0);
    await coach.getByRole("combobox", { name: "Workout template" }).selectOption(templates[0].id);
    for (let count = 2; count < 16; count++) await click("Add workout");
    await expect(button("Add workout")).toBeDisabled();
    await click("Save program");
    await click("Preview program workout");
    await click("Start program workout");
    await page.reload();
    const saved = await athlete();
    expect(saved.authoredPrograms[0].roles).toHaveLength(16);
    const [lift] = saved.training.rotation.prescription.exercises;
    expect(lift.sets).toEqual(source.exercises[0].sets);
    expect(lift.programming).toBeUndefined();
  });

test("authored defaults preserve overrides and Exercises can restore inheritance", async ({ page }) => {
  const { coach, athlete, click, program } = await split(page);
  await click("Edit program");
  await coach.getByLabel("Default targets").selectOption("adaptive");
  await click("Save program");
  const [saved] = (await athlete()).authoredPrograms;
  expect(saved.roles.map(role => role.modes)).toEqual([["adaptive"], ["adaptive"]]);
  expect(saved.roles.map(role => role.inherited)).toEqual([[false], [true]]);
  await click("Duplicate program");
  await click("Save program");
  const copy = (await athlete()).authoredPrograms[1];
  await page.goto("./#exercises");
  await coach.getByLabel("Search exercises").fill("Bodyweight Squat");
  const open = () => coach.locator("summary").filter({ hasText: /^Bodyweight Squat$/ }).click();
  await open();
  const targets = coach.getByRole("combobox", { name: "My split targets", exact: true });
  await expect(targets).toHaveValue("adaptive");
  for (const choice of ["fixed", "inherit"]) {
    await targets.selectOption(choice);
    page.once("dialog", dialog => dialog.accept());
    await click("Save targets for " + program.name);
    await open();
    await expect(targets).toHaveValue(choice);
    const [changed, unchanged] = (await athlete()).authoredPrograms;
    expect(unchanged).toEqual(copy);
    expect(changed.roles[0].modes).toEqual([choice === "inherit" ? "adaptive" : "fixed"]);
    expect(changed.roles[0].inherited).toEqual([choice === "inherit"]);
  }
});

test("retained load and rep targets cannot enable adaptation for timed exercise definitions", async ({ page }) => {
  const { coach, click, athlete } = await split(page, false, "duration");
  await click("Edit program");
  await coach.getByLabel("Default targets").selectOption("adaptive");
  await expect(coach.getByLabel("Bench cable fly targets")).toHaveCount(0);
  await click("Save program");
  expect((await athlete()).authoredPrograms[0].roles[1].modes).toEqual(["fixed"]);
  await page.goto("./#exercises");
  await coach.getByLabel("Search exercises").fill("Bench cable fly");
  await coach.locator("summary").filter({ hasText: /^Bench cable fly$/ }).click();
  await expect(coach).toContainText("requires fixed targets");
  await expect(coach.getByRole("button", { name: "Save targets for My split" })).toHaveCount(0);
});

test("review precedes an override and same-named program revisions remain distinguishable", async ({ page }) => {
  const { coach, click, start, finish } = await split(page);
  const open = async () => {
    await page.goto("./#exercises");
    await coach.getByLabel("Search exercises").fill("Bodyweight Squat");
    await coach.locator("summary").filter({ hasText: /^Bodyweight Squat$/ }).click();
  };
  await start("8");
  await click("Record set");
  await click("Finish workout");
  await open();
  await expect(coach).toContainText("Review the finished visit");
  await expect(coach.getByRole("button", { name: "Save targets for My split" })).toHaveCount(0);
  await page.goto("./#program");
  await click("Complete scheduled visit");
  await open();
  await coach.getByRole("combobox", { name: "My split targets" }).selectOption("fixed");
  page.once("dialog", dialog => dialog.accept());
  await click("Save targets for My split");
  await page.goto("./#program");
  await start("8");
  await finish("Complete scheduled visit");
  await page.goto("./#progress");
  const options = coach.getByRole("combobox", { name: "Program filter" }).locator("option");
  await expect(options).toHaveText(["All workouts", "My split · authored · 1 of 2", "My split · authored · 2 of 2"]);
});
