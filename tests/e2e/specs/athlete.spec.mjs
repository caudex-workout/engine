import { test, expect } from "../test.mjs";
import { stored } from "./playground.mjs";

test("preferences reach the engine, survive direct routes and stay isolated from the sandbox", async ({ page }) => {
  await page.goto("./");
  const root = page.locator("#coach");
  const click = async name => {
    await root.getByRole("button", { name, exact: true }).click();
    await expect(root).not.toHaveAttribute("inert", "");
    await expect(root.getByRole("alert")).toHaveCount(0);
  };
  await expect(page.locator("#developer")).toBeHidden();
  await root.getByLabel("Name", { exact: true }).fill("Kit");
  await root.getByRole("combobox", { name: "Program", exact: true }).selectOption("split");
  await root.getByLabel("Display loads").selectOption("kg");
  await root.getByText("Schedule, exercises & progression").click();
  await root.getByLabel("Experience").selectOption("novice");
  await root.getByLabel("Program progression").selectOption("double");
  await root.getByLabel("monday").check();
  await click("Create athlete & start guided program");
  await page.goto("./#settings");
  await root.getByText("Schedule, exercises & progression", { exact: true }).first().click();
  await root.getByLabel("Fly preference").selectOption("only-db");
  await click("Save preferences");
  await page.goto("./#program");
  await page.reload();
  await expect(root).toContainText("2 · lower");
  await page.goto("./#exercises");
  await root.getByLabel("Search exercises").fill("incline dumbbell press");
  await root.getByText("Incline Dumbbell Press", { exact: true }).click();
  await expect(root.locator("details[open] li").first()).toBeVisible();
  await page.goto("./#today");
  await click("Generate workout");
  await expect(root).toContainText("kg");
  const [athlete] = await stored(page);
  const request = athlete.log.findLast(event => event.operation === "recommendProgram").input;
  const { resolved } = athlete.log.findLast(event => event.operation === "resolveTrainingContext").output;
  const composition = athlete.log.findLast(event => event.operation === "composeSession").input;
  expect(composition.constraints.availableEquipmentIds).toEqual(resolved.availableEquipmentIds);
  expect(composition.constraints.hardMaximumMinutes).toBe(resolved.hardMaximumMinutes);
  expect(composition.constraints.excludedExerciseIds).toEqual(["fly"]);
  expect(composition.preferences).toEqual(resolved.preferences.map(item => item.value));
  expect(request.athleteProfile.experience.resistanceTraining).toBe("novice");
  expect(request.athleteProfile.schedule.preferredDays).toEqual(["monday"]);
  expect(request.program.exercises.map(e => e.exerciseId).sort()).toEqual(["bench", "db-fly"]);
  expect(request.program.exercises.find(e => e.exerciseId === "bench").progression.stateId).toBe("bench-double");
  await page.goto("./#settings");
  const download = page.waitForEvent("download");
  await click("Export backup");
  const file = await (await download).path();
  await page.getByText("Developer playground", { exact: true }).click();
  const sandbox = page.locator("#athlete");
  await sandbox.getByLabel("Starting scenario").selectOption("2");
  await sandbox.getByText("Create athlete", { exact: true }).click();
  await sandbox.getByText("Generate workout", { exact: true }).click();
  await expect(sandbox).toContainText("Chest volume");
  await sandbox.getByLabel("Inspect backup file").setInputFiles(file);
  await expect(page.locator("#lab-athlete")).toContainText(athlete.id);
  await expect(page.locator("#lab-history")).not.toBeChecked();
  await page.locator("#lab-athlete").locator("..").locator("summary").click();
  await page.locator("#lab-load").click();
  await page.locator("#lab-run").click();
  await expect(page.locator("#lab-diff pre")).toHaveText("[]");
  expect(await stored(page)).toEqual([athlete]);
  await page.goto("./#today");
  await expect(root).toContainText("Accept & start");
  await click("Change constraints");
  await page.goto("./#settings");
  await root.getByLabel("Session minutes").first().fill("35");
  await click("Save preferences");
  const [after] = await stored(page);
  expect(after.planning).toEqual(athlete.planning);
  expect(after.profile.duration.preferredMinutes).toBe(35);
  expect(await page.evaluate(() => document.body.scrollWidth <= innerWidth)).toBe(true);
});

test("full body sessions advance through distinct engine roles and preserve shared progression", async ({ page }) => {
  await page.goto("./");
  const root = page.locator("#coach");
  const click = async name => {
    await root.getByRole("button", { name, exact: true }).click();
    await expect(root).not.toHaveAttribute("inert", "");
    await expect(root.getByRole("alert")).toHaveCount(0);
  };
  await root.getByRole("combobox", { name: "Program", exact: true }).selectOption("full-body");
  await click("Create athlete & start guided program");
  await click("Generate workout");
  const [initial] = await stored(page);
  const lifts = initial.preview.result.recommendation.exercises;
  expect(lifts.map(l => l.exerciseId)).toEqual(["squat", "bench", "row", "hinge"]);
  await page.goto("./#upcoming");
  await expect(root).toContainText("Preview · 1 · A");
  await expect(root.locator(".schedule li").first()).toContainText("Barbell squat · 3 sets");
  expect((await stored(page))[0]).toEqual(initial);
  await page.goto("./#today");
  await click("Accept & start");
  for (const lift of lifts) for (const set of lift.sets) await click("Record set");
  await click("Finish & review");
  await click("Save workout");
  await page.goto("./#progress");
  const exercise = root.getByRole("combobox", { name: "Exercise", exact: true });
  await expect(exercise).toHaveValue("squat");
  await exercise.selectOption("row");
  await root.getByLabel("Time range").selectOption("4");
  await expect(exercise).toHaveValue("row");
  await expect(root.locator("article .bar").first()).toBeVisible();
  expect(await page.evaluate(() => document.body.scrollWidth <= innerWidth)).toBe(true);
  await page.goto("./#history");
  await root.locator("summary").filter({ hasText: "Completed" }).click();
  await root.getByText("Add a correction note").click();
  await root.getByLabel("Correction").fill("Last row was 7 reps");
  await click("Save note");
  await page.goto("./#today");
  await click("Generate workout");
  const [next] = await stored(page);
  expect(next.entries[0].corrections[0].text).toBe("Last row was 7 reps");
  expect(next.preview.result.recommendation.exercises.map(l => l.exerciseId)).toEqual(["hinge", "press", "row", "squat"]);
  const request = next.log.findLast(e => e.operation === "recommendProgram").input;
  expect(request.program.exercises[2].progression.state).toEqual(next.lanes.row);
  expect(next.lanes.row).toBeTruthy();
  expect(next.lanes.hinge).toBeTruthy();
  expect(request.program.exercises[0].progression.state).toEqual(next.lanes.hinge);
});

for (const program of ["upper", "split", "full-body"]) {
  test(`guided ${program} uses today's budget without advancing or padding the program`, async ({ page }) => {
    await page.goto("./");
    const root = page.locator("#coach");
    async function click(name) {
      await root.getByRole("button", { name, exact: true }).click();
      await expect(root).not.toHaveAttribute("inert", "");
      await expect(root.getByRole("alert")).toHaveCount(0);
    }
    await root.getByRole("combobox", { name: "Program", exact: true }).selectOption(program);
    await root.getByText("Schedule, exercises & progression").click();
    await root.getByLabel("Build sessions per role").fill("1");
    await click("Create athlete & start guided program");
    const [original] = await stored(page);
    async function generate(minutes, { unavailable, readiness } = {}) {
      await root.getByLabel("Minutes", { exact: true }).fill(String(minutes));
      if (unavailable) await root.getByLabel("Unavailable today").selectOption(unavailable);
      if (readiness) await root.getByLabel("Readiness").selectOption(readiness);
      await click("Generate workout");
      const estimate = root.getByText(new RegExp(`Estimated (\\d+) of ${minutes} min`));
      await expect(estimate).toBeVisible();
      if (readiness === "low") await expect(estimate).toContainText("recovery");
      if (unavailable) await expect(estimate).toContainText("equipment");
      if (program === "upper" && minutes === 45) await expect(estimate).toContainText("volume");
      const used = Number((await estimate.textContent()).match(/Estimated (\d+)/)[1]);
      expect(used).toBeGreaterThan(0);
      expect(used).toBeLessThanOrEqual(minutes);
      const [athlete] = await stored(page);
      expect(athlete.planning).toEqual(original.planning);
      expect(athlete.lanes).toEqual({});
      const exercises = athlete.preview.result.recommendation.exercises;
      await click("Change constraints");
      return { used, work: Object.fromEntries(exercises.map(e => [e.exerciseId, e.sets.length])) };
    }
    const normal = await generate(45);
    expect(normal.used).toBe({ upper: 21, split: 34, "full-body": 44 }[program]);
    expect(await generate(60)).toEqual(normal);
    if (program === "full-body") {
      expect(Object.keys(normal.work)).toEqual(["squat", "bench", "row", "hinge"]);
      expect(Object.keys((await generate(normal.used - 1)).work)).toEqual(["squat", "bench", "row"]);
      expect(await generate(normal.used)).toEqual(normal);
      expect(await generate(normal.used + 1)).toEqual(normal);
    } else if (program === "split") {
      expect(Object.keys(normal.work).sort()).toEqual(["bench", "db-fly", "press", "row"]);
      expect((await generate(45, { unavailable: "dumbbell" })).work).toEqual({ bench: 3, fly: 3 });
      const reduced = await generate(45, { readiness: "low" });
      expect(reduced.used).toBeLessThan(normal.used);
      expect(Object.keys(reduced.work).sort()).toEqual(["bench", "db-fly"]);
    } else {
      expect(normal.work).toEqual({ bench: 3, "db-fly": 3 });
      await click("Mark session as missed");
      await click("Confirm missed session");
      await click("Generate workout");
      await expect(root).toContainText(/deload/i);
      const [deload] = await stored(page);
      expect(deload.preview.result.recommendation.exercises.map(e => [e.exerciseId, e.sets.length]))
        .toEqual([["bench", 2]]);
    }
  });
}

test("longer rest reserves time for the required lifts before adding support", async ({ page }) => {
  await page.goto("./");
  const root = page.locator("#coach");
  await root.getByRole("combobox", { name: "Program", exact: true }).selectOption("full-body");
  await root.getByText("Schedule, exercises & progression").click();
  await root.getByLabel("Rest minutes").fill("2");
  await root.getByLabel("Rest seconds").fill("30");
  await root.getByRole("button", { name: "Create athlete & start guided program" }).click();
  await root.getByRole("button", { name: "Generate workout" }).click();
  await expect(root).toContainText("Estimated 43 of 45 min · Optional work limited by time");
  const [athlete] = await stored(page);
  expect(athlete.preview.result.recommendation.exercises.map(e => e.exerciseId)).toEqual(["squat", "bench", "row"]);
});

test("exercise exclusions, abandonment and retry preserve the same program position", async ({ page }) => {
  await page.goto("./");
  const root = page.locator("#coach");
  async function click(name) {
    await root.getByRole("button", { name, exact: true }).click();
    await expect(root).not.toHaveAttribute("inert", "");
    await expect(root.getByRole("alert")).toHaveCount(0);
  }
  await click("Create athlete & start guided program");
  await page.goto("./#settings");
  await root.getByText("Schedule, exercises & progression", { exact: true }).first().click();
  await root.getByLabel("Fly preference").selectOption("none");
  await click("Save preferences");
  await page.goto("./#today");
  const [start] = await stored(page);
  await click("Generate workout");
  const [plan] = await stored(page);
  expect(plan.preview.result.recommendation.exercises.map(ex => ex.exerciseId)).toEqual(["bench"]);
  await click("Accept & start");
  await click("Record set");
  page.once("dialog", dialog => dialog.dismiss());
  await click("Abandon workout");
  const [active] = await stored(page);
  expect(active.tracking.snapshot.workouts[0].exercises[0].sets[0].status).toBe("completed");
  page.once("dialog", dialog => dialog.accept());
  await click("Abandon workout");
  await page.reload();
  await click("Generate workout");
  const [retry] = await stored(page);
  expect(retry.planning).toEqual(start.planning);
  expect(retry.entries).toEqual([]);
  expect(retry.lanes).toEqual({});
  expect(retry.tracking).toBeUndefined();
  expect(retry.preview.context.intent.roleId).toEqual(plan.preview.context.intent.roleId);
});

test("a missed guided session consumes one role without recording work, even on retry", async ({ page, context }) => {
  await page.goto("./");
  const button = (tab, name) => tab.locator("#coach").getByRole("button", { name, exact: true });
  await page.locator("#coach").getByRole("combobox", { name: "Program", exact: true }).selectOption("split");
  await button(page, "Create athlete & start guided program").click();
  const mark = "Mark session as missed";
  const confirm = "Confirm missed session";
  await expect(button(page, mark)).toBeVisible();
  const [initial] = await stored(page);
  await button(page, mark).click();
  await expect(page.locator("#coach")).toContainText("Next · session 2 · lower");
  await button(page, "Return to session").click();
  await expect(button(page, mark)).toBeVisible();
  expect((await stored(page))[0]).toMatchObject({ planning: initial.planning, entries: [] });
  await button(page, mark).click();
  await expect(button(page, confirm)).toBeVisible();
  await page.reload();
  const other = await context.newPage();
  await other.goto("./#today");
  await expect(button(other, confirm)).toBeVisible();
  await button(page, confirm).click();
  await expect(button(page, mark)).toBeVisible();
  await button(other, confirm).click();
  await expect(other.locator("#coach [role=alert]")).toContainText("another tab");
  const [after] = await stored(page);
  expect(after.planning.state.revision).toBe(1);
  expect(after.lanes).toEqual(initial.lanes);
  expect(after.entries).toHaveLength(1);
  expect(after.entries[0]).toMatchObject({ advanced: true, acceptedProgression: false, intent: { roleId: "upper" } });
  expect(after.entries[0].completion).toBeUndefined();
  await page.goto("./#history");
  await expect(page.locator("#coach")).toContainText("upper · Missed");
});

test("equipment and time preserve the guided schedule, while a program change needs confirmation", async ({ page }) => {
  await page.goto("./");
  const root = page.locator("#coach");
  const click = async name => {
    await root.getByRole("button", { name, exact: true }).click();
    await expect(root).not.toHaveAttribute("inert", "");
    await expect(root.getByRole("alert")).toHaveCount(0);
  };
  await click("Create athlete & start guided program");
  await click("Mark session as missed");
  await click("Confirm missed session");
  const [before] = await stored(page);
  await page.goto("./#settings");
  await root.getByRole("spinbutton", { name: "Session minutes" }).fill("30");
  await root.getByRole("combobox", { name: "Usual equipment" }).selectOption("home");
  await click("Save preferences");
  const [edited] = await stored(page);
  expect(edited.config).toMatchObject({ minutes: 30, equipment: "home" });
  expect(edited.planning).toEqual(before.planning);
  expect(edited.cycle).toBe(before.cycle);
  await root.getByRole("combobox", { name: "Program", exact: true }).selectOption("full-body");
  await root.getByText("Schedule, exercises & progression", { exact: true }).first().click();
  await root.getByRole("spinbutton", { name: "Build sessions per role" }).fill("6");
  page.once("dialog", dialog => dialog.dismiss());
  await click("Save preferences");
  expect((await stored(page))[0]).toEqual(edited);
  page.once("dialog", dialog => dialog.accept());
  await click("Save preferences");
  const [changed] = await stored(page);
  expect(changed.planning.state.revision).toBe(0);
  expect(changed.config.sessions).toBe(6);
  expect(changed.config.sessions).not.toBe(before.config.sessions);
  expect(changed.cycle).toBe(before.cycle + 1);
  expect(changed.entries).toEqual(before.entries);
  await page.goto("./#today");
  await expect(root).toContainText("Full body A / B · A");
  await page.goto("./#program");
  await root.getByText("Choose or change guided program", { exact: true }).click();
  await root.getByRole("combobox", { name: "Program", exact: true }).selectOption("upper");
  page.once("dialog", dialog => dialog.accept());
  await expect(root.getByLabel("Build sessions per role")).toHaveValue(String(before.config.sessions));
  await click("Save guided program");
  await page.reload();
  const [resumed] = await stored(page);
  expect(resumed.planning).toEqual(before.planning);
  expect(resumed.entries).toEqual(before.entries);
  expect(resumed.config).toMatchObject({ minutes: 30, equipment: "home", sessions: before.config.sessions });
});

test("guided progression follows each main lift through unit changes, method changes and deload", async ({ page }) => {
  await page.goto("./");
  const root = page.locator("#coach");
  const click = async name => {
    await root.getByRole("button", { name, exact: true }).click();
    await expect(root).not.toHaveAttribute("inert", "");
    await expect(root.getByRole("alert")).toHaveCount(0);
  };
  const plan = root.getByRole("combobox", { name: "Program", exact: true });
  await plan.selectOption("manual");
  await expect(root.getByRole("spinbutton", { name: /starting max/ })).toHaveCount(0);
  await plan.selectOption("full-body");
  await expect(root.getByRole("spinbutton", { name: /starting max/ })).toHaveCount(0);
  await expect(root.getByLabel(/Progression for|Fly preference/)).toHaveCount(0);
  const unit = root.getByRole("combobox", { name: "Display loads" });
  await unit.selectOption("kg");
  await root.getByText("Schedule, exercises & progression").click();
  await root.getByLabel("Build sessions per role").fill("1");
  await click("Create athlete & start guided program");
  const squat = async () => {
    await page.goto("./#exercises");
    await root.getByLabel("Search exercises").fill("Barbell squat");
    await root.locator("summary").filter({ hasText: /^Barbell squat$/ }).first().click();
  };
  await squat();
  await expect(root).toContainText("Effective · Double progression · inherited");
  const method = root.getByRole("combobox", { name: "Progression for Barbell squat" });
  await method.selectOption("rpe");
  const max = root.getByRole("spinbutton", { name: "Barbell squat starting max (kg)" });
  await max.fill("100");
  page.once("dialog", dialog => dialog.accept());
  await click("Save progression");
  await page.goto("./#settings");
  await unit.selectOption("lb");
  await click("Save preferences");
  await squat();
  await expect(root.getByLabel("Barbell squat starting max (lb)")).toHaveValue("220.4623");
  await page.goto("./#settings");
  await unit.selectOption("kg");
  await click("Save preferences");
  await squat();
  await expect(max).toHaveValue("100");
  const program = root.getByLabel("Configure program");
  await program.selectOption("split");
  await expect(method).toHaveValue("");
  await program.selectOption("full-body");
  await expect(method).toHaveValue("rpe");
  await page.goto("./#today");
  await click("Generate workout");
  const [first] = await stored(page);
  expect(first.config.progressions.squat).toEqual({ method: "rpe", estimate: 220.4623 });
  expect(first.config.progressions.bench).toEqual({ method: "double" });
  const lifts = first.log.findLast(e => e.operation === "recommendProgram").input.program.exercises;
  expect(lifts.find(e => e.exerciseId === "squat").progression).toMatchObject({
    stateId: "squat-rpe", methodology: { config: { initialEstimatedOneRepMax: { amount: "220.4623", unit: "lb" } } },
  });
  await click("Change constraints");
  for (let i = 0; i < 2; i++) {
    await click("Mark session as missed");
    await click("Confirm missed session");
  }
  await click("Generate workout");
  const [deload] = await stored(page);
  expect(deload.preview.result.recommendation.exercises.map(e => [e.exerciseId, e.sets.length]))
    .toEqual([["squat", 2], ["bench", 2], ["row", 2]]);
  await click("Change constraints");
  await squat();
  await method.selectOption("");
  page.once("dialog", dialog => dialog.accept());
  await click("Save progression");
  const [changed] = await stored(page);
  expect(changed.config.guidedPolicies["full-body"].overrides).toEqual({});
  expect(changed.config.progressions.squat).toEqual({ method: "double" });
  expect(changed.planning.state.revision).toBe(0);
  expect(changed.entries).toEqual(deload.entries);
});

test("switching in place reloads equipment, program, history and progress from the selected journal", async ({ page }) => {
  await page.goto("./");
  const root = page.locator("#coach");
  const click = async name => {
    await root.getByRole("button", { name, exact: true }).click();
    await expect(root).not.toHaveAttribute("inert", "");
    await expect(root.getByRole("alert")).toHaveCount(0);
  };
  const switcher = root.getByRole("combobox", { name: "Switch athlete" });
  const equipment = root.getByText("Equipment & load increments", { exact: true });
  const cable = root.getByRole("checkbox", { name: "Cable", exact: true });
  await root.getByLabel("Name", { exact: true }).fill("Sam");
  await click("Create athlete & start guided program");
  await page.goto("./#settings");
  await root.getByText("Schedule, exercises & progression", { exact: true }).first().click();
  await root.getByLabel("Fly preference").selectOption("none");
  await click("Save preferences");
  await page.goto("./#today");
  await click("Generate workout");
  await click("Accept & start");
  for (let i = 0; i < 3; i++) await click("Record set");
  await click("Finish & review");
  await click("Save workout");
  await page.goto("./#settings");
  await equipment.click();
  await cable.uncheck();
  await click("Save equipment");
  await root.getByText("Add another athlete").click();
  await root.locator("details").filter({ hasText: "Add another athlete" }).first().getByLabel("Name", { exact: true }).fill("Eli");
  await click("Track without a program");
  const before = await stored(page);
  for (const [route, empty, populated] of [
    ["program", "You track independently", "Today follows your guided program"],
    ["history", "Your first finished session", "Completed"],
    ["progress", "Complete a workout to see your trends", "Completed sets · last 12 workouts"],
  ]) {
    await page.goto("./#" + route);
    await expect(root).toContainText(empty);
    await switcher.selectOption({ label: "Sam" });
    await expect(root).toContainText(populated);
    await switcher.selectOption({ label: "Eli" });
    await expect(root).toContainText(empty);
  }
  await page.goto("./#settings");
  await equipment.click();
  await expect(cable).toBeChecked();
  await switcher.selectOption({ label: "Sam" });
  await equipment.click();
  await expect(cable).not.toBeChecked();
  expect(await stored(page)).toEqual(before);
});

test("guided defaults preserve explicit choices across program switches and offline reload", async ({ page, context }) => {
  await page.goto("./");
  const root = page.locator("#coach");
  const click = async name => {
    await root.getByRole("button", { name, exact: true }).click();
    await expect(root).not.toHaveAttribute("inert", "");
    await expect(root.getByRole("alert")).toHaveCount(0);
  };
  await expect(root).toContainText("Check the starting max before training · Bench press 135 lb");
  await expect(root.getByRole("combobox", { name: /Progression for/ })).toHaveCount(0);
  await click("Create athlete & start guided program");
  await expect(page.locator("#offline-status")).toContainText("Offline ready");
  await context.setOffline(true);
  const bench = async () => {
    await page.goto("./#exercises");
    await root.getByLabel("Search exercises").fill("Bench press");
    await root.locator("summary").filter({ hasText: /^Bench press$/ }).first().click();
  };
  await bench();
  const method = root.getByLabel("Progression for Bench press");
  await method.selectOption("rpe");
  await click("Save progression");
  await page.goto("./#settings");
  await root.getByRole("combobox", { name: "Program progression" }).selectOption("double");
  await click("Save preferences");
  const [before] = await stored(page);
  expect(before.config.guidedPolicies.upper).toMatchObject({ method: "double", overrides: { bench: "rpe" } });
  expect(before.config.progressions.bench.method).toBe("rpe");
  const program = root.getByRole("combobox", { name: "Program", exact: true });
  for (const key of ["split", "upper"]) {
    await program.selectOption(key);
    page.once("dialog", dialog => dialog.accept());
    await click("Save preferences");
    expect((await stored(page))[0].config.progressions.bench.method).toBe(key === "split" ? "double" : "rpe");
  }
  await page.reload();
  await bench();
  await expect(root).toContainText("Effective · RPE top set & backoffs · explicit override");
  await method.selectOption("");
  page.once("dialog", dialog => dialog.accept());
  await click("Save progression");
  expect((await stored(page))[0].config.progressions.bench.method).toBe("double");
});
