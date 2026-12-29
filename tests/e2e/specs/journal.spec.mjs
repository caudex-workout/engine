import { readFile } from "node:fs/promises";
import { test, expect } from "../test.mjs";
import { openPlayground } from "./playground.mjs";

async function click(page, name) {
  const journal = page.locator("#athlete");
  await journal.getByRole("button", { name, exact: true }).click({ timeout: 4000 });
  await expect(journal).not.toHaveAttribute("inert", "");
  await expect(journal.getByRole("alert")).toHaveCount(0);
}

test("train, restore actuals, review proposals and continue through a deload", async ({ page }) => {
  await openPlayground(page);
  const journal = page.locator("#athlete");
  await journal.getByLabel("Build sessions").fill("2");
  await click(page, "Create athlete");
  await click(page, "Generate workout");
  const original = await page.locator("#today h4").allTextContents();
  await click(page, "Substitute fly");
  expect(await page.locator("#today h4").allTextContents()).not.toEqual(original);
  await click(page, "Accept & start");
  await journal.getByLabel("repetitions", { exact: false }).fill("4");
  await click(page, "Record set");
  await page.reload();
  await expect(journal).toContainText("4 count");
  for (let i = 0; i < 5; i++) await click(page, "Record set");
  await journal.getByLabel("Chest stimulus").selectOption("low");
  await click(page, "Finish & review");
  await page.reload();
  await click(page, "Accept progression & advance");
  await journal.getByLabel("Simulate days").fill("7");
  await click(page, "Generate workout");
  await click(page, "Reject volume");
  await click(page, "Change constraints");
  await click(page, "Missed session");
  await click(page, "Accept missed session");
  await expect(journal).toContainText("deload · session 3");
  await click(page, "Generate workout");
  await click(page, "Accept & start");
  for (let i = 0; i < 2; i++) await click(page, "Record set");
  await click(page, "Finish & review");
  await click(page, "Keep previous loads & advance");
  await click(page, "Start next mesocycle");
  await expect(journal).toContainText("Cycle 2");
  await expect(journal).toContainText("Training history · 3 sessions");
});

test("diagnostics redact edits until consent and include build identity", async ({ page }) => {
  await openPlayground(page);
  await page.locator("#lab-input").fill("{private-test");
  await page.locator("#lab-run").click();
  async function report() {
    const download = page.waitForEvent("download");
    await page.locator("#lab-diagnostic").click();
    return JSON.parse(await readFile(await (await download).path(), "utf8"));
  }
  const safe = await report();
  expect(safe.run.redacted).toBe(true);
  expect(JSON.stringify(safe)).not.toContain("private-test");
  expect(safe.build.files["wasm/caudex.wasm"]).toHaveLength(64);
  await page.locator("#lab-private").check();
  const full = await report();
  expect(full.run.error.name).toBe("SyntaxError");
  expect(full.run.rawInput).toBe("{private-test");
  expect(full.athlete).toBeUndefined();
});

test("seeded volume changes the prescription and importing never replaces an athlete", async ({ page }) => {
  await openPlayground(page);
  const journal = page.locator("#athlete");
  await journal.getByLabel("Starting scenario").selectOption("2");
  await click(page, "Create athlete");
  const first = await journal.getByLabel("Local athlete").inputValue();
  await click(page, "Generate workout");
  await expect(page.locator("#today")).toContainText("Chest volume · increase");
  await click(page, "Accept volume");
  await expect(page.locator("#today")).toContainText("4 sets");
  await journal.getByText("New athlete or import scenario").click();
  await journal.getByLabel("Import scenario JSON as a new athlete").setInputFiles({
    name: "scenario.json", mimeType: "application/json",
    buffer: Buffer.from(JSON.stringify({ name: "Test", goal: "strength", equipment: "home", sessions: 1, estimate: 170 })),
  });
  await expect(journal).toContainText("Training history · 0 sessions");
  await journal.getByLabel("Local athlete").selectOption(first);
  await expect(page.locator("#today")).toContainText("4 sets");
  await expect(journal).toContainText("Training history · 2 sessions");
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true);
});

test("upper/lower schedule survives reload and rejects unavailable equipment", async ({ page }) => {
  await openPlayground(page);
  const journal = page.locator("#athlete");
  await journal.getByLabel("Starting scenario").selectOption("1");
  await click(page, "Create athlete");
  await click(page, "Missed session");
  await click(page, "Accept missed session");
  await page.reload();
  await journal.getByLabel("Unavailable today").selectOption("barbell");
  await journal.getByText("Generate workout").click();
  await expect(journal.getByRole("alert")).toContainText("equipment");
  await click(page, "Generate workout");
  await expect(page.locator("#today h4")).toHaveText(["Barbell squat", "Dumbbell Romanian deadlift", "Dumbbell calf raise", "Dumbbell lunge"]);
});

test("lab compares changed constraints and round-trips an exact fixture", async ({ page }) => {
  await openPlayground(page);
  await page.locator("#lab-operation").selectOption("adaptVolume");
  await expect(page.locator("#lab-status")).toContainText("adaptVolume returned");
  const input = JSON.parse(await page.locator("#lab-input").inputValue());
  expect(input.operation.compare).toBeDefined();
  await page.locator("#lab-pin").click();
  input.operation.compare.scenarios[0].delta.budget_minutes = 24;
  await page.locator("#lab-input").fill(JSON.stringify(input));
  await page.locator("#lab-run").click();
  await expect(page.locator("#lab-diff pre")).toContainText("budget_minutes");
  await page.locator("#lab-private").check();
  const download = page.waitForEvent("download");
  await page.locator("#lab-save").click();
  const path = await (await download).path();
  await page.locator("#lab-operation").selectOption("listCapabilities");
  await page.locator("#lab-file").setInputFiles(path);
  await expect(page.locator("#lab-operation")).toHaveValue("adaptVolume");
  await page.locator("#lab-run").click();
  await expect(page.locator("#lab-diff pre")).toHaveText("[]");
  await expect(page.locator("#lab-private")).not.toBeChecked();
});

test("recorded requests replay without advancing the athlete and history is opt-in", async ({ page }) => {
  await openPlayground(page);
  await click(page, "Create athlete");
  await click(page, "Generate workout");
  await page.getByText("Current athlete ·", { exact: false }).click();
  await page.locator("#lab-load").click();
  await expect(page.locator("#lab-operation")).toHaveValue("recommendProgram");
  await page.locator("#lab-run").click();
  await expect(page.locator("#lab-diff pre")).toHaveText("[]");
  const exportReport = async () => {
    const download = page.waitForEvent("download");
    await page.locator("#lab-diagnostic").click();
    return JSON.parse(await readFile(await (await download).path(), "utf8"));
  };
  const redacted = await exportReport();
  expect(redacted.run).toMatchObject({ redacted: true });
  expect(redacted.athlete).toBeUndefined();
  await page.locator("#lab-private").check();
  await page.locator("#lab-history").check();
  const complete = await exportReport();
  expect(complete.athlete.planning.state.revision).toBe(0);
  expect(complete.run.input.athleteProfile.id).toBe(complete.athlete.id);
  expect(complete.run.output).toEqual(complete.athlete.preview.result);
  expect(Object.keys(complete.policyVersions).length).toBeGreaterThan(0);
  await page.getByText("Scenario tools ·", { exact: false }).click();
  await click(page, "Reset as fresh copy");
  await expect(page.locator("#lab-history")).not.toBeChecked();
  await expect(page.locator("#athlete").getByLabel("Local athlete")).not.toHaveValue(complete.athlete.id);
});

test("lab projects set evidence and exposes ranked plateau options", async ({ page }) => {
  await openPlayground(page);
  const operation = page.locator("#lab-operation");
  const output = page.locator("#lab-output");
  await operation.selectOption("reviewPlateaus");
  await expect(output).toContainText('"persistent"');
  const review = JSON.parse(await output.textContent());
  expect(review.options).toEqual(["hold", "change_rep_range", "switch_progression"]);
  await operation.selectOption("adaptVolume");
  await page.locator("#lab-adaptive").selectOption("plateau_rows");
  await expect(output).toContainText('"plateau_rows"');
  const rows = JSON.parse(await output.textContent()).result.plateau_rows;
  expect(rows.length).toBeGreaterThan(0);
  expect(rows[0]).toMatchObject({ reps: 5, rpe_tenths: 80 });
});
