import { createHash } from "node:crypto";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { chromium } from "@playwright/test";
import { test, expect } from "../test.mjs";
import { stored } from "./playground.mjs";

const coach = page => page.locator("#coach");
const action = (page, name) => coach(page).getByRole("button", { name, exact: true });

async function createPlan(page) {
  await page.goto("./");
  await expect(page.locator("#offline-status")).toContainText("Offline ready");
  await coach(page).getByLabel("Name", { exact: true }).fill("Ren");
  await action(page, "Create athlete & start guided program").click();
  await action(page, "Generate workout").click();
  await expect(action(page, "Accept & start")).toBeVisible();
}

test("a fresh browser process resumes the committed workout offline", async ({ baseURL }, info) => {
  test.skip(info.project.name !== "chromium", "Run once against a real desktop Chromium profile.");
  const profile = await mkdtemp(join(tmpdir(), "caudex-restart-"));
  let context;
  try {
    context = await chromium.launchPersistentContext(profile, { baseURL });
    const first = context.pages()[0];
    await createPlan(first);
    await action(first, "Accept & start").click();
    await coach(first).getByLabel("Reps", { exact: true }).fill("7");
    await action(first, "Record set").click();
    await expect(coach(first)).toContainText("1 set logged");
    const before = await stored(first);
    await context.close();

    context = await chromium.launchPersistentContext(profile, { baseURL, offline: true });
    const reopened = context.pages()[0];
    expect((await reopened.goto("./")).fromServiceWorker()).toBe(true);
    await expect(coach(reopened)).toContainText("1 set logged");
    expect(await stored(reopened)).toEqual(before);
    await action(reopened, "Record set").click();
    await expect(coach(reopened)).toContainText("2 sets logged");
    const [after] = await stored(reopened);
    expect(after.workoutId).toBe(before[0].workoutId);
    expect(after.preview).toEqual(before[0].preview);
    expect(after.revision).toBe(before[0].revision + 1);
  } finally {
    await context?.close();
    await rm(profile, { recursive: true, force: true });
  }
});

for (const failure of ["quota exhausted", "transaction aborted after request success"]) {
  test(`recording a set rolls back visibly when ${failure}`, async ({ page, context }) => {
    await createPlan(page);
    await action(page, "Accept & start").click();
    await expect(action(page, "Record set")).toBeVisible();
    await context.setOffline(true);
    const before = await stored(page);
    await page.evaluate(quota => {
      const put = IDBObjectStore.prototype.put;
      IDBObjectStore.prototype.put = function (...args) {
        if (this.name !== "athletes") return put.apply(this, args);
        IDBObjectStore.prototype.put = put;
        if (quota) throw new DOMException("Test storage limit", "QuotaExceededError");
        const request = put.apply(this, args);
        request.addEventListener("success", () => this.transaction.abort());
        return request;
      };
    }, failure === "quota exhausted");
    await action(page, "Record set").click();
    const alert = coach(page).getByRole("alert");
    await expect(alert).toContainText(/not saved|could not save|unsaved/i);
    if (failure === "quota exhausted") await expect(alert).toContainText(/quota|space|full/i);
    expect(await stored(page)).toEqual(before);
    await page.reload();
    await expect(action(page, "Record set")).toBeVisible();
    expect(await stored(page)).toEqual(before);
    await action(page, "Record set").click();
    await expect(coach(page)).toContainText("1 set logged");
    const [after] = await stored(page);
    expect(after.revision).toBe(before[0].revision + 1);
    expect(after.preview).toEqual(before[0].preview);
  });
}

test("two tabs cannot start competing workouts for one prescription", async ({ page, context }) => {
  await createPlan(page);
  const second = await context.newPage();
  await second.goto("./#today");
  await expect(action(second, "Accept & start")).toBeVisible();
  await action(page, "Accept & start").click();
  await expect.poll(async () => (await stored(page))[0].workoutId).toBeTruthy();
  const winner = await stored(page);
  await second.evaluate(() => window.dispatchEvent(new PageTransitionEvent("pageshow", { persisted: true })));
  await expect(coach(second).getByRole("alert")).toContainText("another tab");
  await action(second, "Accept & start").click();
  await expect(coach(second).getByRole("alert")).toContainText("another tab");
  expect(await stored(second)).toEqual(winner);
  expect(winner[0].tracking.snapshot.workouts[0].id).toBe(winner[0].workoutId);
});

test("a complete athlete backup restores active tracking and rejects damaged input", async ({ page }) => {
  await createPlan(page);
  await action(page, "Accept & start").click();
  await expect.poll(async () => (await stored(page))[0].workoutId).toBeTruthy();
  await page.goto("./#settings");
  const download = page.waitForEvent("download");
  await action(page, "Export backup").click();
  const path = await (await download).path();
  const copy = JSON.parse(await readFile(path, "utf8"));
  const before = await stored(page);
  expect(copy.athlete).toEqual(before[0]);
  const restore = coach(page).getByLabel("Restore backup");
  for (const corrupt of [
    config => { config.guidedPolicies.upper.method = "double"; },
    config => { delete config.guidedPolicies.upper.estimates.bench; },
    config => { config.guidedPolicies.upper.overrides.plank = "rpe"; },
    config => { config.guidedPolicies.split = { method: "rpe", estimates: {}, overrides: {} }; },
  ]) {
    const invalid = structuredClone(copy);
    corrupt(invalid.athlete.config);
    invalid.sha256 = createHash("sha256").update(JSON.stringify(invalid.athlete)).digest("hex");
    await restore.setInputFiles({ name: "invalid-policy.json", mimeType: "application/json",
      buffer: Buffer.from(JSON.stringify(invalid)) });
    await expect(coach(page)).not.toHaveAttribute("inert", "");
    await expect(coach(page).getByRole("alert")).toContainText("backup");
    expect(await stored(page)).toEqual(before);
  }
  const invalidGear = structuredClone(copy);
  invalidGear.athlete.preview.context.equipmentIds.push("unknown-equipment");
  invalidGear.sha256 = createHash("sha256").update(JSON.stringify(invalidGear.athlete)).digest("hex");
  await restore.setInputFiles({ name: "invalid-gear.json", mimeType: "application/json",
    buffer: Buffer.from(JSON.stringify(invalidGear)) });
  await expect(coach(page).getByRole("alert")).toContainText("backup");
  expect(await stored(page)).toEqual(before);
  const invalidTime = structuredClone(copy);
  const workout = invalidTime.athlete.tracking.snapshot.workouts[0];
  expect(workout.timing).toEqual({ elapsedMs: 0, activeMs: 0 });
  workout.timing.activeMs = 1;
  invalidTime.sha256 = createHash("sha256").update(JSON.stringify(invalidTime.athlete)).digest("hex");
  await restore.setInputFiles({ name: "invalid-time.json", mimeType: "application/json", buffer: Buffer.from(JSON.stringify(invalidTime)) });
  await expect(coach(page).getByRole("alert")).toContainText("backup");
  expect(await stored(page)).toEqual(before);
  copy.athlete.tracking.snapshot.workouts = [];
  await restore.setInputFiles({ name: "broken.json", mimeType: "application/json", buffer: Buffer.from(JSON.stringify(copy)) });
  await expect(coach(page).getByRole("alert")).toContainText("backup");
  expect(await stored(page)).toEqual(before);
  // A correct checksum cannot make an incomplete tracking snapshot safe.
  copy.sha256 = createHash("sha256").update(JSON.stringify(copy.athlete)).digest("hex");
  await restore.setInputFiles({ name: "incomplete.json", mimeType: "application/json", buffer: Buffer.from(JSON.stringify(copy)) });
  await expect(coach(page)).not.toHaveAttribute("inert", "");
  await expect(coach(page).getByRole("alert")).toContainText("backup");
  expect(await stored(page)).toEqual(before);
  page.once("dialog", dialog => dialog.dismiss());
  await action(page, "Delete athlete").click();
  await expect(coach(page)).not.toHaveAttribute("inert", "");
  expect(await stored(page)).toEqual(before);
  page.once("dialog", dialog => dialog.accept());
  await action(page, "Delete athlete").click();
  await expect.poll(() => stored(page)).toEqual([]);
  page.once("dialog", dialog => dialog.accept());
  await restore.setInputFiles(path);
  await expect.poll(async () => (await stored(page))[0]?.workoutId).toBe(before[0].workoutId);
  const [after] = await stored(page);
  expect(after).toEqual({ ...before[0], revision: after.revision, stamp: after.stamp });
  expect(after.stamp).not.toBe(before[0].stamp);
});

test("the original split-database journal migrates its active workout on upgrade", async ({ page, browser, baseURL }) => {
  await createPlan(page);
  await action(page, "Accept & start").click();
  await expect.poll(async () => (await stored(page))[0].workoutId).toBeTruthy();
  const [athlete] = await stored(page);
  delete athlete.tracking.snapshot.workouts[0].timing;
  const { method, estimate } = athlete.config.progressions.bench;
  delete athlete.config.progressions;
  delete athlete.config.guidedPolicies;
  Object.assign(athlete.config, { method, estimate });
  const old = await browser.newPage({ baseURL });
  try {
    await old.goto("./adaptive.json");
    await old.evaluate(async ({ tracking, stamp, ...journal }) => {
      async function seed(name, version, table, keyPath, row) {
        const request = indexedDB.open(name, version);
        request.onupgradeneeded = () => request.result.createObjectStore(table, { keyPath });
        const db = await new Promise(resolve => { request.onsuccess = () => resolve(request.result); });
        const tx = db.transaction(table, "readwrite");
        tx.objectStore(table).put(row);
        await new Promise(resolve => { tx.oncomplete = resolve; });
        db.close();
      }
      await seed("caudex-journal-v1", 1, "athletes", "id", journal);
      await seed("caudex-journal-tracking-v1", 6, "active_workouts", ["hostScopeKey", "workoutId"],
        { ...tracking, revision: tracking.snapshot.workouts[0].revision });
    }, athlete);
    await old.goto("./");
    // Opening the v1 journal from stored() can block the app's version upgrade.
    await expect(action(old, "Record set")).toBeVisible();
    expect((await stored(old))[0].tracking).toEqual(athlete.tracking);
    await old.reload();
    await expect(action(old, "Record set")).toBeVisible();
    const [resumed] = await stored(old);
    expect(resumed.tracking).toEqual(athlete.tracking);
    expect(resumed.preview).toEqual(athlete.preview);
    expect(resumed.config).toEqual(athlete.config);
    await expect(coach(old).locator(".workout-clock")).toContainText("Active unavailable");
    await action(old, "Pause").click();
    await expect(action(old, "Resume workout")).toBeVisible();
    await old.reload();
    await action(old, "Resume workout").click();
    await expect(coach(old).locator(".workout-clock")).toContainText("Active unavailable");
  } finally {
    await old.close();
  }
});

test("concurrent finish and progression attempts apply one completion and one advancement", async ({ page, context }) => {
  await createPlan(page);
  const [{ preview }] = await stored(page);
  await action(page, "Accept & start").click();
  for (const exercise of preview.result.recommendation.exercises) {
    for (const set of exercise.sets) {
      await action(page, "Record set").click();
      await expect(coach(page)).not.toHaveAttribute("inert", "");
    }
  }
  const second = await context.newPage();
  await second.goto("./#today");
  await expect(action(second, "Finish & review")).toBeVisible();
  await action(page, "Finish & review").click();
  const advance = "Save workout";
  await expect(action(page, advance)).toBeVisible();
  const [review] = await stored(page);
  expect(review.pending.evaluation.ok).toBe(true);
  await page.goto("./#settings");
  const download = page.waitForEvent("download");
  await action(page, "Export backup").click();
  const file = JSON.parse(await readFile(await (await download).path(), "utf8"));
  file.athlete.pending.completion.exercises[0].sets[0].actualMetrics[0].value.amount = "999";
  file.sha256 = createHash("sha256").update(JSON.stringify(file.athlete)).digest("hex");
  await coach(page).getByLabel("Restore backup").setInputFiles({
    name: "mismatched-actuals.json", mimeType: "application/json", buffer: Buffer.from(JSON.stringify(file)),
  });
  await expect(coach(page).getByRole("alert")).toContainText("backup");
  await page.goto("./#today");
  await page.reload();
  await expect(action(page, advance)).toBeVisible();
  await action(second, "Finish & review").click();
  await expect(coach(second).getByRole("alert")).toContainText("another tab");
  expect(await stored(page)).toEqual([review]);
  await action(page, advance).click();
  await expect(action(page, "Generate workout")).toBeVisible();
  await action(second, advance).click();
  await expect(coach(second).getByRole("alert")).toContainText("another tab");
  const [saved] = await stored(second);
  expect(saved.entries.map(entry => entry.completion)).toEqual([review.pending.completion]);
  expect(saved.entries[0].prescription).toEqual(preview.result.recommendation);
  expect(saved.planning.state).toEqual(review.pending.proposal.nextState);
  expect(saved.planning.state.revision).toBe(1);
  expect(saved.revision).toBe(review.revision + 1);
  expect(saved.pending).toBeUndefined();
  expect(saved.tracking).toBeUndefined();
  for (const lane of review.pending.evaluation.progressionStateProposals) {
    expect(saved.lanes[lane.stateId]).toEqual(lane.state);
  }

  await action(page, "Generate workout").click();
  await expect(action(page, "Accept volume")).toBeVisible();
  await second.reload();
  await expect(action(second, "Accept volume")).toBeVisible();
  await action(page, "Accept volume").click();
  await expect(action(page, "Accept & start")).toBeVisible();
  const [adapted] = await stored(page);
  expect(adapted.entries[0].volumeDecision.action).toBe("accept");
  expect(adapted.entries[0].completion).toEqual(saved.entries[0].completion);
  expect(adapted.entries[0].prescription).toEqual(saved.entries[0].prescription);
  await action(second, "Accept volume").click();
  await expect(coach(second).getByRole("alert")).toContainText("another tab");
  expect(await stored(second)).toEqual([adapted]);
  await page.goto("./#settings");
  file.athlete = structuredClone(adapted);
  file.athlete.lanes.unaccepted = { schemaVersion: 1, data: {} };
  file.sha256 = createHash("sha256").update(JSON.stringify(file.athlete)).digest("hex");
  await coach(page).getByLabel("Restore backup").setInputFiles({
    name: "unaccepted-state.json", mimeType: "application/json", buffer: Buffer.from(JSON.stringify(file)),
  });
  await expect(coach(page).getByRole("alert")).toContainText("backup");
  expect(await stored(page)).toEqual([adapted]);
});

test("restore can be undone after restart and a corrupt record stays isolated", async ({ page }) => {
  await createPlan(page);
  await page.goto("./#settings");
  const download = page.waitForEvent("download");
  await action(page, "Export backup").click();
  const path = await (await download).path();
  await page.goto("./#today");
  await action(page, "Accept & start").click();
  await action(page, "Record set").click();
  await expect(coach(page)).toContainText("1 set logged");
  const [active] = await stored(page);
  await page.goto("./#settings");
  const restore = coach(page).getByLabel("Restore backup");
  page.once("dialog", dialog => dialog.accept());
  await restore.setInputFiles(path);
  await expect(action(page, "Undo last restore")).toBeVisible();
  expect((await stored(page))[0].workoutId).toBeUndefined();
  await page.reload();
  page.once("dialog", dialog => dialog.accept());
  await action(page, "Undo last restore").click();
  await expect.poll(async () => (await stored(page))[0].tracking).toEqual(active.tracking);
  await page.evaluate(async () => {
    const request = indexedDB.open("caudex-journal-v1");
    const db = await new Promise(resolve => { request.onsuccess = () => resolve(request.result); });
    const tx = db.transaction("athletes", "readwrite");
    const store = tx.objectStore("athletes");
    const records = store.getAll();
    records.onsuccess = () => {
      const [row] = records.result;
      delete row.tracking;
      store.put(row);
    };
    await new Promise(resolve => { tx.oncomplete = resolve; });
    db.close();
  });
  await page.reload();
  await expect(coach(page).getByRole("alert")).toContainText("isolated");
  expect((await stored(page))[0].tracking).toBeUndefined();
  page.once("dialog", dialog => dialog.accept());
  await restore.setInputFiles(path);
  await expect(action(page, "Export backup")).toBeVisible();
  expect((await stored(page))[0].preview).toEqual(active.preview);
});

test("deletion and its recovery copy commit together across failure, retry and stale tabs", async ({ page, context }) => {
  await page.goto("./");
  await action(page, "Track without a program").click();
  await action(page, "Start empty workout").click();
  await coach(page).getByLabel("Exercise to add").selectOption("squat");
  await action(page, "Add exercise").click();
  await coach(page).getByLabel("Load (lb)", { exact: true }).fill("100");
  await coach(page).getByLabel("Reps", { exact: true }).fill("6");
  await action(page, "Record set").click();
  await action(page, "Finish workout").click();
  await expect(action(page, "Repeat last workout")).toBeVisible();
  const [original] = await stored(page);
  const open = async tab => {
    await coach(tab).locator("summary").filter({ hasText: "Completed" }).click();
    await expect(action(tab, "Delete workout")).toBeVisible();
  };
  const remove = async (tab, confirm = true) => {
    tab.once("dialog", dialog => confirm ? dialog.accept() : dialog.dismiss());
    await action(tab, "Delete workout").click();
    await expect(coach(tab)).not.toHaveAttribute("inert", "");
  };
  await page.goto("./#history");
  await open(page);
  await remove(page, false);
  expect(await stored(page)).toEqual([original]);
  // The recovery write succeeds before transaction abort. Neither write may survive.
  await page.evaluate(() => {
    const put = IDBObjectStore.prototype.put;
    IDBObjectStore.prototype.put = function (...args) {
      const request = put.apply(this, args);
      if (this.name === "recovery") {
        IDBObjectStore.prototype.put = put;
        request.addEventListener("success", () => this.transaction.abort());
      }
      return request;
    };
  });
  await remove(page);
  await expect(coach(page).getByRole("alert")).toContainText("not saved");
  await page.reload();
  expect(await stored(page)).toEqual([original]);
  await page.goto("./#settings");
  await expect(action(page, "Export backup")).toBeVisible();
  await expect(action(page, "Undo last history change")).toHaveCount(0);
  await page.goto("./#history");
  await open(page);
  const stale = await context.newPage();
  await stale.goto("./#history");
  await open(stale);
  await remove(page);
  const [deleted] = await stored(page);
  expect(deleted.entries.filter(entry => entry.completion)).toHaveLength(0);
  expect(deleted.revision).toBe(original.revision + 1);
  await remove(stale);
  await expect(coach(stale).getByRole("alert")).toContainText("another tab");
  expect(await stored(page)).toEqual([deleted]);
  await page.goto("./#settings");
  await page.reload();
  const download = page.waitForEvent("download");
  await action(page, "Export backup").click();
  const path = await (await download).path();
  const exported = JSON.parse(await readFile(path, "utf8"));
  expect(exported.athlete).toEqual(deleted);
  page.once("dialog", dialog => dialog.accept());
  await action(page, "Undo last history change").click();
  await expect.poll(async () => (await stored(page))[0].entries).toEqual(original.entries);
  page.once("dialog", dialog => dialog.accept());
  await coach(page).getByLabel("Restore backup").setInputFiles(path);
  await expect.poll(async () => (await stored(page))[0].entries).toEqual(deleted.entries);
  await expect(action(page, "Undo last restore")).toBeVisible();
  // A subsequent history import must leave the restore predecessor intact.
  await page.goto("./#history");
  await coach(page).getByText("Add previous session", { exact: true }).click();
  await coach(page).getByLabel("Finished at", { exact: true }).fill("2024-01-02T12:30");
  await coach(page).getByRole("combobox", { name: "Exercise to add", exact: true }).selectOption("squat");
  await action(page, "Add exercise").click();
  await coach(page).getByLabel("Reps", { exact: true }).fill("6");
  await coach(page).getByLabel("Load (lb)", { exact: true }).fill("120");
  page.once("dialog", dialog => dialog.accept());
  await action(page, "Save previous session").click();
  await expect.poll(async () => (await stored(page))[0].entries.some(e => e.historical)).toBe(true);
  await page.goto("./#settings");
  await expect(action(page, "Undo last history change")).toBeVisible();
  page.once("dialog", dialog => dialog.accept());
  await action(page, "Undo last restore").click();
  await expect(coach(page)).not.toHaveAttribute("inert", "");
  const [undone] = await stored(page);
  expect(undone).toEqual({ ...original, revision: undone.revision, stamp: undone.stamp });
  await expect(action(page, "Undo last history change")).toHaveCount(0);
});

test("restore rejects rechecksummed historical times and orphaned exercise durations", async ({ page }) => {
  await page.goto("./");
  await action(page, "Track without a program").click();
  await expect(action(page, "Start empty workout")).toBeVisible();
  await page.goto("./#history");
  const input = name => coach(page).getByLabel(name, { exact: true });
  await coach(page).getByText("Add previous session", { exact: true }).click();
  await input("Finished at").fill("2024-01-02T12:30");
  await input("Elapsed time minutes").fill("25");
  await coach(page).getByRole("combobox", { name: "Exercise to add", exact: true }).selectOption("squat");
  await action(page, "Add exercise").click();
  await input("Reps").fill("6");
  await input("Load (lb)").fill("100");
  await input("Exercise duration minutes").fill("10");
  page.once("dialog", dialog => dialog.accept());
  await action(page, "Save previous session").click();
  await expect.poll(async () => (await stored(page))[0].entries.length).toBe(1);
  await page.goto("./#settings");
  const download = page.waitForEvent("download");
  await action(page, "Export backup").click();
  const before = await stored(page);
  const backup = JSON.parse(await readFile(await (await download).path(), "utf8"));
  expect(backup.athlete).toEqual(before[0]);
  for (const edit of [
    entry => { entry.activeMs = entry.elapsedMs + 1; },
    entry => { entry.elapsedMs--; },
    entry => { entry.utcOffsetMinutes = 841; },
    entry => { entry.exerciseDurations.orphan = { amount: "30", unit: "s" }; },
  ]) {
    const copy = structuredClone(backup);
    edit(copy.athlete.entries[0]);
    copy.sha256 = createHash("sha256").update(JSON.stringify(copy.athlete)).digest("hex");
    await input("Restore backup").setInputFiles({
      name: "bad-history.json", mimeType: "application/json", buffer: Buffer.from(JSON.stringify(copy)),
    });
    await expect(coach(page)).not.toHaveAttribute("inert", "");
    await expect(coach(page).getByRole("alert")).toContainText("backup");
    expect(await stored(page)).toEqual(before);
  }
});

test("same-name athlete switching preserves offline workout drafts and isolates deletion", async ({ page, context }) => {
  await createPlan(page);
  const root = coach(page);
  const switcher = root.getByRole("combobox", { name: "Switch athlete" });
  await expect(switcher).toHaveCount(0);
  const [guided] = await stored(page);
  await action(page, "Accept & start").click();
  const reps = root.getByLabel("Reps", { exact: true });
  await reps.fill("7");
  const gear = page.getByRole("link", { name: "Settings", exact: true });
  await gear.click();
  await expect(gear).toHaveAttribute("aria-current", "page");
  await root.getByText("Add another athlete").click();
  await root.getByLabel("Name", { exact: true }).fill("Ren");
  await action(page, "Track without a program").click();
  await expect(switcher.locator("option")).toHaveCount(2);
  const manual = (await stored(page)).find(a => a.id !== guided.id);
  expect(manual.config.name).toBe("Ren");
  expect(manual.planning).toBeUndefined();
  expect(manual.workoutId).toBeUndefined();
  expect(new Set(await switcher.locator("option").allTextContents()).size).toBe(2);
  await context.setOffline(true);
  await switcher.selectOption(guided.id);
  await expect(reps).toHaveValue("7");
  await reps.fill("9");
  await page.evaluate(() => {
    const original = IDBObjectStore.prototype.put;
    IDBObjectStore.prototype.put = function (...args) {
      if (this.name !== "athletes") return original.apply(this, args);
      IDBObjectStore.prototype.put = original;
      throw new DOMException("Storage full", "QuotaExceededError");
    };
  });
  await switcher.selectOption(manual.id);
  await expect(root.getByRole("alert")).toContainText("set draft could not be saved");
  await expect(switcher).toHaveValue(guided.id);
  await expect(reps).toHaveValue("9");
  await switcher.selectOption(manual.id);
  await expect(action(page, "Start empty workout")).toBeVisible();
  await page.reload();
  await expect(switcher).toHaveValue(manual.id);
  await switcher.selectOption(guided.id);
  await expect(reps).toHaveValue("9");
  await switcher.selectOption(manual.id);
  await expect(switcher).toHaveValue(manual.id);
  await gear.click();
  const before = await stored(page);
  const remove = action(page, "Delete athlete");
  await expect(remove).toHaveClass("destructive");
  await page.evaluate(() => {
    const original = IDBObjectStore.prototype.delete;
    IDBObjectStore.prototype.delete = function (...args) {
      if (this.name === "athletes") {
        IDBObjectStore.prototype.delete = original;
        throw new DOMException("Delete interrupted", "AbortError");
      } else return original.apply(this, args);
    };
  });
  page.once("dialog", d => d.accept());
  await remove.click();
  await expect(root.getByRole("alert")).toContainText("not saved");
  expect(await stored(page)).toEqual(before);
  page.once("dialog", d => d.accept());
  await remove.click();
  await expect(switcher).toHaveCount(0);
  expect(await stored(page)).toEqual(before.filter(a => a.id === guided.id));
  await page.goto("./#today");
  await expect(reps).toHaveValue("9");
});

test("legacy inventory migrates on first switch and restores without dangling collection references", async ({ page }) => {
  await page.goto("./");
  await action(page, "Track without a program").click();
  await expect(action(page, "Start empty workout")).toBeVisible();
  await page.goto("./#settings");
  const restore = async (athlete, valid) => {
    const sha256 = createHash("sha256").update(JSON.stringify(athlete)).digest("hex");
    const backup = { format: "caudex-training", version: 2, athlete, sha256 };
    if (valid) page.once("dialog", dialog => dialog.accept());
    await coach(page).getByLabel("Restore backup").setInputFiles({
      name: "equipment.json", mimeType: "application/json", buffer: Buffer.from(JSON.stringify(backup)),
    });
    await expect(coach(page)).not.toHaveAttribute("inert", "");
    if (!valid) await expect(coach(page).getByRole("alert")).toContainText("backup");
  };
  const [old] = await stored(page);
  delete old.collections;
  delete old.usualCollectionId;
  old.inventory = { available: ["bodyweight", "dumbbell"], increments: { dumbbell: { amount: "2.5", unit: "kg" } } };
  await restore(old, true);
  const gear = coach(page).getByRole("combobox", { name: "Switch equipment" });
  await expect(gear).toHaveValue("legacy");
  expect((await stored(page))[0].inventory).toEqual(old.inventory);
  await gear.selectOption("full");
  await expect.poll(async () => (await stored(page))[0].temporaryCollectionId).toBe("full");
  const [migrated] = await stored(page);
  expect(migrated.inventory).toBeUndefined();
  expect(migrated.collections).toMatchObject([{ ...old.inventory, id: migrated.usualCollectionId }]);
  await page.goto("./#settings");
  for (const edit of [
    a => { a.usualCollectionId = "missing"; },
    a => { a.temporaryCollectionId = "missing"; },
    a => { a.collections.push(a.collections[0]); },
    a => { a.collections[0].limits = { dumbbell: { min: { amount: "30", unit: "kg" }, max: { amount: "40", unit: "lb" } } }; },
  ]) {
    const copy = structuredClone(migrated);
    edit(copy);
    await restore(copy, false);
    expect(await stored(page)).toEqual([migrated]);
  }
  await gear.selectOption("legacy");
  await expect.poll(async () => (await stored(page))[0].temporaryCollectionId).toBeUndefined();
  await restore(migrated, true);
  await expect(gear).toHaveValue("full");
  expect((await stored(page))[0].collections).toEqual(migrated.collections);
});

test("restore and single-use undo preserve both committed versions on cancellation, quota and abort", async ({ page, context }) => {
  await createPlan(page);
  await page.goto("./#settings");
  const download = page.waitForEvent("download");
  await action(page, "Export backup").click();
  const path = await (await download).path();
  const restore = coach(page).getByLabel("Restore backup");
  const undo = action(page, "Undo last restore");
  async function perform(revert, cancel = false) {
    page.once("dialog", dialog => cancel ? dialog.dismiss() : dialog.accept());
    if (revert) await undo.click();
    else await restore.setInputFiles(path);
    await expect(coach(page)).not.toHaveAttribute("inert", "");
  }
  const snapshot = () => page.evaluate(async () => {
    const read = request => new Promise(resolve => { request.onsuccess = () => resolve(request.result); });
    const db = await read(indexedDB.open("caudex-journal-v1"));
    const names = ["athletes", "integrity", "recovery"];
    const tx = db.transaction(names);
    const result = await Promise.all(names.map(name => read(tx.objectStore(name).getAll())));
    db.close();
    return result;
  });
  await page.goto("./#today");
  await action(page, "Accept & start").click();
  await action(page, "Pause").click();
  await expect(action(page, "Resume workout")).toBeVisible();
  await page.goto("./#settings");
  await perform(false);
  await expect(undo).toBeVisible();
  const before = await snapshot();
  for (const revert of [false, true]) {
    await perform(revert, true);
    expect(await snapshot()).toEqual(before);
    for (const quota of [true, false]) {
      await page.evaluate(quota => {
        const put = IDBObjectStore.prototype.put;
        IDBObjectStore.prototype.put = function (...args) {
          if (this.name !== "athletes") return put.apply(this, args);
          IDBObjectStore.prototype.put = put;
          if (quota) throw new DOMException("Full", "QuotaExceededError");
          const request = put.apply(this, args);
          request.addEventListener("success", () => this.transaction.abort());
          return request;
        };
      }, quota);
      await perform(revert);
      await expect(coach(page).getByRole("alert")).toContainText(quota ? "quota" : "not saved");
      expect(await snapshot()).toEqual(before);
      await page.reload();
      await expect(undo).toBeVisible();
    }
  }
  const stale = await context.newPage();
  await stale.goto("./#settings");
  await expect(action(stale, "Undo last restore")).toBeVisible();
  await page.goto("./#today");
  await action(page, "Accept & start").click();
  await action(page, "Record set").click();
  await expect(coach(page)).toContainText("1 set logged");
  const [prior] = await stored(page);
  await page.goto("./#settings");
  await perform(false);
  const second = await snapshot();
  expect(second[2][0].athlete).toEqual(prior);
  stale.once("dialog", dialog => dialog.accept());
  await action(stale, "Undo last restore").click();
  await expect(coach(stale).getByRole("alert")).toContainText("another tab");
  expect(await snapshot()).toEqual(second);
  await stale.close();
  await page.goto("./#today");
  await action(page, "Accept & start").click();
  await action(page, "Pause").click();
  await expect(action(page, "Resume workout")).toBeVisible();
  await page.goto("./#settings");
  await page.reload();
  await perform(true);
  const [result] = await stored(page);
  expect(result).toEqual({ ...prior, stamp: result.stamp, revision: result.revision });
  expect((await snapshot())[2]).toEqual([]);
  await page.reload();
  await expect(action(page, "Export backup")).toBeVisible();
  await expect(undo).toHaveCount(0);
  await page.goto("./#today");
  await action(page, "Record set").click();
  await expect(coach(page)).toContainText("2 sets logged");
});

test("corrupt recovery data cannot be offered as undo", async ({ page }) => {
  await createPlan(page);
  await page.goto("./#settings");
  const download = page.waitForEvent("download");
  await action(page, "Export backup").click();
  page.once("dialog", dialog => dialog.accept());
  await coach(page).getByLabel("Restore backup").setInputFiles(await (await download).path());
  await expect(action(page, "Undo last restore")).toBeVisible();
  const before = await stored(page);
  await page.evaluate(async id => {
    const request = indexedDB.open("caudex-journal-v1");
    const db = await new Promise(resolve => { request.onsuccess = () => resolve(request.result); });
    const tx = db.transaction("recovery", "readwrite");
    tx.objectStore("recovery").put({ athlete: { id }, digest: "broken" }, id);
    await new Promise(resolve => { tx.oncomplete = resolve; });
    db.close();
  }, before[0].id);
  await page.reload();
  await expect(coach(page)).toContainText("Recovery copy unavailable");
  await expect(action(page, "Undo last restore")).toHaveCount(0);
  expect(await stored(page)).toEqual(before);
});

test("restore selects its athlete and undo returns to the prior selection without reverting other athletes", async ({ page }) => {
  await createPlan(page);
  await page.goto("./#settings");
  const download = page.waitForEvent("download");
  await action(page, "Export backup").click();
  const path = await (await download).path();
  await page.goto("./#today");
  await action(page, "Accept & start").click();
  await action(page, "Pause").click();
  await expect(action(page, "Resume workout")).toBeVisible();
  await page.goto("./#settings");
  const [prior] = await stored(page);
  await coach(page).getByText("Add another athlete").click();
  await coach(page).getByLabel("Name", { exact: true }).fill("Ren");
  await action(page, "Track without a program").click();
  const picker = coach(page).getByRole("combobox", { name: "Switch athlete" });
  await expect(picker.locator("option")).toHaveCount(2);
  const other = (await stored(page)).find(row => row.id !== prior.id);
  await expect(picker).toHaveValue(other.id);
  await page.goto("./#settings");
  page.once("dialog", dialog => dialog.accept());
  await coach(page).getByLabel("Restore backup").setInputFiles(path);
  await expect(picker).toHaveValue(prior.id);
  await page.reload();
  await expect(picker).toHaveValue(prior.id);
  page.once("dialog", dialog => dialog.accept());
  await action(page, "Undo last restore").click();
  await expect(picker).toHaveValue(other.id);
  await page.reload();
  await expect(picker).toHaveValue(other.id);
  const rows = await stored(page);
  expect(rows).toHaveLength(2);
  expect(rows).toContainEqual(other);
  const result = rows.find(row => row.id === prior.id);
  expect(result).toEqual({ ...prior, stamp: result.stamp, revision: result.revision });
});
