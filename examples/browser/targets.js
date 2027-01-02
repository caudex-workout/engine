import { CaudexRuntimeError, kg, seconds } from "@caudex-workout/engine";
import { planLoads, LoadPlanError, availableEquipment, configureMethod, equipmentId, equipmentReferences, equipmentSatisfied, loadIncrement } from "./equipment.js";
import { exerciseById } from "./library.js";
import { capturedExercise } from "./history-input.js";
import { activity } from "./volume-coach.js";

const manual = reason => ({ sets: [], reason: reason + " Set your own target or record as you go." });
const metric = (metrics, code) => metrics?.find(m => m.code === code)?.value;
const open = set => !set.status || set.status === "open";

// Reserve existing work, including completed sets on a partial swap. Use the
// same setup, rest and transition estimates as the guided program.
function budget(ui, replacing, rest, exerciseId) {
  const { athlete, active, plannedExercises } = ui;
  const exercises = plannedExercises ?? active?.workout.exercises ?? [];
  let minutes = athlete.preview?.context.minutes ?? athlete.training?.rotation?.minutes ?? athlete.config.minutes;
  let limit = 3;
  let transition = false;
  for (const [i, exercise] of exercises.entries()) {
    const swap = replacing !== undefined && (exercise.id === replacing || i === replacing);
    const sets = (exercise.sets ?? []).filter(set => set.status !== "skipped");
    if (swap && exercise.exerciseId !== exerciseId) limit = Math.min(limit, sets.filter(open).length || 1);
    const retained = swap ? sets.filter(set => !open(set)) : sets;
    if (!retained.length) continue;
    const work = activity(exercise.exerciseId, retained.length, rest, transition);
    let cost = work.setupSeconds + work.transitionSeconds;
    for (const [index, set] of retained.entries()) {
      if (index < retained.length - 1) {
        const pause = set.restDuration ?? athlete.training?.dynamic?.[set.id]?.restDuration;
        cost += pause ? Number(pause.amount) * (pause.unit === "min" ? 60 : 1) : rest;
      }
      const time = metric(set.actualMetrics, "duration") ?? metric(set.targetMetrics, "duration");
      cost += time ? Number(time.amount) * (time.unit === "min" ? 60 : 1) : work.activeSeconds;
    }
    if (minutes !== undefined) minutes -= Math.ceil(cost / 60);
    transition = true;
  }
  return { minutes, limit, transition };
}

// Author an independent slot, never a continuation of the displaced lift.
// Working loads need a real baseline. Unloaded starter policies need only
// explicit catalog support; descriptive categories are not capabilities.
function assignment(athlete, methods, item, workout, workingSets) {
  const mode = item.knowledge?.loadingMode;
  const recorded = workout?.exercises.flatMap(e => e.sets)
    .find(set => set.kind === "working" && set.status === "completed");
  const actual = recorded?.actualMetrics;
  const reps = metric(actual, "repetitions");
  const time = metric(actual, "duration");
  const load = metric(actual, "load");
  const assistance = metric(actual, "assistance");
  const policy = config => ({ id: "caudex.exercise-policy", configVersion: 1, config: { ...config, workingSets } });
  if (["duration", "distance_duration", "load_duration"].includes(mode) || (!mode && time && !reps)) {
    if (recorded && (!time || !["min", "s"].includes(time.unit))) return;
    const target = time ? Number(time.amount) * (time.unit === "min" ? 60 : 1) : 30;
    if (!Number.isInteger(target) || target < 1 || target > 65535) return;
    return policy({ family: "timed", mode: "bodyweight", target });
  }
  const repetitions = Number(reps?.amount);
  if (recorded && (reps?.unit !== "count" || !Number.isInteger(repetitions) || repetitions < 1 || repetitions > 65535)) return;
  if (["bodyweight", "repetitions_only"].includes(mode)) {
    if (load || assistance) return;
    return policy({ family: "rep_increment", mode: "bodyweight", target: reps ? repetitions : 8 });
  }
  if (mode === "assisted_bodyweight" || mode === "bodyweight_plus_load") {
    const initialLoad = mode === "assisted_bodyweight" ? assistance : load;
    if (!initialLoad || !reps || (assistance && load)) return;
    const step = loadIncrement(athlete, item) ?? { unit: initialLoad.unit, amount: initialLoad.unit === "kg" ? "2.5" : "5" };
    if (step.unit !== initialLoad.unit) return;
    return policy({ family: "load_increment", mode: assistance ? "assisted" : "weighted",
      initialLoad, loadIncrement: step, target: repetitions });
  }
  if (!load || assistance || !reps || Number(load.amount) <= 0 || (mode && !["external_load", "machine_load"].includes(mode))) return;
  const method = methods["double-progression"]();
  // Independent history keeps its recorded unit. Never convert a load to the
  // guided plan’s pounds and round it back onto a different equipment grid.
  if (load.unit === "kg") {
    method.config.loadIncrement = kg("2.5");
    method.config.failurePolicy.regressionAmount = kg("2.5");
    method.config.rounding.quantum = kg("1.25");
  }
  method.config.initialLoad = load;
  method.config.workingSets = workingSets;
  method.config.advancementCriteria.minimumSuccessfulSets = workingSets;
  return configureMethod(athlete, item, method);
}

// A recommendation is optional. A runtime limit must never prevent the
// athlete from opening a committed workout or logging the lift manually.
export function exerciseTargets(ui, exerciseId, replacing) {
  try {
    return composeTargets(ui, exerciseId, replacing);
  } catch (error) {
    if (error instanceof LoadPlanError) return manual(error.message);
    if (!(error instanceof CaudexRuntimeError)) throw error;
    return manual("The engine couldn’t calculate a suggestion for this exercise.");
  }
}

function composeTargets(ui, exerciseId, replacing) {
  const { athlete, catalog, engine } = ui;
  const definition = athlete.training?.extras?.find(e => e.id === exerciseId) ?? exerciseById(athlete, catalog, exerciseId);
  if (!definition) return manual("Exercise details are unavailable.");
  const item = capturedExercise(definition);
  const context = athlete.preview?.context;
  const available = availableEquipment(athlete);
  if (!equipmentSatisfied(item, available)) return manual("No complete equipment setup is available today.");
  const gear = [...new Set(equipmentReferences(item).filter(raw => available.includes(equipmentId(raw))))];
  const rest = athlete.config.rest ?? 90;
  const { minutes, limit, transition } = budget(ui, replacing, rest, exerciseId);
  const reduced = context?.readiness === "low" || context?.intent?.phase === "deload" ||
    athlete.training?.rotation?.phase === "deload" || athlete.preview?.realization?.binding === "recovery_limit";
  const latest = athlete.entries.findLast(entry => entry.completion?.exercises.some(e =>
    e.exerciseId === exerciseId && e.sets.some(set => set.kind === "working" && set.status === "completed")));
  const workout = latest && { ...latest.completion, exercises: latest.completion.exercises.filter(e => e.exerciseId === exerciseId) };
  const asOf = context?.asOf ?? new Date(Date.now() + (athlete.offset ?? 0)).toISOString();
  const incompatible = "Recent working sets don’t fit this exercise’s progression method.";
  for (let count = reduced ? 1 : limit; count && (minutes === undefined || minutes > 0); count--) {
    const methodology = assignment(athlete, ui.methods, item, workout, count);
    if (!methodology) return manual(workout ? incompatible : item.knowledge?.loadingMode === "distance"
      ? "Distance targets aren’t supported." : "No compatible working history for this exercise yet.");
    const work = activity(exerciseId, count, rest, transition);
    if (methodology.config.family === "timed") work.activeSeconds = methodology.config.target;
    const result = engine.composeSession({
      schemaVersion: 1, asOf, catalog: [item], history: { workouts: workout ? [workout] : [] },
      intent: {
        definitionId: "independent", definitionVersion: 1, definitionFingerprint: "independent-v1",
        instanceId: athlete.id, occurrenceId: context?.intent?.occurrenceId ?? athlete.workoutId ?? "manual",
        roleId: context?.intent?.roleId ?? "extra", blockId: context?.intent?.blockId ?? "independent",
        planningStateRevision: 0, strategy: "fixed",
        slots: [{ id: "extra", selection: { fixed: { exerciseId } },
          progression: { stateId: "extra:" + exerciseId, methodology } }],
      },
      constraints: { availableEquipmentIds: gear, hardMaximumMinutes: minutes },
      durationEstimates: [{ slotId: "extra", exerciseId, activity: work }],
    });
    const outcome = result.successful ?? result.constrained;
    if (outcome) {
      const { prescription, adjusted, loadPlan } = planLoads(engine.adaptVolume, athlete, [item], outcome.recommendation);
      const { sets, programming } = prescription.exercises[0];
      const source = workout ? "Based on your last working sets" : "Starter targets";
      const partial = item.knowledge?.loadingMode === "distance_duration" ? " Enter distance yourself."
        : item.knowledge?.loadingMode === "load_duration" ? " Enter load yourself." : "";
      const method = methodology.id === "caudex.double-progression" ? "double progression"
        : methodology.config.family === "timed" ? "timed work"
        : methodology.config.mode === "assisted" ? "assisted reps" : "repetition targets";
      return { programming, loadPlan, sets: sets.map(set => ({ ...set, restDuration: set.restDuration ?? seconds(rest) })),
        reason: source + " · " + method + " · " + outcome.plan.estimatedDurationMinutes + " min estimated." +
          (adjusted ? " Load adjusted for available equipment." : "") + partial };
    }
    const timeLimited = result.unsatisfiable?.violations.some(v => v.known_minimum_duration_exceeds_maximum);
    if (!timeLimited) return manual(workout ? incompatible : "No compatible progression method is available.");
  }
  return manual("There isn’t enough time left in the planned session.");
}
