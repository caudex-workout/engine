import { test, expect } from "../test.mjs";
import { athlete, openPlayground, output, run } from "./playground.mjs";

test("malformed JSON and an unsupported version fail distinctly and recover", async ({ page }) => {
  await openPlayground(page);
  const original = await output(page);
  await page.locator("#request-editor").fill("{");
  await page.locator("#run-request").click();
  await expect(page.locator("body")).toHaveAttribute("data-status", "failed");
  await expect(page.locator("#result-status")).toHaveText("Error");
  await expect(page.locator("#explanations li")).toHaveCount(0);

  const rejected = await run(page, { ...athlete, schemaVersion: 999 });
  expect(rejected.ok).toBe(false);
  expect(rejected.issues[0]).toMatchObject({
    code: "protocol.unsupported_version", severity: "error", path: "/",
  });
  await expect(page.locator("#result-summary")).toContainText("protocol.unsupported_version");
  expect((await run(page, athlete)).metadata.resultFingerprint).toBe(original.metadata.resultFingerprint);
  await expect(page.locator("body")).toHaveAttribute("data-status", "passed");
});

for (const asset of ["dist/app.js", "wasm/caudex.wasm"]) {
  test(`startup recovers after a failed ${asset} download`, async ({ page }) => {
    await page.route(`**/${asset}*`, route => route.abort(), { times: 1 });
    await page.goto("./#developer");
    await expect(page.locator("#action-status")).toContainText("could not start");
    await expect(page.locator("#run-request")).toBeDisabled();
    await page.getByRole("link", { name: "Reload playground" }).click();
    await expect(page.locator("#run-request")).toBeEnabled();
    await expect(page.locator("#result-status")).toHaveText("Recommended");
  });
}
