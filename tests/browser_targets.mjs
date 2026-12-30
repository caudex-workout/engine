import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { createCaudex, lb, kg, reps, load } from "@caudex-workout/engine";
import { saveCollection, selectCollection, validateCollections } from "./browser/collections.js";
import { exerciseTargets } from "./browser/targets.js";

// A journal can hold 64 custom environments in addition to both presets.
{
  const journal = { config: {} };
  const item = { available: ["bodyweight"], increments: {} };
  const add = name => saveCollection(journal, { ...item, name });
  assert.throws(() => add(" "), /name/);
  assert.throws(() => add("a".repeat(61)), /name/);
  add("a".repeat(60));
  assert.throws(() => add("A".repeat(60)), /different/);
  for (let index = 1; index < 63; index++) add("Gym " + index);
  assert.equal(validateCollections(journal), true);
  add("Gym 63");
  assert.equal(validateCollections(journal), true);
  assert.throws(() => add("Gym 64"), /64/);
  assert.equal(journal.collections.length, 64);
  journal.collections.push({ ...item, id: "extra", name: "Extra" });
  assert.equal(validateCollections(journal), false);
}

const engine = await createCaudex();
const fixture = JSON.parse(readFileSync("node_modules/@caudex-workout/engine/fixtures/requests/recommendation.json", "utf8"));
const methods = { "double-progression": () => structuredClone(fixture.methodology) };
const athlete = { id: "athlete", config: { rest: 60 }, entries: [] };
const ui = { engine, methods, athlete, catalog: [] };
const suggest = (id, replacing) => exerciseTargets(ui, id, replacing);
const target = (proposal, code) => proposal.sets[0]?.targetMetrics.find(m => m.code === code)?.value;
const plank = "free-exercise-db:Plank";
const squat = "free-exercise-db:Bodyweight_Squat";
const assisted = "free-exercise-db:Band_Assisted_Pull-Up";
function record(exerciseId, actualMetrics) {
  athlete.entries.push({ completion: {
    id: "logged", startedAt: "2026-01-01T12:00:00Z", completedAt: "2026-01-01T12:10:00Z",
    exercises: [{ exerciseId, sets: Array.from({ length: 3 }, () => ({ kind: "working", status: "completed", actualMetrics })) }],
  } });
}
try {
  ui.catalog.push({ id: "fly", equipmentIds: ["cable"] }, { id: "squat", equipmentIds: ["barbell"] });
  for (const id of ["fly", "squat"]) assert.match(suggest(id).reason, /history/);
  const timed = suggest(plank);
  assert.deepEqual(target(timed, "duration"), { amount: "30", unit: "s" }, timed.reason);
  assert.equal(timed.sets.length, 3);
  assert.equal(timed.sets[0].restDuration.amount, "60");
  assert.equal(target(suggest(squat), "repetitions").amount, "8");
  assert.equal(suggest(assisted).sets.length, 0);
  record(assisted, [reps(6), { code: "assistance", value: kg(15) }]);
  const supported = suggest(assisted);
  assert.deepEqual(target(supported, "assistance"), kg(15), supported.reason);
  assert.equal(target(supported, "load"), undefined);
  const id = "custom:press";
  athlete.customExercises = [{ id, name: "Garage press", equipmentIds: [], knowledge: {
    modalities: ["strength", "cardio"], loadingMode: "external_load",
    progressionCapabilities: { externalLoad: true, repetitions: true },
    equipmentConfigurations: [["barbell", "adjustable-bench"], ["dumbbell", "flat-bench"]],
  } }];
  athlete.inventory = { available: ["bodyweight", "barbell", "flat-bench"], increments: { dumbbell: lb("2.5") } };
  assert.match(suggest(id).reason, /complete equipment setup/);
  athlete.inventory.available.push("dumbbell");
  assert.match(suggest(id).reason, /history/);
  record(id, [reps(12), load(lb(30))]);
  const before = structuredClone(athlete);
  const loaded = suggest(id);
  assert.deepEqual(target(loaded, "load"), lb("32.5"), loaded.reason);
  assert.equal(loaded.programming.stateId, "extra:" + id);
  assert.deepEqual(athlete, before);
  // A temporary collection changes the dumbbell grid for this setup
  // without changing the preceding session or the usual inventory.
  const traveler = structuredClone(athlete);
  const hotel = saveCollection(traveler, {
    name: "Hotel", available: ["bodyweight", "dumbbell", "flat-bench"],
    increments: { dumbbell: lb(5) }, limits: { dumbbell: { min: lb(2), max: lb(29) } },
  });
  selectCollection(traveler, hotel.id);
  const atHotel = () => exerciseTargets({ ...ui, athlete: traveler }, id);
  const limited = atHotel();
  assert.deepEqual(target(limited, "load"), lb(27), limited.reason);
  assert.deepEqual(traveler.entries, before.entries);
  selectCollection(traveler, traveler.usualCollectionId);
  assert.deepEqual(target(atHotel(), "load"), lb("32.5"));
  athlete.inventory.increments.dumbbell = kg("1.25");
  record(id, [reps(12), load(kg(20))]);
  const metric = suggest(id);
  assert.deepEqual(target(metric, "load"), kg("21.25"), metric.reason);
  athlete.preview = { context: { minutes: 1, equipmentIds: athlete.inventory.available } };
  assert.match(suggest(id).reason, /time/);
  athlete.preview.context.minutes = 4;
  assert.equal(suggest(id).sets.length, 2);
  athlete.preview.context.minutes = 45;
  ui.active = { workout: { exercises: [{ id: "original", exerciseId: squat, sets: [{ status: "completed" }, { status: "open" }] }] } };
  assert.equal(suggest(id, "original").sets.length, 1);
  const mixed = athlete.entries.at(-1).completion.exercises[0].sets;
  mixed[1].actualMetrics = [reps(12), load(kg(40))];
  assert.match(suggest(id).reason, /don’t fit/);
  athlete.preview.context.equipmentIds = ["bodyweight", "barbell", "flat-bench"];
  assert.equal(suggest(id).sets.length, 0);
  athlete.preview.context.readiness = "low";
  assert.equal(suggest(plank).sets.length, 1);
  delete athlete.preview.context.readiness;
  record(plank, [{ code: "duration", value: { amount: "1", unit: "min" } }]);
  assert.equal(target(suggest(plank), "duration").amount, "60");
  record(plank, [reps(4)]);
  assert.match(suggest(plank).reason, /don’t fit/);
} finally {
  engine.dispose();
}
