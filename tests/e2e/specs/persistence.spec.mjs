import { test, expect } from "../test.mjs";
import { athlete, openPlayground } from "./playground.mjs";

test("upgrade a legacy journal, restore an in-flight workout and persist acceptance",
  async ({ page }) => {
    await page.clock.setFixedTime(new Date(athlete.asOf));
    await openPlayground(page);
    // Reproduce the v1 journal shape before the unique by_scope_id index existed.
    await page.evaluate(async () => {
      await new Promise((resolve, reject) => {
        const open = indexedDB.open("caudex-browser-example", 1);
        open.onupgradeneeded = () => {
          const journal = open.result.createObjectStore("recommendation_journal", {
            keyPath: ["hostScopeKey", "acceptedAt", "id"],
          });
          journal.createIndex("by_scope_accepted", ["hostScopeKey", "acceptedAt"]);
          journal.add({ hostScopeKey: "legacy", acceptedAt: "2025-01-01T00:00:00Z", id: "old" });
        };
        open.onsuccess = () => { open.result.close(); resolve(); };
        open.onerror = () => reject(open.error);
      });
    });
    const active = await page.evaluate(async request => {
      const example = await import("./dist/indexeddb-workout.js");
      return example.startPersistedWorkout(request);
    }, athlete);
    expect(active.exercises[0].sets.map(set => set.status)).toEqual(["completed", "open", "open"]);

    await page.reload();
    const { completion, evaluation } = await page.evaluate(async ({ request, id }) => {
      const example = await import("./dist/indexeddb-workout.js");
      return example.finishPersistedWorkout(request, id);
    }, { request: athlete, id: active.id });
    expect(completion.id).toBe(active.id);
    expect(completion.exercises[0].sets[0].id).toBe(active.exercises[0].sets[0].id);
    expect(completion.exercises[0].sets.map(set => set.status))
      .toEqual(["completed", "completed", "completed"]);
    expect(evaluation.ok).toBe(true);
    expect(evaluation.explanations[0].code).toBe("repetitions.increased.completed_target");

    const stored = await page.evaluate(async () => {
      const read = request => new Promise((resolve, reject) => {
        request.onsuccess = () => resolve(request.result);
        request.onerror = () => reject(request.error);
      });
      const db = await read(indexedDB.open("caudex-browser-example"));
      try {
        const tx = db.transaction(["recommendation_journal", "methodology_state", "history"]);
        const index = tx.objectStore("recommendation_journal").index("by_scope_id");
        return await Promise.all([
          read(index.get(["legacy", "old"])),
          read(tx.objectStore("methodology_state").getAll()),
          read(tx.objectStore("history").getAll()),
        ]);
      } finally {
        db.close();
      }
    });
    const [legacy, states, history] = stored;
    expect(legacy.id).toBe("old");
    expect(states.map(record => record.state)).toEqual([evaluation.nextMethodologyState]);
    expect(history.map(record => record.workout)).toEqual([completion]);
  });
