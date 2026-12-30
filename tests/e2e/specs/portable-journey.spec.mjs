import { test, expect } from "../test.mjs";
import { stored } from "./playground.mjs";

async function click(page, name) {
  const coach = page.locator("#coach");
  await coach.getByRole("button", { name, exact: true }).click();
  await expect(coach).not.toHaveAttribute("aria-busy", "true");
  await expect(coach.getByRole("alert")).toHaveCount(0);
}

function benchReps(athlete) {
  const bench = athlete.preview.result.recommendation.exercises.find(e => e.exerciseId === "bench");
  return Number(bench.sets[0].targetMetrics.find(m => m.code === "repetitions").value.amount);
}

test("move a paused program to a fresh offline device and progress from the combined results",
  async ({ browser, baseURL, page, context }, info) => {
    const source = await browser.newPage({ baseURL, timezoneId: "UTC" });
    const errors = [];
    source.on("pageerror", error => errors.push(error.message));
    const path = info.outputPath("training.json");
    let saved;
    try {
      await source.clock.setFixedTime(new Date("2026-06-01T09:00:00Z"));
      await source.goto("./");
      const coach = source.locator("#coach");
      await coach.getByLabel("Name", { exact: true }).fill("Sam");
      await coach.getByText("Schedule, exercises & progression").click();
      await coach.getByLabel("Progression for Bench press").selectOption("double");
      for (const name of ["Create athlete & start guided program", "Generate workout", "Accept & start", "Record set", "Pause"]) {
        await click(source, name);
      }
      await source.locator('a.settings').click();
      const download = source.waitForEvent("download");
      await click(source, "Export backup");
      await (await download).saveAs(path);
      [saved] = await stored(source);
      expect(errors).toEqual([]);
    } finally {
      await source.close();
    }

    await page.clock.setFixedTime(new Date("2026-06-01T09:15:00Z"));
    await page.goto("./#settings");
    await expect(page.locator("#offline-status")).toContainText("Offline ready");
    await context.setOffline(true);
    expect((await page.reload()).fromServiceWorker()).toBe(true);
    const coach = page.locator("#coach");
    const restore = coach.getByLabel("Restore backup");
    await expect(restore).toBeVisible();
    expect(await stored(page)).toEqual([]);
    page.once("dialog", dialog => dialog.accept());
    await restore.setInputFiles(path);
    const journal = async () => (await stored(page))[0];
    await expect.poll(async () => (await journal())?.workoutId).toBe(saved.workoutId);
    const restored = await journal();
    expect(restored).toEqual({ ...saved, revision: restored.revision, stamp: restored.stamp });
    await expect(coach.getByRole("button", { name: "Undo last restore" })).toHaveCount(0);
    await page.locator('#tabs a[href="#today"]').click();
    await click(page, "Resume workout");
    await expect(coach).toContainText("1 set logged · 5 sets left");
    for (let i = 0; i < 5; i++) await click(page, "Record set");
    await click(page, "Finish & review");
    await page.reload();
    await click(page, "Save workout");
    await page.reload();
    await page.clock.setFixedTime(new Date("2026-06-03T09:00:00Z"));
    await click(page, "Generate workout");
    await click(page, "Accept volume");
    const next = await journal();
    expect(next.entries).toHaveLength(1);
    const { completion } = next.entries[0];
    expect(completion.id).toBe(saved.workoutId);
    const sets = completion.exercises.flatMap(e => e.sets);
    const original = saved.tracking.snapshot.workouts[0].exercises.flatMap(e => e.sets);
    expect(sets.map(s => s.id)).toEqual(original.map(s => s.id));
    expect(sets[0].actualMetrics).toEqual(original[0].actualMetrics);
    expect(sets.every(s => s.status === "completed")).toBe(true);
    expect(next.planning.state.revision).toBe(1);
    expect(benchReps(next)).toBe(benchReps(saved) + 1);
    await click(page, "Accept & start");
    await click(page, "Record set");
    await page.reload();
    await expect(coach).toContainText("1 set logged");
    const continued = await journal();
    expect(continued.workoutId).not.toBe(saved.workoutId);
    expect(continued.entries).toEqual(next.entries);
  });
