import "fake-indexeddb/auto";
import "./portable_test.ts";
import { readFile } from "node:fs/promises";
import { PersistenceConflictError, PersistenceRevisionConflictError } from "@caudex-workout/persistence";
import { IndexedDbPersistenceAdapter } from "../src/index.ts";

const adapter = new IndexedDbPersistenceAdapter({
  databaseName: `caudex-test-${crypto.randomUUID()}`,
});
const scope = {
  hostScopeKey: "athlete-1",
  asOf: "2026-07-26T12:00:00Z",
};

try {
  const profile = await adapter.compareAndSetAthleteProfile({
    key: { hostScopeKey: "athlete-1", athleteProfileId: "profile-1" },
    expectedRevision: null,
    nextProfile: { id: "profile-1", goals: { primary: { id: "hypertrophy" } }, locations: [{ id: "home", equipment: [{ equipmentId: "dumbbell" }] }] },
  });
  if (profile.profile.revision !== 1 || (await adapter.loadAthleteProfile(profile.key))?.profile.locations?.[0]?.id !== "home") {
    throw new Error("athlete profile did not round trip with its location profile");
  }
  let profileConflict: unknown;
  try {
    await adapter.compareAndSetAthleteProfile({
      key: profile.key, expectedRevision: null, nextProfile: profile.profile,
    });
  } catch (error) { profileConflict = error; }
  if (!(profileConflict instanceof PersistenceRevisionConflictError)) throw new Error("stale athlete profile update was not rejected");

  await adapter.replaceCatalog(scope, [
    { id: "squat" },
    { id: "bench-press" },
  ]);
  const catalog = await adapter.loadCatalog(scope);
  if (catalog.map((exercise) => exercise.id).join(",") !==
    "bench-press,squat") {
    throw new Error("catalog loading was not deterministic");
  }

  await adapter.appendCompletedWorkout("athlete-1", {
    id: "later",
    startedAt: "2026-07-25T12:00:00Z",
    completedAt: "2026-07-25T13:00:00Z",
    exercises: [],
  }, { elapsedMs: 3600000, activeMs: 3000000 });
  await adapter.appendCompletedWorkout("athlete-1", {
    id: "earlier",
    startedAt: "2026-07-24T12:00:00Z",
    completedAt: "2026-07-24T13:00:00Z",
    exercises: [],
  });
  const history = await adapter.loadHistory({
    hostScopeKey: "athlete-1",
    through: "2026-07-26T12:00:00Z",
  });
  if (history.workouts.map((workout) => workout.id).join(",") !==
    "earlier,later") {
    throw new Error("history was not chronologically ordered");
  }

  const key = {
    hostScopeKey: "athlete-1",
    methodologyId: "caudex.double-progression",
  };
  const first = await adapter.compareAndSetState({
    key,
    expectedRevision: null,
    methodologyVersion: "0.1.0",
    nextState: { schemaVersion: 1, data: { exercises: [] } },
    updatedAt: "2026-07-26T12:00:00Z",
  });
  if (first.revision !== "1") {
    throw new Error("initial state revision was not one");
  }
  let conflict: unknown;
  try {
    await adapter.compareAndSetState({
      key,
      expectedRevision: null,
      methodologyVersion: "0.1.0",
      nextState: first.state,
      updatedAt: "2026-07-26T12:01:00Z",
    });
  } catch (error) {
    conflict = error;
  }
  if (!(conflict instanceof PersistenceConflictError)) {
    throw new Error("stale compare-and-set did not report a conflict");
  }
  const second = await adapter.compareAndSetState({
    key,
    expectedRevision: first.revision,
    methodologyVersion: "0.1.0",
    nextState: first.state,
    updatedAt: "2026-07-26T12:02:00Z",
  });
  if (second.revision !== "2" ||
      (await adapter.loadState(key))?.revision !== "2") {
    throw new Error("state compare-and-set did not round trip");
  }

  const acceptedRecommendation = {
    id: "accepted-1",
    hostScopeKey: "athlete-1",
    acceptedAt: "2026-07-26T12:02:30Z",
    result: {
      ok: false,
      metadata: {
        engineVersion: "test",
        schemaVersion: 1,
        methodology: { id: "caudex.double-progression", version: "1", configVersion: 1 },
        inputFingerprint: "input",
        resultFingerprint: "result",
      },
    },
  };
  await adapter.appendAcceptedRecommendation(acceptedRecommendation);
  await adapter.appendAcceptedRecommendation(structuredClone(acceptedRecommendation));
  let journalConflict: unknown;
  try {
    await adapter.appendAcceptedRecommendation({
      ...acceptedRecommendation,
      acceptedAt: "2026-07-26T12:02:31Z",
    });
  } catch (error) {
    journalConflict = error;
  }
  if (!(journalConflict instanceof Error) || !journalConflict.message.includes("reused")) {
    throw new Error("accepted-recommendation ID reuse was not rejected");
  }
  const journalExport = await adapter.exportPortable({ hostScopeKey: "athlete-1", exportedAt: "2026-08-04T12:00:00Z" });
  if (journalExport.acceptedRecommendations?.length !== 1) {
    throw new Error("accepted-recommendation retry created a duplicate journal row");
  }

  const invalidDatePlan = await adapter.importPortable({
    schemaVersion: 1,
    mode: "merge",
    conflictPolicy: "reject",
    dryRun: true,
    document: {
      schemaVersion: 1,
      exportedAt: "2026-02-31T12:00:00Z",
    },
  });
  if (invalidDatePlan.valid || !invalidDatePlan.issues.some((issue) => issue.code === "portable.timestamp_invalid")) {
    throw new Error("portable import accepted an impossible calendar date");
  }

  const invalidRevisionPlan = await adapter.importPortable({
    schemaVersion: 1,
    mode: "merge",
    conflictPolicy: "reject",
    dryRun: true,
    document: {
      schemaVersion: 1,
      exportedAt: "2026-08-04T12:00:00Z",
      methodologyStates: [{
        hostScopeKey: "athlete-1",
        methodologyId: "caudex.double-progression",
        methodologyVersion: "0.1.0",
        state: { schemaVersion: 1, data: {} },
        revision: "9007199254740992",
        updatedAt: "2026-08-04T12:00:00Z",
      }],
    },
  });
  if (invalidRevisionPlan.valid || !invalidRevisionPlan.issues.some((issue) => issue.code === "portable.revision_invalid")) {
    throw new Error("portable import accepted an unsafe revision number");
  }

  const active = {
    hostScopeKey: "athlete-1",
    workoutId: "active-1",
    snapshot: {
      workouts: [{
        id: "active-1",
        scope: { hostScopeKey: "athlete-1" },
        revision: 1,
        status: "active" as const,
        startedAt: "2026-07-26T12:00:00Z",
        exercises: [{ id: "membership-1", exerciseId: "squat", sets: [{
          id: "set-1", kind: "working", status: "open" as const,
          targetMetrics: [{ code: "load", value: { amount: "185.00", unit: "lb" } }],
        }] }],
      }],
      startReceipts: [],
      exerciseCatalog: [{ exerciseId: "squat", availability: "active" as const }],
    },
  };
  await adapter.saveActiveWorkout(active, null);
  const secondConnection = new IndexedDbPersistenceAdapter({ databaseName: adapter.databaseName });
  const loadedActive = await secondConnection.loadActiveWorkout("athlete-1", "active-1");
  if (loadedActive?.snapshot.workouts?.[0]?.exercises?.[0]?.sets?.[0]?.targetMetrics?.[0]?.value.amount !== "185.00") {
    throw new Error("active workout did not round trip exact canonical decimals across connections");
  }
  let workoutConflict: unknown;
  try { await adapter.saveActiveWorkout(active, null); } catch (error) { workoutConflict = error; }
  if (!(workoutConflict instanceof PersistenceRevisionConflictError)) {
    throw new Error("stale active-workout revision did not report a conflict");
  }
  const revised = structuredClone(active);
  Object.assign(revised.snapshot.workouts[0], {
    revision: 2, status: "paused", timing: { elapsedMs: 1234, activeMs: 1100 }, annotations: { notes: "finish later" },
  });
  Object.assign(revised.snapshot.workouts[0].exercises[0].sets[0], {
    status: "partial", actualMetrics: [{ code: "repetitions", value: { amount: "4", unit: "count" } }],
    effort: { side: "left", segments: [{ actualMetrics: [{ code: "load", value: { amount: "165", unit: "lb" } }] }] },
  });
  await adapter.saveActiveWorkout(revised, 1);

  const template = {
    hostScopeKey: "athlete-1",
    template: { schemaVersion: 1 as const, id: "template-1", displayName: "Squat day", exercises: [{ exerciseId: "squat" }], revision: 1 },
  };
  await adapter.saveTemplate(template, null);
  if ((await adapter.loadTemplate("athlete-1", "template-1"))?.template.displayName !== "Squat day") {
    throw new Error("workout template did not round trip");
  }
  await adapter.saveWorkflowRecovery({
    hostScopeKey: "athlete-1", workflowId: "workflow-1", kind: "workout_completion",
    status: "pending", idempotencyKey: "completion-1", payload: { workoutId: "active-1" },
    updatedAt: "2026-07-26T12:03:00Z",
  });
  if ((await adapter.loadWorkflowRecovery("athlete-1", "workflow-1"))?.idempotencyKey !== "completion-1") {
    throw new Error("workflow recovery record did not round trip");
  }

  const programDefinition = {
    schemaVersion: 1 as const,
    id: "linear-strength",
    version: "1.0.0",
    displayName: "Linear strength",
    strategy: { id: "caudex.structural", versionRequirement: "^1", configVersion: 1, config: {} },
    configurationFingerprint: "fnv1a64:definition",
    blocks: [{ id: "block-1", microcycleCount: 1, schedule: { kind: "rolling" as const, roleIds: ["day-a"] }, sessionRoles: [{ id: "day-a", slots: [] }] }],
  };
  const definitionKey = { hostScopeKey: "athlete-1", definitionId: programDefinition.id, definitionVersion: programDefinition.version };
  await adapter.putProgramDefinition({ key: definitionKey, definition: programDefinition });
  if ((await adapter.loadProgramDefinition(definitionKey))?.definition.displayName !== "Linear strength") {
    throw new Error("immutable program definition did not round trip");
  }
  let duplicateDefinition: unknown;
  try { await adapter.putProgramDefinition({ key: definitionKey, definition: programDefinition }); } catch (error) { duplicateDefinition = error; }
  if (!(duplicateDefinition instanceof Error) || !duplicateDefinition.message.includes("immutable")) {
    throw new Error("duplicate program definition replaced immutable history");
  }
  const programInstance = {
    schemaVersion: 1 as const,
    id: "program-1",
    athleteId: "athlete-1",
    definition: { id: programDefinition.id, version: programDefinition.version, configurationFingerprint: programDefinition.configurationFingerprint },
    lifecycle: "active" as const,
    configuration: {},
  };
  const planningState = {
    schemaVersion: 1 as const,
    instanceId: programInstance.id,
    definition: programInstance.definition,
    revision: 1,
    blockIndex: 0,
    microcycleIndex: 0,
    sessionCursor: 0,
    completedOccurrenceCount: 0,
    completed: false,
  };
  const programInstanceRecord = { key: { hostScopeKey: "athlete-1", instanceId: programInstance.id }, instance: programInstance, planningState };
  await adapter.compareAndSetProgramInstance({ record: programInstanceRecord, expectedRevision: null });
  let instanceConflict: unknown;
  try { await adapter.compareAndSetProgramInstance({ record: programInstanceRecord, expectedRevision: null }); } catch (error) { instanceConflict = error; }
  if (!(instanceConflict instanceof PersistenceRevisionConflictError)) {
    throw new Error("program-instance CAS did not expose a stale create conflict");
  }
  const occurrence = {
    schemaVersion: 1 as const,
    instanceId: programInstance.id,
    definition: programInstance.definition,
    blockId: "block-1",
    roleId: "day-a",
    occurrenceId: "program-occurrence-1",
    status: "completed" as const,
    beforeRevision: 0,
    afterRevision: 1,
  };
  const occurrenceRecord = { key: { hostScopeKey: "athlete-1", instanceId: programInstance.id, occurrenceId: occurrence.occurrenceId }, occurrence };
  await adapter.appendProgramOccurrence(occurrenceRecord);
  if ((await adapter.loadProgramOccurrence(occurrenceRecord.key))?.occurrence.afterRevision !== 1) {
    throw new Error("program occurrence did not round trip");
  }
  let duplicateOccurrence: unknown;
  try { await adapter.appendProgramOccurrence(occurrenceRecord); } catch (error) { duplicateOccurrence = error; }
  if (!(duplicateOccurrence instanceof Error) || !duplicateOccurrence.message.includes("immutable")) {
    throw new Error("duplicate program occurrence replaced immutable history");
  }

  const exported = await adapter.exportPortable({ hostScopeKey: "athlete-1", exportedAt: "2026-08-04T12:00:00Z" });
  if (exported.schemaVersion !== 1 || exported.customExercises?.map((record) => record.exercise.id).join(",") !== "bench-press,squat" ||
      exported.activeWorkouts?.[0]?.snapshot.workouts?.[0]?.revision !== 2 ||
      exported.activeWorkouts?.[0]?.snapshot.workouts?.[0]?.exercises?.[0]?.sets?.[0]?.targetMetrics?.[0]?.value.amount !== "185.00" ||
      exported.programOccurrences?.[0]?.occurrence.occurrenceId !== occurrence.occurrenceId) {
    throw new Error("portable export did not preserve deterministic scoped adapter data");
  }
  const importedAdapter = new IndexedDbPersistenceAdapter({ databaseName: `caudex-import-${crypto.randomUUID()}` });
  try {
    const dryRun = await importedAdapter.importPortable({ schemaVersion: 1, mode: "merge", conflictPolicy: "reject", dryRun: true, document: exported });
    if (!dryRun.valid || (await importedAdapter.loadActiveWorkout("athlete-1", "active-1")) !== null) {
      throw new Error("portable dry run mutated IndexedDB");
    }
    const applied = await importedAdapter.importPortable({ schemaVersion: 1, mode: "merge", conflictPolicy: "reject", dryRun: false, document: exported });
    if (!applied.valid || (await importedAdapter.loadTemplate("athlete-1", "template-1"))?.template.displayName !== "Squat day" ||
        (await importedAdapter.loadActiveWorkout("athlete-1", "active-1"))?.snapshot.workouts?.[0]?.exercises?.[0]?.sets?.[0]?.targetMetrics?.[0]?.value.amount !== "185.00") {
      throw new Error("portable import did not round trip exact IndexedDB records");
    }
    const restored = (await importedAdapter.loadActiveWorkout("athlete-1", "active-1"))?.snapshot.workouts?.[0];
    const roundTrip = await importedAdapter.exportPortable({ hostScopeKey: "athlete-1", exportedAt: exported.exportedAt });
    if (roundTrip.completedWorkouts?.find(row => row.workout.id === "later")?.timing?.activeMs !== 3000000 ||
        roundTrip.completedWorkouts?.find(row => row.workout.id === "earlier")?.timing != null)
      throw new Error("portable history lost measured or unknown duration");
    if (restored?.timing?.activeMs !== 1100 || restored?.status !== "paused" || restored.annotations?.notes !== "finish later" ||
        restored.exercises?.[0]?.sets?.[0]?.effort?.side !== "left") {
      throw new Error("paused workout details were lost on import");
    }
    const rejectedConflict = await importedAdapter.importPortable({ schemaVersion: 1, mode: "merge", conflictPolicy: "reject", dryRun: false, document: exported });
    if (rejectedConflict.valid || rejectedConflict.issues[0]?.code !== "portable.conflict") {
      throw new Error("portable merge did not report existing-record conflicts");
    }
    const kept = await importedAdapter.importPortable({ schemaVersion: 1, mode: "merge", conflictPolicy: "keepExisting", dryRun: false, document: exported });
    if (!kept.valid) throw new Error("portable keep-existing merge was rejected");
    await importedAdapter.close();
    const reopened = new IndexedDbPersistenceAdapter({ databaseName: importedAdapter.databaseName });
    if ((await reopened.loadState(key))?.revision !== "2") throw new Error("portable import was not durable after reopen");
    await reopened.deleteDatabase();

    const fixtureAdapter = new IndexedDbPersistenceAdapter({ databaseName: `caudex-fixture-${crypto.randomUUID()}` });
    const fixture = JSON.parse(await readFile(new URL("../../../fixtures/portable/export-v1.json", import.meta.url), "utf8"));
    const fixturePlan = await fixtureAdapter.importPortable({ schemaVersion: 1, mode: "replace", conflictPolicy: "overwrite", dryRun: false, document: fixture });
    const fixtureRoundTrip = await fixtureAdapter.exportPortable({ hostScopeKey: "scope-1", exportedAt: "2026-08-04T12:00:00Z" });
    if (!fixturePlan.valid || fixtureRoundTrip.catalogReferences?.[0]?.catalogId !== "host.catalog" ||
        fixtureRoundTrip.completedWorkouts?.[0]?.workout.exercises[0]?.sets[0]?.actualMetrics[0]?.value.amount !== "185.00") {
      throw new Error("shared portable fixture did not preserve canonical meaning in IndexedDB");
    }
    await fixtureAdapter.deleteDatabase();
  } finally {
    try { await importedAdapter.deleteDatabase(); } catch { /* already deleted */ }
  }
  await secondConnection.close();

  console.log("caudex IndexedDB adapter integration passed");
} finally {
  await adapter.deleteDatabase();
}
