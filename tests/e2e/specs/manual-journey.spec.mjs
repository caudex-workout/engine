import { test, expect } from "../test.mjs";
import { stored } from "./playground.mjs";

function results(entry) {
  return entry.completion.exercises.map(exercise => [
    exercise.exerciseId,
    ...exercise.sets.map(set => {
      expect(set.status).toBe("completed");
      const value = code => set.actualMetrics.find(metric => metric.code === code).value;
      expect(value("load").unit).toBe("lb");
      return [value("load").amount, value("repetitions").amount];
    }),
  ]);
}

test("finish an interrupted gym session offline and train from its template without changing the original",
  async ({ page, context }, info) => {
    const coach = page.locator("#coach");
    const athlete = async () => (await stored(page))[0];
    const field = name => coach.getByLabel(name, { exact: true });
    const press = async control => {
      if (info.project.use.hasTouch) await control.tap();
      else await control.click();
      await expect(coach).not.toHaveAttribute("inert", "");
      await expect(coach.getByRole("alert")).toHaveCount(0);
    };
    const button = name => press(coach.getByRole("button", { name, exact: true }));
    const expand = name => press(coach.locator("summary").filter({ hasText: name }));
    const add = async name => {
      await field("Search exercises").fill(name);
      await coach.getByRole("combobox", { name: "Exercise to add" }).selectOption({ label: name });
      await button("Add exercise");
      await expect(coach.getByRole("heading", { name, exact: true })).toBeVisible();
    };
    const log = async (load, reps) => {
      await field("Load (lb)").fill(load);
      await field("Reps").fill(reps);
      await button("Record set");
    };

    await page.clock.setFixedTime(new Date("2026-06-01T09:00:00Z"));
    await page.goto("./");
    await expect(page.locator("#offline-status")).toContainText("Offline ready");
    await field("Name").fill("Rae");
    await button("Track without a program");
    await press(page.locator(".site-header .settings"));
    await expand("Equipment & load increments");
    await field("Cable").uncheck();
    await field("Barbell increment (lb)").fill("10");
    await button("Save equipment");
    await press(page.locator('#tabs a[href="#today"]'));
    await button("Start empty workout");
    expect((await athlete()).tracking.snapshot.workouts[0].exercises).toEqual([]);
    await add("Bench press");
    await expand("How to log a set");
    await expect(coach.getByText(/RIR is how many/)).toBeVisible();
    await log("95", "8");
    await button("Add set");
    await button("Increase load");
    await expect(field("Load (lb)")).toHaveValue("105");
    await button("Decrease reps");
    await button("Record set");
    await expand(/^Add exercise$/);
    await add("Barbell squat");
    await expand("Edit exercise & sets");
    await button("Move exercise up");
    await field("Load (lb)").fill("155");
    await field("Reps").fill("5");
    await button("Pause");
    const paused = (await athlete()).tracking.snapshot.workouts[0];
    expect(paused.status).toBe("paused");
    expect(paused.exercises.map(e => e.exerciseId)).toEqual(["squat", "bench"]);

    await page.goto("about:blank");
    await context.setOffline(true);
    expect((await page.goto("./")).fromServiceWorker()).toBe(true);
    await expect(coach).toContainText("2 sets logged · 1 set left");
    const restored = await athlete();
    expect(restored.config.name).toBe("Rae");
    expect(restored.collections.find(c => c.id === restored.usualCollectionId).available).not.toContain("cable");
    expect(restored.tracking.snapshot.workouts).toEqual([paused]);
    await button("Resume workout");
    await expect(coach.getByRole("heading", { name: "Barbell squat" })).toBeVisible();
    await expect(field("Load (lb)")).toHaveValue("155");
    await expect(field("Reps")).toHaveValue("5");
    await button("Record set");
    await button("Finish workout");
    await press(page.locator('#tabs a[href="#history"]'));
    await expand("Manual workout");
    await expect(coach).toContainText("3 sets");
    await expect(coach).toContainText("105 lb");
    const [original] = (await athlete()).entries;
    expect(original.completion.id).toBe(paused.id);
    expect(results(original)).toEqual([
      ["squat", ["155", "5"]], ["bench", ["95", "8"], ["105", "7"]],
    ]);
    await expand("Create template from workout");
    await field("New template name").fill("Gym day");
    await button("Save as template");
    await press(coach.getByRole("link", { name: "View templates" }));
    await expect(coach.locator("summary").filter({ hasText: "Bench press" })).toContainText(/95 lb.*105 lb/);
    const [template] = (await athlete()).templates;
    expect(template.exercises).toEqual(original.completion.exercises.map(e => ({
      exerciseId: e.exerciseId, sets: e.sets.map(s => ({ kind: s.kind, targetMetrics: s.actualMetrics })),
    })));

    await page.clock.setFixedTime(new Date("2026-06-03T09:00:00Z"));
    await button("Start template");
    await expect(field("Load (lb)")).toHaveValue("155");
    await button("Increase load");
    await button("Record set");
    await expect(field("Load (lb)")).toHaveValue("95");
    await button("Record set");
    await button("Record set");
    await button("Add set");
    await log("85", "10");
    await expand(/^Add exercise$/);
    await add("Dumbbell fly");
    await log("20", "12");
    await button("Finish workout");
    await page.reload();
    await expect(coach.getByRole("button", { name: "Start empty workout" })).toBeVisible();
    const saved = await athlete();
    expect(saved.workoutId).toBeUndefined();
    expect(saved.templates).toEqual([template]);
    expect(saved.entries).toHaveLength(2);
    expect(saved.entries[0]).toEqual(original);
    const repeat = saved.entries[1];
    expect(repeat.completion.id).not.toBe(paused.id);
    expect(repeat.tracked.provenance.template).toEqual({ templateId: template.id, templateRevision: template.revision });
    expect(results(repeat)).toEqual([
      ["squat", ["165", "5"]], ["bench", ["95", "8"], ["105", "7"], ["85", "10"]], ["db-fly", ["20", "12"]],
    ]);
  });
