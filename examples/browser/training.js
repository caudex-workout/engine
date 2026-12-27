import { kg, lb, metrics as measurements, proposeProgramAdvancement } from "@caudex-workout/engine";
import { project, records, search } from "@caudex-workout/exercise-catalog";

export const exerciseNames = Object.fromEntries(records.map(item => [item.id, item.name]));
export const workoutCatalog = (athlete, catalog) => [...catalog, ...(athlete.training?.extras ?? [])];

const id = () => crypto.randomUUID();
const now = athlete => new Date(Date.now() + (athlete.offset ?? 0)).toISOString();
const metadata = athlete => ({ commandId: id(), occurredAt: now(athlete) });
const atEnd = { end: {} };
const isOpen = set => set.status === "open";
const logged = set => !isOpen(set) && set.status !== "skipped";

export async function startManual({ athlete, catalog, engine, persistence, save }) {
  const scope = { hostScopeKey: athlete.id, athleteId: athlete.id };
  const workoutId = id();
  const result = engine.applyTrackingCommand({
    schemaVersion: 1,
    snapshot: {
      workouts: [],
      exerciseCatalog: catalog.map(({ id }) => ({ exerciseId: id, availability: "active" })),
    },
    command: { startWorkout: { scope, workoutId, metadata: metadata(athlete), startedAt: now(athlete) } },
  });
  if (result.outcome.rejected) throw new Error(result.outcome.rejected.issues[0].message);
  await persistence.saveActiveWorkout({ hostScopeKey: athlete.id, workoutId, snapshot: result.snapshot }, null);
  athlete.workoutId = workoutId;
  await save();
}

// Use one atomic edit for corrections so a failed replacement never loses the previous set.
async function edit({ athlete, active, engine, persistence, save }, changes) {
  const { scope, id: workoutId, revision } = active.workout;
  const snapshot = structuredClone(active.snapshot);
  for (const extra of athlete.training.extras ?? []) {
    if (!snapshot.exerciseCatalog.some(e => e.exerciseId === extra.id)) {
      snapshot.exerciseCatalog.push({ exerciseId: extra.id, availability: "active" });
    }
  }
  const commands = changes.map(([command, input], index) => ({
    [command]: {
      scope, workoutId, expectedRevision: revision + index, metadata: metadata(athlete), ...input,
    },
  }));
  const result = engine.applyTrackingBatch({ schemaVersion: 1, snapshot, commands });
  if (!result.applied) {
    const rejected = result.outcomes.find(o => o.rejected)?.rejected;
    throw new Error(rejected?.issues[0]?.message ?? result.issues?.[0]?.message ?? "Could not edit this set.");
  }
  await persistence.saveActiveWorkout({
    hostScopeKey: athlete.id, workoutId, snapshot: result.snapshot,
  }, revision);
  await save();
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

function timer(parent, { athlete, add, button, save }, seconds) {
  const state = athlete.training;
  const panel = add(parent, "div", null, "rest-clock");
  const display = add(panel, "strong");
  const update = () => {
    if (!panel.isConnected) return;
    if (!state.restUntil) {
      display.textContent = "Rest · " + elapsed(seconds);
      return;
    }
    const left = Math.ceil((state.restUntil - Date.now()) / 1000);
    display.textContent = left > 0 ? "Rest · " + elapsed(left) : "Rest over";
    if (left > 0) setTimeout(update, 500);
    else if (Date.now() - state.restUntil < 500 && !document.hidden) navigator.vibrate?.(150);
  };
  update();
  function adjust(delta) {
    return () => {
      state.restUntil = Math.max(Date.now(), state.restUntil || 0) + delta * 1000;
      return save();
    };
  }
  if (state.restUntil) {
    button(panel, "−15s", adjust(-15), "secondary");
    button(panel, "+15s", adjust(15), "secondary");
    button(panel, "Skip rest", () => { delete state.restUntil; return save(); }, "secondary");
  } else button(panel, "Start rest", adjust(seconds), "secondary");
}

function picker(parent, ui, omit) {
  const { field, add, catalog } = ui;
  const query = field(parent, "Search exercises", "");
  query.type = "search";
  const choice = field(parent, omit ? "Replacement" : "Exercise to add", "", {});
  query.oninput = () => {
    choice.replaceChildren();
    const text = query.value.trim().toLowerCase();
    const matches = catalog.filter(item => item.name.toLowerCase().includes(text));
    for (const item of [...matches, ...search({ text })]) {
      if (item.id !== omit) add(choice, "option", item.name).value = item.id;
    }
  };
  query.oninput();
  return () => {
    const exerciseId = choice.value;
    if (!exerciseId) throw new Error("Search for an exercise and choose a match.");
    if (!workoutCatalog(ui.athlete, catalog).some(e => e.id === exerciseId)) {
      const { id, name, equipmentIds, movementTags, muscleContributions } =
        project(records.find(e => e.id === exerciseId));
      (ui.athlete.training.extras ??= []).push({ id, name, equipmentIds, movementTags, muscleContributions });
    }
    return exerciseId;
  };
}

function addExercise(parent, ui) {
  const { details, athlete, active, button } = ui;
  const panel = details(parent, "Add exercise");
  panel.open = !active.workout.exercises.length;
  const choose = picker(panel, ui);
  button(panel, "Add exercise", () => {
    const membershipId = id();
    athlete.training.selected = membershipId;
    return edit(ui, [
      ["addExercise", { membershipId, exerciseId: choose(), anchor: atEnd }],
      ["addSet", { membershipId, setId: id(), kind: "working", anchor: atEnd }],
    ]);
  });
}

function exerciseControls(parent, ui, exercise, set) {
  const { athlete, active, add, button, details, row } = ui;
  const membershipId = exercise.id;
  const panel = details(parent, "Edit exercise & sets");
  const changes = row(panel);
  const index = active.workout.exercises.indexOf(exercise);
  if (index > 0) button(changes, "Move exercise up", () => edit(ui, [
    ["reorderExercise", { membershipId, anchor: { before: active.workout.exercises[index - 1].id } }],
  ]), "secondary");
  if (exercise.sets.some(isOpen)) button(changes, "Skip remaining sets", () => {
    delete athlete.training.selected;
    return edit(ui, exercise.sets.filter(isOpen).map(s =>
      ["skipSet", { membershipId, setId: s.id, at: now(athlete) }]));
  }, "secondary");
  button(changes, "Remove exercise", () => {
    if (!confirm("Remove this exercise and all its recorded sets?")) return;
    delete athlete.training.selected;
    return edit(ui, [["removeExercise", { membershipId }]]);
  }, "secondary");
  if (set) {
    const key = { membershipId, setId: set.id };
    const order = row(panel);
    const position = exercise.sets.indexOf(set);
    if (position > 0) button(order, "Move set up", () => edit(ui, [
      ["reorderSet", { ...key, anchor: { before: exercise.sets[position - 1].id } }],
    ]), "secondary");
    button(order, "Remove set", () => {
      if (!isOpen(set) && !confirm("Remove this recorded set?")) return;
      return edit(ui, [["removeSet", key]]);
    }, "secondary");
  }
  if (exercise.sets.every(isOpen)) {
    const choose = picker(panel, ui, exercise.exerciseId);
    add(panel, "p", "A swap keeps the original targets. Check the load before recording.");
    button(panel, "Swap exercise", () => {
      delete athlete.training.draft;
      return edit(ui, [["swapExercise", { membershipId, exerciseId: choose() }]]);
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

function setEditor(parent, ui, exercise, set, previous, seconds) {
  const { add, athlete, button, field, row, metrics } = ui;
  const state = athlete.training;
  const target = set.targetMetrics ?? [];
  const editing = !isOpen(set);
  const defaults = set.actualMetrics?.length ? set.actualMetrics : target.length ? target : previous ?? [];
  const value = code => defaults.find(m => m.code === code)?.value;
  const unit = athlete.config.unit ?? "lb";
  const weight = value("load");
  const amount = weight && weight.unit !== unit
    ? Number((Number(weight.amount) * (unit === "kg" ? 0.45359237 : 1 / 0.45359237)).toFixed(2))
    : weight?.amount;
  const index = exercise.sets.indexOf(set);
  add(parent, "strong", "Set " + (index + 1) + (target.length ? " · Target " + metrics(target) : " · Unplanned"));
  const inputs = add(parent, "div", null, "set-numbers");
  const load = numberField(inputs, field, "Load (" + unit + ")", amount);
  const reps = numberField(inputs, field, "Reps", value("repetitions")?.amount, true);
  const rpe = numberField(inputs, field, "RPE", value("rpe")?.amount);
  const rir = numberField(inputs, field, "RIR", value("rir")?.amount);
  const controls = row(parent);
  controls.classList.add("set-actions");
  const outcome = field(controls, "Outcome", logged(set) ? set.status : "completed",
    { completed: "Completed", partial: "Partial", failed: "Failed" });
  const fields = [load, reps, rpe, rir, outcome];
  if (state.draft?.setId === set.id) {
    fields.forEach((input, i) => { input.value = state.draft.values[i]; });
  }
  for (const input of fields) input.oninput = () => {
    // Timer changes and pausing also save and redraw the workout.
    state.draft = { setId: set.id, values: fields.map(el => el.value) };
  };
  const key = { membershipId: exercise.id, setId: set.id };
  const advance = () => {
    delete state.setId;
    delete state.draft;
    if (!exercise.sets.some(s => s !== set && isOpen(s))) delete state.selected;
  };
  button(controls, editing ? "Save correction" : "Record set", () => {
    if (!reps.value || [load, reps, rpe, rir].some(input => !input.checkValidity())) {
      throw new Error("Enter whole reps and non-negative measurements.");
    }
    // Preserve the engine's exact load when the rounded display value is untouched.
    const mass = load.value === "" ? undefined : weight && Number(load.value) === Number(amount)
      ? weight : (unit === "kg" ? kg : lb)(load.value);
    const actualMetrics = measurements({
      reps: Number(reps.value), load: mass, rpe: rpe.value || undefined, rir: rir.value || undefined,
    });
    const changes = editing ? [["reopenSet", key]] : [];
    changes.push(["completeSet", {
      ...key, actualMetrics, status: outcome.value, completedAt: set.recordedAt ?? now(athlete),
    }]);
    advance();
    if (!editing) state.restUntil = Date.now() + seconds * 1000;
    return edit(ui, changes);
  });
  if (!editing) button(controls, "Skip set", () => {
    advance();
    return edit(ui, [["skipSet", { ...key, at: now(athlete) }]]);
  }, "secondary");
  else button(controls, "Cancel edit", () => { delete state.setId; delete state.draft; return ui.save(); }, "secondary");
}

function currentExercise(parent, ui, exercise) {
  const { athlete, metrics, names, add, button, save, row } = ui;
  const state = athlete.training;
  const title = names[exercise.exerciseId] ?? exercise.exerciseId;
  const set = exercise.sets.find(s => s.id === state.setId) ?? exercise.sets.find(isOpen);
  const prior = athlete.entries.findLast(entry =>
    entry.completion?.exercises.some(e => e.exerciseId === exercise.exerciseId && e.sets.some(logged)));
  const last = prior?.completion.exercises.find(e => e.exerciseId === exercise.exerciseId)?.sets.filter(logged);
  const index = exercise.sets.indexOf(set);
  const previous = last?.[index] ?? last?.at(-1);
  const prescription = ui.active.workout.prescription?.find(p => p.membershipId === exercise.id);
  const original = prescription?.sets?.findIndex(s => s.setId === set?.id);
  const plan = athlete.preview?.result.recommendation.exercises.find(e => e.exerciseId === exercise.exerciseId);
  const rest = plan?.sets[original]?.restDuration;
  const seconds = rest ? Math.ceil(Number(rest.amount) * (rest.unit === "min" ? 60 : 1))
    : athlete.config.rest ?? 90;
  timer(parent, ui, seconds);
  add(parent, "h3", title);
  if (exercise.substitutedFrom) {
    add(parent, "p", "Swapped from " + names[exercise.substitutedFrom] + ". Original targets retained.");
  }
  if (previous) add(parent, "p", "Last time · " + metrics(previous.actualMetrics));
  if (set) {
    const recent = exercise.sets.findLast(logged)?.actualMetrics ?? previous?.actualMetrics;
    setEditor(parent, ui, exercise, set, recent, seconds);
  }
  const list = add(parent, "div", null, "set-list");
  for (const [i, item] of exercise.sets.entries()) {
    const result = isOpen(item) ? (item.targetMetrics?.length ? "Target " + metrics(item.targetMetrics) : "Unplanned") :
      item.status + " " + metrics(item.actualMetrics);
    const line = button(list, (i + 1) + " · " + result, () => {
      state.setId = item.id;
      state.selected = exercise.id;
      return save();
    }, "secondary");
    line.setAttribute("aria-pressed", String(item === set));
    line.dataset.status = item.status;
    line.title = isOpen(item) ? "Select set" : "Correct set";
  }
  button(row(parent), "Add set", () => {
    state.selected = exercise.id;
    state.setId = id();
    return edit(ui, [["addSet", {
      membershipId: exercise.id, setId: state.setId, kind: "working", anchor: atEnd,
    }]]);
  }, "secondary");
  exerciseControls(parent, ui, exercise, set);
}

// Program methods compare loads in the configured unit. Convert only the
// evaluation copy so the history keeps exactly what the athlete entered.
function forEvaluation(completion) {
  const copy = structuredClone(completion);
  for (const exercise of copy.exercises) {
    for (const set of exercise.sets) {
      for (const metric of set.actualMetrics) {
        if (metric.code === "load" && metric.value.unit === "kg") {
          metric.value = lb(Number((Number(metric.value.amount) / 0.45359237).toFixed(4)));
        }
      }
    }
  }
  return copy;
}

function finish(parent, ui) {
  const { athlete, add, field, metrics, names, button, row, active, save, call, catalog } = ui;
  const { preview } = athlete;
  const panel = add(parent, "article");
  add(panel, "h3", "Workout summary");
  for (const exercise of active.workout.exercises) {
    add(panel, "strong", names[exercise.exerciseId] ?? exercise.exerciseId);
    for (const set of exercise.sets) add(panel, "p", set.status + " · " + metrics(set.actualMetrics));
  }
  const fields = row(panel);
  const stimulus = preview?.context.intent.roleId === "upper" &&
    field(fields, "Chest stimulus", "", { "": "Unreported", low: "Low", moderate: "Moderate", high: "High" });
  const performance = preview && field(fields, "Performance", "unknown", {
    unknown: "Unreported", met: "Met", exceeded: "Exceeded", missed: "Missed", declined: "Declined",
  });
  const swapped = active.workout.exercises.some(e => e.substitutedFrom) || preview?.context.excludedIds;
  const attribution = preview && field(fields, "Conditions", swapped ? "substituted" : "comparable",
    { comparable: "Comparable", interrupted: "Interrupted", substituted: "Substituted", unknown: "Unknown" });
  if (!preview) add(panel, "p", "This extra workout goes into history without advancing your program.");
  button(panel, preview ? "Finish & review" : "Finish workout", async () => {
    const completion = await active.complete();
    const extras = athlete.training.extras;
    if (preview) {
      const { context: { intent }, result } = preview;
      const evaluation = call("evaluateProgram", {
        schemaVersion: 1, asOf: completion.completedAt, catalog: workoutCatalog(athlete, catalog),
        recommendation: result.recommendation, completedWorkout: forEvaluation(completion),
      });
      const proposal = proposeProgramAdvancement({ ...athlete.planning, intent, status: "completed" });
      athlete.pending = {
        intent, proposal, evaluation, completion, extras, stimulus: stimulus?.value,
        performance: performance.value, attribution: attribution.value,
      };
    } else {
      athlete.entries.push({
        completion, extras, cycle: athlete.cycle, date: completion.completedAt, phase: "unplanned", manual: true,
      });
    }
    await releaseScreen();
    delete athlete.training;
    delete athlete.workoutId;
    await save();
  });
}

export function track(ui) {
  const { parent, athlete, active, add, button, field, row, names, save } = ui;
  const { workout } = active;
  const state = athlete.training ??= {};
  const panel = add(parent, "div", null, "training");
  const sets = workout.exercises.flatMap(e => e.sets);
  const remaining = sets.filter(isOpen).length;
  const header = row(panel);
  add(header, "strong", sets.filter(logged).length + " logged · " + remaining + " left");
  const paused = workout.status === "paused";
  button(header, paused ? "Resume workout" : "Pause", async () => {
    if (paused) await active.resume();
    else { await active.pause(); await releaseScreen(); }
    await save();
  }, paused ? "primary" : "secondary");
  if (!paused) {
    const exercise = workout.exercises.find(e => e.id === state.selected)
      ?? workout.exercises.find(e => e.sets.some(isOpen)) ?? workout.exercises.at(-1);
    if (exercise) {
      const choices = Object.fromEntries(workout.exercises.map((e, index) => [
        e.id, (index + 1) + " · " + (names[e.exerciseId] ?? e.exerciseId) +
          " · " + e.sets.filter(isOpen).length + " left",
      ]));
      const selector = field(panel, "Current exercise", exercise.id, choices);
      selector.onchange = () => ui.run(() => {
        state.selected = selector.value;
        delete state.setId;
        return save();
      });
      currentExercise(panel, ui, exercise);
    }
    addExercise(panel, ui);
    screenControl(panel, ui);
    if (!remaining && sets.some(logged)) finish(panel, ui);
    else if (!remaining && sets.length) add(panel, "p", "Log at least one set or abandon this workout.");
  }
  button(panel, "Abandon workout", async () => {
    if (!confirm("Discard all sets in this workout? Your program will not advance.")) return;
    await active.abandon();
    await releaseScreen();
    delete athlete.training;
    delete athlete.workoutId;
    delete athlete.preview;
    await save();
  }, "secondary");
}
