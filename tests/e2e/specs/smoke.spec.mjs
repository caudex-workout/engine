import { createHash } from "node:crypto";
import { test, expect } from "../test.mjs";
import { openPlayground, output } from "./playground.mjs";

test("the deployed WASM recommends the athlete's stored working load", async ({ page }) => {
  const [wasm] = await Promise.all([
    page.waitForResponse("./wasm/caudex.wasm"),
    openPlayground(page),
  ]);
  expect(wasm.ok()).toBe(true);
  expect(wasm.headers()["content-type"]).toMatch(/^application\/wasm\b/);
  const identity = await page.request.get("./build.json");
  const { files } = await identity.json();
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
});
