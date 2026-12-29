import { explanations } from "./views.js";
import { workout } from "./volume-coach.js";
import { availableEquipment } from "./equipment.js";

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

export function rotations(root, athlete, ui, call, clock, start) {
  const { add, row, field, details, button, save, metrics } = ui;
  const last = athlete.entries.findLast(e => e.rotation)?.rotation;
  if (last && !last.decision) {
    add(root, "h2", "Review rotation advancement");
    add(root, "p", last.name + " · " + last.role + " is logged. Advance to the next opportunity or repeat this position.");
    const proposals = last.evaluation?.progressionStateProposals ?? [];
    if (proposals.length && !last.superseded) {
      add(root, "h3", "Proposed progression");
      for (const { state } of proposals) {
        const { exerciseId, load, target } = state.data;
        add(root, "p", title(exerciseId) + " · " + (load ? metrics([{ code: "load", value: load }]) + " · " : "") + target + " reps");
      }
      explanations(root, last.evaluation, { ...ui, names: Object.fromEntries(last.catalog.map(e => [e.id, e.name])) });
      button(root, "Accept targets & advance", () => {
        last.accepted = true;
        last.decision = "advance";
        return save();
      });
      add(root, "small", "The other choices keep previous targets.");
    } else add(root, "p", "No new targets available for these results.");
    for (const decision of ["advance", "hold"]) {
      button(root, decision === "advance" ? "Advance rotation" : "Keep rotation position", () => {
        last.decision = decision;
        return save();
      }, decision === "advance" ? "primary" : "secondary");
    }
    return;
  }
  const panel = details(root, "First-party programs");
  panel.open = Boolean(last);
  add(panel, "p", "Follow a separate rotation here. Only completed workouts can advance it. Your guided plan on Today keeps its position.");
  const library = program_library => ui.engine.adaptVolume({ version: 1, operation: { program_library } }).result.program_library;
  const { entries } = library({ list: {} });
  const select = field(panel, "Training rotation", last?.selection.id ?? entries[0].id,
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
    const same = last?.selection.id === item.id;
    const controls = row(body);
    const kit = field(controls, "Equipment kit", same ? last.selection.equipment : item.default_equipment,
      Object.fromEntries(item.equipment.map(id => [id, kits[id]])));
    const minutes = field(controls, "Time limit (min)", same ? last.minutes : athlete.config.minutes ?? item.default_minutes);
    const loads = row(body);
    const main = field(loads, "Main load (kg)", same ? last.main : 20);
    const support = field(loads, "Assistance load (kg)", same ? last.support : 5);
    const step = field(loads, "Increment (kg)", same ? last.step : 2.5);
    add(body, "small", "Check starting loads for each visit. Rotation loads are separate from accepted guided progression.");
    const readiness = item.id === "rolling_recovered" ? field(body, "Ready to train", "", {
      "": "No observation", chest: "Chest", quads: "Quadriceps", back: "Back",
    }) : null;
    const status = add(body, "p");
    const preview = add(body, "div");
    const current = () => same && last.selection.equipment === kit.value && last.minutes === +minutes.value
      ? last.decision === "advance" ? last.next : last.before : null;
    const refresh = () => {
      preview.replaceChildren();
      loads.hidden = kit.value === "travel";
      const state = current();
      status.textContent = state && !state.complete ? "Next visit · " + (state.revision + 1) :
        "New rotation · changing the program, kit or time limit starts at visit one.";
    };
    body.oninput = refresh;
    refresh();
    function prepare() {
      const equipment = kit.value;
      const state = current();
      const version = state && !state.complete ? last.selection.version : 2;
      const selection = { id: item.id, version, equipment };
      const available = availableEquipment(athlete);
      if (!Number.isInteger(+minutes.value) || +minutes.value < 1 || +minutes.value > 240) throw new Error("Enter 1–240 minutes.");
      if (equipment !== "travel" && [main, support, step].some(input => !/^\d+(\.\d{1,3})?$/.test(input.value) || +input.value <= 0)) {
        throw new Error("Enter positive loads and increment in kilograms.");
      }
      const { example } = library({ example: selection });
      const missingGear = example.available_equipment_ids.filter(({ bytes: id }) =>
        !available.includes(id) && !(id === "plates" && available.includes("barbell")) &&
        !(id === "rack" && available.includes("squat-rack")) &&
        !(id === "bench" && available.some(key => key.endsWith("-bench"))));
      if (missingGear.length) throw new Error("Update equipment in Settings or choose another kit. Missing " + missingGear.map(e => e.bytes).join(", "));
      const input = { selection, available_equipment_ids: example.available_equipment_ids,
        instance_id: state && !state.complete ? state.instance_id : bytes(crypto.randomUUID()),
        athlete_id: bytes(athlete.id), minutes: +minutes.value, history: { workouts: [] } };
      // Every rotation shares its kit catalog. Discover it without supplying sample workouts.
      const base = library({ instantiate: { ...input, selection: { ...selection, id: "full_body_2" }, minutes: 60 } });
      input.history = recentHistory(athlete, base.saved.catalog);
      const { saved, missing } = library({ instantiate: input });
      if (!saved) throw new Error(missing.code === "minutes" ? "Allow at least " + missing.minimum + " minutes." :
        "Log a completed set with this kit before choosing this program.");
      if (state && !state.complete) saved.state = state;
      const as_of = bytes(clock.now());
      const observations = readiness?.value ? [{ id: bytes("ready"), observed_at: as_of, valid_for_seconds: 3600,
        subject: { muscle: bytes(readiness.value) }, kind: "subjective_readiness", level: "high" }] : [];
      const { prepared } = call("adaptVolume", { version: 1, operation: {
        program_library: { prepare: { saved, as_of, observations } },
      } }).result.program_library;
      const { compose, on_completion: proposal } = prepared;
      const lanes = new Map();
      for (const { rotation } of athlete.entries) {
        if (!rotation?.accepted || rotation.superseded || rotation.before.instance_id.bytes !== saved.instance.id.bytes) continue;
        for (const proposal of rotation.evaluation.progressionStateProposals) lanes.set(proposal.stateId, proposal.state);
      }
      for (const slot of compose.slots) {
        const accepted = lanes.get(slot.progression.state_id.bytes);
        if (accepted) slot.progression.method.policy.state = accepted;
        const config = slot.progression.method.policy.config;
        if (!config.initialLoad) continue;
        config.initialLoad.amount = slot.id.bytes === "primary" || (item.id === "novice_linear" && slot.presence === "required") ? main.value : support.value;
        config.loadIncrement.amount = step.value;
      }
      const excluded = Object.keys(athlete.preferences ?? {}).filter(id => athlete.preferences[id] === "excluded");
      compose.constraints.excluded_exercise_ids = excluded.map(id => bytes(aliases.get(id) ?? id));
      const { session } = call("adaptVolume", { version: 1, operation: { compose } }).result;
      if (!session) throw new Error("Check your equipment, time and excluded exercises for this rotation.");
      const { prescription, plan } = session;
      const role = title(plan.origin.role_id.bytes);
      const catalog = saved.catalog.exercises.map(e => ({ id: e.id.bytes, name: title(e.id.bytes),
        equipmentIds: e.equipment_ids.map(id => id.bytes), movementTags: (e.movement_tags ?? []).map(id => id.bytes),
        ...(e.knowledge && { knowledge: e.knowledge }),
        muscleContributions: e.muscle_contributions.map(m => ({ muscleId: m.muscle_id.bytes, role: m.role })) }));
      preview.replaceChildren();
      add(preview, "h3", role + " · " + (plan.origin.phase ?? prepared.selection));
      const used = plan.metrics.estimated_duration_minutes;
      const reason = session.realization?.binding?.replaceAll("_", " ") ??
        (plan.omitted_slots.some(slot => slot.reason === "no_eligible_candidate") ? "Optional work unavailable"
          : session.constrained ? "Optional work limited by constraints" : "Planned work complete");
      add(preview, "p", `Estimated ${used} of ${saved.minutes} min · ${reason}`);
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
      button(preview, "Start rotation workout", () => {
        if (proposal.expected_revision !== saved.state.revision ||
            proposal.occurrence_id.bytes !== plan.origin.occurrence_id.bytes || !proposal.outcome.advance) {
          throw new Error("Refresh your rotation before starting.");
        }
        return start({ selection, name: item.name, role, phase: plan.origin.phase, catalog, prescription, before: saved.state, next: proposal.outcome.advance,
          minutes: input.minutes, main: +main.value, support: +support.value, step: +step.value });
      });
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
