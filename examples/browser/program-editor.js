import { moveButton } from "./views.js";

export const maxRoles = 16;
export const maxExercises = 16;

// A single progression lane can describe only one repeated working target.
export function canAdapt(exercise) {
  const amount = (set, code) => set.targetMetrics.find(m => m.code === code)?.value;
  const first = exercise.sets[0];
  const reps = amount(first, "repetitions")?.amount;
  const load = amount(first, "load");
  return Number(reps) > 0 && Number(reps) <= 65535 && (!load || Number(load.amount) > 0) && exercise.sets.every(set => {
    const weight = amount(set, "load");
    return set.kind === "working" && set.targetMetrics.length === (load ? 2 : 1) &&
      amount(set, "repetitions")?.amount === reps &&
      weight?.amount === load?.amount && weight?.unit === load?.unit;
  });
}

function pin(template) {
  return { template: structuredClone(template), modes: template.exercises.map(() => "fixed") };
}

function roleEditor(parent, ui, athlete, roles, redraw) {
  const { add, row, button, field, names, metrics } = ui;
  const headings = [];
  for (const [index, role] of roles.entries()) {
    const { template, modes } = role;
    const panel = add(parent, "article");
    const heading = add(panel, "h4", (index + 1) + ". " + template.displayName +
      " · revision " + template.revision);
    heading.tabIndex = -1;
    headings.push(heading);
    const source = athlete.templates?.find(t => t.id === template.id);
    if (!source) add(panel, "p", "The original template was deleted. This copy is still available.");
    else if (source.revision !== template.revision) {
      add(panel, "p", source.displayName + " · revision " + source.revision +
        " is available. Updating resets this workout’s choices to fixed targets.");
      button(panel, "Use latest revision", () => {
        roles[index] = pin(source);
        redraw(index);
      }, "secondary");
    }
    if (!template.exercises.length || template.exercises.length > maxExercises) {
      add(panel, "p", "Each program workout needs 1–16 exercises. Edit the template or remove this workout.");
    }
    for (const [i, exercise] of template.exercises.entries()) {
      const name = names[exercise.exerciseId] ?? exercise.exerciseId;
      const sets = exercise.sets;
      const targets = sets.map(set => [set.kind, metrics(set.targetMetrics)].filter(Boolean).join(" "));
      const varied = targets.some(target => target !== targets[0]);
      add(panel, "p", name + " · " + sets.length + (sets.length === 1 ? " set" : " sets") +
        " · " + (varied ? "Varied targets" : targets[0]));
      if (varied) {
        const list = add(ui.details(panel, "View set targets"), "ol");
        for (const target of targets) add(list, "li", target);
      }
      if (canAdapt(exercise)) {
        const mode = field(panel, name + " targets", modes[i], {
          fixed: "Fixed", adaptive: "Adaptive",
        });
        mode.onchange = () => { modes[i] = mode.value; };
      } else add(panel, "small", "Fixed · adaptive targets need identical working sets with positive reps and an optional positive load.");
    }
    const actions = row(panel);
    function move(to) {
      roles.splice(index, 1);
      roles.splice(to, 0, role);
      redraw(to);
    }
    if (index) moveButton(actions, ui, "workout", "up", () => move(index - 1));
    if (index + 1 < roles.length) moveButton(actions, ui, "workout", "down", () => move(index + 1));
    button(actions, "Remove workout", () => {
      roles.splice(index, 1);
      redraw(Math.min(index, roles.length - 1));
    }, "secondary");
  }
  return headings;
}

function edit(parent, athlete, ui, validate, source, duplicate) {
  const { add, button, field, row, save } = ui;
  const programs = athlete.authoredPrograms ?? [];
  const replacing = source && !duplicate;
  const roles = structuredClone(source?.roles ?? []);
  const name = field(parent, "Program name", duplicate ? source.name + " copy" : source?.name ?? "");
  name.maxLength = 200;
  if (replacing) add(parent, "p", "Saving starts this program again at workout 1 with fresh targets. " +
    "Started workouts and history stay unchanged. Duplicate to keep your current place.");
  add(parent, "p", "Add up to 16 workouts in order. Each position has independent targets, " +
    "even if you add a template twice. Later template edits only apply when you update the copy here.");
  add(parent, "p", "Fixed keeps your template targets. Adaptive uses them as starting values. " +
    "After a successful workout, Caudex can propose increasing the load for weighted sets " +
    "or adding a rep for sets without a load. Loads use equipment increments or a 2.5 kg step by default.");
  const choices = (athlete.templates ?? []).filter(t => t.exercises.length && t.exercises.length <= maxExercises);
  const controls = row(parent);
  const select = field(controls, "Workout template", choices[0]?.id ?? "",
    Object.fromEntries(choices.map(t => [t.id, t.displayName + " · revision " + t.revision])));
  const append = button(controls, "Add workout", () => {
    roles.push(pin(choices.find(t => t.id === select.value)));
    redraw(roles.length - 1);
  }, "secondary");
  if (choices.length !== athlete.templates?.length || !choices.length) {
    add(parent, "a", "Create or edit a template with 1–16 exercises").href = "#templates";
  }
  const list = add(parent, "div");
  const status = add(parent, "div");
  const actions = row(parent);
  const submit = button(actions, "Save program", () => {
    const program = { id: crypto.randomUUID(), name: name.value.trim(), roles };
    try {
      if (!program.name || new TextEncoder().encode(program.name).length > 200) {
        throw new Error("Enter a program name up to 200 bytes long.");
      }
      if (programs.some(p => (!replacing || p !== source) &&
          p.name.toLowerCase() === program.name.toLowerCase())) {
        throw new Error("That program name is already in use.");
      }
      validate(program);
    } catch (error) {
      status.replaceChildren();
      const message = /[{}]/.test(error.message)
        ? "Check the exercises and targets in your program." : error.message;
      add(status, "p", message, "action-status").role = "alert";
      return;
    }
    athlete.authoredPrograms = replacing
      ? programs.map(p => p === source ? program : p) : [...programs, program];
    return save();
  });
  function redraw(index) {
    list.replaceChildren();
    append.disabled = !choices.length || roles.length >= maxRoles;
    submit.disabled = !roles.length;
    const headings = roleEditor(list, ui, athlete, roles, redraw);
    if (index !== undefined) requestAnimationFrame(() => (headings[index] ?? select).focus());
  }
  redraw();
  requestAnimationFrame(() => name.focus());
}

export function programEditor(root, athlete, ui, validate, renderWorkout) {
  const { add, row, button, save } = ui;
  const panel = add(root, "section");
  add(panel, "h2", "My programs");
  const body = add(panel, "div");
  function open(source, duplicate = false) {
    body.replaceChildren();
    edit(body, athlete, ui, validate, source, duplicate);
    button(body, "Cancel", show, "secondary");
  }
  function show() {
    body.replaceChildren();
    button(body, "New program", () => open());
    for (const program of athlete.authoredPrograms ?? []) {
      const item = add(body, "article");
      add(item, "h3", program.name);
      add(item, "p", program.roles.map(({ template }) => {
        const source = athlete.templates?.find(t => t.id === template.id);
        const status = !source ? " · source deleted" :
          source.revision !== template.revision ? " · update available" : "";
        return template.displayName + " (v" + template.revision + status + ")";
      }).join(" → "));
      renderWorkout(item, program);
      const actions = row(item);
      button(actions, "Edit program", () => open(program), "secondary");
      button(actions, "Duplicate program", () => open(program, true), "secondary");
      button(actions, "Delete program", () => {
        if (!confirm("Delete " + program.name + " and stop scheduling future visits? " +
            "Templates, started workouts and history will stay.")) return;
        athlete.authoredPrograms = athlete.authoredPrograms.filter(p => p !== program);
        return save();
      }, "secondary");
    }
  }
  show();
}
