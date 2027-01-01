import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { createCaudex } from "@caudex-workout/engine";
import fixture from "../browser/adaptive.json" with { type: "json" };
import { start, finish } from "./handoff-tracking.mjs";

const engine = await createCaudex();
const id = bytes => ({ bytes });
const hostScopeKey = "local";
const dates = ["08-01", "08-09", "08-16", "08-23", "08-30", "09-06"];
const at = (week, hour) => `2026-${dates[week - 1]}T${hour}:00:00Z`;
const policies = {
  press: "caudex.rpe-top-set-backoff", isolation: "caudex.double-progression",
  raises: "caudex.double-progression",
};

function adapt(operation, key) {
  const response = engine.adaptVolume({ version: 1, operation, detail: "concise" });
  const { result } = response;
  if ("invalid" in result) throw new Error(result.invalid, { cause: response });
  if (!(key in result)) throw new Error("Unexpected planning outcome: " + Object.keys(result)[0], { cause: response });
  return result[key];
}

function initial() {
  const program = structuredClone(fixture.compose);
  const { catalog, targets } = program.snapshot;
  catalog.exercises.push({
    id: id("raise"), equipment_ids: [id("band")],
    muscle_contributions: [{ muscle_id: id("side-delts"), role: "primary" }],
  });
  targets.push({ ...targets[0], muscle_id: id("side-delts"),
    preferred_minimum: 3000000, preferred_maximum: 3000000 });
  const raises = structuredClone(program.slots[1]);
  raises.id = id("lateral");
  raises.presence = "required";
  raises.selection.adaptive.universe.allowlist.exercise_ids = [id("raise")];
  raises.selection.adaptive.requirements.muscles.ids = [id("side-delts")];
  raises.progression.state_id = id("raises");
  raises.progression.method.double_progression.config.initialLoad.amount = "10";
  program.slots.push(raises);
  program.durations.push({ slot_id: raises.id, exercise_id: id("raise"), minutes: 8 });
  program.constraints.available_equipment_ids.push(id("band"));
  program.origin.definition_fingerprint = "upper-six-v1";
  const profile = {
    schemaVersion: 1, id: "demo", revision: 1, goals: { primary: { id: "hypertrophy" } },
    schedule: { cadence: "rolling", preferredSessionsPerWeek: 1 },
    musclePriorities: ["chest", "side-delts"].map(muscleId => ({ muscleId, priority: "emphasize", weight: 3 })),
  };
  return {
    version: 1, revision: 0, cursor: 0, program, accepted: [], missed: [], receipts: [],
    document: {
      schemaVersion: 1, exportedAt: at(1, 11), athleteProfiles: [{ hostScopeKey, profile }],
      catalogReferences: catalog.exercises.map(({ id }) => ({
        hostScopeKey, exerciseId: id.bytes, catalogId: "upper", catalogVersion: "1",
      })).sort((a, b) => a.exerciseId < b.exerciseId ? -1 : 1),
      progressionStates: [], activeWorkouts: [], completedWorkouts: [],
    },
  };
}

// Convert exact decimal strings from the tracking projection to adaptive facts.
function history(document) {
  return { workouts: document.completedWorkouts.map(({ workout: w }) => ({
    id: id(w.id), started_at: id(w.startedAt), completed_at: id(w.completedAt),
    exercises: w.exercises.map(ex => ({
      exercise_id: id(ex.exerciseId),
      sets: ex.sets.map(set => ({
        kind: id(set.kind), status: set.status,
        actual_metrics: set.actualMetrics.map(({ code, value: { amount, unit } }) => ({
          code: id(code), value: { unit, value: {
            mantissa: Number(amount.replace(".", "")), scale: amount.split(".")[1]?.length ?? 0,
          } },
        })),
      })),
    })),
  })) };
}

function plan(state, short = false, asOf = at(state.cursor + 1, 11)) {
  const { document, cursor, accepted } = state;
  const week = cursor + 1;
  assert.ok(week <= dates.length);
  const request = structuredClone(state.program);
  request.window = week;
  request.origin.planning_state_revision = cursor;
  request.origin.occurrence_id = id(`upper-${week}`);
  request.snapshot.as_of = id(asOf);
  request.snapshot.observations.forEach(o => o.observed_at = request.snapshot.as_of);
  // Lanes already reflect every completion. Do not replay those same sets
  // as additional progression evidence. Use raw history for feedback below.
  request.accepted = accepted;
  const { profile } = document.athleteProfiles[0];
  request.goals = { primary: { family: { [profile.goals.primary.id]: {} } } };
  request.priorities = profile.musclePriorities.map(({ muscleId, weight }) => ({ muscle_id: id(muscleId), weight }));
  for (const { progression } of request.slots) {
    const lane = document.progressionStates.find(row => row.stateId === progression.state_id.bytes);
    if (lane) Object.values(progression.method)[0].state = lane.state;
  }
  if (short) {
    request.constraints.available_equipment_ids = ["barbell", "dumbbell", "band"].map(id);
    request.constraints.hard_maximum_minutes = 40;
  }
  const session = adapt({ compose: request }, "session");
  const bench = session.prescription.exercises.find(ex => ex.exerciseId === "bench");
  assert.deepEqual(bench.sets.map(s => s.kind), ["top", "backoff", "backoff"]);
  assert.ok(bench.sets[0].targetMetrics.some(m => m.code === "rpe"));
  assert.ok(session.explanations.length);
  return session;
}

function acceptFeedback(state, expectedRevision) {
  if (state.revision !== expectedRevision) throw new Error("stale revision");
  const { evaluate } = fixture;
  const as_of = id(at(3, 11));
  const inputs = adapt({ prepare: {
    snapshot: {
      ...state.program.snapshot, as_of,
      observations: state.program.snapshot.observations.map(o => ({ ...o, observed_at: as_of })),
      history: history(state.document), prescribed: state.prescribed,
    },
    instance_id: evaluate.instance_id, window: evaluate.window, muscle_id: evaluate.target.muscle_id,
    exposures: evaluate.exposures.map(({ sequence, window, workout_id, performance, attribution, feedback }) =>
      ({ sequence, window, workout_id, performance, attribution, feedback })),
  } }, "prepared");
  const proposal = adapt({ evaluate: inputs }, "proposal");
  state.accepted = [adapt({ resolve: { inputs, proposal, choice: { action: "accept" } } }, "accepted")];
  state.feedback = { inputs, proposal };
  state.revision++;
  delete state.prescribed;
}

function begin(state, expectedRevision, session) {
  if (state.revision !== expectedRevision) throw new Error("stale revision");
  assert.equal(state.document.activeWorkouts.length, 0);
  assert.equal(session.plan.origin.planning_state_revision, state.cursor);
  const workoutId = session.plan.origin.occurrence_id.bytes;
  const asOf = at(state.cursor + 1, 11);
  const snapshot = start(engine, session.prescription, workoutId, asOf);
  state.prescription = session.prescription;
  state.document.exportedAt = asOf;
  state.document.activeWorkouts = [{ hostScopeKey, athleteId: "demo", workoutId,
    snapshot }];
  state.revision++;
}

// The store owns the current revision. No client-supplied replacement snapshot.
function complete(store, expectedRevision, workoutId) {
  if (store.receipts.includes(workoutId)) return workoutId;
  if (store.revision !== expectedRevision) throw new Error("stale revision");
  const next = structuredClone(store);
  const { document, prescription } = next;
  const [active] = document.activeWorkouts;
  assert.equal(active.workoutId, workoutId);
  const completedAt = at(next.cursor + 1, 12);
  const workout = finish(engine, active.snapshot, completedAt);
  const result = engine.evaluateProgram({
    schemaVersion: 1, asOf: completedAt, recommendation: prescription, completedWorkout: workout,
    catalog: document.catalogReferences.map(({ exerciseId }) => ({ id: exerciseId })),
  });
  assert.ok(result.ok, JSON.stringify(result.issues));
  for (const { stateId, progression, state } of result.progressionStateProposals) {
    assert.equal(progression.id, policies[stateId]);
    document.progressionStates = document.progressionStates.filter(row => row.stateId !== stateId);
    document.progressionStates.push({ hostScopeKey, stateId, progressionId: progression.id,
      progressionVersion: progression.version, state, revision: String(next.cursor + 1), updatedAt: completedAt });
  }
  document.progressionStates.sort((a, b) => a.stateId < b.stateId ? -1 : 1);
  if (next.cursor < 2) {
    (next.prescribed ??= []).push({ id: id(workoutId), scheduled_at: id(completedAt),
      exercises: prescription.exercises.map(ex => ({ exercise_id: id(ex.exerciseId),
        sets: ex.sets.map(set => ({ kind: id(set.kind) })) })) });
  }
  document.completedWorkouts.push({ hostScopeKey, workout });
  document.activeWorkouts = [];
  document.exportedAt = completedAt;
  next.prescription = null;
  next.cursor++;
  next.receipts.push(workoutId);
  next.revision++;
  Object.assign(store, next);
  return workoutId;
}

function restore(bytes) {
  const state = JSON.parse(bytes);
  const { document } = state;
  if (state.version !== 1 || document.schemaVersion !== 1) throw new Error("unsupported schema");
  const validation = engine.validatePortableImport({
    schemaVersion: 1, mode: "merge", conflictPolicy: "reject", dryRun: true, document,
  });
  assert.ok(validation.valid, JSON.stringify(validation.issues));
  for (const row of document.progressionStates) {
    if (row.progressionId !== policies[row.stateId] || row.progressionVersion !== "0.1.0")
      throw new Error("missing policy");
  }
  const local = initial();
  assert.deepEqual(document.catalogReferences, local.document.catalogReferences);
  assert.deepEqual(state.program, local.program);
  assert.deepEqual(document.progressionStates.map(row => row.stateId), Object.keys(policies).sort());
  for (const { programming } of state.prescription.exercises) {
    const lane = document.progressionStates.find(row => row.stateId === programming.stateId);
    assert.equal(programming.progression.id, lane.progressionId);
    assert.equal(programming.progression.version, lane.progressionVersion);
    assert.deepEqual(programming.inputState, lane.state);
  }
  assert.equal(state.accepted.length, 1);
  assert.deepEqual(state.accepted[0], adapt({ resolve: {
    ...state.feedback, choice: { action: "accept" },
  } }, "accepted"));
  assert.equal(document.activeWorkouts[0].workoutId, `upper-${state.cursor + 1}`);
  assert.equal(document.activeWorkouts[0].athleteId, document.athleteProfiles[0].profile.id);
  return state;
}

function resume(state) {
  const { revision } = state;
  const [active] = state.document.activeWorkouts;
  const sets = active.snapshot.workouts[0].exercises.flatMap(ex => ex.sets);
  assert.equal(sets.filter(set => set.status === "completed").length, 1);
  assert.ok(sets.some(set => set.status === "open"));
  assert.throws(() => complete(state, revision - 1, active.workoutId), /stale revision/);
  complete(state, revision, active.workoutId);
  const committed = JSON.stringify(state);
  assert.equal(complete(state, revision, active.workoutId), active.workoutId);
  assert.throws(() => complete(state, revision, "other"), /stale revision/);
  assert.equal(JSON.stringify(state), committed);
  assert.equal(state.document.completedWorkouts.length, 3);
  const { prescription, explanations } = plan(state);
  return { prescription, explanations };
}

function run() {
  let state = initial();
  for (let week = 1; week <= dates.length; week++) {
    if (week === 3) {
      assert.equal(plan(state).realization.actual_sets, 3);
      const before = state.revision;
      acceptFeedback(state, before);
      assert.throws(() => acceptFeedback(state, before), /stale revision/);
      assert.equal(plan(state).realization.actual_sets, 4);
    }
    let session = week === 4 ? plan(state, false, "2026-08-22T11:00:00Z") : plan(state);
    if (week === 4) {
      assert.ok(session.prescription.exercises.some(ex => ex.exerciseId === "fly"));
      const pending = session.plan.origin.occurrence_id;
      state.missed.push({ date: "2026-08-22", occurrence: pending });
      state.revision++;
      session = plan(state, true);
      assert.deepEqual(session.plan.origin.occurrence_id, pending);
      assert.ok(session.prescription.exercises.some(ex => ex.exerciseId === "db-fly"));
      assert.equal(session.realization.actual_sets, 3);
    }
    assert.ok(session.prescription.exercises.some(ex => ex.exerciseId === "raise"));
    const revision = state.revision;
    begin(state, revision, session);
    assert.throws(() => begin(state, revision, session), /stale revision/);
    if (week === 3) {
      const { outcome } = engine.exportPortable(state.document);
      assert.ok(outcome.accepted, JSON.stringify(outcome.rejected));
      const bytes = JSON.stringify({ ...state, document: outcome.accepted });
      assert.throws(() => restore(JSON.stringify({ ...state, version: 2 })), /unsupported schema/);
      const unsupported = JSON.parse(bytes);
      unsupported.document.schemaVersion++;
      assert.throws(() => restore(JSON.stringify(unsupported)), /unsupported schema/);
      const missing = JSON.parse(bytes);
      missing.document.progressionStates[0].progressionVersion = "unknown";
      assert.throws(() => restore(JSON.stringify(missing)), /missing policy/);
      const child = spawnSync(process.execPath, [process.argv[1], "--restore"], { input: bytes, encoding: "utf8" });
      assert.equal(child.status, 0, child.stderr);
      const restored = JSON.parse(child.stdout);
      assert.deepEqual(restored.next, resume(state));
      state = restored.state;
    } else {
      complete(state, state.revision, state.document.activeWorkouts[0].workoutId);
    }
  }
  assert.equal(state.cursor, 6);
  assert.equal(state.missed.length, 1);
  assert.equal(new Set(state.receipts).size, 6);
  assert.equal(state.document.completedWorkouts.length, 6);
  console.log("Six weeks completed with identical prescriptions and explanations after restart.");
}

try {
  if (process.argv[2] === "--restore") {
    const state = restore(readFileSync(0, "utf8"));
    const next = resume(state);
    console.log(JSON.stringify({ state, next }));
  } else {
    run();
  }
} finally {
  engine.dispose();
}
