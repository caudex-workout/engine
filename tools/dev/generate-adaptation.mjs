// Generate both public representations from the same finite Zig type graph.
import { spawnSync } from "node:child_process";
import { writeFileSync } from "node:fs";

const graph = spawnSync("zig", ["run", "--global-cache-dir", ".zig-cache/global", "--dep", "caudex",
  "-Mroot=tools/dev/adaptation_types.zig", "-Mcaudex=src/root.zig"], { encoding: "utf8", maxBuffer: 4 * 1024 * 1024 });
if (graph.status !== 0) throw new Error(graph.stderr);
const nodes = new Map(graph.stderr.trim().split("\n").map(line => {
  const [key, ...data] = line.split("\t");
  return [key, data];
}));
const defs = {}, names = new Map(), declarations = [];
const title = key => key.split(/[._]/).map(s => s[0].toUpperCase() + s.slice(1)).join("");
function describe(key, path) {
  const [kind, ...args] = nodes.get(key);
  const [child, length] = args;
  if (kind === "reference") return describe(child, path);
  if (kind === "optional") {
    const [schema, type] = describe(child, path);
    return [{ anyOf: [schema, {type: "null"}] }, type + " | null"];
  }
  if (kind === "array") {
    const [items, type] = describe(child, path);
    return [{type: "array", items, ...(+length ? { minItems: +length, maxItems: +length } : {maxItems: 4096})}, `Array<${type}>`];
  }
  if (kind === "integer") return [{type: kind, minimum: +child, maximum: +length}, "number"];
  if (kind === "string") return [{type: kind, maxLength: 4096}, kind];
  if (kind === "boolean") return [{type: kind}, kind];
  if (kind === "json") return [{}, "unknown"];
  if (kind === "void") return [{type: "object", additionalProperties: false}, "Record<string, never>"];
  const name = names.get(key) ?? (key.includes("__") ? path :
    "Adaptive" + title(key.replace(/^(adaptive_workflow|adaptive_session|adaptation)\./, "")));
  const reference = [{ $ref: "#/$defs/" + name }, name];
  if (names.has(key)) return reference;
  if (defs[name]) throw new Error("Name collision " + name);
  names.set(key, name);
  if (kind === "enum") {
    defs[name] = {enum: args};
    declarations.push(`export type ${name} = ${args.map(x => JSON.stringify(x)).join(" | ")};`);
    return reference;
  }
  const properties = {}, required = [], fields = [];
  for (let i = 0; i < args.length; i += 3) {
    const [field, childType, optional] = args.slice(i, i+3);
    const [schema, type] = describe(childType, name + title(field));
    const version = field === "version" && [
      "AdaptiveScenariosRequest", "AdaptiveTraceGraph", "AdaptiveRequest", "AdaptiveResponse", "AdaptiveCapabilityRequest", "AdaptiveCapabilityEstimate",
      "AdaptiveSessionComposerDosePolicyV1",
    ].includes(name);
    const resolvedDose = name === "AdaptiveSessionComposerDoseDecision" && field === "policy";
    const optionalEnvelope = (name === "AdaptiveRequest" && field === "detail") ||
      (name === "AdaptiveResponse" && field === "trace");
    const defaultedInput = +optional && (optionalEnvelope || ![
      "AdaptiveTraceGraph", "AdaptiveTraceNode", "AdaptiveTracePolicy",
      "AdaptiveRequest", "AdaptiveResponse", "AdaptiveCapabilityEstimate",
      "AdaptiveCapabilityEvidence", "AdaptiveCapabilityCalibration",
      "AdaptiveBoundsDiagnostic", "AdaptiveBoundsReport", "AdaptiveProgramsPlateausFinding",
      "AdaptiveProgramsCatalogEntry", "AdaptiveProgramsLibraryMissing",
      "AdaptiveProgramsLifecycleProgramStateProposal",
      "AdaptiveSessionComposerDoseDecision",
    ].includes(name));
    properties[field] = version ? { const: 1 } : schema;
    if (!defaultedInput) required.push(field);
    const fieldType = resolvedDose ? `${type} & { version: 1 }` : version ? "1" : type;
    fields.push(`${field}${defaultedInput ? "?" : ""}: ${fieldType}`);
  }
  if (kind === "union") {
    defs[name] = {type: "object", properties, minProperties: 1, maxProperties: 1, additionalProperties: false};
    declarations.push(`export type ${name} =\n  | { ${fields.join(" }\n  | { ")} };`);
  } else {
    defs[name] = {type: "object", properties, required, additionalProperties: false};
    declarations.push(`export interface ${name} {\n  ${fields.join(";\n  ")};\n}`);
  }
  return reference;
}
const oneOf = ["Request", "Response"].map(key => describe("adaptive_workflow." + key)[0]);
const dose = defs.AdaptiveSessionComposerDosePolicyV1.properties;
// volume.max_state_credit and the maximum marginal value of one physical set.
for (const field of [dose.window_step, dose.session_step.anyOf[0]])
  Object.assign(field, { minimum: 1, maximum: 3_276_800_000_000 });
dose.cost_per_set.maximum = 4_000_000;
defs.AdaptiveSessionComposerDoseDecision.properties.policy.required = ["version"];
Object.assign(defs.AdaptiveComposeRequest, {
  if: { required: ["dose_policy"], properties: { dose_policy: { type: "object" } } },
  then: { required: ["budget"], properties: { budget: { type: "object" } } },
});
const loadVisit = defs.AdaptiveLoadPlanRequest.properties;
loadVisit.available.maxItems = 128;
loadVisit.grids.maxItems = 64;
loadVisit.lanes.maxItems = 64;
const loadLane = defs.AdaptiveLoadPlanLane.properties;
loadLane.setups.maxItems = 32;
loadLane.setups.items.maxItems = 32;
loadLane.targets.maxItems = 1024;
for (const id of [loadVisit.available.items, loadLane.setups.items.items, defs.AdaptiveLoadPlanGrid.properties.id])
  Object.assign(id, { minLength: 1, maxLength: 200 });
const knowledge = defs.AdaptiveCanonicalExerciseKnowledge;
const { equipmentConfigurations, modalities } = knowledge.properties;
for (const field of [equipmentConfigurations, modalities]) Object.assign(field, { maxItems: 16, uniqueItems: true });
Object.assign(equipmentConfigurations.items, { minItems: 1, maxItems: 32, uniqueItems: true });
for (const id of [equipmentConfigurations.items.items, modalities.items]) Object.assign(id, { minLength: 1, maxLength: 200 });
knowledge.not = {
  required: ["equipmentConfigurations", "equipmentRequirements"],
  properties: { equipmentConfigurations: { minItems: 1 }, equipmentRequirements: { minItems: 1 } },
};
defs.AdaptivePlanningProblemRankingRef.properties.version.minimum = 1;
defs.AdaptiveScenariosRequest.properties.scenarios.minItems = 1;
defs.AdaptiveTraceGraph.properties.nodes.maxItems = 512;
defs.AdaptiveTraceGraph.properties.sources.maxItems = 128;
// These canonical operations share the adaptive type graph, but have their own
// execution envelopes. They are definitions, never adaptVolume alternatives.
for (const root of [
  "canonical.ProgramDefinitionValidationRequest",
  "canonical.ProgramDefinitionValidationResult",
  "canonical.ProgramInstantiationRequest",
  "programs.compiler.Saved",
  "programs.compiler.Prepare",
  "programs.compiler.Prepared",
  "canonical.ProgramInstantiationResult",
  "canonical.ProgramSnapshotRequest",
  "canonical.ProgramSnapshotResult",
  "canonical.ProgramResolutionRequest",
  "canonical.ProgramAdvancementRequest",
  "canonical.ProgramAcceptanceRequest",
  "programs.visit.Request",
  "programs.visit.Response",
  "canonical.ContextResolutionRequest",
  "canonical.ContextResolutionResult",
]) describe(root);
// Narrow structural bounds where the domain contract is stricter than the
// general wire collection limit. Output-only contribution rows use their own limit.
for (const [name, fields] of Object.entries({
  AdaptiveProgramsPlateausRequest: { lifts: 16 },
  AdaptiveProgramsPlateausLift: { observations: 32 },
  AdaptivePlateauReview: { findings: 16, options: 8 },
  AdaptiveResult: { plateau_rows: 32 },
  AdaptiveBoundsPolicy: { jumps: 16 },
  AdaptiveBoundsRequest: { exercises: 18 },
  AdaptiveBoundsExercise: { sets: 65 },
  AdaptiveBoundsReport: { diagnostics: 33 },
  AdaptiveProgressionPolicyTechnique: { segments: 8 },
  AdaptiveInputs: { exposures: 32 },
  AdaptivePrepareRequest: { exposures: 32 },
  AdaptiveExposure: { feedback: 16 },
  AdaptiveExposureRef: { feedback: 16 },
  AdaptiveObservationRequest: { observations: 512, targets: 128, prescribed: 256 },
  AdaptiveCapabilityRequest: { observations: 128 },
  AdaptiveTrainingHistorySnapshot: { workouts: 256 },
  AdaptiveTrainingExerciseCatalog: { exercises: 512 },
  AdaptiveScenariosRequest: { scenarios: 8 },
  AdaptiveScenariosComparison: { alternatives: 8, scenarios: 8 },
  AdaptiveScenariosDiff: { slots: 16, unmet: 16, before_credit: 128, after_credit: 128 },
  AdaptiveInventoryBarbell: { plates: 16 },
  AdaptiveInventoryEquipmentStack: { selections: 256 },
  AdaptiveComposeRequest: { load_equipment: 16, accepted: 128, slots: 16, durations: 64, priorities: 16, goal_managed_slots: 16 },
  AdaptivePlanningProblemSessionConstraints: { slot_exercises: 16 },
  AdaptiveAthleteProfileGoalSet: { requirements: 128, secondary: 128 },
  AdaptiveCanonicalGoalSet: { requirements: 128, secondary: 128 },
  AdaptiveAthleteProfileGoalSources: { requirements: 128 },
  AdaptiveCanonicalGoalSources: { requirements: 128 },
  AdaptiveProgramsGoalsIntent: { decisions: 16, configured_slots: 16, preserved_slots: 16 },
  AdaptiveCanonicalProgramDefinitionDocument: { blocks: 32 },
  AdaptiveCanonicalProgramBlockDefinition: { sessionRoles: 64, musclePriorities: 16 },
  AdaptiveCanonicalProgramSessionRoleDefinition: { items: 16, musclePriorities: 16 },
  AdaptiveCanonicalProgramItemOrdering: { beforeItemIds: 16, afterItemIds: 16 },
  AdaptiveCanonicalProgramAuthoring: { pools: 32, muscleTargets: 128 },
  AdaptiveCanonicalProgramNamedPool: { exerciseIds: 32 },
  AdaptiveCanonicalProgramExercisePool: { exerciseIds: 32, exerciseFamilyIds: 32 },
  AdaptiveCanonicalProgramSlotRequirements: {
    targetMuscleIds: 32, movementPatternIds: 32, exerciseFamilyIds: 32,
    requiredExerciseIds: 32, excludedExerciseIds: 32, requiredEquipmentIds: 32,
  },
  AdaptiveCanonicalProgramScheduleRotation: { roleIds: 366 },
  AdaptiveCanonicalProgramScheduleFixedWeekdays: { entries: 7 },
  AdaptiveCanonicalProgramScheduleExplicitDates: { entries: 366 },
  AdaptiveCanonicalProgramScheduleFrequencyTargeted: { roleIds: 366 },
  AdaptiveCanonicalProgramScheduleHybrid: { roleIds: 366, preferredWeekdays: 7 },
  AdaptiveProgramsCompilerPrepare: { durations: 64 },
  AdaptiveProgramsLibraryInstantiate: { available_equipment_ids: 64 },
  AdaptiveProgramsLibraryPrepare: { observations: 512 },
  AdaptiveProgramsVisitRequest: { observations: 512, lanes: 16 },
  AdaptiveProgramsLibrarySnapshot: { equipment_ids: 64, focus: 7 },
  AdaptiveProgramsDefinitionProgramDefinition: { blocks: 1 },
  AdaptiveProgramsDefinitionProgramBlockDefinition: { roles: 7 },
  AdaptiveProgramsDefinitionRole: { items: 4 },
  AdaptiveProgramsMesocyclePolicy: { steps: 64 },
  AdaptiveProgramsMesocycleTargets: { assignments: 64, volume_targets: 128 },
  AdaptiveProgramsDefinitionScheduleRotation: { role_ids: 366 },
  AdaptiveProgramsDefinitionScheduleFixedWeekdays: { entries: 366 },
  AdaptiveProgramsDefinitionScheduleExplicitDates: { entries: 366 },
  AdaptiveProgramsDefinitionScheduleFrequencyTargeted: { role_ids: 366 },
  AdaptiveProgramsDefinitionScheduleHybrid: { role_ids: 366, preferred_weekdays: 7 },
  AdaptiveVolumeState: { contributions: 32768, muscles: 128 },
  AdaptiveRecoveryLocalState: { factors: 66051 },
  AdaptiveRecoverySystemicState: { factors: 66051 },
})) {
  for (const [field, limit] of Object.entries(fields)) {
    const property = defs[name].properties[field];
    (property.anyOf?.[0] ?? property).maxItems = limit;
  }
}
defs.AdaptivePrimitivesDecimal.properties.scale.maximum = 18;
Object.assign(defs.AdaptivePrimitivesId.properties.bytes, { minLength: 1, maxLength: 200 });
for (const name of ["AdaptiveBoundsExercise", "AdaptiveBoundsJump"]) {
  defs[name].properties.exercise_id = defs.AdaptivePrimitivesId.properties.bytes;
}
const bounds = defs.AdaptiveBoundsPolicy.properties;
Object.assign(bounds.max_sets, { minimum: 1, maximum: 65 });
Object.assign(bounds.max_session_sets, { minimum: 1, maximum: 256 });
bounds.max_repetitions.minimum = 1;
defs.AdaptiveBoundsExercise.properties.sets.minItems = 1;
defs.AdaptiveBoundsRequest.properties.exercises.minItems = 1;
Object.assign(defs.AdaptivePrimitivesTimestamp.properties.bytes, { format: "date-time", maxLength: 64 });
defs.AdaptivePlanningProblemSessionConstraints.properties.short_session_minutes.anyOf[0].minimum = 1;
for (const [prefix, minutes, slot, exercise, minimum, maximum] of [
  ["AdaptiveAthleteProfile", "target_minutes", "slot_id", "exercise_id", "minimum_sets", "maximum_sets"],
  ["AdaptiveCanonical", "targetMinutes", "slotId", "exerciseId", "minimumSets", "maximumSets"],
]) {
  defs[prefix + "GoalSet"].properties[minutes].anyOf[0].minimum = 1;
  defs[prefix + "Goal"].properties.weight.anyOf[0].maximum = 1000;
  const fields = defs[prefix + "GoalRequirement"].properties;
  fields[slot] = defs.AdaptivePrimitivesId.properties.bytes;
  fields[exercise].anyOf[0] = defs.AdaptivePrimitivesId.properties.bytes;
  fields[minimum].minimum = 1;
  fields[maximum].anyOf[0].minimum = 1;
  fields.weight.minimum = 1;
}
defs.AdaptiveAthleteProfileGoalFamily.properties.custom = defs.AdaptivePrimitivesId.properties.bytes;
const observation = defs.AdaptiveAthleteProfileCapabilityObservation.properties;
observation.observed_at = defs.AdaptivePrimitivesTimestamp.properties.bytes;
observation.id = defs.AdaptivePrimitivesId.properties.bytes;
observation.exercise_id.anyOf[0] = observation.id;
for (const name of [
  "AdaptiveCanonicalContextResolutionRequest", "AdaptiveCanonicalContextResolutionResult",
  "AdaptiveCanonicalProgramDefinitionDocument", "AdaptiveCanonicalProgramDefinitionValidationRequest",
  "AdaptiveCanonicalProgramDefinitionValidationResult", "AdaptiveCanonicalProgramInstantiationRequest",
  "AdaptiveProgramsCompilerPrepare", "AdaptiveProgramsVisitRequest",
  "AdaptiveCanonicalProgramInstantiationResult", "AdaptiveCanonicalProgramSnapshotRequest",
  "AdaptiveCanonicalProgramSnapshotResult", "AdaptiveCanonicalProgramResolutionRequest",
  "AdaptiveCanonicalProgramAdvancementRequest", "AdaptiveCanonicalProgramAcceptanceRequest",
  "AdaptiveCanonicalProgramInstanceDocument", "AdaptiveCanonicalProgramPlanningState",
  "AdaptiveCanonicalProgramOccurrenceRecord", "AdaptiveCanonicalProgramStateProposalDocument",
  "AdaptiveCanonicalPlannedSessionIntentDocument",
]) defs[name].properties.schemaVersion = { const: 1 };
const budget = defs.AdaptiveCanonicalProgramAdaptiveBudget.properties;
for (const field of [budget.minimumSets, budget.maximumSets]) Object.assign(field, { minimum: 1, maximum: 64 });
budget.minutesPerSet.minimum = 1;
const authoring = defs.AdaptiveCanonicalProgramAuthoring.properties;
authoring.policyVersion = { const: 1 };
authoring.catalogVersion.minimum = 1;
authoring.catalogId = defs.AdaptivePrimitivesId.properties.bytes;
defs.AdaptiveCanonicalProgramBlockDefinition.properties.microcycleCount.minimum = 1;
defs.AdaptiveCanonicalProgramMuscleTarget.properties.desiredExposures.minimum = 1;
Object.assign(defs.AdaptiveCanonicalProgramDeload.properties.setCeiling, { minimum: 1, maximum: 32 });
defs.AdaptiveCanonicalProgramDeload.properties.targetRir.anyOf[0].maximum = 10;
defs.AdaptiveConfig.properties.version = { const: 1 };
defs.AdaptiveProgramsMesocycleProvenance.properties.version = { const: 1 };
defs.AdaptiveProgramsMesocyclePolicy.properties.version = { const: 1 };
for (const name of [
  "AdaptiveProgramsDefinitionProgramDefinition",
  "AdaptiveProgramsLifecycleProgramInstance",
  "AdaptiveProgramsLifecycleProgramState",
]) defs[name].properties.schema_version = { const: 1 };
for (const [name, field] of [
  ["AdaptiveCanonicalProgramDefinitionDocument", "blocks"],
  ["AdaptiveCanonicalProgramBlockDefinition", "sessionRoles"],
  ["AdaptiveCanonicalProgramNamedPool", "exerciseIds"],
  ["AdaptiveProgramsDefinitionProgramDefinition", "blocks"],
  ["AdaptiveProgramsDefinitionProgramBlockDefinition", "roles"],
  ["AdaptiveProgramsDefinitionRole", "items"],
  ["AdaptiveProgramsMesocyclePolicy", "steps"],
]) defs[name].properties[field].minItems = 1;
// Classic schedules may intentionally have empty roles. Authored sessions
// still require at least one item, including when nested in a saved run.
Object.assign(defs.AdaptiveCanonicalProgramDefinitionDocument, {
  if: { properties: { strategy: { properties: { id: { const: "caudex.fixed-session" } } } } },
  else: { properties: { blocks: { items: { properties: {
    sessionRoles: { items: { properties: { items: { minItems: 1 } } } },
  } } } } },
});
for (const { properties } of [defs.AdaptiveCapabilityRequest, defs.AdaptiveCapabilityEstimate]) {
  Object.assign(properties.target_reps, { minimum: 1, maximum: 12 });
  properties.target_rir.maximum = 4;
}
Object.assign(defs.AdaptiveCapabilityTransfer.properties.percent, { minimum: 1, maximum: 200 });
const schema = {
  $schema: "https://json-schema.org/draft/2020-12/schema",
  $id: "https://caudex.dev/schemas/adaptation/v1/adaptation.schema.json",
  oneOf, $defs: defs,
};
writeFileSync("schemas/adaptation/v1/adaptation.schema.json", JSON.stringify(schema, null, 2) + "\n");
writeFileSync("packages/npm/workout-engine/types/adaptation.d.ts",
  "// Generated by tools/dev/generate-adaptation.mjs.\n" + declarations.join("\n\n") + "\n");
