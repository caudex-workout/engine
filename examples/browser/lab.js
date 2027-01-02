import { plateauRequests } from "./plateaus.js";
import {
  acceptCheckedProgramAdvancement, defineAthleteProfile, defineProgram, diffAthleteProfiles,
  instantiateProgram, programs, proposeProgramAdvancement, resolveNextSession,
  toAdaptiveGoals, validateProgram,
} from "@caudex-workout/engine";

const query = new URL(import.meta.url).search;
const json = (value) => JSON.stringify(value, null, 2);
const id = (bytes) => ({ bytes });

async function asset(name) {
  const response = await fetch(`./${name}.json${query}`);
  if (!response.ok) throw new Error(`Could not load ${name} (${response.status})`);
  return response.json();
}

// Imported JSON can select only a pure operation. In particular, it cannot
// invoke a workflow, write a store, or dispose of the shared runtime.
const direct = [
  "recommendSession", "evaluatePerformance", "recommendProgram", "evaluateProgram",
  "resolveTrainingContext",
  "rankExercises", "findSubstitutes", "reviewPreferences", "reviewPlateaus", "composeSession",
  "calculateVolume", "estimateVolume", "adaptVolume", "validateProgramDefinition",
  "instantiateProgram", "prepareProgram", "instantiateRecommendation", "instantiateTemplate",
  "applyTrackingCommand", "applyTrackingBatch", "completeForEvaluation",
  "exportPortable", "validatePortableImport", "listMethodologies", "listCapabilities",
  "describeMethodology", "validateMethodologyConfiguration", "validateMethodologyState",
];
const helpers = {
  defineAthleteProfile,
  diffAthleteProfiles: ({ before, after }) => diffAthleteProfiles(before, after),
  toAdaptiveGoals, defineProgram, validateProgram,
  instantiateStructuralProgram: ({ definition, options }) => instantiateProgram(definition, options),
  resolveNextSession, proposeProgramAdvancement,
  acceptProgramAdvancement: acceptCheckedProgramAdvancement,
};
const operations = [...direct, ...Object.keys(helpers)];

function samples(engine, request, { compositionRequest, volumeDemoRequest }) {
  const { schemaVersion, asOf, catalog, methodology, methodologyState, athleteProfile: profile } = request;
  const { minExercises, maxExercises, maxSets, ...session } = request.trainingContext;
  const contextInput = { profile, session };
  const exerciseId = catalog[0].id;
  const validation = { methodologyId: methodology.id, configurationSchemaVersion: methodology.configVersion, config: methodology.config };
  const strategy = { id: "caudex.fixed-session", versionRequirement: "0.1.0", configVersion: 1, config: {} };
  const program = { strategy, exercises: [{
    slotId: "press", exerciseId, progression: { stateId: "press-lane", methodology: { ...methodology, versionRequirement: "0.1.0" } },
  }] };
  const programInput = { schemaVersion, asOf, catalog: [{ id: exerciseId }], program };
  const definition = programs.presets.asynchronousUpperLower({ id: "lab", version: "1", strategy });
  const { configurationFingerprint, ...blueprint } = definition;
  const options = { instanceId: "lab-run", athleteId: profile.id, lifecycle: "active" };
  const planning = { definition, ...instantiateProgram(definition, options), occurrence: { id: "first" } };
  const advancement = { ...planning, intent: resolveNextSession(planning), status: "completed" };

  const scope = { hostScopeKey: "lab" };
  const workoutId = "trial";
  const startWorkout = { metadata: { commandId: "start", occurredAt: asOf }, workoutId, scope, startedAt: asOf };
  const command = { startWorkout };
  const snapshot = { workouts: [], exerciseCatalog: [{ exerciseId, availability: "active" }] };
  const ids = { workoutId, membershipIds: ["lift"], setIds: ["one"] };
  const start = { schemaVersion, catalog, scope, ids, createdAt: asOf };
  const completedWorkout = {
    id: workoutId, startedAt: asOf, completedAt: asOf,
    exercises: [{ exerciseId, sets: Array.from({ length: 3 }, (_, i) => ({
      id: `set-${i}`, kind: "working", status: "completed",
      actualMetrics: [
        { code: "load", value: { amount: "65", unit: "lb" } },
        { code: "repetitions", value: { amount: "12", unit: "count" } },
      ],
    })) }],
  };
  const evaluation = { schemaVersion, asOf, catalog, completedWorkout, history: { workouts: [completedWorkout] } };
  const portable = { schemaVersion, exportedAt: asOf, catalogReferences: [{ ...scope, exerciseId, catalogId: "local", catalogVersion: "1" }], completedWorkouts: [{ ...scope, workout: completedWorkout }] };
  const location = { locationId: "gym", roleId: "press" };

  const authored = async () => ({
    definition: engine.validateProgramDefinition({ definition: await asset("upper-lower") }).normalizedDefinition,
    ...options, configuration: {},
  });
  const library = (program_library) => engine.adaptVolume({ version: 1, operation: { program_library } }).result.program_library;
  return {
    reviewPlateaus: {
      instance_id: id("build"), revision: 3,
      lifts: [{ exercise_id: id("bench"), adherence: { numerator: 3, denominator: 3 },
        observations: [1, 2, 3].map(revision => ({
          revision, technique: id("top"), equipment: id("barbell"),
          row: { source: { workout_id: "workout-" + revision, exercise_index: 0, set_index: 0,
            set_id: null, seconds: 86400 * revision }, reps: 5, load_grams: 100000,
            volume_gram_reps: 500000, e1rm_grams: 120000, rpe_tenths: 90, rir_tenths: null, target_met: revision === 1 },
        })) }],
    },
    recommendSession: request,
    evaluatePerformance: { ...evaluation, methodology, methodologyState },
    recommendProgram: programInput,
    evaluateProgram: () => ({ ...evaluation, recommendation: engine.recommendProgram(programInput).recommendation }),
    rankExercises: { catalog: compositionRequest.catalog, role: { movementPatterns: ["horizontal-push"] } },
    findSubstitutes: { catalog: compositionRequest.catalog, exerciseId, role: { movementPatterns: ["horizontal-push"] } },
    composeSession: compositionRequest,
    calculateVolume: volumeDemoRequest,
    estimateVolume: { catalog, work: [{ exerciseId, kind: "working", setCount: 3 }] },
    reviewPreferences: {
      version: 1, asOfDay: 30, exerciseId, ...location,
      opportunities: [10, 15, 20, 25].map((day) => ({
        day, ...location, opportunityId: `o-${day}`, workoutId: `w-${day}`, recommendationId: `r-${day}`,
        revision: 1, recommendedId: "bench-press", actualId: exerciseId, reason: "voluntary",
      })),
    },
    validateProgramDefinition: async () => ({ definition: await asset("upper-lower") }),
    instantiateProgram: authored,
    prepareProgram: async () => {
      const { example } = library({ example: { id: "full_body_2", version: 1, equipment: "barbell" } });
      const { saved } = library({ instantiate: example });
      return {
        saved: engine.instantiateProgram(await authored()), catalogId: "caudex.barbell", catalogVersion: 1,
        snapshot: { as_of: id(asOf), catalog: saved.catalog },
        constraints: { available_equipment_ids: saved.equipment_ids },
      };
    },
    instantiateRecommendation: () => {
      const recommendationResult = engine.recommendSession(request);
      const setIds = recommendationResult.recommendation.exercises[0].sets.map((_, i) => `set-${i}`);
      return { ...start, recommendationResult, ids: { ...ids, setIds }, acceptedRecommendationId: "accepted" };
    },
    instantiateTemplate: { ...start, template: {
      schemaVersion, id: "example", displayName: "Press", revision: 1,
      exercises: [{ exerciseId, sets: [{ kind: "working" }] }],
    } },
    applyTrackingCommand: { schemaVersion, snapshot, command },
    applyTrackingBatch: { schemaVersion, snapshot, commands: [command, { addExercise: {
      metadata: { commandId: "add", occurredAt: asOf }, scope, workoutId, expectedRevision: 1,
      membershipId: "lift", exerciseId, anchor: { end: {} },
    } }] },
    completeForEvaluation: { schemaVersion, catalog, workout: {
      ...completedWorkout, scope, revision: 5, status: "completed",
      exercises: [{ id: "lift", ...completedWorkout.exercises[0] }],
    } },
    exportPortable: portable,
    validatePortableImport: { schemaVersion, mode: "merge", conflictPolicy: "reject", dryRun: true, document: portable },
    listMethodologies: null, listCapabilities: null, describeMethodology: methodology.id,
    validateMethodologyConfiguration: validation, validateMethodologyState: { ...validation, state: { schemaVersion, data: { exercises: [] } } },
    defineAthleteProfile: profile,
    diffAthleteProfiles: { before: profile, after: { ...profile, revision: 1, schedule: { preferredSessionsPerWeek: 2 } } },
    resolveTrainingContext: contextInput,
    toAdaptiveGoals: () => {
      const { resolved, issues } = engine.resolveTrainingContext(contextInput);
      if (!resolved) throw new Error(issues[0].message);
      return resolved;
    },
    defineProgram: blueprint, validateProgram: definition, instantiateStructuralProgram: { definition, options },
    resolveNextSession: planning, proposeProgramAdvancement: advancement,
    acceptProgramAdvancement: { ...advancement, proposal: proposeProgramAdvancement(advancement) },
  };
}

async function adaptiveSample(engine, kind) {
  const { compose, evaluate, workouts, prescribed } = await asset("adaptive");
  const history = { workouts };
  const snapshot = { ...compose.snapshot, history, prescribed };
  const operations = {
    compose, evaluate, observe: snapshot,
    prepare: {
      snapshot, instance_id: evaluate.instance_id, window: evaluate.window, muscle_id: evaluate.target.muscle_id,
      exposures: evaluate.exposures.map(({ sequence, window, workout_id, performance, attribution, feedback }) =>
        ({ sequence, window, workout_id, performance, attribution, feedback })),
    },
    compare: { version: 1, baseline: compose, scenarios: [
      { id: id("short"), delta: { budget_minutes: 30 } },
      { id: id("unavailable"), delta: { exclude: id("bench") } },
      { id: id("emphasis"), delta: { priority: { muscle_id: id("chest"), weight: 5 } } },
    ] },
    estimate: { exercise_id: id("bench"), target_reps: 5, target_rir: 2, as_of: evaluate.as_of, catalog: snapshot.catalog, history },
    plateau_rows: { exercise: { id: id("bench") }, history, window: { start: 0, end: 2000000000 } },
    program_library: { list: {} },
    check_bounds: { policy: { max_repetitions: 8 }, exercises: [{ exercise_id: "row", sets: [{
      kind: "working", targetMetrics: [{ code: "repetitions", value: { amount: "9", unit: "count" } }],
    }] }] },
  };
  if (kind === "resolve") {
    const { proposal } = engine.adaptVolume({ version: 1, operation: { evaluate } }).result;
    operations.resolve = { inputs: evaluate, proposal, choice: { action: "reject" } };
  }
  return { version: 1, detail: "detailed", operation: { [kind]: operations[kind] } };
}

function download(name, value) {
  const url = URL.createObjectURL(new Blob([json(value)], { type: "application/json" }));
  const link = document.createElement("a");
  link.download = `caudex-${name}.json`;
  link.href = url;
  link.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}

function changes(before, after) {
  const rows = [];
  function compare(a, b, path) {
    if (a === b || rows.length >= 100) return;
    if (a && b && typeof a === "object" && typeof b === "object" && Array.isArray(a) === Array.isArray(b)) {
      for (const key of new Set([...Object.keys(a), ...Object.keys(b)])) {
        compare(a[key], b[key], `${path}/${key.replaceAll("~", "~0").replaceAll("/", "~1")}`);
      }
    } else {
      rows.push({ path, before: a, after: b });
    }
  }
  compare(before, after, "");
  return rows;
}

function policyVersions(run) {
  const versions = {};
  function visit(value, path) {
    if (!value || typeof value !== "object") return;
    for (const [key, item] of Object.entries(value)) {
      const location = `${path}/${key}`;
      if (/version(requirement)?$/i.test(key) && (typeof item === "number" || typeof item === "string")) {
        versions[location] = item;
      } else visit(item, location);
    }
  }
  visit(run, "");
  return versions;
}

export function mountLab(root, engine, request, examples) {
  root.innerHTML = `
    <h2>Programming laboratory</h2>
    <p class="program-intro">Selecting an operation or sample runs an independent fixture. Loading a recorded call or file only fills the editor. Pin a response, edit JSON and run again to compare. Changes in requests alone do not imply a different engine decision. For a detailed decision trace, choose adaptVolume and compare.</p>
    <details class="raw-result"><summary>Current athlete · accepted state, proposals and command history</summary>
      <pre id="lab-athlete"></pre>
      <div class="actions">
        <label>Recorded call <select id="lab-calls"></select></label>
        <button class="secondary" id="lab-load">Load recorded call</button>
      </div>
    </details>
    <p class="actions">
      <label>Public operation <select id="lab-operation"></select></label>
      <label hidden>Adaptive sample to restore <select id="lab-adaptive"></select></label>
      <button class="secondary" id="lab-reset">Restore sample</button>
    </p>
    <label class="editor-label" for="lab-input">JSON input · no arguments use null</label>
    <textarea spellcheck="false" id="lab-input" style="min-height:16rem"></textarea>
    <div class="actions">
      <button class="primary" id="lab-run">Run operation</button>
      <button class="secondary" id="lab-pin">Pin baseline</button>
      <button class="secondary" id="lab-clear">Clear baseline</button>
    </div>
    <p id="lab-status" class="action-status" role="status"></p>
    <details class="raw-result" id="lab-diff" hidden open><summary>Changes from baseline · response first, then input · first 100 differences</summary><pre></pre></details>
    <details class="raw-result" id="lab-trace" hidden><summary>Decision trace and explanations</summary><pre></pre></details>
    <details class="raw-result" open><summary>Last response or error</summary><pre id="lab-output"></pre></details>
    <h3>Reproduction files</h3>
    <label>Import a fixture or diagnostic <input type="file" id="lab-file" accept=".json,application/json"></label>
    <p class="program-intro">Import loads an input only. Run it to compare with the saved result. Exports use the last run. Only unchanged examples include full data by default.</p>
    <p><label><input type="checkbox" id="lab-private" autocomplete="off"> Include edited or recorded input, output and errors, which may contain personal training history</label></p>
    <p><label><input type="checkbox" id="lab-history" autocomplete="off"> Also include this athlete’s full state and command history in diagnostics</label></p>
    <div class="actions">
      <button class="secondary" id="lab-save">Export replay fixture</button>
      <button class="secondary" id="lab-diagnostic">Export diagnostics</button>
    </div>
    <p id="lab-notice" class="action-status" role="status"></p>`;
  const el = (name) => root.querySelector(`#lab-${name}`);
  const select = el("operation");
  const adaptive = el("adaptive");
  const editor = el("input");
  const calls = el("calls");
  const examplesByName = samples(engine, request, examples);
  for (const name of operations) select.add(new Option(name, name));
  for (const name of ["compare", "compose", "observe", "estimate", "prepare", "evaluate", "resolve", "program_library", "plateau_rows", "check_bounds"]) {
    adaptive.add(new Option(name, name));
  }
  let last, lastText, baseline, athlete, sampleText, generation = 0;
  let replayable = [];
  // Keep the manifest for the loaded page even if a deployment changes during a session.
  const build = asset("build").catch(() => null);
  function clearConsent() {
    el("private").checked = false;
    el("history").checked = false;
    el("notice").textContent = "";
  }
  function renderDiff() {
    el("diff").hidden = !baseline || !last;
    el("clear").disabled = !baseline;
    if (!baseline || !last) {
      el("diff").querySelector("pre").textContent = "";
      return;
    }
    const response = ({ output, error }) => ({ output, error });
    const differences = changes(response(baseline), response(last));
    el("status").textContent += differences.length ? " Response changed from baseline." : " Response unchanged from baseline.";
    const request = ({ input, rawInput }) => ({ input, rawInput });
    el("diff").querySelector("pre").textContent = json([...differences, ...changes(request(baseline), request(last))].slice(0, 100));
  }
  function run() {
    const operation = select.value;
    clearConsent();
    el("pin").disabled = false;
    last = { operation };
    lastText = editor.value;
    try {
      const input = JSON.parse(editor.value);
      last.input = input;
      if (["listCapabilities", "listMethodologies"].includes(operation) && input !== null) {
        throw new Error("This operation takes no arguments. Enter null.");
      }
      last.output = direct.includes(operation) ? engine[operation](input) : helpers[operation](input);
      el("status").textContent = `${operation} returned. Inspect the response for issues or rejected proposals.`;
    } catch (error) {
      if (!Object.hasOwn(last, "input")) last.rawInput = editor.value;
      last.error = { name: error.name, message: error.message, code: error.code, status: error.status, issues: error.issues };
      el("status").textContent = `${operation} failed · ${error.message}`;
    }
    el("output").textContent = json(last.output ?? last.error ?? null);
    const trace = last.output?.trace ?? last.output?.explanations;
    el("trace").hidden = !trace;
    el("trace").querySelector("pre").textContent = trace ? json(trace) : "";
    renderDiff();
  }
  function load(operation, text, expected) {
    select.value = operation;
    adaptive.parentElement.hidden = operation !== "adaptVolume";
    baseline = expected;
    editor.value = text;
    sampleText = undefined;
    clearConsent();
    el("status").textContent = "Input loaded. Run to update the response.";
    clearResponse();
  }
  function clearResponse() {
    last = undefined;
    el("pin").disabled = true;
    el("trace").querySelector("pre").textContent = "";
    el("output").textContent = "";
    el("trace").hidden = true;
    renderDiff();
  }
  async function restore() {
    const token = ++generation;
    const name = select.value;
    load(name, "");
    editor.disabled = true;
    el("run").disabled = true;
    try {
      const sample = examplesByName[name];
      const input = name === "adaptVolume" ? await adaptiveSample(engine, adaptive.value)
        : typeof sample === "function" ? await sample() : sample;
      if (generation !== token) return;
      sampleText = json(input);
      editor.value = sampleText;
      run();
    } catch (error) {
      if (generation === token) el("status").textContent = error.message;
    } finally {
      if (generation === token) editor.disabled = el("run").disabled = false;
    }
  }
  function replay(record) {
    const operation = record.operation;
    if (!operations.includes(operation)) throw new Error("This operation cannot be replayed directly.");
    const input = Object.hasOwn(record, "input") ? record.input : record.payload;
    const text = json(input) ?? record.rawInput;
    if (typeof text !== "string") throw new Error("The file does not include a replayable input.");
    ++generation;
    editor.disabled = el("run").disabled = false;
    const { output, error } = record;
    load(operation, text, output !== undefined || error ? { operation, input, output, error, rawInput: record.rawInput } : undefined);
    if (operation === "adaptVolume") {
      adaptive.value = Object.keys(input?.operation ?? {})[0];
      if (adaptive.selectedIndex < 0) adaptive.selectedIndex = 0;
    }
  }

  select.onchange = adaptive.onchange = el("reset").onclick = restore;
  editor.oninput = () => {
    generation++;
    clearConsent();
    clearResponse();
    el("status").textContent = "Edited. Run again before comparing or exporting.";
  };
  el("run").onclick = run;
  el("pin").onclick = () => {
    if (!last) return;
    baseline = last;
    renderDiff();
    el("status").textContent = "Baseline pinned. Edit the input and run again.";
  };
  el("clear").onclick = () => {
    baseline = undefined;
    renderDiff();
    el("status").textContent = last
      ? "Baseline cleared. Current response retained."
      : "Baseline cleared. Run to update the response.";
  };
  let importGeneration = 0;
  el("file").onchange = async (event) => {
    const [file] = event.target.files;
    event.target.value = "";
    if (!file) return;
    const token = generation;
    const attempt = ++importGeneration;
    try {
      if (file.size > 16 * 1024 * 1024) throw new Error("Import limit is 16 MiB.");
      const record = JSON.parse(await file.text());
      if (generation === token && importGeneration === attempt) replay(record.run ?? record);
    } catch (error) {
      if (generation === token && importGeneration === attempt) el("notice").textContent = error.message;
    }
  };
  el("load").onclick = () => {
    try { replay(replayable[calls.value]); }
    catch (error) { el("notice").textContent = error.message; }
  };
  async function save(diagnostic) {
    const full = editor.value === sampleText || el("private").checked;
    if (!last || editor.value !== lastText) {
      el("notice").textContent = "Run the current input first.";
      return;
    }
    if (!full && !diagnostic) {
      el("notice").textContent = "A fixture needs the exact input. Opt in to include edited or recorded data.";
      return;
    }
    const record = full ? last : { operation: last.operation, redacted: true, failed: Boolean(last.error) };
    const report = {
      schemaVersion: 1, run: record, policyVersions: full ? policyVersions(record) : undefined,
      reproduction: full ? "Import this file in the programming laboratory and run the operation." : "Input and response withheld by the user.",
      athlete: diagnostic && el("history").checked ? athlete : undefined,
    };
    try {
      if (diagnostic) {
        report.build = await build ?? await asset("build");
        const revision = new URLSearchParams(query).get("rev");
        if (revision && report.build.revision !== revision) throw new Error("Build changed. Reload before reporting.");
      }
      download(diagnostic ? "diagnostics" : "fixture", report);
      el("notice").textContent = (full ? "Exported the exact run." : "Run details withheld.")
        + (report.athlete ? " Athlete history included." : " No separate athlete history included.");
    } catch (error) {
      el("notice").textContent = error.message;
    }
  }
  el("save").onclick = () => save(false);
  el("diagnostic").onclick = () => save(true);
  el("load").disabled = true;
  restore();
  return (snapshot) => {
    clearConsent();
    if (athlete && athlete.id !== snapshot?.id) {
      el("notice").textContent = "Inspector changed. The independent editor still contains the previous input. Load a call to replace it.";
    }
    // Derived reviews are replay choices, never part of the recorded log.
    athlete = snapshot;
    let reviews = [];
    if (snapshot?.entries && snapshot.log) {
      try {
        reviews = plateauRequests(snapshot, engine).map(input => ({ operation: "reviewPlateaus", input }));
      } catch {
        el("notice").textContent = "Could not project this snapshot for plateau review.";
      }
    }
    el("athlete").textContent = json(snapshot ?? null);
    calls.replaceChildren();
    replayable = (athlete?.log ?? []).filter(record => operations.includes(record.operation));
    const recordedCount = replayable.length;
    replayable.push(...reviews);
    replayable.forEach(({ operation }, index) => {
      const prefix = index < recordedCount ? (index + 1) + "." : "Derived from current evidence ·";
      calls.add(new Option(`${prefix} ${operation}`, String(index)));
    });
    calls.selectedIndex = (recordedCount || calls.length) - 1;
    el("load").disabled = calls.length === 0;
  };
}
