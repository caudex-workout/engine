import { capturedExercise } from "./history-input.js";

// This program uses the public adaptive wire format for volume and the
// canonical workout format for tracking. Keep the conversion at that boundary.
export const volumeCatalog = [
  { id: "bench", name: "Bench press", equipmentIds: ["barbell", "flat-bench"], movementTags: ["horizontal-push"],
    muscleContributions: [{ muscleId: "chest", role: "primary" }, { muscleId: "triceps", role: "secondary" }] },
  { id: "fly", name: "Cable fly", equipmentIds: ["cable"], movementTags: ["chest-fly"],
    muscleContributions: [{ muscleId: "chest", role: "primary" }] },
  { id: "db-fly", name: "Dumbbell fly", equipmentIds: ["dumbbell", "flat-bench"], movementTags: ["chest-fly"],
    muscleContributions: [{ muscleId: "chest", role: "primary" }] },
];

const bytes = (value) => ({ bytes: value });
let template;

async function program(asOf, readiness) {
  // Only the authored program is shared with the lab, never its sample history.
  if (!template) {
    const response = await fetch(`./adaptive.json${new URL(import.meta.url).search}`);
    if (!response.ok) throw new Error("Could not load the volume program. Retry when online.");
    template = (await response.json()).compose;
  }
  const compose = structuredClone(template);
  // The lab fixture supplies the plan. Use the same equipment requirements
  // for adaptive selection and the subsequent canonical prescription.
  for (const exercise of compose.snapshot.catalog.exercises) {
    const definition = volumeCatalog.find(item => item.id === exercise.id.bytes);
    if (definition) exercise.equipment_ids = definition.equipmentIds.map(bytes);
  }
  compose.snapshot.as_of = bytes(asOf);
  compose.snapshot.observations = readiness
    ? compose.snapshot.observations.map(item => ({ ...item, observed_at: bytes(asOf), level: readiness }))
    : [];
  return compose;
}

function metric({ code, value: { amount, unit } }) {
  const [whole, fraction = ""] = amount.split(".");
  const mantissa = Number(whole + fraction);
  if (!Number.isSafeInteger(mantissa)) throw new Error(`Invalid ${code} measurement`);
  return { code: bytes(code), value: { unit, value: { mantissa, scale: fraction.length } } };
}

// The authored program uses short muscle IDs. Keep exercise identities intact
// while mapping the catalog package's namespaced muscles into that taxonomy.
export function chestCatalog(entry) {
  const catalog = new Map(volumeCatalog.map(item => [item.id, item]));
  for (const item of entry.extras ?? []) {
    const { id, muscleContributions } = capturedExercise(item);
    const roles = muscleContributions?.map(({ muscleId, role }) => ({
      muscleId: muscleId.replace(/^caudex\.muscle:/, ""), role,
    }));
    if (roles?.some(item => item.muscleId === "chest")) {
      catalog.set(id, { id, muscleContributions: roles });
    }
  }
  return catalog;
}

function prescribedChestWork(entry) {
  // The two sample sessions were performed as prescribed.
  const exercises = entry.seeded ? entry.completion.exercises : entry.prescription?.exercises ?? [];
  return exercises.filter(e => volumeCatalog.some(item => item.id === e.exerciseId));
}

export function volumeEvidence(athlete, engine) {
  // Older journals counted only upper sessions with authored exercises.
  // Inserting earlier manual sessions would replay already accepted evidence.
  const legacyThrough = athlete.entries.findLastIndex(e =>
    e.cycle === athlete.cycle && e.volumeDecision && !e.volumeDecision.evidenceVersion);
  return athlete.entries.filter((entry, index) => {
    if (entry.cycle !== athlete.cycle || !entry.completion ||
        (!entry.manual && entry.phase !== "accumulation")) return false;
    if (index <= legacyThrough) {
      return (entry.seeded || entry.intent?.roleId === "upper") &&
        entry.completion.exercises.some(e => volumeCatalog.some(item => item.id === e.exerciseId));
    }
    if (prescribedChestWork(entry).length) return true;
    // Unprescribed work is an exposure only if the engine actually credits
    // chest work. A skipped exercise or a warmup alone must not create a window.
    const catalog = chestCatalog(entry);
    const exercises = entry.completion.exercises.filter(e => catalog.has(e.exerciseId));
    if (!exercises.length) return false;
    const volume = engine.calculateVolume({
      schemaVersion: 1, catalog: [...catalog.values()],
      history: { workouts: [{ ...entry.completion, exercises }] },
    });
    return volume.muscles.some(item => item.muscleId === "chest" && item.completedCredit > 0);
  });
}

function history(snapshot, recent) {
  // The adaptive wire format has one catalog for the entire window. If a
  // later release changed attribution, give only the conflicting definition
  // a local key in this request. Journal and progression IDs stay untouched.
  const known = new Map(snapshot.catalog.exercises.map(e => [e.id.bytes, e.muscle_contributions]));
  const signature = roles => JSON.stringify(roles.map(r => [r.muscle_id.bytes, r.role]).sort());
  let revision = 0;
  return recent.map(entry => {
    const catalog = chestCatalog(entry);
    const keys = new Map();
    for (const { id, muscleContributions } of catalog.values()) {
      const roles = muscleContributions.map(({ muscleId, role }) => ({ muscle_id: bytes(muscleId), role }));
      let key = id;
      if (known.has(key)) {
        if (signature(known.get(key)) === signature(roles)) continue;
        key = "history-revision:" + ++revision;
        keys.set(id, key);
      }
      known.set(key, roles);
      snapshot.catalog.exercises.push({ id: bytes(key), muscle_contributions: roles });
    }
    return workout(entry.completion, catalog, keys);
  });
}

export function workout(completion, catalog, keys) {
  return {
    id: bytes(completion.id),
    started_at: bytes(completion.startedAt),
    completed_at: bytes(completion.completedAt),
    exercises: completion.exercises.filter(e => catalog.has(e.exerciseId)).map(({ exerciseId, sets }) => ({
      exercise_id: bytes(keys.get(exerciseId) ?? exerciseId),
      sets: sets.map(({ kind, status, actualMetrics, targetMetrics }) => ({
        kind: bytes(kind), status, actual_metrics: actualMetrics.map(metric),
        target_metrics: targetMetrics?.map(metric),
      })),
    })),
  };
}

function adapt(call, operation, key) {
  const response = call("adaptVolume", { version: 1, detail: "concise", operation });
  const { result } = response;
  if (!(key in result)) throw new Error(`Volume planning failed. ${JSON.stringify(result)}`, { cause: response });
  return result[key];
}

// Each completed chest session is one window. Keep stable ordinals when
// sliding the public protocol's 32-exposure evidence window forward.
export async function reviewVolume(call, { entries, instanceId, asOf, accepted, readiness }) {
  const { snapshot } = await program(asOf, readiness);
  const recent = entries.slice(-32);
  const workouts = history(snapshot, recent);
  // Prepare pairs each exposure with its scheduled work. An empty list gives
  // manual sessions zero prescribed credit, regardless of actual performance.
  const prescribed = recent.map((entry, index) => ({
    id: workouts[index].id, scheduled_at: workouts[index].completed_at,
    exercises: prescribedChestWork(entry).map(e => ({
      exercise_id: bytes(e.exerciseId), sets: e.sets.map(({ kind }) => ({ kind: bytes(kind) })),
    })),
  }));
  const exposures = recent.map((entry, index) => {
    const sequence = entries.length - recent.length + index + 1;
    const feedback = [];
    if (entry.stimulus) feedback.push({
      id: bytes(`stimulus-${sequence}`), observed_at: workouts[index].completed_at,
      timing: "immediate", stimulus: entry.stimulus,
    });
    if (entry.recovery) feedback.push({
      id: bytes(`recovery-${sequence}`), observed_at: bytes(entry.recoveryAt ?? entry.completion.completedAt),
      timing: "before_next", recovery_timing: entry.recovery,
    });
    // Keep legacy reports as recorded. New guided sessions use only the
    // original bench evaluation, leaving ambiguous holds to the engine.
    const derived = entry.performanceSource === "bench";
    const evaluation = derived && !entry.superseded && entry.attribution === "comparable" &&
      entry.evaluation?.ok && entry.evaluation.evaluation.exercises.find(e => e.exerciseId === "bench");
    return {
      sequence, window: sequence, workout_id: workouts[index].id,
      ...(evaluation ? { evaluation: { exerciseId: evaluation.exerciseId, outcome: evaluation.outcome } }
        : { performance: derived ? "unknown" : entry.performance }),
      attribution: entry.attribution, feedback,
    };
  });
  const inputs = adapt(call, { prepare: {
    snapshot: { ...snapshot, history: { workouts }, prescribed },
    instance_id: bytes(instanceId), muscle_id: bytes("chest"), window: entries.length,
    state: accepted, exposures,
  } }, "prepared");
  return { inputs, proposal: adapt(call, { evaluate: inputs }, "proposal") };
}

export function decideVolume(call, { inputs, proposal }, action) {
  return adapt(call, { resolve: { inputs, proposal, choice: { action } } }, "accepted");
}

// Seconds per working set and one-time setup including ramp-up. Rows
// include both sides. The engine charges rest only between working sets.
const timing = {
  "dumbbell-calf-raise": [45, 60], "dumbbell-lunge": [90, 90],
  bench: [60, 420], squat: [60, 420], hinge: [60, 120], row: [90, 90],
  press: [45, 90], fly: [45, 90], "db-fly": [45, 60],
};
export function activity(id, sets, restSeconds, transition) {
  const [activeSeconds, setupSeconds] = Object.hasOwn(timing, id) ? timing[id] : [60, 60];
  return { sets, activeSeconds, restSeconds, setupSeconds, transitionSeconds: transition ? 60 : 0 };
}

export async function planVolume(call, {
  rest,
  entries, instanceId, asOf, accepted, readiness, minutes, equipmentIds, intent, mainMethod, excludedIds = [], preferredIds = [],
}, forEvaluation) {
  const compose = await program(asOf, readiness);
  for (const estimate of compose.durations) {
    const id = estimate.exercise_id.bytes;
    const work = activity(id, 3, rest, id !== "bench");
    estimate.minutes = 0;
    estimate.activity = { sets: work.sets, timing: {
      active_seconds: work.activeSeconds, rest_seconds: work.restSeconds,
      setup_seconds: work.setupSeconds, transition_seconds: work.transitionSeconds,
    } };
  }
  compose.window = entries.length + 1;
  compose.origin.instance_id = bytes(instanceId);
  compose.origin.occurrence_id = bytes(intent.occurrenceId);
  compose.origin.planning_state_revision = intent.planningStateRevision;
  const kind = mainMethod.config.backoff ? "rpe_top_set_backoff" : "double_progression";
  compose.slots[0].progression.method = { [kind]: { config: mainMethod.config } };
  const accessory = compose.slots[1].selection.adaptive;
  const preferred = accessory.universe.allowlist.exercise_ids.filter(id => preferredIds.includes(id.bytes));
  if (preferred.length) accessory.preferred = { exercise_ids: preferred };
  compose.constraints.hard_maximum_minutes = minutes;
  compose.constraints.available_equipment_ids = equipmentIds.map(bytes);
  compose.constraints.excluded_exercise_ids = excludedIds.map(bytes);
  // Composition checks past targets too. Compare the original prescription
  // in program units, keeping edits and actual units intact in the journal.
  const prior = entries.slice(-32).map(entry => ({
    ...entry, completion: forEvaluation(entry.completion, entry.tracked),
  }));
  compose.prior_history = { workouts: history(compose.snapshot, prior) };
  compose.accepted = accepted ? [accepted] : [];
  try {
    return adapt(call, { compose }, "session");
  } catch (error) {
    if (!prior.length || error.cause?.result?.invalid !== "InvalidProgressionConfig") throw error;
    // Mixed working loads can be valid recovery evidence but incompatible
    // with a method. Isolate the history keys for this composition only.
    // The final prescription still evaluates each lift against real history.
    for (const { id } of volumeCatalog) {
      const item = compose.snapshot.catalog.exercises.find(e => e.id.bytes === id);
      const key = bytes("recovery:" + id);
      compose.snapshot.catalog.exercises.push({ ...item, id: key });
      for (const workout of compose.prior_history.workouts) {
        for (const exercise of workout.exercises) {
          if (exercise.exercise_id.bytes === id) exercise.exercise_id = key;
        }
      }
    }
    return adapt(call, { compose }, "session");
  }
}

// Reuse the canonical demo evidence, moving the two completed exposures
// relative to the host clock so a seed also works before the fixture dates.
export async function seedVolumeHistory() {
  const response = await fetch(`./adaptive.json${new URL(import.meta.url).search}`);
  if (!response.ok) throw new Error("Could not load seed history.");
  const { workouts } = await response.json();
  return workouts.map((workout, index) => {
    const end = Date.now() - (workouts.length - index) * 7 * 86400000;
    const completion = {
      id: workout.id.bytes, startedAt: new Date(end - 3600000).toISOString(), completedAt: new Date(end).toISOString(),
      exercises: workout.exercises.map(exercise => ({
        exerciseId: exercise.exercise_id.bytes,
        sets: exercise.sets.map(set => ({
          kind: set.kind.bytes, status: set.status,
          actualMetrics: set.actual_metrics.map(({ code, value: { unit, value } }) => ({
            code: code.bytes, value: { amount: String(value.mantissa / 10 ** value.scale), unit },
          })),
        })),
      })),
    };
    return { completion, date: completion.completedAt, cycle: 1, phase: "accumulation",
      stimulus: "low", performance: "met", attribution: "comparable", seeded: true };
  });
}
