import { createHash } from "node:crypto";
import { test, expect } from "../test.mjs";
import { stored } from "./playground.mjs";

async function training(page, onboarding = "Create athlete & start guided program") {
  await page.goto("./");
  const coach = page.locator("#coach");
  const click = async name => {
    await coach.getByRole("button", { name, exact: true }).click();
    await expect(coach).not.toHaveAttribute("inert", "");
    await expect(coach.getByRole("alert")).toHaveCount(0);
  };
  await click(onboarding);
  return { coach, click, workout: async () => (await stored(page))[0].tracking.snapshot.workouts[0] };
}

test("plateau review compares accepted occurrences with original targets without changing history", async ({ page }) => {
  const { coach, click } = await training(page);
  for (let visit = 0; visit < 3; visit++) {
    await click("Generate workout");
    if (visit) await click("Reject volume");
    const [athlete] = await stored(page);
    const lifts = athlete.preview.result.recommendation.exercises;
    if (visit) {
      const editor = coach.locator("summary").filter({ hasText: "Edit targets" }).nth(lifts.findIndex(l => l.exerciseId === "bench"));
      await editor.click();
      await editor.locator("..").getByLabel("Set 1 reps").fill("3");
    }
    await click("Accept & start");
    for (const lift of lifts) for (const set of lift.sets) await click("Record set");
    await click("Finish & review");
    await click("Save and keep targets");
  }
  const before = await stored(page);
  await page.goto("./#progress");
  await expect(coach).toContainText("3 of 3 resolved program sessions completed");
  await expect(coach).toContainText("Bench press · 3 comparable sessions");
  await expect(coach).toContainText("2 consecutive misses");
  await expect(coach).toContainText("Keep current targets");
  await expect(coach).not.toContainText("Review alternatives");
  expect(await stored(page)).toEqual(before);
});

test("Programs brings guided choices, saved programs and built-in choices together", async ({ page }) => {
  const { coach, click } = await training(page, "Track without a program");
  await page.locator("#tabs").getByRole("link", { name: "Programs" }).click();
  await expect(coach.getByRole("heading", { name: "Active program" })).toBeVisible();
  await expect(coach.getByRole("heading", { name: "My programs" })).toBeVisible();
  await expect(coach.getByRole("button", { name: "New program" })).toBeVisible();
  await expect(coach.getByLabel("Built-in program")).toBeVisible();
  await expect(coach.getByRole("link", { name: "Templates" })).toHaveAttribute("href", "#templates");
  await expect(coach.getByRole("link", { name: "Past workouts" })).toHaveAttribute("href", "#history");
  const choose = coach.getByText("Choose or change guided program", { exact: true });
  const guided = coach.getByRole("combobox", { name: "Program", exact: true });
  await choose.click();
  await guided.selectOption("full-body");
  await expect(coach.getByLabel("Program progression")).toHaveValue("double");
  expect((await stored(page))[0].planning).toBeUndefined();
  await click("Save guided program");
  await expect(coach).toContainText("Default progression · Double progression");
  await expect(coach).toContainText("Barbell squat · Double progression · inherited");
  await expect(coach.getByRole("link", { name: "Set exercise overrides" })).toHaveAttribute("href", "#exercises");
  const [saved] = await stored(page);
  await choose.click();
  await guided.selectOption("split");
  page.once("dialog", dialog => dialog.dismiss());
  await click("Save guided program");
  expect((await stored(page))[0].planning).toEqual(saved.planning);
  page.once("dialog", dialog => dialog.accept());
  await click("Save guided program");
  await page.reload();
  await expect(coach).toContainText("2 · lower");
  await expect(coach.getByLabel("Built-in program")).toBeVisible();
  const [after] = await stored(page);
  expect(after.config.program).toBe("split");
  expect(after.planning.planner).toEqual({ model: "structural", version: 1 });
  expect(after.pausedGuided["full-body"].planning.planner).toEqual(after.planning.planner);
  expect(after.planning.instance.id).not.toBe(saved.planning.instance.id);
  expect(after.entries).toEqual([]);
});

test("program discovery previews the installed programs without synthetic history", async ({ page }) => {
  const { coach } = await training(page, "Track without a program");
  await page.goto("./#program");
  await expect(coach.getByRole("heading", { name: "Built-in programs" })).toBeVisible();
  const selector = coach.getByLabel("Built-in program");
  const ids = await selector.locator("option").evaluateAll(options => options.map(o => o.value));
  expect(ids).toHaveLength(11);
  for (const id of ids) {
    await selector.selectOption(id);
    if (id === "rolling_recovered") await coach.getByLabel("Ready to train").selectOption("quads");
    await coach.getByRole("button", { name: "Preview workout" }).click();
    if (id === "intermediate_strength_hypertrophy") {
      await expect(coach.getByRole("alert")).toContainText("Log a completed set");
    } else {
      await expect(coach.getByRole("button", { name: "Start program workout" })).toBeVisible();
      if (id === "rolling_recovered") await expect(coach).toContainText("Legs");
    }
  }
  const [athlete] = await stored(page);
  expect(athlete.entries).toEqual([]);
  expect(athlete.workoutId).toBeUndefined();
});

test("a first-party rotation uses the chosen kit and waits for explicit advancement", async ({ page }) => {
  const { coach, click, workout } = await training(page, "Track without a program");
  async function library() {
    await page.goto("./#program");
    await expect(coach.getByLabel("Built-in program")).toBeVisible();
  }
  await library();
  const kit = coach.getByLabel("Equipment kit");
  await kit.selectOption("travel");
  await click("Preview workout");
  await click("Start program workout");
  const active = await workout();
  expect(active.exercises.length).toBeGreaterThan(0);
  for (const exercise of active.exercises) for (const set of exercise.sets) await click("Record set");
  await click("Finish workout");
  await page.reload();
  const [saved] = await stored(page);
  const [entry] = saved.entries;
  expect(entry.rotation.decision).toBeUndefined();
  expect(entry.rotation.selection.version).toBe(2);
  expect(entry.rotation.planner).toEqual({ model: "recipe", version: 1 });
  expect(entry.prescription.exercises.map(e => e.exerciseId)).toEqual(active.exercises.map(e => e.exerciseId));
  await page.goto("./#program");
  await expect(coach).toContainText("Targets for " + entry.rotation.role);
  await expect(coach).toContainText("Next visit · 2 · " + entry.rotation.nextRole);
  await click("Complete scheduled visit");
  await page.reload();
  await library();
  await expect(kit).toHaveValue("travel");
  await expect(coach).toContainText("Next visit · 2");
  const mode = coach.getByRole("combobox", { name: "Program progress", exact: true });
  const miss = coach.getByRole("button", { name: "Mark visit as missed" });
  await mode.selectOption("restart");
  await expect(miss).toBeHidden();
  await expect(coach).toContainText("Restart replaces visit 2");
  await click("Preview workout");
  await expect(coach).toContainText("Visit 1 · " + entry.rotation.role);
  await click("Dismiss preview");
  await mode.selectOption("resume");
  await expect(miss).toBeVisible();
  const minutes = coach.getByLabel("Time limit (min)");
  await minutes.fill("60");
  await click("Preview workout");
  await expect(coach).toContainText("of 60 min");
  await expect(coach).toContainText("Visit 2 · " + entry.rotation.nextRole);
  await minutes.fill(String(entry.rotation.minutes));
  await expect(coach.getByRole("button", { name: "Start program workout" })).toHaveCount(0);
  await kit.selectOption("dumbbell");
  await expect(coach).toContainText("Next visit · 2");
  await coach.getByRole("button", { name: "Preview workout", exact: true }).click();
  await expect(coach.getByRole("alert")).toContainText("Restart at visit 1");
  await expect(coach.getByRole("button", { name: "Start program workout" })).toHaveCount(0);
  await kit.selectOption("travel");
  await expect(coach).toContainText("Next visit · 2");
  await minutes.fill("60");
  await click("Preview workout");
  await expect(coach.getByRole("button", { name: "Start program workout" })).toBeVisible();
  const [after] = await stored(page);
  expect(after.entries[0].rotation.decision).toBe("advance");
  expect(after.entries[0].completion).toEqual(entry.completion);
  expect(after.planning).toBeUndefined();

  // Visit two has its own lanes. Decline those targets and return to the
  // first role, where its previously accepted rep target must still apply.
  await click("Start program workout");
  const second = await workout();
  const continued = (await stored(page))[0].training.rotation;
  expect(continued.before).toEqual(entry.rotation.next);
  expect(continued.definitionMinutes).toBe(entry.rotation.minutes);
  expect(continued.minutes).toBe(60);
  for (const exercise of second.exercises) for (const set of exercise.sets) await click("Record set");
  await click("Finish workout");
  await page.goto("./#program");
  await click("Keep targets & complete visit");
  await click("Preview workout");
  await click("Start program workout");
  const third = await workout();
  const proposed = entry.rotation.evaluation.progressionStateProposals[0].state.data;
  expect(third.exercises[0].exerciseId).toBe(proposed.exerciseId);
  expect(third.exercises[0].sets[0].targetMetrics).toContainEqual({
    code: "repetitions", value: { amount: String(proposed.target), unit: "count" },
  });
});

test("returning from a built-in program resumes guided volume, targets and cycle", async ({ page }) => {
  const { coach, click } = await training(page);
  await click("Generate workout");
  const lifts = (await stored(page))[0].preview.result.recommendation.exercises;
  await click("Accept & start");
  for (const lift of lifts) for (const set of lift.sets) await click("Record set");
  await click("Finish & review");
  await click("Save workout");
  await click("Generate workout");
  await click("Accept volume");
  await click("Change constraints");
  const [guided] = await stored(page);
  expect(guided.volume).toBeTruthy();
  expect(guided.lanes.bench).toBeDefined();
  expect(guided.planning.state.revision).toBe(1);

  await page.goto("./#program");
  await coach.getByLabel("Built-in program").selectOption("full_body_2");
  await click("Follow built-in program");
  await page.goto("./#settings");
  await coach.getByRole("spinbutton", { name: "Session minutes" }).fill("35");
  await click("Save preferences");
  await page.goto("./#today");
  await page.reload();
  await expect(coach.getByRole("button", { name: "Preview workout" })).toBeVisible();
  await expect(coach.getByRole("button", { name: "Generate workout" })).toHaveCount(0);
  const [paused] = await stored(page);
  expect(paused.activeProgramId).toBe("full_body_2");
  expect(paused.config.minutes).toBe(35);
  await page.goto("./#progress");
  await expect(coach.getByRole("combobox", { name: "Program filter" })).toBeVisible();
  await expect(coach.getByText(/Plateau review · Adaptive chest/)).toHaveCount(0);

  await page.goto("./#program");
  await coach.getByText("Choose or change guided program", { exact: true }).click();
  await click("Save guided program");
  await page.goto("./#today");
  await expect(coach).toContainText("session 2");
  await expect(coach.getByRole("button", { name: "Generate workout" })).toBeVisible();
  const [resumed] = await stored(page);
  expect(resumed.config.minutes).toBe(35);
  for (const key of ["cycle", "planning", "volume", "lanes", "entries"]) expect(resumed[key]).toEqual(guided[key]);
});

test("a held first visit resumes the same instance on Today", async ({ page }) => {
  const { coach, click, workout } = await training(page, "Track without a program");
  await page.goto("./#program");
  await coach.getByLabel("Equipment kit").selectOption("travel");
  await click("Follow built-in program");
  await page.goto("./#today");
  await click("Preview workout");
  await click("Start program workout");
  for (const exercise of (await workout()).exercises) for (const set of exercise.sets) await click("Record set");
  await click("Finish workout");
  await click("Count as extra workout");
  await page.goto("./#today");
  await page.reload();
  await click("Preview workout");
  await click("Start program workout");
  const [resumed] = await stored(page);
  expect(resumed.entries).toHaveLength(1);
  expect(resumed.training.rotation.before).toEqual(resumed.entries[0].rotation.before);
});

test("a kit change requires restart and a miss on the saved kit preserves targets", async ({ page }) => {
  const { coach, click, workout } = await training(page, "Track without a program");
  await page.goto("./#program");
  await coach.getByLabel("Built-in program").selectOption("full_body_2");
  const kit = coach.getByLabel("Equipment kit");
  await kit.selectOption("travel");
  await click("Preview workout");
  await click("Start program workout");
  for (const exercise of (await workout()).exercises) for (const set of exercise.sets) await click("Record set");
  await click("Finish workout");
  await click("Complete scheduled visit");
  const [first] = (await stored(page))[0].entries;
  await page.goto("./#program");
  await kit.selectOption("dumbbell");
  await coach.getByRole("button", { name: "Preview workout", exact: true }).click();
  await expect(coach.getByRole("alert")).toContainText("Restart at visit 1");
  await expect(coach.getByRole("button", { name: "Mark visit as missed" })).toBeHidden();
  await coach.getByLabel("Program progress").selectOption("restart");
  await click("Preview workout");
  await expect(coach).toContainText("Visit 1 ·");
  await coach.getByLabel("Program progress").selectOption("resume");
  await kit.selectOption("travel");
  await click("Preview workout");
  await expect(coach).toContainText("Visit 2 · " + first.rotation.nextRole);
  page.once("dialog", dialog => dialog.dismiss());
  await click("Mark visit as missed");
  expect((await stored(page))[0].entries).toEqual([first]);
  page.once("dialog", dialog => dialog.accept());
  await click("Mark visit as missed");
  await page.reload();
  const [saved] = await stored(page);
  expect(saved.entries).toHaveLength(2);
  expect(saved.entries[0]).toEqual(first);
  const miss = saved.entries[1];
  expect(miss.completion).toBeUndefined();
  expect(miss.rotation).toMatchObject({ missed: true, decision: "advance", selection: { equipment: "travel" },
    proposal: { explanation_code: "program.transition.explicit_skip" },
    before: { revision: 1 }, next: { revision: 2 } });
  await page.goto("./#history");
  await coach.getByLabel("Workout type").selectOption("missed");
  await coach.locator("summary").filter({ hasText: /· Missed$/ }).click();
  await expect(coach).toContainText("Missed · program advanced");
  await page.goto("./#progress");
  await expect(coach).toContainText("1 of 2 resolved program sessions completed");
  await expect(coach.getByRole("combobox", { name: "Program filter" }).locator("option")).toHaveText([
    "All workouts", first.rotation.name,
  ]);
  await page.goto("./#program");
  await kit.selectOption("travel");
  await click("Preview workout");
  await expect(coach).toContainText("Visit 3 · " + first.rotation.role);
  await click("Start program workout");
  const target = first.rotation.evaluation.progressionStateProposals[0].state.data;
  const [lift] = (await workout()).exercises;
  expect(lift.exerciseId).toBe(target.exerciseId);
  expect(lift.sets[0].targetMetrics).toContainEqual({
    code: "repetitions", value: { amount: String(target.target), unit: "count" },
  });
});

test("a legacy journal with independent kits resumes the latest cursor and compatible targets", async ({ page }) => {
  const { coach, click, workout } = await training(page, "Track without a program");
  await page.goto("./#program");
  await coach.getByLabel("Built-in program").selectOption("full_body_2");
  const kit = coach.getByLabel("Equipment kit");
  // Build real first-visit receipts with different instance IDs, as the
  // previous browser did when the athlete switched equipment.
  for (const equipment of ["travel", "dumbbell"]) {
    await kit.selectOption(equipment);
    if (equipment === "dumbbell") await coach.getByLabel("Program progress").selectOption("restart");
    await click("Preview workout");
    await click("Start program workout");
    for (const lift of (await workout()).exercises) for (const set of lift.sets) await click("Record set");
    await click("Finish workout");
    await click("Complete scheduled visit");
  }
  const [data] = await stored(page);
  delete data.activeProgramId;
  delete data.programPreferences;
  for (const { rotation } of data.entries) {
    delete rotation.freshStart;
    delete rotation.proposal;
  }
  const [first, second] = data.entries.map(entry => entry.rotation);
  expect(first.before.instance_id).not.toEqual(second.before.instance_id);
  const sha256 = createHash("sha256").update(JSON.stringify(data)).digest("hex");
  const backup = { format: "caudex-training", version: 2, athlete: data, sha256 };
  await page.goto("./#settings");
  page.once("dialog", dialog => dialog.accept());
  await coach.getByLabel("Restore backup").setInputFiles({
    name: "legacy-kits.json", mimeType: "application/json", buffer: Buffer.from(JSON.stringify(backup)),
  });
  await expect.poll(async () => (await stored(page))[0].stamp).not.toBe(data.stamp);
  await page.goto("./#program");
  await expect(kit).toHaveValue("dumbbell");
  await click("Follow built-in program");
  page.once("dialog", dialog => dialog.accept());
  await click("Mark visit as missed");
  await kit.selectOption("travel");
  await coach.getByRole("button", { name: "Preview workout", exact: true }).click();
  await expect(coach.getByRole("alert")).toContainText("Restart at visit 1");
  await kit.selectOption("dumbbell");
  await click("Preview workout");
  await click("Start program workout");
  const [resumed] = await stored(page);
  expect(resumed.entries.slice(0, 2)).toEqual(data.entries);
  expect(resumed.training.rotation.before.instance_id).toEqual(second.before.instance_id);
  expect(resumed.training.rotation.before.revision).toBe(2);
  const target = second.evaluation.progressionStateProposals[0].state.data;
  const [lift] = (await workout()).exercises;
  expect(lift.exerciseId).toBe(target.exerciseId);
  expect(lift.sets[0].targetMetrics).toContainEqual({
    code: "repetitions", value: { amount: String(target.target), unit: "count" },
  });
});

test("switching library programs preserves guided progress and each rotation after extra work", async ({ page }) => {
  const { coach, click, workout } = await training(page);
  const [original] = await stored(page);
  await page.goto("./#program");
  await expect(coach.getByRole("heading", { name: "Built-in programs" })).toBeVisible();
  const program = coach.getByLabel("Built-in program");
  const first = await program.inputValue();
  for (const decision of ["Complete scheduled visit", "Count as extra workout"]) {
    if (decision === "Count as extra workout") await program.selectOption("rolling_recovered");
    await click("Preview workout");
    await click("Start program workout");
    for (const exercise of (await workout()).exercises) for (const set of exercise.sets) await click("Record set");
    await click("Finish workout");
    await click(decision);
  }
  await page.reload();
  await expect(coach).toContainText("Next visit · 1");
  const [after] = await stored(page);
  expect(after.entries[1].rotation.decision).toBe("hold");
  await page.goto("./#upcoming");
  await expect(coach.getByRole("combobox", { name: /rotation/i })).toHaveCount(0);
  await expect(coach).toContainText(/readiness/i);
  await expect(coach).toContainText("Next · Visit 1");
  expect((await stored(page))[0]).toEqual(after);
  await page.goto("./#program");
  expect(after.entries[1].rotation.accepted).toBeUndefined();
  expect(after.entries[1].completion).toBeDefined();
  expect(after.planning).toEqual(original.planning);
  expect(after.lanes).toEqual(original.lanes);
  await program.selectOption(first);
  await expect(coach).toContainText("Next visit · 2");
  await click("Follow built-in program");
  await page.goto("./#upcoming");
  await expect(coach).toContainText("Next · Visit 2");
  await expect(coach).not.toContainText(/readiness/i);
  const [selected] = await stored(page);
  expect(selected.entries).toEqual(after.entries);
  await page.goto("./#today");
  await expect(coach).toContainText("Next visit · 2");
  await expect(coach.getByRole("button", { name: "Generate workout" })).toHaveCount(0);
  await page.goto("./#program");
  await expect(program).toHaveValue(first);
  await click("Stop following");
  await page.reload();
  await expect(coach).toContainText("You track independently");
  await page.goto("./#upcoming");
  await expect(coach).toContainText("No active program");
  await page.goto("./#program");
  await program.selectOption(first);
  await click("Follow built-in program");
  await click("Preview workout");
  await click("Start program workout");
  expect((await stored(page))[0].training.rotation.before).toEqual(after.entries[0].rotation.next);
});

test("edited targets, actual work and accepted progression remain distinct across reloads", async ({ page }) => {
  const { coach, click, workout } = await training(page);
  await click("Generate workout");
  const [before] = await stored(page);
  const original = before.preview.result.recommendation;
  const first = original.exercises[0].sets[0];
  const prescribed = Number(first.targetMetrics.find(m => m.code === "repetitions").value.amount);
  const editor = coach.locator("summary").filter({ hasText: "Edit targets" }).first();
  await editor.click();
  const target = editor.locator("..").getByLabel("Set 1 reps");
  await target.fill("0");
  await coach.getByRole("button", { name: "Accept & start" }).click();
  await expect(coach.getByRole("alert")).toContainText("whole reps");
  expect((await stored(page))[0]).toEqual(before);
  await editor.click();
  await target.fill(String(prescribed + 1));
  await click("Accept & start");
  await page.reload();
  const reps = coach.getByLabel("Reps", { exact: true });
  await expect(reps).toHaveValue(String(prescribed + 1));
  await reps.fill(String(prescribed - 1));
  const active = await workout();
  for (const exercise of active.exercises) for (const set of exercise.sets) await click("Record set");
  await expect(coach.getByLabel("Performance", { exact: true })).toHaveCount(0);
  await expect(coach.getByLabel("Conditions", { exact: true })).toHaveCount(0);
  await coach.getByText("Optional chest training feedback").click();
  await coach.getByLabel("Chest effort").selectOption("low");
  await coach.getByLabel("An interruption affected my workout").check();
  await click("Finish & review");
  await page.reload();
  await expect(coach).toContainText("Targets for the next time you train these lifts");
  const [review] = await stored(page);
  expect(review.planning).toEqual(before.planning);
  expect(review.lanes).toEqual({});
  expect(review.pending.evaluation.ok).toBe(true);
  expect(review.pending).toMatchObject({ attribution: "interrupted", stimulus: "low", performanceSource: "bench" });
  const proposals = review.pending.evaluation.progressionStateProposals;
  expect(proposals.length).toBeGreaterThan(0);
  await click("Save workout");
  await page.goto("./#program");
  await expect(coach).toContainText("Accepted guided targets");
  const [after] = await stored(page);
  expect(after.lanes).toEqual(Object.fromEntries(proposals.map(p => [p.stateId, p.state])));
  expect(after.planning.state.revision).toBe(1);
  expect(after.entries[0].prescription).toEqual(original);
  const actual = after.entries[0].completion.exercises[0].sets[0];
  expect(actual.actualMetrics).toContainEqual({
    code: "repetitions", value: { amount: String(prescribed - 1), unit: "count" },
  });
});

test("automatic rest uses the recorded prescription unless overridden", async ({ page }) => {
  const { coach, click, workout } = await training(page, "Track without a program");
  await click("Start empty workout");
  await coach.getByLabel("Search exercises").fill("Plank");
  await coach.getByLabel("Exercise to add").selectOption("free-exercise-db:Plank");
  await click("Add exercise");
  await click("Apply suggested targets");
  const first = (await workout()).exercises[0].sets[0];
  const rest = (await stored(page))[0].training.dynamic[first.id].restDuration;
  const seconds = Math.ceil(Number(rest.amount) * (rest.unit === "min" ? 60 : 1));
  const start = Date.now() + 60_000;
  await page.clock.setFixedTime(start);
  await expect(coach.locator(".rest-source")).toContainText("Prescribed");
  await click("Record set");
  expect((await stored(page))[0].training.restUntil).toBe(start + seconds * 1000);
  await coach.getByRole("combobox", { name: "Auto rest" }).selectOption("custom");
  await coach.getByLabel("Custom rest minutes").fill("0");
  await coach.getByLabel("Custom rest seconds").fill("1");
  await click("Apply rest");
  expect((await stored(page))[0].training.restUntil).toBe(start + seconds * 1000);
  await click("Record set");
  expect((await stored(page))[0].training.restUntil).toBe(start + 1000);
  await click("Pause");
  await page.clock.setFixedTime(start + 2000);
  await expect(coach.locator(".rest-over")).toHaveCSS("animation-name", "rest-ready");
  await click("Resume workout");
  await expect(coach.locator(".rest-over")).toHaveCSS("animation-name", "none");
});

test("pause, reorder, swap, skip and correct a prescribed workout", async ({ page }) => {
  const { coach, click, workout } = await training(page);
  await click("Generate workout");
  const prescription = (await stored(page))[0].preview.result.recommendation;
  await click("Accept & start");
  const first = await workout();
  const [press, fly] = first.exercises;
  await coach.getByLabel("Current exercise").selectOption(fly.id);
  const edit = coach.getByText("Edit exercise & sets", { exact: true });
  await edit.click();
  const other = fly.exerciseId === "fly" ? "db-fly" : "fly";
  await coach.getByRole("combobox", { name: "Replacement", exact: true }).selectOption(other);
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
  await expect(coach.getByLabel("Load (lb)")).toHaveValue("");
  await expect(coach.getByLabel("Reps", { exact: true })).toHaveValue("");
  await coach.getByLabel("Reps", { exact: true }).fill("8");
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
  await click("Save and keep targets");
  const [after] = await stored(page);
  expect(after.entries[0].completion.exercises[0]).toMatchObject({ exerciseId: other });
  expect(after.entries[0].prescription).toEqual(prescription);
  expect(after.entries[0].tracked).toMatchObject({
    id: first.id, origin: "recommendation", status: "completed", provenance: first.provenance,
    prescription: first.prescription,
  });
  expect(after.entries[0].tracked.exercises[0]).toMatchObject({
    id: fly.id, exerciseId: other, substitutedFrom: fly.exerciseId,
  });
  expect(after.planning.state.revision).toBe(1);
});

test("track, resume and repeat a timed workout offline without a program", async ({ page, context }) => {
  const { coach, click, workout } = await training(page, "Track without a program");
  await expect(page.locator("#offline-status")).toContainText("Offline ready");
  await context.setOffline(true);
  await click("Start empty workout");
  await coach.getByLabel("Search exercises").fill("plank");
  await coach.getByLabel("Exercise to add").selectOption("free-exercise-db:Plank");
  await click("Add exercise");
  const duration = coach.getByLabel("Duration seconds", { exact: true });
  await coach.getByLabel("Duration minutes").fill("1");
  expect(await page.evaluate(() => document.body.scrollWidth <= innerWidth)).toBe(true);
  await click("Update this set’s target");
  const original = await workout();
  const [exercise] = original.exercises;
  const [set] = exercise.sets;
  expect(set.status).toBe("open");
  expect(set.targetMetrics).toEqual([{ code: "duration", value: { amount: "60", unit: "s" } }]);
  await coach.getByLabel("Duration minutes").fill("");
  await duration.fill("48");
  await coach.getByLabel("RPE", { exact: true }).fill("8");
  await click("Record set");
  await click("Pause");
  expect((await page.reload()).fromServiceWorker()).toBe(true);
  await click("Resume workout");
  await click("Finish workout");
  const [saved] = await stored(page);
  const [entry] = saved.entries;
  expect(saved.planning).toBeUndefined();
  expect(saved.lanes).toEqual({});
  expect(saved.tracking).toBeUndefined();
  expect(entry.manual).toBe(true);
  expect(entry.tracked).toMatchObject({ id: original.id, status: "completed", origin: "manual" });
  const [logged] = entry.completion.exercises[0].sets;
  expect(logged.targetMetrics).toEqual(set.targetMetrics);
  expect(logged.actualMetrics).toHaveLength(2);
  expect(logged.actualMetrics).toContainEqual({ code: "duration", value: { amount: "48", unit: "s" } });
  expect(logged.actualMetrics).toContainEqual({ code: "rpe", value: { amount: "8", unit: "rpe" } });
  await page.goto("./#progress");
  await expect(coach).toContainText("Actual set duration");
  await expect(coach.locator("article .bar")).toContainText("0:48");
  await expect(coach).not.toContainText("Estimated max");
  await page.goto("./#history");
  await coach.locator("summary").filter({ hasText: "Completed" }).click();
  await expect(coach).toContainText("Plank");
  await expect(coach).toContainText("completed · 0:48");
  await expect(coach).toContainText("Planned · 1:00");
  await click("Repeat workout");
  const repeat = await workout();
  const [copy] = repeat.exercises;
  expect(repeat.id).not.toBe(original.id);
  expect(copy.id).not.toBe(exercise.id);
  expect(copy.exerciseId).toBe(exercise.exerciseId);
  expect(copy.sets[0].id).not.toBe(set.id);
  expect(copy.sets[0].status).toBe("open");
  expect(copy.sets[0].actualMetrics ?? []).toEqual([]);
  expect(copy.sets[0].targetMetrics).toEqual(logged.actualMetrics);
  await expect(duration).toHaveValue("48");
  await expect(coach).toContainText(/Last time.*0:48/);
  await duration.fill("50");
  await click("Record set");
  await click("Finish workout");
  const [after] = await stored(page);
  expect(after.entries).toHaveLength(2);
  expect(after.entries[0]).toEqual(entry);
  expect(after.entries[1].repeatedFrom).toBe(original.id);
  await click("Repeat last workout");
  page.once("dialog", dialog => dialog.accept());
  await click("Abandon workout");
  await page.reload();
  await expect(coach.getByText("Start empty workout", { exact: true })).toBeVisible();
  const [discarded] = await stored(page);
  expect(discarded.entries).toEqual(after.entries);
  expect(discarded.tracking).toBeUndefined();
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
  await coach.getByLabel("Since last chest workout").selectOption("before_next");
  await click("Generate workout");
  const [review] = await stored(page);
  expect(review.pending.volume.inputs.exposures.at(-1).volume).toMatchObject({
    completed_credit: 2_000_000, prescribed_credit: 0,
  });
  await page.reload();
  await expect(coach.getByRole("button", { name: "Accept volume" })).toBeVisible();
  await click("Accept volume");
  const [next] = await stored(page);
  const compose = next.log.findLast(event => event.input.operation?.compose).input.operation.compose;
  expect(compose.prior_history.workouts.map(w => w.id.bytes)).toEqual([after.entries[0].completion.id]);
  expect(next.planning).toEqual(before.planning);
  expect(next.lanes).toEqual(before.lanes);
  expect(next.preview.result.ok).toBe(true);
});

test("restored tracker-only history informs a newly enrolled program", async ({ page }) => {
  const { coach, click } = await training(page, "Track without a program");
  await click("Start empty workout");
  await coach.getByLabel("Exercise to add").selectOption("bench");
  await click("Add exercise");
  await coach.getByLabel("Load (lb)").fill("85");
  await coach.getByLabel("Reps", { exact: true }).fill("8");
  await click("Record set");
  await click("Finish workout");
  const [before] = await stored(page);
  await page.goto("./#settings");
  const download = page.waitForEvent("download");
  await click("Export backup");
  const path = await (await download).path();
  page.once("dialog", dialog => dialog.accept());
  await click("Delete athlete");
  expect(await stored(page)).toEqual([]);
  page.once("dialog", dialog => dialog.accept());
  await coach.getByLabel("Restore backup").setInputFiles(path);
  await expect.poll(async () => (await stored(page))[0]?.id).toBe(before.id);
  const [restored] = await stored(page);
  expect(restored.entries).toEqual(before.entries);
  expect(restored.planning).toBeUndefined();
  await coach.getByRole("combobox", { name: "Program", exact: true }).selectOption("upper");
  await click("Save preferences");
  await page.goto("./#today");
  await coach.getByLabel("Since last chest workout").selectOption("before_next");
  await click("Generate workout");
  await click("Accept volume");
  const [enrolled] = await stored(page);
  const { input } = enrolled.log.findLast(event => event.operation === "recommendProgram");
  expect(input.history.workouts).toEqual([before.entries[0].completion]);
  expect(enrolled.planning.state.revision).toBe(0);
  expect(enrolled.lanes).toEqual({});
  expect(enrolled.preview.result.ok).toBe(true);
});

test("starting independently from a preview cannot attribute manual results to the plan", async ({ page }) => {
  const { coach, click, workout } = await training(page);
  await click("Generate workout");
  const [before] = await stored(page);
  expect(before.preview.result.ok).toBe(true);
  await click("Start empty workout");
  expect(await workout()).toMatchObject({ origin: "manual", exercises: [] });
  await coach.getByLabel("Exercise to add").selectOption("squat");
  await click("Add exercise");
  await coach.getByLabel("Reps", { exact: true }).fill("5");
  await click("Record set");
  await click("Finish workout");
  const [after] = await stored(page);
  expect(after.entries[0].manual).toBe(true);
  expect(after.entries[0].prescription).toBeUndefined();
  expect(after.preview).toBeUndefined();
  expect(after.pending).toBeUndefined();
  expect(after.planning).toEqual(before.planning);
  expect(after.lanes).toEqual(before.lanes);
});

test("the exercise library starts a workout and appends to the same live session", async ({ page }) => {
  const { coach, click, workout } = await training(page, "Track without a program");
  async function choose(name, action) {
    await page.goto("./#exercises");
    await expect(coach.getByRole("heading", { name: "Exercises", exact: true })).toBeVisible();
    await coach.getByLabel("Search exercises").fill(name);
    await coach.getByText(name, { exact: true }).click();
    await click(action);
    await expect(coach.getByLabel("Current exercise")).toBeVisible();
  }
  await choose("Incline Dumbbell Press", "Start with this exercise");
  const start = await workout();
  await coach.getByLabel("Reps", { exact: true }).fill("9");
  await click("Record set");
  await choose("Plank", "Add to workout");
  const during = await workout();
  expect(during.id).toEqual(start.id);
  expect(during.exercises.map(e => e.exerciseId)).toEqual(["free-exercise-db:Incline_Dumbbell_Press", "free-exercise-db:Plank"]);
  expect(during.exercises[0].sets[0].status).toBe("completed");
  await coach.getByLabel("Duration seconds").fill("30");
  await click("Record set");
  await click("Finish workout");
  expect((await stored(page))[0].entries[0].completion.exercises).toHaveLength(2);
});

test("all prescribed exercises can be removed and replaced without losing the original plan", async ({ page }) => {
  const { coach, click, workout } = await training(page);
  await click("Generate workout");
  const [{ preview }] = await stored(page);
  await click("Accept & start");
  const original = await workout();
  for (const exercise of original.exercises) {
    await coach.getByText("Edit exercise & sets", { exact: true }).click();
    page.once("dialog", dialog => dialog.accept());
    await click("Remove exercise");
    expect((await workout()).exercises.map(e => e.id)).not.toContain(exercise.id);
  }
  await coach.getByLabel("Search exercises").fill("plank");
  await coach.getByLabel("Exercise to add").selectOption("free-exercise-db:Plank");
  await click("Add exercise");
  await coach.getByLabel("Duration seconds").fill("42");
  await click("Record set");
  await click("Finish & review");
  await expect(coach).toContainText("Saving keeps your current targets");
  await expect(coach.getByRole("button", { name: "Save and keep targets" })).toHaveCount(0);
  await click("Save workout");
  const [after] = await stored(page);
  const [entry] = after.entries;
  expect(entry.prescription).toEqual(preview.result.recommendation);
  expect(entry.tracked.prescription).toEqual(original.prescription);
  expect(entry.tracked.provenance).toEqual(original.provenance);
  expect(entry.completion.exercises.map(e => e.exerciseId)).toEqual(["free-exercise-db:Plank"]);
  expect(entry.completion.exercises[0].sets[0].actualMetrics).toEqual([
    { code: "duration", value: { amount: "42", unit: "s" } },
  ]);
  expect(after.lanes).toEqual({});
  await page.goto("./#history");
  await coach.locator("summary").filter({ hasText: "Completed" }).click();
  await expect(coach.getByText("Plank", { exact: true })).toBeVisible();
  await coach.getByText("Original prescription", { exact: true }).click();
  await expect(coach.getByText("Bench press", { exact: true })).toBeVisible();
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
  await click("Create athlete & start guided program");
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
  await click("Save workout");
  expect(Object.keys((await stored(page))[0].lanes)).toContain("bench");
});

test("swap just the remaining work and save without consuming the program occurrence", async ({ page }) => {
  const { coach, click, workout } = await training(page);
  await click("Generate workout");
  const [before] = await stored(page);
  await click("Accept & start");
  const initial = await workout();
  const original = initial.exercises.find(e => e.exerciseId === "bench");
  await coach.getByLabel("Current exercise").selectOption(original.id);
  await click("Record set");
  const edit = coach.getByText("Edit exercise & sets", { exact: true });
  await edit.click();
  await coach.getByRole("combobox", { name: "Replacement", exact: true }).selectOption("squat");
  await click("Swap remaining sets");
  const edited = await workout();
  const index = edited.exercises.findIndex(e => e.id === original.id);
  const [bench, squat] = edited.exercises.slice(index, index + 2);
  expect(bench.sets).toHaveLength(1);
  expect(bench.sets[0]).toMatchObject({ id: original.sets[0].id, status: "completed" });
  expect(squat).toMatchObject({ exerciseId: "squat", substitutedFrom: "bench" });
  expect(squat.sets).toHaveLength(original.sets.length - 1);
  expect(squat.sets.every(set => !set.targetMetrics.length)).toBe(true);
  await expect(coach).toContainText(/No compatible working history|enough time/);
  await page.reload();
  expect(await workout()).toEqual(edited);
  await coach.getByLabel("Reps", { exact: true }).fill("4");
  await click("Record set");
  page.once("dialog", dialog => dialog.accept());
  await click("Skip all remaining sets");
  await click("Finish & review");
  await page.reload();
  await click("Save as extra workout");
  const [after] = await stored(page);
  expect(after.planning).toEqual(before.planning);
  expect(after.lanes).toEqual(before.lanes);
  expect(after.entries[0].tracked.prescription).toEqual(initial.prescription);
  expect(after.entries[0].completion.exercises[index + 1].sets[0].actualMetrics).toContainEqual({
    code: "repetitions", value: { amount: "4", unit: "count" },
  });
  await page.goto("./#upcoming");
  await expect(coach).toContainText("Next · 1 · upper");
  expect((await stored(page))[0]).toEqual(after);
  await page.goto("./#today");
  expect(after.entries[0]).toMatchObject({ advanced: false, attribution: "substituted", performance: "unknown" });
  await page.reload();
  await click("Generate workout");
  const [next] = await stored(page);
  expect(next.pending.volume.inputs.exposures).toHaveLength(1);
  expect(next.pending.volume.inputs.exposures[0]).toMatchObject({ attribution: "substituted", performance: "unknown" });
  expect(next.pending.context.intent.roleId).toBe(before.preview.context.intent.roleId);
});

test("manual working sets inform the next load while warm-ups stay distinct", async ({ page }) => {
  const coach = page.locator("#coach");
  await page.goto("./");
  await coach.getByRole("combobox", { name: "Program", exact: true }).selectOption("full-body");
  const click = async name => {
    await coach.getByRole("button", { name, exact: true }).click();
    await expect(coach).not.toHaveAttribute("inert", "");
    await expect(coach.getByRole("alert")).toHaveCount(0);
  };
  await click("Create athlete & start guided program");
  await click("Start empty workout");
  await coach.getByLabel("Exercise to add").selectOption("squat");
  await click("Add exercise");
  const edit = coach.getByText("Edit exercise & sets", { exact: true });
  await edit.click();
  await coach.getByRole("combobox", { name: "Set type" }).selectOption("warmup");
  await expect(edit.locator("..")).not.toHaveAttribute("open", "");
  const load = coach.getByLabel("Load (lb)");
  const reps = coach.getByLabel("Reps", { exact: true });
  await load.fill("25");
  await reps.fill("5");
  await click("Record set");
  await click("Add set");
  await load.fill("55");
  await reps.fill("12");
  await click("Update this set’s target");
  for (let i = 0; i < 2; i++) {
    await edit.click();
    await click("Duplicate set");
  }
  for (let i = 0; i < 3; i++) await click("Record set");
  await click("Finish workout");
  await click("Generate workout");
  const [after] = await stored(page);
  expect(after.entries[0].completion.exercises[0].sets.map(s => s.kind)).toEqual(["warmup", "working", "working", "working"]);
  expect(after.preview.historyWarning).toBeUndefined();
  const squat = after.preview.result.recommendation.exercises.find(e => e.exerciseId === "squat");
  expect(Number(squat.sets[0].targetMetrics.find(m => m.code === "load").value.amount)).toBe(60);
  expect(after.planning.state.revision).toBe(0);
  expect(after.lanes).toEqual({});

  // A different lift with incompatible history must not reset the squat.
  await click("Change constraints");
  await click("Start empty workout");
  await coach.getByLabel("Exercise to add").selectOption("row");
  await click("Add exercise");
  for (const weight of ["30", "35", "40"]) {
    if (weight !== "30") await click("Add set");
    await load.fill(weight);
    await reps.fill("8");
    await click("Record set");
  }
  await click("Finish workout");
  await click("Generate workout");
  const [mixed] = await stored(page);
  expect(mixed.preview.historyWarning).toContain("Dumbbell row");
  const retained = mixed.preview.result.recommendation.exercises.find(e => e.exerciseId === "squat");
  expect(retained.sets).toEqual(squat.sets);
  expect(mixed.entries[1].completion.exercises[0].sets.map(set =>
    set.actualMetrics.find(metric => metric.code === "load").value.amount)).toEqual(["30", "35", "40"]);
});

test("adding extra work preserves actuals and limits evaluation to prescribed lifts", async ({ page }) => {
  const { coach, click, workout } = await training(page);
  await click("Generate workout");
  await click("Accept & start");
  const plan = await workout();
  for (const exercise of plan.exercises) for (const set of exercise.sets) await click("Record set");
  await coach.locator(".add-exercise summary").click();
  await coach.getByLabel("Exercise to add").selectOption("squat");
  await click("Add exercise");
  await coach.getByLabel("Load (lb)").fill("65");
  await coach.getByLabel("Reps", { exact: true }).fill("10");
  await click("Record set");
  await click("Finish & review");
  const [review] = await stored(page);
  const evaluation = review.log.findLast(event => event.operation === "evaluateProgram");
  expect(evaluation.input.completedWorkout.exercises.map(e => e.exerciseId))
    .toEqual(plan.exercises.map(e => e.exerciseId));
  await click("Save workout");
  const [after] = await stored(page);
  expect(after.lanes.bench).toBeDefined();
  expect(after.lanes.squat).toBeUndefined();
  expect(after.entries[0].completion.exercises.at(-1)).toMatchObject({ exerciseId: "squat" });
});

test("timed distance efforts preserve measurements and rejected edits leave recorded work intact", async ({ page }) => {
  const { coach, click, workout } = await training(page, "Track without a program");
  await click("Start empty workout");
  await coach.getByLabel("Search exercises").fill("Air Bike");
  await click("Add exercise");
  await expect(coach.locator(".set-numbers input").first()).toHaveAccessibleName("Duration hours");
  await coach.getByLabel("Duration minutes").fill("1");
  await coach.getByLabel("Distance (m)").fill("245.5");
  await click("Record set");
  const before = await workout();
  expect(before.exercises[0].sets[0].actualMetrics).toEqual([
    { code: "duration", value: { amount: "60", unit: "s" } },
    { code: "distance", value: { amount: "245.5", unit: "m" } },
  ]);
  await coach.locator(".set-list [data-status=completed]").click();
  await coach.getByLabel("RPE", { exact: true }).fill("11");
  await coach.getByRole("button", { name: "Save correction" }).click();
  await expect(coach.getByRole("alert")).toContainText(/rpe/i);
  expect(await workout()).toEqual(before);
  await click("Cancel edit");
  await click("Finish workout");
  await expect(coach).toContainText("245.5 m");
  expect(await page.evaluate(() => document.body.scrollWidth <= innerWidth)).toBe(true);
});

test("independent timed targets survive overrides, reload and partial substitution", async ({ page }) => {
  const { coach, click, workout } = await training(page, "Track without a program");
  await click("Start empty workout");
  await coach.getByLabel("Search exercises").fill("Plank");
  await coach.getByLabel("Exercise to add").selectOption("free-exercise-db:Plank");
  await click("Add exercise");
  const duration = coach.getByLabel("Duration seconds", { exact: true });
  await duration.fill("48");
  page.once("dialog", dialog => dialog.dismiss());
  await click("Apply suggested targets");
  await expect(duration).toHaveValue("48");
  page.once("dialog", dialog => dialog.accept());
  await click("Apply suggested targets");
  const [planned] = (await workout()).exercises;
  expect(planned.sets).toHaveLength(3);
  expect(planned.sets[0].targetMetrics).toEqual([{ code: "duration", value: { amount: "30", unit: "s" } }]);
  await duration.fill("40");
  await click("Update this set’s target");
  await page.reload();
  await expect(coach).toContainText("Originally prescribed · 0:30");
  await expect(duration).toHaveValue("40");
  await duration.fill("35");
  await click("Record set");
  const [before] = (await workout()).exercises;
  await coach.getByText("Edit exercise & sets", { exact: true }).click();
  await coach.getByLabel("Search alternatives").fill("Bodyweight Squat");
  await coach.getByRole("combobox", { name: "Replacement", exact: true }).selectOption("free-exercise-db:Bodyweight_Squat");
  await click("Swap remaining sets");
  const [plank, squat] = (await workout()).exercises;
  expect(plank.sets).toEqual([before.sets[0]]);
  expect(plank.sets[0].actualMetrics[0].value.amount).toBe("35");
  expect(plank.sets[0].targetMetrics[0].value.amount).toBe("40");
  expect(squat.sets).toHaveLength(2);
  expect(squat.sets[0].targetMetrics).toEqual([{ code: "repetitions", value: { amount: "8", unit: "count" } }]);
});

test("set timers restore elapsed effort, stop for pauses and rest, and allow exact corrections", async ({ page }) => {
  const start = Date.parse("2026-06-01T09:00:00Z");
  await page.clock.setFixedTime(start);
  const { coach, click, workout } = await training(page, "Track without a program");
  await click("Start empty workout");
  await coach.getByLabel("Search exercises").fill("Air Bike");
  await click("Add exercise");
  const minutes = coach.getByLabel("Duration minutes", { exact: true });
  const seconds = coach.getByLabel("Duration seconds", { exact: true });
  await seconds.fill("60");
  await coach.getByRole("button", { name: "Record set", exact: true }).click();
  await expect(coach.getByRole("alert")).toContainText("below 60");
  await click("Start set timer");
  await page.clock.setFixedTime(start + 61250);
  await page.reload();
  await expect(coach).toContainText("Set · 1:01");
  await click("Pause");
  await page.clock.setFixedTime(start + 90000);
  await click("Resume workout");
  await expect(minutes).toHaveValue("1");
  await expect(seconds).toHaveValue("1.25");
  await click("Record set");
  const [first] = (await workout()).exercises[0].sets;
  expect(first.actualMetrics[0].value).toEqual({ amount: "61.25", unit: "s" });
  await click("Add set");
  await click("Start set timer");
  await page.clock.setFixedTime(start + 94500);
  await click("Start rest");
  await page.clock.setFixedTime(start + 96000);
  await page.reload();
  await expect(seconds).toHaveValue("4.5");
  await click("Start set timer");
  await page.clock.setFixedTime(start + 100000);
  await click("Stop set timer");
  await expect(seconds).toHaveValue("4");
  await coach.getByLabel("Duration hours").fill("1");
  await seconds.fill("4.125");
  await click("Record set");
  await click("Finish workout");
  const [entry] = (await stored(page))[0].entries;
  const [, second] = entry.completion.exercises[0].sets;
  expect(second.actualMetrics[0].value).toEqual({ amount: "3604.125", unit: "s" });
  expect(entry.durationSources).toEqual({ [first.id]: "measured", [second.id]: "manual" });
});

test("switching exercises stops the first effort and history corrections keep workout time", async ({ page }) => {
  const start = Date.UTC(2026, 5, 1, 9);
  await page.clock.setFixedTime(start);
  const { coach, click, workout } = await training(page, "Track without a program");
  await click("Start empty workout");
  await coach.getByLabel("Exercise to add").selectOption("bench");
  await click("Add exercise");
  await coach.getByText("Add exercise", { exact: true }).filter({ visible: true }).first().click();
  await coach.getByLabel("Search exercises").fill("Plank");
  await coach.getByLabel("Exercise to add").selectOption("free-exercise-db:Plank");
  await click("Add exercise");
  const [bench, plank] = (await workout()).exercises;
  await click("Start set timer");
  await page.clock.setFixedTime(start + 12345);
  await coach.getByLabel("Current exercise").selectOption(bench.id);
  await expect(coach.getByRole("button", { name: "Start set timer" })).toHaveCount(0);
  await page.clock.setFixedTime(start + 45000);
  await coach.getByLabel("Reps", { exact: true }).fill("6");
  await click("Record set");
  await page.reload();
  await coach.getByLabel("Current exercise").selectOption(plank.id);
  await expect(coach.getByLabel("Duration seconds")).toHaveValue("12.345");
  await click("Record set");
  await click("Finish workout");
  await page.goto("./#history");
  await coach.locator("summary").filter({ hasText: "Completed" }).click();
  await expect(coach).toContainText("Timed effort");
  await coach.getByText("Correct a set", { exact: true }).click();
  await coach.getByRole("combobox", { name: "Recorded set", exact: true }).selectOption("1:0");
  await coach.getByLabel("Duration seconds").fill("11.75");
  page.once("dialog", dialog => dialog.accept());
  await click("Save correction");
  const [entry] = (await stored(page))[0].entries;
  expect(entry.tracked.timing).toEqual({ activeMs: 45000, elapsedMs: 45000 });
  expect(entry.durationSources[plank.sets[0].id]).toBe("manual");
  expect(entry.completion.exercises[1].sets[0].actualMetrics[0].value.amount).toBe("11.75");
});

test("prefills remain independent of targets, failed results and destructive edits", async ({ page }) => {
  const { coach, click, workout } = await training(page, "Track without a program");
  await click("Start empty workout");
  await coach.getByLabel("Search exercises").fill("bench");
  await coach.getByLabel("Exercise to add").selectOption("bench");
  await click("Add exercise");
  const edit = coach.getByText("Edit exercise & sets", { exact: true });
  await edit.click();
  await coach.getByLabel("Set type").selectOption("warmup");
  const reps = coach.getByLabel("Reps", { exact: true });
  await coach.getByLabel("Load (lb)").fill("55");
  await reps.fill("8");
  await click("Update this set’s target");
  const sets = async () => (await workout()).exercises[0].sets;
  const [source] = await sets();
  expect(source).toMatchObject({ status: "open", kind: "warmup" });
  expect((await stored(page))[0].training.restUntil).toBeUndefined();
  await reps.fill("6");
  await coach.getByLabel("Outcome").selectOption("failed");
  await click("Add set");
  await expect(reps).toHaveValue("6");
  await expect(coach.getByLabel("Outcome")).toHaveValue("completed");
  const [original, added] = await sets();
  expect(original).toEqual(source);
  expect(added).toMatchObject({ kind: "working", status: "open" });
  expect(added.targetMetrics ?? []).toEqual([]);
  expect(added.actualMetrics ?? []).toEqual([]);
  await reps.fill("4");
  await click("Remove set");
  await expect(reps).toHaveValue("6");
  await expect(coach.getByLabel("Outcome")).toHaveValue("failed");
  await click("Record set");
  const [result] = await sets();
  expect(result.status).toBe("failed");
  expect(result.targetMetrics).toEqual(source.targetMetrics);
  await click("Add set");
  await expect(reps).toHaveValue("6");
  await click("Remove set");
  const line = coach.locator(".set-list button").first();
  await line.click();
  await reps.fill("3");
  await click("Cancel edit");
  await page.reload();
  await line.click();
  await expect(reps).toHaveValue("6");
  page.once("dialog", dialog => dialog.dismiss());
  await click("Remove set");
  expect(await sets()).toEqual([result]);
  page.once("dialog", dialog => dialog.accept());
  await click("Remove set");
  expect(await sets()).toEqual([]);
  await click("Add set");
  await expect(reps).toHaveValue("");
  await edit.click();
  page.once("dialog", dialog => dialog.dismiss());
  await click("Remove exercise");
  expect(await sets()).toHaveLength(1);
  page.once("dialog", dialog => dialog.accept());
  await click("Remove exercise");
  expect((await workout()).exercises).toEqual([]);
});

test("an assisted set carries editable assistance and effort without converting to load", async ({ page }) => {
  const { coach, click, workout } = await training(page, "Track without a program");
  await click("Start empty workout");
  await coach.getByLabel("Search exercises").fill("band assisted");
  await coach.getByLabel("Exercise to add").selectOption("free-exercise-db:Band_Assisted_Pull-Up");
  await click("Add exercise");
  const assistance = coach.getByLabel("Assistance (lb)");
  await assistance.fill("20");
  await coach.getByLabel("Reps", { exact: true }).fill("5");
  await coach.getByLabel("RIR", { exact: true }).fill("2");
  await click("Add set");
  await page.reload();
  await expect(assistance).toHaveValue("20");
  await expect(coach.getByLabel("RIR", { exact: true })).toHaveValue("2");
  await assistance.fill("15");
  await click("Record set");
  await expect(assistance).toHaveValue("20");
  const [source, recorded] = (await workout()).exercises[0].sets;
  expect(source.status).toBe("open");
  expect(recorded.actualMetrics).toContainEqual({ code: "assistance", value: { amount: "15", unit: "lb" } });
  expect(recorded.actualMetrics.some(metric => metric.code === "load")).toBe(false);
  await click("Record set");
  await click("Finish workout");
  await page.goto("./#progress");
  await expect(coach).toContainText("Actual assistance · lb");
  await expect(coach).not.toContainText("Actual load");
  await expect(coach).not.toContainText("Estimated max");
});

test("removing a rotation workout preserves the visit and discards its targets", async ({ page }) => {
  const { coach, click, workout } = await training(page, "Track without a program");
  await page.goto("./#program");
  await expect(coach.getByRole("heading", { name: "Built-in programs" })).toBeVisible();
  await coach.getByLabel("Equipment kit").selectOption("travel");
  await click("Preview workout");
  await click("Start program workout");
  for (const exercise of (await workout()).exercises) {
    for (const set of exercise.sets) await click("Record set");
  }
  await click("Finish workout");
  await page.goto("./#history");
  await coach.locator("summary").filter({ hasText: "Completed" }).click();
  await expect(coach.getByText("Delete workout")).toHaveCount(0);
  await page.goto("./#program");
  await click("Complete scheduled visit");
  const [before] = (await stored(page))[0].entries;
  await page.goto("./#history");
  await coach.locator("summary").filter({ hasText: "Completed" }).click();
  page.once("dialog", dialog => dialog.accept());
  await click("Delete workout");
  await page.reload();
  await expect(coach).toContainText("Your first finished session");
  const [deleted] = (await stored(page))[0].entries;
  expect(deleted.completion).toBeUndefined();
  expect(deleted.rotation.superseded).toBe(true);
  expect(deleted.rotation.next).toEqual(before.rotation.next);
  await page.goto("./#program");
  await expect(coach).toContainText("Next visit · 2");
  await click("Preview workout");
  await expect(coach).toContainText("Visit 2 · " + before.rotation.nextRole);
});

test("structural history edits reproject a tracked session without replacing its plan", async ({ page }) => {
  const { coach, click, workout } = await training(page);
  await click("Generate workout");
  await click("Accept & start");
  for (const exercise of (await workout()).exercises) {
    for (const set of exercise.sets) await click("Record set");
  }
  await click("Finish & review");
  await click("Save workout");
  const [before] = (await stored(page))[0].entries;
  await page.goto("./#history");
  await coach.locator("summary").filter({ hasText: "Completed" }).click();
  await coach.getByText("Edit workout", { exact: true }).click();
  const editor = coach.locator(".history-editor[open]");
  await editor.getByRole("button", { name: "Remove set", exact: true }).first().click();
  await editor.getByRole("button", { name: "Add set", exact: true }).last().click();
  await editor.getByLabel("Reps", { exact: true }).last().fill("9");
  await editor.getByLabel("Load (lb)", { exact: true }).last().fill("100");
  page.once("dialog", dialog => dialog.accept());
  await click("Save changes");
  await page.reload();
  const [after] = (await stored(page))[0].entries;
  expect(after.tracked.revision).toBe(before.tracked.revision + 1);
  expect(after.completion.completedAt).toEqual(before.completion.completedAt);
  expect(after.completion.exercises[0].sets[0].id).toEqual(before.completion.exercises[0].sets[1].id);
  expect(after.completion.exercises.at(-1).sets.at(-1).actualMetrics)
    .toContainEqual({ code: "repetitions", value: { amount: "9", unit: "count" } });
  expect(after.prescription).toEqual(before.prescription);
  expect(after.tracked.prescription).toEqual(before.tracked.prescription);
});

test("a partial home kit needs a rack, while travel and dumbbell rotations remain available", async ({ page }) => {
  const { coach, click } = await training(page, "Track without a program");
  const gear = coach.getByRole("combobox", { name: "Switch equipment" });
  await gear.selectOption("home");
  await expect.poll(async () => (await stored(page))[0].temporaryCollectionId).toBe("home");
  await page.goto("./#program");
  await expect(coach.getByRole("heading", { name: "Built-in programs" })).toBeVisible();
  const kit = coach.getByLabel("Equipment kit");
  await kit.selectOption("barbell");
  await expect(kit.locator("option:checked")).toContainText(/missing.*rack/i);
  await coach.getByRole("button", { name: "Preview workout" }).click();
  await expect(coach.getByRole("alert")).toContainText(/missing.*rack/i);
  await expect(coach.getByRole("button", { name: "Start program workout" })).toHaveCount(0);
  for (const id of ["dumbbell", "travel"]) {
    await kit.selectOption(id);
    await click("Preview workout");
    await expect(coach.getByRole("button", { name: "Start program workout" })).toBeVisible();
    await click("Dismiss preview");
  }
  await gear.selectOption("full");
  await expect.poll(async () => (await stored(page))[0].temporaryCollectionId).toBeUndefined();
  await expect(coach.getByRole("heading", { name: "Built-in programs" })).toBeVisible();
  await kit.selectOption("barbell");
  await click("Preview workout");
  const start = coach.getByRole("button", { name: "Start program workout" });
  await expect(start).toBeVisible();
  page.once("dialog", dialog => dialog.dismiss());
  await gear.selectOption("home");
  await expect(gear).toHaveValue("full");
  await expect(start).toBeVisible();
  page.once("dialog", dialog => dialog.accept());
  await gear.selectOption("home");
  await expect(gear).toHaveValue("home");
  await expect(start).toHaveCount(0);
  expect((await stored(page))[0].entries).toEqual([]);
});

test("library prescriptions use the collection’s dumbbell grid and usable range", async ({ page }) => {
  const { coach, click } = await training(page, "Track without a program");
  await page.goto("./#settings");
  await coach.getByLabel("Display loads").first().selectOption("kg");
  await click("Save preferences");
  await coach.getByText("Equipment & load increments", { exact: true }).click();
  const field = name => coach.getByLabel(name, { exact: true });
  await field("Dumbbell minimum (kg)").fill("6");
  await field("Dumbbell maximum (kg)").fill("13");
  await field("Dumbbell increment (kg)").fill("3");
  await click("Save equipment");
  await page.goto("./#program");
  await expect(coach.getByRole("heading", { name: "Built-in programs" })).toBeVisible();
  await coach.getByRole("combobox", { name: "Equipment kit" }).selectOption("dumbbell");
  await field("Main load (kg)").fill("30");
  await field("Assistance load (kg)").fill("3");
  await click("Preview workout");
  await expect(coach).toContainText("Loads adjusted for available equipment");
  await click("Start program workout");
  const [active] = await stored(page);
  const { loadPlan, estimatedDurationMinutes, prescription } = active.training.rotation;
  expect(estimatedDurationMinutes).toBeGreaterThan(0);
  const lifts = prescription.exercises;
  expect(loadPlan.lanes).toHaveLength(lifts.length);
  for (const [i, lane] of loadPlan.lanes.entries()) {
    expect(lane.equipmentId).toBe("dumbbell");
    expect(lane.decisions.map(d => d.effective)).toEqual(lifts[i].sets.map(set =>
      set.targetMetrics.find(m => m.code === "load").value));
  }
  expect(new Set(loadPlan.lanes.flatMap(lane => lane.decisions.map(d => d.reason))))
    .toEqual(new Set(["minimum", "ceiling"]));
  const amounts = new Set();
  for (const lift of lifts) {
    expect(lift.programming.config.loadIncrement).toEqual({ amount: "3", unit: "kg" });
    for (const set of lift.sets) {
      const load = set.targetMetrics.find(m => m.code === "load").value;
      expect(load.unit).toBe("kg");
      amounts.add(Number(load.amount));
    }
  }
  expect(amounts).toEqual(new Set([6, 12]));
  await page.reload();
  await expect(field("Load (kg)")).toHaveValue("12");
});

test("a first recipe skip needs no history and does not freeze an infeasible visit budget", async ({ page }) => {
  const { coach, click } = await training(page, "Track without a program");
  await page.goto("./#program");
  await coach.getByLabel("Built-in program").selectOption("intermediate_strength_hypertrophy");
  await coach.getByLabel("Time limit (min)").fill("1");
  await click("Follow built-in program");
  page.once("dialog", dialog => dialog.accept());
  await click("Mark visit as missed");
  await page.reload();
  await expect(coach).toContainText("Next visit · 2");
  const [saved] = await stored(page);
  expect(saved.entries).toHaveLength(1);
  const [entry] = saved.entries;
  expect(entry.completion).toBeUndefined();
  expect(entry.rotation).toMatchObject({ minutes: 1, missed: true, next: { revision: 1 },
    proposal: { explanation_code: "program.transition.explicit_skip" } });
  expect(entry.rotation.definitionMinutes).toBeGreaterThan(1);
});

test("a terminal guided cursor reloads without scheduling another session", async ({ page }) => {
  const { coach, click } = await training(page);
  const [initial] = await stored(page);
  const turns = initial.config.sessions + 1;
  for (let i = 0; i < turns; i++) {
    await click("Mark session as missed");
    await click("Confirm missed session");
  }
  const [finished] = await stored(page);
  expect(finished.planning.state).toMatchObject({ revision: turns, completed: true, completedOccurrenceCount: 0 });
  await page.reload();
  await expect(coach).toContainText("Mesocycle complete");
  await expect(coach.getByRole("alert")).toHaveCount(0);
  await expect(coach.getByRole("button", { name: "Mark session as missed" })).toHaveCount(0);
  expect((await stored(page))[0].planning).toEqual(finished.planning);
});
