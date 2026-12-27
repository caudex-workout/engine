import { readFile } from "node:fs/promises";
import { test, expect } from "../test.mjs";
import { stored } from "./playground.mjs";

const coach = page => page.locator("#coach");
const action = (page, name) => coach(page).getByRole("button", { name, exact: true });

async function createPlan(page) {
  await page.goto("./");
  await coach(page).getByLabel("Name", { exact: true }).fill("Ren");
  await action(page, "Create athlete").click();
  await action(page, "Generate workout").click();
  await expect(action(page, "Accept & start")).toBeVisible();
}

test("two tabs cannot start competing workouts for one prescription", async ({ page, context }) => {
  await createPlan(page);
  const second = await context.newPage();
  await second.goto("./#today");
  await expect(action(second, "Accept & start")).toBeVisible();
  await action(page, "Accept & start").click();
  await expect.poll(async () => (await stored(page))[0].workoutId).toBeTruthy();
  const winner = await stored(page);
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
  copy.athlete.tracking.snapshot.workouts = [];
  await restore.setInputFiles({ name: "broken.json", mimeType: "application/json", buffer: Buffer.from(JSON.stringify(copy)) });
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
    await expect.poll(async () => (await stored(old))[0].tracking).toEqual(athlete.tracking);
    await old.reload();
    await expect.poll(async () => (await stored(old))[0].preview).toEqual(athlete.preview);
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
  const advance = "Accept progression & advance";
  await expect(action(page, advance)).toBeVisible();
  const [review] = await stored(page);
  expect(review.pending.evaluation.ok).toBe(true);
  await action(second, "Finish & review").click();
  await expect(coach(second).getByRole("alert")).toContainText("another tab");
  expect(await stored(page)).toEqual([review]);
  await action(page, advance).click();
  await expect(action(page, "Generate workout")).toBeVisible();
  await action(second, advance).click();
  await expect(coach(second).getByRole("alert")).toContainText("another tab");
  const [saved] = await stored(second);
  expect(saved.entries.map(entry => entry.completion)).toEqual([review.pending.completion]);
  expect(saved.planning.state).toEqual(review.pending.proposal.nextState);
  expect(saved.planning.state.revision).toBe(1);
  expect(saved.revision).toBe(review.revision + 1);
  expect(saved.pending).toBeUndefined();
  expect(saved.tracking).toBeUndefined();
  for (const lane of review.pending.evaluation.progressionStateProposals) {
    expect(saved.lanes[lane.stateId]).toEqual(lane.state);
  }
});
