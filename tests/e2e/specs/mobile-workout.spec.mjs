import { test, expect } from "../test.mjs";
import { stored } from "./playground.mjs";

test.use({ hasTouch: true, viewport: { width: 360, height: 720 } });

async function openTraining(page) {
  await page.goto("./");
  // The offline status can reflow the narrow header during the first tap.
  await expect(page.locator("#offline-status")).toContainText("Offline ready");
}

async function start(page) {
  await openTraining(page);
  const coach = page.locator("#coach");
  const button = name => coach.getByRole("button", { name, exact: true });
  async function tap(name) {
    await button(name).tap();
    await expect(coach).not.toHaveAttribute("inert", "");
    await expect(coach.getByRole("alert")).toHaveCount(0);
  }
  await tap("Track without a program");
  await tap("Start empty workout");
  const search = coach.getByLabel("Search exercises");
  await search.fill("bench press");
  await search.press("Enter");
  const choices = coach.getByLabel("Exercise to add");
  await expect(choices).toBeFocused();
  await choices.selectOption("bench");
  await tap("Add exercise");
  await expect(page.locator("#developer")).toBeHidden();
  return { coach, button, tap };
}

// A tap locator can auto-scroll past an obstruction that a thumb cannot.
async function reachable(control) {
  await expect.poll(() => control.evaluate(element => {
    const rect = element.getBoundingClientRect();
    const hit = document.elementFromPoint(rect.left + rect.width / 2, rect.top + rect.height / 2);
    return rect.width >= 44 && rect.height >= 44 && element.contains(hit);
  })).toBe(true);
}

test("the picker pages through the catalog and keeps equipment filtering explicit", async ({ page }) => {
  await openTraining(page);
  const coach = page.locator("#coach");
  const tap = name => coach.getByRole("button", { name, exact: true }).tap();
  await tap("Track without a program");
  await tap("Start empty workout");
  const picker = coach.getByRole("group", { name: "Choose an exercise" });
  const query = picker.getByLabel("Search exercises");
  const choices = picker.getByLabel("Exercise to add");
  const status = picker.getByRole("status");
  await expect(status).toContainText("All exercises · Showing 60 of");
  await tap("Show more matches");
  await expect(choices.locator("option")).toHaveCount(120);
  const later = await choices.locator("option").nth(87).getAttribute("value");
  await choices.selectOption(later);
  await tap("My equipment");
  await query.fill("no matching exercise");
  await query.press("Enter");
  await expect(query).toBeFocused();
  await expect(choices).toBeDisabled();
  await expect(status).toContainText("My equipment · No matches");
  await tap("Clear filters");
  await expect(query).toHaveValue("");
  await expect(status).toContainText("All exercises · Showing 60 of");
  await expect(choices).not.toHaveValue(later);
  await expect.poll(() => page.evaluate(() => document.body.scrollWidth <= innerWidth)).toBe(true);
});

test("repeat a set by touch, keep the workout after canceling discard, then review history", async ({ page }) => {
  const { coach, button, tap } = await start(page);
  const load = coach.getByLabel("Load (lb)", { exact: true });
  const reps = coach.getByLabel("Reps", { exact: true });
  await load.fill("85");
  await reps.fill("8");
  await tap("Record set");
  await expect(button("Skip rest")).toHaveCount(0);
  await tap("Start rest");
  for (const name of ["Add set", "Finish workout", "−15s", "+15s", "Skip rest"]) {
    await reachable(button(name));
  }
  await tap("Add set");
  await expect(load).toHaveValue("85");
  await expect(reps).toHaveValue("8");
  for (const name of ["Increase load", "Decrease reps", "Record set"]) {
    await reachable(button(name));
  }
  await tap("Increase load");
  await tap("Decrease reps");
  const adjusted = await load.inputValue();
  expect(Number(adjusted)).toBeGreaterThan(85);
  await expect(reps).toHaveValue("7");
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true);
  await tap("Record set");
  const confirmation = page.waitForEvent("dialog").then(dialog => dialog.dismiss());
  await tap("Abandon workout");
  await confirmation;
  await tap("Finish workout");
  await page.locator('#tabs a[href="#history"]').tap();
  await coach.locator("summary").filter({ hasText: "Completed" }).tap();
  await expect(coach).toContainText("Bench press");
  const [athlete] = await stored(page);
  const sets = athlete.entries[0].completion.exercises[0].sets;
  expect(sets).toHaveLength(2);
  expect(sets[1].actualMetrics).toContainEqual({ code: "repetitions", value: { amount: "7", unit: "count" } });
  expect(Number(sets[1].actualMetrics.find(metric => metric.code === "load").value.amount)).toBe(Number(adjusted));
});

test("rest uses elapsed wall time across app closures and can be switched off", async ({ page }) => {
  const { coach, tap } = await start(page);
  const rest = coach.getByRole("combobox", { name: "Auto rest", exact: true });
  await coach.getByLabel("Reps", { exact: true }).fill("8");
  await tap("Add set");
  await rest.selectOption("custom");
  await coach.getByLabel("Custom rest minutes").fill("1");
  await coach.getByLabel("Custom rest seconds").fill("7");
  await tap("Apply rest");
  await expect(coach).not.toHaveAttribute("inert", "");
  const startTime = Date.now() + 60_000;
  await page.clock.setFixedTime(startTime);
  await tap("Record set");
  await tap("+15s");
  const timer = coach.locator(".rest-clock");
  await expect(timer).toContainText("1:22");
  await tap("Pause");
  await page.clock.setFixedTime(startTime + 12_000);
  await page.reload();
  await tap("Resume workout");
  await expect(timer).toContainText("1:10");
  // Leave the app entirely so no interval or timeout can fire while away.
  for (const [elapsed, expected] of [[45_000, "0:37"], [85_000, "Rest over"]]) {
    await page.goto("about:blank");
    await page.clock.setFixedTime(startTime + elapsed);
    await page.goto("./");
    await expect(timer).toContainText(expected);
    await expect(rest).toHaveValue("custom");
  }
  await tap("Add set");
  await rest.selectOption("0");
  await expect(coach).not.toHaveAttribute("inert", "");
  await tap("Record set");
  await page.reload();
  await expect(rest).toHaveValue("0");
  await expect(coach.getByRole("button", { name: "Skip rest" })).toHaveCount(0);
  expect((await stored(page))[0].training.restUntil).toBeUndefined();
});

test("custom rest rejects invalid durations and resets to the athlete default", async ({ page }) => {
  const { coach, button, tap } = await start(page);
  const rest = coach.getByRole("combobox", { name: "Auto rest", exact: true });
  for (const [minutes, seconds] of [["", "0"], ["", "1.5"], ["30", "1"]]) {
    await rest.selectOption("custom");
    await coach.getByLabel("Custom rest minutes").fill(minutes);
    await coach.getByLabel("Custom rest seconds").fill(seconds);
    await button("Apply rest").tap();
    await expect(coach.getByRole("alert")).toContainText(/rest/i);
    expect((await stored(page))[0].training.autoRest).toBeUndefined();
    await page.reload();
  }
  await rest.selectOption("custom");
  await coach.getByLabel("Custom rest minutes").fill("30");
  await coach.getByLabel("Custom rest seconds").fill("0");
  await tap("Apply rest");
  await expect(coach.locator(".rest-clock")).toContainText("30:00");
  await rest.selectOption("");
  await expect(coach).not.toHaveAttribute("inert", "");
  await page.reload();
  await expect(rest).toHaveValue("");
  await expect(coach.locator(".rest-clock")).toContainText("1:30");
});

async function mockNotifications(page, decision) {
  await page.addInitScript(result => {
    Object.defineProperty(window, "Notification", { value: class {
      static get permission() { return sessionStorage.permission ?? "default"; }
      static async requestPermission() {
        sessionStorage.permission = result;
        return result;
      }
    } });
    ServiceWorkerRegistration.prototype.showNotification = async () => {
      sessionStorage.alerts = Number(sessionStorage.alerts ?? 0) + 1;
    };
  }, decision);
}

test("rest completion notifies once per interval and respects reduced motion", async ({ page }) => {
  await mockNotifications(page, "granted");
  await page.emulateMedia({ reducedMotion: "reduce" });
  const { coach, tap } = await start(page);
  const alerts = () => page.evaluate(() => Number(sessionStorage.alerts ?? 0));
  const time = Date.now() + 60_000;
  await page.clock.setFixedTime(time);
  await tap("Enable rest notifications");
  await tap("Start rest");
  await tap("Skip rest");
  await page.clock.setFixedTime(time + 90_000);
  await page.evaluate(() => document.dispatchEvent(new Event("visibilitychange")));
  expect(await alerts()).toBe(0);
  for (const count of [1, 2]) {
    await tap("Start rest");
    await page.clock.setFixedTime(time + (count + 1) * 90_000);
    await expect(coach.locator(".rest-over")).toHaveCSS("animation-name", "none");
    await expect.poll(alerts).toBe(count);
    await page.reload();
    await expect(coach.locator(".rest-clock")).toContainText("Rest over");
    await page.evaluate(() => document.dispatchEvent(new Event("visibilitychange")));
    expect(await alerts()).toBe(count);
  }
});

test("rest emphasis settles on the same panel and does not follow a restart", async ({ page }) => {
  await page.emulateMedia({ reducedMotion: "no-preference" });
  const { coach, tap } = await start(page);
  const time = Date.now() + 60_000;
  await page.clock.setFixedTime(time);
  await tap("Start rest");
  const clock = coach.locator(".rest-clock");
  const appearance = () => clock.evaluate(panel => {
    const style = getComputedStyle(panel);
    return [style.borderTopColor, style.backgroundColor, style.boxShadow, style.animationName];
  });
  const normal = await appearance();
  await clock.evaluate(panel => { panel.dataset.original = "yes"; });
  await page.clock.setFixedTime(time + 90_000);
  await expect(clock).toHaveCSS("animation-name", "rest-ready");
  await expect(clock).toHaveCSS("animation-name", "none", { timeout: 8000 });
  await expect(clock).toHaveAttribute("data-original", "yes");
  await expect(clock).toContainText("Rest over");
  expect(await appearance()).toEqual(normal);
  await tap("Start rest");
  await page.clock.setFixedTime(time + 180_000);
  await expect(clock).toHaveCSS("animation-name", "rest-ready");
  await page.evaluate(() => document.dispatchEvent(new Event("visibilitychange")));
  expect(await appearance()).toEqual(normal);
  await tap("Start rest");
  await page.clock.setFixedTime(time + 270_000);
  await expect(clock).toHaveCSS("animation-name", "rest-ready");
  await tap("Start rest");
  expect(await appearance()).toEqual(normal);
  await expect(clock).not.toContainText("Rest over");
});

test("recording feedback expires without moving the next set or hiding its picker", async ({ page }) => {
  const { coach, tap, button } = await start(page);
  await coach.getByLabel("Reps", { exact: true }).fill("7");
  await tap("Add set");
  await tap("Add set");
  await tap("Record set");
  const notice = coach.locator(".set-notice");
  await expect(notice).toContainText("Set 3 recorded");
  await expect(notice).toBeVisible();
  await tap("Record set");
  await expect(notice).toContainText("Set 1 recorded");
  const picker = coach.getByLabel("Current exercise");
  await expect(picker).toHaveCSS("border-top-width", "0px");
  await expect(picker.locator("option:checked")).toContainText("1 set left");
  const record = button("Record set");
  const before = await record.boundingBox();
  await expect(notice).toBeHidden();
  expect(await record.boundingBox()).toEqual(before);
  await expect(picker).toBeVisible();
  await expect(picker.locator("option:checked")).toContainText("1 set left");
});

test("denied notifications leave the visual rest timer available", async ({ page }) => {
  await mockNotifications(page, "denied");
  const { coach, tap } = await start(page);
  await tap("Enable rest notifications");
  await expect(coach).toContainText(/denied|blocked/i);
  await tap("Start rest");
  await page.clock.setFixedTime(Date.now() + 95_000);
  await expect(coach.locator(".rest-clock")).toContainText("Rest over");
  expect(await page.evaluate(() => sessionStorage.alerts)).toBeUndefined();
});

test("manual tracking saves valid rest defaults and rejects out-of-range durations", async ({ page }) => {
  await openTraining(page);
  const coach = page.locator("#coach");
  await coach.getByRole("button", { name: "Track without a program" }).tap();
  await expect(coach.getByRole("button", { name: "Start empty workout" })).toBeVisible();
  await page.locator(".site-header .settings").tap();
  const input = coach.getByRole("spinbutton", { name: "Rest seconds" });
  for (const [seconds, saved] of [[0, 90], [1, 1], [1800, 1800], [1801, 1800]]) {
    await coach.getByRole("spinbutton", { name: "Rest minutes" }).fill(String(Math.floor(seconds / 60)));
    await input.fill(String(seconds % 60));
    await coach.getByRole("button", { name: "Save preferences" }).tap();
    await expect(coach).not.toHaveAttribute("inert", "");
    if (seconds !== saved) {
      await expect(coach.getByRole("alert")).toContainText(/rest/i);
    } else {
      await expect(coach.getByRole("alert")).toHaveCount(0);
    }
    await page.reload();
    await expect(input).toHaveValue(String(saved % 60));
    await expect(coach.getByRole("spinbutton", { name: "Rest minutes" })).toHaveValue(String(Math.floor(saved / 60) || ""));
  }
});

test("Today links to Upcoming and Programs keeps templates while diagnostics stay in Settings", async ({ page }) => {
  await openTraining(page);
  const coach = page.locator("#coach");
  await coach.getByRole("button", { name: "Create athlete & start guided program" }).tap();
  await expect(page.getByRole("link", { name: "Developer playground" })).toHaveCount(0);
  await coach.getByRole("link", { name: "Upcoming sessions" }).tap();
  await expect(coach.getByRole("listitem").first()).toContainText("Open on Today");
  await expect(page.locator("#tabs [aria-current=page]")).toHaveText("Training");
  await coach.getByRole("link", { name: "Manage programs and start rotations" }).tap();
  await coach.getByRole("link", { name: "Templates" }).tap();
  await expect(coach.getByRole("button", { name: "Create template" })).toBeVisible();
  await expect(page.locator("#tabs [aria-current=page]")).toHaveText("Programs");
  await page.locator(".settings").tap();
  await coach.getByRole("link", { name: "Developer playground" }).tap();
  await expect(page.locator("#request-editor")).toBeVisible();
  await expect(page.locator("#training")).toBeHidden();
});

test("workout time includes rest and excludes multiple pauses across offline reloads", async ({ page, context }) => {
  const startTime = Date.UTC(2026, 10, 22, 12);
  const at = seconds => page.clock.setFixedTime(startTime + seconds * 1000);
  await at(0);
  const { coach, tap } = await start(page);
  const timer = coach.locator(".workout-clock");
  await coach.getByLabel("Reps", { exact: true }).fill("8");
  await at(10);
  await tap("Record set");
  await at(70);
  await tap("Pause");
  await context.setOffline(true);
  await at(130);
  await page.reload();
  await expect(timer).toHaveText("Active 1:10 · Elapsed 2:10");
  await tap("Resume workout");
  await at(155);
  await tap("Pause");
  await at(175);
  await tap("Resume workout");
  await at(3700);
  await page.reload();
  await expect(timer).toHaveText("Active 1:00:20 · Elapsed 1:01:40");
  await tap("Finish workout");
  const [athlete] = await stored(page);
  expect(athlete.entries[0].tracked.timing).toEqual({ activeMs: 3620000, elapsedMs: 3700000 });
  await page.goto("./#history");
  await coach.locator("summary").filter({ hasText: "Completed" }).click();
  await expect(coach).toContainText("Active 1:00:20 · Elapsed 1:01:40");
});

test("hold steppers, cancel and release without a trailing click", async ({ page, browserName }) => {
  const { coach, button, tap } = await start(page);
  const reps = coach.getByLabel("Reps", { exact: true });
  const plus = button("Increase reps");
  await tap("Increase reps");
  await expect(reps).toHaveValue("1");
  await plus.press("Space");
  await expect(reps).toHaveValue("2");
  await plus.hover();
  await page.mouse.down();
  await expect.poll(async () => Number(await reps.inputValue())).toBeGreaterThan(3);
  await page.evaluate(() => window.dispatchEvent(new Event("blur")));
  const stopped = await reps.inputValue();
  await page.mouse.up();
  await page.waitForTimeout(220);
  await expect(reps).toHaveValue(stopped);
  await reps.fill("2");
  await button("Decrease reps").focus();
  await page.keyboard.down("Enter");
  await expect(reps).toHaveValue("0");
  await page.keyboard.up("Enter");
  await expect(reps).toHaveValue("0");

  if (browserName === "chromium") {
    const session = await page.context().newCDPSession(page);
    const box = await plus.boundingBox();
    const touch = type => session.send("Input.dispatchTouchEvent", { type,
      touchPoints: type === "touchStart" ? [{ x: box.x + box.width / 2, y: box.y + box.height / 2 }] : [] });
    for (const end of ["touchCancel", "touchEnd"]) {
      await reps.fill("0");
      await touch("touchStart");
      await expect.poll(async () => Number(await reps.inputValue())).toBeGreaterThan(1);
      await touch(end);
      const released = await reps.inputValue();
      await page.waitForTimeout(220);
      await expect(reps).toHaveValue(released);
    }
  }
});

test("touch logging preserves drafts across exercises and announces each transition once", async ({ page }) => {
  const { coach, button, tap } = await start(page);
  const reps = coach.getByLabel("Reps", { exact: true });
  const selector = coach.getByLabel("Current exercise");
  const record = button("Record set");
  const rest = await button("Start rest").boundingBox();
  const size = await record.boundingBox();
  expect(size.width).toBeGreaterThanOrEqual(rest.width);
  expect(size.height).toBeGreaterThanOrEqual(rest.height);
  await reps.fill("7");
  await tap("Add set");
  await expect(reps).toHaveValue("7");
  await reps.fill("9");
  await coach.locator("summary").filter({ hasText: /^Add exercise$/ }).tap();
  await coach.getByLabel("Search exercises").fill("plank");
  await coach.getByLabel("Exercise to add").selectOption("free-exercise-db:Plank");
  await tap("Add exercise");
  await coach.getByLabel("Duration seconds", { exact: true }).fill("45");
  await selector.selectOption({ index: 0 });
  await expect(reps).toHaveValue("7");
  await expect(coach.locator(".exercise-transition")).toHaveCount(0);
  await tap("Record set");
  // A second activation on the newly rendered button must not log the next draft.
  await record.evaluate(element => element.click());
  await expect(coach).toContainText("1 set logged · 2 sets left");
  await expect(reps).toHaveValue("9");
  await expect(coach.locator(".set-notice")).toContainText("Set 1 recorded");
  await expect(coach.locator(".exercise-transition")).toHaveCount(0);
  await tap("Record set");
  await expect(coach.locator(".set-notice")).toContainText("Next exercise · Plank");
  await expect(coach.locator(".exercise-transition")).toBeVisible();
  await expect(button("Skip rest")).toBeVisible();
  await expect(coach.getByLabel("Duration seconds", { exact: true })).toHaveValue("45");
  await tap("Record set");
  await expect(coach.locator(".set-notice")).toContainText("No sets left");
  await expect(coach).toContainText("3 sets logged · 0 sets left");
  await expect(coach.locator(".exercise-transition")).toHaveCount(0);
  await expect(button("Skip rest")).toHaveCount(0);
  await page.setViewportSize({ width: 720, height: 360 });
  await page.evaluate(() => { document.documentElement.style.fontSize = "125%"; });
  await tap("Add set");
  await expect(coach.getByLabel("Duration seconds", { exact: true })).toHaveValue("45");
  await record.scrollIntoViewIfNeeded();
  await reachable(record);
  await tap("Remove set");
  await selector.selectOption({ index: 0 });
  await tap("Add set");
  await reps.fill("11");
  await tap("Record set");
  await expect(coach.locator(".set-notice")).toContainText("No sets left");
  await expect(selector.locator("option:checked")).toContainText("Bench press");
  await tap("Add set");
  await expect(reps).toHaveValue("11");
  expect(await page.evaluate(() => document.body.scrollWidth <= innerWidth)).toBe(true);
});

test("the settings gear and athlete selector fit a narrow training header", async ({ page }) => {
  await openTraining(page);
  const coach = page.locator("#coach");
  const name = coach.getByLabel("Name", { exact: true });
  await name.fill("   ");
  await coach.getByRole("button", { name: "Track without a program" }).tap();
  await expect(coach.getByRole("alert")).toContainText("athlete name");
  expect(await stored(page)).toEqual([]);
  await name.fill("M".repeat(60));
  await coach.getByRole("button", { name: "Track without a program" }).tap();
  await expect(coach.getByRole("button", { name: "Start empty workout" })).toBeVisible();
  const settings = page.getByRole("link", { name: "Settings", exact: true });
  await settings.tap();
  await expect(settings).toHaveAttribute("aria-current", "page");
  const more = coach.locator("details").filter({ hasText: "Add another athlete" }).first();
  await more.locator("summary").first().tap();
  await more.getByLabel("Name", { exact: true }).fill("Kit");
  await more.getByRole("button", { name: "Create athlete & start guided program" }).tap();
  const selector = coach.getByRole("combobox", { name: "Switch athlete" });
  await expect(selector).toBeVisible();
  const guided = (await stored(page)).find(a => a.config.name === "Kit");
  expect(guided.workoutId).toBeUndefined();
  expect(guided.planning.state.revision).toBe(0);
  await selector.selectOption({ label: "M".repeat(60) });
  await expect(coach.getByRole("button", { name: "Start empty workout" })).toBeVisible();
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true);
});

test("Training projects guided turns without consuming them or inventing dates", async ({ page }) => {
  await openTraining(page);
  const coach = page.locator("#coach");
  const tap = async name => {
    await coach.getByRole("button", { name, exact: true }).tap();
    await expect(coach).not.toHaveAttribute("inert", "");
  };
  await coach.getByRole("combobox", { name: "Program", exact: true }).selectOption("split");
  await coach.getByText("Schedule, exercises & progression").tap();
  await coach.getByLabel("Build sessions per role").fill("1");
  await coach.getByLabel("monday").check();
  await tap("Create athlete & start guided program");
  const before = await stored(page);
  await page.locator("#tabs").getByText("Training").tap();
  await coach.getByRole("link", { name: "Upcoming" }).tap();
  await expect(page.locator("#tabs [aria-current=page]")).toHaveText("Training");
  await expect(coach).toContainText("monday (reminders only)");
  const turns = coach.locator("ol.schedule").first();
  await expect(turns.locator("li")).toHaveCount(3);
  await expect(turns).toContainText("Next · 1 · upper");
  await expect(turns).toContainText("Projected · 2 · lower");
  await expect(turns).toContainText("Projected · 3 · upper · deload");
  await expect(turns).not.toContainText(/\d{4}-\d{2}-\d{2}/);
  expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(360);
  expect(await stored(page)).toEqual(before);
  for (let i = 1; i <= 3; i++) {
    await page.goto("./#today");
    await tap("Mark session as missed");
    await tap("Confirm missed session");
    const resolved = await stored(page);
    await page.goto("./#upcoming");
    await expect(coach).toContainText("Confirmed misses this cycle · " + i);
    await expect(turns.locator("li")).toHaveCount(3 - i);
    expect(await stored(page)).toEqual(resolved);
  }
  await expect(coach).toContainText("Cycle complete");
  await page.goto("./#progress");
  await expect(coach).toContainText("0 of 3 resolved program sessions completed");
  await expect(coach).toContainText("No completed workouts in this range");
});
