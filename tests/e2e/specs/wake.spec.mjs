import { test, expect } from "../test.mjs";

async function start(page) {
  await page.goto("./");
  const coach = page.locator("#coach");
  const click = async name => {
    await coach.getByRole("button", { name, exact: true }).click();
    await expect(coach).not.toHaveAttribute("inert", "");
    await expect(coach.getByRole("alert")).toHaveCount(0);
  };
  await click("Track without a program");
  await click("Start empty workout");
  return {
    click, status: coach.locator(".screen-lock"),
    preference: coach.getByRole("checkbox", { name: "Request screen wake lock" }),
  };
}

test("screen wake preference survives denial, revocation, suspension and pause", async ({ page }) => {
  await page.addInitScript(() => {
    const wake = window.wake = {
      requests: 0, releases: 0,
      async request(type) {
        if (type !== "screen" || ++wake.requests === 1) throw new DOMException("Blocked", "NotAllowedError");
        const lock = wake.lock = new EventTarget();
        lock.release = async () => {
          wake.releases++;
          lock.dispatchEvent(new Event("release"));
        };
        return lock;
      },
    };
    Object.defineProperty(navigator, "wakeLock", { value: wake });
  });
  const { click, status, preference } = await start(page);
  const hidden = value => page.evaluate(hidden => {
    Object.defineProperty(document, "hidden", { value: hidden, configurable: true });
    document.dispatchEvent(new Event("visibilitychange"));
  }, value);
  await expect(preference).not.toBeChecked();
  await preference.click();
  await expect(status).toContainText("Denied");
  await expect(preference).toBeChecked();
  await hidden(true);
  await hidden(false);
  await expect(status).toContainText("Held");
  await page.evaluate(() => window.wake.lock.dispatchEvent(new Event("release")));
  await expect(status).toContainText("Released");
  await expect(preference).toBeChecked();
  await hidden(true);
  await hidden(false);
  await expect(status).toContainText("Held");
  await hidden(true);
  await expect(status).toContainText("Inactive");
  await hidden(false);
  await expect(status).toContainText("Held");
  await click("Pause");
  await expect(status).toContainText("Paused");
  await hidden(true);
  await hidden(false);
  expect(await page.evaluate(() => window.wake.requests)).toBe(4);
  await click("Resume workout");
  await expect(status).toContainText("Held");
  await preference.click();
  await expect(status).toContainText("Off");
  await hidden(true);
  await hidden(false);
  expect(await page.evaluate(() => window.wake.requests)).toBe(5);
  await preference.click();
  await expect(status).toContainText("Held");
  page.once("dialog", dialog => dialog.accept());
  await click("Abandon workout");
  await expect(status).toHaveCount(0);
  expect(await page.evaluate(() => window.wake.releases)).toBe(4);
});

test("unsupported screen wake lock leaves workout controls usable", async ({ page }) => {
  await page.addInitScript(() => Object.defineProperty(navigator, "wakeLock", { value: undefined }));
  const { click, status, preference } = await start(page);
  await expect(preference).toBeDisabled();
  await expect(status).toContainText("Unavailable");
  await click("Pause");
  await click("Resume workout");
});
