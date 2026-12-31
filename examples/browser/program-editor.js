import { exerciseById } from "./library.js";
import { moveButton } from "./views.js";

export const maxRoles = 16;
export const maxExercises = 16;
export const strategies = {
  linear: "Linear progression",
  double: "Double progression",
};
const restChoices = Object.fromEntries(Array.from({ length: 8 }, (_, n) =>
  [n, n === 0 ? "None" : n + (n === 1 ? " day" : " days")]));

// The engine fingerprints the display name as well as the exercise policies.
// Keep its original label when only the athlete-facing preferences change.
function compatible(source, program) {
  return (source.strategy ?? "linear") === program.strategy &&
    source.roles.length === program.roles.length && source.roles.every((role, i) => {
      const { template, modes } = program.roles[i];
      return role.template.id === template.id && role.template.revision === template.revision &&
        role.modes.every((mode, j) => mode === modes[j]);
    });
}

// A single progression lane can describe only one repeated working target.
export function canAdapt(exercise, athlete) {
  const amount = (set, code) => set.targetMetrics.find(m => m.code === code)?.value;
  const first = exercise.sets[0];
  const reps = amount(first, "repetitions")?.amount;
  const load = amount(first, "load");
  // Swapping an exercise preserves template targets for review. A rep
  // field alone does not make a timed or assisted exercise compatible.
  if (athlete) {
    const item = exercise.exerciseId.startsWith("custom:")
      ? athlete.customExercises?.find(e => e.id === exercise.exerciseId)
      : exerciseById(athlete, [], exercise.exerciseId);
    const mode = item?.knowledge?.loadingMode;
    const capabilities = item?.knowledge?.progressionCapabilities;
    if (capabilities?.repetitions === false || (load && capabilities?.externalLoad === false)) return false;
    if (mode && mode !== "other" && !(load ? ["external_load", "machine_load"] :
      ["bodyweight", "repetitions_only"]).includes(mode)) return false;
  }
  return Number(reps) > 0 && Number(reps) <= 65535 && (!load || Number(load.amount) > 0) && exercise.sets.every(set => {
    const weight = amount(set, "load");
    return set.kind === "working" && set.targetMetrics.length === (load ? 2 : 1) &&
      amount(set, "repetitions")?.amount === reps &&
      weight?.amount === load?.amount && weight?.unit === load?.unit;
  });
}

function pin(template, defaultMode, athlete) {
  return { template: structuredClone(template), restDays: 0, inherited: template.exercises.map(() => true),
    modes: template.exercises.map(e => canAdapt(e, athlete) ? defaultMode : "fixed") };
}

function roleEditor(parent, ui, athlete, roles, redraw, defaultMode) {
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
        " is available. Updating resets this workout’s choices to the program default where applicable.");
      button(panel, "Use latest revision", () => {
        roles[index] = { ...pin(source, defaultMode, athlete), restDays: role.restDays ?? 0 };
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
      if (canAdapt(exercise, athlete)) {
        const mode = field(panel, name + " targets", role.inherited[i] ? "inherit" : modes[i], {
          inherit: "Program default · " + defaultMode,
          fixed: "Fixed", adaptive: "Adaptive",
        });
        mode.onchange = () => {
          role.inherited[i] = mode.value === "inherit";
          modes[i] = role.inherited[i] ? defaultMode : mode.value;
        };
      } else {
        if (modes[i] === "adaptive") {
          add(panel, "small", "Saving will replace this incompatible adaptive choice with fixed targets.");
          modes[i] = "fixed";
        }
        add(panel, "small", "Fixed · adaptive targets need identical working sets and a matching recording mode for reps or load and reps.");
      }
    }
    const rest = field(panel, "Rest days after workout", role.restDays ?? 0, restChoices);
    rest.onchange = () => { role.restDays = Number(rest.value); };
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
  // Older programs saved a choice per slot with no record of inheritance.
  for (const role of roles) role.inherited ??= role.modes.map(() => false);
  const name = field(parent, "Program name", duplicate ? source.name + " copy" : source?.name ?? "");
  name.maxLength = 200;
  if (replacing) add(parent, "p", "Renaming or changing rest days or the time limit keeps your place and targets. " +
    "Changing the workout sequence, template versions, strategy or effective progression rules " +
    "starts a new run. Edit a duplicate to keep the original program and its progress.");
  const strategy = field(parent, "Programming strategy", source?.strategy ?? "linear", strategies);
  add(parent, "p", "For adaptive weighted sets, linear progression adds load after success. " +
    "Double progression adds one rep at a time up to two above the starting target, " +
    "then adds load and returns to the starting reps. Both add reps for bodyweight sets.");
  const minutes = field(parent, "Default time limit (min)", source?.minutes ?? 0);
  minutes.min = "1";
  minutes.max = "240";
  minutes.step = "1";
  minutes.placeholder = "Use athlete settings";
  if (!source?.minutes) minutes.value = "";
  add(parent, "small", "Leave blank to follow your athlete settings.");
  add(parent, "h3", "Workout rotation");
  add(parent, "p", "Add up to 16 workouts in order. Each position has independent targets, " +
    "even if you add a template twice. Later template edits only apply when you update the copy here.");
  add(parent, "p", "Fixed keeps your template targets. Adaptive uses them as starting values. " +
    "Loads use equipment increments or a 2.5 kg step by default.");
  const policy = field(parent, "Default targets", source?.defaultMode ?? "fixed", {
    fixed: "Fixed", adaptive: "Adaptive for compatible sets",
  });
  policy.onchange = () => {
    for (const role of roles) {
      role.template.exercises.forEach((exercise, i) => {
        if (role.inherited[i] && canAdapt(exercise, athlete)) role.modes[i] = policy.value;
      });
    }
    redraw();
  };
  const choices = (athlete.templates ?? []).filter(t => t.exercises.length && t.exercises.length <= maxExercises);
  const controls = row(parent);
  const select = field(controls, "Workout template", choices[0]?.id ?? "",
    Object.fromEntries(choices.map(t => [t.id, t.displayName + " · revision " + t.revision])));
  const append = button(controls, "Add workout", () => {
    roles.push(pin(choices.find(t => t.id === select.value), policy.value, athlete));
    redraw(roles.length - 1);
  }, "secondary");
  if (choices.length !== athlete.templates?.length || !choices.length) {
    add(parent, "a", "Create or edit a template with 1–16 exercises").href = "#templates";
  }
  const list = add(parent, "div");
  const status = add(parent, "div");
  const actions = row(parent);
  const submit = button(actions, "Save program", () => {
    const program = { id: crypto.randomUUID(), name: name.value.trim(), strategy: strategy.value,
      defaultMode: policy.value, roles };
    if (replacing && compatible(source, program)) {
      program.id = source.id;
      const original = source.definitionName ?? source.name;
      if (program.name !== original) program.definitionName = original;
    }
    try {
      if (!program.name || new TextEncoder().encode(program.name).length > 200) {
        throw new Error("Enter a program name up to 200 bytes long.");
      }
      if (programs.some(p => (!replacing || p !== source) &&
          p.name.toLowerCase() === program.name.toLowerCase())) {
        throw new Error("That program name is already in use.");
      }
      if (!minutes.validity.valid) throw new Error("Enter a whole time limit from 1 to 240 minutes.");
      if (minutes.value) program.minutes = Number(minutes.value);
      validate(program);
    } catch (error) {
      status.replaceChildren();
      const message = /[{}]/.test(error.message)
        ? "Check the exercises and targets in your program." : error.message;
      add(status, "p", message, "action-status").role = "alert";
      return;
    }
    if (replacing && program.id !== source.id) {
      const started = athlete.training?.rotation?.selection.id === source.id ||
        athlete.entries.some(e => e.rotation?.selection.id === source.id);
      if (started && !confirm("Start " + program.name + " again at workout 1 with fresh targets? " +
          "Started workouts and history stay unchanged.")) return;
      if (athlete.activeProgramId === source.id) athlete.activeProgramId = program.id;
    }
    athlete.authoredPrograms = replacing
      ? programs.map(p => p === source ? program : p) : [...programs, program];
    return save();
  });
  function redraw(index) {
    list.replaceChildren();
    append.disabled = !choices.length || roles.length >= maxRoles;
    submit.disabled = !roles.length;
    const headings = roleEditor(list, ui, athlete, roles, redraw, policy.value);
    if (index !== undefined) requestAnimationFrame(() => (headings[index] ?? select).focus());
  }
  redraw();
  requestAnimationFrame(() => name.focus());
}

export function programEditor(root, athlete, ui, validate, renderWorkout) {
  const { add, row, button, save } = ui;
  const panel = add(root, "section");
  add(panel, "h2", "My programs");
  add(panel, "p", "Build a rotation from saved templates. Each template is a reusable workout. Your program keeps a copy of each version you choose.");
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
      add(item, "p", program.roles.map(({ template, restDays }) => {
        const source = athlete.templates?.find(t => t.id === template.id);
        const status = !source ? " · source deleted" :
          source.revision !== template.revision ? " · update available" : "";
        return template.displayName + " (v" + template.revision + status + ")" +
          (restDays ? " → Rest · " + restChoices[restDays] : "");
      }).join(" → "));
      add(item, "p", strategies[program.strategy ?? "linear"]);
      add(item, "small", program.defaultMode ? "Default targets · " + program.defaultMode : "Targets set per workout");
      renderWorkout(item, program);
      const actions = row(item);
      button(actions, "Edit program", () => open(program), "secondary");
      button(actions, "Duplicate program", () => open(program, true), "secondary");
      button(actions, "Delete program", () => {
        if (!confirm("Delete " + program.name + " and stop scheduling future visits? " +
            "Templates, started workouts and history will stay.")) return;
        if (athlete.activeProgramId === program.id) athlete.activeProgramId = null;
        athlete.authoredPrograms = athlete.authoredPrograms.filter(p => p !== program);
        return save();
      }, "secondary");
    }
  }
  show();
}
