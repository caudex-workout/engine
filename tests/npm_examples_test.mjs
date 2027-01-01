import { spawnSync } from "node:child_process";
import { cp, mkdir, mkdtemp, readdir, rm, writeFile } from "node:fs/promises";
import { bundleBrowser } from "./browser_bundle.mjs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";

const packageRoot = resolve("packages/npm/workout-engine");
const keep = process.argv.includes("--keep");
const temporary = await mkdtemp(join(tmpdir(), "caudex-npm-examples-"));
const packDirectory = join(temporary, "pack");
const project = join(temporary, "project");

try {
  await mkdir(packDirectory);
  await mkdir(project);
  run("npm", [
    "pack",
    "--json",
    "--ignore-scripts",
    "--pack-destination",
    packDirectory,
    packageRoot,
  ]);
  run("npm", [
    "pack", "--json", "--ignore-scripts", "--pack-destination", packDirectory,
    resolve("packages/exercise-catalog"),
  ]);
  const tarballs = await readdir(packDirectory);
  run(
    "npm",
    [
      "install",
      "--ignore-scripts",
      "--no-audit",
      "--no-fund",
      ...tarballs.map(name => join(packDirectory, name)),
    ],
    project,
  );
  await writeFile(
    join(project, "package.json"),
    JSON.stringify({ private: true, type: "module" }),
  );

  await cp(
    resolve("examples/typescript-node/recommend-and-evaluate.ts"),
    join(project, "node-example.ts"),
  );
  await mkdir(join(project, "typescript-node"));
  await cp(resolve("examples/typescript-node/mixed-progression.ts"), join(project, "typescript-node/mixed-progression.ts"));
  await cp(resolve("examples/typescript-node/adaptive.ts"), join(project, "typescript-node/adaptive.ts"));
  for (const file of ["custom-program.ts", "upper-lower.json", "handoff.mjs", "handoff-tracking.mjs"]) {
    await cp(resolve("examples/typescript-node", file), join(project, "typescript-node", file));
  }
  await cp(resolve("examples/browser"), join(project, "browser"), { recursive: true });
  await writeFile(
    join(project, "tsconfig.json"),
    JSON.stringify({
      compilerOptions: {
        strict: true,
        resolveJsonModule: true,
        target: "ES2022",
        module: "NodeNext",
        moduleResolution: "NodeNext",
        outDir: "dist-node",
        lib: ["ES2022", "DOM"],
      },
      files: [
        "node-example.ts", "typescript-node/adaptive.ts",
        "typescript-node/mixed-progression.ts", "typescript-node/custom-program.ts",
      ],
    }),
  );
  run(process.execPath, [
    resolve(packageRoot, "node_modules/typescript/bin/tsc"),
    "--project",
    join(project, "tsconfig.json"),
  ]);
  const nodeResult = run(
    process.execPath,
    ["dist-node/node-example.js"],
    project,
    true,
  );
  assertExampleResult(JSON.parse(nodeResult.stdout), "Node");

  const browser = join(project, "browser");
  run(process.execPath, ["dist-node/typescript-node/mixed-progression.js"], project, true);
  run(process.execPath, ["dist-node/typescript-node/adaptive.js"], project, true);
  run(process.execPath, ["typescript-node/handoff.mjs"], project, true);
  const custom = run(process.execPath, ["dist-node/typescript-node/custom-program.js"], project, true);
  const rotation = JSON.parse(custom.stdout);
  if (rotation.map(session => session.role).join(",") !== "upper-a,lower-a,upper-b,lower-b" ||
      !rotation.every(session => session.exercises.length >= 2)) {
    throw new Error("The custom program did not compose a complete four-day rotation");
  }
  await cp(resolve("tests/browser_targets.mjs"), join(project, "browser_targets.mjs"));
  run(process.execPath, ["browser_targets.mjs"], project);
  await bundleBrowser(project);
  await cp(resolve("tests/browser_picker.mjs"), join(project, "browser_picker.mjs"));
  run(process.execPath, ["browser_picker.mjs"], project);

  await writeFile(
    join(project, "browser-node-smoke.mjs"),
    `class Element {
  constructor(tagName = "div") {
    this.tagName = tagName;
    this.textContent = "";
    this.value = "";
    this.className = "";
    this.children = [];
    this.listeners = {};
    this.dataset = {};
    this.style = {};
  }
  addEventListener(type, listener) { this.listeners[type] = listener; }
  append(...children) { this.children.push(...children); }
  replaceChildren(...children) { this.children = children; }
  click() { this.listeners.click?.(); this.clicked = true; }
}
const ids = [
  "adapt-run", "adapt-choice", "adapt-time", "adapt-stimulus", "adapt-summary", "adapt-output",
  "request-editor", "methodology", "run-request", "copy-fixture",
  "download-fixture", "action-status", "result-status", "result-summary",
  "explanations", "explanation-count", "output",
  "program-example", "program-start", "program-advance", "program-status",
  "program-summary", "program-output",
  "volume-status", "volume-scope", "volume-progress", "volume-estimate", "volume-output",
];
const elements = Object.fromEntries(ids.map((id) => [id, new Element()]));
elements.methodology.value = "double-progression";
elements["program-example"].value = "rotation";
let clipboardText = "";
let downloaded = "";
globalThis.document = {
  body: { dataset: { status: "loading" } },
  querySelector(selector) {
    const element = elements[selector.slice(1)];
    if (!element) throw new Error("unexpected selector: " + selector);
    return element;
  },
  createElement(tagName) {
    const element = new Element(tagName);
    if (tagName === "a") {
      element.click = () => { downloaded = element.download; };
    }
    return element;
  },
};
Object.defineProperty(globalThis, "navigator", {
  value: {
    clipboard: { async writeText(value) { clipboardText = value; } },
  },
  configurable: true,
});
URL.createObjectURL = () => "blob:fixture";
URL.revokeObjectURL = () => {};
await import("./browser/dist/app.js");
const originalFetch = globalThis.fetch;
globalThis.fetch = async () => ({ ok: true, json: async () => (await import("./browser/adaptive.json", { with: { type: "json" } })).default });
const { volumeEvidence, reviewVolume } = await import("./browser/volume-coach.js");
const { capturedExercise, recommendWithHistory } = await import("./browser/history-input.js");
const evidence = { history: { workouts: [{ exercises: [{ exerciseId: "bench" }] }] },
  program: { exercises: [{ exerciseId: "bench" }] } };
for (const code of ["protocol.invalid_request", "progression.config_invalid", "history.incompatible"]) {
  let calls = 0;
  const preview = recommendWithHistory((_, request) => {
    calls++;
    return request.history.workouts.length ? { ok: false, issues: [{ code }] } : { ok: true };
  }, evidence, {});
  if (code === "history.incompatible" ? !preview.result.ok || !preview.historyWarning : calls !== 1 || preview.result.ok) {
    throw new Error("Only a history rejection may retry without a recorded lift.");
  }
}
const oldPress = { id: "free-exercise-db:Clean_and_Press", muscleContributions: [
  { muscleId: "caudex.muscle:shoulders", role: "primary" },
  { muscleId: "caudex.muscle:triceps", role: "secondary" },
  { muscleId: "caudex.muscle:shoulders", role: "secondary" },
] };
const projected = capturedExercise(oldPress);
if (projected.muscleContributions.length !== 2 || projected.muscleContributions[0].role !== "primary" ||
    oldPress.muscleContributions.length !== 3) throw new Error("Legacy projection changed the saved record or repeated credit.");
const { createCaudex } = await import("@caudex-workout/engine");
const engine = await createCaudex();
try {
  const bench = { exerciseId: "bench", sets: [{ kind: "top" }, { kind: "backoff" }] };
  const logged = { kind: "working", status: "completed", actualMetrics: [{ code: "repetitions", value: { amount: "5", unit: "count" } }] };
  const entry = (id, sets) => ({
    cycle: 1, manual: true,
    completion: {
      id, startedAt: "2026-08-01T11:00:00Z", completedAt: "2026-08-01T12:00:00Z",
      exercises: [{ exerciseId: "incline", sets }, { exerciseId: "squat", sets: [logged] }],
    },
    extras: [{ id: "incline", muscleContributions: [{ muscleId: "caudex.muscle:chest", role: "primary" }] }],
  });
  const replacement = entry("removed", []);
  replacement.completion.exercises = replacement.completion.exercises.filter(e => e.exerciseId === "squat");
  const entries = volumeEvidence({ cycle: 1, entries: [
    entry("no-credit", [{ ...logged, kind: "warmup" }, { ...logged, status: "skipped", actualMetrics: [] }]),
    entry("extra", [logged]),
    { ...entry("swapped", [logged]), manual: false, phase: "accumulation", prescription: { exercises: [bench] } },
    { ...replacement, manual: false, phase: "accumulation", prescription: { exercises: [bench] } },
  ] }, engine);
  const legacy = {
    cycle: 1, phase: "accumulation", intent: { roleId: "upper" }, volumeDecision: {},
    completion: { exercises: [bench] },
  };
  const current = { ...entry("new", [logged]), volumeDecision: { evidenceVersion: 2 } };
  const migrated = volumeEvidence({ cycle: 1, entries: [entry("old", [logged]), legacy, current] }, engine);
  if (migrated.length !== 2 || migrated[0] !== legacy || migrated[1].completion.id !== "new") {
    throw new Error("Old manual workouts shifted an accepted adaptation watermark.");
  }
  const { inputs } = await reviewVolume((operation, request) => engine[operation](request), {
    entries, instanceId: "adaptive", asOf: "2026-08-02T12:00:00Z",
  });
  const [extra, swapped, removed] = inputs.exposures;
  if (inputs.exposures.length !== 3 || extra.workout_id.bytes !== "extra" ||
      extra.volume.prescribed_credit !== 0 || extra.volume.completed_credit !== 1_000_000 ||
      swapped.volume.prescribed_credit !== 2_000_000 || swapped.volume.completed_credit !== 1_000_000 ||
      removed.volume.prescribed_credit !== 2_000_000 || removed.volume.completed_credit !== 0) {
    throw new Error("Adaptive history did not distinguish the original prescription from actual work.");
  }
  for (const [outcome, attribution, superseded, expected] of [
    ["advanced", "comparable", false, "exceeded"],
    ["decreased", "comparable", false, "declined"],
    ["held", "comparable", false, "unknown"],
    ["advanced", "interrupted", false, "unknown"],
    ["advanced", "substituted", false, "unknown"],
    ["advanced", "comparable", true, "unknown"],
    [null, "comparable", false, "unknown"],
  ]) {
    const guided = {
      completion: { ...entry("guided", []).completion, exercises: [{ exerciseId: "bench", sets: [logged] }] },
      prescription: { exercises: [bench] }, attribution, superseded, performanceSource: "bench",
      // A conflicting manual rating must never override or duplicate the evaluation.
      performance: "missed", stimulus: "low",
      evaluation: outcome ? { ok: true, evaluation: { exercises: [{ exerciseId: "bench", outcome }] } } : { ok: false },
    };
    const review = await reviewVolume((operation, request) => engine[operation](request), {
      entries: [guided], instanceId: "adaptive", asOf: "2026-08-02T12:00:00Z",
    });
    const evidence = review.inputs.exposures;
    if (evidence.length !== 1 || evidence[0].performance !== expected ||
        evidence[0].attribution !== attribution || evidence[0].feedback.length !== 1) {
      throw new Error("Adaptive evidence did not isolate one comparable bench evaluation: " + JSON.stringify(evidence));
    }
  }
  const revised = entry("revised", [logged]);
  revised.extras[0].muscleContributions[0].role = "secondary";
  const mixed = await reviewVolume((operation, request) => engine[operation](request), {
    entries: [entry("original", [logged]), revised], instanceId: "adaptive", asOf: "2026-08-02T12:00:00Z",
  });
  const [original, changed] = mixed.inputs.exposures;
  if (original.volume.direct_raw_sets !== 1 || changed.volume.direct_raw_sets !== 0 ||
      revised.completion.exercises[0].exerciseId !== "incline") {
    throw new Error("A catalog revision changed historical muscle credit or exercise identity.");
  }
} finally {
  engine.dispose();
}
elements["adapt-choice"].value = "accept";
for (const [stimulus, minutes, sets] of [["low", "45", 4], ["moderate", "45", 3], ["low", "32", 3]]) {
  elements["adapt-stimulus"].value = stimulus;
  elements["adapt-time"].value = minutes;
  await elements["adapt-run"].listeners.click();
  if (!elements["adapt-summary"].textContent.includes("→ " + sets + " fly sets")) throw new Error(elements["adapt-summary"].textContent);
}
globalThis.fetch = originalFetch;
if (document.body.dataset.status !== "passed") {
  throw new Error(elements.output.textContent);
}
if (!JSON.parse(elements["volume-output"].textContent).state?.muscles?.some((muscle) => muscle.muscleId === "chest")) {
  throw new Error("playground did not render its public muscle-volume calculation");
}
const initial = JSON.parse(elements.output.textContent);
const composed = initial.composition?.successful ?? initial.composition?.constrained;
if (
  initial.recommendation?.exercises?.[0]?.exerciseId !==
    "incline-dumbbell-press" ||
  elements.explanations.children.length === 0 ||
  composed?.recommendation?.exercises?.length !== 3 ||
  !initial.composition?.constrained ||
  !composed.plan?.selectionMetadata?.some((slot) => slot.alternatives?.length > 0) ||
  initial.swaps?.progressionStateTransfer !== "independent" ||
  initial.swaps?.selected?.exerciseId !== "incline-dumbbell-press" ||
  composed.plan?.targetSlotCount !== 4
) {
  throw new Error("playground did not render its recommendation, composition alternatives, and explanations: " + JSON.stringify(initial));
}
const swapButton = elements["result-summary"].children.find((child) => child.tagName === "button");
swapButton?.click();
const swapped = JSON.parse(elements.output.textContent);
if (swapped.acceptedSwap?.toExerciseId !== "incline-dumbbell-press") {
  throw new Error("playground did not apply the engine-ranked swap");
}
const initialProgram = JSON.parse(elements["program-output"].textContent);
if (
  initialProgram.definition.source?.id !== "asynchronous-upper-lower" ||
  initialProgram.nextIntent?.roleId !== "upper" ||
  initialProgram.acceptedState?.revision !== 0
) {
  throw new Error("rotation program lifecycle did not render: " + elements["program-output"].textContent);
}
elements["program-advance"].click();
const advancedRotation = JSON.parse(elements["program-output"].textContent);
if (advancedRotation.acceptedState?.revision !== 1 || advancedRotation.nextIntent?.roleId !== "lower") {
  throw new Error("program advancement did not use an accepted proposal");
}
elements["program-example"].value = "weekdays";
elements["program-example"].listeners.change();
const fixedWeekday = JSON.parse(elements["program-output"].textContent);
if (fixedWeekday.definition.blocks[0]?.schedule?.kind !== "fixed_weekdays" || fixedWeekday.nextIntent?.roleId !== "upper") {
  throw new Error("fixed-weekday program did not resolve explicit schedule input");
}
elements["program-example"].value = "block";
elements["program-example"].listeners.change();
for (let index = 0; index < 14; index += 1) elements["program-advance"].click();
const structuredBlock = JSON.parse(elements["program-output"].textContent);
if (structuredBlock.nextIntent?.phase !== "deload" || structuredBlock.acceptedState?.blockIndex !== 2) {
  throw new Error("structured program did not advance into its declared deload block");
}
elements.methodology.value = "rpe-top-set-backoff";
elements.methodology.listeners.change();
elements["run-request"].click();
const switched = JSON.parse(elements.output.textContent);
const editedRequest = JSON.parse(elements["request-editor"].value);
if (
  document.body.dataset.status !== "passed" ||
  editedRequest.methodology.id !== "caudex.rpe-top-set-backoff" ||
  switched.metadata?.methodology?.id !== "caudex.rpe-top-set-backoff" ||
  switched.recommendation?.exercises?.[0]?.sets?.[0]?.kind !== "top"
) {
  throw new Error("methodology selector did not execute the RPE request: " +
    JSON.stringify({
      status: document.body.dataset.status,
      request: editedRequest.methodology,
      result: switched,
    }));
}
await elements["copy-fixture"].listeners.click();
elements["download-fixture"].click();
if (
  clipboardText !== elements["request-editor"].value ||
  downloaded !== "caudex-rpe-top-set-backoff-request.json"
) {
  throw new Error("fixture copy/download controls failed");
}
console.log(JSON.stringify({
  recommendation: {
    exerciseId: initial.recommendation.exercises[0].exerciseId,
    explanationCode: initial.explanations[0].code,
  },
  playground: {
    selectedMethodology: editedRequest.methodology.id,
    selectedResultCode: switched.explanations[1].code,
    explanationCount: elements.explanations.children.length,
    copied: true,
    downloaded,
    programPhase: structuredBlock.nextIntent.phase,
  },
}));
`,
  );
  const browserResult = run(
    process.execPath,
    ["browser-node-smoke.mjs"],
    project,
    true,
  );
  assertPlaygroundResult(JSON.parse(browserResult.stdout));

  console.log("caudex packed Node and browser examples passed");
  if (keep) console.log(`CAUDEX_BROWSER_EXAMPLE=${browser}`);
} finally {
  if (!keep) await rm(temporary, { recursive: true, force: true });
}

function assertExampleResult(result, environment) {
  if (
    result.recommendation?.exerciseId !== "incline-dumbbell-press" ||
    result.recommendation?.explanationCode !==
      "exercise.selected.available_equipment" ||
    result.evaluation?.outcome !== "advanced" ||
    result.evaluation?.explanationCode !==
      "load.increased.rep_range_completed"
  ) {
    throw new Error(
      `${environment} example returned unexpected output: ` +
        JSON.stringify(result),
    );
  }
}

function assertPlaygroundResult(result) {
  if (
    result.recommendation?.exerciseId !== "incline-dumbbell-press" ||
    result.recommendation?.explanationCode !==
      "exercise.selected.available_equipment" ||
    result.playground?.selectedMethodology !==
      "caudex.rpe-top-set-backoff" ||
    result.playground?.selectedResultCode !==
      "load.selected.initial_estimated_one_rep_max" ||
    result.playground?.copied !== true ||
    result.playground?.downloaded !==
      "caudex-rpe-top-set-backoff-request.json"
  ) {
    throw new Error(
      "browser playground returned unexpected output: " +
        JSON.stringify(result),
    );
  }
}

function run(command, args, cwd = undefined, capture = false) {
  const result = spawnSync(command, args, {
    cwd,
    encoding: "utf8",
    stdio: capture ? "pipe" : "inherit",
    timeout: 30_000,
  });
  if (result.status !== 0) {
    throw new Error(
      `${command} ${args.join(" ")} failed with status ${result.status}\n` +
        (result.stderr ?? ""),
    );
  }
  return result;
}
