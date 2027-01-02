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

// The host can opt into using its preferred setup's step for progression.
// Physical feasibility is resolved separately for the whole visit.
export function loadIncrement(athlete, item) {
  const available = availableEquipment(athlete);
  const setups = loadSetups(item, available);
  const setup = setups.length === 1 ? setups[0] : setups.find(group => group.every(id => available.includes(id)));
  const source = setup?.map(id => id === "plates" ? "barbell" : id)
    .find(id => available.includes(id) && loadable.includes(id));
  return activeCollection(athlete).increments[source];
}

function converted(step, unit) {
  if (step.unit === unit) return step;
  const amount = Number(step.amount) * (unit === "kg" ? 0.45359237 : 1 / 0.45359237);
  return (unit === "kg" ? kg : lb)(Number(amount.toFixed(6)));
}

// Catalog configurations are ordered alternatives. Legacy one-of groups
// contribute a single available member to the host's preferred setup.
function loadSetups(item, available) {
  const configurations = item.knowledge?.equipmentConfigurations;
  if (configurations?.length) return configurations.map(group => group.map(equipmentId));
  const rules = item.knowledge?.equipmentRequirements ?? [];
  if (!rules.length) return [(item.equipmentIds ?? []).map(equipmentId)];
  const groups = new Set();
  const setup = [];
  for (const rule of rules) {
    if (rule.requirement === "optional") continue;
    const id = equipmentId(rule.equipmentId);
    if (rule.requirement === "one_of") {
      if (groups.has(rule.alternativeGroup) || !available.includes(id)) continue;
      groups.add(rule.alternativeGroup);
    }
    setup.push(id);
  }
  if (rules.some(rule => rule.requirement === "one_of" && !groups.has(rule.alternativeGroup))) return [];
  return [setup];
}

export class LoadPlanError extends Error {}

// Plan a whole visit before accepting any targets. The draft and the engine
// response stay intact for replay, including when a fixed set conflicts.
export function planLoads(adaptVolume, athlete, catalog, draft,
    { available = availableEquipment(athlete), modes, rotation = false } = {}) {
  const { increments, limits } = activeCollection(athlete);
  const grids = loadable.map(id => ({ id, step: increments[id], ...limits?.[id] }));
  const exercises = structuredClone(draft.exercises);
  const metrics = exercises.map(lift => lift.sets.flatMap(set =>
    (set.targetMetrics ?? []).filter(m => m.code === "load" || m.code === "assistance")));
  const lanes = exercises.map(({ exerciseId }, i) => {
    const item = catalog.find(item => item.id === exerciseId);
    const scope = item.knowledge?.trackingDimensions?.find(d => d.metricCode === "load")?.scope;
    return { setups: loadSetups(item, available), scope, kilogram_millis: rotation && modes?.[i] !== "fixed",
      targets: metrics[i].map(({ code, value }) => ({ code, value })) };
  });
  const { result } = adaptVolume({ version: 1, operation: { plan_loads: { available, grids, lanes } } });
  if (!result.loads) throw new LoadPlanError("Check available equipment and load increments. " + result.invalid);
  let adjusted = false;
  for (const [i, lane] of result.loads.entries()) {
    for (const [index, decision] of lane.decisions.entries()) {
      if (decision.reason === "exact") continue;
      if (modes?.[i] === "fixed") {
        throw new LoadPlanError("Fixed load for " + catalog[i].name + " conflicts with your equipment limits or increments. Switch equipment or update the program.");
      }
      metrics[i][index].value = decision.effective;
      adjusted = true;
    }
  }
  return { prescription: { ...draft, exercises }, adjusted, loadPlan: { lanes: result.loads } };
}

export function planProgramLoads(adaptVolume, athlete, catalog, result, available) {
  const { prescription, adjusted, loadPlan } = planLoads(adaptVolume, athlete, catalog, result.recommendation, { available });
  if (!adjusted) return { proposed: result, adjusted, loadPlan };
  // The original fingerprints identify the unadjusted recommendation only.
  loadPlan.sourceMetadata = result.metadata;
  const metadata = { ...result.metadata, inputFingerprint: "unresolved", resultFingerprint: "unresolved" };
  return { proposed: { ...result, recommendation: prescription, metadata }, adjusted, loadPlan };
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
    const { proposed, adjusted, loadPlan } = planProgramLoads(engine.adaptVolume, athlete, [item], result);
    const { sets } = proposed.recommendation.exercises[0];
    if (adjusted) add(resultPanel, "p", "Adjusted to your available loads.");
    add(resultPanel, "strong", "Next target · " + sets.length + " sets · " + metrics(sets[0].targetMetrics));
    add(resultPanel, "p", "Double progression · based on the last workout. This does not change your scheduled program.");
    explanations(resultPanel, result, { ...ui, names: { [id]: name } });
    if (!athlete.workoutId && !athlete.pending && !athlete.preview) {
      button(resultPanel, "Start with suggested sets", () => startSuggested(item, proposed, loadPlan));
    }
  }, "secondary");
}
