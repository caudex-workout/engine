import { readFile } from "node:fs/promises";
import { test, expect } from "../test.mjs";
import { athlete, openPlayground, output, run } from "./playground.mjs";

test.beforeEach(async ({ page }) => openPlayground(page));

test("rerunning confirms completion and shows edited loads alongside the session demo", async ({ page }) => {
  const status = page.locator("#action-status");
  const primary = page.locator("#result-summary .prescription").first();
  await expect(primary).toContainText("65.0 lb");
  await page.locator("#run-request").click();
  await expect(status).toContainText("Run 1");
  const request = JSON.parse(await page.locator("#request-editor").inputValue());
  request.methodologyState.data.exercises["incline-dumbbell-press"].load.amount = "75";
  await run(page, request);
  await expect(status).toContainText("Run 2");
  await expect(primary).toContainText("75.0 lb");
  await expect(page.locator("#result-summary .session-exercise").first()).toHaveText("Bench Press");
});

test("changing methodology clears stale state and exports a replayable request", async ({ page }) => {
  await page.locator("#methodology").selectOption("rpe-top-set-backoff");
  await page.locator("#run-request").click();
  const result = await output(page);
  expect(result.metadata.methodology.id).toBe("caudex.rpe-top-set-backoff");
  expect(result.explanations[1].code).toBe("load.selected.initial_estimated_one_rep_max");
  expect(result.recommendation.exercises[0].sets.map(set => set.kind))
    .toEqual(["top", "backoff", "backoff", "backoff"]);

  const downloaded = page.waitForEvent("download");
  await page.locator("#download-fixture").click();
  const download = await downloaded;
  expect(download.suggestedFilename()).toBe("caudex-rpe-top-set-backoff-request.json");
  const request = JSON.parse(await readFile(await download.path(), "utf8"));
  expect(request).toEqual(JSON.parse(await page.locator("#request-editor").inputValue()));
  expect(request).not.toHaveProperty("methodologyState");
  await page.reload();
  await expect(page.locator("body")).toHaveAttribute("data-status", "passed");
  expect((await run(page, request)).metadata.resultFingerprint).toBe(result.metadata.resultFingerprint);
});

test("temporary constraints change session slots and eligible substitutions", async ({ page }) => {
  const { recommendation, composition, swaps } = await run(page, athlete);
  expect(recommendation.resolvedTrainingContext.availableEquipmentIds).not.toContain("cable-stack");
  expect(composition.constrained.plan).toMatchObject({
    estimatedDurationMinutes: 34,
    omittedReasons: [{ slotId: "slot-4:lateral-raise", reason: "optimizer_tradeoff" }],
  });
  expect(swaps.progressionStateTransfer).toBe("independent");
  expect(swaps.selected.exerciseId).toBe("incline-dumbbell-press");
  expect(swaps.selected.reasons).toContain("movement_match");
  await page.getByRole("button", { name: "Swap primary exercise" }).click();
  expect((await output(page)).acceptedSwap).toEqual({
    fromExerciseId: "bench-press", toExerciseId: swaps.selected.exerciseId,
  });
  await expect(page.locator("#result-summary .session-exercise").first())
    .toHaveText("Incline Dumbbell Press");

  const longer = await run(page, {
    ...athlete, trainingContext: { ...athlete.trainingContext, availableMinutes: 45 },
  });
  expect(longer).not.toHaveProperty("acceptedSwap");
  const session = longer.composition.successful;
  expect(session.plan.estimatedDurationMinutes).toBe(40);
  expect(session.recommendation.exercises.map(item => item.exerciseId)).toEqual([
    "bench-press", "flat-dumbbell-press", "chest-supported-row", "dumbbell-lateral-raise",
  ]);
  expect(session.explanations[0].code).toBe("program.strategy.fixed_session");
  expect(longer.recommendation.resolvedTrainingContext.preferredDuration.preferredMinutes).toBe(60);
});
