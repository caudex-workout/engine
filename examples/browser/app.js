import { mountLab } from "./lab.js";
import {
  acceptCheckedProgramAdvancement,
  createCaudex,
  instantiateProgram,
  methodologies,
  programs,
  proposeProgramAdvancement,
  resolveNextSession,
} from "@caudex-workout/engine";

const elements = Object.fromEntries([
  "request-editor", "methodology", "run-request", "copy-fixture",
  "download-fixture", "action-status", "result-status", "result-summary",
  "explanations", "explanation-count", "output",
  "program-example", "program-start", "program-advance", "program-status",
  "program-summary", "program-output",
  "volume-status", "volume-scope", "volume-progress", "volume-estimate", "volume-output",
].map((id) => [id, document.querySelector(`#${id}`)]));

const methodologyReferences = {
  "double-progression": () => methodologies.doubleProgression({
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
  }),
  "rpe-top-set-backoff": () => methodologies.rpeTopSetBackoff({
    initialEstimatedOneRepMax: { amount: "225", unit: "lb" },
    topSetRepetitions: 5,
    targetRpe: "8.0",
    backoff: {
      calculation: "percentage_of_top_set",
      percentage: "90",
      repetitions: 8,
      setCount: 3,
    },
    rounding: { mode: "nearest", quantum: { amount: "2.5", unit: "lb" } },
    exertionPolicy: {
      tolerance: "0.5",
      onOvershoot: "decrease_estimate",
      onUndershoot: "increase_estimate",
      estimateAdjustmentPercentage: "2.5",
    },
    estimationFormula: "epley",
  }),
};

const initialRequest = {
  schemaVersion: 1,
  asOf: "2026-07-25T14:00:00Z",
  methodology: methodologyReferences["double-progression"](),
  methodologyState: {
    schemaVersion: 1,
    data: {
      exercises: {
        "incline-dumbbell-press": {
          load: { amount: "65", unit: "lb" },
        },
      },
    },
  },
  catalog: [{
    id: "incline-dumbbell-press",
    name: "Incline Dumbbell Press",
    equipmentIds: ["dumbbell", "adjustable-bench"],
    movementTags: ["horizontal-push"],
    muscleContributions: [
      { muscleId: "pectoralis-major", role: "primary" },
      { muscleId: "triceps", role: "secondary" },
    ],
  }],
  athleteProfile: {
    id: "athlete-1",
    goals: { primary: { id: "hypertrophy" } },
    schedule: { preferredSessionsPerWeek: 4 },
    duration: { preferredMinutes: 60, acceptableMinimumMinutes: 45, acceptableMaximumMinutes: 75 },
    musclePriorities: [{ muscleId: "pectoralis-major", priority: "emphasize" }],
    exercisePreferences: [{ targetKind: "exercise", targetId: "incline-dumbbell-press", level: "preferred" }],
    locations: [
      { id: "gym", equipment: [{ equipmentId: "dumbbell" }, { equipmentId: "barbell" }, { equipmentId: "cable-stack" }, { equipmentId: "adjustable-bench" }] },
      { id: "home", equipment: [{ equipmentId: "dumbbell" }, { equipmentId: "adjustable-bench" }, { equipmentId: "pull-up-bar" }] },
    ],
  },
  history: { workouts: [] },
  trainingContext: {
    locationId: "gym",
    availableMinutes: 35,
    equipment: { removals: ["cable-stack"] },
    restrictions: [{ id: "today-no-overhead", targetKind: "movement_pattern", targetId: "overhead-push" }],
    maxExercises: 4,
  },
  alternativeLimit: 1,
};

// A complete-session request exercises the canonical composer independently
// from the single-methodology editor above. Temporary time/equipment changes
// stay in constraints and do not mutate the program intent.
const compositionRequest = {
  schemaVersion: 1,
  asOf: initialRequest.asOf,
  intent: {
    definitionId: "browser:upper",
    definitionVersion: 1,
    definitionFingerprint: "browser-fixture",
    instanceId: "browser:instance",
    occurrenceId: "browser:occurrence",
    blockId: "browser:block",
    roleId: "upper",
    planningStateRevision: 1,
    strategy: "fixed",
    slots: [
      ["press-focus", ["bench-press"], "rpe-top-set-backoff", "required", 0, true],
      ["press-accessory", ["flat-dumbbell-press", "incline-dumbbell-press", "machine-chest-press"], "double-progression", "required", 1],
      ["row", ["chest-supported-row", "one-arm-dumbbell-row", "seated-cable-row"], "double-progression", "required", 1],
      ["lateral-raise", ["cable-lateral-raise", "dumbbell-lateral-raise"], "double-progression", "optional", 2],
    ].map(([slotId, exerciseIds, method, presence, priorityTier, fixed], index) => ({
      id: `slot-${index + 1}:${slotId}`,
      presence,
      selection: fixed
        ? { fixed: { exerciseId: exerciseIds[0] } }
        : { dynamic: { exerciseIds } },
      progression: {
        stateId: `browser:${slotId}:state`,
        methodology: method === "rpe-top-set-backoff"
          ? methodologyReferences["rpe-top-set-backoff"]()
          : methodologyReferences["double-progression"](),
      },
      priorityTier,
    })),
  },
  catalog: [
    { id: "bench-press", name: "Bench Press", equipmentIds: ["barbell", "adjustable-bench"], movementTags: ["horizontal-push"], muscleContributions: [{ muscleId: "chest", role: "primary" }, { muscleId: "triceps", role: "secondary" }] },
    { id: "incline-dumbbell-press", name: "Incline Dumbbell Press", equipmentIds: ["dumbbell", "adjustable-bench"], movementTags: ["horizontal-push"] },
    { id: "flat-dumbbell-press", name: "Flat Dumbbell Press", equipmentIds: ["dumbbell", "adjustable-bench"], movementTags: ["horizontal-push"] },
    { id: "machine-chest-press", name: "Machine Chest Press", equipmentIds: ["chest-press-machine"], movementTags: ["horizontal-push"] },
    { id: "chest-supported-row", name: "Chest-Supported Row", equipmentIds: ["dumbbell", "adjustable-bench"], movementTags: ["horizontal-pull"] },
    { id: "one-arm-dumbbell-row", name: "One-Arm Dumbbell Row", equipmentIds: ["dumbbell", "adjustable-bench"], movementTags: ["horizontal-pull"] },
    { id: "seated-cable-row", name: "Seated Cable Row", equipmentIds: ["cable-stack"], movementTags: ["horizontal-pull"] },
    { id: "cable-lateral-raise", name: "Cable Lateral Raise", equipmentIds: ["cable-stack"] },
    { id: "dumbbell-lateral-raise", name: "Dumbbell Lateral Raise", equipmentIds: ["dumbbell"] },
  ],
  constraints: {
    availableEquipmentIds: ["barbell", "dumbbell", "adjustable-bench", "cable-stack", "chest-press-machine"],
    hardMaximumMinutes: 45,
    targetDurationMinutes: 43,
    maximumExercises: 4,
  },
  durationEstimates: [
    { slotId: "slot-1:press-focus", exerciseId: "bench-press", minutes: 14 },
    { slotId: "slot-2:press-accessory", exerciseId: "incline-dumbbell-press", minutes: 10 },
    { slotId: "slot-2:press-accessory", exerciseId: "flat-dumbbell-press", minutes: 10 },
    { slotId: "slot-2:press-accessory", exerciseId: "machine-chest-press", minutes: 9 },
    { slotId: "slot-3:row", exerciseId: "chest-supported-row", minutes: 10 },
    { slotId: "slot-3:row", exerciseId: "one-arm-dumbbell-row", minutes: 10 },
    { slotId: "slot-3:row", exerciseId: "seated-cable-row", minutes: 10 },
    { slotId: "slot-4:lateral-raise", exerciseId: "cable-lateral-raise", minutes: 7 },
    { slotId: "slot-4:lateral-raise", exerciseId: "dumbbell-lateral-raise", minutes: 6 },
  ],
};

elements["request-editor"].value = formatJson(initialRequest);
let caudex;
let planning;

let runCount = 0;
let priorPrescription;
function invalidateRequest() {
  elements["result-status"].textContent = "Run required";
  elements["result-status"].className = "result-status";
  elements["result-summary"].replaceChildren();
  elements.output.textContent = "";
  renderExplanations([]);
  setActionStatus("Edited. Run to refresh the recommendation and session demo.");
}
function syncMethodology() {
  let method;
  try { method = JSON.parse(elements["request-editor"].value)?.methodology?.id; }
  catch { /* The editor may contain incomplete JSON. */ }
  elements.methodology.value = Object.keys(methodologyReferences).find(name => method === "caudex." + name) ?? "";
}
elements["request-editor"].addEventListener("input", () => {
  syncMethodology();
  invalidateRequest();
});
elements["run-request"].addEventListener("click", () => {
  runCount += 1;
  runRecommendation();
});
elements["program-start"].addEventListener("click", startProgramDemo);
elements["program-advance"].addEventListener("click", advanceProgramDemo);
elements["program-example"].addEventListener("change", startProgramDemo);
elements.methodology.addEventListener("change", () => {
  try {
    const request = JSON.parse(elements["request-editor"].value);
    request.methodology = methodologyReferences[elements.methodology.value]();
    delete request.methodologyState;
    elements["request-editor"].value = formatJson(request);
    invalidateRequest();
    setActionStatus("Methodology updated. Run to calculate a new result.");
  } catch (error) {
    syncMethodology();
    setActionStatus(`Fix the request JSON before switching: ${error.message}`, true);
  }
});
elements["copy-fixture"].addEventListener("click", async () => {
  try {
    await navigator.clipboard.writeText(elements["request-editor"].value);
    setActionStatus("Request JSON copied to the clipboard.");
  } catch {
    setActionStatus("Clipboard access is unavailable in this browser.", true);
  }
});
elements["download-fixture"].addEventListener("click", () => {
  const blob = new Blob(
    [elements["request-editor"].value],
    { type: "application/json" },
  );
  const url = URL.createObjectURL(blob);
  const anchor = document.createElement("a");
  anchor.href = url;
  anchor.download = `caudex-${elements.methodology.value || "edited"}-request.json`;
  anchor.click();
  URL.revokeObjectURL(url);
  setActionStatus(`Downloaded ${anchor.download}.`);
});

const planningStrategy = {
  id: "caudex.fixed-session",
  versionRequirement: "^0.1.0",
  configVersion: 1,
  config: {},
};

const programExamples = {
  rotation: () => programs.presets.asynchronousUpperLower({
    id: "browser:upper-lower",
    version: "1",
    strategy: planningStrategy,
  }),
  weekdays: () => programs.presets.fixedWeekdayUpperLower({
    id: "browser:weekday-upper-lower",
    version: "1",
    strategy: planningStrategy,
  }),
  block: () => programs.presets.structuredHypertrophyBlock({
    id: "browser:hypertrophy-block",
    version: "1",
    strategy: planningStrategy,
  }),
};

const buildQuery = new URL(import.meta.url).search;
const developer = typeof window === "undefined" || !document.querySelector("#developer").hidden;
if (developer) try {
  caudex = await createCaudex({ wasmUrl: `../wasm/caudex.wasm${buildQuery}` });
  elements["run-request"].disabled = false;
  runRecommendation();
  startProgramDemo();
} catch (error) {
  renderFailure(error);
  if (!caudex) setActionStatus("The WebAssembly engine could not start.", true);
}

// This deliberately small snapshot is a first-party consumer of the public
// volume API. Hosts can replace its catalog, history, targets, and scope with
// their own canonical records without reproducing accounting rules in UI code.
const volumeDemoRequest = {
  schemaVersion: 1,
  catalog: [
    { id: "volume-bench-press", name: "Bench Press", muscleContributions: [
      { muscleId: "chest", role: "primary" },
      { muscleId: "triceps", role: "secondary" },
      { muscleId: "front-delts", role: "secondary" },
    ] },
    { id: "volume-row", name: "Chest-Supported Row", muscleContributions: [
      { muscleId: "back", role: "primary" },
      { muscleId: "biceps", role: "secondary" },
    ] },
    { id: "volume-lateral-raise", name: "Cable Lateral Raise", muscleContributions: [
      { muscleId: "side-delts", role: "primary" },
    ] },
  ],
  history: { workouts: [{
    id: "volume-monday",
    startedAt: "2026-08-17T10:00:00Z",
    completedAt: "2026-08-17T11:00:00Z",
    exercises: [
      { exerciseId: "volume-bench-press", sets: [
        { id: "m-bench-1", kind: "working", actualMetrics: [], status: "completed" },
        { id: "m-bench-2", kind: "working", actualMetrics: [], status: "completed" },
        { id: "m-bench-3", kind: "working", actualMetrics: [], status: "skipped" },
      ] },
      { exerciseId: "volume-row", sets: [
        { id: "m-row-1", kind: "working", actualMetrics: [], status: "completed" },
        { id: "m-row-2", kind: "working", actualMetrics: [], status: "completed" },
      ] },
    ],
  }] },
  prescribedWorkouts: [{
    id: "volume-monday",
    scheduledAt: "2026-08-17T10:00:00Z",
    exercises: [
      { exerciseId: "volume-bench-press", sets: [
        { id: "m-bench-1", kind: "working" },
        { id: "m-bench-2", kind: "working" },
        { id: "m-bench-3", kind: "working" },
      ] },
      { exerciseId: "volume-row", sets: [
        { id: "m-row-1", kind: "working" },
        { id: "m-row-2", kind: "working" },
        { id: "m-row-3", kind: "working" },
      ] },
    ],
  }],
  targets: [
    { muscleId: "chest", minimum: 8_000_000, preferredMinimum: 10_000_000, preferredMaximum: 12_000_000, hardCap: 16_000_000, desiredExposures: 2, priorityWeight: 2, source: { kind: "program_strategy", id: "browser-hypertrophy" } },
    { muscleId: "back", minimum: 8_000_000, preferredMinimum: 10_000_000, preferredMaximum: 14_000_000, hardCap: 18_000_000, desiredExposures: 2, source: { kind: "program_strategy", id: "browser-hypertrophy" } },
    { muscleId: "side-delts", minimum: 6_000_000, preferredMinimum: 8_000_000, preferredMaximum: 12_000_000, hardCap: 16_000_000, desiredExposures: 2, priorityWeight: 1, source: { kind: "program_strategy", id: "browser-hypertrophy" } },
  ],
  scope: { interval: { from: "2026-08-10T00:00:00Z", through: "2026-08-23T23:59:59Z" } },
};

function renderVolumeDemo() {
  try {
    const state = caudex.calculateVolume(volumeDemoRequest);
    const estimate = caudex.estimateVolume({
      catalog: volumeDemoRequest.catalog,
      work: [{ exerciseId: "volume-bench-press", setCount: 3, kind: "working" }],
    });
    const nextSession = caudex.composeSession({
      ...compositionRequest,
      volumeState: state,
      volumePolicy: {},
    });
    elements["volume-status"].textContent = "Calculated";
    elements["volume-status"].className = "result-status success";
    elements["volume-scope"].textContent = "Scope · 10 Aug – 23 Aug 2026 · explicit interval";
    elements["volume-progress"].replaceChildren(
      ...state.muscles
        .filter((observation) => observation.target || observation.completedCredit > 0)
        .map((observation) => volumeObservation(observation)),
    );
    elements["volume-estimate"].replaceChildren(
      element("strong", "Next-work estimate · 3 bench press working sets"),
      element("p", estimate.muscles.map((muscle) => `${displayName(muscle.muscleId)} +${volumeSets(muscle.credit)} sets`).join(" · ")),
    );
    elements["volume-output"].textContent = formatJson({ state, estimate, nextSession });
  } catch (error) {
    elements["volume-status"].textContent = "Unavailable";
    elements["volume-status"].className = "result-status error";
    elements["volume-progress"].replaceChildren(element("p", error.message));
  }
}

function volumeObservation(observation) {
  const target = observation.target?.preferredMaximum ?? observation.target?.minimum ?? 0;
  const credited = volumeSets(observation.completedCredit);
  const targetSets = volumeSets(target);
  const ratio = targetSets > 0 ? Math.min(100, (credited / targetSets) * 100) : 0;
  const card = document.createElement("article");
  card.className = "volume-card";
  card.append(
    element("div", displayName(observation.muscleId), "volume-muscle"),
    element("div", `${credited} / ${targetSets || "—"} target sets`, "volume-total"),
  );
  const meter = document.createElement("div");
  meter.className = "volume-meter";
  const fill = document.createElement("span");
  fill.style.width = `${ratio}%`;
  meter.append(fill);
  card.append(meter);
  const hasPreferredRemaining = observation.remaining.preferred !== null && observation.remaining.preferred !== undefined;
  const remaining = hasPreferredRemaining ? observation.remaining.preferred : observation.remaining.required;
  const remainingKind = hasPreferredRemaining ? "preferred" : "required";
  card.append(element("p", `${displayName(observation.status)} · ${remaining === null || remaining === undefined ? "no remaining target" : `${volumeSets(remaining)} ${remainingKind} sets remain`} · ${observation.exposureCount} exposure${observation.exposureCount === 1 ? "" : "s"}`, "volume-detail"));
  card.append(element("p", `Direct ${observation.directRawSets} raw sets · indirect ${observation.indirectRawSets} · prescribed ${volumeSets(observation.prescribedCredit)} credited`, "volume-detail"));
  return card;
}

function volumeSets(units) {
  return (units / 1_000_000).toFixed(1).replace(/\.0$/, "");
}

if (caudex) renderVolumeDemo();

function startProgramDemo() {
  const definition = programExamples[elements["program-example"].value]();
  const instantiated = instantiateProgram(definition, {
    instanceId: `browser:${elements["program-example"].value}:instance`,
    athleteId: "athlete-1",
    startedOn: "2026-08-10",
    lifecycle: "active",
  });
  planning = { definition, ...instantiated };
  renderProgramDemo("Program instance started. Previewing does not advance state.");
}

function advanceProgramDemo() {
  if (!planning || planning.state.completed) return;
  const intent = nextProgramIntent();
  const proposal = proposeProgramAdvancement({
    ...planning,
    intent,
    status: "completed",
  });
  planning.state = acceptCheckedProgramAdvancement({ ...planning, intent, status: "completed", proposal });
  renderProgramDemo("Host explicitly accepted one completed occurrence.", proposal);
}

function nextProgramIntent() {
  const block = planning.definition.blocks[planning.state.blockIndex];
  const schedule = block.schedule;
  const occurrence = { id: `browser:occurrence:${planning.state.revision + 1}` };
  if (schedule.kind === "fixed_weekdays") {
    occurrence.weekday = schedule.sessions[planning.state.sessionCursor].weekday;
  }
  return resolveNextSession({ ...planning, occurrence });
}

function renderProgramDemo(message, proposal) {
  const intent = planning.state.completed ? null : nextProgramIntent();
  const block = planning.definition.blocks[planning.state.blockIndex];
  elements["program-status"].textContent = planning.state.completed ? "Completed" : "Active";
  elements["program-status"].className = `result-status ${planning.state.completed ? "" : "success"}`;
  elements["program-advance"].disabled = planning.state.completed;
  elements["program-summary"].replaceChildren(
    element("p", message),
    element("div", intent ? displayName(intent.roleId) : "Program complete", "exercise-name"),
    element("p", `Block: ${block.displayName ?? block.id} · Phase: ${intent?.phase ?? block.phase ?? "base"} · Accepted revision: ${planning.state.revision}`),
  );
  elements["program-output"].textContent = formatJson({
    definition: planning.definition,
    instance: planning.instance,
    acceptedState: planning.state,
    nextIntent: intent,
    lastProposal: proposal,
  });
}

function runRecommendation() {
  const label = runCount ? `Run ${runCount}` : "Initial preview";
  try {
    const request = JSON.parse(elements["request-editor"].value);
    const result = caudex.recommendSession(request);
    elements.output.textContent = formatJson(result);
    if (!result.ok) {
      renderIssues(result.issues ?? []);
      setActionStatus(`${label} · Request rejected. See the engine result for details.`, true);
      document.body.dataset.status = "rejected";
      return;
    }
    renderRecommendation(result);
    const prescription = JSON.stringify(result.recommendation.exercises);
    const unchanged = priorPrescription === prescription ? " Request exercises and targets unchanged since the last successful run." : "";
    priorPrescription = prescription;
    const warning = renderCompositionDemo(request, result);
    document.body.dataset.status = "passed";
    setActionStatus(`${label} · Recommendation calculated locally.${unchanged}${warning ? " " + warning : ""}`, Boolean(warning));
  } catch (error) {
    renderFailure(error, label);
  }
}

function renderCompositionDemo(edited, recommendation) {
  const today = edited.trainingContext ?? {};
  const equipment = recommendation.recommendation.resolvedTrainingContext?.availableEquipmentIds ?? [];
  const compositionInput = {
    ...compositionRequest,
    asOf: edited.asOf,
    constraints: {
      ...compositionRequest.constraints,
      availableMinutes: today.availableMinutes,
      hardMaximumMinutes: today.hardMaximumMinutes ?? compositionRequest.constraints.hardMaximumMinutes,
      availableEquipmentIds: equipment,
      excludedExerciseIds: today.excludedExerciseIds,
      requiredExerciseIds: today.requiredExerciseIds,
      minimumExercises: today.minExercises,
      maximumExercises: today.maxExercises ?? compositionRequest.constraints.maximumExercises,
    },
    preferences: today.preferences,
  };
  const result = caudex.composeSession(compositionInput);
  const outcome = result.successful ?? result.constrained;
  if (!outcome) {
    elements.output.textContent = formatJson({ ...recommendation, compositionInput, composition: result });
    return `Session composition returned ${Object.keys(result)[0]}.`;
  }
  const exercises = outcome.recommendation.exercises ?? [];
  const swaps = exercises[0] ? caudex.findSubstitutes({
    exerciseId: exercises[0].exerciseId,
    role: { movementPatterns: ["horizontal-push"] },
    catalog: compositionRequest.catalog,
    context: {
      availableEquipmentIds: equipment,
      excludedExerciseIds: today.excludedExerciseIds,
      alreadySelectedExerciseIds: exercises.slice(1).map((item) => item.exerciseId),
    },
    alternativeLimit: 3,
  }) : null;
  elements.output.textContent = formatJson({ ...recommendation, compositionInput, composition: result, swaps });
  const alternativeCount = (outcome.plan.selectionMetadata ?? [])
    .reduce((count, slot) => count + (slot.alternatives?.length ?? 0), 0);
  const omitted = (outcome.plan.omittedReasons ?? [])
    .map((item) => `${item.slotId}: ${item.reason}`);
  const exerciseNodes = exercises.map((exercise) =>
    element("div", displayName(exercise.exerciseId), "exercise-name session-exercise"));
  const swapButton = element("button", "Swap primary exercise", "secondary");
  swapButton.addEventListener("click", () => {
    const choices = [swaps?.selected, ...(swaps?.alternatives ?? [])].filter(Boolean);
    if (choices.length === 0) {
      setActionStatus("No eligible substitute under today's constraints.");
      return;
    }
    exerciseNodes[0].textContent = displayName(choices[0].exerciseId);
    swapButton.disabled = true;
    swapButton.textContent = `Applied ${displayName(choices[0].exerciseId)}`;
    elements.output.textContent = formatJson({
      ...recommendation,
      compositionInput,
      composition: result,
      swaps,
      acceptedSwap: { fromExerciseId: exercises[0].exerciseId, toExerciseId: choices[0].exerciseId },
    });
    setActionStatus(`Preview only · original prescription and progression unchanged. Applied swap: ${displayName(choices[0].exerciseId)} · ${choices[0].reasons.join(", ")}`);
  });
  elements["result-summary"].append(
    document.createElement("hr"),
    element("p", `Session demo · ${Object.hasOwn(result, "constrained") ? "Constrained" : "Complete"} session · ${outcome.plan.estimatedDurationMinutes ?? "unknown"} min estimate`),
    ...exerciseNodes.flatMap((node, index) => [node, ...setRows(exercises[index])]),
    element("p", `${alternativeCount} viable slot alternatives · ${outcome.plan.decisionReasons?.length ?? 0} structured planning reasons`),
    element("p", `${swaps?.selected ? 1 + swaps.alternatives.length : 0} role-preserving primary swaps under today's equipment`),
    swapButton,
    ...omitted.map((reason) => element("p", `Omitted ${reason}`)),
    element("p", "Swap previews a name only. Targets above belong to the original session. Run again to reset."),
  );
  renderExplanations([...(recommendation.explanations ?? []), ...(outcome.explanations ?? [])]);
}

function renderRecommendation(result) {
  const exercises = result.recommendation?.exercises ?? [];
  elements["result-status"].textContent = "Recommended";
  elements["result-status"].className = "result-status success";
  elements["result-summary"].replaceChildren(
    element("p", "Request recommendation"),
    ...exercises.flatMap(exercise => [
      element("div", displayName(exercise.exerciseId), "exercise-name"), ...setRows(exercise),
    ]),
  );
  renderExplanations(result.explanations ?? []);
}

function renderIssues(issues) {
  elements["result-status"].textContent = "Rejected";
  elements["result-status"].className = "result-status error";
  elements["result-summary"].replaceChildren(
    element("p", "The request was safely rejected."),
    ...issues.map((issue) =>
      element("div", `${issue.code}: ${issue.message}`, "explanation")
    ),
  );
  renderExplanations([]);
}

function renderExplanations(explanations) {
  elements.explanations.replaceChildren(
    ...explanations.map((explanation) => {
      const item = document.createElement("li");
      item.className = "explanation";
      item.append(
        element("code", explanation.code),
        element("p", explanation.summary),
      );
      return item;
    }),
  );
  const suffix = explanations.length === 1 ? "record" : "records";
  elements["explanation-count"].textContent =
    `${explanations.length} ${suffix}`;
}

function renderFailure(error, label = "Playground") {
  elements.output.textContent = String(error?.stack ?? error);
  elements["result-status"].textContent = "Error";
  elements["result-status"].className = "result-status error";
  elements["result-summary"].replaceChildren(
    element("p", error?.message ?? String(error)),
  );
  renderExplanations([]);
  setActionStatus(`${label} · Could not calculate this request.`, true);
  document.body.dataset.status = "failed";
}

function setRows(exercise) {
  return exercise.sets.map((set, index) => {
    const row = element("div", `${exercise.exerciseId} · ${set.kind} ${index + 1}`, "prescription");
    for (const metric of set.targetMetrics ?? []) {
      row.append(element("span", `${metric.code}: ${metric.value.amount} ${metric.value.unit}`, "metric"));
    }
    return row;
  });
}

function element(tagName, text, className) {
  const node = document.createElement(tagName);
  node.textContent = text ?? "No exercise returned";
  if (className) node.className = className;
  return node;
}

function setActionStatus(message, isError = false) {
  elements["action-status"].textContent = message;
  elements["action-status"].className = isError
    ? "action-status error"
    : "action-status";
}

function displayName(identifier) {
  return identifier
    ? identifier.split("-").map((word) =>
      word.charAt(0).toUpperCase() + word.slice(1)
    ).join(" ")
    : undefined;
}

function formatJson(value) {
  return JSON.stringify(value, null, 2);
}

// Use the same two completed exposures as the direct and Node examples.
let adaptiveGeneration = 0;
for (const id of ["adapt-stimulus", "adapt-choice", "adapt-time"]) {
  document.querySelector("#" + id).addEventListener("change", () => {
    adaptiveGeneration++;
    document.querySelector("#adapt-summary").textContent = "Inputs changed. Compose again to refresh.";
    document.querySelector("#adapt-output").textContent = "";
  });
}
document.querySelector("#adapt-run").addEventListener("click", async () => {
  const generation = ++adaptiveGeneration;
  const summary = document.querySelector("#adapt-summary");
  const output = document.querySelector("#adapt-output");
  summary.textContent = "Composing…";
  output.textContent = "";
  try {
    const { evaluate, compose, workouts, prescribed } = await (await fetch(`./adaptive.json${buildQuery}`)).json();
    if (generation !== adaptiveGeneration) return;
    const run = (operation, key) => {
      const { result } = caudex.adaptVolume({ version: 1, operation });
      if (!(key in result)) throw new Error(formatJson(result));
      return result[key];
    };
    const stimulus = document.querySelector("#adapt-stimulus").value;
    const action = document.querySelector("#adapt-choice").value;
    const history = { workouts };
    const inputs = run({ prepare: {
      snapshot: { ...compose.snapshot, history, prescribed },
      instance_id: evaluate.instance_id, window: evaluate.window, muscle_id: evaluate.target.muscle_id,
      exposures: evaluate.exposures.map(({ sequence, window, workout_id, performance, attribution, feedback }) => ({
        sequence, window, workout_id, performance, attribution,
        feedback: stimulus ? [{ ...feedback[0], stimulus }, feedback[1]] : [],
      })),
    } }, "prepared");
    const proposal = run({ evaluate: inputs }, "proposal");
    const accepted = run({ resolve: { inputs, proposal, choice: { action } } }, "accepted");
    compose.constraints.hard_maximum_minutes = Number(document.querySelector("#adapt-time").value);
    const session = run({ compose: { ...compose, prior_history: history, accepted: [accepted] } }, "session");
    const work = session.realization;
    summary.textContent = `${displayName(proposal.decision)} · ${displayName(proposal.reason)} · ${work.original_sets} → ${work.actual_sets} fly sets · ${volumeSets(work.achieved_credit)} of ${volumeSets(work.requested_credit)} chest sets · ${displayName(work.binding)}`;
    output.textContent = formatJson({ inputs, proposal, accepted, session });
  } catch (error) {
    if (generation !== adaptiveGeneration) return;
    summary.textContent = error.message;
    output.textContent = "";
  }
});


if (typeof window !== "undefined") {
  const journal = document.querySelector(developer ? "#athlete" : "#coach");
  try {
    if (developer && !caudex) throw new Error("Engine unavailable");
    const inspect = developer && mountLab(document.querySelector("#lab"), caudex, initialRequest, {
      compositionRequest, volumeDemoRequest,
    });
    const moduleUrl = new URL(`./indexeddb-workout.js${buildQuery}`, import.meta.url);
    const { mountAthlete } = await import(moduleUrl.href);
    await mountAthlete(journal, inspect, methodologyReferences);
    if (!developer) document.body.dataset.status = "passed";
  } catch (error) {
    document.body.dataset.status = "failed";
    journal.textContent = `Journal unavailable · ${error.message}. Check browser storage and reload.`;
    if (!developer) window.retryJournal();
  }
}
