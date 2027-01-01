import { deepStrictEqual, equal, throws } from "node:assert/strict";
import { readFile } from "node:fs/promises";
import {
  CaudexMeasurementError,
  CaudexRuntimeError,
  MethodologyConfigError,
  meters,
  rir,
  rpe,
  type JsonValue,
  createCaudex,
  methodologies,
  type DoubleProgressionConfig,
  type RecommendationRequest,
  type RpeTopSetBackoffConfig,
} from "../packages/npm/workout-engine/src/index.ts";

const [wasmPath, requestPath, doubleConfigPath, rpeConfigPath] =
  process.argv.slice(2);
if (!wasmPath || !requestPath || !doubleConfigPath || !rpeConfigPath) {
  throw new Error("missing methodology factory test paths");
}

const doubleConfig = JSON.parse(
  await readFile(doubleConfigPath, "utf8"),
) as DoubleProgressionConfig;
const rpeConfig = JSON.parse(
  await readFile(rpeConfigPath, "utf8"),
) as RpeTopSetBackoffConfig;

const doubleMethodology = methodologies.doubleProgression(doubleConfig);
for (const amount of ["0", "0.000000000000000001", "185.00", "9223372036854775807"]) {
  deepStrictEqual(meters(amount), { amount, unit: "m" });
}
for (const value of [-1, NaN, 1e-7, "0.0000000000000000001", "9223372036854775808"]) {
  throws(() => meters(value), (error) => error instanceof CaudexMeasurementError && error.unit === "m");
}
deepStrictEqual(rpe(0).value, { amount: "0", unit: "rpe" });
deepStrictEqual(rpe("10.0").value, { amount: "10.0", unit: "rpe" });
deepStrictEqual(rir(0).value, { amount: "0", unit: "rir" });
throws(() => rpe("10.01"), CaudexMeasurementError);
throws(() => rir(-1), CaudexMeasurementError);

if (
  doubleMethodology.id !== "caudex.double-progression" ||
  doubleMethodology.versionRequirement !== "^0.1.0" ||
  doubleMethodology.configVersion !== 1 ||
  JSON.stringify(doubleMethodology.config) !== JSON.stringify(doubleConfig)
) {
  throw new Error("double-progression factory returned the wrong reference");
}
const rpeMethodology = methodologies.rpeTopSetBackoff(rpeConfig);
if (
  rpeMethodology.id !== "caudex.rpe-top-set-backoff" ||
  rpeMethodology.versionRequirement !== "^0.1.0" ||
  rpeMethodology.configVersion !== 1 ||
  JSON.stringify(rpeMethodology.config) !== JSON.stringify(rpeConfig)
) {
  throw new Error("RPE factory returned the wrong reference");
}

const invalidDouble = {
  ...doubleConfig,
  workingSets: 0,
  loadIncrement: { amount: "0", unit: "kg" },
  exerciseOverrides: [
    { exerciseId: "squat" },
    { exerciseId: "squat" },
  ],
} as DoubleProgressionConfig;
expectConfigIssues(
  () => methodologies.doubleProgression(invalidDouble),
  3,
);

const invalidRpe = {
  ...rpeConfig,
  targetRpe: "10.5",
  backoff: { ...rpeConfig.backoff, percentage: "0", setCount: 0 },
  rounding: {
    ...rpeConfig.rounding,
    quantum: { amount: "2.5", unit: "kg" },
  },
} as RpeTopSetBackoffConfig;
expectConfigIssues(() => methodologies.rpeTopSetBackoff(invalidRpe), 4);

const request = JSON.parse(
  await readFile(requestPath, "utf8"),
) as RecommendationRequest;
request.methodology = methodologies.doubleProgression(
  request.methodology.config as unknown as DoubleProgressionConfig,
);
const caudex = await createCaudex({ wasm: await readFile(wasmPath) });
function runtimeValid(methodologyId: string, config: unknown): boolean {
  return caudex.validateMethodologyConfiguration({
    methodologyId, configurationSchemaVersion: 1, config: config as JsonValue,
  }).valid;
}

for (const unit of ["kg", "lb"] as const) {
  const initialLoad = { amount: "45", unit };
  const increment = { amount: "5", unit };
  const preset = methodologies.presets.hypertrophy({ initialLoad });
  deepStrictEqual(preset, {
    id: "caudex.double-progression",
    versionRequirement: "^0.1.0",
    configVersion: 1,
    config: {
      repRange: { min: 8, max: 12 },
      workingSets: 3,
      advancementCriteria: { minimumSuccessfulSets: 3, minimumRepetitions: 12 },
      initialLoad, loadIncrement: increment,
      failurePolicy: { onPartial: "hold", onFailure: "regress", regressionAmount: increment },
      rounding: { mode: "nearest", quantum: increment },
    },
  });
  equal(runtimeValid(preset.id, preset.config), true);
  for (const invalid of [
    { ...preset.config, unknown: true },
    { ...preset.config, loadIncrement: { amount: "0", unit } },
    { ...preset.config, workingSets: 2 },
    { ...preset.config, rounding: { mode: "nearest" as const, quantum: { amount: "5", unit: unit === "kg" ? "lb" : "kg" } } },
  ]) {
    expectConfigIssues(() => methodologies.doubleProgression(invalid), 1);
    equal(runtimeValid(preset.id, invalid), false);
  }
  // An unrepresentable decimal fails at the wire boundary before domain validation.
  const overflow = { ...preset.config, loadIncrement: { amount: "9223372036854775808", unit } };
  expectConfigIssues(() => methodologies.doubleProgression(overflow), 1);
  throws(() => runtimeValid(preset.id, overflow),
    (error) => error instanceof CaudexRuntimeError && error.status === 3);
}
for (const targetRpe of ["0", "1", "10", "10.01"]) {
  const config = { ...rpeConfig, targetRpe };
  const valid = targetRpe === "1" || targetRpe === "10";
  if (valid) deepStrictEqual(methodologies.rpeTopSetBackoff(config).config, config);
  else expectConfigIssues(() => methodologies.rpeTopSetBackoff(config), 1);
  equal(runtimeValid(rpeMethodology.id, config), valid);
}
const result = caudex.recommendSession(request);
caudex.dispose();
if (!result.ok) {
  throw new Error("factory output was not accepted by the canonical runtime");
}

console.log("caudex methodology factories validated both v1 configurations");

function expectConfigIssues(factory: () => unknown, minimum: number): void {
  try {
    factory();
    throw new Error("invalid methodology config was accepted");
  } catch (error) {
    if (!(error instanceof MethodologyConfigError)) throw error;
    if (error.issues.length < minimum) {
      throw new Error(
        `expected at least ${minimum} issues, received ${error.issues.length}`,
      );
    }
    if (
      error.issues.some(
        (issue) =>
          issue.code !== "methodology.config_invalid" ||
          issue.severity !== "error",
      )
    ) {
      throw new Error("factory issues do not match runtime conventions");
    }
  }
}
