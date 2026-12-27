// This program uses the public adaptive wire format for volume and the
// canonical workout format for tracking. Keep the conversion at that boundary.
export const volumeCatalog = [
  { id: "bench", name: "Bench press", equipmentIds: ["barbell"], movementTags: ["horizontal-push"],
    muscleContributions: [{ muscleId: "chest", role: "primary" }, { muscleId: "triceps", role: "secondary" }] },
  { id: "fly", name: "Cable fly", equipmentIds: ["cable"], movementTags: ["chest-fly"],
    muscleContributions: [{ muscleId: "chest", role: "primary" }] },
  { id: "db-fly", name: "Dumbbell fly", equipmentIds: ["dumbbell"], movementTags: ["chest-fly"],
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

function workout({ completion }) {
  return {
    id: bytes(completion.id),
    started_at: bytes(completion.startedAt),
    completed_at: bytes(completion.completedAt),
    // Extra catalog work is retained in history but has no role in this authored chest model.
    exercises: completion.exercises.filter(e => volumeCatalog.some(item => item.id === e.exerciseId)).map(({ exerciseId, sets }) => ({
      exercise_id: bytes(exerciseId),
      sets: sets.map(({ kind, status, actualMetrics, targetMetrics }) => ({
        kind: bytes(kind), status, actual_metrics: actualMetrics.map(metric),
        target_metrics: targetMetrics?.map(metric),
      })),
    })),
  };
}

function adapt(call, operation, key) {
  const { result } = call("adaptVolume", { version: 1, detail: "concise", operation });
  if (!(key in result)) throw new Error(`Volume planning failed. ${JSON.stringify(result)}`);
  return result[key];
}

// Each completed chest session is one window. Keep stable ordinals when
// sliding the public protocol's 32-exposure evidence window forward.
export async function reviewVolume(call, { entries, instanceId, asOf, accepted, readiness }) {
  const { snapshot } = await program(asOf, readiness);
  const recent = entries.slice(-32);
  const workouts = recent.map(workout);
  const prescribed = workouts.map(({ id, completed_at, exercises }) => ({
    id, scheduled_at: completed_at,
    exercises: exercises.map(({ exercise_id, sets }) => ({
      exercise_id, sets: sets.map(({ kind }) => ({ kind })),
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
    return {
      sequence, window: sequence, workout_id: workouts[index].id,
      performance: entry.performance, attribution: entry.attribution, feedback,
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

export async function planVolume(call, {
  entries, instanceId, asOf, accepted, readiness, minutes, equipmentIds, intent, estimate, excludedIds = [],
}) {
  const compose = await program(asOf, readiness);
  compose.window = entries.length + 1;
  compose.origin.instance_id = bytes(instanceId);
  compose.origin.occurrence_id = bytes(intent.occurrenceId);
  compose.origin.planning_state_revision = intent.planningStateRevision;
  compose.slots[0].progression.method.rpe_top_set_backoff.config.initialEstimatedOneRepMax.amount = String(estimate);
  compose.constraints.hard_maximum_minutes = minutes;
  compose.constraints.available_equipment_ids = equipmentIds.map(bytes);
  compose.constraints.excluded_exercise_ids = excludedIds.map(bytes);
  compose.prior_history = { workouts: entries.slice(-32).map(workout) };
  compose.accepted = accepted ? [accepted] : [];
  return adapt(call, { compose }, "session");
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
