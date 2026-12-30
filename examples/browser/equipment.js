import { activeCollection, equipmentChoices, increment, loadable } from "./collections.js";
import { equipmentSatisfied as matchesEquipment } from "@caudex-workout/exercise-catalog";
import { kg, lb } from "@caudex-workout/engine";
import { explanations } from "./views.js";

export { equipmentChoices } from "./collections.js";

// The example programs use short IDs. The catalog also distinguishes source
// equipment from curated requirements, including benches and other supports.
export const equipmentId = id => id.replace(/^(caudex|free-exercise-db)\.equipment:/, "");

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

export function availableEquipment(athlete) {
  // A guided preview retains one-workout removals through tracking and review.
  return athlete.preview?.context?.equipmentIds ?? activeCollection(athlete).available;
}

function loadSource(athlete, item) {
  const available = new Set(availableEquipment(athlete));
  const configurations = item.knowledge?.equipmentConfigurations;
  const setup = configurations?.length
    ? configurations.find(group => group.every(id => available.has(equipmentId(id)))) ?? []
    : equipmentReferences(item);
  return setup.map(equipmentId).map(id => id === "plates" ? "barbell" : id)
    .find(id => available.has(id) && loadable.includes(id));
}

export function loadIncrement(athlete, item) {
  return activeCollection(athlete).increments[loadSource(athlete, item)];
}

export function loadLimits(athlete, item) {
  return activeCollection(athlete).limits?.[loadSource(athlete, item)] ?? {};
}

function converted(step, unit) {
  if (step.unit === unit) return step;
  const amount = Number(step.amount) * (unit === "kg" ? 0.45359237 : 1 / 0.45359237);
  return (unit === "kg" ? kg : lb)(Number(amount.toFixed(6)));
}

// The browser protocol has no load range field. Project only generated targets
// onto the physical grid, preserving authored policies and accepted lane state.
export function constrainLoad(athlete, item, value) {
  const { min, max } = loadLimits(athlete, item);
  const step = loadIncrement(athlete, item);
  if (!min && !max && !step) return value;
  const unit = step?.unit ?? min?.unit ?? max.unit;
  const low = min ? Number(converted(min, unit).amount) : 0;
  const high = max ? Number(converted(max, unit).amount) : Infinity;
  const amount = Number(converted(value, unit).amount);
  let result = Math.max(low, Math.min(high, amount));
  if (step) {
    const quantum = Number(step.amount);
    const last = Math.floor((high - low) / quantum + 1e-9);
    const count = Math.max(!min && amount > 0 ? 1 : 0,
      Math.min(last, Math.round((result - low) / quantum)));
    result = low + count * quantum;
  }
  const load = (unit === "kg" ? kg : lb)(Number(result.toFixed(6)));
  return converted(load, value.unit);
}

export function constrainSets(athlete, item, sets) {
  let changed = false;
  for (const set of sets) {
    for (const metric of set.targetMetrics ?? []) {
      if (metric.code !== "load" && metric.code !== "assistance") continue;
      const load = constrainLoad(athlete, item, metric.value);
      if (Number(load.amount) !== Number(metric.value.amount)) {
        metric.value = load;
        changed = true;
      }
    }
  }
  return changed;
}

export function inventoryFields(parent, { add, field, row }, athlete, collection) {
  const unit = athlete.config.unit ?? "lb";
  add(parent, "p", "Bodyweight is always available. Manual logging remains unrestricted.");
  const choices = row(parent);
  const boxes = new Map();
  for (const [id, name] of Object.entries(equipmentChoices)) {
    if (id === "bodyweight") continue;
    const box = field(choices, name, id);
    box.type = "checkbox";
    box.checked = collection.available.includes(id);
    boxes.set(id, box);
  }
  add(parent, "h4", "Loads and increments");
  add(parent, "p", "Optional total load, or per dumbbell. Steps start at the minimum or zero. Leave blank for program defaults.");
  const fields = loadable.map(id => {
    const inputs = row(parent);
    function measure(label, current) {
      const shown = current ? converted(current, unit).amount : "";
      const input = field(inputs, equipmentChoices[id] + " " + label + " (" + unit + ")", shown);
      input.type = "number";
      input.step = "any";
      input.min = "0.0001";
      input.inputMode = "decimal";
      return () => {
        if (!boxes.get(id).checked) return current;
        if (!input.validity.badInput && input.value === shown) return current;
        if (!input.checkValidity()) throw new Error("Check the " + label + " for " + equipmentChoices[id] + ".");
        return input.value ? increment(input.value, unit) : undefined;
      };
    }
    const sync = () => { inputs.hidden = !boxes.get(id).checked; };
    boxes.get(id).onchange = sync;
    sync();
    return { id, step: measure("increment", collection.increments[id]),
      min: measure("minimum", collection.limits?.[id]?.min),
      max: measure("maximum", collection.limits?.[id]?.max) };
  });
  return () => {
    const available = ["bodyweight", ...[...boxes].filter(([, box]) => box.checked).map(([id]) => id)];
    const increments = {}, limits = {};
    for (const field of fields) {
      const step = field.step(), min = field.min(), max = field.max();
      if (step) increments[field.id] = step;
      if (min || max) limits[field.id] = { ...(min && { min }), ...(max && { max }) };
    }
    return { available, increments, limits };
  };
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
    const base = methods["double-progression"]();
    const config = base.config;
    config.initialLoad = loaded.actualMetrics.find(m => m.code === "load").value;
    if (config.initialLoad.unit === "kg") {
      config.loadIncrement = kg("2.5");
      config.failurePolicy.regressionAmount = kg("2.5");
      config.rounding.quantum = kg("1.25");
    }
    const method = configureMethod(athlete, item, base);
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
    if (constrainSets(athlete, item, sets)) add(resultPanel, "p", "Adjusted to your available loads.");
    add(resultPanel, "strong", "Next target · " + sets.length + " sets · " + metrics(sets[0].targetMetrics));
    add(resultPanel, "p", "Double progression · based on the last workout. This does not change your scheduled program.");
    explanations(resultPanel, result, { ...ui, names: { [id]: name } });
    if (!athlete.workoutId && !athlete.pending && !athlete.preview) {
      button(resultPanel, "Start with suggested sets", () => startSuggested(item, result));
    }
  }, "secondary");
}
