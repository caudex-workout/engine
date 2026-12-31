import { test, expect } from "../test.mjs";
import { stored } from "./playground.mjs";

test("progress paints weekly charts, comparable loads and program-filtered actuals offline", async ({ page }, info) => {
  await page.clock.setFixedTime(new Date("2026-06-01T10:00:00Z"));
  await page.goto("./");
  const root = page.locator("#coach");
  const field = name => root.getByLabel(name, { exact: true });
  const click = async name => {
    await root.getByRole("button", { name, exact: true }).click();
    await expect(root).not.toHaveAttribute("inert", "");
    await expect(root.getByRole("alert")).toHaveCount(0);
  };
  await click("Create athlete & start guided program");
  await page.clock.setFixedTime(new Date("2026-06-24T14:00:00Z"));
  await page.goto("./#history");
  page.on("dialog", dialog => dialog.accept());
  for (const [day, load, reps, minutes] of [
    ["03", "100", "6", "25"], ["10", "100", "8", "35"],
    ["19", "125", "5", "30"], ["23", "130", "6", "50"],
  ]) {
    await root.getByText("Add previous session", { exact: true }).click();
    await field("Finished at").fill("2026-06-" + day + "T08:00");
    await field("Elapsed time minutes").fill(minutes);
    if (day === "23") await root.getByRole("combobox", { name: "Program association", exact: true }).selectOption("current");
    await root.getByRole("combobox", { name: "Exercise to add", exact: true }).selectOption("bench");
    await click("Add exercise");
    await field("Load (lb)").fill(load);
    await field("Reps").fill(reps);
    await click("Save previous session");
  }
  const before = await stored(page);
  await expect(page.locator("#offline-status")).toContainText("Offline ready");
  await page.goto("./#progress");
  await page.context().setOffline(true);
  await page.reload();
  const plot = name => root.getByRole("group", { name, exact: true });
  const marks = name => plot(name).locator(".plot-column");
  const overview = marks("Weekly workouts · last 4 weeks");
  await expect(overview.last()).toBeInViewport();
  await expect(overview).toHaveCount(4);
  await page.screenshot({ path: info.outputPath("weekly-overview.png") });
  await expect(plot("Total weekly duration").locator("strong")).toHaveText(["25:00", "35:00", "1:20:00"]);
  await expect(plot("Average workout duration").locator("strong")).toHaveText(["25:00", "35:00", "40:00"]);
  await expect(plot("Best repetitions at this load").locator("strong")).toHaveText(["6", "8"]);
  await expect(plot("Personal records · new load highs in window · lb").locator("strong")).toHaveText(["100", "125", "130"]);
  await expect(plot("Weekly credited working sets").locator("strong")).toHaveText(["1", "1", "2"]);
  await expect(plot("Weekly sessions training this muscle").locator("strong")).toHaveText(["1", "1", "2"]);
  await expect(plot("Program adherence · completed turns")).toContainText("1 / 1");
  for (const scheme of ["light", "dark"]) {
    await page.emulateMedia({ colorScheme: scheme });
    const bars = marks("Maximum load · lb");
    await bars.first().scrollIntoViewIfNeeded();
    const sizes = await bars.evaluateAll(nodes => nodes.map(node => {
      const { width, height } = node.getBoundingClientRect();
      return { width, height, color: getComputedStyle(node).backgroundColor };
    }));
    expect(sizes).toHaveLength(4);
    expect(sizes[0].height / sizes[3].height).toBeCloseTo(100 / 130, 2);
    expect(sizes.every(item => item.width > 10 && item.color !== "rgba(0, 0, 0, 0)")).toBe(true);
    expect(await page.evaluate(() => document.body.scrollWidth <= innerWidth)).toBe(true);
    await page.screenshot({ path: info.outputPath("progress-" + scheme + ".png") });
  }
  await root.getByRole("combobox", { name: "Program filter", exact: true }).selectOption("manual");
  await expect(marks("Maximum load · lb")).toHaveCount(3);
  await expect(root).toContainText("No resolved program sessions");
  await root.getByRole("combobox", { name: "Program filter", exact: true }).selectOption("guided:journal-upper");
  await expect(marks("Maximum load · lb")).toHaveCount(1);
  await expect(root).toContainText("Repeat a load");
  await page.clock.setFixedTime(new Date("2026-08-01T14:00:00Z"));
  await page.reload();
  await expect(root).toContainText("Weekly workouts · 4 weeks through 6/24/2026");
  await expect(marks("Average workout duration")).toHaveCount(3);
  await root.getByRole("combobox", { name: "Time range", exact: true }).selectOption("4");
  await expect(root).toContainText("No completed workouts in this range.");
  expect(await stored(page)).toEqual(before);
});
