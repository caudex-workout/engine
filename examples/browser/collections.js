import { kg, lb } from "@caudex-workout/engine";

export const equipmentChoices = {
  barbell: "Barbell", dumbbell: "Dumbbell", cable: "Cable", machine: "Machine",
  kettlebell: "Kettlebell", "ez-curl-bar": "EZ curl bar", "medicine-ball": "Medicine ball",
  bodyweight: "Bodyweight", bands: "Resistance bands", "pull-up-bar": "Pull-up bar",
  "flat-bench": "Flat bench", "adjustable-bench": "Adjustable bench", "squat-rack": "Squat rack",
  "air-bike": "Air bike", platform: "Platform", "foam-roller": "Foam roller",
  "stability-ball": "Stability ball", other: "Other",
};
export const loadable = ["barbell", "dumbbell", "cable", "machine", "kettlebell", "ez-curl-bar", "medicine-ball"];
const home = ["barbell", "dumbbell", "bodyweight", "flat-bench", "adjustable-bench"];

export function increment(value, unit) {
  const step = unit === "kg" ? kg(value) : lb(value);
  if (Number(step.amount) < 0.0001) throw new Error("Enter a positive increment of at least 0.0001 or leave it blank.");
  return step;
}

const maxCollections = 64;
const presets = [
  { id: "full", name: "Full gym", available: Object.keys(equipmentChoices) },
  { id: "home", name: "Home gym", available: home },
].map(item => Object.freeze({ ...item, builtin: true, available: Object.freeze(item.available),
  increments: Object.freeze({}), limits: Object.freeze({}) }));

// Old journals retain their exact inventory until the first explicit collection change.
function custom(athlete) {
  if (athlete.collections) return athlete.collections;
  if (!athlete.inventory) return [];
  const { available, increments, limits } = athlete.inventory;
  return [{ id: "legacy", name: "My equipment", available, increments, limits }];
}

export function collections(athlete) {
  return [...presets, ...custom(athlete)];
}

export function usualCollection(athlete) {
  const id = athlete.usualCollectionId ?? (athlete.config?.equipment === "home" ? "home" : "full");
  if (athlete.inventory) return custom(athlete)[0];
  return collections(athlete).find(item => item.id === id);
}

export function activeCollection(athlete) {
  if (!athlete.temporaryCollectionId) return usualCollection(athlete);
  return collections(athlete).find(item => item.id === athlete.temporaryCollectionId);
}

const record = value => value !== null && typeof value === "object" && !Array.isArray(value);

function validMass(value) {
  return record(value) && ["kg", "lb"].includes(value.unit) &&
    typeof value.amount === "string" && value.amount.length <= 38 &&
    increment(value.amount, value.unit).amount === value.amount;
}

export function validInventory({ available, increments, limits = {} }) {
  if (!Array.isArray(available) || available.length > Object.keys(equipmentChoices).length ||
      !available.includes("bodyweight") || new Set(available).size !== available.length ||
      !available.every(id => typeof id === "string" && Object.hasOwn(equipmentChoices, id)) ||
      !record(increments) || !record(limits)) return false;
  try {
    if (!Object.entries(increments).every(([id, step]) => loadable.includes(id) && validMass(step))) return false;
    return Object.entries(limits).every(([id, bounds]) => {
      if (!loadable.includes(id) || !record(bounds) || !Object.keys(bounds).length ||
          !Object.entries(bounds).every(([key, value]) => ["min", "max"].includes(key) && validMass(value))) return false;
      const { min, max } = bounds;
      const kgValue = value => Number(value.amount) * (value.unit === "kg" ? 1 : 0.45359237);
      return !max || (min ? kgValue(min) <= kgValue(max) :
        !increments[id] || kgValue(increments[id]) <= kgValue(max));
    });
  } catch { return false; }
}

export function validateCollections(athlete) {
  if (athlete.collections === undefined) {
    return athlete.usualCollectionId === undefined && athlete.temporaryCollectionId === undefined &&
      (athlete.inventory === undefined || (record(athlete.inventory) && validInventory(athlete.inventory)));
  }
  if (athlete.inventory !== undefined || !Array.isArray(athlete.collections) ||
      athlete.collections.length > maxCollections) return false;
  const ids = new Set(presets.map(item => item.id));
  const names = new Set(presets.map(item => item.name.toLowerCase()));
  for (const item of athlete.collections) {
    if (!record(item) || item.builtin !== undefined || typeof item.id !== "string" ||
        !/^[A-Za-z0-9][A-Za-z0-9-]{0,63}$/.test(item.id) || ids.has(item.id) ||
        typeof item.name !== "string" || !item.name || item.name.length > 60 ||
        item.name !== item.name.trim() || names.has(item.name.toLowerCase()) ||
        !validInventory(item)) return false;
    ids.add(item.id);
    names.add(item.name.toLowerCase());
  }
  return ids.has(athlete.usualCollectionId) && (athlete.temporaryCollectionId === undefined ||
    (ids.has(athlete.temporaryCollectionId) && athlete.temporaryCollectionId !== athlete.usualCollectionId));
}

function migrate(athlete) {
  if (athlete.collections) return;
  athlete.usualCollectionId = usualCollection(athlete).id;
  athlete.collections = custom(athlete);
  delete athlete.inventory;
}

export function selectCollection(athlete, id, usual = false) {
  const selected = collections(athlete).find(item => item.id === id);
  if (!selected) throw new Error("Choose an existing equipment collection.");
  migrate(athlete);
  if (usual) {
    athlete.usualCollectionId = id;
    if (selected.builtin) athlete.config.equipment = id;
  }
  if (id === athlete.usualCollectionId) delete athlete.temporaryCollectionId;
  else athlete.temporaryCollectionId = id;
}

export function saveCollection(athlete, { id, name, available, increments, limits = {} }) {
  const items = custom(athlete);
  const index = items.findIndex(item => item.id === id);
  if (id !== undefined && index < 0) throw new Error("Duplicate this preset before editing.");
  if (index < 0 && items.length >= maxCollections) throw new Error("You can keep up to 64 custom collections.");
  name = name.trim();
  if (!name || name.length > 60) throw new Error("Enter a collection name of 1–60 characters.");
  if (collections(athlete).some(item => item.id !== id && item.name.toLowerCase() === name.toLowerCase())) {
    throw new Error("Choose a different collection name.");
  }
  const saved = structuredClone({ id: id ?? crypto.randomUUID(), name, available, increments, limits });
  if (!validInventory(saved)) throw new Error("Check equipment, increments and load ranges. The maximum must allow at least one load.");
  migrate(athlete);
  if (index < 0) athlete.collections.push(saved);
  else athlete.collections[index] = saved;
  return saved;
}

export function deleteCollection(athlete, id) {
  if (!custom(athlete).some(item => item.id === id)) throw new Error("Only custom collections can be deleted.");
  if (activeCollection(athlete).id === id || usualCollection(athlete).id === id) {
    throw new Error("Choose another usual and active collection before deleting this one.");
  }
  athlete.collections = athlete.collections.filter(item => item.id !== id);
}
