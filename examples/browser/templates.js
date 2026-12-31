import { convert, moveButton } from "./views.js";
import { durationFields } from "./duration.js";
import { picker } from "./picker.js";
import { activeCollection } from "./collections.js";
import { kg, lb, metrics, minutes, reps as repetitions, rir, rpe, seconds } from "@caudex-workout/engine";

// Store the public WorkoutTemplateDocument directly. The engine creates
// workout, membership and set IDs only when the athlete starts a copy.
const validText = value => typeof value === "string" && value.length <= 200 && value.trim() &&
  new TextEncoder().encode(value).length <= 200;
const setCount = template => template.exercises.reduce((n, exercise) => n + exercise.sets.length, 0);

function distance(amount) {
  // The SDK has no meters helper. Reuse the same non-negative decimal bounds.
  return { amount: seconds(amount).amount, unit: "m" };
}

function validSet({ kind, targetMetrics }) {
  if (!validText(kind) || !Array.isArray(targetMetrics) || targetMetrics.length > 6) return false;
  const codes = new Set();
  for (const { code, value } of targetMetrics) {
    if (codes.has(code) || typeof value.amount !== "string") return false;
    codes.add(code);
    // Use the same public measurement validation as the editor on restore.
    if (code === "duration" && value.unit === "s") seconds(value.amount);
    else if (code === "duration" && value.unit === "min") minutes(value.amount);
    else if (code === "distance" && value.unit === "m") distance(value.amount);
    else if (code === "rpe" && value.unit === "rpe") rpe(value.amount);
    else if (code === "rir" && value.unit === "rir") rir(value.amount);
    else if (code === "load" && value.unit === "kg") kg(value.amount);
    else if (code === "load" && value.unit === "lb") lb(value.amount);
    else if (code === "repetitions" && value.unit === "count") {
      if (repetitions(Number(value.amount)).value.amount !== value.amount) return false;
    } else return false;
  }
  return true;
}

export function validateTemplates(athlete) {
  if (athlete.templates === undefined) return true;
  const ids = new Set();
  return Array.isArray(athlete.templates) && athlete.templates.every(template => {
    if (template.schemaVersion !== 1 || !validText(template.id) || ids.has(template.id) ||
        !validText(template.displayName) || !Number.isSafeInteger(template.revision) || template.revision < 1 ||
        !Array.isArray(template.exercises) || template.exercises.length > 128) return false;
    ids.add(template.id);
    return template.exercises.every(exercise => validText(exercise.exerciseId) &&
      (!exercise.exerciseId.startsWith("custom:") || athlete.customExercises?.some(e => e.id === exercise.exerciseId)) &&
      Array.isArray(exercise.sets) && exercise.sets.length > 0 && exercise.sets.length <= 256 &&
      exercise.sets.every(validSet)) && setCount(template) <= 256;
  });
}

function revise(template) {
  if (!Number.isSafeInteger(template.revision + 1)) {
    throw new Error("Duplicate this template before editing. Its revision limit has been reached.");
  }
  template.revision++;
}

function rename(athlete, template, name) {
  const displayName = name.trim();
  if (!validText(displayName)) throw new Error("Enter a template name up to 200 bytes long.");
  if (athlete.templates.some(item => item !== template && item.displayName.toLowerCase() === displayName.toLowerCase())) {
    throw new Error("That template name is already in use.");
  }
  template.displayName = displayName;
}

function create(athlete, name, exercises = []) {
  const template = { schemaVersion: 1, id: crypto.randomUUID(), revision: 1, exercises };
  athlete.templates ??= [];
  rename(athlete, template, name);
  if (!validateTemplates({ customExercises: athlete.customExercises, templates: [template] })) {
    throw new Error("Check the workout’s exercises and targets. A template allows 128 exercises and 256 sets.");
  }
  athlete.templates.push(template);
  return template;
}

function setsFor(template, count, targetMetrics, replacing = 0, kind = "working") {
  if (!Number.isInteger(count) || count < 1 || setCount(template) - replacing + count > 256) {
    throw new Error("Use whole sets, with at least one per exercise and at most 256 per template.");
  }
  return Array.from({ length: count }, () => ({ kind, targetMetrics: structuredClone(targetMetrics) }));
}

function countField(parent, ui, value) {
  const input = ui.field(parent, "Sets", value);
  input.min = "1";
  input.max = "256";
  input.step = "1";
  input.inputMode = "numeric";
  return input;
}

function appendExercise(template, exerciseId, count) {
  if (template.exercises.length >= 128) throw new Error("A template can contain up to 128 exercises.");
  template.exercises.push({ exerciseId, sets: setsFor(template, count, []) });
}

export function addToTemplate(panel, item, ui, athlete) {
  if (!athlete) return;
  const { button, details, field, row, save } = ui;
  const section = details(panel, "Add to template");
  const choices = athlete.templates ?? [];
  const template = field(section, "Template", choices[0]?.id ?? "", {
    ...Object.fromEntries(choices.map(t => [t.id, t.displayName])), "": "New template",
  });
  const name = field(section, "New template name", "");
  template.onchange = () => { name.parentElement.hidden = Boolean(template.value); };
  template.onchange();
  const controls = row(section);
  const sets = countField(controls, ui, 1);
  button(controls, "Add to template", async () => {
    const existing = choices.find(t => t.id === template.value);
    const target = existing ?? create(athlete, name.value);
    appendExercise(target, item.id, Number(sets.value));
    if (existing) revise(target);
    await save();
    savedMessage(ui, item.name + " added to " + target.displayName);
  }, "secondary");
}

function savedMessage(ui, text) {
  const message = ui.add(ui.root, "p", text + ". ");
  message.role = "status";
  ui.add(message, "a", "View templates").href = "#templates";
  ui.root.prepend(message);
  message.scrollIntoView({ block: "nearest" });
}

export function templateFromWorkout(panel, athlete, entry, ui) {
  const section = ui.details(panel, "Create template from workout");
  ui.add(section, "p", "Logged results become targets. Skipped sets keep their planned targets.");
  const name = ui.field(section, "New template name", "");
  ui.button(section, "Save as template", async () => {
    const exercises = entry.completion.exercises.filter(e => e.sets.length).map(exercise => ({
      exerciseId: exercise.exerciseId,
      sets: exercise.sets.map(set => ({
        kind: set.kind ?? "working",
        targetMetrics: structuredClone(set.actualMetrics?.length ? set.actualMetrics : set.targetMetrics ?? []),
      })),
    }));
    if (!exercises.length) throw new Error("This workout has no sets to copy.");
    const template = create(athlete, name.value, exercises);
    await ui.save();
    savedMessage(ui, "Created " + template.displayName);
  }, "secondary");
}

function targetEditor(editor, ui, athlete, set) {
  const inputs = ui.row(editor);
  const amount = code => set.targetMetrics.find(m => m.code === code)?.value;
  const unit = athlete.config.unit ?? "lb";
  const originalLoad = amount("load");
  const shownLoad = originalLoad && convert(originalLoad, unit);
  const kind = ui.field(inputs, "Set type", set.kind, {
    [set.kind]: set.kind, warmup: "Warm-up", working: "Working", top: "Top set", backoff: "Backoff",
  });
  function target(label, code) {
    const value = code === "load" ? shownLoad : amount(code)?.amount;
    const input = ui.field(inputs, label, value ?? "");
    input.type = "number";
    input.min = "0";
    input.step = code === "repetitions" ? "1" : "any";
    input.inputMode = code === "repetitions" ? "numeric" : "decimal";
    return input;
  }
  const load = target("Target load (" + unit + ")", "load");
  const reps = target("Target reps", "repetitions");
  const time = durationFields(inputs, ui, amount("duration"), "Target duration");
  const timeInputs = [time.hours, time.minutes, time.seconds];
  const initialTime = timeInputs.map(input => input.value);
  const meters = target("Target distance (m)", "distance");
  const effort = target("Target RPE", "rpe");
  const reserve = target("Target RIR", "rir");
  return () => {
    const fields = [load, reps, ...timeInputs, meters, effort, reserve];
    if (fields.some(input => !input.checkValidity())) throw new Error("Check the target measurements.");
    const extra = [];
    const duration = timeInputs.every((input, i) => input.value === initialTime[i])
      ? amount("duration") : time.read();
    if (duration) extra.push({ code: "duration", value: duration });
    if (meters.value) extra.push({ code: "distance", value: distance(meters.value) });
    const targetMetrics = fields.some(input => input.value) ? metrics({
      load: !load.value ? undefined : +load.value === shownLoad ? originalLoad : (unit === "kg" ? kg : lb)(load.value),
      reps: reps.value ? Number(reps.value) : undefined,
      rpe: effort.value || undefined, rir: reserve.value || undefined, metrics: extra,
    }) : [];
    return { kind: kind.value, targetMetrics };
  };
}

function exercisePicker(parent, ui, athlete, template, exercise) {
  const label = exercise ? "Swap exercise" : "Add exercise";
  const panel = ui.details(parent, label);
  const body = ui.add(panel, "div");
  // Only build the catalog for an open picker. Closing discards the draft.
  panel.ontoggle = () => {
    body.replaceChildren();
    if (!panel.open) return;
    const choose = picker(body, {
      ...ui, athlete, equipmentIds: activeCollection(athlete).available,
      selectedIds: template.exercises.map(item => item.exerciseId),
    }, exercise?.exerciseId);
    const count = exercise ? null : countField(body, ui, 1);
    if (exercise) ui.add(body, "p", "Swapping keeps saved set types and targets. Review them for the new exercise.");
    const actions = ui.row(body);
    ui.button(actions, label, () => {
      const exerciseId = choose();
      if (exercise) exercise.exerciseId = exerciseId;
      else appendExercise(template, exerciseId, Number(count.value));
      revise(template);
      return ui.save();
    });
    ui.button(actions, "Cancel", () => {
      panel.open = false;
      requestAnimationFrame(() => panel.querySelector("summary").focus());
    }, "secondary");
    body.querySelector("input[type=search]").focus();
  };
}

function editExercise(panel, ui, athlete, template, exercise, index) {
  const { add, button, field, details, row, metrics: display, names, save } = ui;
  const id = exercise.exerciseId;
  const unavailable = athlete.customExercises?.some(e => e.id === id && e.archived) ? "Archived"
    : !Object.hasOwn(names, id) ? "Unavailable"
    : athlete.preferences?.[id] === "excluded" ? "Excluded" : "";
  const first = exercise.sets[0];
  const pattern = JSON.stringify(first);
  const varied = exercise.sets.some(set => JSON.stringify(set) !== pattern);
  const countLabel = exercise.sets.length === 1 ? "1 set" : exercise.sets.length + " sets";
  const description = varied
    ? exercise.sets.slice(0, 2).map(set => [set.kind, display(set.targetMetrics)].filter(Boolean).join(" ")).join(" → ") +
      (exercise.sets.length > 2 ? " → …" : "")
    : display(first.targetMetrics);
  const summary = [names[id] ?? id, countLabel, description, unavailable].filter(Boolean);
  const editor = details(panel, summary.join(" · "));
  const editorId = position => "template-" + athlete.templates.indexOf(template) + "-exercise-" + position;
  editor.id = editorId(index);
  if (unavailable) add(editor, "p", "Swap, remove or restore this exercise before starting.");
  exercisePicker(editor, ui, athlete, template, exercise);
  const count = countField(editor, ui, exercise.sets.length);
  const options = { all: "All sets" };
  exercise.sets.forEach((set, i) => {
    options["set" + i] = ["Set " + (i + 1), set.kind, display(set.targetMetrics)].filter(Boolean).join(" · ");
  });
  const scope = field(editor, "Edit targets for", varied ? "set0" : "all", options);
  const section = add(editor, "div");
  let read;
  scope.onchange = () => {
    section.replaceChildren();
    const set = scope.value === "all" ? first : exercise.sets[Number(scope.value.slice(3))];
    read = targetEditor(section, ui, athlete, set);
    if (scope.value === "all") add(section, "p", "Saving replaces every set with these targets and type.");
  };
  scope.onchange();
  const controls = row(editor);
  button(controls, "Save targets", () => {
    const set = read();
    const total = Number(count.value);
    const sets = setsFor(template, total, set.targetMetrics, exercise.sets.length, set.kind);
    if (scope.value !== "all") {
      const selected = Number(scope.value.slice(3));
      if (selected >= total) throw new Error("Select a set within the new set count.");
      // Preserve other sets when resizing. New sets copy the selected targets.
      exercise.sets.slice(0, total).forEach((item, i) => { if (i !== selected) sets[i] = item; });
    }
    exercise.sets = sets;
    revise(template);
    return save();
  });
  async function move(to) {
    template.exercises.splice(index, 1);
    template.exercises.splice(to, 0, exercise);
    revise(template);
    const destination = editorId(to);
    await save();
    requestAnimationFrame(() => ui.root.querySelector("#" + destination + " > summary")?.focus());
  }
  if (index > 0) moveButton(controls, ui, "exercise", "up", () => move(index - 1));
  if (index + 1 < template.exercises.length) {
    moveButton(controls, ui, "exercise", "down", () => move(index + 1));
  }
  button(controls, "Remove from template", () => {
    template.exercises.splice(index, 1);
    revise(template);
    return save();
  }, "secondary");
  return Boolean(unavailable);
}

export function templates(parent, ui, athlete, start) {
  const { add, row, field, button, save } = ui;
  add(parent, "p", "Start a template here for an independent workout, or build a rotation in Programs. " +
    "Edits affect future template starts. Saved programs and started workouts keep their copies.");
  const controls = row(parent);
  const name = field(controls, "New template name", "");
  button(controls, "Create template", () => {
    create(athlete, name.value);
    return save();
  });
  add(parent, "a", "Find exercises to add").href = "#exercises";
  if (athlete.workoutId || athlete.pending) add(parent, "p", "Finish your current session before starting another.");
  if (athlete.preview) add(parent, "p", "Starting a template replaces the unaccepted preview.");
  for (const template of athlete.templates ?? []) {
    const panel = add(parent, "article");
    add(panel, "h2", template.displayName);
    add(panel, "small", "Revision " + template.revision);
    const blocked = template.exercises.map((exercise, index) => editExercise(panel, ui, athlete, template, exercise, index));
    exercisePicker(panel, ui, athlete, template);
    if (template.exercises.length && !athlete.workoutId && !athlete.pending) {
      const launch = button(panel, "Start template", () => start(template));
      launch.disabled = blocked.includes(true);
      if (launch.disabled) add(panel, "p", "Resolve the unavailable exercises above to start.");
    }
    const settings = ui.details(panel, "Manage template");
    const title = field(settings, "Template name", template.displayName);
    const actions = row(settings);
    button(actions, "Rename template", () => {
      rename(athlete, template, title.value);
      revise(template);
      return save();
    }, "secondary");
    const copy = field(settings, "Copy name", template.displayName + " copy");
    button(settings, "Duplicate template", () => {
      create(athlete, copy.value, structuredClone(template.exercises));
      return save();
    }, "secondary");
    button(actions, "Delete template", () => {
      if (!confirm("Delete " + template.displayName + "? Saved programs, started workouts and history keep their copies.")) return;
      athlete.templates = athlete.templates.filter(t => t.id !== template.id);
      return save();
    }, "secondary");
  }
}
