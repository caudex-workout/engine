import { kg, lb, metrics, reps as repetitions, seconds } from "@caudex-workout/engine";

// Store the public WorkoutTemplateDocument directly. The engine creates
// workout, membership and set IDs only when the athlete starts a copy.
const validText = value => typeof value === "string" && value.length <= 200 && value.trim() &&
  new TextEncoder().encode(value).length <= 200;
const setCount = template => template.exercises.reduce((n, exercise) => n + exercise.sets.length, 0);

function validSet({ kind, targetMetrics }) {
  if (kind !== "working" || !Array.isArray(targetMetrics) || targetMetrics.length > 3) return false;
  const codes = new Set();
  for (const { code, value } of targetMetrics) {
    if (codes.has(code) || typeof value.amount !== "string") return false;
    codes.add(code);
    // Use the same public measurement validation as the editor on restore.
    if (code === "duration" && value.unit === "s") seconds(value.amount);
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

function rename(athlete, template, name) {
  const displayName = name.trim();
  if (!validText(displayName)) throw new Error("Enter a template name up to 200 bytes long.");
  if (athlete.templates.some(item => item !== template && item.displayName.toLowerCase() === displayName.toLowerCase())) {
    throw new Error("That template name is already in use.");
  }
  template.displayName = displayName;
}

function create(athlete, name) {
  const template = { schemaVersion: 1, id: crypto.randomUUID(), revision: 1, exercises: [] };
  athlete.templates ??= [];
  rename(athlete, template, name);
  athlete.templates.push(template);
  return template;
}

function setsFor(template, count, targetMetrics, replacing = 0) {
  if (!Number.isInteger(count) || count < 1 || setCount(template) - replacing + count > 256) {
    throw new Error("Use whole sets, with at least one per exercise and at most 256 per template.");
  }
  return Array.from({ length: count }, () => ({ kind: "working", targetMetrics }));
}

function countField(parent, ui, value) {
  const input = ui.field(parent, "Sets", value);
  input.min = "1";
  input.max = "256";
  input.step = "1";
  input.inputMode = "numeric";
  return input;
}

export function addToTemplate(panel, item, ui, athlete) {
  if (!athlete) return;
  const { button, details, field, row, add, save } = ui;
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
    if (target.exercises.length >= 128) throw new Error("A template can contain up to 128 exercises.");
    target.exercises.push({ exerciseId: item.id, sets: setsFor(target, Number(sets.value), []) });
    if (existing) target.revision++;
    await save();
    const message = add(ui.root, "p");
    message.role = "status";
    message.textContent = item.name + " added to " + target.displayName + ". ";
    add(message, "a", "View templates").href = "#templates";
    ui.root.prepend(message);
    message.scrollIntoView({ block: "nearest" });
  }, "secondary");
}

function editExercise(panel, ui, athlete, template, exercise, index) {
  const { add, button, field, details, row, metrics: display, names, save } = ui;
  const id = exercise.exerciseId;
  const unavailable = athlete.customExercises?.some(e => e.id === id && e.archived) ? "Archived"
    : !Object.hasOwn(names, id) ? "Unavailable"
    : athlete.preferences?.[id] === "excluded" ? "Excluded" : "";
  const targets = exercise.sets[0].targetMetrics;
  const summary = [names[id] ?? id, exercise.sets.length + " sets", display(targets), unavailable].filter(Boolean);
  const editor = details(panel, summary.join(" · "));
  if (unavailable) add(editor, "p", "Remove this exercise or restore its availability in Exercises before starting.");
  const amount = code => targets.find(m => m.code === code)?.value;
  const unit = amount("load")?.unit ?? athlete.config.unit ?? "lb";
  const inputs = row(editor);
  const count = countField(inputs, ui, exercise.sets.length);
  function target(label, code) {
    const input = field(inputs, label, amount(code)?.amount ?? "");
    input.type = "number";
    input.min = "0";
    input.step = code === "repetitions" ? "1" : "any";
    input.inputMode = code === "repetitions" ? "numeric" : "decimal";
    return input;
  }
  const load = target("Target load (" + unit + ")", "load");
  const reps = target("Target reps", "repetitions");
  const time = target("Target duration (s)", "duration");
  add(editor, "p", "Targets apply to every set. Leave them blank to decide during training.");
  const controls = row(editor);
  button(controls, "Save targets", () => {
    if ([load, reps, time].some(input => !input.checkValidity())) throw new Error("Check the target measurements.");
    const values = load.value || reps.value || time.value ? metrics({
      load: load.value ? (unit === "kg" ? kg : lb)(load.value) : undefined,
      reps: reps.value ? Number(reps.value) : undefined,
      metrics: time.value ? [{ code: "duration", value: seconds(time.value) }] : [],
    }) : [];
    exercise.sets = setsFor(template, Number(count.value), values, exercise.sets.length);
    template.revision++;
    return save();
  });
  button(controls, "Remove from template", () => {
    template.exercises.splice(index, 1);
    template.revision++;
    return save();
  }, "secondary");
  return Boolean(unavailable);
}

export function templates(parent, ui, athlete, start) {
  const { add, row, field, button, save } = ui;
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
    if (!template.exercises.length) add(panel, "p", "Open an exercise and choose Add to template.");
    const blocked = template.exercises.map((exercise, index) => editExercise(panel, ui, athlete, template, exercise, index));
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
      template.revision++;
      return save();
    }, "secondary");
    button(actions, "Delete template", () => {
      if (!confirm("Delete " + template.displayName + "? Saved workouts will stay in History.")) return;
      athlete.templates = athlete.templates.filter(t => t.id !== template.id);
      return save();
    }, "secondary");
  }
}
