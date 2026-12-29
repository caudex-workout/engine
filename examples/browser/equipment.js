import { equipmentSatisfied as matchesEquipment } from "@caudex-workout/exercise-catalog";
import { kg, lb } from "@caudex-workout/engine";
import { explanations } from "./views.js";

// The example programs use short IDs. The catalog also distinguishes source
// equipment from curated requirements, including benches and other supports.
export const equipmentId = id => id.replace(/^(caudex|free-exercise-db)\.equipment:/, "");
export const equipmentChoices = {
  barbell: "Barbell", dumbbell: "Dumbbell", cable: "Cable", machine: "Machine",
  kettlebell: "Kettlebell", "ez-curl-bar": "EZ curl bar", "medicine-ball": "Medicine ball",
  bodyweight: "Bodyweight", bands: "Resistance bands", "pull-up-bar": "Pull-up bar",
  "flat-bench": "Flat bench", "adjustable-bench": "Adjustable bench", "squat-rack": "Squat rack",
  "air-bike": "Air bike", platform: "Platform", "foam-roller": "Foam roller",
  "stability-ball": "Stability ball", other: "Other",
};
const loadable = ["barbell", "dumbbell", "cable", "machine", "kettlebell", "ez-curl-bar", "medicine-ball"];
const home = ["barbell", "dumbbell", "bodyweight", "flat-bench", "adjustable-bench"];

// Facets describe equipment mentioned in any setup. Never use the union
// for eligibility or load increments.
export function equipmentReferences(item) {
  const knowledge = item.knowledge;
  if (knowledge?.equipmentConfigurations?.length) return knowledge.equipmentConfigurations.flat();
  const binding = knowledge?.equipmentRequirements?.filter(rule => rule.requirement !== "optional");
  return binding?.length ? binding.map(rule => rule.equipmentId) : item.equipmentIds ?? [];
}

export function requirements(item) {
  return [...new Set(equipmentReferences(item).map(equipmentId))];
}

export function equipmentSatisfied(item, available, facet) {
  return matchesEquipment(item, available instanceof Set ? available : new Set(available), equipmentId, facet);
}

export function loadIncrement(athlete, item) {
  const available = new Set(availableEquipment(athlete));
  const configurations = item.knowledge?.equipmentConfigurations;
  const setup = configurations?.length
    ? configurations.find(group => group.every(id => available.has(equipmentId(id)))) ?? []
    : equipmentReferences(item);
  const key = setup.map(equipmentId).find(id => available.has(id) && loadable.includes(id));
  return athlete.inventory?.increments[key];
}

export function availableEquipment(athlete) {
  return athlete.inventory?.available ?? (athlete.config.equipment === "home" ? [...home] : Object.keys(equipmentChoices));
}

function increment(value, unit) {
  const step = unit === "kg" ? kg(value) : lb(value);
  if (Number(step.amount) < 0.0001) throw new Error("Enter a positive increment of at least 0.0001 or leave it blank.");
  return step;
}

export function validateEquipment(athlete) {
  if (athlete.inventory === undefined) return true;
  const { available, increments } = athlete.inventory ?? {};
  if (!Array.isArray(available) || available.length > Object.keys(equipmentChoices).length ||
      !available.includes("bodyweight") || new Set(available).size !== available.length ||
      !available.every(id => typeof id === "string" && Object.hasOwn(equipmentChoices, id)) ||
      !increments || typeof increments !== "object" || Array.isArray(increments)) return false;
  try {
    return Object.entries(increments).every(([key, value]) => loadable.includes(key) &&
      ["kg", "lb"].includes(value.unit) && typeof value.amount === "string" &&
      increment(value.amount, value.unit).amount === value.amount);
  } catch { return false; }
}

function converted(step, unit) {
  if (step.unit === unit) return step;
  const amount = Number(step.amount) * (unit === "kg" ? 0.45359237 : 1 / 0.45359237);
  return (unit === "kg" ? kg : lb)(Number(amount.toFixed(6)));
}

export function equipmentSettings(parent, { add, button, details, field, row, save }, athlete) {
  const section = details(parent, "Equipment & load increments");
  const available = availableEquipment(athlete);
  const unit = athlete.config.unit ?? "lb";
  add(section, "p", "Choose what you can use. Bodyweight is always available. Manual logging remains unrestricted.");
  const choices = row(section);
  const boxes = new Map();
  for (const [id, name] of Object.entries(equipmentChoices)) {
    if (id === "bodyweight") continue;
    const box = field(choices, name, id);
    box.type = "checkbox";
    box.checked = available.includes(id);
    boxes.set(id, box);
  }
  add(section, "h4", "Load increments");
  add(section, "p", "Enter the smallest change in total load, or per dumbbell. Leave blank for program defaults. These steps apply to load buttons, rounding and double progression.");
  const inputs = row(section);
  const fields = loadable.map(id => {
    const current = athlete.inventory?.increments[id];
    const shown = current ? converted(current, unit).amount : "";
    const input = field(inputs, equipmentChoices[id] + " increment (" + unit + ")", shown);
    input.type = "number";
    input.step = "any";
    input.min = "0.0001";
    input.inputMode = "decimal";
    const sync = () => { input.parentElement.hidden = !boxes.get(id).checked; };
    boxes.get(id).onchange = sync;
    sync();
    return { id, input, shown, current };
  });
  button(section, "Save equipment", () => {
    const available = ["bodyweight", ...[...boxes].filter(([, box]) => box.checked).map(([id]) => id)];
    const increments = {};
    for (const { id, input, shown, current } of fields) {
      if (!available.includes(id) || input.value === shown) {
        if (current) increments[id] = current;
      } else if (input.value || input.validity.badInput) {
        if (!input.checkValidity()) throw new Error("Check the increment for " + equipmentChoices[id] + ".");
        increments[id] = increment(input.value, unit);
      }
    }
    athlete.inventory = { available, increments };
    return save();
  });
}

// Programming lanes in the example use pounds even when display units change.
// Conversion is confined to method inputs, leaving recorded loads untouched.
export function configureMethod(athlete, exercise, method) {
  const step = loadIncrement(athlete, exercise);
  if (!step) return method;
  const configured = structuredClone(method);
  const config = configured.config;
  const quantum = converted(step, config.rounding.quantum.unit);
  config.rounding.quantum = quantum;
  if (configured.id === "caudex.double-progression") {
    config.loadIncrement = quantum;
    config.failurePolicy.regressionAmount = quantum;
  }
  return configured;
}

export function progression(panel, item, ui, athlete, engine, methods) {
  const { add, button, metrics, forEvaluation, startSuggested } = ui;
  const capabilities = item.knowledge?.progressionCapabilities;
  if (!athlete || item.archived || athlete.preferences?.[item.id] === "excluded" ||
      (capabilities && (!capabilities.externalLoad || !capabilities.repetitions)) ||
      (!capabilities && ["cardio", "stretching", "plyometrics"].includes(item.category))) return;
  const available = availableEquipment(athlete);
  if (!equipmentSatisfied(item, available)) return;
  const latest = athlete.entries.findLast(entry => entry.completion?.exercises.some(e => e.exerciseId === item.id));
  if (!latest) return;
  const workout = forEvaluation(latest.completion);
  workout.exercises = workout.exercises.filter(e => e.exerciseId === item.id);
  const loaded = workout.exercises.flatMap(e => e.sets).find(s => s.kind === "working" &&
    s.status === "completed" && s.actualMetrics.some(m => m.code === "repetitions") &&
    s.actualMetrics.some(m => m.code === "load" && Number(m.value.amount) > 0));
  if (!loaded) return;
  const resultPanel = add(panel, "div");
  resultPanel.role = "status";
  button(panel, "Suggest next load", () => {
    resultPanel.replaceChildren();
    const method = configureMethod(athlete, item, methods["double-progression"]());
    method.config.initialLoad = loaded.actualMetrics.find(m => m.code === "load").value;
    // Pass the original identities through to the engine, even when the
    // source and curated records use different equipment namespaces.
    const { id, name, equipmentIds, movementTags, muscleContributions, knowledge } = item;
    const required = equipmentReferences(item);
    const result = engine.recommendProgram({
      schemaVersion: 1, asOf: new Date(Date.now() + (athlete.offset ?? 0)).toISOString(),
      catalog: [{ id, name, equipmentIds, movementTags, muscleContributions, knowledge }],
      trainingContext: { equipment: { override: [...new Set(required.filter(raw => available.includes(equipmentId(raw))))] } },
      program: {
        strategy: { id: "caudex.fixed-session", versionRequirement: "^0.1.0", configVersion: 1, config: {} },
        exercises: [{ slotId: id, exerciseId: id, progression: { stateId: id, methodology: method } }],
      },
      history: { workouts: [workout] },
    });
    if (!result.ok) {
      add(resultPanel, "p", "This session does not fit double progression. Check equipment and use consistent working loads with reps.");
      return;
    }
    const { sets } = result.recommendation.exercises[0];
    add(resultPanel, "strong", "Next target · " + sets.length + " sets · " + metrics(sets[0].targetMetrics));
    add(resultPanel, "p", "Double progression · based on the last workout. This does not change your scheduled program.");
    explanations(resultPanel, result, { ...ui, names: { [id]: name } });
    if (!athlete.workoutId && !athlete.pending && !athlete.preview) {
      button(resultPanel, "Start with suggested sets", () => startSuggested(item, result));
    }
  }, "secondary");
}
