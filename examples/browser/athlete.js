import { checkVisitOrder, planners, activeProgram, canSwitch, finishRest, nextCycleNumber } from "./program-state.js";
import { releaseScreen } from "./wake.js";
import { chestMain, guided, mainLifts, laneId, liftMethod, liftPolicy, methodNames, programPreference, validProgressions } from "./guided.js";
import { progressionChanges } from "./decisions.js";
import { addToPreview, customize, planned, startCustomized } from "./customization.js";
import { capturedExercise, recommendWithHistory } from "./history-input.js";
import { authoredPolicyEditor } from "./authored-policy.js";
import { compileProgram } from "./authored.js";
import { checkVisit, programLibrary, upcomingProgram } from "./rotations.js";
import { historyPage } from "./history.js";
import { progress } from "./progress.js";
import { correctSet, changeWorkout } from "./corrections.js";
import { library } from "./library.js";
import { templates, addToTemplate } from "./templates.js";
import { configureMethod, constrainSets, progression } from "./equipment.js";
import { activeCollection, usualCollection, selectCollection } from "./collections.js";
import { equipmentHeader, equipmentSettings } from "./collection-ui.js";
import { openStore, dataControls, decodeBackup } from "./store.js";
import { track as train, startManual, addCatalogExercise, includeExercise, forEvaluation, workoutCatalog, exerciseNames } from "./training.js";
import { guidedExercisePolicy, startingGuidance, preferences, profile, excluded, displayMetrics, explanations, summary } from "./views.js";
import {
  createCaudex, defineProgram, instantiateProgram, resolveNextSession,
  proposeProgramAdvancement, acceptCheckedProgramAdvancement,
} from "@caudex-workout/engine";
import { IndexedDbPersistenceAdapter } from "@caudex-workout/persistence-indexeddb";
import { activity, volumeCatalog, volumeEvidence, seedVolumeHistory, planVolume, reviewVolume, decideVolume } from "./volume-coach.js";

const seeds = [
  { name: "New athlete", goal: "hypertrophy", equipment: "full", sessions: 4, estimate: 135 },
  { name: "Mira · upper/lower", program: "split", goal: "strength", equipment: "home", sessions: 1, estimate: 155 },
  { name: "Sam · two low-stimulus workouts", goal: "hypertrophy", equipment: "full", sessions: 6, estimate: 225, seeded: true },
];
const equipment = { full: ["barbell", "cable", "dumbbell", "flat-bench"], home: ["barbell", "dumbbell", "flat-bench"] };
const catalog = [...volumeCatalog,
  { id: "dumbbell-calf-raise", name: "Dumbbell calf raise", equipmentIds: ["dumbbell"], movementTags: ["calf"],
    muscleContributions: [{ muscleId: "calves", role: "primary" }] },
  { id: "dumbbell-lunge", name: "Dumbbell lunge", equipmentIds: ["dumbbell"], movementTags: ["lunge"],
    muscleContributions: [{ muscleId: "quadriceps", role: "primary" }] },
  { id: "row", name: "Dumbbell row", equipmentIds: ["dumbbell"], movementTags: ["horizontal-pull"],
    muscleContributions: [{ muscleId: "middle-back", role: "primary" }] },
  { id: "press", name: "Dumbbell shoulder press", equipmentIds: ["dumbbell"], movementTags: ["vertical-push"],
    muscleContributions: [{ muscleId: "shoulders", role: "primary" }] },
  { id: "squat", name: "Barbell squat", equipmentIds: ["barbell"], movementTags: ["squat"],
    muscleContributions: [{ muscleId: "quadriceps", role: "primary" }] },
  { id: "hinge", name: "Dumbbell Romanian deadlift", equipmentIds: ["dumbbell"], movementTags: ["hinge"],
    muscleContributions: [{ muscleId: "hamstrings", role: "primary" }] },
];
const names = { ...exerciseNames, ...Object.fromEntries(catalog.map(e => [e.id, e.name])) };
const rawMetrics = list => list.map(m => `${m.value.amount} ${m.value.unit} ${m.code}`).join(" · ");

function personalConfig(input) {
  const name = input.name.trim();
  if (!name || name.length > 60) throw new Error("Enter an athlete name of up to 60 characters.");
  if (input.program !== "manual") return { ...input, ...scenario({ ...input, name }, true) };
  return { ...input, name };
}

function scenario(input, personal = false) {
  const { name, goal, equipment: gear, sessions, estimate, program = "upper", seeded = false } = input;
  if (typeof name !== "string" || !name.trim() || name.length > 60 ||
      !["strength", "hypertrophy"].includes(goal) || !Object.hasOwn(equipment, gear) ||
      !["upper", "split", "full-body"].includes(program) || typeof seeded !== "boolean" || !Number.isInteger(sessions) || sessions < 1 || sessions > 12 ||
      (personal ? !validProgressions(input) : !Number.isInteger(estimate) || estimate < 10 || estimate > 1500)) {
    throw new Error("Check name, goal, equipment and build sessions (1–12)." + (personal ? "" : " Check estimated max (10–1500 lb)."));
  }
  return { name: name.trim(), goal, equipment: gear, sessions, ...(!personal && { estimate }), program, seeded };
}

// These are authored program slots. The engine resolves the schedule,
// eligibility, prescription and advancement for each occurrence.
function guidedDefinition(athlete, methods) {
  const { config } = athlete;
  const recipe = guided[config.program];
  const split = config.program === "split";
  const fullBody = config.program === "full-body";
  const fixed = (exerciseId, count) => ({
    kind: "fixed", slotId: exerciseId, exerciseId,
    progression: { stateId: laneId(config, exerciseId), methodology: liftMethod(config, exerciseId, methods, count) },
  });
  const roles = Object.entries(recipe.roles).map(([id, lifts]) => ({
    id, slots: lifts.map(lift => fixed(lift, 3)),
  }));
  const deload = recipe.deload.map(id => fixed(id, 2));

  return defineProgram({
    id: "journal-" + athlete.config.program, version: "1", displayName: fullBody ? "Full body A / B" : split ? "Upper / lower" : "Adaptive chest block",
    strategy: { id: "caudex.fixed-session", versionRequirement: "^0.1.0", configVersion: 1, config: {} },
    blocks: [
      { id: "build", phase: "accumulation", microcycleCount: athlete.config.sessions,
        schedule: { kind: "rolling", roleIds: roles.map(role => role.id) }, sessionRoles: roles },
      { id: "deload", phase: "deload", microcycleCount: 1, schedule: { kind: "rolling", roleIds: [roles[0].id] },
        sessionRoles: [{ id: roles[0].id, slots: deload }] },
    ],
  });
}

function cycle(athlete, methods) {
  const definition = guidedDefinition(athlete, methods);
  return { planner: planners.structural, definition, ...instantiateProgram(definition, {
    instanceId: crypto.randomUUID(), athleteId: athlete.id, startedOn: new Date(Date.now() + (athlete.offset ?? 0)).toISOString().slice(0, 10), lifecycle: "active",
  }) };
}

// Host decisions and pending proposals form one revision. Tracking snapshots
// have their own revision checks in the public persistence adapter.
async function openJournal() {
  const db = await new Promise((resolve, reject) => {
    const request = indexedDB.open("caudex-sandbox-v1", 1);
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
    el.inputMode = "decimal";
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
  const sandbox = Boolean(inspect);
  const journal = sandbox ? await openJournal() : await openStore(checkRuntime);
  const persistence = journal.persistence ?? new IndexedDbPersistenceAdapter({ databaseName: "caudex-sandbox-tracking-v1" });
  let athlete, active, busy = false;
  const clock = { now: () => new Date(Date.now() + (athlete?.offset ?? 0)).toISOString() };
  const engine = await createCaudex({ persistence, clock, wasmUrl: `../wasm/caudex.wasm${new URL(import.meta.url).search}` });
  function checkRuntime(data) {
    // Probe the installed engine without committing any transition or regenerating the plan.
    const definitions = new Map();
    for (const program of data.authoredPrograms ?? []) definitions.set(program.id, compileProgram(engine, program));
    if (data.programPreferences || data.activeProgramId && !definitions.has(data.activeProgramId)) {
      const { entries } = engine.adaptVolume({ version: 1, operation: {
        program_library: { list: {} },
      } }).result.program_library;
      const library = new Map(entries.map(item => [item.id, item.equipment]));
      for (const [id, settings] of Object.entries(data.programPreferences ?? {})) {
        if (!library.get(id)?.includes(settings.equipment)) throw new Error("Unknown program or equipment.");
      }
      if (data.activeProgramId && !definitions.has(data.activeProgramId) && !library.has(data.activeProgramId)) {
        throw new Error("Unknown active program.");
      }
    }
    const visits = new Map();
    for (const record of [...data.entries, data.training]) {
      const rotation = record?.rotation;
      if (!rotation) continue;
      const instance = rotation.before.instance_id.bytes;
      checkVisitOrder(visits.get(instance), rotation);
      visits.set(instance, rotation);
      if (rotation.selection.equipment === "authored" && !definitions.has(rotation.selection.id)) continue;
      checkVisit(engine, data, rotation, definitions.get(rotation.selection.id));
    }
    if (data.pending?.volume) {
      const { inputs, proposal } = data.pending.volume;
      const { result } = engine.adaptVolume({ version: 1, detail: "concise", operation: { evaluate: inputs } });
      if (inputs.instance_id.bytes !== data.planning.instance.id ||
          JSON.stringify(result.proposal) !== JSON.stringify(proposal)) throw new Error("Incompatible volume proposal.");
    }
    if (data.tracking) {
      const { snapshot } = data.tracking;
      const [workout] = snapshot.workouts;
      if (["active", "paused"].includes(workout.status)) {
        const operation = workout.status === "active" ? "pauseWorkout" : "resumeWorkout";
        const result = engine.applyTrackingCommand({ schemaVersion: 1, snapshot, command: {
          [operation]: { scope: workout.scope, workoutId: workout.id, expectedRevision: workout.revision,
            metadata: { commandId: crypto.randomUUID(), occurredAt: new Date(Date.parse(workout.startedAt) + (workout.timing?.elapsedMs ?? 0)).toISOString() } },
        } });
        if (result.outcome.rejected) throw new Error("Incompatible tracking snapshot.");
      }
    }
    for (const entry of [...data.entries, data.pending]) {
      if (entry?.historical && entry.completion) {
        engine.calculateVolume({ schemaVersion: 1, catalog: workoutCatalog({ training: entry }, catalog),
          history: { workouts: [entry.completion] } });
      }
      if (!entry?.tracked) continue;
      const { outcome } = engine.completeForEvaluation({ schemaVersion: 1, workout: entry.tracked,
        catalog: workoutCatalog({ training: entry }, catalog) });
      if (!outcome.accepted || JSON.stringify(outcome.accepted) !== JSON.stringify(entry.completion)) {
        throw new Error("Recorded sets disagree with workout history.");
      }
    }
  }
  const selectedKey = sandbox ? "caudex-sandbox-selected" : "caudex-training-selected";
  const metrics = list => sandbox ? rawMetrics(list) : displayMetrics(list, athlete.config.unit ?? "lb");
  const ui = { catalog, methods, root, add, row, field, details, button, metrics, names, save, run, engine, forEvaluation, startSuggested,
    followProgram, missProgramWorkout,
    finishRest(program, prior) {
      finishRest(athlete, program, prior);
      return save();
    } };
  function gear() {
    return sandbox ? equipment[athlete.config.equipment] : activeCollection(athlete).available;
  }
  function exercisePreferences() {
    const levels = { ...athlete.preferences };
    for (const id of excluded(athlete.config.fly)) levels[id] = "excluded";
    return Object.entries(levels).map(([targetId, level]) => ({ targetKind: "exercise", targetId, level }));
  }
  function syncLocations(target) {
    function location(id, collection) {
      return { id, name: collection.name, equipment: collection.available.map(equipmentId => ({
        equipmentId, minimumLoadIncrement: collection.increments[equipmentId],
      })) };
    }
    target.profile.locations = [location("usual", usualCollection(target))];
    if (target.temporaryCollectionId) target.profile.locations.push(location("active", activeCollection(target)));
  }
  function syncProfile() {
    athlete.profile.exercisePreferences = exercisePreferences();
    syncLocations(athlete);
  }
  function route() {
    return location.hash.slice(1) || "today";
  }
  function selectToday() {
    window.scrollTo(0, 0);
    window.history.replaceState(null, "", "#today");
  }
  let savedDraft;
  async function leaveWorkout() {
    if (!athlete?.workoutId || JSON.stringify(athlete.training?.draft) === savedDraft) return true;
    try {
      await journal.save(athlete);
      athlete.revision++;
      savedDraft = JSON.stringify(athlete.training?.draft);
      return true;
    } catch (error) {
      const alert = add(root, "p", "Stayed with " + athlete.config.name + " because the set draft could not be saved. " + error.message, "action-status");
      alert.role = "alert";
      root.prepend(alert);
      alert.scrollIntoView();
      return false;
    }
  }
  function athleteHeader(list) {
    const context = add(root, "div", null, "training-context");
    add(context, "span", new Date().toLocaleDateString(undefined, { weekday: "long", month: "short", day: "numeric" }), "eyebrow");
    if (!athlete) return;
    if (list.length === 1) {
      add(context, "span", athlete.config.name, "eyebrow");
    } else athletePicker(context, list);
    equipmentHeader(context, ui, athlete);
  }
  function athletePicker(context, list) {
    const picker = add(context, "select");
    picker.setAttribute("aria-label", "Switch athlete");
    const counts = new Map();
    for (const { config } of list) counts.set(config.name, (counts.get(config.name) ?? 0) + 1);
    for (const { id, config } of list) {
      const suffix = counts.get(config.name) > 1 ? " · " + id.slice(0, 8) : "";
      add(picker, "option", config.name + suffix).value = id;
    }
    picker.value = athlete.id;
    picker.onchange = () => {
      const next = picker.value;
      picker.value = athlete.id;
      run(async () => {
        if (await leaveWorkout()) await render(next);
      });
    };
  }
  function activeName({ id, definition }) {
    if (definition) return definition.name;
    const { entries } = engine.adaptVolume({ version: 1, operation: {
      program_library: { list: {} },
    } }).result.program_library;
    return entries.find(p => p.id === id)?.name;
  }
  function selectProgram(id, preferences) {
    if (!canSwitch(athlete)) throw new Error("Finish your workout or review the pending visit first.");
    athlete.activeProgramId = id;
    if (preferences) (athlete.programPreferences ??= {})[id] = preferences;
  }
  function followProgram(id, preferences) {
    selectProgram(id, preferences);
    return save();
  }
  function selectVisit({ selection, minutes, main, support, step }) {
    selectProgram(selection.id, selection.equipment === "authored" ? undefined :
      { equipment: selection.equipment, minutes, main, support, step });
  }
  function missProgramWorkout(rotation) {
    if (!confirm("Miss " + rotation.role + " and advance one visit? No sets or new targets will be recorded.")) return;
    checkVisit(engine, athlete, { ...rotation, missed: true });
    selectVisit(rotation);
    const date = clock.now();
    athlete.entries.push({ date, manual: true, prescription: rotation.prescription,
      rotation: { ...rotation, decision: "advance", missed: true, resolvedAt: date } });
    return save();
  }
  function guidedPreferences(parent) {
    if (!canSwitch(athlete)) {
      add(parent, "p", "Finish the current session or clear your plan on Today before editing preferences.");
      return;
    }
    const programPage = parent !== root;
    if (!programPage && athlete.activeProgramId !== undefined) {
      add(parent, "p", "Saving athlete settings keeps your current program and position.");
      add(parent, "a", "Choose your active program").href = "#program";
    }
    preferences(parent, ui, athlete, (input, collectionId) => {
      const config = personalConfig(input);
      const old = athlete.config;
      const switching = old.program !== config.program;
      const paused = athlete.pausedGuided?.[config.program];
      const compatible = paused && matchesCycle(paused.planning, config);
      const restart = !switching && athlete.planning && (old.sessions !== config.sessions ||
        mainLifts(config.program).some(id => {
          const previous = liftPolicy(old, id);
          const next = liftPolicy(config, id);
          return previous.method !== next.method || previous.estimate !== next.estimate;
        }));
      if (athlete.planning && switching && !paused && !confirm("Pause " + athlete.planning.definition.displayName +
          (config.program === "manual" ? " and track independently?" :
            " and start the selected program at session 1?") +
          " History and accepted targets stay saved.")) return;
      if (compatible && athlete.planning && !confirm("Pause " + athlete.planning.definition.displayName +
          " and resume " + paused.planning.definition.displayName + " at its saved position?")) return;
      if ((restart || paused && !compatible) && !confirm("Restart this guided cycle at session 1 with a new volume window? History and compatible targets stay saved.")) return;
      if (collectionId !== usualCollection(athlete).id) selectCollection(athlete, collectionId, true);
      if (programPage) delete athlete.activeProgramId;
      if (switching && athlete.planning) {
        (athlete.pausedGuided ??= {})[old.program] = { planning: athlete.planning, cycle: athlete.cycle };
      }
      athlete.config = config;
      if (config.program === "manual") {
        if (athlete.planning) athlete.cycle = nextCycleNumber(athlete);
        delete athlete.planning;
        delete athlete.volume;
      } else {
        Object.assign(athlete.profile, profile(config));
        if (switching && compatible) {
          athlete.planning = paused.planning;
          athlete.cycle = paused.cycle;
          athlete.volume = athlete.entries.findLast(e => e.cycle === paused.cycle && e.volumeDecision)?.volumeDecision.accepted;
        } else if (restart || switching && athlete.planning) newCycle();
        else if (!athlete.planning) athlete.planning = cycle(athlete, methods);
        if (paused) delete athlete.pausedGuided[config.program];
      }
      return save();
    }, programPage);
  }
  function matchesCycle(planning, config) {
    const expected = guidedDefinition({ config }, methods);
    return JSON.stringify(planning.definition) === JSON.stringify(expected);
  }
  function settings(list) {
    if (athlete) {
      add(root, "h2", "Athlete & training");
      guidedPreferences(root);
      equipmentSettings(root, ui, athlete, list);
      preferences(details(root, "Add another athlete"), ui, null, create);
    }
    if (!athlete) add(root, "a", "Set up an athlete").href = "#today";
    add(root, "h2", "On this device");
    add(root, "h3", "Install Caudex");
    add(root, "p", "Choose Install app in your browser menu, or Share → Add to Home Screen in Safari on iPhone. Wait for Offline ready before leaving Wi-Fi. Installed apps may have separate storage. Transfer a backup if needed.");
    dataControls(root, journal, athlete, run, render);
    add(root, "h3", "Developer laboratory");
    add(root, "a", "Developer playground").href = "#developer";
  }
  function newCycle() {
    athlete.cycle = nextCycleNumber(athlete);
    athlete.planning = cycle(athlete, methods);
    delete athlete.volume;
  }
  function programPage() {
    const { config, cycle, activeProgramId } = athlete;
    const selected = activeProgram(athlete);
    const planning = selected?.kind === "guided" && athlete.planning;
    add(root, "h2", "Active program");
    if (activeProgramId) {
      add(root, "h3", activeName(selected));
      const { state, prior, definition } = selected;
      const next = definition?.roles[state?.session_cursor ?? 0]?.template.displayName ??
        (prior?.decision === "advance" ? prior.nextRole : prior?.role);
      if (state?.complete) add(root, "p", "Program complete");
      else if (!athlete.workoutId && (!prior || prior.decision)) {
        add(root, "p", "Visit " + ((state?.revision ?? 0) + 1) + (next ? " · " + next : ""));
      }
      add(root, "a", "Continue on Today").href = "#today";
    } else add(root, "p", planning
      ? "Today follows your guided program, " + planning.definition.displayName + "."
      : "You track independently on Today.");
    if (selected && canSwitch(athlete)) button(root, "Stop following", () => followProgram(null), "secondary");
    const activeRotation = athlete.training?.rotation;
    if (activeRotation) add(root, "p", "In progress · " + activeRotation.name + " · " + activeRotation.role);
    const links = row(root);
    add(links, "a", "Inspect upcoming workouts").href = "#upcoming";
    add(links, "a", "Past workouts").href = "#history";
    if (planning) {
      add(root, "h3", planning.definition.displayName + " · cycle " + cycle);
      add(root, "p", config.goal + " · " + (config.frequency ?? 3) + " sessions per week · " + (config.minutes ?? 45) + " min");
      if (config.days?.length) add(root, "p", config.days.join(" · "));
      const policy = programPreference(config, config.program);
      add(root, "p", "Default progression · " + methodNames[policy.method]);
      for (const id of mainLifts(config.program)) {
        add(root, "div", names[id] + " · " + methodNames[liftPolicy(config, id).method] +
          (policy.overrides[id] ? " · override" : " · inherited"));
      }
      add(root, "a", "Set exercise overrides").href = "#exercises";
      add(root, "h3", "Coming up");
      guidedSchedule(2);
    }
    const last = athlete.entries.findLast(e => e.rotation)?.rotation;
    if (!last || last.decision) {
      guidedPreferences(details(root, "Choose or change guided program"));
      add(root, "a", "Athlete and equipment settings").href = "#settings";
    }
    programLibrary(root, athlete, ui, call, clock, rotation => manual({ rotation }));
    if (planning && Object.keys(athlete.lanes).length) {
      add(root, "h3", "Accepted guided targets");
      progressionChanges(root, Object.values(athlete.lanes).map(state => ({ state })), null, ui);
    }
  }
  function upcoming() {
    const { planning, config } = athlete;
    if (athlete.activeProgramId) {
      upcomingProgram(root, athlete, ui, clock, athlete.activeProgramId);
    } else if (planning && athlete.activeProgramId === undefined) {
      add(root, "h2", planning.definition.displayName + " · cycle " + athlete.cycle);
      add(root, "p", (config.frequency ?? 3) + " sessions per week · " + (config.minutes ?? 45) + " min budget");
      if (config.days?.length) add(root, "p", "Preferred days · " + config.days.join(", ") + " (reminders only)");
      add(root, "p", "Take rest days as needed. Only completing a turn or confirming a miss moves this order forward. Later sessions assume completion. Exercises and targets can change.");
      const misses = athlete.entries.filter(e => e.intent?.instanceId === planning.instance.id &&
        e.advanced && !e.completion && !e.deleted);
      if (misses.length) {
        const last = misses.at(-1);
        add(root, "p", "Confirmed misses this cycle · " + misses.length + " · last " +
          last.intent.roleId + " on " + new Date(last.date).toLocaleDateString());
      }
      guidedSchedule(6);
    } else {
      add(root, "p", "No active program. Choose a program or train independently on Today.");
      add(root, "a", "Open Today").href = "#today";
    }
    add(root, "a", "Manage programs").href = "#program";
  }
  function guidedSchedule(limit) {
    const { planning, preview, pending } = athlete;
    const schedule = add(root, "ol", null, "schedule");
    const future = { ...planning };
    for (let i = 0; i < limit && !future.state.completed; i++) {
      const intent = resolveNextSession({ ...future, occurrence: { id: "projection-" + i } });
      const lifts = intent.program.exercises.map(e => names[e.exerciseId]).join(", ") || "Bench and optional fly work";
      const item = add(schedule, "li");
      const status = pending ? "Awaiting review" : preview ? athlete.workoutId ? "In progress" : "Preview" : "Next";
      add(item, "strong", (i ? "Projected" : status) + " · " + (future.state.revision + 1) + " · " + intent.roleId + " · " + intent.phase);
      const selected = !i && preview && planned(preview);
      if (selected && athlete.workoutId) add(item, "small", "Starting plan · live edits on Today");
      add(item, "div", selected ? selected.map(e => (ui.names[e.exerciseId] ?? e.exerciseId) +
        " · " + e.sets.length + " sets").join(", ") : lifts);
      if (!i && !athlete.workoutId) add(item, "a", "Open on Today").href = "#today";
      const request = { ...future, intent, status: "completed" };
      future.state = acceptCheckedProgramAdvancement({ ...request, proposal: proposeProgramAdvancement(request) });
    }
    if (planning.state.completed) add(root, "p", "Cycle complete. Start your next one on Today.");
    else if (future.state.completed) add(root, "p", "End of cycle after this sequence.");
  }
  function personal(list) {
    const page = route();
    const pages = { today: "Today", settings: "Settings", program: "Programs", history: "History", upcoming: "Upcoming", progress: "Progress", exercises: "Exercises", templates: "Templates" };
    const tab = page === "templates" ? "program" : page === "upcoming" ? "history" : page;
    for (const link of document.querySelectorAll("#tabs a, .settings")) {
      link.setAttribute("aria-current", link.hash === "#" + tab ? "page" : "false");
    }
    athleteHeader(list);
    add(root, "h1", Object.hasOwn(pages, page) ? pages[page] : "Today");
    if (athlete?.workoutId && page !== "today") add(root, "a", "Return to workout", "resume").href = "#today";
    const training = page === "history" || page === "upcoming";
    if (athlete && (training || page === "templates" || page === "program")) {
      const switcher = add(root, "nav", null, "plan-switch");
      switcher.ariaLabel = training ? "Training" : "Training plans";
      for (const key of training ? ["history", "upcoming"] : ["program", "templates"]) {
        const link = add(switcher, "a", key === "program" ? "Overview" : pages[key]);
        link.href = "#" + key;
        if (key === page) link.setAttribute("aria-current", "page");
      }
    }
    if (page === "exercises") {
      const canAdd = athlete && !athlete.pending && athlete.tracking?.snapshot.workouts.find(w => w.id === athlete.workoutId)?.status !== "paused";
      const action = canAdd && {
        label: athlete.workoutId ? "Add to workout" : athlete.preview ? "Add to preview" : "Start with this exercise",
        choose: async exerciseId => {
          if (!athlete.workoutId && athlete.preview) {
            selectToday();
            return addToPreview({ ...ui, athlete, catalog }, exerciseId);
          }
          if (!athlete.workoutId) return manual({ exerciseId });
          const current = await reloadWorkout();
          selectToday();
          return addCatalogExercise({ athlete, active: current, engine, persistence, save, catalog }, exerciseId);
        },
      };
      if (athlete) add(root, "a", "Templates").href = "#templates";
      library(root, ui, {
        athlete, catalog, action,
        addToTemplate: (panel, item) => addToTemplate(panel, item, ui, athlete),
        progression: (panel, item) => {
          guidedExercisePolicy(panel, ui, athlete, item.id, newCycle);
          authoredPolicyEditor(panel, { ...ui, athlete }, item.id);
          progression(panel, item, ui, athlete, engine, methods);
        },
      });
      if (athlete?.workoutId && !canAdd) add(root, "p", "Resume your workout to add exercises.");
      if (!athlete) add(root, "a", "Set up tracking to start a workout").href = "#today";
      if (athlete?.pending) add(root, "a", "Review your last session before starting another").href = "#today";
    } else if (page === "settings") settings(list);
    else if (!athlete) {
      preferences(root, ui, null, create);
      dataControls(details(root, "Restore from a backup"), journal, athlete, run, render);
    } else if (page === "program") programPage();
    else if (page === "templates") templates(root, ui, athlete, startTemplate);
    else if (page === "upcoming") upcoming();
    else if (page === "history") {
      const history = { athlete, engine, catalog, metrics, clock, save: async next => {
        await journal.save(next, { history: true });
        await render();
      } };
      historyPage(root, athlete, { ...ui, catalog },
        !athlete.workoutId && !athlete.pending && (previous => manual({ previous })),
        (...args) => correctSet(history, ...args),
        (...args) => changeWorkout(history, ...args));
    }
    else if (page === "progress") progress(root, athlete, ui, catalog);
    else return false;
    if (athlete && !athlete.workoutId && (page === "history" || page === "progress") &&
        !athlete.entries.some(entry => entry.completion)) add(root, "a", "Go to Today").href = "#today";
    return true;
  }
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
  function lastSelected() {
    try {
      return localStorage.getItem(selectedKey) ?? (sandbox ? null : localStorage.getItem("caudex-journal-selected"));
    } catch { return null; }
  }
  async function render(selected = athlete?.id ?? lastSelected()) {
    const list = await journal.list();
    const next = list.find(a => a.id === selected) ?? list.at(-1);
    if (!sandbox && athlete && athlete.id !== next?.id) await releaseScreen();
    athlete = next;
    savedDraft = JSON.stringify(athlete?.training?.draft);
    active = null;
    const rotationNames = {};
    for (const entry of athlete?.entries ?? []) {
      for (const item of entry.rotation?.catalog ?? []) rotationNames[item.id] = item.name;
    }
    ui.names = { ...names, ...rotationNames, ...Object.fromEntries((athlete?.customExercises ?? []).map(e => [e.id, e.name])) };
    root.replaceChildren();
    if (journal.damaged?.size) {
      const warning = add(root, "p", "Damaged or incompatible journal data was isolated. Restore a verified backup in Settings. Affected IDs: " +
        [...journal.damaged].join(", "), "action-status");
      warning.role = "alert";
    }
    try {
      if (athlete) localStorage.setItem(selectedKey, athlete.id);
      else localStorage.removeItem(selectedKey);
    } catch { /* IndexedDB remains authoritative. */ }
    if (!sandbox) {
      if (personal(list)) return;
    } else {
      sandboxControls(list);
      if (!athlete) return;
    }
    await session();
  }
  function sandboxControls(list) {
    add(root, "h2", "Training journal");
    const imported = details(root, "Inspect a personal backup");
    add(imported, "p", "Load a private copy into the lab inspector for this page only. No athlete records will change.");
    const backup = field(imported, "Inspect backup file", "");
    backup.type = "file";
    backup.accept = ".json";
    backup.onchange = () => run(async () => {
      const file = backup.files[0];
      backup.value = "";
      if (!file) return;
      const copy = await decodeBackup(file);
      inspect(copy);
      add(imported, "p", "Loaded " + copy.config.name + " in the inspector. Changing the sandbox journal replaces this view.");
    });
    const choices = row(root);
    if (athlete) {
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
  }
  function reloadWorkout() {
    return engine.workflows.reloadActiveWorkout({
      hostScopeKey: athlete.id, workoutId: athlete.workoutId,
      catalog: sandbox ? catalog : workoutCatalog(athlete, catalog),
    });
  }
  function manual(options = {}) {
    if (options.rotation) selectVisit(options.rotation);
    // A preview was never accepted. Regenerate it against the new history later.
    delete athlete.preview;
    selectToday();
    return startManual({ athlete, engine, persistence, save, catalog, ...options });
  }
  async function startIndependent(exercises, source, launch) {
    if (athlete.workoutId || athlete.pending) throw new Error("Finish the current session first.");
    athlete.training = source;
    for (const { exerciseId } of exercises) includeExercise(athlete, catalog, exerciseId);
    const activeWorkout = await launch({
      catalog: workoutCatalog(athlete, catalog), scope: { hostScopeKey: athlete.id, athleteId: athlete.id },
    });
    delete athlete.preview;
    athlete.workoutId = activeWorkout.workout.id;
    selectToday();
    await save();
  }
  function startTemplate(template) {
    return startIndependent(template.exercises, { templateName: template.displayName },
      input => engine.workflows.startTemplate(template, input));
  }
  function startSuggested(item, result) {
    return startIndependent(result.recommendation.exercises, { suggestion: result },
      input => engine.startProgramWorkout(result, input));
  }
  function manualActions(work) {
    const panel = add(work, "div", null, "quick-start");
    const following = activeProgram(athlete);
    add(panel, "h2", following ? "Train independently" : "Start a workout");
    const actions = row(panel);
    button(actions, "Start empty workout", () => manual(), following ? "secondary" : "primary");
    const previous = athlete.entries.findLast(entry => entry.completion);
    if (previous) button(actions, "Repeat last workout", () => manual({ previous }), "secondary");
    add(actions, "a", "Templates").href = "#templates";
    if (athlete.preview) add(work, "p", "Starting independently replaces this preview and keeps your program position.");
  }
  async function session() {
    const { pending, planning, workoutId, preview } = athlete;
    const work = add(root, "div");
    if (sandbox) work.id = "today";
    else work.id = "session";
    if (!sandbox && !workoutId && !pending) {
      const recent = athlete.entries.findLast(e => e.rotation)?.rotation;
      if (recent && !recent.decision) {
        programLibrary(work, athlete, ui, call, clock, rotation => manual({ rotation }));
        return;
      }
      if (athlete.activeProgramId) {
        add(work, "h2", activeName(activeProgram(athlete)));
        programLibrary(work, athlete, ui, call, clock, rotation => manual({ rotation }), true);
        add(work, "a", "Upcoming sessions").href = "#upcoming";
        manualActions(work);
        return;
      }
    }
    if (pending) review(work);
    else if (workoutId) {
      active = await reloadWorkout();
      if (!active) throw new Error("Saved workout unavailable. Reload to retry.");
      if (active.workout.status === "abandoned") {
        delete athlete.workoutId;
        delete athlete.temporaryCollectionId;
        delete athlete.preview;
        return save();
      }
      if (sandbox) track(work);
      else train({ ...ui, names: { ...ui.names, ...Object.fromEntries((athlete.training?.extras ?? []).map(e => [e.id, e.name])) }, parent: work, athlete, active, engine, persistence, call, save, catalog, run });
    } else if (!planning || athlete.activeProgramId === null) {
      manualActions(work);
      const last = athlete.entries.findLast(e => !e.deleted);
      if (last?.completion) {
        add(work, "h3", "Last workout · " + new Date(last.date).toLocaleDateString());
        summary(details(work, "View sets"), last.completion, ui, last);
        add(work, "a", "View history").href = "#history";
      } else {
        add(work, "a", "Browse exercises").href = "#exercises";
      }
    } else if (planning.state.completed) {
      if (!sandbox) manualActions(work);
      add(work, "h3", "Mesocycle complete");
      button(work, "Start next mesocycle", () => {
        newCycle();
        return save();
      });
    } else if (preview) {
      prescription(work);
      if (!sandbox) manualActions(work);
    } else {
      today(work);
      if (!sandbox) {
        add(work, "a", "Upcoming sessions").href = "#upcoming";
        manualActions(work);
      }
    }
    if (!sandbox) return;
    history(root);
    inspect({ ...athlete, active: active?.workout });
  }
  async function create(input) {
    const config = sandbox ? scenario(input) : personalConfig(input);
    const id = crypto.randomUUID();
    const fresh = { id, config, cycle: 1, entries: [], lanes: {}, log: [],
      profile: { id } };
    if (!sandbox) syncLocations(fresh);
    if (config.program !== "manual") {
      Object.assign(fresh.profile, sandbox ? {
        goals: { primary: { id: config.goal } },
        locations: [{ id: "usual", equipment: equipment[config.equipment].map(equipmentId => ({ equipmentId })) }],
      } : profile(config));
      fresh.planning = cycle(fresh, methods);
    }
    if (config.seeded) {
      if (config.program !== "upper") throw new Error("The chest history seed requires Adaptive chest.");
      if (config.sessions < 3) throw new Error("The two-session seed needs at least three build sessions.");
      fresh.entries = await seedVolumeHistory();
      for (const entry of fresh.entries) {
        const intent = resolveNextSession({ ...fresh.planning, occurrence: { id: entry.completion.id } });
        const proposal = proposeProgramAdvancement({ ...fresh.planning, intent, status: "completed" });
        fresh.planning.state = acceptCheckedProgramAdvancement({ ...fresh.planning, intent, status: "completed", proposal });
      }
    }
    await journal.save(fresh);
    if (!sandbox) selectToday();
    await render(id);
  }
  async function save() {
    if (!sandbox) {
      const before = athlete.profile.exercisePreferences ?? [];
      syncProfile();
      // An unaccepted preview may now contain an excluded exercise.
      if (!athlete.workoutId && !athlete.pending &&
          JSON.stringify(before) !== JSON.stringify(athlete.profile.exercisePreferences)) delete athlete.preview;
    }
    await journal.save(athlete);
    await render();
  }
  async function run(action) {
    if (busy) return;
    busy = true;
    root.inert = true;
    root.setAttribute("aria-busy", "true");
    root.querySelector("[role=alert]")?.remove();
    try {
      await action();
    } catch (error) {
      const snapshot = athlete && { ...athlete, active: active?.workout,
        error: { name: error.name, message: error.message, code: error.code, issues: error.issues } };
      try { await render(); } catch {
        root.replaceChildren();
        button(root, "Reload journal", () => location.reload());
      }
      if (sandbox && snapshot && snapshot.id === athlete?.id) inspect(snapshot);
      const message = !sandbox && /[{}]/.test(error.message)
        ? "Couldn’t prepare this session. Check time, equipment and exercise preferences. Your last saved state is unchanged."
        : error.message;
      const alert = add(root, "p", message, "action-status");
      alert.role = "alert";
      root.prepend(alert);
      alert.scrollIntoView({ block: "center" });
    } finally {
      root.inert = false;
      root.removeAttribute("aria-busy");
      busy = false;
    }
  }
  function button(parent, title, action, style = "primary") {
    const el = add(parent, "button", title, style);
    el.onclick = () => run(action);
    return el;
  }
  function evidence() {
    return volumeEvidence(athlete, engine);
  }
  function today(parent) {
    const { planning, cycle, config } = athlete;
    const intent = resolveNextSession({ ...planning, occurrence: { id: crypto.randomUUID() } });
    add(parent, "h3", `Cycle ${cycle} · ${intent.phase} · session ${planning.state.revision + 1}`);
    add(parent, "p", planning.definition.displayName + " · " + intent.roleId +
      " · " + (intent.program.exercises.length ? intent.program.exercises.map(e => names[e.exerciseId]).join(" and ") : "Bench and optional fly work"));
    if (!sandbox) {
      startingGuidance(parent, ui, athlete, config.program, programPreference(config, config.program), config.unit ?? "lb");
      const last = athlete.entries.findLast(e => !e.deleted);
      if (last?.completion) {
        const result = last.superseded ? "History corrected · prior decisions superseded"
          : last.rotation?.decision === "hold" || last.advanced === false ? "Extra workout"
          : last.rotation ? last.rotation.name : last.manual ? "Extra workout"
          : last.acceptedProgression ? "Progression accepted" : "Previous loads kept";
        add(parent, "p", "Last workout · " + new Date(last.date).toLocaleDateString() + " · " + result);
      }
      if (last?.evaluation && !last.superseded) explanations(parent, last.evaluation, ui);
      if (config.days?.length) add(parent, "p", "Preferred days · " + config.days.join(", "));
    }
    if (!sandbox && athlete.offset) add(parent, "p", "This migrated profile uses a simulated date · " + clock.now().slice(0, 10));
    if (!sandbox) add(parent, "small", "Time and equipment below apply to this workout only. Your guided schedule stays in place.");
    if (sandbox) add(parent, "p", "Equipment and time apply only today. Simulated days advance this athlete’s clock permanently.");
    const controls = row(parent);
    const minutes = field(controls, "Minutes", config.minutes ?? 45);
    const unavailable = field(controls, "Unavailable today", "", { "": "All available",
      ...Object.fromEntries(gear().map(id => [id, id])) });
    const adaptive = !intent.program.exercises.length;
    const last = adaptive && evidence().at(-1);
    const readiness = intent.phase === "accumulation" ? field(controls, "Readiness", last?.seeded ? "high" : "",
      { "": "Unreported", high: "High", moderate: "Moderate", low: "Low" }) : null;
    const recovery = last && !last.volumeDecision && field(controls, last.manual ? "Since last chest workout" : "Since last build session", last.seeded ? "before_next" : "", {
      "": "Unreported", before_next: "Recovered", still_sore: "Still sore",
    });
    const delay = sandbox ? field(controls, "Simulate days ahead", 0) : { value: 0 };
    const actions = row(parent);
    button(actions, "Generate workout", async () => {
      if (!Number.isInteger(+delay.value) || +delay.value < 0 || +delay.value > 365 ||
          !Number.isInteger(+minutes.value) || +minutes.value < 1 || +minutes.value > 240) {
        throw new Error(sandbox ? "Enter 1–240 minutes and 0–365 whole days." : "Enter 1–240 minutes.");
      }
      athlete.offset = (athlete.offset ?? 0) + Number(delay.value) * 86400000;
      const asOf = clock.now();
      const context = { intent, minutes: +minutes.value, asOf, readiness: readiness?.value,
        equipmentIds: gear().filter(id => id !== unavailable.value) };
      if (recovery) {
        last.recovery = recovery.value;
        last.recoveryAt = asOf;
        athlete.pending = { context, volume: await reviewVolume(call, volumeInput(context)) };
        return save();
      }
      await generate(context);
    });
    button(actions, "Mark session as missed", () => {
      athlete.pending = { intent, proposal: proposeProgramAdvancement({ ...planning, intent, status: "skipped" }) };
      return save();
    }, "secondary");
  }
  function volumeInput(context) {
    return { ...context, entries: evidence(), instanceId: athlete.planning.instance.id, accepted: athlete.volume };
  }
  function configured(exerciseId, methodology) {
    return sandbox ? methodology : configureMethod(athlete, catalog.find(item => item.id === exerciseId), methodology);
  }
  function trainingHistory(forProgression = false) {
    if (sandbox) return { catalog };
    // Bound the request independently of journal size. The engine checks every
    // exercise reference, including catalog additions from older workouts.
    const entries = [];
    for (let i = athlete.entries.length - 1; i >= 0 && entries.length < 32; i--) {
      if (athlete.entries[i].completion) entries.push(athlete.entries[i]);
    }
    const resolved = new Set();
    const workouts = [];
    for (const entry of entries) {
      const workout = forEvaluation(entry.completion, forProgression ? entry.tracked : undefined);
      if (forProgression) {
        // The athlete already accepted or declined progression for these lifts.
        // Replaying them over the accepted lane could apply the decision twice.
        const reviewed = new Set(!entry.manual && !entry.superseded && entry.evaluation?.ok
          ? entry.evaluation.evaluation.exercises.map(e => e.exerciseId) : []);
        workout.exercises = workout.exercises.filter((lift, index) => {
          if (resolved.has(lift.exerciseId)) return false;
          if (!reviewed.has(lift.exerciseId)) return true;
          const member = entry.tracked?.exercises[index];
          return member && !entry.tracked.prescription.some(p =>
            p.membershipId === member.id && p.exerciseId === lift.exerciseId);
        });
        for (const id of reviewed) resolved.add(id);
      }
      if (workout.exercises.length) workouts.push(workout);
    }
    const available = new Map(catalog.map(item => [item.id, item]));
    for (const entry of entries) {
      for (const item of entry.extras ?? []) if (!available.has(item.id)) available.set(item.id, capturedExercise(item));
    }
    return { catalog: [...available.values()], history: { workouts: workouts.reverse() } };
  }
  function resolveVisitContext(context) {
    const { intent, minutes, equipmentIds } = context;
    if (!sandbox) syncProfile();
    const profile = sandbox ? { ...athlete.profile, exercisePreferences: exercisePreferences() } : athlete.profile;
    const trainingContext = {
      locationId: athlete.temporaryCollectionId ? "active" : "usual", availableMinutes: minutes,
      equipment: { removals: gear().filter(id => !equipmentIds.includes(id)) },
    };
    const requiredExerciseIds = intent.program.exercises.length
      ? intent.program.exercises.map(e => e.exerciseId) : [chestMain];
    const { resolved, issues } = call("resolveTrainingContext", {
      profile, program: intent.program.trainingContext, session: trainingContext,
      request: { requiredExerciseIds },
    });
    if (!resolved) {
      const issue = issues[0];
      if (issue.code === "context.exercise_required_excluded" && issue.exerciseId) {
        throw new Error((names[issue.exerciseId] ?? issue.exerciseId) +
          " is excluded and required for this program. Change your preferences or start an empty workout.");
      }
      throw new Error(issue.message, { cause: issues });
    }
    return { profile, trainingContext, resolved };
  }
  async function generate(context) {
    const { intent, asOf } = context;
    const { profile, trainingContext, resolved } = resolveVisitContext(context);
    const preferences = resolved.preferences.map(item => item.value);
    const excludedExerciseIds = resolved.excludedExercises.map(item => item.exerciseId);
    let realization, accessoryOmission;
    let exercises = intent.program.exercises.map(({ slotId, exerciseId, progression }) => ({
      slotId, exerciseId,
      progression: { ...progression, methodology: configured(exerciseId, progression.methodology), state: athlete.lanes[progression.stateId] },
    }));
    if (!exercises.length) {
      const mainMethod = configured(chestMain, liftMethod(athlete.config, chestMain, methods, 3));
      const accepted = athlete.lanes[laneId(athlete.config, chestMain)]?.data.exercises
        .find(item => item.exerciseId === chestMain);
      if (accepted?.estimatedOneRepMax) mainMethod.config.initialEstimatedOneRepMax = accepted.estimatedOneRepMax;
      if (accepted?.load) mainMethod.config.initialLoad = accepted.load;
      const inVolumeCatalog = id => volumeCatalog.some(e => e.id === id);
      const session = await planVolume(call, {
        ...volumeInput(context), mainMethod, rest: athlete.config.rest ?? 90,
        equipmentIds: resolved.availableEquipmentIds, minutes: resolved.hardMaximumMinutes,
        excludedIds: [...new Set([...excludedExerciseIds.filter(inVolumeCatalog), ...(context.excludedIds ?? [])])],
        preferredIds: preferences.filter(p => p.level === "preferred").map(p => p.targetId).filter(inVolumeCatalog),
      }, forEvaluation);
      if (context.excludedIds && !session.prescription.exercises.some(e => e.exerciseId !== chestMain)) {
        throw new Error("No alternative fly is available. The original prescription is unchanged.");
      }
      const primaryFirst = [...session.prescription.exercises]
        .sort((a, b) => Number(b.exerciseId === chestMain) - Number(a.exerciseId === chestMain));
      exercises = primaryFirst.map(({ exerciseId, sets }) => {
        const main = exerciseId === chestMain;
        const methodology = main ? liftMethod(athlete.config, exerciseId, methods, sets.length) : methods["double-progression"]();
        if (!main) {
          methodology.config.workingSets = sets.length;
          methodology.config.advancementCriteria.minimumSuccessfulSets = 2;
        }
        const stateId = laneId(athlete.config, exerciseId);
        return { slotId: exerciseId, exerciseId, progression: {
          stateId, methodology: configured(exerciseId, methodology), state: athlete.lanes[stateId],
        } };
      });
      realization = session.realization;
      accessoryOmission = session.plan.omitted_slots.find(slot => slot.slot_id.bytes === "accessory")?.reason;
    }

    // The chest share is settled first. Support work has separate lanes and
    // cannot displace the chosen volume or enter chest evidence.
    const { program, experience, rest = 90 } = athlete.config;
    const reduced = context.readiness === "low" || realization?.binding === "recovery_limit";
    const support = intent.phase !== "accumulation" || reduced || experience === "novice" ? []
      : program === "full-body" ? [intent.roleId === "A" ? "hinge" : "squat"]
      : program === "split" && intent.roleId === "upper" ? ["row", "press"]
      : program === "split" && intent.roleId === "lower" ? ["dumbbell-calf-raise", "dumbbell-lunge"] : [];
    const requiredCount = exercises.length;
    for (const exerciseId of support) {
      const method = liftMethod(athlete.config, exerciseId, methods, 2);
      const stateId = laneId(athlete.config, exerciseId);
      exercises.push({ slotId: exerciseId, exerciseId, progression: {
        stateId, methodology: configured(exerciseId, method), state: athlete.lanes[stateId],
      } });
    }
    const { definition, instanceId, occurrenceId, roleId, blockId, planningStateRevision } = intent;
    const slots = exercises.map(({ slotId, exerciseId, progression }, index) => ({
      id: slotId, presence: index < requiredCount ? "required" : "optional", priorityTier: index,
      selection: { fixed: { exerciseId } }, progression,
    }));
    const compositionRequest = {
      schemaVersion: 1, asOf, ...trainingHistory(),
      intent: { definitionId: definition.id, definitionVersion: Number(definition.version),
        definitionFingerprint: definition.configurationFingerprint, instanceId, occurrenceId,
        roleId, blockId, planningStateRevision, strategy: "fixed", slots },
      constraints: { availableEquipmentIds: resolved.availableEquipmentIds,
        hardMaximumMinutes: resolved.hardMaximumMinutes, excludedExerciseIds },
      preferences,
      durationEstimates: exercises.map(({ slotId, exerciseId, progression }, index) => {
        const config = progression.methodology.config;
        const sets = config.workingSets ?? config.backoff.setCount + 1;
        return { slotId, exerciseId, activity: activity(exerciseId, sets, rest, index !== 0) };
      }),
    };
    let composition = call("composeSession", compositionRequest);
    if (!composition.successful && !composition.constrained && compositionRequest.history?.workouts.length) {
      composition = call("composeSession", { ...compositionRequest, history: { workouts: [] } });
    }
    const outcome = composition.successful ?? composition.constrained;
    if (!outcome) {
      const reason = composition.searchExhausted ? "Planning reached its search limit. Try fewer lifts."
        : composition.invalid ? "Check today’s workout inputs before trying again."
        : "The required lifts do not fit. Check today’s time and equipment, or start an empty workout.";
      throw new Error(sandbox ? reason + " · " + JSON.stringify(composition) : reason, { cause: composition });
    }
    const { estimatedDurationMinutes, utilization, omittedSlotIds } = outcome.plan;
    const selected = exercises.filter(e => !omittedSlotIds.includes(e.slotId));
    const reason = intent.phase === "deload" ? "Deload · reduced work for recovery."
      : reduced ? "Reduced work for recovery."
      : accessoryOmission === "no_eligible_candidate" ? "No fly matches today’s equipment and preferences."
      : accessoryOmission ? "The minimum fly work does not fit today’s budget."
      : utilization?.reason === "eligibility" ? "Optional work unavailable with today’s equipment or exclusions."
      : omittedSlotIds.length ? "Optional work limited by time or eligibility."
      : experience === "novice" ? "Introductory workload complete."
      : realization && !support.length ? "Chest work limited to the program’s volume prescription."
      : "Planned work complete.";
    const request = {
      schemaVersion: 1, asOf, ...trainingHistory(true), athleteProfile: profile,
      program: { ...intent.program, exercises: selected }, trainingContext,
    };
    return prescribe(context, request, realization, { estimatedDurationMinutes, reason });
  }
  async function prescribe(context, request, realization, estimate) {
    const { result, historyWarning } = recommendWithHistory(call, request, names);
    if (!result.ok) throw new Error(JSON.stringify(result.issues));
    // Keep the logged engine response intact. Only new proposals use today's load bounds.
    const proposed = structuredClone(result);
    let adjusted = false;
    if (!sandbox) for (const lift of proposed.recommendation.exercises) {
      const item = catalog.find(item => item.id === lift.exerciseId);
      if (constrainSets(athlete, item, lift.sets)) adjusted = true;
    }
    athlete.preview = { context, result: proposed, realization, historyWarning, estimate, adjusted };
    await save();
  }
  function prescription(parent) {
    const { context, result, realization } = athlete.preview;
    if (athlete.preview.historyWarning) add(parent, "p", athlete.preview.historyWarning);
    const date = sandbox ? context.asOf.slice(0, 10) : new Date(context.asOf).toLocaleDateString();
    add(parent, "h3", `${context.intent.phase} · ${context.minutes} min · ${date}`);
    const estimate = athlete.preview.estimate;
    const changed = athlete.preview.changes?.some(row => row.custom);
    if (estimate) add(parent, "p", (changed ? "Original plan · " : "") + `Estimated ${estimate.estimatedDurationMinutes} of ${context.minutes} min · ${estimate.reason}`);
    let collect;
    if (!sandbox) {
      add(parent, "p", "Proposed workout · Your program stays here until you review the results.");
      if (athlete.preview.adjusted) add(parent, "p", "Loads adjusted for available equipment.");
      collect = customize(parent, { ...ui, athlete, catalog });
    } else for (const exercise of result.recommendation.exercises) {
      add(parent, "h4", names[exercise.exerciseId]);
      for (const set of exercise.sets) add(parent, "p", metrics(set.targetMetrics));
      if (realization && ["fly", "db-fly"].includes(exercise.exerciseId) && !context.excludedIds && !excluded(athlete.config.fly).length) {
        button(parent, "Substitute fly", () => generate({ ...context, excludedIds: [exercise.exerciseId] }), "secondary");
      }
    }
    if (realization) add(parent, "p", (changed ? "Original plan · " : "") + `Accessory volume · ${sandbox ? realization.binding : realization.binding.replaceAll("_", " ")} · ${realization.actual_sets} sets`);
    if (sandbox) details(parent, "Prescription and explanation trace", result);
    else {
      add(parent, "p", "Default rest · " + (athlete.config.rest ?? 90) + " seconds");
      if (context.excludedIds) add(parent, "p", "Recomposed without " + context.excludedIds.map(id => names[id]).join(", "));
      explanations(parent, result, ui);
    }
    const actions = row(parent);
    button(actions, "Accept & start", async () => {
      if (sandbox) {
        const workout = await engine.startProgramWorkout(result, {
          catalog, scope: { hostScopeKey: athlete.id, athleteId: athlete.id },
        });
        athlete.workoutId = workout.workout.id;
      } else {
        collect();
        await startCustomized({ athlete, engine, persistence, catalog });
        window.scrollTo(0, 0);
      }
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
      if (sandbox) details(parent, "Evidence and proposed target", pending.volume);
      const actions = row(parent);
      for (const action of ["accept", "reject"]) {
        button(actions, action === "accept" ? "Accept volume" : "Reject volume", async () => {
          athlete.volume = decideVolume(call, pending.volume, action);
          evidence().at(-1).volumeDecision = { evidenceVersion: 2, proposal, action, accepted: athlete.volume };
          delete athlete.pending;
          await journal.save(athlete);
          athlete.revision++;
          await generate(pending.context);
        }, action === "accept" ? "primary" : "secondary");
      }
      if (!sandbox) button(actions, "Return to Today", () => {
        delete athlete.pending;
        return save();
      }, "secondary");
      return;
    }
    const { evaluation, proposal, intent, completion } = pending;
    const hasTargets = evaluation?.ok === true && evaluation.progressionStateProposals?.length > 0;
    add(parent, "h3", completion ? "Review workout" : "Mark session as missed?");
    if (!sandbox || !completion) {
      const state = proposal.nextState;
      const next = state.completed ? null : resolveNextSession({
        ...planning, state, occurrence: { id: crypto.randomUUID() },
      });
      add(parent, "p", planning.definition.displayName + " · session " + (planning.state.revision + 1) + " · " + intent.roleId + " · " + intent.phase);
      add(parent, "p", next ? "Next · session " + (state.revision + 1) + " · " + next.roleId + " · " + next.phase
        : "This ends the cycle. Start the next cycle on Today when ready.");
      if (!completion) add(parent, "p", "Confirm only if you did not train. This counts as a missed session in your schedule. No workout, volume or load change is recorded." +
        (sandbox ? "" : " If you trained but forgot to log it, choose Return to session, then History → Add previous session."));
    }
    if (!sandbox && completion) {
      window.scrollTo(0, 0);
      summary(details(parent, "Workout summary"), completion, ui, pending);
      const lifts = athlete.preview.result.recommendation.exercises;
      const targets = details(parent, "Scheduled targets for this workout");
      for (const lift of lifts) {
        add(targets, "strong", ui.names[lift.exerciseId] ?? lift.exerciseId);
        for (const set of lift.sets) add(targets, "p", metrics(set.targetMetrics));
      }
      if (hasTargets) {
        add(parent, "h4", "Targets for the next time you train these lifts");
        progressionChanges(parent, evaluation.progressionStateProposals, athlete.lanes, ui);
        add(parent, "small", "Save workout applies these targets when the lifts return. The next workout depends on your schedule and available equipment.");
      }
      explanations(parent, evaluation, ui);
      if (!evaluation?.ok) {
        add(parent, "p", "Progression unavailable for these results. Saving keeps your current targets.");
      } else if (!hasTargets) {
        add(parent, "p", "No target changes proposed. Saving keeps your current targets.");
      }
    }
    if (sandbox) add(parent, "p", `${intent.phase} · program revision ${planning.state.revision} → ${proposal.nextState.revision}`);
    if (sandbox && evaluation) {
      for (const explanation of evaluation.explanations ?? []) {
        add(parent, "p", explanation.message ?? explanation.code);
      }
      if (!evaluation.ok) add(parent, "p", JSON.stringify(evaluation.issues));
      for (const lane of evaluation.progressionStateProposals ?? []) {
        add(parent, "h4", names[lane.stateId]);
        add(parent, "pre", JSON.stringify({ before: athlete.lanes[lane.stateId] ?? "Initial", proposed: lane.state }, null, 2));
      }
    }
    if (sandbox) {
      if (pending.evaluationError) details(parent, "Evaluation error", pending.evaluationError);
      details(parent, "Full decision and proposal", pending);
    }
    const actions = row(parent);
    const accept = async (progress, advance = true) => {
      if (advance) planning.state = acceptCheckedProgramAdvancement({ ...planning, intent, status: completion ? "completed" : "skipped", proposal });
      if (progress) for (const lane of evaluation.progressionStateProposals) athlete.lanes[lane.stateId] = lane.state;
      const decisionTime = clock.now();
      athlete.entries.push({ ...pending, cycle: athlete.cycle, phase: intent.phase, advanced: advance,
        date: completion?.completedAt ?? decisionTime, ...(advance && { resolvedAt: decisionTime }),
        prescription: athlete.preview?.result.recommendation, acceptedProgression: progress,
        ...(!sandbox && athlete.preview ? { estimatedDurationMinutes: athlete.preview.estimate?.estimatedDurationMinutes,
          historyWarning: athlete.preview.historyWarning, context: athlete.preview.context, realization: athlete.preview.realization,
          explanations: athlete.preview.result.explanations, metadata: athlete.preview.result.metadata } : {}) });
      if (completion) delete athlete.temporaryCollectionId;
      delete athlete.pending;
      delete athlete.preview;
      await save();
    };
    if (!completion) {
      button(actions, "Confirm missed session", () => accept(false));
      button(actions, "Return to session", () => { delete athlete.pending; return save(); }, "secondary");
      return;
    }
    button(actions, "Save workout", () => accept(hasTargets));
    if (hasTargets) button(actions, "Save and keep targets", () => accept(false), "secondary");
    if (!sandbox) {
      add(parent, "small", "Saving completes this scheduled session and keeps your sets in History.");
      const extra = add(parent, "article");
      add(extra, "h4", "Want to repeat this scheduled session?");
      add(extra, "p", "An extra workout keeps session " + (planning.state.revision + 1) + " · " + intent.roleId +
        " next and leaves saved targets unchanged. Your sets still count in History and can affect volume, recovery estimates and future recommendations.");
      button(extra, "Save as extra workout", () => accept(false, false), "secondary");
    }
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
  if (!sandbox) window.addEventListener("hashchange", () => {
    if (document.querySelector("#training").hidden) return;
    window.scrollTo(0, 0);
    if (!busy) run(async () => {
      if (await leaveWorkout()) await render();
      else window.history.replaceState(null, "", "#today");
    }).then(() => {
      const heading = root.querySelector("h1");
      if (heading) {
        heading.tabIndex = -1;
        heading.focus({ preventScroll: true });
      }
    });
  });
  await render();
  if (!sandbox) {
    // Preserve unsubmitted fields when returning from the lock screen.
    async function checkFreshness() {
      if (busy || document.hidden || !athlete) return;
      const current = athlete;
      let message;
      try {
        if (!await journal.stale(current.id)) return;
        message = "This athlete changed in another tab. Reload before editing.";
      } catch {
        message = "Cannot verify local storage. Reload before editing.";
      }
      if (busy || athlete !== current || root.querySelector("[role=alert]")) return;
      const warning = add(root, "p", message, "action-status");
      warning.role = "alert";
      button(warning, "Reload journal", () => location.reload());
      root.prepend(warning);
    }
    document.addEventListener("visibilitychange", checkFreshness);
    window.addEventListener("pageshow", checkFreshness);
  }
}
