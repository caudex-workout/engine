import { test, expect } from "../test.mjs";
import { stored } from "./playground.mjs";

test.use({ hasTouch: true, viewport: { width: 375, height: 667 } });

test("compact phone v1 · correct a lift and finish a timed exercise across an offline pause", async ({ page, context }) => {
  const at = seconds => page.clock.setFixedTime(Date.UTC(2026, 11, 15, 9) + seconds * 1000);
  await at(0);
  await page.goto("./");
  await expect(page.locator("#offline-status")).toContainText("Offline ready");
  const coach = page.locator("#coach");
  const button = name => coach.getByRole("button", { name, exact: true });
  async function tap(name) {
    await button(name).tap();
    await expect(coach).not.toHaveAttribute("inert", "");
    await expect(coach.getByRole("alert")).toHaveCount(0);
  }
  async function visibleToThumb(control) {
    // Check the current scroll position, before Playwright can scroll a control into view.
    await expect.poll(() => control.evaluate(element => {
      const { width, height, left, top } = element.getBoundingClientRect();
      const hit = document.elementFromPoint(left + width / 2, top + height / 2);
      return width >= 44 && height >= 44 && element.contains(hit);
    })).toBe(true);
  }
  async function redAction(name, property) {
    const [red, green, blue] = await button(name).evaluate((element, property) =>
      getComputedStyle(element)[property].match(/\d+/g).map(Number), property);
    expect(red).toBeGreaterThan(1.5 * Math.max(green, blue));
  }
  await tap("Track without a program");
  await tap("Start empty workout");
  await coach.getByLabel("Search exercises").fill("bench press");
  await coach.getByLabel("Exercise to add").selectOption("bench");
  await tap("Add exercise");
  const reps = coach.getByLabel("Reps", { exact: true });
  const load = coach.getByLabel("Load (lb)", { exact: true });
  await load.fill("81");
  await reps.fill("7");
  await tap("Add set");
  await expect(load).toHaveValue("81");
  await expect(reps).toHaveValue("7");
  await coach.getByText("Edit exercise & sets", { exact: true }).tap();
  await redAction("Remove exercise", "backgroundColor");
  await redAction("Remove set", "backgroundColor");
  const picker = coach.getByRole("group", { name: "Choose a replacement" });
  const search = picker.getByLabel("Search alternatives");
  await search.fill("plank");
  await expect(picker.getByRole("status")).toContainText("All exercises · Showing");
  await picker.getByLabel("Replacement").selectOption("free-exercise-db:Plank");
  page.once("dialog", dialog => dialog.dismiss());
  await tap("Swap exercise");
  await expect(reps).toHaveValue("7");
  await tap("Remove set");
  await coach.locator("summary").filter({ hasText: /^Add exercise$/ }).tap();
  await coach.getByLabel("Search exercises").fill("plank");
  await coach.getByLabel("Exercise to add").selectOption("free-exercise-db:Plank");
  await tap("Add exercise");
  const selector = coach.getByLabel("Current exercise");
  await selector.selectOption({ index: 0 });
  await expect(reps).toHaveValue("7");
  await at(20);
  await tap("Record set");
  await expect(coach.locator(".exercise-transition")).toContainText("Next exercise · Plank");
  await visibleToThumb(selector);
  await visibleToThumb(button("Skip rest"));
  await at(115);
  await expect(coach.locator(".rest-clock")).toContainText("Rest over");
  await tap("Start set timer");
  await at(152);
  await tap("Pause");
  await context.setOffline(true);
  await at(212);
  await page.reload();
  await tap("Resume workout");
  await expect(coach.getByLabel("Duration seconds", { exact: true })).toHaveValue("37");
  await tap("Record set");
  await selector.selectOption({ index: 0 });
  const result = coach.locator(".set-list button").first();
  await result.tap();
  await reps.fill("5");
  await redAction("Cancel edit", "color");
  await tap("Cancel edit");
  await result.tap();
  await expect(reps).toHaveValue("7");
  await tap("Decrease reps");
  await tap("Save correction");
  await expect(coach.locator(".set-notice")).toContainText("Correction saved");
  await expect(coach).toContainText("2 sets logged · 0 sets left");
  await at(220);
  await tap("Finish workout");
  await page.reload();
  const [athlete] = await stored(page);
  const [entry] = athlete.entries;
  expect(entry.tracked.timing).toEqual({ elapsedMs: 220000, activeMs: 160000 });
  const [lift, hold] = entry.completion.exercises;
  expect(lift.sets).toHaveLength(1);
  expect(lift.sets[0].actualMetrics).toContainEqual({ code: "repetitions", value: { amount: "6", unit: "count" } });
  expect(hold.sets[0].actualMetrics).toContainEqual({ code: "duration", value: { amount: "37", unit: "s" } });
  expect(entry.durationSources[hold.sets[0].id]).toBe("measured");
});
