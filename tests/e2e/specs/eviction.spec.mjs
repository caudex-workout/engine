import { test, expect } from "../test.mjs";
import { stored } from "./playground.mjs";

for (const mode of ["unsupported", "already granted", "grant", "deny", "reject", "unknown"]) {
  test("browser eviction protection · " + mode, async ({ page }) => {
    await page.addInitScript(mode => {
      const storage = {};
      Object.defineProperty(navigator, "storage", { value: storage, configurable: true });
      window.decision = mode;
      Object.defineProperties(storage, {
        persisted: { value: mode === "unsupported" ? undefined : async () => {
          if (window.decision === "unknown") throw new Error("Cannot check");
          return mode === "already granted" || localStorage.getItem("test-grant") === "yes";
        } },
        persist: { value: mode === "unsupported" ? undefined : async () => {
          localStorage.setItem("test-asks", String(Number(localStorage.getItem("test-asks")) + 1));
          if (window.decision === "reject") throw new Error("Cannot request");
          if (window.decision === "grant") localStorage.setItem("test-grant", "yes");
          return window.decision === "grant";
        } },
      });
    }, mode);
    const asks = () => page.evaluate(() => Number(localStorage.getItem("test-asks")));
    const coach = page.locator("#coach");
    const retry = coach.getByRole("button", { name: "Ask browser for eviction protection" });
    await page.goto("./");
    const create = coach.getByRole("button", { name: "Track without a program" });
    await expect(create).toBeVisible();
    expect(await asks()).toBe(0);
    await create.click();
    await expect(coach.getByRole("button", { name: "Start empty workout" })).toBeVisible();
    const initial = await stored(page);
    const count = ["grant", "deny", "reject"].includes(mode) ? 1 : 0;
    await expect.poll(asks).toBe(count);
    await page.goto("./#settings");
    const expected = {
      unsupported: "unavailable", "already granted": "granted", grant: "granted",
      deny: "not granted", reject: "request failed", unknown: "status unknown",
    };
    await expect(coach).toContainText("Eviction protection " + expected[mode]);
    await expect(coach).toContainText("cannot prevent clearing site data");
    await page.reload();
    await expect(coach).toContainText("Eviction protection " +
      (mode === "reject" ? "not granted" : expected[mode]));
    expect(await asks()).toBe(count);
    if (["deny", "reject", "unknown"].includes(mode)) {
      await page.evaluate(() => { window.decision = "grant"; });
      await retry.click();
      await expect(coach).toContainText("Eviction protection granted.");
      expect(await asks()).toBe(count + 1);
    }
    await expect(retry).toBeHidden();
    expect(await stored(page)).toEqual(initial);
  });
}
