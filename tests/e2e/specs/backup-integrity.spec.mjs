import { createHash } from "node:crypto";
import { test, expect } from "../test.mjs";
import { stored } from "./playground.mjs";

test("a backup preserves running effort and rejects broken draft, rest and volume state", async ({ page }) => {
  const start = Date.parse("2026-06-01T09:00:00Z");
  await page.clock.setFixedTime(start);
  await page.goto("./");
  const coach = page.locator("#coach");
  const click = async name => {
    await coach.getByRole("button", { name, exact: true }).click();
    await expect(coach).not.toHaveAttribute("inert", "");
    await expect(coach.getByRole("alert")).toHaveCount(0);
  };
  await click("Track without a program");
  await click("Start empty workout");
  await coach.getByLabel("Search exercises").fill("Air Bike");
  await click("Add exercise");
  await click("Start set timer");
  await page.goto("./#settings");
  const [original] = await stored(page);
  expect(original.training.draft.effortStartedAt).toBe(start);
  const download = page.waitForEvent("download");
  await click("Export backup");
  const path = await (await download).path();
  const restore = coach.getByLabel("Restore backup");
  for (const corrupt of [
    row => { row.training.draft.setId = "missing"; },
    row => { row.training.draft.values = [false]; },
    row => { row.training.autoRest = 1801; },
    row => { row.volume = { accepted: true }; },
    row => { delete row.workoutId; delete row.tracking; },
  ]) {
    const athlete = structuredClone(original);
    corrupt(athlete);
    const sha256 = createHash("sha256").update(JSON.stringify(athlete)).digest("hex");
    const backup = { format: "caudex-training", version: 2, athlete, sha256 };
    await restore.setInputFiles({ name: "broken.json", mimeType: "application/json",
      buffer: Buffer.from(JSON.stringify(backup)) });
    await expect(coach).not.toHaveAttribute("inert", "");
    await expect(coach.getByRole("alert")).toContainText("backup");
    expect(await stored(page)).toEqual([original]);
  }
  await page.goto("./#today");
  await page.clock.setFixedTime(start + 3250);
  await click("Pause");
  const [paused] = await stored(page);
  await page.goto("./#settings");
  page.once("dialog", dialog => dialog.accept());
  await restore.setInputFiles(path);
  await expect.poll(async () => (await stored(page))[0].stamp).not.toBe(paused.stamp);
  const [restored] = await stored(page);
  expect(restored).toEqual({ ...original, revision: restored.revision, stamp: restored.stamp });
  await page.reload();
  await page.goto("./#today");
  await click("Stop set timer");
  await expect(coach.getByLabel("Duration seconds", { exact: true })).toHaveValue("3.25");
});
