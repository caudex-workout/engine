import { deepStrictEqual, throws } from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { pathToFileURL } from "node:url";
import {
  CaudexInitializationError,
  CaudexRuntimeError,
  CaudexMeasurementError,
  createCaudex,
  resolveTrainingContext,
  toAdaptiveGoals,
  lb,
  reps,
  type RecommendationRequest,
  type TrackingBatchRequest,
  type TrackingCommandRequest,
  type TemplateInstantiationRequest,
  type ActiveWorkoutRecord,
  type WorkflowRecoveryRecord,
  type PortableDocument,
  type JsonValue,
  type Exercise,
  type ProgramRecommendationRequest,
  type CompositionRequest,
  type ExerciseSelectionRequest,
  type ExerciseSubstitutionRequest,
  type AdaptiveRequest,
  type AdaptiveProgramsLibraryRequest,
  type AdaptiveCanonicalProgramDefinitionDocument,
  type AdaptiveAthleteProfileGoalSet,
  type PreferenceReviewRequest,
  type VolumeCalculateRequest,
  type VolumeEstimateRequest,
} from "../packages/npm/workout-engine/src/index.ts";

const [wasmPath, fixturePath, portableFixturePath] = process.argv.slice(2);
if (!wasmPath || !fixturePath || !portableFixturePath) throw new Error("missing test artifact paths");

const wasm = await readFile(wasmPath);
const request = JSON.parse(
  await readFile(fixturePath, "utf8"),
) as RecommendationRequest;

let idSequence = 0;
const activeRecords = new Map<string, ActiveWorkoutRecord>();
const recoveryRecords = new Map<string, WorkflowRecoveryRecord>();
const acceptedRecommendationIds: string[] = [];
const completedWorkoutIds: string[] = [];
const caudex = await createCaudex({
  wasm,
  clock: { now: () => "2026-08-04T12:00:00Z" },
  ids: { next: (kind) => `${kind}-${++idSequence}` },
  persistence: {
    async loadActiveWorkout(hostScopeKey, workoutId) {
      return activeRecords.get(`${hostScopeKey}/${workoutId}`) ?? null;
    },
    async saveActiveWorkout(record, expectedRevision) {
      const key = `${record.hostScopeKey}/${record.workoutId}`;
      const existing = activeRecords.get(key);
      const actual = existing?.snapshot.workouts?.find((workout) => workout.id === record.workoutId)?.revision ?? null;
      if (actual !== expectedRevision) throw new Error(`revision conflict: expected ${expectedRevision}, actual ${actual}`);
      activeRecords.set(key, structuredClone(record));
    },
    async loadCatalog() { return structuredClone(request.catalog); },
    async loadHistory() { return structuredClone(request.history ?? {}); },
    async loadState() {
      return request.methodologyState ? { state: structuredClone(request.methodologyState), revision: "state-1" } : null;
    },
    async appendAcceptedRecommendation(record) {
      if (!acceptedRecommendationIds.includes(record.id)) acceptedRecommendationIds.push(record.id);
    },
    async appendCompletedWorkout(_hostScopeKey, workout) {
      if (!completedWorkoutIds.includes(workout.id)) completedWorkoutIds.push(workout.id);
    },
    async loadWorkflowRecovery(hostScopeKey, workflowId) {
      return recoveryRecords.get(`${hostScopeKey}/${workflowId}`) ?? null;
    },
    async saveWorkflowRecovery(record) {
      recoveryRecords.set(`${record.hostScopeKey}/${record.workflowId}`, structuredClone(record));
    },
  },
});
const result = caudex.recommendSession(request);
if (!result.ok || !result.recommendation) {
  throw new Error("ordinary object request did not produce a recommendation");
}
const selectionRequest = {
  schemaVersion: 1,
  role: { movementPatterns: ["horizontal-push"] },
  catalog: request.catalog,
  alternativeLimit: 2,
} satisfies ExerciseSelectionRequest;
const selection = caudex.rankExercises(selectionRequest);
if (selection.schemaVersion !== 1 || selection.selected?.exerciseId !== "incline-dumbbell-press") {
  throw new Error("typed exercise selection did not return the expected candidate");
}
const volumeCatalog: Exercise[] = [{
  id: "bench-volume",
  muscleContributions: [
    { muscleId: "chest", role: "primary" },
    { muscleId: "triceps", role: "secondary" },
  ],
}];
const volumeRequest = {
  schemaVersion: 1,
  catalog: volumeCatalog,
  history: { workouts: [{
    id: "volume-workout",
    startedAt: "2026-08-01T10:00:00Z",
    completedAt: "2026-08-01T11:00:00Z",
    exercises: [{ exerciseId: "bench-volume", sets: [
      { id: "working", kind: "working", actualMetrics: [], status: "completed" },
      { id: "warmup", kind: "warmup", actualMetrics: [], status: "completed" },
      { id: "skipped", kind: "working", actualMetrics: [], status: "skipped" },
    ] }],
  }] },
  prescribedWorkouts: [{
    id: "volume-workout",
    scheduledAt: "2026-08-01T10:00:00Z",
    exercises: [{ exerciseId: "bench-volume", sets: [
      { id: "working", kind: "working" },
      { id: "skipped", kind: "working" },
    ] }],
  }],
  targets: [{
    muscleId: "chest",
    minimum: 2_000_000,
    preferredMinimum: 3_000_000,
    hardCap: 4_000_000,
    source: { kind: "program_strategy", id: "test-volume" },
  }],
  scope: { allHistory: {} },
} satisfies VolumeCalculateRequest;
const volumeState = caudex.calculateVolume(volumeRequest);
const chestVolume = volumeState.muscles.find((muscle) => muscle.muscleId === "chest");
const tricepsVolume = volumeState.muscles.find((muscle) => muscle.muscleId === "triceps");
if (chestVolume?.completedCredit !== 1_000_000 || chestVolume.prescribedCredit !== 2_000_000 ||
    chestVolume.remaining.required !== 1_000_000 || tricepsVolume?.completedCredit !== 500_000) {
  throw new Error("typed volume calculation did not preserve prescription, completion, and indirect credit");
}
const estimateRequest = {
  schemaVersion: 1,
  catalog: volumeCatalog,
  work: [{ exerciseId: "bench-volume", setCount: 3, kind: "working" }],
} satisfies VolumeEstimateRequest;
const volumeImpact = caudex.estimateVolume(estimateRequest);
if (volumeImpact.muscles.find((muscle) => muscle.muscleId === "chest")?.credit !== 3_000_000 ||
    volumeImpact.muscles.find((muscle) => muscle.muscleId === "triceps")?.credit !== 1_500_000) {
  throw new Error("typed prospective volume did not use retrospective policy semantics");
}
const plateauInput = {
  instance_id: { bytes: "run" }, revision: 3,
  lifts: [{
    exercise_id: { bytes: "bench" }, adherence: { numerator: 3, denominator: 3 },
    observations: [1, 2, 3].map(revision => ({
      revision, technique: { bytes: "paused" }, equipment: { bytes: "barbell" },
      row: {
        source: { workout_id: "workout-" + revision, seconds: revision * 86400,
          exercise_index: 0, set_index: 0, set_id: null },
        reps: 5, load_grams: 100000, volume_gram_reps: 500000, e1rm_grams: 120000,
        rpe_tenths: 90, rir_tenths: null, target_met: revision === 1,
      },
    })),
  }],
};
const visitLoads = {
  available: ["barbell"], grids: [{ id: "barbell", step: lb(5) }],
  lanes: [{ setups: [["machine"], ["plates"]], targets: [{ code: "load" as const, value: lb(12.5) }] }],
};
const loadDraft = structuredClone(visitLoads);
deepStrictEqual(caudex.adaptVolume({ version: 1, operation: { plan_loads: visitLoads } }).result,
  { loads: [{ setup: ["plates"], equipmentId: "barbell", decisions: [
    { requested: lb(12.5), effective: lb(15), scope: "total", reason: "rounded" },
  ] }] });
deepStrictEqual(visitLoads, loadDraft);
deepStrictEqual(caudex.runtime.adaptVolume({ version: 1, operation: {
  plan_loads: { ...visitLoads, available: [] },
} }).result, { invalid: "EquipmentUnavailable" });

const plateauReport = caudex.reviewPlateaus(plateauInput);
deepStrictEqual(plateauReport, caudex.runtime.reviewPlateaus(plateauInput));
deepStrictEqual(plateauReport.options, ["hold", "change_rep_range", "switch_progression"]);
deepStrictEqual(plateauReport.findings[0].reason, "persistent");
deepStrictEqual(plateauReport.findings[0].misses, 2);
deepStrictEqual(plateauReport.findings[0].latest?.workout_id, "workout-3");
const systemicReview = caudex.reviewPlateaus({
  ...plateauInput, systemic: { readiness: 400000, confidence: "high" },
  lifts: [...plateauInput.lifts, { ...plateauInput.lifts[0], exercise_id: { bytes: "row" } }],
});
deepStrictEqual(systemicReview.options, ["consider_deload", "reduce_volume", "hold"]);
const staleReview = { ...plateauInput, revision: 2 };
deepStrictEqual(caudex.adaptVolume({ version: 1, operation: { plateau_review: staleReview } }).result,
  { invalid: "InvalidEvidence" });
try {
  caudex.reviewPlateaus(staleReview);
  throw new Error("Accepted future evidence");
} catch (error) {
  if (!(error instanceof CaudexRuntimeError) || !error.message.includes("InvalidEvidence")) throw error;
}
const adaptive = JSON.parse(await readFile(new URL("../examples/browser/adaptive.json", import.meta.url), "utf8"));
for (const count of [15, 16, 17]) {
  const lifts = Array.from({ length: count }, (_, i) => ({
    ...plateauInput.lifts[0], exercise_id: { bytes: "lift-" + i },
  }));
  const { result } = caudex.adaptVolume({ version: 1, operation: { plateau_review: { ...plateauInput, lifts } } });
  if (count > 16) deepStrictEqual(result, { invalid: "TooMuchEvidence" });
  else if (!("plateau_review" in result) || result.plateau_review.findings.length !== count) {
    throw new Error("Plateau review dropped an eligible lift");
  }
}
for (const count of [31, 32, 33]) {
  const sample = adaptive.workouts[0];
  const first = sample.exercises[0];
  const { result } = caudex.adaptVolume({ version: 1, operation: { plateau_rows: {
    exercise: { id: first.exercise_id }, window: { start: 0, end: 2000000000 },
    history: { workouts: [{ ...sample, exercises: [{ ...first, sets: Array(count).fill(first.sets[0]) }] }] },
  } } });
  if (count > 32) deepStrictEqual(result, { invalid: "TooMuchEvidence" });
  else if (!("plateau_rows" in result) || result.plateau_rows.length !== count) {
    throw new Error("Plateau projection truncated evidence");
  }
}
for (const count of [99, 100, 101]) {
  const request = { version: 1, operation: { check_bounds: {
    policy: { warn_repetitions: 99, max_repetitions: 100 },
    exercises: [{ exercise_id: "row", sets: [{
      kind: "working", targetMetrics: [{ code: "repetitions", value: { amount: String(count), unit: "count" } }],
    }] }],
  } } } satisfies AdaptiveRequest;
  const { result } = caudex.adaptVolume(request);
  if (!("bounds" in result) || result.bounds.valid !== (count <= 100) ||
      JSON.stringify(result) !== JSON.stringify(caudex.runtime.adaptVolume(request).result)) {
    throw new Error("typed programming bounds did not preserve the inclusive limit");
  }
  const issue = result.bounds.diagnostics[0];
  if (count === 99 ? issue !== undefined :
      issue?.severity !== (count === 100 ? "warning" : "hard") ||
      issue.requested !== String(count) || issue.allowed !== String(count - 1) ||
      !issue.path || !issue.policy) {
    throw new Error("programming bounds lost diagnostic evidence or warning severity");
  }
}
const manyWarnings = caudex.adaptVolume({ version: 1, operation: { check_bounds: {
  policy: { max_sets: 34, warn_repetitions: 8, max_repetitions: 10 },
  exercises: [{ exercise_id: "row", sets: Array.from({ length: 34 }, (_, i) => ({
    kind: "working", targetMetrics: [{ code: "repetitions", value: { amount: i === 33 ? "11" : "9", unit: "count" } }],
  })) }],
} } }).result;
if (!("bounds" in manyWarnings) || manyWarnings.bounds.valid || !manyWarnings.bounds.truncated ||
    manyWarnings.bounds.diagnostics.length !== 33 ||
    manyWarnings.bounds.diagnostics.at(-1)?.severity !== "hard") {
  throw new Error("warning truncation hid the final hard violation");
}
const benchEstimate = {
  exercise_id: { bytes: "bench" },
  target_reps: 5,
  target_rir: 2,
  as_of: { bytes: "2026-08-16T12:00:00Z" },
  catalog: { exercises: [{ id: { bytes: "bench" } }] },
};
const untested = caudex.adaptVolume({ version: 1, operation: { estimate: benchEstimate } }).result;
if (!("capability" in untested) || untested.capability.e1rm_grams !== null ||
    untested.capability.confidence !== "low" || !untested.capability.calibration) {
  throw new Error("missing history must yield calibration without an invented reference");
}
const tested = caudex.runtime.adaptVolume({ version: 1, operation: { estimate: {
  ...benchEstimate, catalog: adaptive.compose.snapshot.catalog, history: { workouts: adaptive.workouts },
} } }).result;
// Each session has a 190 lb top set at five reps and RPE 8, plus two backoffs.
if (!("capability" in tested) || tested.capability.e1rm_grams !== 106_292 ||
    tested.capability.evidence.filter(row => row.weight > 0).length !== 2 ||
    tested.capability.reference_load !== null) {
  throw new Error("WASM estimate lost unit conversion, session grouping or host acceptance");
}
const transferred = caudex.adaptVolume({ version: 1, operation: { estimate: {
  ...benchEstimate,
  catalog: { exercises: ["bench", "paused"].map(bytes => ({
    id: { bytes }, knowledge: { familyId: "press", loadingMode: "external_load" as const },
  })) },
  observations: [{
    id: "prior-test", exercise_id: "paused", kind: "estimated_one_rep_max",
    value: { amount: "100", unit: "kg" }, observed_at: benchEstimate.as_of.bytes,
  }],
  transfer: { source_id: { bytes: "paused" }, percent: 90 },
  accept_reference: true,
} } }).result;
if (!("capability" in transferred) || transferred.capability.e1rm_grams !== 90_000 ||
    !transferred.capability.evidence[0]?.transferred || !transferred.capability.calibration ||
    transferred.capability.reference_load !== null) {
  throw new Error("a mapped profile estimate must stay qualified even when acceptance is requested");
}
const invalidTarget = caudex.adaptVolume({ version: 1, operation: { estimate: {
  ...benchEstimate, target_reps: 0,
} } }).result;
if (!("invalid" in invalidTarget)) throw new Error("WASM estimate accepted a zero repetition target");
const measured = caudex.adaptVolume({
  version: 1, operation: { observe: {
    ...adaptive.compose.snapshot,
    history: { workouts: [adaptive.workouts[0]] },
    prescribed: [adaptive.prescribed[0]],
  } },
}).result;
if (!("observed" in measured) ||
    measured.observed.volume.muscles.find(m => m.muscle_id.bytes === "chest")?.completed_credit !== 6_000_000 ||
    measured.observed.volume.muscles.find(m => m.muscle_id.bytes === "triceps")?.completed_credit !== 1_500_000 ||
    measured.observed.recovery.muscles.find(m => m.muscle_id.bytes === "chest")?.readiness == null ||
    measured.observed.recovery.systemic.readiness == null) {
  throw new Error("WASM observation failed to derive local credit, indirect credit, or readiness");
}
const evaluateAdaptive = { version: 1, operation: { evaluate: adaptive.evaluate } } satisfies AdaptiveRequest;
const evaluated = caudex.adaptVolume(evaluateAdaptive);
if (!("proposal" in evaluated.result) ||
    JSON.stringify(evaluated) !== JSON.stringify(caudex.runtime.adaptVolume(evaluateAdaptive))) {
  throw new Error("typed adaptive evaluation was unavailable or non-deterministic");
}
const { proposal } = evaluated.result;
if (proposal.decision !== "increase" || proposal.effective_delta !== 1_000_000 ||
    proposal.evidence.favorable_run !== 2 || proposal.evidence.active_reports?.[0] !== 3 ||
    proposal.evidence.active_reports[1] !== 3) {
  throw new Error("adaptive WASM evaluation did not preserve exposure evidence or credit");
}
const resolveAdaptive = (action: "accept" | "reject") => caudex.adaptVolume({
  version: 1, operation: { resolve: { inputs: adaptive.evaluate, proposal, choice: { action } } },
}).result;
const acceptedVolume = resolveAdaptive("accept");
const rejectedVolume = resolveAdaptive("reject");
if (!("accepted" in acceptedVolume) || !("accepted" in rejectedVolume) ||
    acceptedVolume.accepted.target.preferred_minimum !== proposal.proposed.preferred_minimum ||
    rejectedVolume.accepted.target.preferred_minimum !== proposal.current.preferred_minimum) {
  throw new Error("adaptive WASM host decisions did not preserve target semantics");
}
const replayedVolume = caudex.adaptVolume({
  version: 1, operation: { resolve: {
    inputs: { ...adaptive.evaluate, state: acceptedVolume.accepted }, proposal, choice: { action: "accept" },
  } },
}).result;
if (!("invalid" in replayedVolume) || replayedVolume.invalid !== "StaleProposal") {
  throw new Error("adaptive WASM accepted a stale proposal");
}
const composeAdaptive = (state: typeof acceptedVolume.accepted) => caudex.adaptVolume({
  version: 1, operation: { compose: { ...adaptive.compose, accepted: [state] } },
}).result;
const moreWork = composeAdaptive(acceptedVolume.accepted);
const originalWork = composeAdaptive(rejectedVolume.accepted);
if (!("session" in moreWork) || !("session" in originalWork) ||
    moreWork.session.realization?.achieved_credit !== 7_000_000 ||
    originalWork.session.realization?.achieved_credit !== 6_000_000 ||
    moreWork.session.prescription.exercises.find(e => e.exerciseId === "fly")?.sets.length !== 4 ||
    originalWork.session.prescription.exercises.find(e => e.exerciseId === "fly")?.sets.length !== 3 ||
    moreWork.session.prescription.exercises.find(e => e.exerciseId === "bench")?.sets
      .map(set => set.kind).join(",") !== "top,backoff,backoff") {
  throw new Error("adaptive WASM acceptance did not change the prescription");
}
// Activity-priced trials must explain the accepted volume shortfall with
// the same rounded increment they used to decide whether another set fits.
const timedAdaptive = structuredClone(adaptive.compose);
timedAdaptive.accepted = [acceptedVolume.accepted];
timedAdaptive.constraints.hard_maximum_minutes = 29;
for (const estimate of timedAdaptive.durations) {
  if (estimate.slot_id.bytes !== "accessory") continue;
  estimate.minutes = 0;
  estimate.activity = { sets: 3, timing: {
    active_seconds: 45, rest_seconds: 90, setup_seconds: 60, transition_seconds: 60,
  } };
}
const explained = caudex.adaptVolume({ version: 1, detail: "detailed", operation: { compose: timedAdaptive } });
if (!("session" in explained.result) || explained.result.session.realization?.actual_sets !== 3 ||
    !explained.trace?.nodes.some(n => n.code === "planning.duration" && n.before === "29" &&
      n.after === "28" && n.reason === "time_limit")) {
  throw new Error("adaptive duration trace lost the marginal set constraint");
}
// The accessory asks for 48 lb. Its 5 lb quantum rounds it up to 50 lb.
const rounded = structuredClone(adaptive.compose);
const accessory = rounded.slots[1].progression.method.double_progression.config;
accessory.initialLoad.amount = "48";
accessory.rounding.quantum.amount = "5";
for (const increase of ["5", "4.99"]) {
  const result = caudex.adaptVolume({ version: 1, operation: { compose: {
    ...rounded,
    bounds: { jumps: [{
      exercise_id: "fly", baseline: { amount: "45", unit: "lb" },
      maximum_increase: { amount: increase, unit: "lb" },
    }] },
  } } }).result;
  if (increase === "5") {
    if (!("session" in result) || !result.session.bounds?.valid ||
        result.session.prescription.exercises.find(e => e.exerciseId === "fly")
          ?.sets[0]?.targetMetrics.find(m => m.code === "load")?.value.amount !== "50") {
      throw new Error("exact jump ceiling did not retain the rounded accessory");
    }
  } else if (!("bounds" in result) || result.bounds.valid ||
      !result.bounds.diagnostics.some(issue => issue.severity === "hard")) {
    throw new Error("a rounded load over the jump ceiling escaped composition");
  }
}
// Both exercises fit separately. The substitution adds indirect triceps credit
// that only exceeds the cap when combined with the required bench work.
const substituted = structuredClone(adaptive.compose);
substituted.budget = null;
substituted.slots[1].presence = "required";
substituted.snapshot.catalog.exercises[2].muscle_contributions.push({
  muscle_id: { bytes: "triceps" }, role: "secondary",
});
substituted.constraints.available_equipment_ids.push({ bytes: "dumbbell" });
substituted.constraints.slot_exercises = [
  { slot_id: { bytes: "accessory" }, exercise_id: { bytes: "db-fly" } },
];
for (const cap of [3_000_000, 2_999_999]) {
  substituted.snapshot.targets.find((target: { muscle_id: { bytes: string } }) =>
    target.muscle_id.bytes === "triceps").hard_cap = cap;
  const result = caudex.adaptVolume({ version: 1, operation: { compose: substituted } }).result;
  if (cap === 3_000_000) {
    if (!("session" in result) ||
        !result.session.prescription.exercises.some(e => e.exerciseId === "db-fly")) {
      throw new Error("a substitution at the aggregate indirect cap should be feasible");
    }
  } else if (!("volume_conflict" in result) ||
      result.volume_conflict.conflict.muscle_id.bytes !== "triceps" ||
      result.volume_conflict.conflict.proposed !== 3_000_000 ||
      result.volume_conflict.conflict.hard_cap !== cap) {
    throw new Error("substituted work escaped the aggregate indirect cap");
  }
}
function programLibrary(request: AdaptiveProgramsLibraryRequest) {
  const { result } = caudex.adaptVolume({ version: 1, operation: { program_library: request } });
  if (!("program_library" in result)) throw new Error("program library failed " + JSON.stringify(result));
  return result.program_library;
}
const listed = programLibrary({ list: {} });
if (!("entries" in listed) || listed.entries.length !== 11 ||
    new Set(listed.entries.map(e => e.id)).size !== listed.entries.length) {
  throw new Error("program discovery omitted or duplicated a first-party preset");
}
const libraryTime = { bytes: "2026-01-04T12:00:00Z" };
for (const entry of listed.entries) {
  const reference = { id: entry.id, version: entry.version };
  const selected = programLibrary({ select: reference });
  if (!("selected" in selected) || JSON.stringify(selected.selected) !== JSON.stringify(entry)) {
    throw new Error("program selection disagrees with discovery for " + entry.id);
  }
  const sample = programLibrary({ example: reference });
  if (!("example" in sample)) throw new Error("missing program example for " + entry.id);
  const created = programLibrary({ instantiate: sample.example });
  if (!("saved" in created) || created.saved.program.version !== entry.version ||
      created.saved.state.revision !== 0 ||
      created.saved.instance.definition.fingerprint !== created.saved.program.fingerprint) {
    throw new Error("program example did not create a pinned instance for " + entry.id);
  }
  const prepare = { saved: created.saved, as_of: libraryTime };
  const first = programLibrary({ prepare });
  if (!("prepared" in first) || first.prepared.on_completion.expected_revision !== 0) {
    throw new Error("program snapshot could not be prepared for " + entry.id);
  }
  const composed = caudex.adaptVolume({ version: 1, operation: { compose: first.prepared.compose } }).result;
  if (!("session" in composed) || !composed.session.prescription.exercises.length ||
      composed.session.plan.origin.definition_fingerprint !== created.saved.program.fingerprint) {
    throw new Error("program example did not compose for " + entry.id + ": " + JSON.stringify(composed));
  }
  if (entry.minimum_history > 0) {
    const missing = programLibrary({ instantiate: { ...sample.example, history: { workouts: [] } } });
    if (!("missing" in missing) || missing.missing.code !== "history" ||
        missing.missing.minimum !== entry.minimum_history) {
      throw new Error("program eligibility did not identify the missing history");
    }
  }
  if (entry.id === "full_body_2") {
    const unsupported = programLibrary({ select: { ...reference, version: 999 } });
    if (!("missing" in unsupported) || unsupported.missing.code !== "version") {
      throw new Error("program selection silently substituted a version");
    }
    const missing = programLibrary({ instantiate: { ...sample.example, available_equipment_ids: [] } });
    if (!("missing" in missing) || missing.missing.code !== "equipment" || !missing.missing.id) {
      throw new Error("program eligibility did not identify the missing equipment");
    }
    const customized = programLibrary({ instantiate: {
      ...sample.example,
      minutes: 28,
      accessory: { role_id: { bytes: "squat-day" }, exercise_id: { bytes: "barbell-calf-raise" } },
    } });
    if (!("saved" in customized) || customized.saved.minutes !== 28 ||
        customized.saved.program.fingerprint === created.saved.program.fingerprint ||
        !customized.saved.program.blocks[0].roles[0].items.some(item =>
          item.presence === "optional" && "fixed" in item.selection &&
          item.selection.fixed.bytes === "barbell-calf-raise")) {
      throw new Error("program overrides were lost from the new snapshot");
    }
    const replay = programLibrary({ prepare: structuredClone(prepare) });
    if (JSON.stringify(first) !== JSON.stringify(replay)) throw new Error("saved program replay changed");
  }
}
// Compile the same data-only document as the packed Node consumer.
const authored = JSON.parse(await readFile(
  new URL("../examples/typescript-node/upper-lower.json", import.meta.url), "utf8",
)) as AdaptiveCanonicalProgramDefinitionDocument;
const validated = caudex.validateProgramDefinition({ definition: authored });
if (!validated.valid || !validated.normalizedDefinition ||
    validated.normalizedDefinition.configurationFingerprint === "auto") {
  throw new Error("custom compilation failed " + JSON.stringify(validated.issues));
}
const canonicalDefinition = JSON.stringify(validated.normalizedDefinition);
const roundTrip = caudex.runtime.validateProgramDefinition({ definition: JSON.parse(canonicalDefinition) });
if (!roundTrip.valid || JSON.stringify(roundTrip.normalizedDefinition) !== canonicalDefinition) {
  throw new Error("the normalized program changed after a canonical JSON round trip");
}

function expectProgramIssue(
  code: string, path: string, edit: (input: AdaptiveCanonicalProgramDefinitionDocument) => void,
) {
  const definition = structuredClone(authored);
  edit(definition);
  const checked = caudex.validateProgramDefinition({ definition });
  if (checked.valid || checked.normalizedDefinition ||
      !checked.issues.some(issue => issue.code === code && issue.path === path)) {
    throw new Error("expected " + code + " at " + path + ", received " + JSON.stringify(checked));
  }
}
expectProgramIssue("program.pool_unknown", "/definition/blocks/0/sessionRoles/0/items/1/dynamic/poolId", definition => {
  const slot = definition.blocks[0].sessionRoles[0].items[1];
  if (!("dynamic" in slot)) throw new Error("Expected dynamic accessory");
  slot.dynamic.poolId = "missing";
});
expectProgramIssue("program.cycle", "/definition/blocks/0/nextBlockId", definition => {
  definition.blocks[0].nextBlockId = definition.blocks[0].id;
});
expectProgramIssue("program.rep_range", "/definition/authoring/defaultPolicy/config/maximum", definition => {
  Object.assign(definition.authoring!.defaultPolicy!.config, { family: "fixed_double", target: 12, maximum: 8 });
});
expectProgramIssue("program.policy_incompatible", "/definition/authoring/defaultPolicy/config/family", definition => {
  definition.authoring!.defaultPolicy!.config.mode = "bodyweight";
});
expectProgramIssue("program.version", "/definition/authoring/policyVersion", definition => {
  definition.authoring!.policyVersion = 999;
});

const customSample = programLibrary({ example: { id: "full_body_2", version: 1, equipment: "barbell" } });
if (!("example" in customSample)) throw new Error("Expected runnable barbell example");
const customKit = programLibrary({ instantiate: customSample.example });
if (!("saved" in customKit)) throw new Error("Missing catalog for authored sessions");
const customRun = caudex.instantiateProgram({
  definition: validated.normalizedDefinition,
  instanceId: "host-run", athleteId: "host-athlete", lifecycle: "active", configuration: {},
});
// Restore and consume a turn even if no feasible prescription is available.
for (const source of [{ authored: customRun }, { recipe: customKit.saved }]) {
  const restored = caudex.programVisit({ source, action: "validate" });
  deepStrictEqual(restored.state.revision, 0);
  const visit = { source, disposition: "skipped" as const };
  const { proposal, occurrence } = caudex.runtime.programVisit({ ...visit, action: "propose" });
  if (!proposal || !occurrence) throw new Error("Missing skip proposal or occurrence");
  deepStrictEqual(occurrence.status, "skipped");
  const acceptance = { ...visit, proposal, action: "accept" as const };
  const accepted = caudex.programVisit(acceptance);
  deepStrictEqual(accepted.state.revision, 1);
  throws(() => caudex.programVisit({ ...acceptance, disposition: "completed" }), CaudexRuntimeError);
  const forged = structuredClone(acceptance);
  if (!("advance" in forged.proposal.outcome)) throw new Error("Expected a successor");
  forged.proposal.outcome.advance.revision++;
  throws(() => caudex.programVisit(forged), CaudexRuntimeError);
  deepStrictEqual(caudex.programVisit(acceptance), accepted);
}
const classic = JSON.parse(await readFile(
  new URL("../fixtures/operations/resolve-planned-session-v1.json", import.meta.url), "utf8",
)).payload;
const initialized = caudex.instantiateClassicProgram({
  definition: classic.definition, instanceId: classic.instance.id, athleteId: classic.instance.athleteId,
  lifecycle: "active", configuration: {},
});
deepStrictEqual(initialized.state, classic.state);
const advance = { ...classic, intent: caudex.runtime.resolvePlannedSession(classic), status: "skipped" };
const classicProposal = caudex.proposeProgramAdvancement(advance);
const classicAccepted = caudex.acceptProgramAdvancement({ advancement: advance, proposal: classicProposal });
deepStrictEqual(classicAccepted.completedOccurrenceCount, 0);
deepStrictEqual(classicAccepted.completed, true);
deepStrictEqual(caudex.validateProgramSnapshot({
  definition: classic.definition, instance: classic.instance, state: classicAccepted,
}).valid, true);
throws(() => caudex.acceptProgramAdvancement({ advancement: advance, proposal: {
  ...classicProposal, nextState: { ...classicAccepted, microcycleIndex: 0 },
} }), CaudexRuntimeError);
throws(() => caudex.instantiateClassicProgram({
  definition: customRun.definition, instanceId: "mixed", athleteId: "host-athlete", configuration: {},
}), CaudexRuntimeError);

const customInput = {
  saved: customRun, catalogId: "caudex.barbell", catalogVersion: 1,
  snapshot: { as_of: libraryTime, catalog: customKit.saved.catalog },
  constraints: { available_equipment_ids: customKit.saved.equipment_ids },
};
const closedGym = caudex.prepareProgram({ ...customInput, constraints: { available_equipment_ids: [] } });
const unavailable = caudex.adaptVolume({ version: 1, operation: { compose: closedGym.compose } }).result;
if (!("unsatisfiable" in unavailable)) throw new Error("missing equipment must be a planning outcome");

for (const mutate of ["definition", "catalog"] as const) {
  const stale = structuredClone(customInput);
  if (mutate === "catalog") stale.catalogVersion++;
  else stale.saved.definition.version = "2";
  try {
    caudex.prepareProgram(stale);
    throw new Error("saved run silently accepted a changed " + mutate);
  } catch (error) {
    if (!(error instanceof CaudexRuntimeError)) throw error;
  }
}

const fixedLifts = ["bench-press", "back-squat", null, "deadlift"];
for (const [index, role] of authored.blocks[0].sessionRoles.entries()) {
  const prepared = caudex.runtime.prepareProgram(customInput);
  const { compose, on_completion } = prepared;
  if (compose.origin.role_id.bytes !== role.id || compose.origin.planning_state_revision !== index ||
      compose.goals?.primary?.family === undefined || !("hypertrophy" in compose.goals.primary.family) ||
      !compose.priorities?.some(p => p.muscle_id.bytes === "chest" && p.weight === 3) ||
      !compose.snapshot.targets?.some(t => t.muscle_id.bytes === "quads" && t.minimum === 4_000_000)) {
    throw new Error("program intent lost the scheduled role, goals, weights or maintenance floor: " + role.id);
  }
  const resolved = caudex.adaptVolume({ version: 1, operation: { compose } }).result;
  if (!("session" in resolved)) throw new Error("composition failed for " + role.id + ": " + JSON.stringify(resolved));
  const { plan, prescription } = resolved.session;
  if (plan.slots.length !== 2 || (fixedLifts[index] &&
      !prescription.exercises.some(e => e.exerciseId === fixedLifts[index]))) {
    throw new Error("missing fixed work or a dynamic accessory in " + role.id);
  }
  for (const item of role.items) {
    if (!("dynamic" in item)) continue;
    const pool = authored.authoring!.pools!.find(p => p.id === item.dynamic.poolId);
    const actual = plan.slots.find(slot => slot.slot_id.bytes === item.dynamic.id);
    if (!actual || !pool?.exerciseIds.includes(actual.exercise_id.bytes)) {
      throw new Error("selected exercise outside the declared pool for " + role.id);
    }
  }
  if (!("advance" in on_completion.outcome)) throw new Error("missing authored advancement");
  customInput.saved = { ...customInput.saved, state: on_completion.outcome.advance };
}
if (customInput.saved.state.microcycle_index !== 1 || customRun.state.revision !== 0 ||
    JSON.stringify(customRun.definition) !== canonicalDefinition) {
  throw new Error("advancing a rotation changed the original saved program");
}

// Author the full_body_2 recipe independently. Only the catalog and equipment
// are reused, so a change in lane defaults or ordering is observable.
const twoDayRoles = [
  { id: "squat-day", lifts: ["back-squat", "bench-press", "barbell-row", "barbell-curl"] },
  { id: "hinge-day", lifts: ["deadlift", "overhead-press", "barbell-pullover", "barbell-calf-raise"] },
];
const twoDay = caudex.instantiateProgram({
  instanceId: "two-day-run", athleteId: "host-athlete", lifecycle: "active", configuration: {},
  definition: {
    id: "host-full-body", version: "1", displayName: "Two days", configurationFingerprint: "auto",
    strategy: { id: "caudex.declarative", configVersion: 1, config: {} },
    authoring: {
      catalogId: "caudex.barbell", catalogVersion: 1,
      defaultPolicy: { config: {
        family: "dynamic_rir", workingSets: 2, target: 12,
        initialLoad: { amount: "5", unit: "kg" }, loadIncrement: { amount: "2.5", unit: "kg" },
      } },
    },
    blocks: [{
      id: "training", microcycleCount: 4,
      schedule: { rotation: { roleIds: ["squat-day", "hinge-day"], frequency: { sessions: 2, days: 7 } } },
      sessionRoles: twoDayRoles.map(({ id, lifts }) => ({
        id, expectedDurationMinutes: 60,
        items: lifts.map((exerciseId, i) => ({ fixed: {
          id: ["primary", "support", "support-2", "accessory"][i], exerciseId,
          optional: i === 3, ordering: { priorityTier: i },
          policy: i === 0 ? { config: {
            family: "dynamic_rir", workingSets: 4, target: 8,
            initialLoad: { amount: "20", unit: "kg" }, loadIncrement: { amount: "2.5", unit: "kg" },
          } } : undefined,
        } })),
      })),
    }],
  },
});
let fromHost = twoDay;
let fromLibrary = customKit.saved;
for (const role of twoDayRoles) {
  const reference = programLibrary({ prepare: { saved: fromLibrary, as_of: libraryTime } });
  if (!("prepared" in reference)) throw new Error("Unable to prepare the two-day preset");
  const baseline = reference.prepared;
  const host = caudex.prepareProgram({
    ...customInput, saved: fromHost,
    constraints: { ...customInput.constraints, hard_maximum_minutes: 60 },
    durations: role.lifts.map((bytes, i) => ({
      exercise_id: { bytes }, slot_id: { bytes: ["primary", "support", "support-2", "accessory"][i] },
      minutes: i === 0 ? 12 : 8,
    })),
  });
  // The canonical runtime omits null optional fields. The adaptive envelope
  // emits them explicitly. Both represent the same unset values.
  const normalized = (value: unknown) => JSON.stringify(value, (_, v) => v === null ? undefined : v);
  if (host.compose.origin.role_id.bytes !== role.id ||
      normalized(host.compose.slots) !== normalized(baseline.compose.slots)) {
    throw new Error("normalized authored slots diverged from full_body_2 on " + role.id);
  }
  const sessions = [host, baseline].map(({ compose }) => {
    const result = caudex.adaptVolume({ version: 1, operation: { compose } }).result;
    if (!("session" in result)) throw new Error("Unable to compose " + role.id);
    return result.session.prescription.exercises;
  });
  if (sessions[0].length !== 4 || normalized(sessions[0]) !== normalized(sessions[1])) {
    throw new Error("authored prescription diverged from full_body_2 on " + role.id);
  }
  if (!("advance" in host.on_completion.outcome) || !("advance" in baseline.on_completion.outcome)) {
    throw new Error("missing advancement for " + role.id);
  }
  fromHost = { ...fromHost, state: host.on_completion.outcome.advance };
  fromLibrary = { ...fromLibrary, state: baseline.on_completion.outcome.advance };
}

const mixedGoals = {
  primary: { family: { powerlifting_practice: {} } },
  secondary: [{ family: { strength: {} } }, { family: { general_fitness: {} } }],
  requirements: [
    { slot_id: "main", kind: "practice", exercise_id: "bench" },
    { slot_id: "accessory", kind: "maintenance", minimum_sets: 2 },
  ],
} satisfies AdaptiveAthleteProfileGoalSet;
const withGoals = (goals: AdaptiveAthleteProfileGoalSet) => caudex.adaptVolume({
  version: 1, operation: { compose: {
    ...adaptive.compose, goals, goal_sources: {
      primary: "athlete_profile",
      requirements: goals.requirements?.map(r => r.kind === "practice" ? "program" : "session"),
    },
  } },
}).result;
const practice = withGoals(mixedGoals);
const reordered = withGoals({
  ...mixedGoals,
  secondary: [...mixedGoals.secondary].reverse(),
  requirements: [...mixedGoals.requirements].reverse(),
});
if (!("session" in practice) ||
    practice.session.goal_intent?.sources?.primary !== "athlete_profile" ||
    !practice.session.goal_intent.sources.requirements?.includes("program") ||
    !practice.session.goal_intent.sources.requirements.includes("session") ||
    !practice.session.goal_intent.secondary_blend ||
    !practice.session.goal_intent.decisions.some(d => d.required && d.purpose === "maintenance" &&
      d.minimum_sets === 2 && d.prescription_source === "program") ||
    JSON.stringify(practice) !== JSON.stringify(reordered) ||
    !practice.session.prescription.exercises.some(e => e.exerciseId === "bench") ||
    !practice.session.prescription.exercises.some(e => e.exerciseId === "fly" && e.sets.length >= 2)) {
  throw new Error("adaptive WASM lost mandatory practice, maintenance or stable goal ordering");
}
const conflict = withGoals({
  ...mixedGoals,
  requirements: [...mixedGoals.requirements, { slot_id: "main", kind: "practice", exercise_id: "fly" }],
});
if (!("goal_conflict" in conflict) || conflict.goal_conflict.code !== "incompatible_exercises" ||
    conflict.goal_conflict.slot_id?.bytes !== "main") {
  throw new Error("adaptive WASM failed to explain incompatible practice requirements");
}
const endurance = caudex.adaptVolume({ version: 1, operation: { compose: {
  origin: adaptive.compose.origin,
  window: adaptive.compose.window,
  goals: { primary: { family: { muscular_endurance: {} } }, equipment_mode: "bodyweight_only" },
  goal_managed_slots: [{ bytes: "main" }],
  slots: [{
    id: { bytes: "main" }, selection: { adaptive: {} },
    progression: {
      state_id: { bytes: "fresh" },
      method: { policy: { config: { family: "rep_target", mode: "bodyweight" } } },
    },
  }],
  snapshot: {
    as_of: adaptive.compose.snapshot.as_of,
    catalog: { exercises: [
      { id: { bytes: "bench" } },
      { id: { bytes: "pushup" }, knowledge: { loadingMode: "bodyweight" } },
    ] },
  },
} } }).result;
if (!("session" in endurance) || endurance.session.goal_intent?.configured_slots[0]?.bytes !== "main" ||
    endurance.session.goal_intent.decisions[0]?.prescription_source !== "goal_policy" ||
    endurance.session.prescription.exercises[0].exerciseId !== "pushup" ||
    endurance.session.prescription.exercises[0].sets.length !== 3 ||
    !endurance.session.prescription.exercises[0].sets.every(set =>
      set.targetMetrics.some(m => m.code === "repetitions" && m.value.amount === "18") &&
      set.targetMetrics.every(m => m.code !== "load"))) {
  throw new Error("adaptive WASM failed to prescribe unloaded endurance work");
}
// The previous window still affects recovery. It contributes no credit to the
// new window, and a transient restriction cannot rewrite the accepted target.
const tired = structuredClone(adaptive.compose);
tired.accepted = [acceptedVolume.accepted];
tired.prior_history = { workouts: [{ ...adaptive.workouts[1], id: { bytes: "recent" }, started_at: tired.snapshot.as_of, completed_at: tired.snapshot.as_of }] };
tired.snapshot.observations = [];
const limited = caudex.adaptVolume({ version: 1, operation: { compose: tired } }).result;
if (!("session" in limited) || limited.session.realization?.binding !== "recovery_limit" ||
    limited.session.realization.requested_credit !== 7_000_000 ||
    limited.session.realization.actual_sets !== 2 ||
    limited.session.volume.muscles.find(m => m.muscle_id.bytes === "chest")?.completed_credit !== 0) {
  throw new Error("cross-window recovery lost its temporary scope " + JSON.stringify(limited));
}

// A separate lower-body rotation has the same structure but different targets.
const lower = JSON.parse(JSON.stringify(adaptive)
  .replaceAll("chest", "quads").replaceAll("triceps", "glutes")
  .replaceAll("bench", "squat").replaceAll("fly", "extension"));
for (const event of lower.evaluate.exposures) {
  event.feedback[1].soreness = "high";
  event.feedback[1].recovery_timing = "still_sore";
  event.performance = "missed";
  event.volume.completed_credit = 5_000_000;
  event.volume.completed_raw_sets = event.volume.direct_raw_sets = 5;
}
const local = caudex.adaptVolume({ version: 1, operation: { evaluate: lower.evaluate } }).result;
if (!("proposal" in local) || local.proposal.decision !== "decrease" ||
    !local.proposal.evidence.conflicting || local.proposal.reason !== "poor_tolerance") {
  throw new Error("persistent soreness plus failed prescriptions must outrank weak stimulus");
}
const reduced = caudex.adaptVolume({ version: 1, operation: { resolve: {
  inputs: lower.evaluate, proposal: local.proposal, choice: { action: "accept" },
} } }).result;
if (!("accepted" in reduced)) throw new Error("local reduction rejected");
const lessWork = caudex.adaptVolume({ version: 1, operation: { compose: {
  ...lower.compose, accepted: [reduced.accepted],
} } }).result;
if (!("session" in lessWork) || lessWork.session.realization?.actual_sets !== 2 ||
    lessWork.session.realization.achieved_credit !== 5_000_000 ||
    lessWork.session.volume.muscles.find(m => m.muscle_id.bytes === "glutes")?.target?.hard_cap !== 2_000_000) {
  throw new Error("quad reduction must preserve unrelated caps and required squat work");
}
for (const invalid of [{}, { evaluate: { revision: Number.MAX_SAFE_INTEGER + 1 } }]) {
  try {
    caudex.adaptVolume({ version: 1, operation: invalid } as AdaptiveRequest);
    throw new Error("adaptive volume accepted malformed or imprecise input");
  } catch (error) {
    if (!(error instanceof CaudexRuntimeError)) throw error;
  }
}

const substitutionRequest = {
  schemaVersion: 1,
  exerciseId: "incline-dumbbell-press",
  role: { movementPatterns: ["horizontal-push"] },
  catalog: request.catalog,
  alternativeLimit: 2,
} satisfies ExerciseSubstitutionRequest;
const substitutions = caudex.findSubstitutes(substitutionRequest);
if (substitutions.progressionStateTransfer !== "independent") {
  throw new Error("substitution result did not preserve progression-state isolation");
}
const equipmentSelection = caudex.rankExercises({
  role: {},
  catalog: [
    { id: "a-rack-press", equipmentIds: ["rack"] },
    { id: "b-bodyweight-press" },
  ],
  context: { availableEquipmentIds: [] },
  alternativeLimit: 1,
  rejectionLimit: 1,
});
if (equipmentSelection.selected?.exerciseId !== "b-bodyweight-press" ||
    equipmentSelection.rejected[0]?.reason !== "equipment_unavailable") {
  throw new Error("hard equipment eligibility was not preserved across WASM");
}
const configurablePress = {
  id: "custom:press",
  knowledge: {
    equipmentConfigurations: [["barbell", "bench"], ["dumbbell", "support"]],
    modalities: ["strength", "powerlifting"],
    loadingMode: "external_load",
    progressionCapabilities: { externalLoad: true, repetitions: true },
  },
} satisfies Exercise;
for (const availableEquipmentIds of [["barbell", "bench"], ["dumbbell", "support"], ["barbell"], ["barbell", "support"]]) {
  const result = caudex.rankExercises({
    role: {}, catalog: [configurablePress], context: { availableEquipmentIds },
  });
  const expected = configurablePress.knowledge.equipmentConfigurations.some(setup => setup.every(id => availableEquipmentIds.includes(id)));
  if (Boolean(result.selected) !== expected) throw new Error("WASM selection combined partial equipment configurations");
}
const fixedConflict = caudex.rankExercises({
  role: { fixedExerciseId: "missing-fixed" },
  catalog: [{ id: "available" }],
});
if (!fixedConflict.unsatisfiable || fixedConflict.conflict !== "fixed_exercise_missing") {
  throw new Error("missing fixed exercise did not produce a structured conflict");
}
const tieA = caudex.rankExercises({ role: {}, catalog: [{ id: "b" }, { id: "a" }] });
const tieB = caudex.rankExercises({ role: {}, catalog: [{ id: "a" }, { id: "b" }] });
if (tieA.selected?.exerciseId !== "a" || tieB.selected?.exerciseId !== "a") {
  throw new Error("catalog order changed deterministic selection tie-breaking");
}
const scope = { roleId: "press", locationId: "gym" };
const reviewRequest = {
  version: 1,
  ...scope,
  asOfDay: 12,
  exerciseId: "b",
  opportunities: [10, 11, 12].map(day => ({
    ...scope, day, revision: 1, opportunityId: `slot-${day}`, workoutId: `workout-${day}`,
    recommendationId: `plan-${day}`, recommendedId: "a", actualId: "b", reason: "voluntary" as const,
  })),
} satisfies PreferenceReviewRequest;
const review = caudex.reviewPreferences(reviewRequest);
if (review.proposal?.direction !== "prefer" || !review.rejection || review.positive !== 3 ||
    review.sources.some(source => source.change !== "swap" || source.signal !== "positive") ||
    JSON.stringify(review) !== JSON.stringify(caudex.runtime.reviewPreferences(reviewRequest))) {
  throw new Error("preference review did not retain scoped voluntary swaps");
}
const preferenceReview = { ...scope, asOfDay: 12, accepted: [review.proposal] };
const options = { role: {}, catalog: [{ id: "a" }, { id: "b" }] };
if (caudex.rankExercises(options).selected?.exerciseId !== "a" ||
    caudex.rankExercises({ ...options, context: { preferenceReview } }).selected?.exerciseId !== "b" ||
    caudex.rankExercises({ ...options, context: {
      preferenceReview, policy: { preferredExercises: ["a"] },
    } }).selected?.exerciseId !== "a") {
  throw new Error("ranking did not respect host acceptance and explicit intent");
}
if (caudex.reviewPreferences({ ...reviewRequest, rejection: review.rejection }).proposal) {
  throw new Error("rejected evidence produced another preference proposal");
}
try {
  caudex.reviewPreferences({ ...reviewRequest, asOfDay: Number.NaN });
  throw new Error("preference review accepted a non-integer day");
} catch (error) {
  if (!(error instanceof CaudexRuntimeError)) throw error;
}
for (const catalogSize of [50, 250, 1000]) {
  const benchmarkCatalog: Exercise[] = Array.from(
    { length: catalogSize },
    (_, index) => ({ id: `benchmark-exercise-${String(index).padStart(4, "0")}` }),
  );
  const started = performance.now();
  for (let iteration = 0; iteration < 20; iteration += 1) {
    caudex.rankExercises({ role: {}, catalog: benchmarkCatalog, alternativeLimit: 8, rejectionLimit: 0 });
  }
  const elapsedMilliseconds = performance.now() - started;
  console.log(`selection_benchmark_size=${catalogSize} iterations=20 elapsed_ms=${elapsedMilliseconds.toFixed(3)}`);
}
if (result.recommendation.resolvedTrainingContext?.availableMinutes !== 35 ||
    result.recommendation.resolvedTrainingContext.preferences[0]?.source !== "athlete_profile") {
  throw new Error("recommendation did not snapshot the resolved athlete/session context");
}
const layeredRequest = structuredClone(request);
if (!layeredRequest.athleteProfile) throw new Error("fixture requires an athlete profile");
layeredRequest.athleteProfile.goals = {
  primary: { id: "hypertrophy" }, targetMinutes: 60,
  requirements: [{ slotId: "arms", kind: "priority", minimumSets: 2 }],
};
layeredRequest.trainingContext = { ...layeredRequest.trainingContext, goals: {
  targetMinutes: 25, equipmentMode: "unrestricted",
  requirements: [{ slotId: "squat", exerciseId: "back-squat", kind: "priority", maximumSets: 4 }],
} };
const layeredContext = caudex.recommendSession(layeredRequest).recommendation?.resolvedTrainingContext;
const localContext = resolveTrainingContext(layeredRequest.athleteProfile, layeredRequest.trainingContext);
const { maxExercises, ...sessionLayer } = layeredRequest.trainingContext;
const query = { profile: layeredRequest.athleteProfile, session: sessionLayer };
const queried = caudex.resolveTrainingContext(query);
deepStrictEqual(queried.issues, []);
if (!queried.resolved) throw new Error("Missing resolved training context");
deepStrictEqual(caudex.runtime.resolveTrainingContext(query), queried);
for (const context of [layeredContext, localContext, queried.resolved]) {
  if (context?.goals.targetMinutes !== 25 || context.goals.equipmentMode !== "unrestricted" ||
      context.goals.requirements?.[0]?.minimumSets !== 2 ||
      context.goals.requirements[1]?.exerciseId !== "back-squat" ||
      context.goals.requirements[1]?.weight !== 1 || context.goals.requirements[1]?.maximumSets !== 4 ||
      context.goalSources?.primary !== "athlete_profile" || context.goalSources.targetMinutes !== "session" ||
      context.goalSources.requirements.join(",") !== "athlete_profile,session") {
    throw new Error("goal resolution lost requirements or their layer provenance");
  }
}
const readiness = [{
  id: "before", dimension: "overall" as const, value: 3, scaleMaximum: 5,
  observedAt: "2026-07-01T12:00:00Z",
}];
const contextInput = {
  profile: { id: "same", revision: 2, goals: { primary: { id: "custom-sport" } } },
  program: { requiredExerciseIds: ["squat"] },
  session: { readiness, equipment: { override: ["rack", "rack", "bench"] } },
};
const untouched = structuredClone(contextInput);
const inherited = caudex.resolveTrainingContext(contextInput);
deepStrictEqual(inherited.resolved?.availableEquipmentIds, ["rack", "bench"]);
deepStrictEqual(inherited.resolved?.goals.primary?.id, "custom-sport");
deepStrictEqual(inherited.resolved?.goalSources.primary, "athlete_profile");
deepStrictEqual(inherited.resolved?.readinessSource, "session");
deepStrictEqual(inherited.resolved?.readiness[0]?.id, "before");
deepStrictEqual(caudex.resolveTrainingContext({ ...contextInput, request: { readiness: [] } }), inherited);
deepStrictEqual(resolveTrainingContext(contextInput.profile, contextInput.session, {}, { readiness: [] }).readiness, []);
const cleared = caudex.resolveTrainingContext({
  ...contextInput, request: { clearReadiness: true, equipment: { override: [] } },
});
deepStrictEqual(cleared.resolved?.readinessSource, "explicit_request");
deepStrictEqual(cleared.resolved?.readiness, []);
deepStrictEqual(cleared.resolved?.availableEquipmentIds, []);
const replacement = caudex.resolveTrainingContext({
  ...contextInput, request: { readiness: [{ ...readiness[0]!, id: "after" }] },
});
deepStrictEqual(replacement.resolved?.readiness[0]?.id, "after");
deepStrictEqual(replacement.resolved?.readinessSource, "explicit_request");
const changed = caudex.resolveTrainingContext({
  ...contextInput, profile: { ...contextInput.profile, goals: { primary: { id: "strength" } } },
});
deepStrictEqual(changed.resolved?.athleteProfileFingerprint, inherited.resolved?.athleteProfileFingerprint);
deepStrictEqual(changed.resolved?.goals.primary?.id, "strength");
for (const invalidLayer of [
  { clearReadiness: true, readiness },
  { equipment: { additions: ["rack"], removals: ["rack"] } },
  { excludedExerciseIds: ["squat"] },
]) {
  const rejected = caudex.resolveTrainingContext({ ...contextInput, request: invalidLayer });
  if (rejected.resolved || !rejected.issues[0]?.path || !rejected.issues[0].code) {
    throw new Error("Invalid context did not produce a field issue");
  }
}
deepStrictEqual(contextInput, untouched);
const projected = toAdaptiveGoals(queried.resolved);
if (!projected.goals.primary || !("hypertrophy" in projected.goals.primary.family) ||
    projected.goals.target_minutes !== 25 || projected.goals.equipment_mode !== "unrestricted" ||
    projected.goals.requirements?.[1]?.exercise_id !== "back-squat" ||
    projected.goal_sources?.requirements?.join(",") !== "athlete_profile,session") {
  throw new Error("adaptive composition lost canonical goal fields or provenance");
}
for (const equipmentMode of ["bodyweight_only", "limited_equipment"] as const) {
  const constrained = structuredClone(request);
  constrained.trainingContext = { ...constrained.trainingContext, goals: { equipmentMode } };
  const rejected = caudex.recommendSession(constrained);
  if (rejected.ok || rejected.issues?.[0]?.code !== "protocol.invalid_request") {
    throw new Error("loaded methodology silently ignored equipment constraints");
  }
}
const hardGoalRequest = structuredClone(request);
hardGoalRequest.trainingContext = { ...hardGoalRequest.trainingContext, goals: {
  requirements: [{ slotId: "squat", kind: "practice" }],
} };
const rejectedPractice = caudex.recommendSession(hardGoalRequest);
if (rejectedPractice.ok || rejectedPractice.issues?.[0]?.code !== "protocol.invalid_request") {
  throw new Error("loaded methodology silently ignored mandatory practice");
}
const historicalRequest = structuredClone(request);
const changedProfileRequest = structuredClone(request);
if (changedProfileRequest.athleteProfile) {
  changedProfileRequest.athleteProfile.revision = 2;
  changedProfileRequest.athleteProfile.goals = { primary: { id: "strength" } };
}
const historicalReplay = caudex.recommendSession(historicalRequest);
const changedProfileResult = caudex.recommendSession(changedProfileRequest);
if (!historicalReplay.ok || historicalReplay.metadata.resultFingerprint !== result.metadata.resultFingerprint ||
    changedProfileResult.metadata.inputFingerprint === result.metadata.inputFingerprint) {
  throw new Error("profile changes rewrote a historical request or failed to affect a future request");
}
const program = caudex.createProgram({
  catalog: request.catalog,
  methodology: request.methodology,
  hostScopeKey: "scope-program",
  athleteProfile: request.athleteProfile,
  history: request.history,
  methodologyState: request.methodologyState,
});
const programResult = program.recommend({ asOf: request.asOf, trainingContext: request.trainingContext, alternativeLimit: request.alternativeLimit });
if (!programResult.ok || programResult.metadata.resultFingerprint !== result.metadata.resultFingerprint) {
  throw new Error("bound program and canonical runtime did not produce equivalent behavior");
}
program.replaceHistory({ workouts: [] });
const refreshedHistoryResult = program.recommend({ asOf: request.asOf, trainingContext: request.trainingContext, alternativeLimit: request.alternativeLimit });
if (refreshedHistoryResult.metadata.inputFingerprint === programResult.metadata.inputFingerprint) {
  throw new Error("replacing program history did not affect the next complete canonical request");
}
program.replaceHistory(request.history);
if (caudex.runtime.recommend(request).metadata.resultFingerprint !== result.metadata.resultFingerprint) {
  throw new Error("runtime namespace is not equivalent to the v0.1 alias");
}
if (lb("185.00").amount !== "185.00" || reps(8).value.amount !== "8") {
  throw new Error("measurement helpers did not preserve exact canonical values");
}
try {
  lb(Number.NaN);
  throw new Error("invalid measurement was accepted");
} catch (error) {
  if (!(error instanceof CaudexMeasurementError)) throw error;
}
if (
  result.metadata.resultFingerprint !==
  "acc27989785258bff14df982a222e277e9b51bfed565c363d1f3300277fabe47"
) {
  throw new Error(`TypeScript facade fingerprint differs from core fixtures: ${result.metadata.resultFingerprint}`);
}
const registry = caudex.listCapabilities();
deepStrictEqual(registry, caudex.listMethodologies());
if (!registry.programPresets.some(preset => preset.scheduleKind === "rotation")) {
  throw new Error("program preset descriptors were missing from discovery");
}
if (registry.methodologies.length !== 2 || !registry.supportedOperations.includes("applyTrackingCommand") ||
    !registry.supportedOperations.includes("adaptVolume") ||
    !registry.supportedOperations.includes("reviewPreferences")) {
  throw new Error("methodology discovery did not expose registry capabilities");
}
const descriptor = caudex.describeMethodology("caudex.double-progression");
if (!descriptor.fields.some((field) => field.name === "initialLoad" && field.exactDecimal)) {
  throw new Error("methodology discovery omitted exact-decimal field metadata");
}
const validConfig = caudex.validateMethodologyConfiguration({
  methodologyId: request.methodology.id,
  configurationSchemaVersion: request.methodology.configVersion,
  config: request.methodology.config as JsonValue,
});
if (!validConfig.valid) throw new Error("valid methodology configuration was rejected by discovery validation");
const invalidConfig = caudex.validateMethodologyConfiguration({
  methodologyId: request.methodology.id,
  configurationSchemaVersion: request.methodology.configVersion,
  config: {},
});
if (invalidConfig.valid || invalidConfig.issues[0]?.code !== "methodology.config_invalid") {
  throw new Error("invalid methodology configuration did not return structured issues");
}
const validState = caudex.validateMethodologyState({
  methodologyId: request.methodology.id,
  configurationSchemaVersion: request.methodology.configVersion,
  config: request.methodology.config as JsonValue,
  state: { schemaVersion: 1, data: { exercises: [] } },
});
if (!validState.valid) throw new Error("valid methodology state was rejected by discovery validation");
const {
  catalog: ignoredCatalog,
  history: ignoredHistory,
  methodologyState: ignoredState,
  ...requestWithoutSources
} = request;
void ignoredCatalog;
void ignoredHistory;
void ignoredState;
const assembled = await caudex.workflows.recommendFromPersistence({
  ...requestWithoutSources,
  hostScopeKey: "scope-high-level",
});
if (assembled.metadata.resultFingerprint !== result.metadata.resultFingerprint) {
  throw new Error("persistence orchestration assembled a different recommendation request");
}

const conflicting = { equipment: { additions: ["bar"], removals: ["bar"] } };
const directFailure = caudex.recommendSession({ ...request, trainingContext: conflicting });
const persistedFailure = await caudex.workflows.recommendFromPersistence({
  ...requestWithoutSources, trainingContext: conflicting, hostScopeKey: "scope-high-level",
});
deepStrictEqual(directFailure, persistedFailure);
deepStrictEqual(directFailure.issues?.[0]?.code, "context.equipment_delta_conflict");
deepStrictEqual(directFailure.issues?.[0]?.path, "/trainingContext/equipment");
const mixedHistory = structuredClone(request);
const sets = mixedHistory.history!.workouts![0]!.exercises[0]!.sets;
const secondSet = structuredClone(sets[0]!);
secondSet.id = "set-2";
secondSet.actualMetrics[0]!.value.amount = "60";
sets.push(secondSet);
const originalHistory = structuredClone(mixedHistory);
const mixedFailure = caudex.recommendSession(mixedHistory);
deepStrictEqual(mixedFailure.issues?.[0]?.code, "history.incompatible");
deepStrictEqual(mixedHistory, originalHistory);
const fromStorage = await createCaudex({
  wasm,
  persistence: {
    async loadCatalog() { return structuredClone(mixedHistory.catalog); },
    async loadHistory() { return structuredClone(mixedHistory.history!); },
    async loadState() { return { state: structuredClone(mixedHistory.methodologyState!), revision: "state-1" }; },
  },
});
try {
  const persistedHistory = await fromStorage.workflows.recommendFromPersistence({
    ...requestWithoutSources, hostScopeKey: "mixed-history",
  });
  deepStrictEqual(persistedHistory, mixedFailure);
} finally {
  fromStorage.dispose();
}
for (const value of [Number.MAX_SAFE_INTEGER + 1, Number.MIN_SAFE_INTEGER - 1, 0.1, Infinity, NaN]) {
  throws(() => caudex.recommendSession({ ...request, alternativeLimit: value }), CaudexRuntimeError);
}
deepStrictEqual(caudex.composeSession({ schemaVersion: 999 } as never), { invalid: { code: "protocol.invalid_request" } });
const cycle: Record<string, unknown> = {};
cycle.self = cycle;
deepStrictEqual(caudex.composeSession(cycle as never), { invalid: { code: "protocol.invalid_request" } });

const highLevel = await caudex.workflows.startRecommendation(result, {
  catalog: request.catalog,
  scope: { hostScopeKey: "scope-high-level" },
  acceptedRecommendationId: "accepted-high-level",
});
const retriedHighLevel = await caudex.workflows.startRecommendation(result, {
  catalog: request.catalog,
  scope: { hostScopeKey: "scope-high-level" },
  acceptedRecommendationId: "accepted-high-level",
});
if (retriedHighLevel.workout.id !== highLevel.workout.id || acceptedRecommendationIds.length !== 1) {
  throw new Error("recommendation instantiation recovery was not idempotent");
}
if (recoveryRecords.get("scope-high-level/recommendation:accepted-high-level")?.status !== "completed") {
  throw new Error("recommendation instantiation did not complete its recovery record");
}
const firstMembership = highLevel.workout.exercises?.[0];
const firstSet = firstMembership?.sets?.[0];
if (!firstMembership || !firstSet) throw new Error("high-level workflow did not instantiate prescribed IDs");
await highLevel.completeSet({
  membershipId: firstMembership.id,
  setId: firstSet.id,
  actual: firstSet.targetMetrics ?? [],
});
const pausing = highLevel.pause();
let overlapRejected = false;
try {
  await highLevel.annotate({ notes: "overlap" });
} catch (error) {
  overlapRejected = error instanceof Error && error.message.includes("pending workout change");
}
await pausing;
if (!overlapRejected) throw new Error("concurrent edit replaced the pending pause");
const paused = await caudex.workflows.reloadActiveWorkout({
  hostScopeKey: "scope-high-level", workoutId: highLevel.workout.id, catalog: request.catalog,
});
if (paused?.workout.status !== "paused") throw new Error("paused revision was lost on reload");
await paused.resume();
await paused.annotate({ notes: "resumed", extensions: [{ namespace: "host.display", value: "blue" }] });
let staleRejected = false;
try {
  await highLevel.resume();
} catch (error) {
  staleRejected = error instanceof Error && error.message.includes("revision conflict");
}
if (!staleRejected || highLevel.workout.status !== "paused" || highLevel.workout.revision !== 3) {
  throw new Error("failed persistence advanced a stale handle");
}
const programWorkout = await program.startWorkout(programResult, { acceptedRecommendationId: "accepted-program" });
const programSet = programWorkout.workout.exercises?.[0]?.sets?.[0];
if (!programSet) throw new Error("program did not instantiate its recommendation");
await programWorkout.completeSet(programSet.id, { reps: 8, load: lb(65) });
if (programWorkout.workout.exercises?.[0]?.sets?.[0]?.actualMetrics?.length !== 2) {
  throw new Error("ergonomic set completion did not resolve membership and metrics");
}
const reloaded = await caudex.workflows.reloadActiveWorkout({
  hostScopeKey: "scope-high-level",
  workoutId: highLevel.workout.id,
  catalog: request.catalog,
});
if (!reloaded || reloaded.workout.revision !== 5 || reloaded.workout.annotations?.notes !== "resumed") {
  throw new Error("high-level active workout did not persist and reload with its revision");
}
for (const membership of reloaded.workout.exercises ?? []) {
  for (const set of membership.sets ?? []) {
    if (set.status !== "open") continue;
    await reloaded.completeSet({
      membershipId: membership.id,
      setId: set.id,
      actual: set.targetMetrics ?? [],
    });
  }
}
const completion = await reloaded.complete();
program.appendCompletedWorkout(completion);
const retriedCompletion = await reloaded.complete();
if (retriedCompletion.id !== completion.id || completedWorkoutIds.length !== 1) {
  throw new Error("completed-workout persistence was not idempotently resumable");
}
if (recoveryRecords.get(`scope-high-level/completion:${completion.id}`)?.status !== "completed") {
  throw new Error("workout completion did not complete its recovery record");
}
const evaluatedCompletion = await caudex.workflows.evaluateCompletionFromPersistence({
  schemaVersion: 1,
  hostScopeKey: "scope-high-level",
  asOf: request.asOf,
  methodology: request.methodology,
  athleteProfile: request.athleteProfile,
  completedWorkout: completion,
});
if (evaluatedCompletion.metadata.methodology.id !== request.methodology.id) {
  throw new Error("persistence orchestration did not evaluate the completion");
}
if ("memory" in caudex || "alloc" in caudex || "execute" in caudex) {
  throw new Error("the public facade exposes raw WebAssembly ownership");
}

const startRequest: TrackingCommandRequest = {
  schemaVersion: 1,
  snapshot: { workouts: [], startReceipts: [], exerciseCatalog: [] },
  command: { startWorkout: {
    metadata: { commandId: "start-1", occurredAt: "2026-08-04T12:00:00Z" },
    scope: { hostScopeKey: "scope-1" },
    workoutId: "workout-1",
    startedAt: "2026-08-04T12:00:00Z",
  } },
};
const started = caudex.applyTrackingCommand(startRequest);
if (!("accepted" in started.outcome) || started.outcome.accepted.workout.revision !== 1 || started.snapshot.startReceipts?.length !== 1) {
  throw new Error("tracking command did not return its resulting replay-bearing snapshot");
}
if (started.outcome.accepted.workout.timing?.activeMs !== 0 || started.snapshot.workouts?.[0]?.timing?.elapsedMs !== 0) {
  throw new Error("fresh tracking snapshots must include the initial timer checkpoint");
}
// The input is still safe when the next revision would overflow JS precision.
function pauseAt(expectedRevision: number) {
  const snapshot = structuredClone(started.snapshot);
  snapshot.workouts![0]!.revision = expectedRevision;
  return caudex.applyTrackingCommand({ schemaVersion: 1, snapshot, command: { pauseWorkout: {
    scope: { hostScopeKey: "scope-1" }, workoutId: "workout-1", expectedRevision,
    metadata: { commandId: "pause-limit", occurredAt: "2026-08-04T12:01:00Z" },
  } } });
}
deepStrictEqual(pauseAt(Number.MAX_SAFE_INTEGER - 1).snapshot.workouts![0]!.revision, Number.MAX_SAFE_INTEGER);
throws(() => pauseAt(Number.MAX_SAFE_INTEGER), /safe integer/);
const replayed = caudex.applyTrackingCommand({ ...startRequest, snapshot: started.snapshot });
if (!("accepted" in replayed.outcome) || replayed.outcome.accepted.disposition !== "replayed") {
  throw new Error("tracking command retry was not idempotent");
}

const batchRequest: TrackingBatchRequest = {
  schemaVersion: 1,
  snapshot: { workouts: [], startReceipts: [], exerciseCatalog: [{ exerciseId: "squat", availability: "active" }] },
  commands: [
    startRequest.command,
    { addExercise: {
      metadata: { commandId: "add-exercise-1", occurredAt: "2026-08-04T12:01:00Z" },
      scope: { hostScopeKey: "scope-1" },
      workoutId: "workout-1",
      expectedRevision: 1,
      membershipId: "membership-1",
      exerciseId: "squat",
      anchor: { end: {} },
    } },
  ],
};
const batch = caudex.applyTrackingBatch(batchRequest);
if (!batch.applied || batch.snapshot.workouts?.[0]?.revision !== 2) {
  throw new Error("atomic tracking batch did not return the final snapshot");
}
const edit = (expectedRevision: number) => ({
  metadata: { commandId: `edit-${expectedRevision}`, occurredAt: "2026-08-04T12:02:00Z" },
  scope: { hostScopeKey: "scope-1" }, workoutId: "workout-1", expectedRevision,
});
const target = { membershipId: "membership-1", setId: "drop-1" };
const actualMetrics = [{ code: "load", value: { amount: "50", unit: "kg" } }];
const logged = caudex.applyTrackingBatch({
  schemaVersion: 1, snapshot: batch.snapshot, commands: [
    { addSet: { ...edit(2), ...target, kind: "drop_set", anchor: { end: {} }, group: { id: "g", kind: "circuit" } } },
    { completeSet: { ...edit(3), ...target, status: "partial", actualMetrics, completedAt: "2026-08-04T12:02:00Z",
      effort: { side: "left", segments: [{ actualMetrics }, { actualMetrics }] } } },
    startRequest.command,
  ],
});
const restoredSet = logged.snapshot.workouts?.[0]?.exercises?.[0]?.sets?.[0];
const startOutcome = logged.outcomes[2];
if (!logged.applied || !("accepted" in startOutcome) || startOutcome.accepted.workout.revision !== 1 ||
    logged.snapshot.workouts?.[0]?.revision !== 4 ||
    restoredSet?.effort?.segments?.length !== 2 || restoredSet.group?.kind !== "circuit") {
  throw new Error("replaying start lost recorded work or segment details");
}
const abandoned = caudex.applyTrackingCommand({
  schemaVersion: 1, snapshot: logged.snapshot, command: { abandonWorkout: edit(4) },
});
if (abandoned.snapshot.workouts?.[0]?.status !== "abandoned" ||
    abandoned.snapshot.workouts[0].exercises?.[0]?.sets?.[0]?.effort?.side !== "left") {
  throw new Error("abandonment lost the recorded effort");
}


const templateInstantiation: TemplateInstantiationRequest = {
  schemaVersion: 1,
  template: {
    schemaVersion: 1,
    id: "template-1",
    displayName: "Squat day",
    exercises: [{ exerciseId: "squat", sets: [{ kind: "working", targetMetrics: [{ code: "repetitions", value: { amount: "8", unit: "count" } }] }] }],
    revision: 7,
  },
  catalog: [{ id: "squat" }],
  scope: { hostScopeKey: "scope-1" },
  ids: { workoutId: "template-workout-1", membershipIds: ["template-membership-1"], setIds: ["template-set-1"] },
  createdAt: "2026-08-04T12:00:00Z",
};
const instantiatedTemplate = caudex.instantiateTemplate(templateInstantiation);
if (!("accepted" in instantiatedTemplate.outcome) || instantiatedTemplate.outcome.accepted.origin !== "template") {
  throw new Error("template workflow did not cross the WASM boundary");
}

const portableDocument = JSON.parse(await readFile(portableFixturePath, "utf8")) as PortableDocument;
const portableExport = caudex.exportPortable(portableDocument);
if (!("accepted" in portableExport.outcome) || portableExport.outcome.accepted.completedWorkouts?.[0]?.workout.exercises[0]?.sets[0]?.actualMetrics[0]?.value.amount !== "185.00") {
  throw new Error("portable export did not preserve an exact decimal through WASM");
}
const mixedDocument = JSON.parse(
  await readFile(new URL("./zig/portable/mixed-v1.json", import.meta.url), "utf8"),
) as PortableDocument;
const mixedExport = caudex.exportPortable(mixedDocument);
if (!("accepted" in mixedExport.outcome)) throw new Error("mixed portable export rejected");
const exported = mixedExport.outcome.accepted;
deepStrictEqual(exported.acceptedProgramRecommendations, mixedDocument.acceptedProgramRecommendations);
deepStrictEqual(exported.progressionStates, mixedDocument.progressionStates);

const portablePlan = caudex.validatePortableImport({
  schemaVersion: 1,
  mode: "merge",
  conflictPolicy: "reject",
  dryRun: true,
  document: portableDocument,
});
if (!portablePlan.valid || !portablePlan.dryRun || portablePlan.counts.completedWorkouts !== 1) {
  throw new Error("portable dry-run validation did not cross the WASM boundary");
}

const doubleConfig = request.methodology.config as JsonValue;
const rpeConfig = {
  initialEstimatedOneRepMax: { amount: "225", unit: "lb" },
  topSetRepetitions: 5,
  targetRpe: "8.0",
  backoff: { calculation: "percentage_of_top_set", percentage: "90", repetitions: 8, setCount: 1 },
  rounding: { mode: "nearest", quantum: { amount: "2.5", unit: "lb" } },
  exertionPolicy: { tolerance: "0.5", onOvershoot: "decrease_estimate", onUndershoot: "increase_estimate", estimateAdjustmentPercentage: "2.5" },
  estimationFormula: "epley",
} satisfies JsonValue;
const compositionRequest: CompositionRequest = {
  asOf: request.asOf,
  intent: {
    definitionId: "upper-program", definitionVersion: 1, definitionFingerprint: "upper-v1",
    instanceId: "upper-instance", occurrenceId: "upper-occurrence", blockId: "main", roleId: "upper",
    planningStateRevision: 3, strategy: "adaptive_hypertrophy",
    slots: [
      { id: "bench", selection: { fixed: { exerciseId: "bench-press" } }, progression: { stateId: "bench-lane", methodology: { id: "caudex.rpe-top-set-backoff", configVersion: 1, config: rpeConfig } } },
      { id: "press", selection: { dynamic: { exerciseIds: ["incline-dumbbell-press", "machine-press"] } }, progression: { stateId: "press-lane", methodology: { id: "caudex.double-progression", configVersion: 1, config: doubleConfig } } },
      { id: "row", selection: { dynamic: { exerciseIds: ["chest-supported-row", "cable-row"] } }, progression: { stateId: "row-lane", methodology: { id: "caudex.double-progression", configVersion: 1, config: doubleConfig } } },
      { id: "delts", presence: "optional", priorityTier: 2, selection: { dynamic: { exerciseIds: ["cable-lateral-raise", "dumbbell-lateral-raise"] } }, progression: { stateId: "delts-lane", methodology: { id: "caudex.double-progression", configVersion: 1, config: doubleConfig } } },
    ],
  },
  catalog: [
    { id: "bench-press", equipmentIds: ["barbell", "bench"] },
    { id: "incline-dumbbell-press", equipmentIds: ["dumbbell", "bench"] },
    { id: "machine-press", equipmentIds: ["machine"] },
    { id: "chest-supported-row", equipmentIds: ["dumbbell", "bench"] },
    { id: "cable-row", equipmentIds: ["cable"] },
    { id: "cable-lateral-raise", equipmentIds: ["cable"] },
    { id: "dumbbell-lateral-raise", equipmentIds: ["dumbbell"] },
  ],
  constraints: { availableEquipmentIds: ["barbell", "bench", "dumbbell", "cable", "machine"], hardMaximumMinutes: 45 },
  durationEstimates: [
    ["bench", "bench-press", 14], ["press", "incline-dumbbell-press", 11], ["press", "machine-press", 9],
    ["row", "chest-supported-row", 11], ["row", "cable-row", 10], ["delts", "cable-lateral-raise", 7],
    ["delts", "dumbbell-lateral-raise", 6],
  ].map(([slotId, exerciseId, minutes]) => ({ slotId: String(slotId), exerciseId: String(exerciseId), minutes: Number(minutes) })),
};
const composed = caudex.composeSession(compositionRequest);
const completeComposition = "successful" in composed ? composed.successful : null;
if (!completeComposition || completeComposition.recommendation.exercises.length !== 4 ||
    !completeComposition.plan.selectionMetadata?.some((slot) => (slot.alternatives?.length ?? 0) > 0)) {
  throw new Error("complete composition did not retain mixed prescriptions and bounded alternatives");
}
const capabilities = caudex.listCapabilities();
const sessionRanker = capabilities.rankingPolicies.find(({ id }) => id === "caudex.session-preference");
if (!sessionRanker || sessionRanker.version !== 1 || sessionRanker.config !== 0 ||
    !capabilities.supportedOperations.includes("composeSession")) {
  throw new Error("session ranking policy was missing from portable discovery");
}
const explicitRanking = caudex.composeSession({ ...compositionRequest, ranker: sessionRanker });
if (!("successful" in explicitRanking) ||
    JSON.stringify(explicitRanking.successful.metadata.ranker) !== JSON.stringify(sessionRanker) ||
    completeComposition.metadata.ranker !== undefined ||
    JSON.stringify(explicitRanking.successful.recommendation) !== JSON.stringify(completeComposition.recommendation)) {
  throw new Error("explicit built-in ranking changed prescriptions or lost its configuration");
}
const preferredPress: CompositionRequest = {
  ...compositionRequest,
  preferences: [{ targetKind: "exercise", targetId: "machine-press", level: "preferred" }],
};
const weighted = caudex.composeSession({ ...preferredPress, ranker: sessionRanker });
const neutral = caudex.composeSession({ ...preferredPress, ranker: { ...sessionRanker, config: 1 } });
if (!("successful" in weighted) || !("successful" in neutral) ||
    weighted.successful.plan.selectionMetadata?.find(slot => slot.slotId === "press")?.exerciseId !== "machine-press" ||
    neutral.successful.plan.selectionMetadata?.find(slot => slot.slotId === "press")?.score.preference !== 0 ||
    neutral.successful.metadata.ranker?.config !== 1) {
  throw new Error("session ranking configuration did not control local preference scoring");
}
const persistedRanking = JSON.parse(JSON.stringify(neutral.successful.metadata.ranker));
if (JSON.stringify(caudex.runtime.composeSession({ ...preferredPress, ranker: persistedRanking })) !==
    JSON.stringify(neutral)) {
  throw new Error("serialized ranker configuration did not reproduce the composition");
}
for (const [ranker, code] of [
  [{ ...sessionRanker, id: "example.native" }, "UnknownRanker"],
  [{ ...sessionRanker, version: 2 }, "UnavailableVersion"],
  [{ ...sessionRanker, config: 2 }, "InvalidConfiguration"],
  [{ ...sessionRanker, id: "" }, "InvalidIdentity"],
] as const) {
  const rejected = caudex.composeSession({ ...compositionRequest, ranker });
  if (!("invalid" in rejected) || rejected.invalid.code !== code) {
    throw new Error("session ranker did not fail closed with " + code);
  }
}
const adaptiveRanker = { ...sessionRanker, config: 1, id: { bytes: sessionRanker.id } };
const rankAdaptive = (ranker: typeof adaptiveRanker) => caudex.adaptVolume({
  version: 1, operation: { compose: {
    ...adaptive.compose, options: { ...adaptive.compose.options, ranker },
  } },
}).result;
const rankedAdaptive = rankAdaptive(adaptiveRanker);
const unavailableRanker = rankAdaptive({ ...adaptiveRanker, id: { bytes: "example.native" } });
if (!("session" in rankedAdaptive) ||
    rankedAdaptive.session.plan.planner.ranker?.id.bytes !== sessionRanker.id ||
    rankedAdaptive.session.plan.planner.ranker?.version !== sessionRanker.version ||
    rankedAdaptive.session.plan.planner.ranker?.config !== adaptiveRanker.config ||
    !("invalid" in unavailableRanker) || unavailableRanker.invalid !== "UnknownRanker") {
  throw new Error("adaptive composition lost ranker provenance or substituted an unavailable policy");
}
const activeComposition = await caudex.startComposedWorkout(composed, {
  catalog: compositionRequest.catalog,
  scope: { hostScopeKey: "scope-composition" },
  acceptedRecommendationId: "accepted-composition",
});
if (activeComposition.workout.exercises?.length !== 4) {
  throw new Error("composed recommendation did not enter the active-workout lifecycle");
}
const replayedComposition = caudex.runtime.composeSession(structuredClone(compositionRequest));
if (JSON.stringify(replayedComposition) !== JSON.stringify(composed)) throw new Error("composition was not deterministic across public aliases");
const timedRequest: CompositionRequest = {
  ...compositionRequest,
  durationEstimates: compositionRequest.durationEstimates!.map(({ slotId, exerciseId }) => ({
    slotId, exerciseId,
    activity: { sets: 3, activeSeconds: 60, restSeconds: 90, setupSeconds: 60, transitionSeconds: slotId === "bench" ? 0 : 60 },
  })),
};
for (const [budget, excluded, used, reason] of [
  [30, [], 23, "assignment_tradeoff"],
  [31, [], 31, undefined],
  [32, [], 31, "program_complete"],
  [45, ["cable-lateral-raise", "dumbbell-lateral-raise"], 23, "eligibility"],
  [60, [], 31, "program_complete"],
] as const) {
  const input = { ...timedRequest, constraints: { ...timedRequest.constraints,
    hardMaximumMinutes: budget, excludedExerciseIds: [...excluded] } };
  const result = caudex.composeSession(input);
  const plan = "successful" in result ? result.successful.plan :
    "constrained" in result ? result.constrained.plan : null;
  if (plan?.estimatedDurationMinutes !== used || plan.utilization?.reason !== reason ||
      (plan.utilization?.remainingMinutes ?? 0) !== budget - used ||
      JSON.stringify(result) !== JSON.stringify(caudex.runtime.composeSession(input))) {
    throw new Error("activity budget or deterministic stop reason lost at " + budget);
  }
}
const shortComposition = caudex.composeSession({ ...compositionRequest, constraints: { ...compositionRequest.constraints, hardMaximumMinutes: 36 } });
if (!("constrained" in shortComposition) || shortComposition.constrained.plan.omittedOptionalSlotCount !== 1) {
  throw new Error("short session did not explicitly reduce optional workload");
}
const unavailableRequired = caudex.composeSession({ ...compositionRequest, constraints: { ...compositionRequest.constraints, excludedExerciseIds: ["bench-press"] } });
if (!("unsatisfiable" in unavailableRequired) || unavailableRequired.unsatisfiable.violations.length === 0) {
  throw new Error("unavailable required exercise did not produce a structured hard conflict");
}
const cappedTricepsState = caudex.calculateVolume({
  catalog: [{ id: "bench-press", muscleContributions: [{ muscleId: "triceps", role: "secondary" }] }],
  targets: [{ muscleId: "triceps", hardCap: 0, source: { kind: "program_strategy", id: "cap-test" } }],
});
const cappedComposition = caudex.composeSession({
  ...compositionRequest,
  catalog: compositionRequest.catalog.map((exercise) => exercise.id === "bench-press"
    ? { ...exercise, muscleContributions: [{ muscleId: "triceps", role: "secondary" as const }] }
    : exercise),
  volumeState: cappedTricepsState,
  volumePolicy: {},
});
if (!("unsatisfiable" in cappedComposition)) {
  throw new Error("public composition ignored indirect muscle-volume hard caps");
}
const mixedRequest: ProgramRecommendationRequest = {
  schemaVersion: 1,
  asOf: request.asOf,
  program: {
    strategy: { id: "caudex.fixed-session", versionRequirement: "0.1.0", configVersion: 1, config: {} },
    exercises: [
      { slotId: "accessory", exerciseId: "leg-extension", progression: { stateId: "block-1-accessory", methodology: { id: "caudex.double-progression", versionRequirement: "0.1.0", configVersion: 1, config: doubleConfig } } },
      { slotId: "primary", exerciseId: "bench-press", progression: { stateId: "block-1-primary", methodology: { id: "caudex.rpe-top-set-backoff", versionRequirement: "0.1.0", configVersion: 1, config: rpeConfig } } },
    ],
  },
  catalog: [{ id: "leg-extension" }, { id: "bench-press" }],
};
const richExercise = {
  id: "rich-squat",
  knowledge: {
    schemaVersion: 1,
    familyId: "squat",
    variantDimensions: [{ dimension: "bar-position", value: "high-bar" }],
    movementPatterns: ["squat"],
    structuralType: "compound",
    laterality: "bilateral",
    repetitionSemantics: "total",
    equipmentRequirements: [{ equipmentId: "barbell", role: "load_bearing" }],
    trackingDimensions: [{ metricCode: "repetitions" }],
    loadingMode: "external_load",
    progressionCapabilities: { externalLoad: true, repetitions: true },
    restrictionTags: ["requires-rack"],
    relationships: { substituteIds: ["front-squat"] },
    skillLevel: "intermediate",
    stabilityDemand: "free",
    setupBurden: "moderate",
    fatigue: { axial: "high", technical: "moderate" },
    evidence: [{ authority: "caudex_curated", confidence: "high" }],
  },
} satisfies Exercise;
if (richExercise.knowledge?.relationships?.substituteIds?.[0] !== "front-squat") {
  throw new Error("exercise knowledge types did not preserve rich relationships");
}
const mixed = caudex.recommendProgram(mixedRequest);
if (!mixed.ok || mixed.recommendation.exercises.length !== 2 || mixed.recommendation.exercises[0]?.programming?.progression.id !== "caudex.double-progression" || mixed.recommendation.exercises[1]?.programming?.progression.id !== "caudex.rpe-top-set-backoff") {
  throw new Error("mixed program recommendation did not retain per-exercise progression provenance");
}
const replayedMixed = caudex.runtime.recommendProgram(structuredClone(mixedRequest));
if (!replayedMixed.ok || replayedMixed.metadata.resultFingerprint !== mixed.metadata.resultFingerprint) {
  throw new Error("mixed program recommendation was not deterministic");
}
const mixedEvaluation = caudex.evaluateProgram({
  schemaVersion: 1,
  asOf: "2026-08-04T14:00:00Z",
  recommendation: mixed.recommendation,
  catalog: mixedRequest.catalog,
  completedWorkout: {
    id: "mixed-workout", startedAt: "2026-08-04T12:00:00Z", completedAt: "2026-08-04T13:00:00Z",
    exercises: [
      { exerciseId: "leg-extension", sets: [{ kind: "working", actualMetrics: [{ code: "load", value: { amount: "45", unit: "lb" } }, { code: "repetitions", value: { amount: "12", unit: "count" } }], status: "completed" }] },
      { exerciseId: "bench-press", sets: [{ kind: "top", actualMetrics: [{ code: "load", value: { amount: "190", unit: "lb" } }, { code: "repetitions", value: { amount: "5", unit: "count" } }, { code: "rpe", value: { amount: "9", unit: "rpe" } }], status: "completed" }] },
    ],
  },
});
if (!mixedEvaluation.ok || mixedEvaluation.progressionStateProposals[0]?.stateId !== "block-1-accessory" || mixedEvaluation.progressionStateProposals[1]?.stateId !== "block-1-primary") {
  throw new Error("mixed evaluation did not route independent progression-state proposals");
}
const activeMixed = await caudex.startProgramWorkout(mixed, { catalog: mixedRequest.catalog, scope: { hostScopeKey: "scope-mixed" }, acceptedRecommendationId: "accepted-mixed" });
for (const exercise of activeMixed.workout.exercises ?? []) {
  for (const set of exercise.sets ?? []) {
    await activeMixed.completeSet({ membershipId: exercise.id, setId: set.id, actual: set.targetMetrics ?? [] });
  }
}
const completedMixed = await activeMixed.complete();
const activeMixedEvaluation = caudex.evaluateProgram({ schemaVersion: 1, asOf: "2026-08-04T14:00:00Z", recommendation: mixed.recommendation, catalog: mixedRequest.catalog, completedWorkout: completedMixed });
if (!activeMixedEvaluation.ok || activeMixedEvaluation.progressionStateProposals.length !== 2) {
  throw new Error("mixed recommendation did not survive active-workout completion and evaluation");
}
if (registry.progressionMethods.length !== 3 || !registry.progressionMethods.some(({ id }) => id === "caudex.exercise-policy") || registry.programStrategies[0]?.id !== "caudex.fixed-session") {
  throw new Error("capability discovery did not distinguish strategies from progression methods");
}
const exercisePolicy = { methodologyId: "caudex.exercise-policy", configurationSchemaVersion: 1 };
const percentPolicy = caudex.validateMethodologyConfiguration({
  ...exercisePolicy, config: {
    family: "percentage", loadPercentage: 75,
    referenceLoad: { amount: "100", unit: "kg" }, loadIncrement: { amount: "1", unit: "kg" },
  },
});
if (!percentPolicy.valid) throw new Error("Valid exercise policy rejected");
const invalidReference = caudex.validateMethodologyConfiguration({
  ...exercisePolicy, config: { family: "percentage", loadIncrement: { amount: "2", unit: "kg" } },
});
if (invalidReference.valid || invalidReference.issues[0]?.code !== "progression.policy.invalid_config") {
  throw new Error("Percentage progression requires a reference load");
}
const hold = { family: "timed", mode: "bodyweight", target: 30 };
const holdState = { exerciseId: "hold", ...hold, target: 31, workingSets: 1 };
for (const family of ["timed", "rep_increment"]) {
  const validation = caudex.validateMethodologyState({
    ...exercisePolicy, config: hold, state: { schemaVersion: 1, data: { ...holdState, family } },
  });
  if (validation.valid !== (family === "timed")) throw new Error("Policy state family mismatch");
}
const missingAssignment = caudex.recommendProgram({ ...mixedRequest, program: {
  ...mixedRequest.program, exercises: [{ slotId: "missing", exerciseId: "bench-press" } as never],
} });
deepStrictEqual(missingAssignment.issues?.[0]?.code, "progression.assignment_missing");
const invalidMixed = caudex.recommendProgram({
  ...mixedRequest,
  program: { ...mixedRequest.program, exercises: [
    mixedRequest.program.exercises[0]!,
    { ...mixedRequest.program.exercises[1]!, progression: { ...mixedRequest.program.exercises[1]!.progression, stateId: "block-1-accessory" } },
  ] },
});
if (invalidMixed.ok || invalidMixed.issues[0]?.code !== "progression.duplicate_state_id") {
  throw new Error("duplicate progression state identity did not return a structured issue");
}
const wrongVersion = caudex.recommendProgram({
  ...mixedRequest,
  program: { ...mixedRequest.program, exercises: [{ ...mixedRequest.program.exercises[0]!, progression: { ...mixedRequest.program.exercises[0]!.progression, methodology: { ...mixedRequest.program.exercises[0]!.progression.methodology, versionRequirement: "2.0.0" } } }] },
});
if (wrongVersion.ok || wrongVersion.issues[0]?.code !== "progression.unsupported_version") {
  throw new Error("progression version mismatch did not return a structured issue");
}
const incompatibleProgression = caudex.recommendProgram({
  ...mixedRequest,
  catalog: [{
    ...mixedRequest.catalog[0]!,
    knowledge: { progressionCapabilities: { externalLoad: false } },
  }, mixedRequest.catalog[1]!],
});
if (incompatibleProgression.ok || incompatibleProgression.issues[0]?.code !== "exercise.rejected.incompatible_progression" || incompatibleProgression.issues[0]?.path !== "/program/exercises/0") {
  throw new Error("explicitly incompatible exercise knowledge did not reject the progression slot");
}

const invalid = caudex.recommendSession({
  ...request,
  schemaVersion: 2,
} as unknown as RecommendationRequest);
if (invalid.ok || invalid.issues?.[0]?.code !== "protocol.unsupported_version") {
  throw new Error("validation failure was not returned as an issue value");
}
caudex.dispose();
caudex.dispose();
throws(() => caudex.programVisit({ source: { authored: customRun }, action: "validate" }), CaudexRuntimeError);
throws(() => caudex.resolveTrainingContext(query), CaudexRuntimeError);
throws(() => caudex.runtime.resolvePlannedSession(classic), CaudexRuntimeError);
throws(() => caudex.recommendProgram({} as never), CaudexRuntimeError);
throws(() => caudex.composeSession({ schemaVersion: 999 } as never), CaudexRuntimeError);
try {
  caudex.recommendSession(request);
  throw new Error("disposed runtime remained callable");
} catch (error) {
  if (!(error instanceof CaudexRuntimeError)) throw error;
}

const dataUrl = `data:application/wasm;base64,${wasm.toString("base64")}`;
const browserStyle = await createCaudex({ wasmUrl: dataUrl });
deepStrictEqual(browserStyle.reviewPlateaus(plateauInput), plateauReport);
const browserResult = browserStyle.recommendSession(request);
browserStyle.dispose();
if (
  browserResult.metadata.resultFingerprint !== result.metadata.resultFingerprint
) {
  throw new Error("fetch loader and byte loader produced different results");
}

const nodeStyle = await createCaudex({ wasmUrl: pathToFileURL(wasmPath) });
const nodeResult = nodeStyle.recommendSession(request);
nodeStyle.dispose();
if (nodeResult.metadata.resultFingerprint !== result.metadata.resultFingerprint) {
  throw new Error("Node file loader and byte loader produced different results");
}

try {
  await createCaudex({ wasm: new Uint8Array([0, 1, 2, 3]) });
  throw new Error("invalid WASM unexpectedly initialized");
} catch (error) {
  if (
    !(error instanceof CaudexInitializationError) ||
    error.code !== "wasm_compile_failed"
  ) {
    throw error;
  }
}

console.log(
  `caudex TypeScript facade fingerprint: ${result.metadata.resultFingerprint}`,
);
