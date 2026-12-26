import {
  createCaudex, defineProgram, instantiateProgram, resolveNextSession,
  proposeProgramAdvancement, acceptProgramAdvancement,
} from "@caudex-workout/engine";
import { IndexedDbPersistenceAdapter } from "@caudex-workout/persistence-indexeddb";
import { volumeCatalog, seedVolumeHistory, planVolume, reviewVolume, decideVolume } from "./volume-coach.js";

const seeds = [
  { name: "New athlete", goal: "hypertrophy", equipment: "full", sessions: 4, estimate: 135 },
  { name: "Mira · upper/lower", program: "split", goal: "strength", equipment: "home", sessions: 1, estimate: 155 },
  { name: "Sam · two low-stimulus workouts", goal: "hypertrophy", equipment: "full", sessions: 6, estimate: 225, seeded: true },
];
const equipment = { full: ["barbell", "cable", "dumbbell"], home: ["barbell", "dumbbell"] };
const catalog = [...volumeCatalog,
  { id: "squat", name: "Barbell squat", equipmentIds: ["barbell"], movementTags: ["squat"] },
  { id: "hinge", name: "Dumbbell Romanian deadlift", equipmentIds: ["dumbbell"], movementTags: ["hinge"] },
];
const names = { squat: "Barbell squat", hinge: "Dumbbell Romanian deadlift", bench: "Bench press", fly: "Cable fly", "db-fly": "Dumbbell fly" };
const metrics = list => list.map(m => `${m.value.amount} ${m.value.unit} ${m.code}`).join(" · ");

function scenario({ name, goal, equipment: gear, sessions, estimate, program = "upper", seeded = false }) {
  if (typeof name !== "string" || !name.trim() || name.length > 60 ||
      !["strength", "hypertrophy"].includes(goal) || !Object.hasOwn(equipment, gear) ||
      !["upper", "split"].includes(program) || typeof seeded !== "boolean" || !Number.isInteger(sessions) || sessions < 1 || sessions > 12 ||
      !Number.isInteger(estimate) || estimate < 10 || estimate > 1500) {
    throw new Error("Check name, goal, equipment, build sessions (1–12) and estimated max (10–1500 lb).");
  }
  return { name: name.trim(), goal, equipment: gear, sessions, estimate, program, seeded };
}

// These are authored program slots. The engine resolves the schedule,
// eligibility, prescription and advancement for each occurrence.
function cycle(athlete, methods) {
  const split = athlete.config.program === "split";
  const fixed = (exerciseId, methodology) => ({
    kind: "fixed", slotId: exerciseId, exerciseId, progression: { stateId: exerciseId, methodology },
  });
  const press = methods["rpe-top-set-backoff"]();
  press.config.initialEstimatedOneRepMax.amount = String(athlete.config.estimate);
  press.config.backoff.setCount = 1;
  const lower = { id: "lower", slots: ["squat", "hinge"].map(id => fixed(id, methods["double-progression"]())) };
  const roles = split ? [{ id: "upper", slots: [] }, lower] : [{ id: "upper", slots: [] }];

  const definition = defineProgram({
    id: "journal-" + athlete.config.program, version: "1", displayName: split ? "Upper / lower" : "Adaptive chest block",
    strategy: { id: "caudex.fixed-session", versionRequirement: "^0.1.0", configVersion: 1, config: {} },
    blocks: [
      { id: "build", phase: "accumulation", microcycleCount: athlete.config.sessions,
        schedule: { kind: "rolling", roleIds: roles.map(role => role.id) }, sessionRoles: roles },
      { id: "deload", phase: "deload", microcycleCount: 1, schedule: { kind: "rolling", roleIds: ["upper"] },
        sessionRoles: [{ id: "upper", slots: [fixed("bench", press)] }] },
    ],
  });
  return { definition, ...instantiateProgram(definition, {
    instanceId: crypto.randomUUID(), athleteId: athlete.id, startedOn: new Date(Date.now() + (athlete.offset ?? 0)).toISOString().slice(0, 10), lifecycle: "active",
  }) };
}

// Host decisions and pending proposals form one revision. Tracking snapshots
// have their own revision checks in the public persistence adapter.
async function openJournal() {
  const db = await new Promise((resolve, reject) => {
    const request = indexedDB.open("caudex-journal-v1", 1);
    request.onupgradeneeded = () => request.result.createObjectStore("athletes", { keyPath: "id" });
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error);
  });
  return {
    list: () => new Promise((resolve, reject) => {
      const request = db.transaction("athletes").objectStore("athletes").getAll();
      request.onsuccess = () => resolve(request.result);
      request.onerror = () => reject(request.error);
    }),
    save: athlete => new Promise((resolve, reject) => {
      const tx = db.transaction("athletes", "readwrite");
      const store = tx.objectStore("athletes");
      const read = store.get(athlete.id);
      read.onsuccess = () => {
        if (read.result?.revision !== athlete.revision) return tx.abort();
        store.put({ ...athlete, revision: (athlete.revision ?? 0) + 1 });
      };
      tx.oncomplete = resolve;
      tx.onabort = () => reject(tx.error ?? new Error("Journal changed in another tab. Reload before continuing."));
    }),
  };
}

function add(parent, tag, text, className) {
  const el = document.createElement(tag);
  if (text != null) el.textContent = text;
  if (className) el.className = className;
  parent.append(el);
  return el;
}
const row = parent => add(parent, "div", null, "actions");
function field(parent, label, value, options) {
  const wrapper = add(parent, "label", label);
  const el = add(wrapper, options ? "select" : "input");
  if (options) {
    for (const [id, title] of Object.entries(options)) add(el, "option", title).value = id;
  } else if (typeof value === "number") {
    el.type = "number";
    el.step = "any";
  }
  el.value = value;
  return el;
}
function details(parent, label, value) {
  const panel = add(parent, "details");
  add(panel, "summary", label);
  if (value) add(panel, "pre", JSON.stringify(value, null, 2));
  return panel;
}

export async function mountAthlete(root, inspect, methods) {
  const journal = await openJournal();
  const persistence = new IndexedDbPersistenceAdapter({ databaseName: "caudex-journal-tracking-v1" });
  let athlete, active, busy = false;
  const clock = { now: () => new Date(Date.now() + (athlete?.offset ?? 0)).toISOString() };
  const engine = await createCaudex({ persistence, clock, wasmUrl: `../wasm/caudex.wasm${new URL(import.meta.url).search}` });
  const selectedKey = "caudex-journal-selected";
  const call = (operation, input) => {
    const event = { operation, input: structuredClone(input) };
    athlete.log.push(event);
    athlete.log = athlete.log.slice(-16);
    try {
      event.output = engine[operation](input);
      return event.output;
    } catch (error) {
      event.error = error.message;
      throw error;
    }
  };
  async function render(selected = athlete?.id ?? localStorage.getItem(selectedKey)) {
    const list = await journal.list();
    athlete = list.find(a => a.id === selected) ?? list.at(-1);
    active = null;
    root.replaceChildren();
    add(root, "h2", "Training journal");
    const choices = row(root);
    if (athlete) {
      localStorage.setItem(selectedKey, athlete.id);
      const picker = field(choices, "Local athlete", athlete.id,
        Object.fromEntries(list.map(a => [a.id, a.config.name + " · " + a.id.slice(0, 6)])));
      picker.onchange = () => run(() => render(picker.value));
    }
    const setup = details(root, athlete ? "New athlete or import scenario" : "Create a local athlete");
    setup.open = !athlete;
    const preset = field(row(setup), "Starting scenario", 0, seeds.map(s => s.name));
    const fields = row(setup);
    const name = field(fields, "Name", seeds[0].name);
    const goal = field(fields, "Primary goal", "hypertrophy", { hypertrophy: "Hypertrophy", strength: "Strength" });
    const gear = field(fields, "Usual equipment", "full", { full: "Barbell, cables & dumbbells", home: "Barbell & dumbbells" });
    const program = field(fields, "Program", "upper", { upper: "Adaptive chest", split: "Upper / lower" });
    const count = field(fields, "Build sessions per role before deload", 4);
    const estimate = field(fields, "Bench estimated max (lb)", 135);
    preset.onchange = () => {
      const s = seeds[preset.value];
      program.value = s.program ?? "upper";
      [name.value, goal.value, gear.value, count.value, estimate.value] = [s.name, s.goal, s.equipment, s.sessions, s.estimate];
    };
    button(fields, "Create athlete", () => create({ name: name.value, goal: goal.value, equipment: gear.value,
      program: program.value, sessions: Number(count.value), estimate: Number(estimate.value), seeded: seeds[preset.value].seeded }));
    const file = field(row(setup), "Import scenario JSON as a new athlete", "");
    file.type = "file";
    file.accept = ".json";
    file.onchange = () => run(async () => {
      if (!file.files.length) return;
      if (file.files[0].size > 8192) throw new Error("Scenario exceeds 8 KiB.");
      await create(JSON.parse(await file.files[0].text()));
    });
    if (!athlete) return;
    const options = row(details(root, "Scenario tools · profile settings only"));
    button(options, "Download scenario", () => {
      const link = document.createElement("a");
      link.href = URL.createObjectURL(new Blob([JSON.stringify(athlete.config)], { type: "application/json" }));
      link.download = "caudex-scenario.json";
      link.click();
      setTimeout(() => URL.revokeObjectURL(link.href), 1000);
    });
    button(options, "Reset as fresh copy", () => create(athlete.config));
    const { config, planning, pending, preview, workoutId } = athlete;
    add(root, "p", `${config.goal} · ${equipment[config.equipment].join(", ")} · ${config.estimate} lb estimated max`);
    if (athlete.offset) add(root, "p", `Simulated date · ${clock.now().slice(0, 10)} (+${athlete.offset / 86400000} days)`);
    if (!pending && !preview && !workoutId) {
      const edit = row(details(root, "Edit profile"));
      const primary = field(edit, "Goal", config.goal, { strength: "Strength", hypertrophy: "Hypertrophy" });
      const usual = field(edit, "Equipment", config.equipment, { full: "Full gym", home: "Barbell & dumbbells" });
      button(edit, "Save profile", () => {
        config.goal = primary.value;
        config.equipment = usual.value;
        athlete.profile.goals.primary.id = primary.value;
        athlete.profile.locations[0].equipment = equipment[usual.value].map(equipmentId => ({ equipmentId }));
        return save();
      });
    }
    const work = add(root, "div");
    work.id = "today";
    if (pending) review(work);
    else if (workoutId) {
      active = await engine.workflows.reloadActiveWorkout({ hostScopeKey: athlete.id, workoutId, catalog });
      if (!active) throw new Error("Saved workout unavailable. Reload to retry.");
      if (active.workout.status === "abandoned") {
        delete athlete.workoutId;
        delete athlete.preview;
        return save();
      }
      track(work);
    } else if (planning.state.completed) {
      add(work, "h3", "Mesocycle complete");
      button(work, "Start next mesocycle", () => {
        athlete.cycle++;
        athlete.planning = cycle(athlete, methods);
        delete athlete.volume;
        return save();
      });
    } else if (preview) prescription(work);
    else today(work);
    history(root);
    inspect({ ...athlete, active: active?.workout });
  }
  async function create(input) {
    const config = scenario(input);
    const id = crypto.randomUUID();
    const fresh = { id, config, cycle: 1, entries: [], lanes: {}, log: [],
      profile: { id, goals: { primary: { id: config.goal } },
        locations: [{ id: "usual", equipment: equipment[config.equipment].map(equipmentId => ({ equipmentId })) }] } };
    fresh.planning = cycle(fresh, methods);
    if (config.seeded) {
      if (config.program !== "upper") throw new Error("The chest history seed requires Adaptive chest.");
      if (config.sessions < 3) throw new Error("The two-session seed needs at least three build sessions.");
      fresh.entries = await seedVolumeHistory();
      for (const entry of fresh.entries) {
        const intent = resolveNextSession({ ...fresh.planning, occurrence: { id: entry.completion.id } });
        const proposal = proposeProgramAdvancement({ ...fresh.planning, intent, status: "completed" });
        fresh.planning.state = acceptProgramAdvancement(fresh.planning.state, proposal);
      }
    }
    await journal.save(fresh);
    await render(id);
  }
  async function save() {
    await journal.save(athlete);
    await render();
  }
  async function run(action) {
    if (busy) return;
    busy = true;
    root.inert = true;
    root.querySelector("[role=alert]")?.remove();
    try {
      await action();
    } catch (error) {
      const snapshot = athlete && { ...athlete, active: active?.workout,
        error: { name: error.name, message: error.message, code: error.code, issues: error.issues } };
      try { await render(); } catch { /* Keep the original failure visible. */ }
      if (snapshot && snapshot.id === athlete?.id) inspect(snapshot);
      const alert = add(root, "p", error.message, "action-status");
      alert.role = "alert";
      root.prepend(alert);
      alert.scrollIntoView({ block: "center" });
    } finally {
      root.inert = false;
      busy = false;
    }
  }
  function button(parent, title, action, style = "primary") {
    const el = add(parent, "button", title, style);
    el.onclick = () => run(action);
    return el;
  }
  function evidence() {
    return athlete.entries.filter(e => e.cycle === athlete.cycle && e.completion && e.intent?.roleId !== "lower" && e.phase === "accumulation");
  }
  function today(parent) {
    const { planning, cycle, config } = athlete;
    const intent = resolveNextSession({ ...planning, occurrence: { id: crypto.randomUUID() } });
    add(parent, "h3", `Cycle ${cycle} · ${intent.phase} · session ${planning.state.revision + 1}`);
    add(parent, "p", planning.definition.displayName + " · " + intent.roleId +
      " · " + (intent.program.exercises.length ? intent.program.exercises.map(e => names[e.exerciseId]).join(" and ") : "Bench and optional fly work"));
    add(parent, "p", "Equipment and time apply only today. Simulated days advance this athlete’s clock permanently.");
    const controls = row(parent);
    const minutes = field(controls, "Minutes", 45);
    const unavailable = field(controls, "Unavailable today", "", { "": "All available",
      ...Object.fromEntries(equipment[config.equipment].map(id => [id, id])) });
    const adaptive = !intent.program.exercises.length;
    const last = adaptive && evidence().at(-1);
    const readiness = adaptive ? field(controls, "Readiness", last?.seeded ? "high" : "",
      { "": "Unreported", high: "High", moderate: "Moderate", low: "Low" }) : null;
    const recovery = last && !last.volumeDecision && field(controls, "Since last build session", last.seeded ? "before_next" : "", {
      "": "Unreported", before_next: "Recovered", still_sore: "Still sore",
    });
    const delay = field(controls, "Simulate days ahead", 0);
    const actions = row(parent);
    button(actions, "Generate workout", async () => {
      if (!Number.isInteger(+delay.value) || +delay.value < 0 || +delay.value > 365 ||
          !Number.isInteger(+minutes.value) || +minutes.value < 1 || +minutes.value > 240) {
        throw new Error("Enter 1–240 minutes and 0–365 whole days.");
      }
      athlete.offset = (athlete.offset ?? 0) + Number(delay.value) * 86400000;
      const asOf = clock.now();
      const context = { intent, minutes: +minutes.value, asOf, readiness: readiness?.value,
        equipmentIds: equipment[config.equipment].filter(id => id !== unavailable.value) };
      if (recovery) {
        last.recovery = recovery.value;
        last.recoveryAt = asOf;
        athlete.pending = { context, volume: await reviewVolume(call, volumeInput(context)) };
        return save();
      }
      await generate(context);
    });
    button(actions, "Missed session", () => {
      athlete.pending = { intent, proposal: proposeProgramAdvancement({ ...planning, intent, status: "skipped" }) };
      return save();
    }, "secondary");
  }
  function volumeInput(context) {
    return { ...context, estimate: athlete.config.estimate, entries: evidence(), instanceId: athlete.planning.instance.id, accepted: athlete.volume };
  }
  async function generate(context) {
    const { intent, asOf, equipmentIds, minutes } = context;
    if (intent.program.exercises.length) {
      const { definition, instanceId, occurrenceId, roleId, blockId, planningStateRevision } = intent;
      const slots = intent.program.exercises.map(({ slotId, exerciseId, progression }) => ({
        id: slotId, presence: "required", selection: { fixed: { exerciseId } },
        progression: { ...progression, state: athlete.lanes[progression.stateId] },
      }));
      const composition = call("composeSession", {
        schemaVersion: 1, asOf, catalog,
        intent: { definitionId: definition.id, definitionVersion: Number(definition.version),
          definitionFingerprint: definition.configurationFingerprint, instanceId, occurrenceId,
          roleId, blockId, planningStateRevision, strategy: "fixed", slots },
        constraints: { availableEquipmentIds: equipmentIds, hardMaximumMinutes: minutes },
        durationEstimates: slots.map(slot => ({ slotId: slot.id, exerciseId: slot.selection.fixed.exerciseId, minutes: 15 })),
      });
      const outcome = composition.successful ?? composition.constrained;
      if (!outcome) throw new Error("Check time and equipment · " + JSON.stringify(composition));
      return prescribe(context, slots.map(slot => ({
        slotId: slot.id, exerciseId: slot.selection.fixed.exerciseId, progression: slot.progression,
      })));
    }
    const session = await planVolume(call, volumeInput(context));
    if (context.excludedIds && !session.prescription.exercises.some(e => e.exerciseId !== "bench")) {
      throw new Error("No alternative fly is available. The original prescription is unchanged.");
    }
    const exercises = session.prescription.exercises.map(({ exerciseId, sets }) => {
      const main = exerciseId === "bench";
      const methodology = methods[main ? "rpe-top-set-backoff" : "double-progression"]();
      if (main) {
        methodology.config.initialEstimatedOneRepMax.amount = String(athlete.config.estimate);
        methodology.config.backoff.setCount = sets.length - 1;
      } else {
        methodology.config.workingSets = sets.length;
        methodology.config.advancementCriteria.minimumSuccessfulSets = 2;
      }
      return { slotId: exerciseId, exerciseId, progression: {
        stateId: exerciseId, methodology, state: athlete.lanes[exerciseId],
      } };
    });
    return prescribe(context, exercises, session.realization);
  }
  async function prescribe(context, exercises, realization) {
    const { intent, asOf, minutes, equipmentIds } = context;
    const result = call("recommendProgram", {
      schemaVersion: 1, asOf, catalog, athleteProfile: athlete.profile,
      program: { ...intent.program, exercises },
      trainingContext: { locationId: "usual", availableMinutes: minutes,
        equipment: { removals: equipment[athlete.config.equipment].filter(id => !equipmentIds.includes(id)) } },
    });
    if (!result.ok) throw new Error(JSON.stringify(result.issues));
    athlete.preview = { context, result, realization };
    await save();
  }
  function prescription(parent) {
    const { context, result, realization } = athlete.preview;
    add(parent, "h3", `${context.intent.phase} · ${context.minutes} min · ${context.asOf.slice(0, 10)}`);
    for (const exercise of result.recommendation.exercises) {
      add(parent, "h4", names[exercise.exerciseId]);
      for (const set of exercise.sets) add(parent, "p", metrics(set.targetMetrics));
      if (realization && exercise.exerciseId !== "bench" && !context.excludedIds) {
        button(parent, "Substitute fly", () => generate({ ...context, excludedIds: [exercise.exerciseId] }), "secondary");
      }
    }
    if (realization) add(parent, "p", `Accessory volume · ${realization.binding} · ${realization.actual_sets} sets`);
    details(parent, "Prescription and explanation trace", result);
    const actions = row(parent);
    button(actions, "Accept & start", async () => {
      const workout = await engine.startProgramWorkout(result, {
        catalog, scope: { hostScopeKey: athlete.id, athleteId: athlete.id },
      });
      athlete.workoutId = workout.workout.id;
      return save();
    });
    button(actions, "Change constraints", () => { delete athlete.preview; return save(); }, "secondary");
  }
  function track(parent) {
    const { workout } = active;
    add(parent, "h3", `Recording · ${workout.startedAt.slice(0, 10)}`);
    let open = false;
    for (const exercise of workout.exercises) {
      const card = add(parent, "article");
      add(card, "h4", names[exercise.exerciseId]);
      for (const [index, set] of exercise.sets.entries()) {
        if (set.status !== "open") {
          add(card, "p", `${index + 1} · ${set.status} · ${metrics(set.actualMetrics)}`);
          continue;
        }
        if (open) { add(card, "p", `${index + 1} · ${metrics(set.targetMetrics)}`); continue; }
        open = true;
        const fields = row(card);
        const values = set.targetMetrics.map(m => field(fields, `${m.code} (${m.value.unit})`, Number(m.value.amount)));
        const status = field(fields, "Outcome", "completed", { completed: "Completed", partial: "Partial", failed: "Failed" });
        button(fields, "Record set", async () => {
          const actual = set.targetMetrics.map((m, i) => {
            if (!/^\d+(\.\d+)?$/.test(values[i].value)) throw new Error("Enter non-negative actual measurements.");
            return { code: m.code, value: { ...m.value, amount: values[i].value } };
          });
          const input = { membershipId: exercise.id, setId: set.id, actual, status: status.value };
          await active.completeSet(input);
          athlete.log.push({ operation: "completeSet", input, output: { revision: active.workout.revision } });
          await save();
        });
      }
    }
    if (!open) {
      const fields = row(parent);
      const stimulus = field(fields, "Chest stimulus", "", { "": "Unreported", low: "Low", moderate: "Moderate", high: "High" });
      if (athlete.preview.context.intent.roleId === "lower") stimulus.parentElement.remove();
      const performance = field(fields, "Performance", "unknown", {
        unknown: "Unreported", met: "Met", exceeded: "Exceeded", missed: "Missed", declined: "Declined",
      });
      const attribution = field(fields, "Conditions", athlete.preview.context.excludedIds ? "substituted" : "comparable",
        { comparable: "Comparable", interrupted: "Interrupted", substituted: "Substituted", unknown: "Unknown" });
      button(fields, "Finish & review", async () => {
        const completion = await active.complete();
        const { context: { intent }, result } = athlete.preview;
        const evaluation = call("evaluateProgram", { schemaVersion: 1, asOf: completion.completedAt,
          catalog, recommendation: result.recommendation, completedWorkout: completion });
        const proposal = proposeProgramAdvancement({ ...athlete.planning, intent, status: "completed" });
        athlete.pending = { intent, proposal, evaluation, completion, stimulus: stimulus.value,
          performance: performance.value, attribution: attribution.value };
        delete athlete.workoutId;
        await save();
      });
    }
    if (workout.status !== "completed") button(parent, "Abandon workout", async () => {
      if (!confirm("Abandon this workout and return to the same program session?")) return;
      await active.abandon();
      delete athlete.preview;
      delete athlete.workoutId;
      await save();
    }, "secondary");
  }
  function review(parent) {
    const { pending, planning } = athlete;
    if (pending.volume) {
      const { proposal } = pending.volume;
      add(parent, "h3", `Chest volume · ${proposal.decision}`);
      add(parent, "p", proposal.reason.replaceAll("_", " "));
      const range = target => [target.preferred_minimum, target.preferred_maximum]
        .map(value => value == null ? "unset" : value / 1e6).join("–");
      add(parent, "p", `Chest sets · ${range(proposal.current)} → ${range(proposal.proposed)}`);
      details(parent, "Evidence and proposed target", pending.volume);
      const actions = row(parent);
      for (const action of ["accept", "reject"]) {
        button(actions, action === "accept" ? "Accept volume" : "Reject volume", async () => {
          athlete.volume = decideVolume(call, pending.volume, action);
          evidence().at(-1).volumeDecision = { proposal, action, accepted: athlete.volume };
          delete athlete.pending;
          await journal.save(athlete);
          athlete.revision++;
          await generate(pending.context);
        }, action === "accept" ? "primary" : "secondary");
      }
      return;
    }
    const { evaluation, proposal, intent, completion } = pending;
    add(parent, "h3", completion ? "Review progression" : "Skip this occurrence?");
    add(parent, "p", `${intent.phase} · program revision ${planning.state.revision} → ${proposal.nextState.revision}`);
    if (evaluation) {
      for (const explanation of evaluation.explanations ?? []) {
        add(parent, "p", explanation.message ?? explanation.code);
      }
      if (!evaluation.ok) add(parent, "p", JSON.stringify(evaluation.issues));
      for (const lane of evaluation.progressionStateProposals ?? []) {
        add(parent, "h4", names[lane.stateId]);
        add(parent, "pre", JSON.stringify({ before: athlete.lanes[lane.stateId] ?? "Initial", proposed: lane.state }, null, 2));
      }
    }
    details(parent, "Full decision and proposal", pending);
    const actions = row(parent);
    const accept = async progress => {
      planning.state = acceptProgramAdvancement(planning.state, proposal);
      if (progress) for (const lane of evaluation.progressionStateProposals) athlete.lanes[lane.stateId] = lane.state;
      athlete.entries.push({ ...pending, cycle: athlete.cycle, phase: intent.phase, date: completion?.completedAt ?? clock.now(),
        prescription: athlete.preview?.result.recommendation, acceptedProgression: progress });
      delete athlete.pending;
      delete athlete.preview;
      await save();
    };
    if (evaluation?.ok) button(actions, "Accept progression & advance", () => accept(true));
    button(actions, completion ? "Keep previous loads & advance" : "Accept missed session", () => accept(false), "secondary");
    if (!completion) button(actions, "Return to session", () => { delete athlete.pending; return save(); }, "secondary");
  }
  function history(parent) {
    const panel = details(parent, `Training history · ${athlete.entries.length} sessions`);
    panel.addEventListener("toggle", () => {
      if (!panel.open || panel.querySelector("article")) return;
      for (const entry of athlete.entries.toReversed()) renderEntry(panel, entry);
    });
  }
  function renderEntry(panel, entry) {
    const card = add(panel, "article");
    add(card, "h4", `${entry.date.slice(0, 10)} · Cycle ${entry.cycle} · ${entry.phase} · ${entry.completion ? "completed" : "missed"}`);
    for (const exercise of entry.completion?.exercises ?? []) {
      add(card, "strong", names[exercise.exerciseId]);
      for (const set of exercise.sets) add(card, "p", `${set.status} · ${metrics(set.actualMetrics)}`);
    }
    if (entry.completion) add(card, "p", `Stimulus · ${entry.stimulus || "unreported"} · progression ${entry.seeded ? "seed data" : entry.acceptedProgression ? "accepted" : "held"}`);
    details(card, "Feedback and decisions", entry);
  }
  await render();
}
