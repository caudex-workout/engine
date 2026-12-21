import { spawnSync } from "node:child_process";
import { cp, mkdir, mkdtemp, readdir, rm, writeFile } from "node:fs/promises";
import { createRequire } from "node:module";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { pathToFileURL } from "node:url";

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
  const [tarballName] = await readdir(packDirectory);
  run(
    "npm",
    [
      "install",
      "--ignore-scripts",
      "--no-audit",
      "--no-fund",
      join(packDirectory, tarballName),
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
  await mkdir(join(browser, "dist"), { recursive: true });
  await mkdir(join(browser, "wasm"), { recursive: true });
  await cp(
    join(
      project,
      "node_modules/@caudex-workout/engine/wasm/caudex.wasm",
    ),
    join(browser, "wasm/caudex.wasm"),
  );
  const require = createRequire(join(packageRoot, "package.json"));
  const { rollup } = await import(pathToFileURL(require.resolve("rollup")));
  const { nodeResolve } = await import(
    pathToFileURL(require.resolve("@rollup/plugin-node-resolve"))
  );
  const bundle = await rollup({
    input: join(browser, "app.js"),
    plugins: [nodeResolve()],
  });
  await bundle.write({
    file: join(browser, "dist/app.js"),
    format: "esm",
  });
  await bundle.close();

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
globalThis.fetch = async () => ({ json: async () => (await import("./browser/adaptive.json", { with: { type: "json" } })).default });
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
