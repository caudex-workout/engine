import { visitReceipt, planners, programRun, restRemaining } from "./program-state.js";
import { authored, authoredWorkout, compileProgram, resolveAuthored } from "./authored.js";
import { explanations, rotationKilograms, rotationLoad } from "./views.js";
import { workout } from "./volume-coach.js";
import { availableEquipment, constrainSets, loadIncrement } from "./equipment.js";

const bytes = value => ({ bytes: value });
const title = id => id.replaceAll("_", " ").replaceAll("-", " ").replace(/^./, c => c.toUpperCase());
const kits = { barbell: "Barbell, plates, rack and bench", home_gym: "Barbell kit and dumbbells",
  dumbbell: "Dumbbells", machine: "Machines", travel: "Bodyweight only" };

// Map only equivalent authored lifts. A similar name or muscle is insufficient.
const aliases = new Map([["bench", "bench-press"], ["squat", "back-squat"]]);
function recentHistory(athlete, catalog) {
  const known = new Set(catalog.exercises.map(e => e.id.bytes));
  const workouts = [];
  for (let i = athlete.entries.length - 1; i >= 0 && workouts.length < 32; i--) {
    const completion = athlete.entries[i].completion;
    if (!completion) continue;
    const projected = workout(completion, { has: id => known.has(aliases.get(id) ?? id) }, aliases);
    if (projected.exercises.length) workouts.push(projected);
  }
  return { workouts: workouts.reverse() };
}

function missingGear(athlete, example) {
  const available = new Set(availableEquipment(athlete));
  // Library recipes use generic support IDs and include plates with a barbell.
  if (available.has("barbell")) available.add("plates");
  if (available.has("squat-rack")) available.add("rack");
  if (available.has("flat-bench") || available.has("adjustable-bench")) available.add("bench");
  return example.available_equipment_ids.map(e => e.bytes)
    .filter(id => !available.has(id));
}

const laneKey = (id, exercise, family) => JSON.stringify([id, exercise, family]);
function acceptedTargets(athlete, selection, state) {
  const lanes = new Map();
  // Older journals kept one instance per kit. Resume the latest program
  // cursor, retaining each kit's last compatible targets until a fresh start.
  const instances = new Map();
  for (let i = athlete.entries.length - 1; state && i >= 0; i--) {
    const { rotation } = athlete.entries[i];
    if (rotation?.selection.id !== selection.id) continue;
    const kit = rotation.selection.equipment;
    const instance = rotation.before.instance_id.bytes;
    if (rotation.freshStart === undefined) {
      if (!instances.has(kit)) instances.set(kit, instance);
      if (instances.get(kit) !== instance) continue;
    } else if (instance !== state.instance_id.bytes) break;
    if (rotation.accepted && !rotation.superseded) {
      for (const { stateId, state: target } of rotation.evaluation.progressionStateProposals) {
        const key = laneKey(stateId, target.data.exerciseId, target.data.family);
        if (!lanes.has(key)) lanes.set(key, target);
      }
    }
    if (rotation.freshStart) break;
  }
  return lanes;
}

// Older readiness-based visits lack the observations that selected the role.
// Their history remains readable, but a pending decision can only be held.
function unverifiable(rotation) {
  return rotation.selection.id === "rolling_recovered" && !rotation.recovery;
}

export function checkVisit(engine, athlete, rotation, definition) {
  const { before, next, selection, recovery, proposal } = rotation;
  const athlete_id = bytes(athlete.id);
  const instance_id = before.instance_id;
  let source;
  if (selection.equipment === "authored") {
    definition ??= compileProgram(engine, athlete.authoredPrograms.find(p => p.id === selection.id));
    source = { authored: { definition, state: before,
      instance: { id: instance_id, athlete_id, definition: before.definition, lifecycle: "active" } } };
  } else {
    source = { selection: { selection, instance_id, athlete_id, state: before,
      minutes: rotation.definitionMinutes ?? rotation.minutes, history: recovery?.history } };
  }
  const lanes = unverifiable(rotation) ? undefined : rotation.evaluation?.progressionStateProposals?.map(({ stateId, state }) => {
    const lift = rotation.prescription.exercises.find(e => e.programming?.stateId === stateId);
    if (!lift) throw new Error("Unknown progression lane.");
    const { initialLoad, loadIncrement } = lift.programming.config;
    return { stateId, state, initialLoad, loadIncrement };
  });
  const request = { schemaVersion: 1, source, lanes, as_of: recovery?.as_of, observations: recovery?.observations,
    disposition: rotation.missed ? "skipped" : "completed" };
  // The journal keeps the successor in its original field. Bind it to the
  // proposal before crossing so legacy omitted nulls follow the Zig decoder.
  const pending = proposal ?? engine.programVisit({ ...request, action: "propose" }).proposal;
  const result = engine.programVisit({ ...request, action: "accept",
    proposal: { ...pending, outcome: { advance: next } } });
  if (selection.equipment !== "authored" && !unverifiable(rotation) && title(result.occurrence.role_id.bytes) !== rotation.role) {
    throw new Error("The saved visit does not match its program.");
  }
}

function resolveLibraryVisit(athlete, library, call, clock, options) {
  const { selection, name, state, prior, minutes, readiness, weights, missed } = options;
  if (state && prior && prior.selection.equipment !== selection.equipment) {
    throw new Error("Choose Restart at visit 1 on Programs to use a different kit.");
  }
  const instance_id = state?.instance_id ?? bytes(crypto.randomUUID());
  const athlete_id = bytes(athlete.id);
  const budget = state ? prior?.definitionMinutes ?? prior?.minutes ?? minutes : missed ? options.defaultMinutes : minutes;
  const as_of = bytes(clock.now());
  const observations = readiness ? [{ id: bytes("ready"), observed_at: as_of, valid_for_seconds: 3600,
    subject: { muscle: bytes(readiness) }, kind: "subjective_readiness", level: "high" }] : [];
  const rolling = selection.id === "rolling_recovered";
  // The existing catalog lookup is needed only when projecting actual history.
  function historyForKit(example) {
    const base = library({ instantiate: { selection: { ...selection, id: "full_body_2" },
      available_equipment_ids: example.available_equipment_ids, instance_id, athlete_id, minutes: 60 } });
    return recentHistory(athlete, base.saved.catalog);
  }
  if (missed) {
    const history = rolling && athlete.entries.length ? historyForKit(library({ example: selection }).example) : undefined;
    const request = { selection, instance_id, athlete_id, minutes: budget, state, history };
    const { state: before, proposal, occurrence } = call("programVisit", { schemaVersion: 1,
      source: { selection: request }, action: "propose", disposition: "skipped", as_of, observations });
    return { rotation: { planner: planners.recipe, selection, name, role: title(occurrence.role_id.bytes),
      before, ...visitReceipt(proposal), definitionMinutes: budget, minutes, ...weights,
      freshStart: !state, ...(rolling && { recovery: { as_of, observations, history } }) } };
  }
  const { example } = library({ example: selection });
  const absent = missingGear(athlete, example);
  if (absent.length) throw new Error("Switch equipment or choose another kit. Missing " + absent.join(", "));
  const input = { selection, available_equipment_ids: example.available_equipment_ids,
    instance_id, athlete_id, history: historyForKit(example), minutes: budget };
  const { saved, missing } = library({ instantiate: input });
  if (!saved) throw new Error(missing.code === "minutes" ? "Allow at least " + missing.minimum + " minutes." :
    "Log a completed set with this kit before choosing this program.");
  if (state) {
    if (state.definition.fingerprint !== saved.program.fingerprint) {
      throw new Error("This saved program has changed. Restart at visit 1 to use the new definition.");
    }
    saved.state = state;
  }
  const { prepared } = call("adaptVolume", { version: 1, operation: {
    program_library: { prepare: { saved, as_of, observations } },
  } }).result.program_library;
  const { compose, on_completion: proposal } = prepared;
  const next = proposal.outcome.advance;
  if (proposal.expected_revision !== saved.state.revision ||
      proposal.occurrence_id.bytes !== compose.origin.occurrence_id.bytes || !next) {
    throw new Error("Refresh your program before starting.");
  }
  const nextRole = next.complete || prepared.selection === "readiness" ? undefined :
    title(saved.program.blocks[0].schedule.rotation.role_ids[next.session_cursor].bytes);
  const rotation = { planner: planners.recipe, selection, name, role: title(compose.origin.role_id.bytes), nextRole,
    phase: compose.origin.phase, before: saved.state, ...visitReceipt(proposal),
    ...(prepared.selection === "readiness" && { recovery: { as_of, observations, history: input.history } }),
    definitionMinutes: input.minutes, minutes, ...weights, freshStart: !state };
  return { prepared, rotation, saved };
}

function prepareLibrary(athlete, library, call, clock, options) {
  const { selection, state, minutes, weights } = options;
  const { prepared, rotation, saved } = resolveLibraryVisit(athlete, library, call, clock, options);
  const { compose } = prepared;
  compose.constraints.hard_maximum_minutes = minutes;
  const lanes = acceptedTargets(athlete, selection, state);
  const catalog = saved.catalog.exercises.map(e => ({ id: e.id.bytes, name: title(e.id.bytes),
    equipmentIds: e.equipment_ids.map(id => id.bytes), movementTags: (e.movement_tags ?? []).map(id => id.bytes),
    ...(e.knowledge && { knowledge: e.knowledge }),
    muscleContributions: e.muscle_contributions.map(m => ({ muscleId: m.muscle_id.bytes, role: m.role })) }));
  for (const slot of compose.slots) {
    const config = slot.progression.method.policy.config;
    const accepted = lanes.get(laneKey(slot.progression.state_id.bytes, slot.selection.fixed.bytes, config.family));
    if (accepted) slot.progression.method.policy.state = accepted;
    if (!config.initialLoad) continue;
    const main = slot.id.bytes === "primary" ||
      (selection.id === "novice_linear" && slot.presence === "required");
    config.initialLoad.amount = String(main ? weights.main : weights.support);
    const exercise = catalog.find(e => e.id === slot.selection.fixed.bytes);
    const increment = loadIncrement(athlete, exercise);
    const step = increment ? rotationKilograms(increment) : weights.step;
    if (step < 0.001) throw new Error("Library increments must be at least one gram.");
    config.loadIncrement.amount = String(step);
  }
  const excluded = Object.keys(athlete.preferences ?? {}).filter(id => athlete.preferences[id] === "excluded");
  compose.constraints.excluded_exercise_ids = excluded.map(id => bytes(aliases.get(id) ?? id));
  const { session } = call("adaptVolume", { version: 1, operation: { compose } }).result;
  if (!session) throw new Error("Check your equipment, time and excluded exercises for this program.");
  const { prescription, plan } = structuredClone(session);
  if (plan.origin.occurrence_id.bytes !== prepared.on_completion.occurrence_id.bytes) {
    throw new Error("Refresh your program before starting.");
  }
  let adjusted = false;
  for (const lift of prescription.exercises) {
    const exercise = catalog.find(e => e.id === lift.exerciseId);
    if (constrainSets(athlete, exercise, lift.sets)) {
      adjusted = true;
      for (const set of lift.sets) for (const metric of set.targetMetrics) {
        if (metric.code === "load") metric.value.amount = String(rotationKilograms(metric.value));
      }
    }
  }
  return { session, adjusted, prepared, rotation: { ...rotation, catalog, prescription,
    estimatedDurationMinutes: plan.metrics.estimated_duration_minutes } };
}

function librarySettings(athlete, item, prior) {
  const preferences = athlete.programPreferences?.[item.id];
  return {
    equipment: preferences?.equipment ?? prior?.selection.equipment ?? item.default_equipment,
    minutes: preferences?.minutes ?? prior?.minutes ?? athlete.config.minutes ?? item.default_minutes,
    main: preferences?.main ?? prior?.main ?? 20,
    support: preferences?.support ?? prior?.support ?? 5,
    step: preferences?.step ?? prior?.step ?? 2.5,
  };
}

export function programLibrary(root, athlete, ui, call, clock, start, activeOnly = false) {
  const { add, row, field, button, save, metrics } = ui;
  const last = athlete.entries.findLast(e => e.rotation)?.rotation;
  if (last && !last.decision) {
    add(root, "h2", "Finish scheduled visit");
    add(root, "p", last.name + " · Visit " + (last.before.revision + 1) + " · " + last.role + " is logged.");
    if (unverifiable(last)) {
      add(root, "p", "This visit lacks the original readiness evidence. Keep it as extra work and preview again.");
      button(root, "Count as extra workout", () => decide("hold"));
      return;
    }
    if (last.selection.equipment === "authored" && !athlete.authoredPrograms?.some(p => p.id === last.selection.id)) {
      add(root, "p", "This program was replaced or deleted. The workout stays in History. No current program or targets will change.");
      button(root, "Keep workout in history", () => decide("hold"));
      return;
    }
    add(root, "p", last.next.complete ? "Completing this visit finishes the program." :
      "Next visit · " + (last.next.revision + 1) + (last.nextRole ? " · " + last.nextRole : "") +
      (last.selection.id === "rolling_recovered" ? " · selected by readiness at preview" : ""));
    const proposals = last.evaluation?.ok && !last.superseded ? last.evaluation.progressionStateProposals ?? [] : [];
    add(root, "h3", "Targets for " + last.role);
    for (const lift of last.prescription.exercises) {
      const proposed = proposals.find(p => p.stateId === lift.programming?.stateId)?.state.data;
      const current = metrics(lift.sets[0].targetMetrics);
      const target = proposed ? (proposed.load ? metrics([{ code: "load", value: proposed.load }]) + " · " : "") +
        proposed.target + " reps" : "unchanged";
      add(root, "p", (last.catalog.find(e => e.id === lift.exerciseId)?.name ?? title(lift.exerciseId)) + " · first set " + current + " · next time " + target);
    }
    if (proposals.length) {
      explanations(root, last.evaluation, { ...ui, names: Object.fromEntries(last.catalog.map(e => [e.id, e.name])) });
      add(root, "p", "Completing the visit saves the new targets for the next time these lifts come up in this role.");
    } else add(root, "p", last.evaluationError || last.evaluation?.ok === false ?
      "We couldn’t evaluate these sets. Your previous targets stay in place." : "No new targets for this visit.");
    function decide(decision, accept = false) {
      if (decision === "advance") checkVisit(ui.engine, athlete, last);
      if (accept) last.accepted = true;
      last.decision = decision;
      if (decision === "advance") last.resolvedAt = clock.now();
      return save();
    }
    button(root, "Complete scheduled visit", () => decide("advance", proposals.length > 0));
    if (proposals.length) button(root, "Keep targets & complete visit", () => decide("advance"), "secondary");
    add(root, "p", "Extra work stays in history and can affect recovery. Visit " + (last.before.revision + 1) +
      " stays next with previous targets.");
    button(root, "Count as extra workout", () => decide("hold"), "secondary");
    return;
  }
  const activeId = athlete.activeProgramId;
  const custom = athlete.authoredPrograms?.find(program => program.id === activeId);
  if (activeOnly && custom) return authoredWorkout(root, athlete, ui, clock, start, custom);
  if (!activeOnly) authored(root, athlete, ui, clock, start);
  const library = program_library => ui.engine.adaptVolume({ version: 1, operation: { program_library } }).result.program_library;
  const { entries } = library({ list: {} });
  const panel = add(root, "section");
  if (activeOnly) {
    const item = entries.find(e => e.id === activeId);
    if (item) renderProgram(panel, item);
    return;
  }
  add(panel, "h2", "Built-in programs");
  add(panel, "p", "These programs have preset workouts and progression rules. Build a program from templates to choose your own.");
  const selected = entries.find(e => e.id === activeId) ?? entries.find(e => e.id === last?.selection.id) ?? entries[0];
  const select = field(panel, "Built-in program", selected.id, Object.fromEntries(entries.map(e => [e.id, e.name])));
  const body = add(panel, "div");
  select.onchange = () => {
    body.replaceChildren();
    renderProgram(body, entries.find(e => e.id === select.value));
  };
  select.onchange();

  function renderProgram(body, item) {
    add(body, "p", item.applicability + " " + item.trade_off);
    add(body, "p", item.sessions_per_week + " visits per week · " + item.rotation_length +
      " sessions per rotation · main lift " + item.primary_sets + " × " + item.primary_reps);
    if (item.minimum_history) add(body, "p", "Requires a completed set in this equipment kit’s exercise catalog.");
    if (item.id === "adaptive_hypertrophy") add(body, "p", "Uses the program’s set budget. For feedback-based volume reviews choose Adaptive chest on Programs.");
    if (athlete.workoutId || athlete.pending || athlete.preview) {
      add(body, "p", "Finish your workout or clear the preview on Today to start a program.");
      return;
    }
    const previous = equipment => athlete.entries.findLast(e => e.rotation?.selection.id === item.id &&
      e.rotation.selection.equipment === equipment)?.rotation;
    const { prior, state: position } = programRun(athlete, item.id);
    const settings = librarySettings(athlete, item, prior);
    const controls = row(body);
    const labels = item.equipment.map(equipment => {
      const { example } = library({ example: { id: item.id, version: 2, equipment } });
      const absent = missingGear(athlete, example);
      return [equipment, kits[equipment] + (absent.length ? " · Missing " + absent.join(", ") : " · Compatible")];
    });
    const kit = field(controls, "Equipment kit", settings.equipment,
      Object.fromEntries(labels));
    const minutes = field(controls, "Time limit (min)", settings.minutes);
    const loads = row(body);
    const unit = athlete.config.unit ?? "lb";
    // Old journals and policy state both use thousandths of a kilogram.
    // Keep the exact saved number when its rounded display was untouched.
    function loadField(label, fallback) {
      const input = field(loads, label + " (" + unit + ")", fallback);
      let original, shown;
      return {
        reset(value = fallback) {
          original = value;
          shown = rotationLoad({ amount: value, unit: "kg" }, unit);
          input.value = shown;
        },
        kilograms() {
          if (+input.value === shown) return original;
          const value = rotationKilograms({ amount: input.value, unit });
          if (!/^\d+(\.\d{1,3})?$/.test(input.value) || value < 0.001 || value > 1e9) {
            throw new Error("Check " + label.toLowerCase() + " (" + unit + "). Use up to three decimals and at least 0.001 kg after conversion.");
          }
          return value;
        },
      };
    }
    const main = loadField("Main load", 20);
    const support = loadField("Assistance load", 5);
    const step = loadField("Increment", 2.5);
    add(body, "small", "Equipment increments override the program increment. Starting loads apply only to lifts without accepted targets. Loads are stored to the nearest gram.");
    const readiness = item.id === "rolling_recovered" ? field(body, "Ready to train", "", {
      "": "No observation", chest: "Chest", quads: "Quadriceps", back: "Back",
    }) : null;
    const mode = field(body, "Program progress", "resume", { resume: "Continue program", restart: "Restart at visit 1" });
    const status = add(body, "p");
    const preview = add(body, "div");
    mode.parentElement.hidden = activeOnly || !position || position.complete;
    let shownKit;
    let miss, follow;
    const current = () => mode.value === "resume" && !position?.complete ? position : null;
    function refresh() {
      preview.replaceChildren();
      loads.hidden = kit.value === "travel";
      if (shownKit !== kit.value) {
        shownKit = kit.value;
        const defaults = kit.value === settings.equipment ? settings : previous(kit.value);
        main.reset(defaults?.main);
        support.reset(defaults?.support);
        step.reset(defaults?.step);
      }
      const state = current();
      const changed = state && prior.selection.equipment !== kit.value;
      if (miss) miss.hidden = Boolean(changed) || mode.value === "restart";
      if (follow) follow.hidden = Boolean(changed) || mode.value === "restart";
      status.textContent = changed ? "Next visit · " + (state.revision + 1) +
        " is saved with the previous kit. Choose Restart at visit 1 on Programs to change kits." : state ? "Next visit · " + (state.revision + 1) +
        ". Changing the time limit keeps your place and compatible targets." :
        (position?.complete ? "Program complete. " : position ? "Restart replaces visit " + (position.revision + 1) +
          " and its saved targets for this program when you finish the workout, even as extra work. " : "") +
        "This workout starts at visit 1 with starting targets. History and other programs stay saved. Preview changes nothing.";
    }
    body.oninput = refresh;
    function readSettings() {
      const budget = +minutes.value;
      if (!Number.isInteger(budget) || budget < 1 || budget > 240) throw new Error("Enter 1–240 minutes.");
      return { equipment: kit.value, minutes: budget,
        main: main.kilograms(), support: support.kilograms(), step: step.kilograms() };
    }
    if (!activeOnly) {
      follow = button(body, activeId === item.id ? "Save program settings" : "Follow built-in program",
        () => ui.followProgram(item.id, readSettings()));
    }
    function visitOptions() {
      const state = current();
      const { equipment, minutes, ...weights } = readSettings();
      const selection = { id: item.id, version: state ? prior.selection.version : 2, equipment };
      return { selection, name: item.name, state, prior, minutes, readiness: readiness?.value, weights };
    }
    function prepare() {
      const { rotation, session, adjusted, prepared } = prepareLibrary(athlete, library, call, clock, visitOptions());
      const { role, prescription, before } = rotation;
      const { plan } = session;
      preview.replaceChildren();
      add(preview, "h3", "Visit " + (before.revision + 1) + " · " + role + (plan.origin.phase ? " · " + plan.origin.phase : ""));
      if (adjusted) add(preview, "p", "Loads adjusted for available equipment.");
      const used = plan.metrics.estimated_duration_minutes;
      const reason = session.realization?.binding?.replaceAll("_", " ") ??
        (plan.omitted_slots.some(slot => slot.reason === "no_eligible_candidate") ? "Optional work unavailable"
          : session.constrained ? "Optional work limited by constraints" : "Planned work complete");
      add(preview, "p", `Estimated ${used} of ${minutes.value} min · ${reason}`);
      if (plan.origin.phase === "deload") add(preview, "p", "Scheduled recovery week · one set per lift with five reps in reserve.");
      if (prepared.selection === "readiness") add(preview, "p", "The engine ranked muscle readiness using recent work and today’s check-in. Ties follow your rotation.");
      if (session.constrained) add(preview, "p", "Some optional work was left out to fit your constraints.");
      add(preview, "p", "RIR means how many more reps you could do at the end of a set.");
      for (const lift of prescription.exercises) {
        add(preview, "h4", title(lift.exerciseId));
        const method = lift.programming.config.family;
        add(preview, "small", method === "dynamic_rir" ? "Meet the rep and reserve targets to progress." :
          method === "rep_increment" ? "Complete all sets to add a rep." : "Complete all sets to increase the load.");
        for (const set of lift.sets) add(preview, "p", metrics(set.targetMetrics));
      }
      button(preview, "Start program workout", () => start(rotation)).dataset.rotationPreview = "";
      button(preview, "Dismiss preview", refresh, "secondary");
    }
    const action = button(body, "Preview workout", () => {
      preview.replaceChildren();
      try {
        prepare();
      } catch (error) {
        const message = /[{}]|runtime boundary/.test(error.message)
          ? "Couldn’t prepare this workout. Check your kit, starting weights and time limit." : error.message;
        add(preview, "p", message, "action-status").role = "alert";
      }
    }, "secondary");
    preview.before(action);
    if (activeId === item.id && !position?.complete) {
      miss = button(body, "Mark visit as missed", () => {
        const { rotation } = resolveLibraryVisit(athlete, library, call, clock, { ...visitOptions(), missed: true, defaultMinutes: item.default_minutes });
        return ui.missProgramWorkout({ ...rotation, catalog: [], prescription: { exercises: [] } });
      }, "secondary");
      preview.before(miss);
    }
    refresh();
  }
}

function showVisit(parent, rotation, status, { add, details, metrics }) {
  const { before, role, phase, estimatedDurationMinutes, prescription, catalog } = rotation;
  const panel = details(parent, status + " · Visit " + (before.revision + 1) + " · " + role +
    (phase ? " · " + title(phase) : ""));
  panel.open = status !== "Projected";
  if (estimatedDurationMinutes) add(panel, "p", "Estimated " + estimatedDurationMinutes + " min");
  for (const lift of prescription.exercises) {
    const name = catalog.find(e => e.id === lift.exerciseId)?.name ?? title(lift.exerciseId);
    const first = metrics(lift.sets[0]?.targetMetrics ?? []);
    add(panel, "p", name + " · " + lift.sets.length + (lift.sets.length === 1 ? " set" : " sets") +
      (first ? " · first set " + first : ""));
  }
}

// Only follow proposals on a local cursor. Do not use the diagnostic call
// wrapper here: even recording an engine request would change the journal.
export function upcomingProgram(root, athlete, ui, clock, activeId) {
  const { add, engine } = ui;
  const call = (operation, input) => engine[operation](input);
  const library = program_library => engine.adaptVolume({
    version: 1, operation: { program_library },
  }).result.program_library;
  const program = athlete.authoredPrograms?.find(p => p.id === activeId) ??
    library({ list: {} }).entries.find(p => p.id === activeId);
  if (!program) return;
  // A one-workout equipment override belongs to the guided preview alone.
  if (athlete.preview) athlete = { ...athlete, preview: undefined };
  const running = athlete.training?.rotation?.selection.id === program.id;
  const run = programRun(athlete, program.id);
  let prior = running ? athlete.training.rotation : run.prior;
  const { equipment, minutes, main, support, step } = program.roles ?
    { minutes: program.minutes ?? athlete.config.minutes ?? prior?.minutes ?? 60 } :
    librarySettings(athlete, program, prior);
  add(root, "h2", program.name);
  add(root, "p", minutes + " min limit" + (equipment ? " · " + kits[equipment] : ""));
  add(root, "p", "Projected visits assume completion using today’s history. Targets and timing are estimates until you start.");
  let state = run.state;
  const pending = prior && !prior.decision;
  if (pending) {
    showVisit(root, prior, running ? "In progress" : "Awaiting decision", ui);
    add(root, "p", "Counting this visit moves you forward. Extra work keeps this visit next.");
    state = prior.next;
  }
  if (prior?.decision === "hold") add(root, "p", "Your last visit counted as extra work.");
  if (program.roles && !state?.complete) {
    const rest = pending ? program.roles[prior.before.session_cursor].restDays : restRemaining(athlete, program, prior);
    if (rest) add(root, "p", "Rest days before the next workout · " + rest);
  }
  const readiness = program.id === "rolling_recovered";
  if (readiness) add(root, "p", "Readiness determines the next role at preview. Only one possible visit is shown, without a new check-in.");
  const selection = { id: program.id, version: prior?.selection.version ?? 2, equipment };
  const asOf = clock.now();
  const snapshot = { now: () => asOf };
  try {
    for (let i = 0; i < 4 && !state?.complete; i++) {
      const { rotation } = program.roles ?
        resolveAuthored(program, athlete, ui, snapshot, minutes, state) :
        prepareLibrary(athlete, library, call, snapshot, {
          selection, name: program.name, state, prior, minutes, weights: { main, support, step },
        });
      showVisit(root, rotation, i || pending ? "Projected" : "Next", ui);
      state = rotation.next;
      prior = rotation;
      const rest = program.roles?.[rotation.before.session_cursor].restDays;
      if (rest && !state.complete) add(root, "p", "Rest days · " + rest);
      if (readiness) break;
    }
    if (state?.complete) add(root, "p", prior.decision === "advance" ?
      "Program complete. Restart on Programs to begin again." : "The program ends after this visit.");
  } catch (error) {
    add(root, "p", /[{}]|runtime boundary/.test(error.message) ?
      "Couldn’t project this visit. Check the program, time and equipment." : error.message);
  }
}
