import { createHash } from "node:crypto";
import { test, expect } from "../test.mjs";
import { openPlayground, output } from "./playground.mjs";

test("the deployed WASM recommends the athlete's stored working load", async ({ page, baseURL }) => {
  const outsideSite = [];
  page.on("request", request => {
    if (!request.url().startsWith(baseURL)) outsideSite.push(request.url());
  });
  const [script, wasm] = await Promise.all([
    page.waitForResponse(response => response.url().split("?")[0] === baseURL + "dist/app.js"),
    page.waitForResponse(response => response.url().split("?")[0] === baseURL + "wasm/caudex.wasm"),
    openPlayground(page),
  ]);
  expect(wasm.ok()).toBe(true);
  expect(wasm.headers()["content-type"]).toMatch(/^application\/wasm\b/);
  const identity = await page.request.get("./build.json");
  const { files, version, revision } = await identity.json();
  for (const response of [script, wasm]) {
    expect(new URL(response.url()).searchParams.get("rev")).toBe(revision);
  }
  await expect(page.locator("#run-request")).toBeEnabled();
  await expect(page.locator(".retry-engine")).toBeHidden();
  const build = page.locator("#build-identity");
  await expect(build).toBeVisible();
  await expect(build).toContainText(version);
  await expect(build).toContainText(revision);
  expect(createHash("sha256").update(await wasm.body()).digest("hex"))
    .toBe(files["wasm/caudex.wasm"]);
  const result = await output(page);
  expect(result.ok).toBe(true);
  expect(result.metadata.methodology.id).toBe("caudex.double-progression");
  expect(result.explanations[0].code).toBe("exercise.selected.available_equipment");
  const [press] = result.recommendation.exercises;
  expect(press.exerciseId).toBe("incline-dumbbell-press");
  expect(press.sets).toHaveLength(3);
  expect(press.sets[0].targetMetrics).toContainEqual({
    code: "load", value: { amount: "65.0", unit: "lb" },
  });
  await expect(page.locator("#result-status")).toHaveText("Recommended");

  // This fixture is fetched only when the athlete composes a session.
  await page.locator("#adapt-run").click();
  await expect(page.locator("#adapt-summary")).toContainText("→ 4 fly sets");
  expect(outsideSite, "Playground requests outside the project site").toEqual([]);
});
