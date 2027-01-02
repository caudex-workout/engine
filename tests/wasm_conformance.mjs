import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const [wasmPath, fixturePath] = process.argv.slice(2);
if (!wasmPath || !fixturePath) {
  throw new Error("usage: node wasm_conformance.mjs MODULE.wasm REQUEST.json");
}

const wasmBytes = await readFile(wasmPath);
const module = await WebAssembly.compile(wasmBytes);
const imports = WebAssembly.Module.imports(module);
if (imports.length !== 0) {
  throw new Error(`freestanding module unexpectedly imports ${imports.length} values`);
}

const { exports } = await WebAssembly.instantiate(module, {});
const requiredExports = [
  "memory",
  "caudex_abi_version",
  "caudex_runtime_execute",
  "caudex_wasm_alloc",
  "caudex_wasm_free",
  "caudex_wasm_runtime_create",
  "caudex_wasm_runtime_destroy",
];
for (const name of requiredExports) {
  if (!(name in exports)) throw new Error(`missing WASM export: ${name}`);
}
if (exports.caudex_abi_version() !== 2) {
  throw new Error("unexpected ABI version");
}

const request = new Uint8Array(await readFile(fixturePath));
const runtime = exports.caudex_wasm_runtime_create();
const requestPointer = exports.caudex_wasm_alloc(request.length);
const requiredPointer = exports.caudex_wasm_alloc(4);
const maximumPointer = exports.caudex_wasm_alloc(4 * 1024 * 1024 + 1024);
if (maximumPointer === 0) {
  throw new Error("WASM allocation rejected the execution-envelope limit");
}
exports.caudex_wasm_free(maximumPointer, 4 * 1024 * 1024 + 1024);
if (exports.caudex_wasm_alloc(4 * 1024 * 1024 + 1025) !== 0) {
  throw new Error("WASM allocation exceeded the execution-envelope limit");
}
if (!runtime || !requestPointer || !requiredPointer) {
  throw new Error("WASM allocation or runtime creation failed");
}

const expectedFingerprint =
  "acc27989785258bff14df982a222e277e9b51bfed565c363d1f3300277fabe47";

new Uint8Array(exports.memory.buffer, requestPointer, 1)[0] = "{".charCodeAt(0);
if (
  exports.caudex_runtime_execute(
    runtime,
    requestPointer,
    1,
    0,
    0,
    requiredPointer,
  ) !== 3
) {
  throw new Error("malformed JSON did not become INVALID_REQUEST");
}
if (
  exports.caudex_runtime_execute(
    0,
    requestPointer,
    request.length,
    0,
    0,
    requiredPointer,
  ) !== 1
) {
  throw new Error("null runtime did not become INVALID_ARGUMENT");
}

function execute() {
  new Uint8Array(exports.memory.buffer, requestPointer, request.length).set(request);
  new Uint8Array(exports.memory.buffer, requiredPointer, 4).fill(0);
  const sizingStatus = exports.caudex_runtime_execute(
    runtime,
    requestPointer,
    request.length,
    0,
    0,
    requiredPointer,
  );
  if (sizingStatus !== 7) throw new Error(`WASM sizing failed with status ${sizingStatus}`);
  const resultLength = new DataView(exports.memory.buffer).getUint32(requiredPointer, true);
  const resultPointer = exports.caudex_wasm_alloc(resultLength);
  if (!resultPointer) throw new Error("WASM result allocation failed");
  const status = exports.caudex_runtime_execute(runtime, requestPointer, request.length, resultPointer, resultLength, requiredPointer);
  if (status !== 0) throw new Error(`WASM execution failed with status ${status}`);
  const resultBytes = new Uint8Array(
    exports.memory.buffer,
    resultPointer,
    resultLength,
  );
  const result = JSON.parse(new TextDecoder().decode(resultBytes));
  if (result.metadata.methodology.id !== "caudex.double-progression") {
    throw new Error("unexpected resolved methodology");
  }
  const fingerprint = result.metadata.resultFingerprint;
  exports.caudex_wasm_free(resultPointer, resultLength);
  return fingerprint;
}

function executeDocument(document, expectedStatus = 7, expectedLength) {
  const bytes = new TextEncoder().encode(JSON.stringify(document));
  const inputPointer = exports.caudex_wasm_alloc(bytes.length);
  if (!inputPointer) throw new Error("WASM planning-request allocation failed");
  try {
    new Uint8Array(exports.memory.buffer, inputPointer, bytes.length).set(bytes);
    new Uint8Array(exports.memory.buffer, requiredPointer, 4).fill(0xaa);
    const sizingStatus = exports.caudex_runtime_execute(
      runtime,
      inputPointer,
      bytes.length,
      0,
      0,
      requiredPointer,
    );
    if (sizingStatus !== expectedStatus) {
      throw new Error(`WASM ${document.operation} expected ${expectedStatus}, got ${sizingStatus}`);
    }
    if (expectedStatus !== 7) {
      if (new DataView(exports.memory.buffer).getUint32(requiredPointer, true) !== 0) {
        throw new Error("rejected request advertised a result");
      }
      return;
    }
    const resultLength = new DataView(exports.memory.buffer).getUint32(requiredPointer, true);
    if (expectedLength !== undefined) assert.equal(resultLength, expectedLength);
    const resultPointer = exports.caudex_wasm_alloc(resultLength);
    if (!resultPointer) throw new Error("WASM planning-result allocation failed");
    try {
      const status = exports.caudex_runtime_execute(
        runtime,
        inputPointer,
        bytes.length,
        resultPointer,
        resultLength,
        requiredPointer,
      );
      if (status !== 0) throw new Error(`WASM planning execution failed with status ${status}`);
      return JSON.parse(new TextDecoder().decode(
        new Uint8Array(exports.memory.buffer, resultPointer, resultLength),
      ));
    } finally {
      exports.caudex_wasm_free(resultPointer, resultLength);
    }
  } finally {
    exports.caudex_wasm_free(inputPointer, bytes.length);
  }
}

// These are independent v1 replay baselines. The typed Zig classic cursor
// counts consumed turns, while the classic wire counter counts completions.
function verifyClassicReplay(source) {
  const definition = structuredClone(source);
  definition.blocks[0].microcycleCount = 2;
  definition.displayName = "Séance 🏋";
  const { instance, state } = executeDocument({
    schemaVersion: 1, operation: "instantiateProgram",
    payload: { schemaVersion: 1, definition, instanceId: "run", athleteId: "athlete", lifecycle: "active", configuration: {} },
  });
  assert.equal(instance.definition.configurationFingerprint, "fixture-v1");
  const payload = { schemaVersion: 1, definition, instance, state };
  const resolve = { schemaVersion: 1, operation: "resolvePlannedSession", payload };
  const occurrences = [];
  for (const status of ["completed", "skipped"]) {
    const intent = executeDocument(resolve);
    const proposal = executeDocument({
      schemaVersion: 1, operation: "proposeProgramAdvancement", payload: { ...payload, intent, status },
    });
    occurrences.push([proposal.occurrence.occurrenceId, proposal.occurrence.status]);
    const acceptance = {
      schemaVersion: 1, operation: "acceptProgramAdvancement",
      payload: { schemaVersion: 1, advancement: { ...payload, intent, status }, proposal },
    };
    for (const patch of [
      { occurrenceId: "other" }, { roleId: "other" }, { scheduleStatus: "completed" },
      { scheduledDate: "2026-09-01", occurrenceId: intent.occurrenceId.replace("unscheduled", "2026-09-01") },
    ]) {
      const changed = structuredClone(acceptance);
      Object.assign(changed.payload.advancement.intent, patch);
      if (patch.occurrenceId) changed.payload.proposal.occurrence.occurrenceId = patch.occurrenceId;
      executeDocument(changed, 3);
    }
    const forged = structuredClone(acceptance);
    forged.payload.proposal.nextState.completedOccurrenceCount++;
    executeDocument(forged, 3);
    payload.state = executeDocument(acceptance);
    assert.deepEqual(payload.state, proposal.nextState);
    acceptance.payload.advancement.state = payload.state;
    executeDocument(acceptance, 3);
  }
  assert.deepEqual(occurrences, [
    ["run:block:0:0:day:unscheduled", "completed"],
    ["run:block:1:0:day:unscheduled", "skipped"],
  ]);
  assert.deepEqual(payload.state, {
    ...state, revision: 2, microcycleIndex: 2, completedOccurrenceCount: 1, completed: true,
  });
  executeDocument(resolve, 3);
  const validate = { schemaVersion: 1, operation: "validateProgramSnapshot", payload };
  assert.deepEqual(executeDocument(validate), { schemaVersion: 1, valid: true });
  const impossible = structuredClone(validate);
  impossible.payload.state.completedOccurrenceCount = 3;
  executeDocument(impossible, 3);
  definition.blocks[0].schedule.rotation.roleIds.push("day");
  executeDocument(validate, 3);
}

async function verifyRecommendationIdentity() {
  const request = JSON.parse(await readFile(new URL("../fixtures/operations/recommend-program-v1.json", import.meta.url)));
  const first = executeDocument(request);
  const payload = Object.fromEntries(Object.entries(request.payload).reverse());
  const reordered = executeDocument({ ...request, payload });
  assert.deepEqual(reordered.recommendation, first.recommendation);
  assert.equal(reordered.metadata.resultFingerprint, first.metadata.resultFingerprint);
  assert.notEqual(reordered.metadata.inputFingerprint, first.metadata.inputFingerprint);
}

function verifyVisit(source) {
  const payload = { schemaVersion: 1, source, action: "propose", disposition: "skipped" };
  const visit = { schemaVersion: 1, operation: "programVisit", payload };
  const { proposal, occurrence } = executeDocument(visit);
  assert.equal(occurrence.status, "skipped");
  assert.equal(proposal.outcome.advance.completed_occurrences, 1);
  Object.assign(payload, { action: "accept", proposal });
  assert.deepEqual(executeDocument(visit).state, proposal.outcome.advance);
  payload.disposition = "completed";
  executeDocument(visit, 3);
  payload.disposition = "skipped";
  proposal.outcome.advance.session_cursor++;
  executeDocument(visit, 3);
}

async function verifyAuthoredReplay() {
  const request = JSON.parse(await readFile(new URL("../fixtures/operations/prepare-program-v1.json", import.meta.url)));
  const { saved } = request.payload;
  const definition = Object.fromEntries(Object.entries(structuredClone(saved.definition)).reverse());
  definition.configurationFingerprint = "auto";
  const instantiate = () => executeDocument({
    schemaVersion: 1, operation: "instantiateProgram",
    payload: { schemaVersion: 1, definition, instanceId: "two-day-run", athleteId: "host-athlete", lifecycle: "active", configuration: {} },
  });
  const fixed = definition.blocks[0].sessionRoles[0].items[0].fixed;
  delete fixed.anchor;
  const normalized = instantiate();
  assert.equal(normalized.instance.definition.fingerprint, saved.definition.configurationFingerprint);
  verifyVisit({ authored: normalized });
  request.payload.saved = normalized;
  const { on_completion } = executeDocument(request);
  assert.equal(on_completion.expected_revision, 0);
  assert.equal(on_completion.outcome.advance.completed_occurrences, 1);
  assert.equal(on_completion.outcome.advance.session_cursor, 1);
  assert.equal(on_completion.explanation_code, "program.transition.session_completed");
  // Nullable optional and explicit false both mean required, but hash differently.
  delete fixed.optional;
  assert.equal(instantiate().instance.definition.fingerprint,
    "ff8c827fe251d74b3ae9227c3fbe80235a66c27280f63914d10f71b5070bc552");
  fixed.optional = false;
  definition.displayName = "Séance 🏋";
  assert.equal(instantiate().instance.definition.fingerprint,
    "97f3d81601a345c4de0b527e70d65d49549f461591505b502787e43f4195d875");
  normalized.definition.displayName = definition.displayName;
  executeDocument(request, 3);
}

function verifyRecipeReplay() {
  const run = program_library => executeDocument({
    schemaVersion: 1, operation: "adaptVolume", payload: { version: 1, operation: { program_library } },
  }).result;
  const recipe = operation => run(operation).program_library;
  const { example } = recipe({ example: { id: "full_body_2" } });
  const { saved } = recipe({ instantiate: example });
  verifyVisit({ recipe: saved });
  assert.equal(saved.minutes, 60);
  assert.equal(saved.program.fingerprint, "1ef547497e3168ad5c58902da44616af4b5872e9e586baafa06cbbf44da6172f");
  const explicit = { ...example, selection: { version: 1, id: "full_body_2" }, minutes: 60 };
  assert.deepEqual(recipe({ instantiate: explicit }).saved, saved);
  assert.equal(recipe({ instantiate: { ...explicit, minutes: 61 } }).saved.program.fingerprint,
    "dfd777230b3839035939cbf65ff87217ad2122f9d216353235ab24759a76a1c3");
  const prepare = { saved, as_of: { bytes: "2026-08-16T12:00:00Z" } };
  const { on_completion } = recipe({ prepare }).prepared;
  assert.deepEqual(on_completion.outcome.advance.definition, saved.instance.definition);
  assert.equal(on_completion.outcome.advance.completed_occurrences, 1);
  assert.equal(on_completion.outcome.advance.session_cursor, 1);
  saved.minutes = 61;
  assert.deepEqual(run({ prepare }), { invalid: "StateMismatch" });
}

async function verifyDiagnostics() {
  const fixture = async name => JSON.parse(await readFile(
    new URL("../fixtures/operations/" + name + "-v1.json", import.meta.url),
  ));
  const composition = await fixture("compose-session");
  executeDocument({ ...composition, payload: { schemaVersion: 999 } }, 3);
  composition.payload.schemaVersion = 999;
  executeDocument(composition, 4);

  const program = await fixture("recommend-program");
  const success = executeDocument(program);
  program.diagnostics = true;
  assert.deepEqual(executeDocument(program), success);
  const [first, second] = program.payload.program.exercises;
  const single = executeDocument({
    schemaVersion: 1,
    operation: "recommend",
    payload: {
      schemaVersion: 1,
      asOf: program.payload.asOf,
      catalog: program.payload.catalog.filter(({ id }) => id === second.exerciseId),
      methodology: second.progression.methodology,
    },
  });
  const mixedSets = success.recommendation.exercises[1].sets;
  const singleSets = single.recommendation.exercises[0].sets;
  assert.deepEqual(mixedSets.map(set => set.kind), ["top", "backoff"]);
  assert.deepEqual(singleSets, [
    { ...mixedSets[0], explanationRefs: ["explanation-1", "explanation-2"] },
    { ...mixedSets[1], explanationRefs: ["explanation-3"] },
  ]);
  assert.deepEqual(mixedSets.map(set => set.explanationRefs), [["progression-2"], ["progression-2"]]);
  const original = structuredClone(second.progression);
  second.progression.stateId = first.progression.stateId;
  second.progression.methodology.id = "missing";
  executeDocument({ ...program, diagnostics: false }, 5);
  const failure = executeDocument(program);
  assert.deepEqual(executeDocument(program), failure);
  assert.equal(failure.ok, false);
  const [issue] = failure.issues;
  assert.equal(issue.code, "progression.duplicate_state_id");
  assert.equal(issue.path, "/program/exercises/1/progression/stateId");
  assert.equal(issue.severity, "error");
  assert.equal(issue.parameters.slotId, second.slotId);
  assert.equal(issue.parameters.stateId, first.progression.stateId);
  assert.ok(issue.parameters.rule && issue.parameters.sourceId);
  second.progression.stateId = original.stateId;
  assert.equal(executeDocument(program).issues[0].code, "progression.unknown");
  second.progression = original;
  second.progression.state = { schemaVersion: 1, data: { exercises: [
    { exerciseId: second.exerciseId, estimatedOneRepMax: { amount: "225", unit: "lb" } },
    { exerciseId: first.exerciseId, load: { amount: "45", unit: "lb" } },
  ] } };
  assert.equal(executeDocument(program).issues[0].code, "progression.state_mismatch");

  second.progression.state.data.exercises[1] = {
    exerciseId: first.exerciseId, estimatedOneRepMax: { amount: "45", unit: "kg" },
  };
  const stateIssue = executeDocument(program).issues[0];
  assert.equal(stateIssue.code, "methodology.state_invalid");
  assert.equal(stateIssue.path, "/program/exercises/1/progression/state/data/exercises");
  assert.equal(stateIssue.parameters.slotId, second.slotId);

  const evaluation = await fixture("evaluate-program");
  evaluation.diagnostics = true;
  const lane = evaluation.payload.recommendation.exercises[1].programming;
  lane.progression.version = "999.0.0";
  const rejected = executeDocument(evaluation);
  assert.equal(rejected.ok, false);
  assert.equal(rejected.issues[0].path, "/recommendation/exercises/1/programming");
  assert.equal(rejected.issues[0].parameters.stateId, lane.stateId);
  assert.equal(rejected.issues[0].parameters.rule, "UnsupportedProgressionVersion");
  assert.equal(rejected.progressionStateProposals, undefined);

  const history = await fixture("incompatible-history");
  executeDocument({ ...history, diagnostics: false }, 3);
  const rejection = executeDocument(history);
  assert.equal(rejection.ok, false);
  const [evidence] = rejection.issues;
  assert.equal(evidence.code, "history.incompatible");
  assert.equal(evidence.parameters.rule, "double_progression.working_load_mismatch");
  assert.equal(evidence.parameters.workoutId, "workout-103");
  assert.equal(evidence.parameters.exerciseId, "leg-extension");
  assert.equal(evidence.parameters.stateId, first.progression.stateId);
  assert.match(evidence.path, /^\/history\/workouts\/0\/exercises\/0(\/|$)/);

  // The existing finite binding and the visit grid agree at the last step.
  const finite = await fixture("adapt-compose");
  const compose = finite.payload.operation.compose;
  delete compose.goals;
  delete compose.goal_managed_slots;
  const machine = { bytes: "machine" };
  const kg = amount => ({ amount: String(amount), unit: "kg" });
  const mass = mantissa => ({ unit: "kg", value: { mantissa, scale: 0 } });
  const slot = compose.slots[0];
  slot.selection = { fixed: { bytes: "bench" } };
  slot.progression.method.policy.config = {
    family: "load_increment", initialLoad: kg(30), loadIncrement: kg(3),
  };
  compose.constraints = { available_equipment_ids: [machine] };
  compose.snapshot.catalog.exercises[0].equipment_ids = [machine];
  compose.load_equipment = [{ slot_id: slot.id, equipment_id: machine, constraint: {
    inventory: { semantics: "total", equipment: { machine: { start: mass(6), increment: mass(3), steps: 2 } } },
  } }];
  const issued = executeDocument(finite).result.session.prescription.exercises[0].sets[0];
  assert.deepEqual(issued.targetMetrics[0].value, kg(12));
  const visit = await fixture("adapt-plan-loads");
  const grid = structuredClone(visit);
  grid.payload.operation.plan_loads = {
    available: ["machine"], grids: [{ id: "machine", min: kg(6), max: kg(13), step: kg(3) }],
    lanes: [{ setups: [["machine"]], targets: [{ code: "load", value: kg(30) }] }],
  };
  const decision = executeDocument(grid).result.loads[0].decisions[0];
  assert.equal(decision.reason, "ceiling");
  assert.deepEqual(decision.effective, issued.targetMetrics[0].value);
  assert.deepEqual(executeDocument(visit), await fixture("adapt-plan-loads-result"));
  visit.payload.operation.plan_loads.available = [];
  assert.deepEqual(executeDocument(visit).result, { invalid: "EquipmentUnavailable" });
  const adaptive = await fixture("adapt-plateau-rows");
  const [workout] = adaptive.payload.operation.plateau_rows.history.workouts;
  const decimal = workout.exercises[0].sets[0].actual_metrics[0].value.value;
  decimal.scale = 18;
  decimal.mantissa = Number.MAX_SAFE_INTEGER;
  assert.ok(executeDocument(adaptive).result.plateau_rows);
  decimal.scale = 19;
  assert.deepEqual(executeDocument(adaptive).result, { invalid: "InvalidInput" });
  decimal.scale = 0;
  decimal.mantissa = Number.MAX_SAFE_INTEGER + 1;
  assert.deepEqual(executeDocument(adaptive).result, { invalid: "InvalidInput" });
}

async function verifyContextResolution() {
  const fixture = async suffix => JSON.parse(await readFile(new URL(
    "../fixtures/operations/resolve-training-context" + suffix + "-v1.json", import.meta.url,
  )));
  const query = await fixture("");
  const inherited = executeDocument(query);
  assert.deepEqual(inherited, await fixture("-result"));
  assert.deepEqual(executeDocument(await fixture("-conflict")), await fixture("-conflict-result"));
  const { request, session } = query.payload;
  delete request.readiness;
  assert.deepEqual(executeDocument(query), inherited);
  request.clearReadiness = true;
  assert.deepEqual(executeDocument(query).resolved, {
    ...inherited.resolved, readiness: [], readinessSource: "explicit_request",
  });
  request.readiness = session.readiness;
  assert.equal(executeDocument(query).issues[0].path, "/request/readiness");
  delete request.clearReadiness;
  assert.equal(executeDocument(query).resolved.readinessSource, "explicit_request");
  request.equipment = { additions: ["bar"], removals: ["bar"] };
  assert.equal(executeDocument(query).issues[0].path, "/request/equipment");
}

async function verifyOperationIndex() {
  const index = new URL("../docs/contracts/operation-index.md", import.meta.url);
  const markdown = await readFile(index, "utf8");
  const json = async path => JSON.parse(await readFile(new URL(path, index)));
  const envelope = await json("../../schemas/operations/v1/execution-request.schema.json");
  const adaptive = await json("../../schemas/adaptation/v1/adaptation.schema.json");
  const operations = [];
  const nested = [];
  const results = new Map();
  for (const line of markdown.split("\n")) {
    const entry = line.match(/^(\||-) \[`(\w+)`\]\(([^)]+)\)/);
    if (!entry) continue;
    const [, marker, name, path] = entry;
    const request = await json(path);
    if (marker === "-") {
      assert.equal(request.operation, "adaptVolume");
      assert.deepEqual(Object.keys(request.payload.operation), [name]);
      nested.push(name);
    } else {
      assert.equal(request.operation, name);
      operations.push(name);
    }
    const result = executeDocument(request);
    if (marker === "|") results.set(name, result);
    else assert.equal(result.version, 1);
    const sample = line.match(/\[sample\]\(([^)]+-result-v1\.json)\)/);
    if (sample) assert.deepEqual(result, await json(sample[1]), name);
  }
  const registry = results.get("listCapabilities");
  assert.deepEqual(registry, results.get("listMethodologies"));
  assert.equal(new Set(operations).size, operations.length);
  assert.deepEqual(operations.sort(), envelope.properties.operation.enum.sort());
  assert.deepEqual(operations, registry.supportedOperations.toSorted());
  assert.deepEqual(nested.sort(), Object.keys(adaptive.$defs.AdaptiveRequestOperation.properties).sort());
  for (const descriptor of [...registry.progressionMethods, ...registry.programStrategies]) {
    for (const path of [descriptor.configurationSchemaRef, descriptor.stateSchemaRef]) {
      if (path) assert.equal((await json("../../" + path)).$id, "https://caudex.dev/" + path);
    }
  }
}

async function verifyPortableLimits() {
  const fixture = JSON.parse(await readFile(new URL("../fixtures/portable/export-v1.json", import.meta.url)));
  const [row] = fixture.completedWorkouts;
  const document = { ...fixture };
  const transfer = { schemaVersion: 1, operation: "exportPortable", payload: document };
  const validation = {
    schemaVersion: 1, operation: "validatePortableImport",
    payload: { schemaVersion: 1, mode: "merge", conflictPolicy: "reject", dryRun: true, document },
  };
  for (const count of [1000, 3000]) {
    document.completedWorkouts = Array.from({ length: count }, (_, index) => ({
      ...row, workout: { ...row.workout, id: `w${String(index).padStart(5, "0")}` },
    }));
    const plan = executeDocument(validation);
    assert.equal(plan.valid, true);
    assert.equal(plan.counts.completedWorkouts, count);
    if (count === 1000) {
      assert.deepEqual(executeDocument(transfer).outcome.accepted, document);
    } else {
      assert.equal(Buffer.byteLength(JSON.stringify(document)), 1164494);
      executeDocument(transfer, 6);
      executeDocument(transfer, 6);
    }
  }

  // Adjust opaque workflow data, leaving all individual strings below 64 KiB.
  document.completedWorkouts = [];
  const chunks = [];
  document.workflowRecovery = [{
    hostScopeKey: "scope-1", workflowId: "recovery", kind: "log", status: "pending",
    idempotencyKey: "key", payload: chunks, updatedAt: fixture.exportedAt,
  }];
  function fillTo(value, target) {
    chunks.length = 0;
    chunks.push("🏋️", "");
    let remaining = target - Buffer.byteLength(JSON.stringify(value));
    const chunkSize = 32 * 1024;
    while (remaining > chunkSize + 3) {
      chunks.push("x".repeat(chunkSize));
      remaining -= chunkSize + 3; // Comma and two quotes.
    }
    chunks[1] = "x".repeat(remaining);
    assert.equal(Buffer.byteLength(JSON.stringify(value)), target);
  }
  const result = { schemaVersion: 1, outcome: { accepted: document } };
  for (const delta of [-1, 0, 1]) {
    const size = 1024 * 1024 + delta;
    fillTo(result, size);
    if (delta > 0) executeDocument(transfer, 6);
    else assert.deepEqual(executeDocument(transfer, 7, size), result);

    fillTo(validation.payload, 4 * 1024 * 1024 + delta);
    if (delta > 0) executeDocument(validation, 8);
    else assert.equal(executeDocument(validation).valid, true);
  }
}

try {
  await verifyOperationIndex();
  await verifyContextResolution();
  await verifyDiagnostics();
  await verifyPortableLimits();
  const first = execute();
  const second = execute();
  if (first !== second || first !== expectedFingerprint) {
    throw new Error(`fingerprint mismatch: ${first} / ${second}`);
  }
  const baseline = JSON.parse(new TextDecoder().decode(request));
  const rpe = JSON.parse(await readFile(new URL("../fixtures/requests/evaluation.json", import.meta.url)));
  for (const methodology of [rpe.methodology, baseline.payload.methodology]) {
    for (const withProfile of [false, true]) {
      const current = structuredClone(baseline);
      const payload = current.payload;
      payload.methodology = methodology;
      delete payload.methodologyState;
      if (!withProfile) delete payload.athleteProfile;
      const context = payload.trainingContext;
      const exercise = payload.catalog[0].id;
      payload.asOf = payload.history.workouts[0].completedAt;
      const accepted = executeDocument(current);
      if (Boolean(accepted.recommendation.resolvedTrainingContext) !== withProfile) {
        throw new Error("resolution invented or dropped athlete identity");
      }
      payload.asOf = "2026-07-22T09:40:00-04:00";
      executeDocument(current);
      payload.history.workouts[0].completedAt = "2026-07-22T13:40:00.001Z";
      executeDocument(current, 3);
      payload.asOf = "2026-07-22T13:39:59Z";
      executeDocument(current, 3);
      payload.asOf = "invalid";
      executeDocument(current, 3);
      payload.asOf = baseline.payload.asOf;
      context.requiredExerciseIds = ["absent-exercise"];
      executeDocument(current, 3);
      delete context.requiredExerciseIds;
      context.excludedExerciseIds = [exercise];
      executeDocument(current, 3);
      delete context.excludedExerciseIds;
      context.restrictions = [{ id: "blocked", targetKind: "exercise", targetId: exercise }];
      executeDocument(current, 3);
      delete context.restrictions;
      context.equipment.removals = ["dumbbell"];
      executeDocument(current, 3);
      delete context.equipment.removals;
      executeDocument(current);
      payload.catalog[0].knowledge = {
        schemaVersion: 1, loadingMode: "duration",
        progressionCapabilities: { externalLoad: false, repetitions: false, duration: true },
      };
      executeDocument(current, 3);
    }
  }
  const validation = {
    schemaVersion: 1,
    operation: "validateProgramDefinition",
    payload: {
      schemaVersion: 1,
      definition: {
        schemaVersion: 1,
        id: "program",
        version: "1",
        displayName: "Program",
        strategy: { id: "caudex.fixed-session", configVersion: 1, config: {} },
        configurationFingerprint: "fixture-v1",
        blocks: [{
          id: "block",
          microcycleCount: 1,
          schedule: { rotation: { roleIds: ["day"] } },
          sessionRoles: [{ id: "day", items: [] }],
        }],
      },
    },
  };
  const planning = executeDocument(validation);
  const { definition } = validation.payload;
  verifyClassicReplay(definition);
  await verifyAuthoredReplay();
  await verifyRecommendationIdentity();
  verifyRecipeReplay();
  const saved = executeDocument({
    schemaVersion: 1, operation: "instantiateProgram",
    payload: { schemaVersion: 1, definition, instanceId: "instance", athleteId: "athlete", lifecycle: "active", configuration: {} },
  });
  const payload = { schemaVersion: 1, definition, instance: saved.instance, state: saved.state };
  const intent = executeDocument({ schemaVersion: 1, operation: "resolvePlannedSession", payload });
  const advance = { schemaVersion: 1, operation: "proposeProgramAdvancement", payload: { ...payload, intent, status: "completed" } };
  if (!executeDocument(advance).nextState.completed) throw new Error("one-session program did not finish");
  for (const lifecycle of ["paused", "abandoned", "completed"]) {
    saved.instance.lifecycle = lifecycle;
    executeDocument(advance, 3);
  }
  if (!planning.valid || planning.issues.length !== 0) {
    throw new Error("WASM program-definition validation was not deterministic");
  }
  console.log(`caudex WASM conformance fingerprint: ${first}`);
} finally {
  exports.caudex_wasm_free(requiredPointer, 4);
  exports.caudex_wasm_free(requestPointer, request.length);
  exports.caudex_wasm_runtime_destroy(runtime);
}
