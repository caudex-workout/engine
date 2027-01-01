import {
  catalog,
  type ContentManifest,
  type ContentResource,
  resolveContent,
  validateContentManifest,
  equipmentSatisfied,
  fingerprint,
  mergeCatalog,
  project,
  projectCapabilities,
  projectKnowledge,
  records,
  search,
  supportsProgressionCapability,
  version,
} from "../packages/exercise-catalog/src/index.ts";

if (records.length !== 873 || catalog.recordCount !== records.length) throw new Error("catalog record count changed unexpectedly");
if (fingerprint !== "1489c44273ece313784ef6322a9953bc695d368ef0415743ab988396cb195c8c") throw new Error("catalog fingerprint mismatch");
if (version !== "2026.08.10.2" || catalog.baseVersion !== "b0eed061e1c832b3ed815fbaa4b45b3cdc14df49" || catalog.mediaIncluded !== false) throw new Error("catalog provenance or media policy mismatch");
const [record] = search({ text: "alternate incline dumbbell curl", limit: 1 });
if (!record || record.upstreamId !== "Alternate_Incline_Dumbbell_Curl") throw new Error("catalog text search failed");
if ("images" in record || JSON.stringify(record).includes(".jpg")) throw new Error("catalog record exposed excluded media");
for (const source of records) {
  const contributions = project(source).muscleContributions;
  if (new Set(contributions.map(c => c.muscleId)).size !== contributions.length ||
      source.primaryMuscles.some(primary => !contributions.some(c => c.role === "primary" && c.muscleId === primary.normalizedId))) {
    throw new Error("catalog projection lost primary role or duplicated muscle credit for " + source.id);
  }
}
const projected = project(record);
if (projected.id !== record.id || projected.muscleContributions.length === 0) throw new Error("canonical projection failed");
if (record.equipment?.normalizedId !== "caudex.equipment:dumbbell" || !record.primaryMuscles.every((muscle) => muscle.normalizedId.startsWith("caudex.muscle:"))) throw new Error("catalog taxonomy mapping failed");
const [incline] = search({ familyId: "horizontal-press", loadingMode: "external_load", trackingMetric: "load", limit: 1 });
if (!incline || !projectKnowledge(incline)?.evidence.some((evidence) => evidence.authority === "caudex_curated" && evidence.version === catalog.enrichmentVersion) || !projectCapabilities(incline)?.progressionCapabilities.repetitions) throw new Error("catalog knowledge projection failed");
const customPress = {
  ...incline, id: "custom:press",
  knowledge: {
    ...incline.knowledge!, equipmentRequirements: [], modalities: ["strength", "power"],
    equipmentConfigurations: [["bar", "bench"], ["db", "support"]],
  },
};
const variant = { ...customPress, knowledge: {
  ...customPress.knowledge, progressionCapabilities: { externalLoad: true, duration: false },
} };
const unknown = { ...variant, knowledge: null, equipment: null };
if (!supportsProgressionCapability(variant, "externalLoad") ||
    supportsProgressionCapability(variant, "duration") ||
    supportsProgressionCapability(variant, "distance") ||
    supportsProgressionCapability(unknown, "externalLoad") ||
    search({ availableEquipmentIds: ["bar"] }, [unknown]).length) {
  throw new Error("inventory and capability searches require explicit facts");
}
for (const [availableEquipmentIds, expected] of [
  [["bar", "bench"], 1], [["db", "support"], 1], [["bar"], 0], [["bar", "support"], 0],
] as const) {
  const results = search({ availableEquipmentIds, modality: "power" }, [customPress]);
  if (results.length !== expected) throw new Error("inventory search did not require a complete configuration");
}
if (search({ modality: "power", limit: 0 }, [customPress]).length) throw new Error("search exceeded its limit");
if (search({ availableEquipmentIds: ["db", "support", "bench"], equipmentId: "bench" }, [customPress]).length) {
  throw new Error("equipment facet and inventory matched different setups");
}
if (project(customPress).knowledge?.modalities?.length !== 2 || search({ modality: "endurance" }, [customPress]).length) {
  throw new Error("custom modalities lost in search or projection");
}
const optional = { equipmentId: "pad", requirement: "optional" } as const;
const choices = ["bar", "db"].map(equipmentId => ({ equipmentId, requirement: "one_of" as const, alternativeGroup: "load" }));
const grouped = { knowledge: { equipmentRequirements: [optional, { equipmentId: "bench" }, ...choices] } };
if (equipmentSatisfied(grouped, new Set(["bench"])) || !equipmentSatisfied(grouped, new Set(["db", "bench"])) ||
    equipmentSatisfied({}, new Set()) || !equipmentSatisfied({ knowledge: { equipmentRequirements: [optional] } }, new Set()) ||
    equipmentSatisfied({ equipmentIds: ["bar"], knowledge: { equipmentRequirements: [optional] } }, new Set())) {
  throw new Error("legacy, optional or grouped requirements lost in availability filtering");
}
if (!search({ relatedExerciseId: "free-exercise-db:Dumbbell_Bench_Press", relationshipKind: "substitute", limit: 1 }).length) throw new Error("catalog relationship search failed");
if (records.some((candidate, index) => index > 0 && records[index - 1]!.id.localeCompare(candidate.id, "en") > 0)) throw new Error("catalog output ordering is unstable");
const replacement = { ...record, name: "Host replacement", source: { ...record.source, dataset: "host" } };
const merged = mergeCatalog([replacement]);
if (merged.find((candidate) => candidate.id === record.id)?.name !== "Host replacement") throw new Error("host override did not replace by stable ID");
try {
  mergeCatalog([replacement, replacement]);
  throw new Error("duplicate host overrides were accepted");
} catch (error) {
  if (!(error instanceof Error) || !error.message.includes("Duplicate catalog override ID")) throw error;
}
const cue: ContentResource = {
  exerciseId: record.id, resourceId: "host:curl", version: "1", locale: "und", kind: "cues",
  source: "Host", license: "MIT", attribution: "Équipe technique",
};
const customId = "host:custom-curl";
const manifest: ContentManifest = {
  schemaVersion: 1,
  resources: [
    cue,
    { ...cue, locale: "fr", resourceId: "host:curl-fr" },
    { ...cue, locale: "fr-CA", resourceId: "host:curl-ca" },
    { ...cue, exerciseId: customId, resourceId: "host:variant" },
    { ...cue, exerciseId: customId, resourceId: "host:variant-fr", locale: "fr" },
  ],
};
const restored: unknown = JSON.parse(JSON.stringify(manifest));
validateContentManifest(restored);
if (JSON.stringify(restored) !== JSON.stringify(manifest)) throw new Error("content round trip failed");
if (resolveContent(restored, record.id, "cues", "FR-ca")?.resourceId !== "host:curl-ca" ||
    resolveContent(restored, record.id, "cues", "fr-Latn-FR")?.resourceId !== "host:curl-fr" ||
    resolveContent(restored, record.id, "cues", "de")?.resourceId !== cue.resourceId ||
    resolveContent(restored, customId, "cues", "fr-FR")?.resourceId !== "host:variant-fr" ||
    resolveContent(restored, customId, "cues", "de")?.resourceId !== "host:variant" ||
    resolveContent(restored, customId, "video", "fr") !== undefined ||
    resolveContent(restored, "unknown", "cues", "fr") !== undefined) {
  throw new Error("exercise content resolution failed");
}

function expectInvalid(action: () => void) {
  try {
    action();
  } catch (error) {
    if (error instanceof TypeError) return;
    throw error;
  }
  throw new Error("accepted malformed exercise content");
}

for (const invalid of [
  { schemaVersion: 2, resources: [] },
  { ...manifest, extra: true },
  { ...manifest, resources: [cue, { ...cue, locale: "UND", resourceId: "other" }] },
  { ...manifest, resources: [cue, { ...cue, version: "2", exerciseId: customId }] },
]) expectInvalid(() => validateContentManifest(invalid));

for (const patch of [
  { exerciseId: "" }, { resourceId: " bad" }, { version: "1 " }, { locale: "fr--CA" },
  { kind: "film" }, { source: null }, { attribution: "\ud800" }, { license: "a\nb" }, { extra: 1 },
]) expectInvalid(() => validateContentManifest({ ...manifest, resources: [{ ...cue, ...patch }] }));
expectInvalid(() => resolveContent(restored, record.id, "cues", "fr_CA"));
expectInvalid(() => resolveContent({ ...manifest, resources: [cue, cue] }, customId, "video", "en"));

const opaqueId = " host:\u0000curl ";
const opaqueManifest = { ...manifest, resources: [{ ...cue, exerciseId: opaqueId }] };
if (!resolveContent(opaqueManifest, opaqueId, "cues", "und") ||
    resolveContent(opaqueManifest, opaqueId.trim(), "cues", "und")) {
  throw new Error("host exercise ID was normalized");
}
expectInvalid(() => resolveContent(restored, "x".repeat(201), "cues", "en"));
for (const delta of [-1, 0, 1]) {
  const check = (resources: ContentResource[]) => {
    const validate = () => validateContentManifest({ schemaVersion: 1, resources });
    if (delta > 0) expectInvalid(validate);
    else validate();
  };
  check(Array.from({ length: 256 + delta }, (_, i) => ({ ...cue, exerciseId: String(i) })));
  check([{ ...cue, exerciseId: "é" + "a".repeat(198 + delta) }]);
  check([{ ...cue, resourceId: "é" + "a".repeat(126 + delta) }]);
  check([{ ...cue, attribution: "é" + "a".repeat(510 + delta) }]);
  check([{ ...cue, locale: "en-abcdefgh-abcdefgh-abcdefgh-" + "a".repeat(5 + delta) }]);
}
if (JSON.stringify(project(record)) !== JSON.stringify(projected)) {
  throw new Error("content changed the programming projection");
}
console.log(`caudex exercise catalog runtime passed: ${records.length} records, ${fingerprint}`);
