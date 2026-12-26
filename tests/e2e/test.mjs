import { writeFile } from "node:fs/promises";
import { test as base, expect } from "@playwright/test";
export { expect };

export const test = base.extend({
  page: async ({ page, request }, use, info) => {
    const run = JSON.parse(process.env.CAUDEX_RUN);
    const errors = [], events = [];
    page.on("pageerror", error => errors.push(error.stack || error.message));
    page.on("console", msg => {
      if (msg.type() === "error") events.push(msg.text());
    });
    page.on("requestfailed", req => events.push([req.url(), req.failure()]));
    page.on("response", res => {
      if (res.status() >= 400) events.push([res.url(), res.status()]);
    });
    try {
      if (run.profile === "post") {
        await expect.poll(async () => {
          try {
            const response = await request.get("./build.json", { timeout: 5000 });
            run.deployed = await response.json();
            return response.ok() && Boolean(run.deployed.tarball) &&
              (!run.provenance.revision || run.deployed.revision === run.provenance.revision);
          } catch {
            return false;
          }
        }, { timeout: 90_000, intervals: [2000, 5000] }).toBe(true);
      }
      info.annotations.push({ type: "engine", description: (run.deployed ?? run.provenance).tarball });
      await use(page);
      expect(errors, "Uncaught browser exceptions").toEqual([]);
    } finally {
      if (info.status !== info.expectedStatus || errors.length) {
        const fixture = await page.locator("#request-editor").inputValue({ timeout: 1000 }).catch(() => null);
        await writeFile(info.outputPath("browser-diagnostics.json"),
          JSON.stringify({ run, errors, events, fixture }, null, 2));
      }
    }
  },
});
