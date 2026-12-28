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

function executeDocument(document, expectedStatus = 7) {
  const bytes = new TextEncoder().encode(JSON.stringify(document));
  const inputPointer = exports.caudex_wasm_alloc(bytes.length);
  if (!inputPointer) throw new Error("WASM planning-request allocation failed");
  try {
    new Uint8Array(exports.memory.buffer, inputPointer, bytes.length).set(bytes);
    new Uint8Array(exports.memory.buffer, requiredPointer, 4).fill(0);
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

try {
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
