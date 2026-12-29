import generated from "../../../catalog/generated/catalog.json" with { type: "json" };

export interface TaxonomyRef { sourceValue: string; sourceId: string; normalizedId: string }
export interface CatalogSourceProvenance { dataset: string; upstreamRepository: string; upstreamCommit: string; upstreamId: string; license: string }
export type KnowledgeAuthority = "source_provided" | "caudex_curated" | "mechanically_derived" | "host_provided" | "unknown";
export type KnowledgeConfidence = "low" | "moderate" | "high" | "unknown";
export interface KnowledgeEvidence { authority: KnowledgeAuthority; sourceId?: string | null; version?: string | null; confidence: KnowledgeConfidence }
export interface EquipmentRequirement { equipmentId: string; requirement: "required" | "optional" | "one_of"; role: "load_bearing" | "support" | "setup" | "other"; alternativeGroup?: string | null }
export interface TrackingDimension { metricCode: string; requirement: "required" | "optional"; scope: "total" | "per_side" | "per_hand" | "left_right_independent" }
export interface ProgressionCapabilities { externalLoad?: boolean | null; repetitions?: boolean | null; percentageOneRepMax?: boolean | null; effortTarget?: boolean | null; amrap?: boolean | null; failureTraining?: boolean | null; duration?: boolean | null; distance?: boolean | null; assistanceReduction?: boolean | null }
export interface ExerciseRelationships { variantOf?: string | null; variantIds: readonly string[]; substituteIds: readonly string[]; similarExerciseIds: readonly string[]; sharedProgressionStateIds: readonly string[] }
export interface ExerciseKnowledge {
  schemaVersion: 1;
  familyId?: string | null;
  variantDimensions: ReadonlyArray<{ dimension: string; value: string }>;
  movementPatterns: readonly string[];
  structuralType?: "compound" | "isolation" | "isometric" | "locomotor" | "conditioning" | "mobility" | "other" | null;
  laterality?: "bilateral" | "unilateral" | "alternating" | "independent_bilateral" | "not_applicable" | "unknown" | null;
  repetitionSemantics?: "total" | "per_side" | "alternating_total" | "left_right_independent" | "not_applicable" | "unknown" | null;
  equipmentConfigurations?: readonly (readonly string[])[];
  modalities?: readonly string[];
  equipmentRequirements: readonly EquipmentRequirement[];
  trackingDimensions: readonly TrackingDimension[];
  loadingMode?: "external_load" | "bodyweight" | "bodyweight_plus_load" | "assisted_bodyweight" | "repetitions_only" | "duration" | "distance" | "load_duration" | "distance_duration" | "machine_load" | "other" | null;
  progressionCapabilities: ProgressionCapabilities;
  restrictionTags: readonly string[];
  relationships: ExerciseRelationships;
  skillLevel?: "beginner_friendly" | "intermediate" | "advanced_technical" | "highly_technical" | "unknown" | null;
  stabilityDemand?: "externally_stabilized" | "supported" | "free" | "highly_unstable" | "unknown" | null;
  setupBurden?: "trivial" | "low" | "moderate" | "high" | "unknown" | null;
  fatigue: Partial<Record<"localMuscular" | "axial" | "systemic" | "grip" | "cardiorespiratory" | "technical", "low" | "moderate" | "high" | "unknown" | null>>;
  evidence: readonly KnowledgeEvidence[];
}
export interface ExerciseCatalogRecord {
  id: string; upstreamId: string; name: string; aliases: readonly string[];
  force: string | null; difficulty: string | null; mechanic: string | null;
  equipment: TaxonomyRef | null; primaryMuscles: readonly TaxonomyRef[]; secondaryMuscles: readonly TaxonomyRef[];
  instructions: readonly string[]; category: string | null; movementPatterns: readonly string[];
  knowledge: ExerciseKnowledge | null; source: CatalogSourceProvenance;
}
export interface ExerciseProjection {
  id: string; name: string; aliases: string[]; equipmentIds: string[]; movementTags: string[]; unilateral?: boolean;
  muscleContributions: Array<{ muscleId: string; role: "primary" | "secondary" }>;
  knowledge?: ExerciseKnowledge;
}
export interface CapabilityProjection { knowledge: ExerciseKnowledge; trackingDimensions: readonly TrackingDimension[]; progressionCapabilities: ProgressionCapabilities }
export interface CuratedRelationship { kind: "variant" | "substitute" | "similar" | "shared_progression_state"; exerciseId: string }
export interface CatalogDocument {
  schemaVersion: 2; catalogId: string; version: string; fingerprint: string; baseVersion: string; baseFingerprint: string;
  enrichmentVersion: string; enrichmentFingerprint: string; enrichmentRecordCount: number; recordCount: number; mediaIncluded: false;
  records: readonly ExerciseCatalogRecord[];
}
export interface SearchQuery {
  text?: string; equipmentId?: string; availableEquipmentIds?: readonly string[]; modality?: string; muscleId?: string; difficulty?: string; category?: string; force?: string; mechanic?: string;
  movementPattern?: string; familyId?: string; loadingMode?: NonNullable<ExerciseKnowledge["loadingMode"]>;
  structuralType?: NonNullable<ExerciseKnowledge["structuralType"]>; trackingMetric?: string;
  progressionCapability?: keyof ProgressionCapabilities; relationshipKind?: CuratedRelationship["kind"]; relatedExerciseId?: string; limit?: number;
}

export const catalog = generated as unknown as CatalogDocument;
export const records = catalog.records;
export const version = catalog.version;
export const fingerprint = catalog.fingerprint;

export interface EquipmentProjection {
  equipmentIds?: readonly string[];
  knowledge?: {
    equipmentConfigurations?: readonly (readonly string[])[];
    equipmentRequirements?: ReadonlyArray<{
      equipmentId: string;
      requirement?: EquipmentRequirement["requirement"];
      alternativeGroup?: string | null;
    }>;
  } | null;
}

/** Availability for validated catalog projections. Unknown equipment stays out of suggestions. */
export function equipmentSatisfied(
  item: EquipmentProjection, available: ReadonlySet<string>, normalize: (id: string) => string = id => id,
  requiredId?: string,
): boolean {
  const has = (id: string) => available.has(normalize(id));
  if (requiredId && !available.has(requiredId)) return false;
  const matches = (id: string) => normalize(id) === requiredId;
  const complete = (setup: readonly string[]) => setup.length > 0 && setup.every(has) && (!requiredId || setup.some(matches));
  const setups = item.knowledge?.equipmentConfigurations;
  const requirements = item.knowledge?.equipmentRequirements ?? [];
  if (setups?.length) return setups.length <= 16 && !requirements.length && setups.some(setup => setup.length <= 32 && complete(setup));
  let binding = false;
  let matched = !requiredId;
  const groups = new Map<string, boolean>();
  for (const rule of requirements) {
    if (rule.requirement === "optional") continue;
    binding = true;
    if (matches(rule.equipmentId)) matched = true;
    if (rule.requirement === "one_of") {
      const group = rule.alternativeGroup;
      if (!group) return false;
      groups.set(group, groups.get(group) || has(rule.equipmentId));
    } else if (!has(rule.equipmentId)) return false;
  }
  if (binding) return matched && ![...groups.values()].includes(false);
  return item.equipmentIds?.length ? complete(item.equipmentIds) : !requiredId && requirements.length > 0;
}

export function search(query: SearchQuery = {}, source: readonly ExerciseCatalogRecord[] = records): ExerciseCatalogRecord[] {
  const limit = query.limit ?? 50;
  if (!Number.isInteger(limit) || limit < 0 || limit > 256) throw new RangeError("Catalog search limit must be an integer from 0 through 256.");
  if (limit === 0) return [];
  const text = query.text?.toLocaleLowerCase("en-US") ?? "";
  const output: ExerciseCatalogRecord[] = [];
  const available = query.availableEquipmentIds && new Set(query.availableEquipmentIds);
  const equipmentId = query.equipmentId;
  for (const record of source) {
    if (text && ![record.id, record.name, ...record.aliases].some((value) => value.toLocaleLowerCase("en-US").includes(text))) continue;
    if (!available && equipmentId && record.equipment?.normalizedId !== equipmentId &&
        !record.knowledge?.equipmentRequirements?.some(rule => rule.equipmentId === equipmentId) &&
        !record.knowledge?.equipmentConfigurations?.some(setup => setup.includes(equipmentId))) continue;
    if (available && !equipmentSatisfied({
      equipmentIds: record.equipment ? [record.equipment.normalizedId] : [], knowledge: record.knowledge,
    }, available, undefined, equipmentId)) continue;
    if (query.modality && !(record.knowledge?.modalities?.length
      ? record.knowledge.modalities.includes(query.modality) : record.category === query.modality)) continue;
    if (query.muscleId && ![...record.primaryMuscles, ...record.secondaryMuscles].some((value) => value.normalizedId === query.muscleId)) continue;
    if (query.difficulty && record.difficulty !== query.difficulty) continue;
    if (query.category && record.category !== query.category) continue;
    if (query.force && record.force !== query.force) continue;
    if (query.mechanic && record.mechanic !== query.mechanic) continue;
    if (query.movementPattern && !record.movementPatterns.includes(query.movementPattern)) continue;
    const knowledge = record.knowledge;
    if ((query.familyId || query.loadingMode || query.structuralType || query.trackingMetric || query.progressionCapability || query.relationshipKind || query.relatedExerciseId) && !knowledge) continue;
    if (query.familyId && knowledge?.familyId !== query.familyId) continue;
    if (query.loadingMode && knowledge?.loadingMode !== query.loadingMode) continue;
    if (query.structuralType && knowledge?.structuralType !== query.structuralType) continue;
    if (query.trackingMetric && !knowledge?.trackingDimensions.some((dimension) => dimension.metricCode === query.trackingMetric)) continue;
    if (query.progressionCapability && !supportsProgressionCapability(record, query.progressionCapability)) continue;
    if ((query.relationshipKind || query.relatedExerciseId) && !relationships(record, query).length) continue;
    output.push(record);
    if (output.length === limit) break;
  }
  return output;
}

export function project(record: ExerciseCatalogRecord): ExerciseProjection {
  const knowledge = projectKnowledge(record);
  // Some upstream records repeat a primary muscle in the secondary list.
  const muscleContributions: ExerciseProjection["muscleContributions"] = [];
  const seen = new Set<string>();
  for (const role of ["primary", "secondary"] as const) {
    for (const { normalizedId: muscleId } of record[`${role}Muscles`]) {
      if (seen.has(muscleId)) continue;
      seen.add(muscleId);
      muscleContributions.push({ muscleId, role });
    }
  }
  const unilateral = knowledge?.laterality === "unilateral" ? true : knowledge?.laterality === "bilateral" ? false : undefined;
  return {
    id: record.id, name: record.name, aliases: [...record.aliases], equipmentIds: record.equipment ? [record.equipment.normalizedId] : [],
    movementTags: [...record.movementPatterns], ...(unilateral === undefined ? {} : { unilateral }),
    muscleContributions,
    ...(knowledge ? { knowledge } : {}),
  };
}

/** Returns the fully typed canonical exercise-knowledge projection, if curated. */
export function projectKnowledge(record: ExerciseCatalogRecord): ExerciseKnowledge | undefined { return record.knowledge ?? undefined; }

export function projectCapabilities(record: ExerciseCatalogRecord): CapabilityProjection | undefined {
  const knowledge = projectKnowledge(record);
  return knowledge ? { knowledge, trackingDimensions: knowledge.trackingDimensions, progressionCapabilities: knowledge.progressionCapabilities } : undefined;
}

export function supportsProgressionCapability(record: ExerciseCatalogRecord, capability: keyof ProgressionCapabilities): boolean {
  return record.knowledge?.progressionCapabilities[capability] === true;
}

/** Returns curated relationships while keeping substitutes distinct from progression-state sharing. */
export function relationships(record: ExerciseCatalogRecord, query: Pick<SearchQuery, "relationshipKind" | "relatedExerciseId"> = {}): CuratedRelationship[] {
  const relation = record.knowledge?.relationships;
  if (!relation) return [];
  const output: CuratedRelationship[] = [
    ...(relation.variantOf ? [{ kind: "variant" as const, exerciseId: relation.variantOf }] : []),
    ...relation.variantIds.map((exerciseId) => ({ kind: "variant" as const, exerciseId })),
    ...relation.substituteIds.map((exerciseId) => ({ kind: "substitute" as const, exerciseId })),
    ...relation.similarExerciseIds.map((exerciseId) => ({ kind: "similar" as const, exerciseId })),
    ...relation.sharedProgressionStateIds.map((exerciseId) => ({ kind: "shared_progression_state" as const, exerciseId })),
  ];
  return output.filter((item) => (!query.relationshipKind || item.kind === query.relationshipKind) && (!query.relatedExerciseId || item.exerciseId === query.relatedExerciseId));
}

export function mergeCatalog(overrides: readonly ExerciseCatalogRecord[]): ExerciseCatalogRecord[] {
  const byId = new Map(records.map((record) => [record.id, record]));
  const seen = new Set<string>();
  for (const record of overrides) {
    if (seen.has(record.id)) throw new Error(`Duplicate catalog override ID: ${record.id}`);
    seen.add(record.id);
    byId.set(record.id, record);
  }
  return [...byId.values()].sort((left, right) => left.id.localeCompare(right.id, "en"));
}

const contentKinds = ["instructions", "cues", "video", "image", "muscle_diagram", "education"] as const;
export type ContentKind = typeof contentKinds[number];
export interface ContentResource {
  exerciseId: string;
  resourceId: string;
  version: string;
  locale: string;
  kind: ContentKind;
  source: string;
  license: string;
  attribution: string;
}
export interface ContentManifest {
  schemaVersion: 1;
  resources: readonly ContentResource[];
}

const maxResources = 256;
const maxExerciseIdBytes = 200;
const maxIdentifierBytes = 128;
const maxMetadataBytes = 512;
const maxLocaleBytes = 35;
const utf8 = new TextEncoder();

function validUtf8(value: unknown, maxBytes: number): value is string {
  return typeof value === "string" && value.length > 0 && value.length <= maxBytes &&
    !/[\ud800-\udfff]/u.test(value) && utf8.encode(value).length <= maxBytes;
}

function validText(value: unknown, maxBytes: number): value is string {
  return validUtf8(value, maxBytes) && !/^ | $|[\x00-\x1f\x7f]/.test(value);
}

function validLocale(value: unknown): value is string {
  return typeof value === "string" && value.length <= maxLocaleBytes &&
    /^[a-zA-Z]{2,8}(-[a-zA-Z0-9]{1,8})*$/.test(value);
}

function hasFields(value: unknown, fields: readonly string[]): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value) &&
    Object.keys(value).length === fields.length && fields.every((key) => Object.hasOwn(value, key));
}

const resourceFields = [
  "exerciseId", "resourceId", "version", "locale", "kind", "source", "license", "attribution",
];

/** Validates decoded JSON independently of the host's programming snapshot. */
export function validateContentManifest(value: unknown): asserts value is ContentManifest {
  if (!hasFields(value, ["schemaVersion", "resources"]) || value.schemaVersion !== 1 ||
      !Array.isArray(value.resources) || value.resources.length > maxResources) {
    throw new TypeError("Invalid exercise content manifest.");
  }
  const versions = new Map<string, string>();
  const mappings = new Set<string>();
  for (const resource of value.resources) {
    if (!hasFields(resource, resourceFields) ||
        !validUtf8(resource.exerciseId, maxExerciseIdBytes) ||
        !validText(resource.resourceId, maxIdentifierBytes) ||
        !validText(resource.version, maxIdentifierBytes) ||
        !validLocale(resource.locale) || !contentKinds.includes(resource.kind as ContentKind) ||
        !validText(resource.source, maxMetadataBytes) ||
        !validText(resource.license, maxMetadataBytes) ||
        !validText(resource.attribution, maxMetadataBytes)) {
      throw new TypeError("Invalid exercise content reference.");
    }
    const previous = versions.get(resource.resourceId);
    if (previous !== undefined && previous !== resource.version) {
      throw new TypeError("Conflicting exercise content versions.");
    }
    versions.set(resource.resourceId, resource.version);
    const key = JSON.stringify([resource.exerciseId, resource.kind, resource.locale.toLowerCase()]);
    if (mappings.has(key)) throw new TypeError("Ambiguous exercise content mapping.");
    mappings.add(key);
  }
}

/** Returns a borrowed reference, trying parent locales and finally und. */
export function resolveContent(
  manifest: ContentManifest, exerciseId: string, kind: ContentKind, locale: string,
): ContentResource | undefined {
  validateContentManifest(manifest);
  if (!validUtf8(exerciseId, maxExerciseIdBytes) || !contentKinds.includes(kind) || !validLocale(locale)) {
    throw new TypeError("Invalid exercise content query.");
  }
  let candidate = locale.toLowerCase();
  while (true) {
    const match = manifest.resources.find((resource) =>
      resource.exerciseId === exerciseId && resource.kind === kind &&
      resource.locale.toLowerCase() === candidate);
    if (match || candidate === "und") return match;
    const separator = candidate.lastIndexOf("-");
    candidate = separator < 0 ? "und" : candidate.slice(0, separator);
  }
}
