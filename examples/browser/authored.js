import { planners, programRun, restRemaining } from "./program-state.js";
import { canAdapt, maxExercises, maxRoles, programEditor, strategies } from "./program-editor.js";
import { validateTemplates } from "./templates.js";
import { exerciseById } from "./library.js";
import { availableEquipment, equipmentId, equipmentSatisfied, loadIncrement, constrainSets } from "./equipment.js";
import { rotationKilograms } from "./views.js";
import { capturedExercise } from "./history-input.js";
import { workout } from "./volume-coach.js";

const bytes = value => ({ bytes: value });
const mass = amount => ({ amount: String(amount), unit: "kg" });
const metric = (set, code) => set.targetMetrics.find(m => m.code === code)?.value;
const catalogId = "caudex.templates";
export const programRounds = 12;
export const laneId = (role, slot) => "role-" + role + "-lift-" + slot;

export function validPrograms(athlete) {
  const ids = new Set();
  // Deleted and superseded sources are allowed. The same pinned revision
  // must describe the same template everywhere it is still referenced.
  const revisions = new Map();
  function consistent(template) {
    const key = JSON.stringify([template.id, template.revision]);
    const value = JSON.stringify(template);
    if (revisions.has(key)) return revisions.get(key) === value;
    revisions.set(key, value);
    return true;
  }
  for (const template of athlete.templates ?? []) consistent(template);
  return athlete.authoredPrograms === undefined || (Array.isArray(athlete.authoredPrograms) &&
    athlete.authoredPrograms.every(({ id, name, roles, defaultMode, strategy, minutes, definitionName }) => {
      if (strategy !== undefined && (typeof strategy !== "string" || !Object.hasOwn(strategies, strategy))) return false;
      if (minutes !== undefined && (!Number.isInteger(minutes) || minutes < 1 || minutes > 240)) return false;
      if (definitionName !== undefined && (typeof definitionName !== "string" || !definitionName.trim() ||
          new TextEncoder().encode(definitionName).length > 200)) return false;
      if (defaultMode !== undefined && !["fixed", "adaptive"].includes(defaultMode)) return false;
      if (typeof id !== "string" || !/^[a-f0-9-]{36}$/.test(id) || ids.has(id) ||
          typeof name !== "string" || !name.trim() || new TextEncoder().encode(name).length > 200 ||
          !Array.isArray(roles) || !roles.length || roles.length > maxRoles) return false;
      ids.add(id);
      return roles.every(({ template, modes, inherited, restDays }) => {
        if (restDays !== undefined && (!Number.isInteger(restDays) || restDays < 0 || restDays > 7)) return false;
        if (!validateTemplates({ customExercises: athlete.customExercises, templates: [template] }) ||
            !consistent(template)) return false;
        const lifts = template.exercises;
        if (defaultMode === undefined ? inherited !== undefined :
          !Array.isArray(inherited) || inherited.length !== lifts.length ||
          !inherited.every((flag, i) => typeof flag === "boolean" &&
            (!flag || modes?.[i] === (canAdapt(lifts[i], athlete) ? defaultMode : "fixed")))) return false;
        return lifts.length && lifts.length <= maxExercises && Array.isArray(modes) && modes.length === lifts.length &&
          new Set(lifts.map(e => e.exerciseId)).size === lifts.length &&
          lifts.every((e, i) => e.sets.length <= 32 &&
            (modes[i] === "fixed" || (modes[i] === "adaptive" && canAdapt(e, defaultMode === undefined ? null : athlete))));
      });
    }));
}

// A fixed slot still needs a policy for the composer to budget its sets.
// Its generated metrics never enter tracking, evaluation or accepted state.
function policy(exercise, adaptive, strategy) {
  const workingSets = exercise.sets.length;
  const first = exercise.sets[0];
  const target = Number(metric(first, "repetitions")?.amount ?? 1);
  if (!adaptive) return { family: "rep_target", mode: "bodyweight", workingSets, target: 1 };
  const load = metric(first, "load");
  if (!load) return { family: "rep_increment", mode: "bodyweight", workingSets, target };
  // Bind the definition at gram precision. The visit supplies the actual
  // progression step so switching collections never changes the fingerprint.
  if (strategy === "double" && target > 65533) {
    throw new Error("Double progression needs room for two more reps. Use at most 65,533 starting reps.");
  }
  return { ...(strategy === "double" ? { family: "fixed_double", maximum: target + 2 } :
    { family: "load_increment" }), workingSets, target,
    initialLoad: mass(rotationKilograms(load)), loadIncrement: mass(0.001) };
}

export function compileProgram(engine, program) {
  const sessionRoles = program.roles.map(({ template, modes }, r) => ({
    id: "role-" + r,
    items: template.exercises.map((exercise, i) => ({ fixed: {
      id: "lift-" + i, exerciseId: exercise.exerciseId,
      ordering: { afterItemIds: i ? ["lift-" + (i - 1)] : [] },
      policy: { stateId: laneId(r, i), config: policy(exercise, modes[i] === "adaptive", program.strategy) },
    } })),
  }));
  const definition = { schemaVersion: 1, id: program.id, version: "1", displayName: program.definitionName ?? program.name,
    strategy: { id: "caudex.declarative", configVersion: 1, config: {} }, configurationFingerprint: "auto",
    authoring: { catalogId, catalogVersion: 1 },
    blocks: [{ id: "rotation", microcycleCount: programRounds, sessionRoles, schedule: { rotation: {
      roleIds: sessionRoles.map(role => role.id),
    } } }] };
  const result = engine.validateProgramDefinition({ definition });
  if (!result.valid || !result.normalizedDefinition) throw new Error("Check the rotation and adaptive starting targets.");
  return result.normalizedDefinition;
}

function estimate(exercise, rest, acceptedTarget) {
  let seconds = 60 + rest * (exercise.sets.length - 1);
  for (const set of exercise.sets) {
    const duration = metric(set, "duration");
    seconds += duration ? Number(duration.amount) * (duration.unit === "min" ? 60 : 1) :
      3 * Number(acceptedTarget ?? metric(set, "repetitions")?.amount ?? 10);
  }
  return Math.max(1, Math.ceil(seconds / 60));
}

function muscles(item) {
  return (item.muscleContributions ?? []).map(m => ({
    muscle_id: bytes(m.muscleId.replace(/^caudex\.muscle:/, "")), role: m.role,
  }));
}

// Include other training in systemic recovery, even when the next role has
// no exercises in common. Keep historical IDs out of the prescribed workout.
function recentWork(athlete, base, exercises) {
  const known = new Set(exercises.map(e => e.id.bytes));
  const workouts = [];
  const aliases = new Map();
  for (let i = athlete.entries.length - 1; i >= 0 && workouts.length < 32; i--) {
    const { completion, extras } = athlete.entries[i];
    if (!completion) continue;
    for (const { exerciseId } of completion.exercises) {
      if (known.has(exerciseId) || known.size >= 512) continue;
      const item = extras?.find(e => e.id === exerciseId) ?? base.find(e => e.id === exerciseId);
      if (!item) continue;
      known.add(exerciseId);
      exercises.push({ id: bytes(exerciseId), muscle_contributions: muscles(capturedExercise(item)) });
    }
    const projected = workout(completion, known, aliases);
    if (projected.exercises.length) workouts.push(projected);
  }
  return { workouts: workouts.reverse() };
}

function instantiate(engine, program, athlete, state) {
  const saved = engine.instantiateProgram({ definition: compileProgram(engine, program),
    instanceId: state?.instance_id.bytes ?? crypto.randomUUID(), athleteId: athlete.id,
    lifecycle: "active", configuration: {} });
  if (state) {
    if (state.definition.fingerprint !== saved.state.definition.fingerprint) {
      throw new Error("The definition has changed. Edit or duplicate this program to start a new run.");
    }
    saved.state = state;
  }
  return saved;
}

function visit(program, before, proposal, minutes) {
  const next = proposal.outcome.advance;
  if (!next || proposal.expected_revision !== before.revision) {
    throw new Error("Refresh this program before starting.");
  }
  const { template } = program.roles[before.session_cursor];
  return { planner: planners.authored, selection: { id: program.id, version: 1, equipment: "authored" },
    name: program.name, role: template.displayName, templateId: template.id, templateRevision: template.revision,
    nextRole: next.complete ? undefined : program.roles[next.session_cursor].template.displayName,
    before, next, minutes };
}

// A missed turn advances the schedule even when no feasible workout can be
// composed. It has no prescription, performance, or progression proposal.
function missedVisit(program, athlete, engine, clock, minutes, state) {
  const saved = instantiate(engine, program, athlete, state);
  const { compose, on_completion } = engine.prepareProgram({ saved, catalogId, catalogVersion: 1,
    snapshot: { catalog: { exercises: [] }, as_of: bytes(clock.now()), history: { workouts: [] } },
    constraints: {} });
  if (compose.origin.occurrence_id.bytes !== on_completion.occurrence_id.bytes) {
    throw new Error("Refresh this program before skipping a visit.");
  }
  return { ...visit(program, saved.state, on_completion, minutes), catalog: [], prescription: { exercises: [] } };
}

export function resolveAuthored(program, athlete, ui, clock, minutes, state) {
  if (!Number.isInteger(minutes) || minutes < 1 || minutes > 240) throw new Error("Enter 1–240 minutes.");
  const { engine } = ui;
  const saved = instantiate(engine, program, athlete, state);
  const before = saved.state;
  const { template, modes } = program.roles[before.session_cursor];
  const available = availableEquipment(athlete);
  const catalog = template.exercises.map(({ exerciseId }) => {
    const item = exerciseById(athlete, ui.catalog, exerciseId);
    if (!item) throw new Error("Restore archived exercises or update this program before starting.");
    if (athlete.preferences?.[exerciseId] === "excluded") throw new Error(item.name + " is excluded. Check Exercises.");
    if (!equipmentSatisfied(item, available)) throw new Error("Missing equipment for " + item.name + ". Switch collections or edit the program.");
    return item;
  });
  // Resolve one complete setup, retaining the full captured definition for tracking.
  const exercises = catalog.map((item, i) => {
    if (modes[i] === "adaptive" && !canAdapt(template.exercises[i], athlete)) {
      throw new Error("Edit this program to review incompatible targets for " + item.name + ".");
    }
    const setup = item.knowledge?.equipmentConfigurations?.find(group => group.every(id => available.includes(equipmentId(id))));
    const required = item.knowledge?.equipmentRequirements?.filter(rule => rule.requirement !== "optional" &&
      available.includes(equipmentId(rule.equipmentId))).map(rule => rule.equipmentId);
    const knowledge = item.knowledge;
    const gear = setup ?? (required?.length ? required : item.equipmentIds ?? []);
    return { id: bytes(item.id), equipment_ids: [...new Set(gear.map(equipmentId))].map(bytes),
      muscle_contributions: muscles(item),
      ...(modes[i] === "adaptive" && knowledge && { knowledge: {
        loadingMode: knowledge.loadingMode, progressionCapabilities: knowledge.progressionCapabilities,
      } }) };
  });
  const history = recentWork(athlete, ui.catalog, exercises);
  const { compose, on_completion: proposal } = engine.prepareProgram({ saved, catalogId, catalogVersion: 1,
    snapshot: { catalog: { exercises }, as_of: bytes(clock.now()), history },
    constraints: { available_equipment_ids: available.map(bytes), hard_maximum_minutes: minutes } });
  const lanes = new Map();
  for (const { rotation } of athlete.entries) {
    if (!rotation?.accepted || rotation.superseded || rotation.before.instance_id.bytes !== before.instance_id.bytes) continue;
    for (const p of rotation.evaluation.progressionStateProposals) lanes.set(p.stateId, p.state);
  }
  compose.durations = compose.slots.map((slot, i) => {
    const method = slot.progression.method.policy;
    method.state = lanes.get(slot.progression.state_id.bytes) ?? null;
    if (method.config.initialLoad) {
      const step = loadIncrement(athlete, catalog[i]);
      const amount = step ? rotationKilograms(step) : 2.5;
      if (amount < 0.001) throw new Error("Use an equipment increment of at least one gram.");
      method.config.loadIncrement = mass(amount);
    }
    return { slot_id: slot.id, exercise_id: slot.selection.fixed,
      minutes: estimate(template.exercises[i], athlete.config.rest ?? 90, method.state?.data.target) };
  });
  const response = engine.adaptVolume({ version: 1, operation: { compose }, detail: "concise" });
  const { result } = response;
  if (!("session" in result)) {
    const message = "search_exhausted" in result ? "Planning reached its search limit. Try fewer exercises."
      : "goal_conflict" in result ? "Check the required exercises and training goals for this workout."
      : "volume_conflict" in result ? "Check the muscle volume targets for this workout."
      : "bounds" in result ? "Check the set and repetition limits for this workout."
      : "unsatisfiable" in result ? "Required work doesn’t fit. Check the time limit and adaptive targets for each exercise."
      : "Check this program’s inputs before starting the workout.";
    throw new Error(message, { cause: response });
  }
  const { session } = result;
  if (session.plan.origin.occurrence_id.bytes !== proposal.occurrence_id.bytes ||
      session.prescription.exercises.length !== catalog.length) throw new Error("Refresh this program before starting.");
  const prescription = structuredClone(session.prescription);
  let adjusted = false;
  for (const [i, lift] of prescription.exercises.entries()) {
    if (lift.exerciseId !== catalog[i].id) throw new Error("Check the workout order.");
    if (modes[i] === "fixed") {
      const fixed = template.exercises[i].sets;
      if (constrainSets(athlete, catalog[i], structuredClone(fixed))) {
        throw new Error("Fixed load for " + catalog[i].name + " conflicts with your equipment limits or increments. Switch equipment or update the program.");
      }
      lift.sets = structuredClone(fixed);
      delete lift.programming;
      delete lift.explanationRefs;
    } else if (constrainSets(athlete, catalog[i], lift.sets)) {
      adjusted = true;
      for (const set of lift.sets) {
        const load = metric(set, "load");
        if (load) load.amount = String(rotationKilograms(load));
      }
    }
  }
  return { session, adjusted, rotation: { ...visit(program, before, proposal, minutes),
    estimatedDurationMinutes: session.plan.metrics.estimated_duration_minutes, catalog, prescription } };
}

export function authored(root, athlete, ui, clock, start) {
  programEditor(root, athlete, ui, program => {
    if (!validPrograms({ ...athlete, authoredPrograms: [program] })) {
      throw new Error("Use each exercise once per workout, with 1–32 sets per exercise.");
    }
    compileProgram(ui.engine, program);
  }, (panel, program) => authoredWorkout(panel, athlete, ui, clock, start, program));
}

export function authoredWorkout(panel, athlete, ui, clock, start, program) {
  const { add, field, button, metrics } = ui;
  const { prior, state: position } = programRun(athlete, program.id);
  const state = position?.complete ? undefined : position;
  if (position?.complete) add(panel, "p", "Program complete. Starting again resets targets.");
  const role = program.roles[state?.session_cursor ?? 0];
  add(panel, "p", "Next · " + role.template.displayName + " · round " + ((state?.microcycle_index ?? 0) + 1) + " of " + programRounds);
  if (athlete.workoutId || athlete.pending || athlete.preview) {
    add(panel, "p", "Finish your workout or clear the preview on Today first.");
    return;
  }
  const active = athlete.activeProgramId === program.id;
  if (active) add(panel, "strong", "Active program");
  else button(panel, "Follow program", () => ui.followProgram(program.id));
  const remaining = restRemaining(athlete, program, prior);
  if (remaining) {
    add(panel, "p", remaining + (remaining === 1 ? " rest day" : " rest days") + " before the next workout.");
    if (active) button(panel, "Finish rest day", () => ui.finishRest(program, prior));
    return;
  }
  const budget = program.minutes ?? athlete.config.minutes ?? prior?.minutes ?? 60;
  const minutes = field(panel, "Program time limit (min)", budget);
  const preview = add(panel, "div");
  minutes.oninput = () => preview.replaceChildren();
  const action = button(panel, "Preview program workout", () => {
    preview.replaceChildren();
    try {
      const { rotation, session, adjusted } = resolveAuthored(program, athlete, ui, clock, +minutes.value, state);
      add(preview, "h3", "Visit " + (rotation.before.revision + 1) + " · " + rotation.role);
      add(preview, "p", "Estimated " + session.plan.metrics.estimated_duration_minutes +
        " min · systemic recovery " + session.recovery.systemic.status + ". All exercises are required. Postpone if you need more rest.");
      if (adjusted) add(preview, "p", "Adaptive loads adjusted for available equipment.");
      for (const [i, lift] of rotation.prescription.exercises.entries()) {
        add(preview, "h4", rotation.catalog[i].name + (lift.programming ? " · Adaptive" : " · Fixed"));
        for (const set of lift.sets) add(preview, "p", metrics(set.targetMetrics) || "Log your own result");
      }
      button(preview, "Start program workout", () => start(rotation));
    } catch (error) {
      add(preview, "p", /[{}]|runtime boundary/.test(error.message) ?
        "Check program targets, exercise compatibility and time limit." : error.message, "action-status").role = "alert";
    }
  });
  preview.before(action);
  if (active && !position?.complete) button(panel, "Mark visit as missed", () =>
    ui.missProgramWorkout(missedVisit(program, athlete, ui.engine, clock, budget, state)), "secondary");
}
