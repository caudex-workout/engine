import { authored, resolveAuthored } from "./authored.js";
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

function prepareLibrary(athlete, library, call, clock, { selection, name, state, prior, minutes, readiness, weights }) {
  const { example } = library({ example: selection });
  const absent = missingGear(athlete, example);
  if (absent.length) throw new Error("Switch equipment or choose another kit. Missing " + absent.join(", "));
  const input = { selection, available_equipment_ids: example.available_equipment_ids,
    instance_id: state ? state.instance_id : bytes(crypto.randomUUID()),
    athlete_id: bytes(athlete.id), history: { workouts: [] },
    // The definition fingerprint includes its original budget. Vary only the compose request.
    minutes: state ? prior?.definitionMinutes ?? prior?.minutes ?? minutes : minutes };
  // Every rotation shares its kit catalog. Discover it without supplying sample workouts.
  const base = library({ instantiate: { ...input, selection: { ...selection, id: "full_body_2" }, minutes: 60 } });
  input.history = recentHistory(athlete, base.saved.catalog);
  const { saved, missing } = library({ instantiate: input });
  if (!saved) throw new Error(missing.code === "minutes" ? "Allow at least " + missing.minimum + " minutes." :
    "Log a completed set with this kit before choosing this program.");
  if (state) {
    if (state.definition.fingerprint !== saved.program.fingerprint) throw new Error("This saved program has changed. Restart at visit 1 to use the new definition.");
    saved.state = state;
  }
  const as_of = bytes(clock.now());
  const observations = readiness ? [{ id: bytes("ready"), observed_at: as_of, valid_for_seconds: 3600,
    subject: { muscle: bytes(readiness) }, kind: "subjective_readiness", level: "high" }] : [];
  const { prepared } = call("adaptVolume", { version: 1, operation: {
    program_library: { prepare: { saved, as_of, observations } },
  } }).result.program_library;
  const { compose, on_completion: proposal } = prepared;
  compose.constraints.hard_maximum_minutes = minutes;
  const lanes = new Map();
  for (const { rotation } of athlete.entries) {
    if (!rotation?.accepted || rotation.superseded || rotation.before.instance_id.bytes !== saved.instance.id.bytes) continue;
    for (const proposal of rotation.evaluation.progressionStateProposals) lanes.set(proposal.stateId, proposal.state);
  }
  const catalog = saved.catalog.exercises.map(e => ({ id: e.id.bytes, name: title(e.id.bytes),
    equipmentIds: e.equipment_ids.map(id => id.bytes), movementTags: (e.movement_tags ?? []).map(id => id.bytes),
    ...(e.knowledge && { knowledge: e.knowledge }),
    muscleContributions: e.muscle_contributions.map(m => ({ muscleId: m.muscle_id.bytes, role: m.role })) }));
  for (const slot of compose.slots) {
    const accepted = lanes.get(slot.progression.state_id.bytes);
    if (accepted) slot.progression.method.policy.state = accepted;
    const config = slot.progression.method.policy.config;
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
  if (!session) throw new Error("Check your equipment, time and excluded exercises for this rotation.");
  const { prescription, plan } = structuredClone(session);
  const role = title(plan.origin.role_id.bytes);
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
  const next = proposal.outcome.advance;
  if (proposal.expected_revision !== saved.state.revision ||
      proposal.occurrence_id.bytes !== plan.origin.occurrence_id.bytes || !next) {
    throw new Error("Refresh your rotation before starting.");
  }
  const nextRole = next.complete || prepared.selection === "readiness" ? undefined :
    title(saved.program.blocks[0].schedule.rotation.role_ids[next.session_cursor].bytes);
  return { session, adjusted, prepared, rotation: { selection, name, role, nextRole,
    phase: plan.origin.phase, catalog, prescription, before: saved.state, next,
    estimatedDurationMinutes: plan.metrics.estimated_duration_minutes,
    definitionMinutes: input.minutes, minutes, ...weights } };
}

export function rotations(root, athlete, ui, call, clock, start) {
  const { add, row, field, details, button, save, metrics } = ui;
  const last = athlete.entries.findLast(e => e.rotation)?.rotation;
  if (last && !last.decision) {
    add(root, "h2", "Finish scheduled visit");
    add(root, "p", last.name + " · Visit " + (last.before.revision + 1) + " · " + last.role + " is logged.");
    if (last.selection.equipment === "authored" && !athlete.authoredPrograms?.some(p => p.id === last.selection.id)) {
      add(root, "p", "This program was replaced or deleted. The workout stays in History. No current program or targets will change.");
      button(root, "Keep workout in history", () => decide("hold"));
      return;
    }
    add(root, "p", last.next.complete ? "Completing this visit finishes the rotation." :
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
      if (accept) last.accepted = true;
      last.decision = decision;
      if (decision === "advance") last.resolvedAt = clock.now();
      return save();
    }
    button(root, "Complete scheduled visit", () => decide("advance", proposals.length > 0));
    if (proposals.length) button(root, "Keep targets & complete visit", () => decide("advance"), "secondary");
    add(root, "p", "Extra work stays in history and can affect recovery. Visit " + (last.before.revision + 1) +
      " stays next with previous targets. Your guided program keeps its place either way.");
    button(root, "Count as extra workout", () => decide("hold"), "secondary");
    return;
  }
  authored(root, athlete, ui, clock, start);
  const panel = details(root, "Program library");
  panel.open = Boolean(last && last.selection.equipment !== "authored");
  add(panel, "p", "A library program has its own rotation of scheduled workouts. Each visit is a turn in that order, independent of the calendar. Preview builds the workout for that visit.");
  add(panel, "p", "Resume here by choosing the same program and equipment kit. Each combination keeps its own place and targets. Your guided program on Today stays separate.");
  const library = program_library => ui.engine.adaptVolume({ version: 1, operation: { program_library } }).result.program_library;
  const { entries } = library({ list: {} });
  const select = field(panel, "Library program", entries.find(e => e.id === last?.selection.id)?.id ?? entries[0].id,
    Object.fromEntries(entries.map(e => [e.id, e.name])));
  const body = add(panel, "div");
  select.onchange = () => {
    body.replaceChildren();
    const item = entries.find(e => e.id === select.value);
    add(body, "p", item.applicability + " " + item.trade_off);
    add(body, "p", item.sessions_per_week + " visits per week · " + item.rotation_length +
      " sessions per rotation · main lift " + item.primary_sets + " × " + item.primary_reps);
    if (item.minimum_history) add(body, "p", "Requires a completed set in this equipment kit’s exercise catalog.");
    if (item.id === "adaptive_hypertrophy") add(body, "p", "Uses the program’s set budget. For feedback-based volume reviews use Adaptive chest in Settings.");
    if (athlete.workoutId || athlete.pending || athlete.preview) {
      add(body, "p", "Finish your workout or clear the preview on Today to start a rotation.");
      return;
    }
    const previous = equipment => athlete.entries.findLast(e => e.rotation?.selection.id === item.id &&
      (!equipment || e.rotation.selection.equipment === equipment))?.rotation;
    const recent = previous();
    const controls = row(body);
    const labels = item.equipment.map(equipment => {
      const { example } = library({ example: { id: item.id, version: 2, equipment } });
      const absent = missingGear(athlete, example);
      return [equipment, kits[equipment] + (absent.length ? " · Missing " + absent.join(", ") : " · Compatible")];
    });
    const kit = field(controls, "Equipment kit", recent?.selection.equipment ?? item.default_equipment,
      Object.fromEntries(labels));
    const minutes = field(controls, "Time limit (min)", recent?.minutes ?? athlete.config.minutes ?? item.default_minutes);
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
    add(body, "small", "Equipment increments override the rotation increment for matching lifts. Library programs store loads in kilograms to the nearest gram. Guided progression stays separate.");
    const readiness = item.id === "rolling_recovered" ? field(body, "Ready to train", "", {
      "": "No observation", chest: "Chest", quads: "Quadriceps", back: "Back",
    }) : null;
    const mode = field(body, "Rotation", "resume", { resume: "Continue rotation", restart: "Restart at visit 1" });
    const status = add(body, "p");
    const preview = add(body, "div");
    let prior, position, shownKit;
    const current = () => mode.value === "resume" && !position?.complete ? position : null;
    function refresh() {
      preview.replaceChildren();
      loads.hidden = kit.value === "travel";
      if (shownKit !== kit.value) {
        shownKit = kit.value;
        prior = previous(kit.value);
        position = prior?.decision === "advance" ? prior.next : prior?.before;
        mode.value = "resume";
        mode.parentElement.hidden = !position || position.complete;
        main.reset(prior?.main);
        support.reset(prior?.support);
        step.reset(prior?.step);
        minutes.value = prior?.minutes ?? athlete.config.minutes ?? item.default_minutes;
      }
      const state = current();
      status.textContent = state ? "Next visit · " + (state.revision + 1) +
        ". Changing the time limit adjusts this workout and keeps your place and targets." :
        (position?.complete ? "Rotation complete. " : position ? "Restart replaces visit " + (position.revision + 1) +
          " and its saved targets for this kit when you finish the workout, even as extra work. " : "") +
        "This workout starts at visit 1 with starting targets. History and other rotations stay saved. Preview changes nothing.";
    }
    body.oninput = refresh;
    refresh();
    function prepare() {
      const equipment = kit.value;
      const state = current();
      const version = state ? prior.selection.version : 2;
      const selection = { id: item.id, version, equipment };
      if (!Number.isInteger(+minutes.value) || +minutes.value < 1 || +minutes.value > 240) throw new Error("Enter 1–240 minutes.");
      const weights = { main: main.kilograms(), support: support.kilograms(), step: step.kilograms() };
      const { rotation, session, adjusted, prepared } = prepareLibrary(athlete, library, call, clock,
        { selection, name: item.name, state, prior, minutes: +minutes.value, readiness: readiness?.value, weights });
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
      button(preview, "Start rotation workout", () => start(rotation)).dataset.rotationPreview = "";
      button(preview, "Dismiss preview", refresh, "secondary");
    }
    const action = button(body, "Preview rotation", () => {
      preview.replaceChildren();
      try {
        prepare();
      } catch (error) {
        const message = /[{}]|runtime boundary/.test(error.message)
          ? "Couldn’t prepare this rotation. Check your kit, starting weights and time limit." : error.message;
        add(preview, "p", message, "action-status").role = "alert";
      }
    }, "secondary");
    preview.before(action);
  };
  select.onchange();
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
export function upcomingRotations(root, athlete, ui, clock) {
  const { add, engine, field } = ui;
  const call = (operation, input) => engine[operation](input);
  const library = program_library => engine.adaptVolume({
    version: 1, operation: { program_library },
  }).result.program_library;
  const { entries } = library({ list: {} });
  // A one-workout equipment override belongs to the guided preview alone.
  if (athlete.preview) athlete = { ...athlete, preview: undefined };
  const programs = [...(athlete.authoredPrograms ?? []), ...entries];
  const active = athlete.training?.rotation;
  const previous = (id, kit) => athlete.entries.findLast(({ rotation }) => rotation &&
    (!id || rotation.selection.id === id) && (!kit || rotation.selection.equipment === kit))?.rotation;
  const latest = active ?? previous();
  add(root, "h2", "Program rotations");
  add(root, "p", "Each program and kit keeps its own place. Visits have no calendar dates. " +
    "Projected visits assume completion using today’s history. First-set targets and timing are estimates until you start.");
  const select = field(root, "Inspect rotation",
    programs.find(p => p.id === latest?.selection.id)?.id ?? programs[0].id,
    Object.fromEntries(programs.map(p => [p.id, (p.roles ? "My program · " : "Library · ") + p.name])));
  const body = add(root, "div");
  select.onchange = () => {
    body.replaceChildren();
    const program = programs.find(p => p.id === select.value);
    const recent = active?.selection.id === program.id ? active : previous(program.id);
    const kit = program.roles ? null : field(body, "Rotation kit",
      recent?.selection.equipment ?? program.default_equipment,
      Object.fromEntries(program.equipment.map(id => [id, kits[id]])));
    const visits = add(body, "div");
    function inspect() {
      visits.replaceChildren();
      const equipment = kit?.value ?? "authored";
      const running = active?.selection.id === program.id && active.selection.equipment === equipment;
      const prior = running ? active : previous(program.id, equipment);
      const minutes = prior?.minutes ?? athlete.config.minutes ?? program.default_minutes ?? 60;
      add(visits, "p", (prior ? "Saved rotation" : "Example start · no saved visits") +
        " · " + minutes + " min limit" +
        (program.sessions_per_week ? " · " + program.sessions_per_week + " visits per week" : ""));
      if (!prior && kit && equipment !== "travel") {
        add(visits, "small", "Uses example starting loads. Choose your own loads on Program.");
      }
      let state = prior?.decision === "advance" ? prior.next : prior?.before;
      if (prior && !prior.decision) {
        showVisit(visits, prior, running ? "In progress" : "Awaiting decision", ui);
        add(visits, "p", "Counting this visit moves you forward. Extra work keeps this visit next.");
        state = prior.next;
      }
      if (prior?.decision === "hold") add(visits, "p", "Your last visit counted as extra work.");
      const readiness = program.id === "rolling_recovered";
      if (readiness) add(visits, "p", "Readiness determines the next role at preview. " +
        "Only one possible visit is shown, without a new check-in.");
      const selection = prior?.selection ?? { id: program.id, version: 2, equipment };
      const weights = { main: prior?.main ?? 20, support: prior?.support ?? 5, step: prior?.step ?? 2.5 };
      const asOf = clock.now();
      const snapshot = { now: () => asOf };
      try {
        for (let i = 0; i < 4 && !state?.complete; i++) {
          const { rotation } = program.roles ?
            resolveAuthored(program, athlete, ui, snapshot, minutes, state) :
            prepareLibrary(athlete, library, call, snapshot, {
              selection, name: program.name, state, prior, minutes, weights,
            });
          showVisit(visits, rotation, i || (prior && !prior.decision) ? "Projected" : "Next", ui);
          state = rotation.next;
          if (readiness) break;
        }
        if (state?.complete) add(visits, "p", prior?.decision === "advance" && prior.next.complete ?
          "Rotation complete. Restart on Program to begin again." : "The rotation ends after this visit.");
      } catch (error) {
        add(visits, "p", /[{}]|runtime boundary/.test(error.message) ?
          "Couldn’t project this visit. Check the program, time and equipment." : error.message);
      }
    }
    if (kit) kit.onchange = inspect;
    inspect();
  };
  select.onchange();
}
