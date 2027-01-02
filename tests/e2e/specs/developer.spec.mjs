import { test, expect } from "../test.mjs";
import { athlete, openPlayground, output, run } from "./playground.mjs";

test.beforeEach(async ({ page }) => openPlayground(page));

test("a non-first lift follows exclusions while the single-method prescription stays fixed", async ({ page }) => {
  const before = await output(page);
  const request = structuredClone(athlete);
  request.trainingContext.excludedExerciseIds = ["chest-supported-row"];
  await page.locator("#request-editor").fill(JSON.stringify(request));
  await expect(page.locator("#output")).toBeEmpty();
  await expect(page.locator("#result-status")).toHaveText("Run required");
  const after = await run(page, request);
  expect(after.recommendation.exercises).toEqual(before.recommendation.exercises);
  expect(after.compositionInput.constraints.excludedExerciseIds).toEqual(["chest-supported-row"]);
  expect(before.composition.constrained.recommendation.exercises[2].exerciseId).toBe("chest-supported-row");
  expect(after.composition.constrained.recommendation.exercises[2].exerciseId).toBe("one-arm-dumbbell-row");
  await expect(page.locator("#result-summary .session-exercise").nth(2)).toHaveText("One Arm Dumbbell Row");
  await expect(page.locator("#result-summary .prescription").filter({ hasText: "one-arm-dumbbell-row" })).toHaveCount(3);
  await expect(page.locator("#action-status")).toContainText("unchanged");
});

test("lab resolves four layers and shows context issues without a stale snapshot", async ({ page }) => {
  const operation = page.locator("#lab-operation");
  await operation.selectOption("resolveTrainingContext");
  const input = page.locator("#lab-input");
  const query = JSON.parse(await input.inputValue());
  const resolve = async request => {
    await input.fill(JSON.stringify({ ...query, request }));
    await page.locator("#lab-run").click();
    return output(page, "#lab-output");
  };
  query.program = { requiredExerciseIds: ["press"] };
  query.session.readiness = [{ id: "today", dimension: "overall", value: 3,
    scaleMaximum: 5, observedAt: athlete.asOf }];
  const inherited = await resolve({ readiness: [], equipment: { override: ["rack", "rack"] } });
  expect(inherited.resolved).toMatchObject({
    availableEquipmentIds: ["rack"], readinessSource: "session", readiness: [{ id: "today" }],
    requiredExercises: [{ exerciseId: "press", source: "program" }],
  });
  expect((await resolve({ clearReadiness: true })).resolved.readiness).toEqual([]);
  const invalid = await resolve({ excludedExerciseIds: ["press"] });
  expect(invalid.resolved).toBeUndefined();
  expect(invalid.issues[0].code).toBe("context.exercise_required_excluded");
  await operation.selectOption("toAdaptiveGoals");
  expect((await output(page, "#lab-output")).goal_sources.primary).toBe("athlete_profile");
});

test("lab separates response changes from input edits and blocks stale pins", async ({ page }) => {
  const input = page.locator("#lab-input");
  await page.locator("#lab-operation").selectOption("estimateVolume");
  const request = JSON.parse(await input.inputValue());
  await page.locator("#lab-pin").click();
  request.work[0].setCount = 5;
  await input.fill(JSON.stringify(request));
  await expect(page.locator("#lab-output")).toBeEmpty();
  await expect(page.locator("#lab-pin")).toBeDisabled();
  await page.locator("#lab-run").click();
  expect((await output(page, "#lab-output")).muscles.find(m => m.muscleId === "pectoralis-major").credit).toBe(5_000_000);
  await expect(page.locator("#lab-status")).toContainText("Response changed");
  expect((await output(page, "#lab-diff pre"))[0].path).toMatch(/^\/output\//);

  await page.locator("#lab-pin").click();
  request.catalog[0].name = "Display name only";
  await input.fill(JSON.stringify(request));
  await page.locator("#lab-run").click();
  await expect(page.locator("#lab-status")).toContainText("Response unchanged");
  expect((await output(page, "#lab-diff pre"))[0].path).toBe("/input/catalog/0/name");
  await page.locator("#lab-clear").click();
  await expect(page.locator("#lab-diff")).toBeHidden();
  await expect(page.locator("#lab-status")).toContainText("Baseline cleared");
  await page.locator("#lab-operation").selectOption("listCapabilities");
  await input.fill("{}");
  await page.locator("#lab-run").click();
  await expect(page.locator("#lab-status")).toContainText("takes no arguments");
  await page.locator("#lab-reset").click();
  expect((await output(page, "#lab-output")).methodologies.length).toBeGreaterThan(0);
});

test("adaptive inputs invalidate prior evidence until composition runs again", async ({ page }) => {
  await page.locator("#adapt-run").click();
  await expect(page.locator("#adapt-summary")).toContainText("→ 4 fly sets");
  await page.locator("#adapt-time").selectOption("32");
  await expect(page.locator("#adapt-output")).toBeEmpty();
  await page.locator("#adapt-run").click();
  await expect(page.locator("#adapt-summary")).toContainText("→ 3 fly sets");
  expect((await output(page, "#adapt-output")).session.realization.binding).toBe("time_limit");
});

test("the optional fourth lift fits exactly at the composition budget", async ({ page }) => {
  const compose = availableMinutes => run(page, {
    ...athlete, trainingContext: { ...athlete.trainingContext, availableMinutes },
  });
  const short = await compose(39);
  expect(short.composition.constrained.recommendation.exercises).toHaveLength(3);
  const exact = await compose(40);
  expect(exact.composition.successful.plan.estimatedDurationMinutes).toBe(40);
  expect(exact.composition.successful.recommendation.exercises[3].exerciseId).toBe("dumbbell-lateral-raise");
});
