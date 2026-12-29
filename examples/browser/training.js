import { moveButton } from "./views.js";
import { durationFields, effortTimer, formatDuration, stopEffort } from "./duration.js";
import { picker } from "./picker.js";
import { exerciseTargets } from "./targets.js";
import {
  kg, lb, metrics as measurements, proposeProgramAdvancement,
} from "@caudex-workout/engine";
import { records } from "@caudex-workout/exercise-catalog";
import { exerciseById } from "./library.js";
import { loadIncrement } from "./equipment.js";
import { capturedExercise, prescribedCompletion } from "./history-input.js";

const catalogRecords = new Map(records.map(item => [item.id, item]));
export const exerciseNames = Object.fromEntries(records.map(item => [item.id, item.name]));
export function workoutCatalog(athlete, catalog) {
  const byId = new Map(catalog.map(item => [item.id, item]));
  for (const item of athlete.training?.extras ?? []) byId.set(item.id, capturedExercise(item));
  return [...byId.values()];
}

const id = () => crypto.randomUUID();
const now = athlete => new Date(Date.now() + (athlete.offset ?? 0)).toISOString();
const metadata = athlete => ({ commandId: id(), occurredAt: now(athlete) });
const atEnd = { end: {} };
const isOpen = set => set.status === "open";
const setCount = n => n + (n === 1 ? " set" : " sets");
const logged = set => !isOpen(set) && set.status !== "skipped";

export function includeExercise(athlete, catalog, exerciseId) {
  if (athlete.preferences?.[exerciseId] === "excluded") {
    throw new Error("This exercise is excluded. Change its preference in Exercises before adding it.");
  }
  const extras = athlete.training.extras ??= [];
  if (extras.some(item => item.id === exerciseId)) return;
  const item = exerciseById(athlete, catalog, exerciseId) ??
    athlete.entries.findLast(e => e.rotation?.catalog.some(item => item.id === exerciseId))
      ?.rotation.catalog.find(item => item.id === exerciseId);
  if (!item) throw new Error("This exercise is archived or unavailable. Restore it in Exercises before starting.");
  // Capture the effective definition once. Later edits must not change a
  // running workout or historical muscle credit.
  extras.push(structuredClone(item));
}

export function newExercise(exerciseId, membershipId, sets, anchor = atEnd, training) {
  return [
    ["addExercise", { membershipId, exerciseId, anchor }],
    ...setChanges(membershipId, sets, training),
  ];
}

function setChanges(membershipId, sets, training, open = []) {
  return sets.map((set, i) => {
    const { kind = "working", targetMetrics, actualMetrics } = set;
    const previous = open[i];
    const setId = previous?.id ?? id();
    if (training && targetMetrics?.length) (training.dynamic ??= {})[setId] = set;
    else if (training?.dynamic) delete training.dynamic[setId];
    const key = { membershipId, setId, kind };
    if (previous) return ["reviseSet", { ...key, targetMetrics: targetMetrics ?? [], group: previous.group }];
    return ["addSet", { ...key, anchor: atEnd,
      targetMetrics: actualMetrics?.length ? actualMetrics : targetMetrics }];
  });
}

export function rememberProposal(training, membershipId, { reason, programming }) {
  (training.independent ??= {})[membershipId] = { reason, programming };
}

// Keep stable set identities where possible. A partially performed membership
// stays on the original lift, with a new neighbor for the remaining work.
export function swapChanges(exercise, exerciseId, sets, training) {
  const open = exercise.sets.filter(isOpen);
  const partial = open.length !== exercise.sets.length;
  const membershipId = partial ? id() : exercise.id;
  training.selected = membershipId;
  delete training.setId;
  const remove = open.slice(partial ? 0 : sets.length).map(set =>
    ["removeSet", { membershipId: exercise.id, setId: set.id }]);
  const swap = ["swapExercise", { membershipId, exerciseId }];
  if (partial) return [...remove,
    ...newExercise(exercise.exerciseId, membershipId, sets, { after: exercise.id }, training), swap];
  return [swap, ...remove, ...setChanges(membershipId, sets, training, open)];
}

export async function startManual({ athlete, catalog, engine, persistence, save, previous, exerciseId, rotation }) {
  if (athlete.workoutId) throw new Error("Resume or discard the current workout first.");
  athlete.training = rotation ? { rotation, extras: structuredClone(rotation.catalog) } : {};
  const changes = [];
  if (rotation) {
    rotation.members = [];
    for (const exercise of rotation.prescription.exercises) {
      const membershipId = id();
      const commands = newExercise(exercise.exerciseId, membershipId, exercise.sets);
      rotation.members.push({ exerciseId: exercise.exerciseId, membershipId,
        sets: commands.slice(1).map(([, input]) => ({ setId: input.setId })) });
      changes.push(...commands);
    }
  } else if (previous) {
    athlete.training.repeatedFrom = previous.completion.id;
    for (const exercise of previous.completion.exercises) {
      includeExercise(athlete, catalog, exercise.exerciseId);
      changes.push(...newExercise(exercise.exerciseId, id(), exercise.sets));
    }
  } else if (exerciseId) {
    includeExercise(athlete, catalog, exerciseId);
    changes.push(...newExercise(exerciseId, id(), [{}]));
  }
  const scope = { hostScopeKey: athlete.id, athleteId: athlete.id };
  const workoutId = id();
  const result = engine.applyTrackingCommand({
    schemaVersion: 1,
    snapshot: {
      workouts: [],
      exerciseCatalog: workoutCatalog(athlete, catalog)
        .map(({ id }) => ({ exerciseId: id, availability: "active" })),
    },
    command: { startWorkout: { scope, workoutId, metadata: metadata(athlete), startedAt: now(athlete) } },
  });
  if (result.outcome.rejected) throw new Error(result.outcome.rejected.issues[0].message);
  const snapshot = applyChanges(engine, athlete, result.snapshot, workoutId, changes);
  await persistence.saveActiveWorkout({ hostScopeKey: athlete.id, workoutId, snapshot }, null);
  athlete.workoutId = workoutId;
  await save();
}

// Each batch returns intermediate workouts. Bound that memory and commit only the
// final snapshot, even when repeating a large session or skipping many sets.
export function applyChanges(engine, athlete, snapshot, workoutId, changes) {
  const batchSize = 16;
  for (let offset = 0; offset < changes.length; offset += batchSize) {
    const { scope, revision } = snapshot.workouts.find(workout => workout.id === workoutId);
    const commands = changes.slice(offset, offset + batchSize).map(([command, input], index) => ({
      [command]: {
        scope, workoutId, expectedRevision: revision + index, metadata: metadata(athlete), ...input,
      },
    }));
    const result = engine.applyTrackingBatch({ schemaVersion: 1, snapshot, commands });
    if (!result.applied) {
      const rejected = result.outcomes.find(o => o.rejected)?.rejected;
      throw new Error(rejected?.issues[0]?.message ?? result.issues?.[0]?.message ?? "Could not edit this workout.");
    }
    snapshot = result.snapshot;
  }
  return snapshot;
}

// Apply athlete edits to the staged tracking snapshot. The accepted
// recommendation and its provenance remain unchanged for evaluation.
export async function reviseTargets(engine, athlete, persistence, workoutId, edits) {
  if (!edits?.length) return;
  const record = await persistence.loadActiveWorkout(athlete.id, workoutId);
  const workout = record?.snapshot.workouts.find(item => item.id === workoutId);
  if (!workout) throw new Error("Could not find the workout to update.");
  const changes = edits.map(({ exerciseIndex, setIndex, targetMetrics }) => {
    const exercise = workout.exercises[exerciseIndex];
    const set = exercise?.sets[setIndex];
    if (!set || !isOpen(set)) throw new Error("This set is no longer available. Review your targets again.");
    return ["reviseSet", { membershipId: exercise.id, setId: set.id, kind: set.kind, group: set.group, targetMetrics }];
  });
  const snapshot = applyChanges(engine, athlete, record.snapshot, workoutId, changes);
  await persistence.saveActiveWorkout({ ...record, snapshot }, workout.revision);
}

async function edit({ athlete, active, engine, persistence, save }, changes) {
  stopEffort(athlete.training);
  const { id: workoutId, revision } = active.workout;
  const snapshot = structuredClone(active.snapshot);
  for (const extra of athlete.training.extras ?? []) {
    if (!snapshot.exerciseCatalog.some(e => e.exerciseId === extra.id)) {
      snapshot.exerciseCatalog.push({ exerciseId: extra.id, availability: "active" });
    }
  }
  const next = applyChanges(engine, athlete, snapshot, workoutId, changes);
  const sets = next.workouts.find(workout => workout.id === workoutId).exercises.flatMap(exercise => exercise.sets);
  const retained = new Set(sets.filter(set => set.status !== "skipped").map(set => set.id));
  const state = athlete.training;
  if (state.draft && !retained.has(state.draft.setId)) delete state.draft;
  for (const map of [state.setDrafts, state.durationSources]) {
    for (const id of Object.keys(map ?? {})) if (!retained.has(id)) delete map[id];
  }
  await persistence.saveActiveWorkout({ hostScopeKey: athlete.id, workoutId, snapshot: next }, revision);
  await save();
  if (changes.some(([operation]) => ["addExercise", "addSet", "duplicateSet", "swapExercise", "completeSet", "skipSet"].includes(operation))) {
    // The picker can be far below the keyboard on a long workout.
    revealEditor();
  }
}

function revealEditor() {
  // Anchor on the exercise so the sticky countdown cannot cover Add set.
  const title = document.querySelector(".training > h3");
  if (title && matchMedia("(max-width: 640px)").matches) {
    title.scrollIntoView({ block: "start" });
  } else {
    document.querySelector(".training .set-numbers, .training .workout-summary")?.scrollIntoView({ block: "nearest" });
  }
}

let wakeLock;
async function releaseScreen() {
  const lock = wakeLock;
  wakeLock = undefined;
  await lock?.release().catch(() => {});
}

function screenControl(panel, ui) {
  if (!navigator.wakeLock) return;
  const control = ui.button(panel, "Keep screen on", async () => {
    if (wakeLock) return releaseScreen();
    try {
      const lock = await navigator.wakeLock.request("screen");
      if (!panel.isConnected) return lock.release();
      wakeLock = lock;
      control.textContent = "Allow screen lock";
      lock.addEventListener("release", () => {
        if (wakeLock === lock) wakeLock = undefined;
        document.querySelector(".training .screen-lock")?.replaceChildren("Keep screen on");
      }, { once: true });
    } catch {
      control.textContent = "Screen lock unavailable";
    }
  }, "secondary");
  control.classList.add("screen-lock");
  if (wakeLock) control.textContent = "Allow screen lock";
}

if (typeof window !== "undefined") {
  window.addEventListener("pagehide", releaseScreen);
  window.addEventListener("hashchange", releaseScreen);
}

function elapsed(seconds) {
  return Math.floor(seconds / 60) + ":" + String(seconds % 60).padStart(2, "0");
}

const restOptions = { "": "Default", 0: "Off", 30: "30s", 60: "60s", 90: "90s", 120: "120s", 180: "180s" };

// The saved deadline is authoritative. A suspended tab may miss every tick.
if (typeof window !== "undefined") {
  const refresh = () => {
    for (const clock of document.querySelectorAll(".training .rest-clock, .training .workout-clock, .training .effort-clock")) {
      clock.dispatchEvent(new Event("refresh"));
    }
  };
  window.addEventListener("pageshow", refresh);
  document.addEventListener("visibilitychange", refresh);
}

function timer(parent, { athlete, add, button, field, save, run }, seconds) {
  const state = athlete.training;
  const panel = add(parent, "div", null, "rest-clock");
  const display = add(panel, "strong");
  display.role = "timer";
  const choice = field(panel, "Auto rest", state.autoRest ?? "", restOptions);
  choice.parentElement.classList.add("rest-duration");
  choice.onchange = () => run(() => {
    if (choice.value === "") delete state.autoRest;
    else state.autoRest = Number(choice.value);
    if (state.autoRest === 0) delete state.restUntil;
    return save();
  });
  const duration = Object.hasOwn(restOptions, state.autoRest) && Number.isInteger(state.autoRest)
    ? state.autoRest : seconds;
  const start = button(panel, "Start rest", () => {
    stopEffort(state);
    state.restUntil = Date.now() + (duration || seconds) * 1000;
    return save();
  }, "secondary");
  const adjust = delta => () => {
    state.restUntil = Math.max(Date.now(), state.restUntil) + delta * 1000;
    return save();
  };
  const running = [
    button(panel, "−15s", adjust(-15), "secondary"),
    button(panel, "+15s", adjust(15), "secondary"),
    button(panel, "Skip rest", () => { delete state.restUntil; return save(); }, "secondary"),
  ];
  let tick;
  const update = () => {
    clearTimeout(tick);
    if (!panel.isConnected) return;
    const left = Math.ceil(((state.restUntil ?? 0) - Date.now()) / 1000);
    start.hidden = left > 0;
    for (const control of running) control.hidden = left <= 0;
    const message = !state.restUntil ? "Rest · " + elapsed(duration || seconds)
      : left > 0 ? "Rest · " + elapsed(left) : "Rest over";
    display.role = message === "Rest over" ? "status" : "timer";
    if (display.textContent !== message) display.textContent = message;
    if (left > 0 && !document.hidden) tick = setTimeout(update, 500);
    if (left <= 0 && state.restUntil) {
      if (tick && Date.now() - state.restUntil < 500 && !document.hidden) navigator.vibrate?.(150);
      tick = undefined;
    }
  };
  panel.addEventListener("refresh", update);
  update();
  return duration;
}

export function addCatalogExercise(ui, exerciseId) {
  const state = ui.athlete.training ??= {};
  includeExercise(ui.athlete, ui.catalog, exerciseId);
  state.selected = id();
  delete state.setId;
  return edit(ui, newExercise(exerciseId, state.selected, [{}]));
}

function addExercise(parent, ui) {
  const { details, active, button } = ui;
  const panel = details(parent, "Add exercise");
  panel.classList.add("add-exercise");
  panel.open = !active.workout.exercises.length;
  const choose = picker(panel, ui);
  button(panel, "Add exercise", () => addCatalogExercise(ui, choose()));
  ui.add(panel, "small", "Start with one blank set. Review suggested targets after adding.");
}

function exerciseControls(parent, ui, exercise, set) {
  const { athlete, active, add, button, details, field, row } = ui;
  const membershipId = exercise.id;
  const panel = details(parent, "Edit exercise & sets");
  const changes = row(panel);
  const index = active.workout.exercises.indexOf(exercise);
  panel.classList.add("exercise-editor");
  const move = async (anchor, setId) => {
    athlete.training.selected = membershipId;
    if (setId) athlete.training.setId = setId;
    await edit(ui, [[setId ? "reorderSet" : "reorderExercise", { membershipId, setId, anchor }]]);
    // The coach stays inert until the action completes.
    requestAnimationFrame(() => ui.root.querySelector(".exercise-editor > summary")?.focus());
  };
  if (index > 0) moveButton(changes, ui, "exercise", "up", () =>
    move({ before: active.workout.exercises[index - 1].id }));
  const next = active.workout.exercises[index + 1];
  if (next) moveButton(changes, ui, "exercise", "down", () => move({ after: next.id }));
  if (exercise.sets.some(isOpen)) button(changes, "Skip remaining sets", () => {
    delete athlete.training.selected;
    return edit(ui, exercise.sets.filter(isOpen).map(s =>
      ["skipSet", { membershipId, setId: s.id, at: now(athlete) }]));
  }, "secondary");
  button(changes, "Remove exercise", () => {
    if (!confirm("Remove this exercise and all its recorded sets?")) return;
    delete athlete.training.selected;
    return edit(ui, [["removeExercise", { membershipId }]]);
  }, "secondary destructive");
  if (set) {
    const key = { membershipId, setId: set.id };
    if (isOpen(set)) {
      const kind = field(panel, "Set type", set.kind, {
        warmup: "Warm-up", working: "Working", top: "Top set", backoff: "Backoff",
      });
      kind.onchange = () => ui.run(() => edit(ui, [["reviseSet", {
        ...key, kind: kind.value, targetMetrics: set.targetMetrics, group: set.group,
      }]]));
    }
    const order = row(panel);
    const position = exercise.sets.indexOf(set);
    if (position > 0) moveButton(order, ui, "set", "up", () =>
      move({ before: exercise.sets[position - 1].id }, set.id));
    const following = exercise.sets[position + 1];
    if (following) moveButton(order, ui, "set", "down", () =>
      move({ after: following.id }, set.id));
    button(order, "Duplicate set", () => {
      athlete.training.setId = id();
      return edit(ui, [["duplicateSet", {
        ...key, newSetId: athlete.training.setId, anchor: { after: set.id },
      }]]);
    }, "secondary");
  }
  const open = exercise.sets.filter(isOpen);
  if (open.length || !exercise.sets.length) {
    const partial = open.length !== exercise.sets.length;
    const choose = picker(panel, ui, exercise.exerciseId);
    add(panel, "p", "Recorded sets stay on the original exercise. Open sets get new targets when available, otherwise they start blank.");
    button(panel, partial ? "Swap remaining sets" : "Swap exercise", () => {
      const exerciseId = choose();
      const state = athlete.training;
      const draft = open.some(s => s.id === state.draft?.setId || Object.hasOwn(state.setDrafts ?? {}, s.id));
      const original = active.workout.prescription?.find(p => p.membershipId === membershipId);
      const changed = open.some(s => {
        const prior = state.dynamic?.[s.id] ?? original?.sets.find(t => t.setId === s.id);
        if (!prior) return Boolean(s.targetMetrics?.length || s.kind !== "working" || original);
        return JSON.stringify(prior.targetMetrics) !== JSON.stringify(s.targetMetrics) ||
          (prior.kind && prior.kind !== s.kind);
      });
      if ((draft || changed) && !confirm("Replace your edited open sets and their drafts with the new exercise?")) return;
      const proposal = exerciseTargets(ui, exerciseId, membershipId);
      includeExercise(athlete, ui.catalog, exerciseId);
      if (open.some(s => s.id === state.draft?.setId)) delete state.draft;
      if (state.setDrafts) for (const item of open) delete state.setDrafts[item.id];
      const sets = proposal.sets.length ? proposal.sets : Array.from({ length: open.length || 1 }, () => ({}));
      const changes = swapChanges(exercise, exerciseId, sets, state);
      rememberProposal(state, state.selected, proposal);
      return edit(ui, changes);
    }, "secondary");
  }
}

function numberField(parent, field, label, value, integer = false) {
  const input = field(parent, label, value ?? "");
  input.type = "number";
  input.inputMode = integer ? "numeric" : "decimal";
  input.min = "0";
  input.step = integer ? "1" : "any";
  input.onfocus = () => input.select();
  return input;
}

export function measurementFields(parent, { add, athlete, field, catalog = [] }, defaults, exerciseId) {
  const value = code => defaults.find(m => m.code === code)?.value;
  const unit = athlete.config.unit ?? "lb";
  const snapshot = athlete.training?.extras?.find(item => item.id === exerciseId) ??
    exerciseById(athlete, catalog, exerciseId) ?? catalogRecords.get(exerciseId);
  const assisted = value("assistance") || (!value("load") && snapshot?.knowledge?.loadingMode === "assisted_bodyweight");
  const weight = value(assisted ? "assistance" : "load");
  const amount = weight && weight.unit !== unit
    ? Number((Number(weight.amount) * (unit === "kg" ? 0.45359237 : 1 / 0.45359237)).toFixed(2))
    : weight?.amount;
  const dimensions = snapshot?.knowledge?.trackingDimensions ?? [];
  const hints = [];
  if (dimensions.some(d => d.metricCode === "load" && d.scope === "per_hand")) hints.push("Load per hand");
  if (dimensions.some(d => d.metricCode === "repetitions" && d.scope === "per_side")) hints.push("Reps per side");
  if (hints.length) add(parent, "small", hints.join(" · "));
  const inputs = add(parent, "div", null, "set-numbers");
  const load = numberField(inputs, field, (assisted ? "Assistance (" : "Load (") + unit + ")", amount);
  const reps = numberField(inputs, field, "Reps", value("repetitions")?.amount, true);
  const rpe = numberField(inputs, field, "RPE", value("rpe")?.amount);
  const rir = numberField(inputs, field, "RIR", value("rir")?.amount);
  const time = value("duration");
  const length = value("distance");
  const duration = durationFields(inputs, { add, field }, time);
  const distance = numberField(inputs, field, "Distance (" + (length?.unit ?? "m") + ")", length?.amount);
  // Put timed work first without hiding alternatives or changing saved draft order.
  const timed = Boolean(time || length || dimensions.some(d => d.metricCode === "duration" || d.metricCode === "distance"));
  if (timed) {
    inputs.prepend(duration.group, distance.parentElement);
    if (dimensions.length === 1 && dimensions[0].metricCode === "distance") inputs.prepend(distance.parentElement);
  } else if (dimensions[0]?.metricCode === "repetitions") inputs.prepend(reps.parentElement);
  const fields = [load, reps, rpe, rir, duration.seconds, distance, duration.hours, duration.minutes];
  const originalTime = [duration.hours, duration.minutes, duration.seconds].map(input => input.value);
  const read = () => {
    if (fields.some(input => !input.checkValidity())) {
      throw new Error("Enter whole reps and non-negative measurements.");
    }
    const unchanged = time && [duration.hours, duration.minutes, duration.seconds].every((input, i) => input.value === originalTime[i]);
    const recorded = unchanged ? time : duration.read();
    if (!reps.value && !recorded && !distance.value) {
      throw new Error("Enter reps, duration or distance for this set.");
    }
    // Preserve the engine's exact load when the rounded display value is untouched.
    const mass = load.value === "" ? undefined : weight && Number(load.value) === Number(amount)
      ? weight : (unit === "kg" ? kg : lb)(load.value);
    const extra = assisted && mass ? [{ code: "assistance", value: mass }] : [];
    if (recorded) extra.push({ code: "duration", value: recorded });
    if (distance.value) extra.push({
      code: "distance", value: { amount: distance.value, unit: length?.unit ?? "m" },
    });
    return measurements({
      reps: reps.value === "" ? undefined : Number(reps.value), load: assisted ? undefined : mass,
      rpe: rpe.value || undefined, rir: rir.value || undefined, metrics: extra,
    });
  };
  return { fields, read, timed, duration, timeUnit: time?.unit };
}

function repeatStep(control, step) {
  let active;
  let suppressClick = false;
  function begin(pointerId, key) {
    const events = new AbortController();
    const { signal } = events;
    active = true;
    let timer;
    function stop() {
      clearTimeout(timer);
      events.abort();
      active = false;
    }
    function cancel() {
      suppressClick = true;
      stop();
    }
    function repeat() {
      suppressClick = true;
      if (!control.isConnected || control.disabled || document.hidden || !step()) return stop();
      timer = setTimeout(repeat, 100);
    }
    window.addEventListener("blur", cancel, { signal });
    window.addEventListener("pagehide", cancel, { signal });
    document.addEventListener("visibilitychange", cancel, { signal });
    control.addEventListener("blur", cancel, { signal });
    if (key) {
      control.addEventListener("keyup", event => {
        if (event.key === key) stop();
      }, { signal });
      if (!step()) return stop();
    } else {
      suppressClick = false;
      control.setPointerCapture(pointerId);
      for (const type of ["pointerup", "pointercancel", "lostpointercapture"]) {
        control.addEventListener(type, event => {
          if (event.pointerId !== pointerId) return;
          if (type === "pointerup") stop();
          else cancel();
        }, { signal });
      }
      control.addEventListener("pointermove", event => {
        if (event.pointerId !== pointerId) return;
        const { left, right, top, bottom } = control.getBoundingClientRect();
        if (event.clientX < left || event.clientX > right ||
            event.clientY < top || event.clientY > bottom) cancel();
      }, { signal });
    }
    timer = setTimeout(repeat, 400);
  }
  control.onpointerdown = event => {
    if (event.isPrimary && event.button === 0 && !active) begin(event.pointerId);
  };
  control.oncontextmenu = event => {
    if (active || event.pointerType === "touch") event.preventDefault();
  };
  // Space can synthesize a click on keyup even after keydown was handled.
  control.onkeyup = event => {
    if (event.key === " " || event.key === "Enter") event.preventDefault();
  };
  control.onkeydown = event => {
    if (event.key !== " " && event.key !== "Enter") return;
    event.preventDefault();
    if (!event.repeat && !active) begin(null, event.key);
  };
  // Keep native activation for short taps and assistive technology.
  control.onclick = event => {
    if (event.detail === 0 || !suppressClick) step();
  };
}

function stepField(input, name, amount, add) {
  const label = input.parentElement;
  const wrapper = add(label.parentElement, "div", null, "step-field");
  label.before(wrapper);
  wrapper.append(label);
  for (const direction of [-1, 1]) {
    const control = add(wrapper, "button", direction < 0 ? "−" : "+", "secondary");
    control.type = "button";
    control.setAttribute("aria-label", (direction < 0 ? "Decrease " : "Increase ") + name);
    repeatStep(control, () => {
      if (!input.checkValidity()) return input.reportValidity();
      const current = Number(input.value);
      const max = name === "reps" ? 65_535 : Number.MAX_SAFE_INTEGER;
      const next = Number(Math.max(0, current + direction * amount).toFixed(6));
      if (next > max || next === current) return false;
      input.value = String(next);
      input.dispatchEvent(new Event("input", { bubbles: true }));
      return direction < 0 ? next > 0 : next < max;
    });
  }
}

function loadStep(ui, exerciseId) {
  const { athlete, catalog } = ui;
  const unit = athlete.config.unit ?? "lb";
  const item = workoutCatalog(athlete, catalog).find(item => item.id === exerciseId);
  const step = item && loadIncrement(athlete, item);
  if (!step) return unit === "kg" ? 2.5 : 5;
  return Number(step.amount) * (unit === step.unit ? 1 : unit === "kg" ? 0.45359237 : 1 / 0.45359237);
}

function setEditor(parent, ui, exercise, set, previous, seconds) {
  const { add, athlete, button, field, row, metrics } = ui;
  const state = athlete.training;
  const target = set.targetMetrics ?? [];
  const editing = !isOpen(set);
  const saved = state.draft?.setId === set.id ? state.draft : state.setDrafts?.[set.id];
  const defaults = saved?.prefill ?? (set.actualMetrics?.length ? set.actualMetrics : target.length ? target : previous ?? []);
  const index = exercise.sets.indexOf(set);
  add(parent, "strong", "Set " + (index + 1) + " · " + set.kind + (target.length ? " · Target " + metrics(target) : " · Unplanned"));
  if (!editing && !athlete.preview && !athlete.training.rotation && exercise.exerciseId === "bench" && athlete.config.method !== "double") {
    add(parent, "small", set.kind === "top"
      ? "Record load, reps and either RPE or reps in reserve (RIR) to inform your next bench target."
      : "Logging your heaviest bench set? Choose Top set under Edit exercise & sets and record your effort.");
  }
  const { fields, read, timed, duration, timeUnit } = measurementFields(parent, ui, defaults, exercise.exerciseId);
  const [load, reps, , , , distance] = fields;
  if (timed) {
    stepField(distance, "distance", 1, add);
  } else {
    stepField(load, "load", loadStep(ui, exercise.exerciseId), add);
    stepField(reps, "reps", 1, add);
  }
  const controls = row(parent);
  controls.classList.add("set-actions");
  const outcome = field(controls, "Outcome", logged(set) ? set.status : "completed",
    { completed: "Completed", partial: "Partial", failed: "Failed" });
  // Keep outcome in the original draft position for workouts saved before timed sets.
  const draftFields = [...fields.slice(0, 4), outcome, ...fields.slice(4)];
  if (state.draft && state.draft.setId !== set.id) {
    stopEffort(state);
    (state.setDrafts ??= {})[state.draft.setId] = state.draft;
    delete state.draft;
  }
  if (Object.hasOwn(state.setDrafts ?? {}, set.id)) {
    state.draft = state.setDrafts[set.id];
    delete state.setDrafts[set.id];
  }
  if (state.draft) {
    const { values } = state.draft;
    draftFields.forEach((input, i) => { input.value = values[i] ?? input.value; });
    // The previous editor kept one scalar in the default metric's unit.
    if (values.length === 7 && (!values[5] || /^\d{1,19}(?:\.\d{1,18})?$/.test(values[5]))) {
      duration.write(values[5] ? { amount: values[5], unit: timeUnit ?? "s" } : undefined);
    }
  }
  function saveDraft(event) {
    const draft = state.draft ??= { setId: set.id };
    draft.values = draftFields.map(el => el.value);
    if (event && duration.group.contains(event.target)) {
      draft.durationSource = "manual";
      delete draft.clockError;
    }
  }
  for (const input of draftFields) input.oninput = saveDraft;
  // Keep the primary logging controls within reach on short screens.
  if (!timed) controls.after(duration.group);
  if (!editing && timed) effortTimer(parent, ui, duration, saveDraft);
  const order = [...parent.querySelectorAll(".set-numbers input")];
  for (const [index, input] of order.entries()) {
    const next = order[index + 1];
    input.enterKeyHint = next ? "next" : "done";
    input.onkeydown = event => {
      if (event.key !== "Enter" || event.isComposing) return;
      event.preventDefault();
      if (next) next.focus();
      else input.blur();
    };
  }
  // A validation failure has no persistence side effects. Keep the draft in place.
  function readDraft() {
    try {
      if (state.draft?.effortStartedAt != null) throw new Error("Stop the set timer and review your duration first.");
      return read();
    } catch (error) {
      const alert = add(parent, "p", error.message);
      alert.role = "alert";
      controls.before(alert);
      alert.scrollIntoView({ block: "nearest" });
      return null;
    }
  }
  const key = { membershipId: exercise.id, setId: set.id };
  const moreHere = exercise.sets.some(s => s !== set && isOpen(s));
  const nextExercise = !moreHere && ui.active.workout.exercises.find(e => e.id !== exercise.id && e.sets.some(isOpen));
  const advance = () => {
    delete state.setId;
    delete state.draft;
    state.selected = nextExercise ? nextExercise.id : exercise.id;
  };
  button(controls, editing ? "Save correction" : "Record set", async () => {
    const actualMetrics = readDraft();
    if (!actualMetrics) return;
    const hasDuration = actualMetrics.some(metric => metric.code === "duration");
    if (!hasDuration && state.durationSources) delete state.durationSources[set.id];
    else if (hasDuration && (!editing || state.draft?.durationSource)) {
      (state.durationSources ??= {})[set.id] = state.draft?.durationSource ?? "manual";
    }
    const changes = editing ? [["reopenSet", key]] : [];
    changes.push(["completeSet", {
      ...key, actualMetrics, status: outcome.value, completedAt: set.recordedAt ?? now(athlete),
    }]);
    advance();
    if (!editing && seconds) state.restUntil = Date.now() + seconds * 1000;
    else if (!editing) delete state.restUntil;
    await edit(ui, changes);
    const heading = ui.root.querySelector(".training > h3");
    if (!heading) return;
    let message = "Correction saved.";
    if (!editing) {
      message = (ui.names[exercise.exerciseId] ?? exercise.exerciseId) + " · Set " + (index + 1) + " recorded.";
      if (nextExercise) message += " Next exercise · " + heading.getAttribute("aria-label");
      else if (!moreHere) message += " No sets left.";
    }
    const notice = add(heading, "small", "", "set-notice");
    notice.role = "status";
    // Guard the replacement button against the second tap of a double tap.
    const record = ui.root.querySelector(".training .set-actions .primary");
    if (record) {
      record.disabled = true;
      setTimeout(() => { record.disabled = false; }, 350);
    }
    requestAnimationFrame(() => { notice.textContent = message; });
  });
  if (!editing) {
    const plan = add(parent, "div", null, "set-target");
    button(plan, "Update this set’s target", () => {
      const targetMetrics = readDraft();
      if (!targetMetrics) return;
      return edit(ui, [["reviseSet", { ...key, kind: set.kind, targetMetrics, group: set.group }]]);
    }, "secondary");
    add(plan, "small", "Applies these numbers to this set only, for this workout. No result is recorded.");
  }
  if (!editing) button(controls, "Skip set", () => {
    advance();
    return edit(ui, [["skipSet", { ...key, at: now(athlete) }]]);
  }, "secondary");
  else button(controls, "Cancel edit", () => { delete state.setId; delete state.draft; return ui.save(); }, "secondary cancel-edit");
  // Preserve partial input and the exact source units, never the outcome or timer provenance.
  return setId => {
    const running = state.draft?.effortStartedAt != null;
    stopEffort(state);
    const values = running ? [...state.draft.values] : draftFields.map(input => input.value);
    values[4] = "completed";
    (state.setDrafts ??= {})[setId] = { setId, values, prefill: defaults };
  };
}

function currentExercise(parent, ui, exercise, heading) {
  const { athlete, metrics, names, add, button, save, row } = ui;
  const state = athlete.training;
  let prefill;
  const set = exercise.sets.find(s => s.id === state.setId) ?? exercise.sets.find(isOpen);
  const prior = athlete.entries.findLast(entry =>
    entry.completion?.exercises.some(e => e.exerciseId === exercise.exerciseId && e.sets.some(logged)));
  const last = prior?.completion.exercises.filter(e => e.exerciseId === exercise.exerciseId)
    .flatMap(e => e.sets.filter(logged));
  const sameKind = last?.filter(item => item.kind === set?.kind);
  const index = exercise.sets.slice(0, exercise.sets.indexOf(set)).filter(item => item.kind === set?.kind).length;
  const previous = sameKind?.[index] ?? sameKind?.at(-1) ?? last?.at(-1);
  const prescription = ui.active.workout.prescription?.find(p => p.membershipId === exercise.id);
  const original = prescription?.sets?.findIndex(s => s.setId === set?.id);
  const plan = athlete.preview?.result.recommendation.exercises.find(e => e.exerciseId === prescription?.exerciseId);
  const dynamic = state.dynamic?.[set?.id];
  const rest = dynamic?.restDuration ?? (prescription?.exerciseId === exercise.exerciseId ? plan?.sets[original]?.restDuration : undefined);
  const seconds = rest ? Math.ceil(Number(rest.amount) * (rest.unit === "min" ? 60 : 1))
    : athlete.config.rest ?? 90;
  const duration = timer(parent, ui, seconds);
  parent.append(heading);
  if (exercise.substitutedFrom) {
    add(parent, "p", "Swapped from " + names[exercise.substitutedFrom] + ". Check the target before recording.");
  }
  const reason = state.independent?.[exercise.id]?.reason;
  if (reason) add(parent, "small", reason);
  const rotationMember = state.rotation?.members?.some(m => m.membershipId === exercise.id);
  if (!prescription && !rotationMember && !reason && exercise.sets.length === 1 &&
      set && isOpen(set) && !set.targetMetrics?.length) {
    const offer = exerciseTargets(ui, exercise.exerciseId, exercise.id);
    add(parent, "small", offer.reason);
    if (offer.sets.length) {
      const first = offer.sets[0];
      const restHint = first.restDuration ? " · Rest " + first.restDuration.amount + " " + first.restDuration.unit : "";
      add(parent, "p", "Suggested · " + offer.sets.length + " × " + metrics(first.targetMetrics) + restHint);
      button(parent, "Apply suggested targets", () => {
        if ((state.draft?.setId === set.id || set.kind !== "working") && !confirm("Replace your draft and set type with suggested targets?")) return;
        if (state.draft?.setId === set.id) delete state.draft;
        const changes = setChanges(exercise.id, offer.sets, state, [set]);
        rememberProposal(state, exercise.id, offer);
        return edit(ui, changes);
      }, "secondary");
    }
  }
  if (previous) {
    const describe = item => metrics(item.actualMetrics) + (item.status === "completed" ? "" : " · " + item.status);
    const label = "Last time · " + describe(previous);
    if (last.length === 1) add(parent, "p", label);
    else {
      const history = ui.details(parent, label);
      for (const [i, item] of last.entries()) add(history, "p", (i + 1) + " · " + item.kind + " · " + describe(item));
    }
  }
  if (set) {
    const prescribed = dynamic ?? (prescription?.exerciseId === exercise.exerciseId ? prescription?.sets[original] : undefined);
    if (prescribed && metrics(prescribed.targetMetrics) !== metrics(set.targetMetrics)) {
      add(parent, "small", "Originally prescribed · " + metrics(prescribed.targetMetrics));
    }
    const recent = exercise.sets.findLast(item => logged(item) && item.kind === set.kind)?.actualMetrics ?? previous?.actualMetrics;
    prefill = setEditor(parent, ui, exercise, set, recent, duration);
  }
  const more = row(parent);
  button(more, "Add set", () => {
    state.selected = exercise.id;
    state.setId = id();
    if (prefill) prefill(state.setId);
    else {
      // Sets may have been logged out of display order.
      const last = exercise.sets.filter(logged).reduce((latest, item) =>
        !latest || Date.parse(item.recordedAt) >= Date.parse(latest.recordedAt) ? item : latest, null);
      if (last) (state.setDrafts ??= {})[state.setId] = {
        setId: state.setId, values: [], prefill: last.actualMetrics,
      };
    }
    return edit(ui, [["addSet", {
      membershipId: exercise.id, setId: state.setId, kind: "working", anchor: atEnd,
    }]]);
  }, "secondary");
  if (set) button(more, "Remove set", () => {
    if (logged(set) && !confirm("Delete set " + (exercise.sets.indexOf(set) + 1) +
        " and its recorded result (" + metrics(set.actualMetrics) + ") from this workout? This cannot be undone.")) return;
    delete state.setId;
    state.selected = exercise.id;
    return edit(ui, [["removeSet", { membershipId: exercise.id, setId: set.id }]]);
  }, "secondary destructive");
  addExercise(more, ui);
  const list = add(parent, "div", null, "set-list");
  for (const [i, item] of exercise.sets.entries()) {
    const result = isOpen(item) ? (item.targetMetrics?.length ? "Target " + metrics(item.targetMetrics) : "Unplanned") :
      item.status + " " + metrics(item.actualMetrics);
    const line = button(list, (i + 1) + " · " + result, async () => {
      stopEffort(state);
      state.setId = item.id;
      state.selected = exercise.id;
      await save();
      revealEditor();
    }, "secondary");
    line.setAttribute("aria-pressed", String(item === set));
    line.dataset.status = item.status;
    line.title = isOpen(item) ? "Select set" : "Correct set";
  }
  exerciseControls(parent, ui, exercise, set);
  if (set) {
    const help = ui.details(parent, "How to log a set");
    add(help, "p", "Check the numbers before recording. Enter reps, duration or distance. Leave unused fields blank.");
    add(help, "p", "RPE is how hard the set felt out of 10. RIR is how many more reps you could have done. For example, use RPE 8 or RIR 2 if you had two reps left.");
    add(help, "p", "Record set saves your result. Pause saves unfinished input without counting the set.");
  }
}

// Program methods compare loads in the configured unit. Convert only the
// evaluation copy so the history keeps exactly what the athlete entered.
export function forEvaluation(completion, tracked) {
  // Double progression can infer its baseline from the first working set.
  // Keep tracking edits in History, but compare actuals to the original plan.
  const copy = structuredClone(completion);
  for (const [index, exercise] of copy.exercises.entries()) {
    const member = tracked?.exercises[index];
    const plan = tracked?.prescription?.find(p =>
      p.membershipId === member?.id && p.exerciseId === exercise.exerciseId);
    const targets = new Map(plan?.sets.map(set => [set.setId, set.targetMetrics]));
    for (const set of exercise.sets) {
      const original = targets.get(set.id);
      if (original) set.targetMetrics = structuredClone(original);
      for (const metric of [...(set.actualMetrics ?? []), ...(set.targetMetrics ?? [])]) {
        if (metric.code === "load" && metric.value.unit === "kg") {
          metric.value = lb(Number((Number(metric.value.amount) / 0.45359237).toFixed(4)));
        }
      }
    }
  }
  return copy;
}

function finish(parent, ui) {
  const { athlete, add, field, metrics, names, button, active, save, call, catalog } = ui;
  const { preview } = athlete;
  const panel = add(parent, "article", null, "workout-summary");
  const recap = ui.details(panel, "Workout summary");
  for (const exercise of active.workout.exercises) {
    add(recap, "strong", names[exercise.exerciseId] ?? exercise.exerciseId);
    for (const set of exercise.sets) add(recap, "p", set.status + " · " + metrics(set.actualMetrics));
  }
  const list = parent.querySelector(".set-list");
  list?.before(panel);
  const { exercises, prescription } = active.workout;
  const adaptive = preview && !preview.context.intent.program.exercises.length;
  const swapped = exercises.some(e => e.substitutedFrom) || preview?.context.excludedIds?.length;
  const removed = preview && prescription.some(p => !exercises.some(e =>
    p.membershipId === e.id && p.exerciseId === e.exerciseId));
  const comparable = adaptive && !swapped && !removed &&
    exercises.some(e => e.exerciseId === "bench" && e.sets.some(logged));
  let stimulus, interrupted;
  if (comparable) {
    const feedback = ui.details(panel, "Optional chest training feedback");
    add(feedback, "p", "How much did you feel your chest working? This helps choose how many sets to suggest next time. Your recorded sets determine your bench result.");
    stimulus = field(feedback, "Chest effort", "", {
      "": "Unreported", low: "Very little", moderate: "Moderately", high: "A lot",
    });
    const label = add(feedback, "label", "An interruption affected my workout");
    interrupted = add(label, "input");
    interrupted.type = "checkbox";
    add(feedback, "p", "If checked, your sets still count but this workout won’t be used to judge bench performance for chest volume.");
  }
  if (athlete.training.rotation) add(panel, "p", "Finish to save your sets and review the next rotation workout on Program.");
  else if (!preview && athlete.planning) add(panel, "p", "Compatible sets can inform future targets. This workout goes into history without advancing your program.");
  if (preview && active.workout.exercises.some(e => !active.workout.prescription.some(p =>
    p.membershipId === e.id && p.exerciseId === e.exerciseId))) {
    add(panel, "p", "Added and swapped exercises count toward your history. Only the original lifts can update their program targets.");
  }
  button(panel, preview ? "Finish & review" : "Finish workout", async () => {
    const completion = await active.complete();
    const recorded = {
      completion, tracked: active.workout, extras: athlete.training.extras,
      durationSources: athlete.training.durationSources,
      dynamic: athlete.training.dynamic, independent: athlete.training.independent,
      templateName: athlete.training.templateName, rotation: athlete.training.rotation,
      stimulus: stimulus?.value, performance: "unknown",
      attribution: swapped ? "substituted" : interrupted?.checked ? "interrupted" : comparable ? "comparable" : "unknown",
      ...(comparable && { performanceSource: "bench" }),
    };
    if (preview) {
      const { context: { intent }, result } = preview;
      let evaluation, evaluationError;
      try {
        const matching = prescribedCompletion(forEvaluation(completion, active.workout), active.workout);
        if (matching.exercises.length) evaluation = call("evaluateProgram", {
          schemaVersion: 1, asOf: completion.completedAt, catalog: workoutCatalog(athlete, catalog),
          recommendation: result.recommendation, completedWorkout: matching,
        });
      } catch (error) {
        // An evaluation failure must not invalidate a successfully tracked workout.
        evaluationError = error.message;
      }
      const proposal = proposeProgramAdvancement({ ...athlete.planning, intent, status: "completed" });
      athlete.pending = { ...recorded, intent, proposal, evaluation, evaluationError };
    } else {
      const rotation = recorded.rotation;
      if (rotation) {
        try {
          const matching = prescribedCompletion(completion, { ...active.workout, prescription: rotation.members });
          const actual = structuredClone(matching);
          for (const exercise of actual.exercises) for (const set of exercise.sets) {
            for (const metric of set.actualMetrics) {
              if (metric.code === "load" && metric.value.unit === "lb") {
                metric.value = kg(Number((Number(metric.value.amount) * 0.45359237).toFixed(3)));
              }
            }
          }
          if (actual.exercises.length) rotation.evaluation = call("evaluateProgram", {
            schemaVersion: 1, asOf: completion.completedAt, catalog: rotation.catalog,
            recommendation: rotation.prescription, completedWorkout: actual,
          });
        } catch (error) {
          rotation.evaluationError = error.message;
        }
      }
      athlete.entries.push({
        ...recorded, repeatedFrom: athlete.training.repeatedFrom,
        prescription: athlete.training.suggestion?.recommendation ?? recorded.rotation?.prescription,
        metadata: athlete.training.suggestion?.metadata,
        explanations: athlete.training.suggestion?.explanations,
        cycle: athlete.cycle, date: completion.completedAt, phase: "unplanned", manual: true,
      });
    }
    await releaseScreen();
    delete athlete.training;
    delete athlete.workoutId;
    await save();
    if (recorded.rotation) location.hash = "program";
  });
}

function workoutClock(header, { add, athlete }, workout) {
  const display = add(header, "strong", null, "workout-clock");
  display.role = "timer";
  const { timing, status, startedAt, completedAt } = workout;
  const format = ms => formatDuration({ amount: String(Math.floor(ms / 1000)), unit: "s" });
  let tick;
  function update() {
    clearTimeout(tick);
    if (!display.isConnected) return;
    const elapsed = Date.parse(completedAt ?? now(athlete)) - Date.parse(startedAt);
    const delta = elapsed - (timing?.elapsedMs ?? 0);
    const active = timing && timing.activeMs + (status === "active" ? delta : 0);
    const text = delta < 0 ? "Check device clock · time unavailable"
      : "Active " + (timing ? format(active) : "unavailable") + " · Elapsed " + format(elapsed);
    if (display.textContent !== text) display.textContent = text;
    if (!completedAt && !document.hidden) tick = setTimeout(update, 500);
  }
  display.addEventListener("refresh", update);
  update();
}

export function track(ui) {
  const { parent, athlete, active, add, button, row, names, save } = ui;
  const { workout } = active;
  const state = athlete.training ??= {};
  const panel = add(parent, "div", null, "training");
  const sets = workout.exercises.flatMap(e => e.sets);
  const remaining = sets.filter(isOpen).length;
  const header = row(panel);
  add(header, "strong", setCount(sets.filter(logged).length) + " logged · " + setCount(remaining) + " left");
  workoutClock(header, ui, workout);
  const focusExercise = () => requestAnimationFrame(() => ui.root.querySelector(".training > h3 select")?.focus());
  const paused = workout.status === "paused";
  button(header, paused ? "Resume workout" : "Pause", async () => {
    if (paused) await active.resume();
    else { stopEffort(state); await active.pause(); await releaseScreen(); }
    await save();
    if (paused) focusExercise();
  }, paused ? "primary" : "secondary");
  if (!paused) {
    const exercise = workout.exercises.find(e => e.id === state.selected)
      ?? workout.exercises.find(e => e.sets.some(isOpen)) ?? workout.exercises.at(-1);
    if (exercise) {
      const choices = Object.fromEntries(workout.exercises.map((e, index) => [
        e.id, (index + 1) + " · " + (names[e.exerciseId] ?? e.exerciseId) +
          " · " + setCount(e.sets.filter(isOpen).length) + " left",
      ]));
      const heading = add(panel, "h3");
      heading.setAttribute("aria-label", names[exercise.exerciseId] ?? exercise.exerciseId);
      const selector = add(heading, "select");
      selector.setAttribute("aria-label", "Current exercise");
      for (const [id, name] of Object.entries(choices)) add(selector, "option", name).value = id;
      selector.value = exercise.id;
      selector.onchange = () => ui.run(async () => {
        stopEffort(state);
        state.selected = selector.value;
        delete state.setId;
        await save();
        focusExercise();
      });
      currentExercise(panel, ui, exercise, heading);
    } else addExercise(panel, ui);
    if (remaining && sets.some(logged)) button(panel, "Skip all remaining sets", () => {
      if (!confirm("Skip all " + remaining + " open sets and review your workout?")) return;
      delete state.draft;
      delete state.setId;
      return edit(ui, workout.exercises.flatMap(e => e.sets.filter(isOpen).map(s =>
        ["skipSet", { membershipId: e.id, setId: s.id, at: now(athlete) }])));
    }, "secondary");

    if (!remaining && sets.some(logged)) finish(panel, ui);
    else if (!remaining && sets.length) add(panel, "p", "Log at least one set or abandon this workout.");
  }
  const tools = row(panel);
  tools.classList.add("workout-tools");
  if (!paused) screenControl(tools, ui);
  button(tools, "Abandon workout", async () => {
    if (!confirm("Discard all sets in this workout? Your program will not advance.")) return;
    await active.abandon();
    await releaseScreen();
    delete athlete.training;
    delete athlete.workoutId;
    delete athlete.preview;
    await save();
  }, "secondary");
}
