import { spawnSync } from "node:child_process";
import { createRequire } from "node:module";
import {
  cp,
  mkdir,
  mkdtemp,
  readFile,
  realpath,
  rm,
  writeFile,
} from "node:fs/promises";
import { tmpdir } from "node:os";
import { isAbsolute, join, resolve } from "node:path";
import { canonicalNpmArtifact } from "../tools/release/npm-artifact.mjs";
import { verifyOperationBundle } from "../tools/release/operation-bundle.mjs";

const packageRoot = resolve("packages/npm/workout-engine");
const contract = "npm clean-consumer packaging";
const fixturePath = resolve("fixtures/requests/recommendation.json");
const packageMetadata = JSON.parse(
  await readFile(join(packageRoot, "package.json"), "utf8"),
);
const expectedArtifactFilename = `caudex-workout-engine-${packageMetadata.version}.tgz`;
const keep = process.argv.includes("--keep");
const suppliedTarballIndex = process.argv.indexOf("--tarball");
const suppliedIntegrityIndex = process.argv.indexOf("--integrity");
const suppliedTarball = suppliedTarballIndex === -1
  ? undefined
  : resolve(process.argv[suppliedTarballIndex + 1]);
const suppliedIntegrity = suppliedIntegrityIndex === -1
  ? undefined
  : process.argv[suppliedIntegrityIndex + 1];
const temporary = await mkdtemp(join(tmpdir(), "caudex npm smoke-"));
const packDirectory = join(temporary, "pack");
const project = join(temporary, "project");
await mkdir(packDirectory);
await mkdir(project);

try {
  let artifactPath = suppliedTarball;
  let artifactIntegrity = suppliedIntegrity;
  if (!artifactPath) {
    const packResult = run("npm", [
      "pack",
      "--json",
      "--ignore-scripts",
      "--pack-destination",
      packDirectory,
      packageRoot,
    ], undefined, "pack engine package");
    const [packManifest] = JSON.parse(packResult.stdout);
    if (packManifest?.filename !== expectedArtifactFilename) {
      throw new Error(
        `${contract}: npm pack produced unexpected artifact filename: ` +
          `${packManifest?.filename ?? "<missing>"}; expected ${expectedArtifactFilename}`,
      );
    }
    if (typeof packManifest.integrity !== "string") {
      throw new Error(`${contract}: npm pack did not report artifact integrity`);
    }
    artifactPath = join(packDirectory, packManifest.filename);
    artifactIntegrity = packManifest.integrity;
  }
  const artifact = await canonicalNpmArtifact(
    artifactPath,
    expectedArtifactFilename,
    artifactIntegrity,
  );
  const consumerPackage = {
    private: true,
    type: "module",
    dependencies: { [packageMetadata.name]: artifact.npmDependencySpec },
  };
  if (
    consumerPackage.dependencies[packageMetadata.name] !== artifact.npmDependencySpec ||
    !isAbsolute(artifact.npmDependencySpec)
  ) {
    throw new Error(`${contract}: generated dependency did not retain the local npm spec`);
  }
  await writeFile(join(project, "package.json"), JSON.stringify(consumerPackage));
  run(
    "npm",
    [
      "install",
      "--ignore-scripts",
      "--no-audit",
      "--no-fund",
      artifact.npmDependencySpec,
    ],
    project,
    "install exact packed artifact",
    artifact,
  );
  const consumerManifest = JSON.parse(
    await readFile(join(project, "package.json"), "utf8"),
  );
  const dependencySpec = consumerManifest.dependencies?.[packageMetadata.name];
  if (
    typeof dependencySpec !== "string" ||
    !dependencySpec.startsWith("file:")
  ) {
    throw new Error(
      `${contract}: npm rewrote the exact artifact dependency ambiguously: ` +
        `${dependencySpec ?? "<missing>"}`,
    );
  }
  const consumerLockfile = JSON.parse(
    await readFile(join(project, "package-lock.json"), "utf8"),
  );
  const lockedPackage = consumerLockfile.packages?.[`node_modules/${packageMetadata.name}`];
  if (typeof lockedPackage?.resolved !== "string" || !lockedPackage.resolved.startsWith("file:")) {
    throw new Error(
      `${contract}: package lock does not retain a local exact-artifact resolution`,
    );
  }
  if (lockedPackage.version !== packageMetadata.version) {
    throw new Error(
      `${contract}: installed artifact version mismatch: ` +
        `${lockedPackage.version ?? "<missing>"}; expected ${packageMetadata.version}`,
    );
  }
  const installed = await realpath(join(project, "node_modules", packageMetadata.name));
  await verifyOperationBundle(installed);
  const consumer = createRequire(join(project, "package.json"));
  for (const [key, path] of Object.entries(packageMetadata.exports)) {
    if (!key.startsWith("./schema/") && key !== "./operation-index") continue;
    const resolved = consumer.resolve(packageMetadata.name + key.slice(1));
    if (resolved !== join(installed, path)) throw new Error(`incorrect installed export: ${key}`);
  }
  await cp("tests/tracking_types_test.ts", join(project, "tracking_types_test.ts"));
  await cp(fixturePath, join(project, "request.json"));
  await cp("fixtures/portable/export-v1.json", join(project, "portable.json"));
  await cp("examples/browser/adaptive.json", join(project, "adaptive.json"));

  await writeFile(
    join(project, "node-smoke.mjs"),
    `import { readFile } from "node:fs/promises";
import assert from "node:assert/strict";
import {
  CaudexRuntimeError, createCaudex, lb, meters, methodologies, portableTransferLimits,
} from "@caudex-workout/engine";
import {} from "@caudex-workout/engine/runtime";
import {} from "@caudex-workout/engine/canonical";
import canonicalSchema from "@caudex-workout/engine/schema/canonical" with { type: "json" };
import preferenceSchema from "@caudex-workout/engine/schema/preferences" with { type: "json" };
import adaptiveSchema from "@caudex-workout/engine/schema/adaptation" with { type: "json" };
import discoverySchema from "@caudex-workout/engine/schema/discovery" with { type: "json" };

const request = JSON.parse(await readFile(new URL("./request.json", import.meta.url)));
request.methodology = methodologies.doubleProgression(request.methodology.config);
const caudex = await createCaudex();
assert.deepEqual(caudex.composeSession({ schemaVersion: 999 }), {
  invalid: { code: "protocol.invalid_request" },
});
assert.equal(adaptiveSchema.$defs.AdaptivePrimitivesDecimal.properties.scale.maximum, 18);
const indexUrl = new URL(import.meta.resolve("@caudex-workout/engine/operation-index"));
const guide = await readFile(indexUrl, "utf8");
const incompatible = JSON.parse(await readFile(
  new URL("../../fixtures/operations/incompatible-history-v1.json", indexUrl),
));
const rejectedHistory = caudex.recommendProgram(incompatible.payload);
assert.equal(rejectedHistory.issues[0].code, "history.incompatible");
assert.equal(rejectedHistory.issues[0].parameters.workoutId, "workout-103");
const registry = caudex.listCapabilities();
const indexed = [];
for (const line of guide.split("\\n")) {
  if (!line.startsWith("| [")) continue;
  const [, example, , , binding] = line.split("|").map(cell => cell.trim());
  const path = example.slice(example.indexOf("(") + 1, -1);
  const { operation, payload } = JSON.parse(await readFile(new URL(path, indexUrl)));
  indexed.push(operation);
  if (binding === "raw only") {
    assert.equal(caudex[operation], undefined);
    continue;
  }
  const method = binding.split(" ")[0];
  const input = operation === "describeMethodology" ? payload.id :
    operation.startsWith("list") ? undefined : payload;
  const result = caudex[method](input);
  assert.ok(result, operation);
  if (operation === "resolveTrainingContext") {
    assert.deepEqual(result.issues, []);
    assert.deepEqual(result.resolved.availableEquipmentIds, ["bar"]);
    assert.equal(result.resolved.goals.primary.id, "host:practice");
    assert.equal(result.resolved.goalSources.primary, "explicit_request");
    assert.equal(result.resolved.readinessSource, "session");
    assert.deepEqual(caudex.runtime.resolveTrainingContext(payload), result);
    const conflict = caudex.resolveTrainingContext({
      ...payload, request: { excludedExerciseIds: ["squat"] },
    });
    assert.equal(conflict.resolved, undefined);
    assert.equal(conflict.issues[0].code, "context.exercise_required_excluded");
    assert.equal(conflict.issues[0].exerciseId, "squat");
    assert.ok(conflict.issues[0].path);
  }
  if (operation === "resolvePlannedSession") {
    const saved = caudex.instantiateClassicProgram({
      definition: payload.definition, instanceId: payload.instance.id,
      athleteId: payload.instance.athleteId, lifecycle: "active", configuration: {},
    });
    assert.deepEqual(saved.state, payload.state);
  }
  if (operation === "programVisit") {
    assert.equal(result.occurrence.status, "skipped");
    const acceptance = { ...payload, action: "accept", proposal: result.proposal };
    assert.equal(caudex.runtime.programVisit(acceptance).state.revision, 1);
    assert.throws(() => caudex.programVisit({ ...acceptance, disposition: "completed" }), CaudexRuntimeError);
  }
  if (operation === "recommendProgram") {
    const [first, second] = payload.program.exercises;
    second.progression.stateId = first.progression.stateId;
    second.progression.methodology.id = "missing";
    const failure = caudex.recommendProgram(payload);
    assert.equal(failure.ok, false);
    assert.equal(failure.issues[0].code, "progression.duplicate_state_id");
    assert.equal(failure.issues[0].parameters.slotId, second.slotId);
  }
  if (operation === "validateMethodologyConfig") assert.equal(result.valid, false);
  else assert.notEqual(result.ok, false, operation);
}
assert.deepEqual(indexed.sort(), registry.supportedOperations.toSorted());
assert.deepEqual(portableTransferLimits, {
  maxDocumentBytes: 4194304, maxRequestBytes: 4195328, maxResultBytes: 1048576,
});
assert.ok(Object.isFrozen(portableTransferLimits));
const source = JSON.parse(await readFile(new URL("./portable.json", import.meta.url)));
const [row] = source.completedWorkouts;
for (const length of [1000, 3000]) {
  const document = { ...source, completedWorkouts: Array.from({ length }, (_, i) => ({
    ...row, workout: { ...row.workout, id: "w" + String(i).padStart(5, "0") },
  })) };
  const original = JSON.stringify(document);
  const plan = caudex.validatePortableImport({
    schemaVersion: 1, mode: "merge", conflictPolicy: "reject", dryRun: true, document,
  });
  assert.equal(plan.valid, true);
  assert.equal(plan.counts.completedWorkouts, length);
  if (length === 1000) {
    assert.deepEqual(caudex.exportPortable(document).outcome.accepted.completedWorkouts,
      document.completedWorkouts);
  } else {
    for (let attempt = 0; attempt < 2; attempt++) {
      assert.throws(() => caudex.exportPortable(document),
        error => error instanceof CaudexRuntimeError && error.status === 6 &&
          error.message.includes("1048576"));
    }
  }
  assert.equal(JSON.stringify(document), original);
}
const oversized = { ...source, exportedAt: "é".repeat(portableTransferLimits.maxRequestBytes / 2) };
assert.throws(() => caudex.exportPortable(oversized),
  error => error instanceof CaudexRuntimeError && error.status === 8 &&
    error.message.includes("4195328"));
assert.equal(caudex.exportPortable(source).outcome.accepted.completedWorkouts.length, 1);
assert.deepEqual(meters("42.50"), { amount: "42.50", unit: "m" });
const program = caudex.createProgram({
  hostScopeKey: "clean-consumer",
  catalog: request.catalog,
  methodology: methodologies.presets.hypertrophy({ initialLoad: lb(45) }),
});
const ergonomic = program.recommend({ asOf: request.asOf, trainingContext: request.trainingContext });
const result = caudex.recommendSession(request);
const invalid = caudex.recommendSession({ ...request, schemaVersion: 2 });
const discovered = caudex.listMethodologies();
const plateau = caudex.reviewPlateaus({ instance_id: { bytes: "training" }, revision: 0,
  lifts: [{ exercise_id: { bytes: "bench" }, observations: [], adherence: null }] });
if (!adaptiveSchema.$defs.AdaptiveRequestOperation.properties.plateau_review ||
    !adaptiveSchema.$defs.AdaptiveResult.properties.plateau_rows ||
    plateau.options.length || plateau.findings[0].reason !== "insufficient_observations") {
  throw new Error("npm clean-consumer packaging: plateau review missing from schema or runtime");
}
const presets = caudex.adaptVolume({ version: 1, operation: { program_library: { list: {} } } });
if (!adaptiveSchema.$defs.AdaptiveRequestOperation.properties.program_library ||
    !adaptiveSchema.$defs.AdaptiveResult.properties.program_library ||
    !presets.result.program_library?.entries.some(entry => entry.id === "powerlifting" && entry.version === 1)) {
  throw new Error("npm clean-consumer packaging: first-party programs missing from schema or runtime");
}
const { evaluate, compose } = JSON.parse(await readFile(new URL("./adaptive.json", import.meta.url)));
assert.ok(adaptiveSchema.$defs.AdaptiveComposeRequest.properties.dose_policy);
const legacy = caudex.adaptVolume({ version: 1, operation: { compose } }).result.session;
assert.equal(legacy.realization.achieved_credit, 6000000);
assert.equal("dose" in legacy, false);
const dosePolicy = { version: 1, window_step: 10000000, session_step: 5000000, cost_per_set: 3000000 };
const doseRequest = { version: 1, operation: { compose: { ...compose, dose_policy: dosePolicy } } };
const scored = caudex.adaptVolume(doseRequest);
assert.equal("trace" in scored, false);
const selected = scored.result.session;
assert.equal(selected.realization.binding, "marginal_utility");
assert.equal(selected.realization.achieved_credit, 5000000);
assert.equal(selected.realization.actual_sets, 2);
assert.deepEqual(selected.dose, {
  policy: dosePolicy, completed_credit: 0, first_break: 5000000, second_break: 10000000,
  scored_credit: 5000000, benefit: 20000000, cost: 6000000, net: 14000000,
  closest_achieved_credit: 6000000, closest_net: 13000000, search_exhausted: false,
});
for (const detail of ["concise", "detailed"]) {
  const traced = caudex.adaptVolume({ ...doseRequest, detail });
  assert.deepEqual(traced.result, scored.result);
  const inference = traced.trace.nodes.findIndex(node => node.code === "volume.dose_net" &&
    node.policy.id === "caudex.session.dose" && node.policy.version === 1 &&
    node.before === "13000000" && node.after === "14000000" && node.unit === "utility");
  assert.ok(inference >= 0);
  assert.ok(traced.trace.nodes.some(node => node.code === "volume.realized" && node.parent === inference &&
    node.reason === "marginal_utility" && node.before === "6000000" && node.after === "5000000"));
}
const shared = caudex.adaptVolume({ version: 1, operation: { compare: {
  version: 1, baseline: doseRequest.operation.compose,
  scenarios: [{ id: { bytes: "same-time" }, delta: { budget_minutes: 45 } }],
} } }).result.comparison;
assert.equal(shared.scenarios[0].outcome.plan, 0);
assert.deepEqual(shared.scenarios[0].evidence.dose, selected.dose);
const maxCredit = 3276800000000;
const maxSteps = { window_step: maxCredit, session_step: maxCredit, cost_per_set: 0 };
const atLimit = caudex.adaptVolume({ version: 1, operation: { compose: { ...compose, dose_policy: maxSteps } } });
assert.equal(atLimit.result.session.dose.net, 24000000);
for (const patch of [{ version: 2 }, { window_step: 0 }, { session_step: 0 }, { cost_per_set: 4000001 },
  { window_step: maxCredit + 1 }, { session_step: maxCredit + 1 }]) {
  const operation = { compose: { ...compose, dose_policy: { ...dosePolicy, ...patch } } };
  assert.equal(caudex.adaptVolume({ version: 1, operation }).result.invalid, "InvalidDosePolicy");
}
const unbudgeted = { compose: { ...compose, budget: null, dose_policy: dosePolicy } };
assert.equal(caudex.adaptVolume({ version: 1, operation: unbudgeted }).result.invalid, "InvalidDosePolicy");
const weeklyOnly = { compose: { ...compose, dose_policy: { window_step: 1, cost_per_set: 4000000 } } };
const negative = caudex.adaptVolume({ version: 1, operation: weeklyOnly }).result.session.dose;
assert.equal(negative.policy.version, 1);
assert.equal(negative.net, -2999996);
assert.deepEqual(caudex.adaptVolume({ version: 1, operation: { compose } }).result.session, legacy);
const checked = caudex.adaptVolume({ version: 1, operation: { check_bounds: {
  policy: { max_repetitions: 8 },
  exercises: [{ exercise_id: "row", sets: [{
    kind: "working", targetMetrics: [{ code: "repetitions", value: { amount: "9", unit: "count" } }],
  }] }],
} } });
if (!adaptiveSchema.$defs.AdaptiveRequestOperation.properties.check_bounds ||
    !adaptiveSchema.$defs.AdaptiveComposeRequest.properties.bounds ||
    !adaptiveSchema.$defs.AdaptiveResult.properties.bounds ||
    checked.result.bounds?.valid !== false || checked.result.bounds.diagnostics[0]?.severity !== "hard") {
  throw new Error("npm clean-consumer packaging: programming bounds missing from schema or runtime");
}
const response = caudex.adaptVolume({ version: 1, operation: { evaluate } });
if (!adaptiveSchema.$defs.AdaptiveRequest || !response.result.proposal) {
  throw new Error("npm clean-consumer packaging: adaptive schema or evaluation failed");
}
const practice = caudex.adaptVolume({ version: 1, operation: { compose: {
  ...compose,
  goals: {
    primary: { family: { powerlifting_practice: {} } },
    target_minutes: 20,
    requirements: [{ slot_id: "main", kind: "practice", exercise_id: "bench" }],
  },
} } });
if (!adaptiveSchema.$defs.AdaptiveComposeRequest.properties.goals ||
    !adaptiveSchema.$defs.AdaptiveResult.properties.goal_conflict ||
    !practice.result.session?.goal_intent?.optional_work_trimmed ||
    practice.result.session.goal_intent.time_outcome !== "met" ||
    practice.result.session.prescription.exercises.length !== 1 ||
    practice.result.session.prescription.exercises[0].exerciseId !== "bench") {
  throw new Error("npm clean-consumer packaging: short session failed to preserve practice");
}
const review = caudex.reviewPreferences({
  version: 1, asOfDay: 10, locationId: "gym", roleId: "press", exerciseId: "bench", opportunities: [],
});
if (!preferenceSchema.$defs.PreferenceReviewRequest || review.sources.length || review.proposal) {
  throw new Error("npm clean-consumer packaging: preference review failed");
}
const id = bytes => ({ bytes });
const phase = { version: 1, position: "microcycle", index: 5, step_start: 2, phase: "deload", source: "scheduled" };
const baseline = {
  origin: {
    definition_id: id("block-plan"), definition_version: 1, definition_fingerprint: "fixture",
    instance_id: id("run"), occurrence_id: id("week-six"), block_id: id("emphasis"),
    role_id: id("upper"), planning_state_revision: 5, phase,
  },
  window: 5,
  slots: [{ id: id("press"), selection: { fixed: id("bench") }, progression: {
    state_id: id("press-lane"), method: { policy: { config: {
      family: "dynamic_rir", mode: "bodyweight", workingSets: 3, setBudget: 1, targetRir: 5,
    } } },
  } }],
  snapshot: {
    as_of: id("2026-10-01T12:00:00Z"),
    catalog: { exercises: [{ id: id("bench"), muscle_contributions: [{ muscle_id: id("chest"), role: "primary" }] }] },
    targets: [{ muscle_id: id("chest"), preferred_minimum: 1000000, source: { kind: "block", id: id("emphasis") } }],
  },
  budget: { muscle_id: id("chest"), slot_id: id("press"), minimum_sets: 1, maximum_sets: 3, minutes_per_set: 2 },
};
const composed = caudex.adaptVolume({ version: 1, detail: "detailed", operation: { compose: baseline } });
const preview = caudex.adaptVolume({ version: 1, detail: "concise", operation: { compare: {
  version: 1, baseline, scenarios: [
    { id: id("short"), delta: { budget_minutes: 30 } },
    { id: id("exclude"), delta: { exclude: id("bench") } },
  ],
} } });
if (!preview.result.comparison?.scenarios[0].outcome.unsatisfiable ||
    preview.result.comparison.scenarios[1].outcome.plan !== 0 ||
    !preview.trace?.nodes.some(n => n.code === "scenario.begin")) {
  throw new Error("npm clean-consumer packaging: scenario comparison lost");
}
if ("trace" in response || !composed.trace?.nodes.some(n => n.code === "program.deload") ||
    !composed.trace.nodes.some(n => n.code === "prescription.metric" && n.reason === "rir" && n.after === "5")) {
  throw new Error("npm clean-consumer packaging: optional decision trace lost");
}
if (composed.result.session?.plan.origin.phase?.source !== "scheduled" ||
    composed.result.session.prescription.exercises[0].sets.length !== 1) {
  throw new Error("npm clean-consumer packaging: phase provenance or deload ceiling lost");
}
caudex.dispose();
if (!result.ok || result.metadata.resultFingerprint !==
  "acc27989785258bff14df982a222e277e9b51bfed565c363d1f3300277fabe47") {
  throw new Error("npm clean-consumer packaging: canonical tarball fixture failed");
}
if (!ergonomic.ok || ergonomic.recommendation.exercises.length !== 1) {
  throw new Error("npm clean-consumer packaging: application facade failed");
}
if (invalid.ok || invalid.issues?.[0]?.code !== "protocol.unsupported_version") {
  throw new Error("npm clean-consumer packaging: error fixture did not return a structured issue");
}
if (canonicalSchema.$id !== "https://caudex.dev/schemas/v0/canonical.schema.json") {
  throw new Error("npm clean-consumer packaging: schema subpath export failed");
}
if (discoverySchema.$id !== "https://caudex.dev/schemas/discovery/v1/discovery.schema.json" ||
    discovered.methodologies.length !== 2 || !discoverySchema.$defs.sessionRankingPolicy ||
    !discovered.rankingPolicies.some(policy => policy.id === "caudex.session-preference" && policy.version === 1)) {
  throw new Error("npm clean-consumer packaging: discovery schema or runtime metadata export failed");
}
`,
  );
  run(process.execPath, ["node-smoke.mjs"], project, "run npm consumer runtime smoke");

  await writeFile(
    join(project, "smoke.ts"),
    `import {
  createCaudex,
  lb,
  meters,
  methodologies,
  type RecommendationRequest,
  type RecommendationResult,
} from "@caudex-workout/engine";
import type { AdaptiveRequest, AdaptiveResponse, PreferenceReviewRequest, PreferenceReviewResult, RuntimeFacade } from "@caudex-workout/engine/runtime";
import type { Measurement } from "@caudex-workout/engine/canonical";

const distance: Measurement = meters(10);
void distance;
function evaluateAdaptive(runtime: RuntimeFacade, request: AdaptiveRequest): AdaptiveResponse {
  return runtime.adaptVolume(request);
}
void evaluateAdaptive;
function scoreDose(runtime: RuntimeFacade, compose: import("@caudex-workout/engine").AdaptiveComposeRequest) {
  const result = runtime.adaptVolume({ version: 1, operation: { compose: {
    ...compose, dose_policy: { version: 1, window_step: 10000000, session_step: 5000000, cost_per_set: 3000000 },
  } } }).result;
  if ("session" in result && result.session.dose) {
    const net: number = result.session.dose.net;
    return [net, result.session.dose.closest_net, result.session.realization?.binding === "marginal_utility"];
  }
}
void scoreDose;
function restoreClassic(
  runtime: RuntimeFacade,
  request: import("@caudex-workout/engine").AdaptiveCanonicalProgramInstantiationRequest,
) {
  const { instance, state } = runtime.instantiateClassicProgram(request);
  const snapshot = { definition: request.definition, instance, state };
  runtime.validateProgramSnapshot(snapshot);
  const intent = runtime.resolvePlannedSession(snapshot);
  const advancement = { ...snapshot, intent, status: "skipped" as const };
  const proposal = runtime.proposeProgramAdvancement(advancement);
  return runtime.acceptProgramAdvancement({ advancement, proposal }).completedOccurrenceCount;
}
void restoreClassic;
function restoreVisit(
  runtime: RuntimeFacade, source: import("@caudex-workout/engine").AdaptiveProgramsVisitSource,
) {
  const visit = { source, disposition: "skipped" as const };
  const { proposal } = runtime.programVisit({ ...visit, action: "propose" });
  return runtime.programVisit({ ...visit, proposal, action: "accept" }).state.revision;
}
void restoreVisit;
function narrow(runtime: RuntimeFacade, evaluate: import("@caudex-workout/engine").AdaptiveInputs) {
  const response = runtime.adaptVolume({ version: 1, operation: { evaluate } });
  if ("invalid" in response.result) return response.result.invalid;
  // @ts-expect-error evaluation can never return a composed session
  response.result.session;
  return [response.result.proposal, response.trace];
}
void narrow;
function reviewPreferences(runtime: RuntimeFacade, request: PreferenceReviewRequest): PreferenceReviewResult {
  return runtime.reviewPreferences(request);
}
void reviewPreferences;

const methodology = methodologies.doubleProgression({
  repRange: { min: 8, max: 12 },
  workingSets: 3,
  advancementCriteria: { minimumSuccessfulSets: 3, minimumRepetitions: 12 },
  initialLoad: { amount: "45", unit: "lb" },
  loadIncrement: { amount: "5", unit: "lb" },
  failurePolicy: {
    onPartial: "hold",
    onFailure: "regress",
    regressionAmount: { amount: "5", unit: "lb" },
  },
  rounding: { mode: "nearest", quantum: { amount: "2.5", unit: "lb" } },
});
async function discover(): Promise<string> {
  const engine = await createCaudex();
  try { return engine.describeMethodology("caudex.double-progression").displayName; }
  finally { engine.dispose(); }
}
void discover;
const request: RecommendationRequest = {
  schemaVersion: 1,
  asOf: "2026-07-25T14:00:00Z",
  methodology,
  catalog: [{ id: "press" }],
};
const check = async (): Promise<RecommendationResult> => {
  const caudex = await createCaudex();
  const result = caudex.recommendSession(request);
  const context = caudex.runtime.resolveTrainingContext({
    profile: { id: "athlete" }, request: { clearReadiness: true },
  });
  if (context.resolved) context.resolved.goalSources.primary satisfies string;
  caudex.dispose();
  return result;
};
void check;
const exact: Measurement = lb("45.00");
declare const runtime: RuntimeFacade;
void exact;
void runtime;
`,
  );
  await writeFile(
    join(project, "tsconfig.json"),
    JSON.stringify({
      compilerOptions: {
        strict: true,
        noEmit: true,
        target: "ES2022",
        module: "NodeNext",
        moduleResolution: "NodeNext",
        lib: ["ES2022", "DOM"],
      },
      files: ["smoke.ts", "tracking_types_test.ts"],
    }),
  );
  run(process.execPath, [
    resolve(packageRoot, "node_modules/typescript/bin/tsc"),
    "--project",
    join(project, "tsconfig.json"),
  ], undefined, "typecheck npm consumer project");

  const browser = join(project, "browser");
  await mkdir(join(browser, "dist"), { recursive: true });
  await mkdir(join(browser, "wasm"), { recursive: true });
  await cp(join(project, "request.json"), join(browser, "request.json"));
  await cp(
    join(
      project,
      "node_modules/@caudex-workout/engine/wasm/caudex.wasm",
    ),
    join(browser, "wasm/caudex.wasm"),
  );
  await writeFile(
    join(browser, "app.js"),
    `import { createCaudex } from "../node_modules/@caudex-workout/engine/dist/index.js";
const output = document.querySelector("#output");
try {
  const request = await fetch("/request.json").then((response) => response.json());
  const caudex = await createCaudex();
  const result = caudex.recommendSession(request);
  const invalid = caudex.recommendSession({ ...request, schemaVersion: 2 });
  caudex.dispose();
  if (!result.ok || invalid.ok ||
      invalid.issues?.[0]?.code !== "protocol.unsupported_version") {
    throw new Error("npm clean-consumer packaging: browser canonical/error fixture failed");
  }
  document.body.dataset.status = "passed";
  output.textContent = result.metadata.resultFingerprint;
} catch (error) {
  document.body.dataset.status = "failed";
  output.textContent = String(error?.stack ?? error);
}
`,
  );
  await writeFile(
    join(browser, "index.html"),
    `<!doctype html>
<html><head><meta charset="utf-8"><title>Caudex npm smoke</title></head>
<body data-status="running"><pre id="output">running</pre>
<script type="module" src="/dist/app.js"></script></body></html>
`,
  );
  run(process.execPath, [
    resolve(packageRoot, "node_modules/rollup/dist/bin/rollup"),
    join(browser, "app.js"),
    "--format",
    "esm",
    "--file",
    join(browser, "dist/app.js"),
  ], undefined, "bundle npm browser consumer");

  console.log(
    `${contract}: Node ESM, TypeScript 5.9, ` +
      `Rollup 4.62; artifact ${artifact.artifactPath}; ` +
      `browser fixture ${browser}`,
  );
  if (keep) {
    console.log(`CAUDEX_BROWSER_FIXTURE=${browser}`);
  }
} finally {
  if (!keep) await rm(temporary, { recursive: true, force: true });
}

function run(
  command,
  args,
  cwd = undefined,
  phase = "consumer command",
  artifact = undefined,
) {
  const result = spawnSync(command, args, {
    cwd,
    encoding: "utf8",
    timeout: 30_000,
  });
  if (result.status === 0) return result;

  const commandText = [command, ...args].map(shellQuote).join(" ");
  const details = [
    `${contract}: ${phase} failed`,
    `project: ${cwd ?? process.cwd()}`,
    `command: ${commandText}`,
    `exit status: ${result.status ?? "not available"}`,
  ];
  if (result.signal) details.push(`signal: ${result.signal}`);
  if (result.error) details.push(`launcher error: ${result.error.message}`);
  if (artifact !== undefined) {
    details.push("artifact exists:\n  true");
    details.push(`artifact filesystem path:\n  ${artifact.artifactPath}`);
    details.push(`npm spec:\n  ${artifact.npmDependencySpec}`);
    details.push(`artifact file URL (diagnostic only):\n  ${artifact.artifactFileUrl}`);
    details.push(
      "fixture:\n  clean consumer install (Node ESM, TypeScript, Rollup/browser)",
    );
    const output = `${result.stdout ?? ""}\n${result.stderr ?? ""}`;
    if (output.includes("git ls-remote") || output.includes("github.com")) {
      details.push(
        "invariant violation: npm attempted Git/GitHub resolution for the local release artifact",
      );
    }
  }
  details.push(outputBlock("stdout", result.stdout));
  details.push(outputBlock("stderr", result.stderr));
  throw new Error(details.join("\n"));
}

function shellQuote(value) {
  if (/^[A-Za-z0-9_./:@%+=,-]+$/.test(value)) return value;
  return `'${value.replaceAll("'", "'\\''")}'`;
}

function outputBlock(label, value) {
  const text = value?.trimEnd() ?? "";
  const maximum = 12_000;
  if (text.length === 0) return `${label}: <empty>`;
  if (text.length <= maximum) return `${label}:\n${text}`;
  return `${label}:\n${text.slice(0, maximum)}\n[... ${label} truncated at ${maximum} bytes]`;
}
