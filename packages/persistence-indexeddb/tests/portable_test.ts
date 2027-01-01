import "fake-indexeddb/auto";
import { createCaudex } from "@caudex-workout/engine";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { IndexedDbPersistenceAdapter } from "../src/index.ts";

const mixed = JSON.parse(await readFile(
  new URL("../../../tests/zig/portable/mixed-v1.json", import.meta.url), "utf8",
));
const query = { hostScopeKey: "scope-1", exportedAt: mixed.exportedAt };
const otherQuery = { ...query, hostScopeKey: "scope-2" };
const program = {
  hostScopeKey: query.hostScopeKey,
  programId: "program-1",
  strategyId: "caudex.fixed-session",
  strategyVersion: "0.1.0",
  state: { schemaVersion: 1, data: { cursor: 3, load: "185.00" } },
  revision: "program-revision-1",
  updatedAt: mixed.exportedAt,
};
const full = { ...mixed, programStates: [program] };
const collections = ["acceptedProgramRecommendations", "progressionStates", "programStates"];
const options = { databaseName: `caudex-portable-${crypto.randomUUID()}` };
const engine = await createCaudex();
const first = new IndexedDbPersistenceAdapter(options);
const writer = new IndexedDbPersistenceAdapter(options);
const reopened = new IndexedDbPersistenceAdapter(options);
const request = { schemaVersion: 1, mode: "merge", conflictPolicy: "reject", dryRun: false };
const replace = { ...request, mode: "replace", conflictPolicy: "overwrite" };

try {
  // Seed a v6 store to prove the upgrade keeps existing scoped data.
  await new Promise<void>((resolve, reject) => {
    const opening = indexedDB.open(options.databaseName, 6);
    opening.onupgradeneeded = () => {
      const catalog = opening.result.createObjectStore("catalog", {
        keyPath: ["hostScopeKey", "exerciseId"],
      });
      catalog.createIndex("by_scope", "hostScopeKey");
      catalog.put({ hostScopeKey: "scope-2", exerciseId: "press", exercise: { id: "press" } });
    };
    opening.onerror = () => reject(opening.error);
    opening.onsuccess = () => {
      opening.result.close();
      resolve();
    };
  });
  assert.deepEqual((await first.exportPortable(otherQuery)).customExercises, [
    { hostScopeKey: "scope-2", exercise: { id: "press" } },
  ]);
  const empty = await first.exportPortable(query);
  const preview = await first.importPortable({ ...request, document: mixed, dryRun: true });
  assert.equal(preview.valid, true);
  const shared = engine.validatePortableImport({ ...request, document: mixed, dryRun: true });
  assert.equal(shared.valid, true);
  assert.deepEqual(preview.counts, shared.counts);
  for (const name of collections) assert.equal(preview.counts[name], mixed[name].length, name);
  assert.deepEqual(await first.exportPortable(query), empty);

  // A competing writer commits between preview and execution.
  const mutable = structuredClone(full);
  const pending = writer.importPortable({ ...request, document: mutable });
  mutable.programStates[0].revision = "mutated-after-validation";
  const applied = await pending;
  assert.equal(applied.valid, true);
  for (const name of collections) assert.equal(applied.counts[name], full[name].length, name);
  await writer.close();
  const before = await first.exportPortable(query);
  for (const name of collections) assert.deepEqual(before[name], full[name], name);
  for (const dryRun of [true, false]) {
    const conflict = await first.importPortable({ ...request, document: full, dryRun });
    assert.equal(conflict.valid, false);
    assert.equal(conflict.issues.length, 4);
    assert.ok(conflict.issues.every(issue => issue.code === "portable.conflict"));
    assert.deepEqual(await first.exportPortable(query), before);
  }

  const changed = structuredClone(full);
  changed.acceptedProgramRecommendations[0].result.metadata.resultFingerprint = "changed";
  changed.progressionStates[0].revision = "progression-revision-2";
  changed.programStates[0].revision = "program-revision-2";
  for (const conflictPolicy of ["keepExisting", "overwrite"]) {
    const plan = await first.importPortable({ ...request, document: changed, conflictPolicy });
    assert.equal(plan.valid, true);
    const exported = await first.exportPortable(query);
    const expected = conflictPolicy === "keepExisting" ? full : changed;
    for (const name of collections) assert.deepEqual(exported[name], expected[name], name);
  }

  const other = structuredClone(full);
  for (const name of collections) {
    for (const row of other[name]) row.hostScopeKey = otherQuery.hostScopeKey;
  }
  assert.equal((await first.importPortable({ ...request, document: other })).valid, true);
  await first.close();
  const destination = await reopened.exportPortable(query);
  const untouched = await reopened.exportPortable(otherQuery);
  for (const name of collections) {
    assert.deepEqual(destination[name], changed[name], name);
    assert.deepEqual(untouched[name], other[name], name);
  }

  async function refuse(document: typeof full, code: string) {
    if (["portable.duplicate_id", "portable.order_invalid", "portable.catalog_reference_missing"].includes(code)) {
      const shared = engine.validatePortableImport({ ...replace, document, dryRun: true });
      assert.ok(shared.issues.some(issue => issue.code === code), JSON.stringify(shared.issues));
    }
    for (const dryRun of [true, false]) {
      const plan = await reopened.importPortable({ ...replace, dryRun, document });
      assert.equal(plan.valid, false);
      assert.ok(plan.issues.some(issue => issue.code === code), JSON.stringify(plan.issues));
      assert.ok(plan.issues.every(issue => issue.code !== "portable.conflict"));
      assert.deepEqual(await reopened.exportPortable(query), destination);
      assert.deepEqual(await reopened.exportPortable(otherQuery), untouched);
    }
  }
  for (const name of collections) {
    const duplicate = structuredClone(full);
    duplicate[name].push(duplicate[name].at(-1));
    await refuse(duplicate, "portable.duplicate_id");
  }
  await refuse({ ...full, schemaVersion: 2 }, "portable.unsupported_version");
  const missingKey = structuredClone(full);
  delete missingKey.programStates[0].programId;
  await refuse(missingKey, "portable.invalid_data");
  const unsafe = structuredClone(full);
  unsafe.programStates[0].state.data.cursor = Number.MAX_SAFE_INTEGER + 1;
  await refuse(unsafe, "portable.invalid_data");
  const unordered = structuredClone(full);
  unordered.progressionStates.reverse();
  await refuse(unordered, "portable.order_invalid");
  const malformed = structuredClone(full);
  malformed.acceptedProgramRecommendations[0].result.recommendation.exercises[0].sets.push({
    kind: "working", explanationRefs: [], targetMetrics: [{ code: "load", value: { amount: "1e3", unit: "lb" } }],
  });
  // The runtime rejects malformed decimal syntax while decoding, before producing a plan.
  assert.throws(() => engine.validatePortableImport({ ...replace, document: malformed, dryRun: true }), { status: 3 });
  await refuse(malformed, "portable.decimal_invalid");
  const crossScope = JSON.parse(await readFile(
    new URL("../../../fixtures/portable/export-v1.json", import.meta.url), "utf8",
  ));
  crossScope.catalogReferences[0].hostScopeKey = otherQuery.hostScopeKey;
  await refuse(crossScope, "portable.catalog_reference_missing");

  // Abort after a write has succeeded, with the scope deletions already queued.
  const put = IDBObjectStore.prototype.put;
  let aborted = false;
  try {
    IDBObjectStore.prototype.put = function (...args) {
      const write = put.apply(this, args);
      write.addEventListener("success", () => {
        if (!aborted) {
          aborted = true;
          this.transaction.abort();
        }
      });
      return write;
    };
    await assert.rejects(reopened.importPortable({ ...replace, document: full }));
    assert.equal(aborted, true);
  } finally {
    IDBObjectStore.prototype.put = put;
  }
  assert.deepEqual(await reopened.exportPortable(query), destination);
  assert.deepEqual(await reopened.exportPortable(otherQuery), untouched);

  assert.equal((await reopened.importPortable({ ...replace, document: mixed })).valid, true);
  const replay = await reopened.exportPortable(query);
  for (const name of collections) assert.deepEqual(replay[name], mixed[name], name);

  const unicode = { ...mixed, programStates: ["\ue000", "\u{10000}"].map(programId => ({ ...program, programId })) };
  assert.equal(engine.validatePortableImport({ ...replace, document: unicode, dryRun: true }).valid, true);
  assert.equal((await reopened.importPortable({ ...replace, document: unicode })).valid, true);
  assert.deepEqual((await reopened.exportPortable(query)).programStates, unicode.programStates);

  const onlyProgram = { schemaVersion: 1, exportedAt: mixed.exportedAt, programStates: [program] };
  assert.equal((await reopened.importPortable({ ...replace, document: onlyProgram })).valid, true);
  assert.deepEqual(await reopened.exportPortable(query), { ...empty, programStates: [program] });
  assert.deepEqual(await reopened.exportPortable(otherQuery), untouched);
} finally {
  engine.dispose();
  await writer.close();
  await first.close();
  await reopened.deleteDatabase();
}
