import { project, records, relationships } from "@caudex-workout/exercise-catalog";
import { availableEquipment, equipmentChoices, equipmentId, requirements } from "./equipment.js";

const shortId = id => id.split(":").at(-1);
const title = value => value.replaceAll(/[-_]/g, " ").replace(/^./, letter => letter.toUpperCase());
const abbreviations = new Map([
  ["db", "dumbbell"], ["bb", "barbell"], ["kb", "kettlebell"],
  ["rdl", "romanian deadlift"], ["ohp", "overhead press"],
]);
const normalize = text => text.toLowerCase().replace(/[-_\s]+/g, " ").trim()
  .replace(/\b[a-z]+\b/g, word => abbreviations.get(word) ?? word);
const choices = values => Object.fromEntries([...new Set(values)].sort().map(id => [id, title(id)]));
const muscles = choices(records.flatMap(r => [...r.primaryMuscles, ...r.secondaryMuscles]
  .map(m => shortId(m.normalizedId))));
const movements = choices([...records.flatMap(r => r.movementPatterns), "chest-fly"]);
const categories = choices(records.map(r => r.category).filter(Boolean));
const modes = choices(records.map(r => r.knowledge?.loadingMode).filter(Boolean));
const authoredAliases = {
  bench: ["Barbell bench press", "Flat bench", "BB bench"],
  fly: ["Cable crossover"], "db-fly": ["DB fly"], row: ["DB row"],
  press: ["DB shoulder press", "DB overhead press", "DB OHP"],
  squat: ["Back squat", "BB squat"], hinge: ["Romanian deadlift", "DB RDL", "RDL"],
};

function indexed(item, source = item) {
  const aliases = source.aliases ?? authoredAliases[item.id] ?? [];
  return {
    item, aliases, source, category: source.category ?? "strength",
    terms: [item.name, ...aliases].map(normalize),
    muscles: (item.muscleContributions ?? []).map(c => shortId(c.muscleId)),
    equipment: requirements(item),
  };
}

// Index the package's projections once. A single catalog search is capped at
// 256 records, while browsing and athlete-specific filters need every match.
const packaged = new Map(records.map(record => [record.id, indexed(project(record), record)]));
function customProjection({ id, name, movementTags, equipmentIds, muscleContributions }) {
  return { id, name, movementTags, equipmentIds, muscleContributions };
}

export function exerciseById(athlete, catalog, id) {
  const known = catalog.find(item => item.id === id) ?? packaged.get(id)?.item;
  if (known) return known;
  const custom = athlete?.customExercises?.find(item => item.id === id);
  return custom && !custom.archived ? customProjection(custom) : undefined;
}

function libraryIndex(athlete, catalog) {
  const authored = catalog.map(item => indexed(item));
  const custom = (athlete?.customExercises ?? []).map(item => indexed(customProjection(item), item));
  return [...authored, ...custom, ...packaged.values()];
}

function matches(index, athlete, filters) {
  const text = normalize(filters.text ?? "");
  const words = text.split(" ");
  const available = filters.available ? new Set(availableEquipment(athlete)) : null;
  const groups = [[], [], []];
  for (const entry of index) {
    const { item, terms, source, category, equipment } = entry;
    const preference = athlete?.preferences?.[item.id];
    if (item.id === filters.omit || Boolean(source.archived) !== (filters.show === "archived")) continue;
    if (filters.show === "custom" && !item.id.startsWith("custom:")) continue;
    if (["preferred", "excluded"].includes(filters.show) && preference !== filters.show) continue;
    if (filters.picking && preference === "excluded") continue;
    if (filters.muscle && !entry.muscles.includes(filters.muscle)) continue;
    if (filters.movement && !item.movementTags?.includes(filters.movement)) continue;
    if (filters.modality && category !== filters.modality && item.knowledge?.loadingMode !== filters.modality) continue;
    if (filters.equipment && !equipment.includes(filters.equipment)) continue;
    if (available && (!equipment.length || !equipment.every(id => available.has(id)))) continue;
    if (text && !terms.some(term => words.every(word => term.includes(word)))) continue;
    const exact = text && terms.includes(text);
    groups[exact ? 0 : preference === "preferred" ? 1 : 2].push(entry);
  }
  return groups.flat();
}

export function searchExercises(athlete, catalog, { text, omit, limit = 50 } = {}) {
  return matches(libraryIndex(athlete, catalog), athlete, { text, omit, picking: true })
    .slice(0, limit).map(entry => entry.item);
}

function referenced(athlete, id) {
  const includes = workout => workout?.exercises?.some(e => e.exerciseId === id || e.substitutedFrom === id);
  const saved = entry => includes(entry?.completion) || includes(entry?.tracked) ||
    includes(entry?.prescription) || entry?.extras?.some(e => e.id === id);
  return athlete.training?.extras?.some(e => e.id === id) ||
    athlete.tracking?.snapshot.workouts.some(includes) || saved(athlete.pending) ||
    athlete.entries.some(saved) || athlete.templates?.some(includes) || Object.hasOwn(athlete.lanes, id);
}

function validText(value, max) {
  return typeof value === "string" && value.trim() && value.length <= max;
}

function validCustom(item) {
  return typeof item.id === "string" && /^custom:[a-f0-9-]{36}$/.test(item.id) &&
    validText(item.name, 100) && typeof item.archived === "boolean" &&
    Array.isArray(item.aliases) && item.aliases.join(", ").length <= 400 &&
    item.aliases.every(text => validText(text, 100)) &&
    Array.isArray(item.instructions) && item.instructions.join("\n").length <= 2000 &&
    item.instructions.every(text => validText(text, 2000)) &&
    typeof item.category === "string" && Object.hasOwn(categories, item.category) &&
    Array.isArray(item.movementTags) && item.movementTags.length <= 1 &&
    item.movementTags.every(tag => typeof tag === "string" && Object.hasOwn(movements, tag)) &&
    Array.isArray(item.equipmentIds) && item.equipmentIds.length <= 1 &&
    item.equipmentIds.every(id => id.startsWith("caudex.equipment:") && Object.hasOwn(equipmentChoices, equipmentId(id))) &&
    Array.isArray(item.muscleContributions) && item.muscleContributions.length <= 1 &&
    item.muscleContributions.every(c => c.role === "primary" && c.muscleId.startsWith("caudex.muscle:") &&
      Object.hasOwn(muscles, shortId(c.muscleId)));
}

export function validateLibrary(athlete) {
  const { customExercises = [], preferences = {} } = athlete;
  const ids = new Set();
  if (!Array.isArray(customExercises)) throw new Error("Invalid custom library.");
  for (const item of customExercises) {
    if (!validCustom(item) || ids.has(item.id)) throw new Error("Invalid or duplicate custom exercise.");
    ids.add(item.id);
  }
  if (!preferences || typeof preferences !== "object" || Array.isArray(preferences) ||
      Object.entries(preferences).some(([id, level]) => !validText(id, 200) ||
        (id.startsWith("custom:") && !ids.has(id)) || !["preferred", "excluded"].includes(level))) {
    throw new Error("Invalid exercise preferences.");
  }
  return true;
}

function customForm(parent, ui, athlete, existing) {
  const panel = ui.details(parent, existing ? "Edit exercise" : "New custom exercise");
  panel.ontoggle = () => {
    if (panel.open && panel.childElementCount === 1) editFields(panel, ui, athlete, existing);
  };
}

function editFields(panel, ui, athlete, existing) {
  const { add, button, field, save } = ui;
  const name = field(panel, "Exercise name", existing?.name ?? "");
  name.maxLength = 100;
  const aliases = field(panel, "Aliases", existing?.aliases.join(", ") ?? "");
  aliases.maxLength = 400;
  aliases.placeholder = "Separate names with commas";
  const grid = add(panel, "div", null, "library-grid");
  const primary = field(grid, "Primary muscle", shortId(existing?.muscleContributions[0]?.muscleId ?? ""),
    { "": "Unspecified", ...muscles });
  const gear = field(grid, "Exercise equipment", shortId(existing?.equipmentIds[0] ?? ""),
    { "": "Unspecified", ...equipmentChoices });
  const movement = field(grid, "Exercise movement", existing?.movementTags[0] ?? "",
    { "": "Unspecified", ...movements });
  const category = field(grid, "Exercise modality", existing?.category ?? "strength", categories);
  const instructions = add(add(panel, "label", "Instructions"), "textarea");
  instructions.value = existing?.instructions.join("\n") ?? "";
  instructions.maxLength = 2000;
  const inUse = existing && referenced(athlete, existing.id);
  if (inUse) {
    for (const control of [primary, gear, movement, category]) control.disabled = true;
    add(panel, "p", "This exercise is in use. Create a new exercise for a different movement, muscle or setup.");
  }
  button(panel, existing ? "Save changes" : "Create exercise", async () => {
    const item = {
      id: existing?.id ?? "custom:" + crypto.randomUUID(), name: name.value.trim(), archived: false,
      aliases: [...new Set(aliases.value.split(",").map(text => text.trim()).filter(Boolean))],
      instructions: instructions.value.split("\n").map(line => line.trim()).filter(Boolean),
      category: category.value, movementTags: movement.value ? [movement.value] : [],
      equipmentIds: gear.value ? ["caudex.equipment:" + gear.value] : [],
      muscleContributions: primary.value ? [{ muscleId: "caudex.muscle:" + primary.value, role: "primary" }] : [],
    };
    if (!validCustom(item)) throw new Error("Enter an exercise name. Each alias can have up to 100 characters.");
    if (athlete.customExercises?.some(e => e.id !== item.id && normalize(e.name) === normalize(item.name))) {
      throw new Error("An exercise with this name already exists in your custom library.");
    }
    if (existing) Object.assign(existing, item);
    else (athlete.customExercises ??= []).push(item);
    lastSearch.filters = { text: item.name };
    await save();
  });
}

function performance(panel, ui, athlete, id) {
  const { add, metrics } = ui;
  let shown = 0;
  for (let i = athlete.entries.length - 1; i >= 0 && shown < 5; i--) {
    const entry = athlete.entries[i];
    const sets = entry.completion?.exercises.filter(e => e.exerciseId === id)
      .flatMap(e => e.sets).filter(set => set.status !== "skipped");
    if (!sets?.length) continue;
    if (!shown) add(panel, "h4", "Recent performance");
    const row = add(panel, "p");
    add(row, "strong", new Date(entry.date).toLocaleDateString());
    for (const set of sets) {
      add(row, "span", [set.kind, set.status, metrics(set.actualMetrics)].join(" · "));
    }
    shown++;
  }
  if (!shown) add(panel, "p", "No sets logged yet.");
}

function manage(panel, ui, athlete, entry) {
  const { add, row, field, button, save } = ui;
  const { item, source } = entry;
  if (!source.archived) {
    const controls = row(panel);
    const preference = field(controls, "Preference", athlete.preferences?.[item.id] ?? "", {
      "": "No preference", preferred: "Preferred", excluded: "Excluded",
    });
    button(controls, "Save preference", () => {
      const preferences = athlete.preferences ??= {};
      if (preference.value) preferences[item.id] = preference.value;
      else delete preferences[item.id];
      return save();
    }, "secondary");
  }
  if (!item.id.startsWith("custom:")) return;
  if (!source.archived) customForm(panel, ui, athlete, source);
  button(panel, source.archived ? "Restore exercise" : "Archive exercise", () => {
    source.archived = !source.archived;
    lastSearch.filters.show = source.archived ? "archived" : "custom";
    return save();
  }, "secondary");
  if (!source.archived) return;
  if (referenced(athlete, item.id)) {
    add(panel, "p", "This exercise is referenced by a workout or template and cannot be permanently deleted.");
  } else {
    button(panel, "Delete permanently", () => {
      if (!confirm("Permanently delete " + item.name + " from this device?")) return;
      athlete.customExercises = athlete.customExercises.filter(e => e.id !== item.id);
      if (athlete.preferences) delete athlete.preferences[item.id];
      return save();
    }, "secondary");
  }
}

function inspect(panel, entry, ui, { athlete, action, addToTemplate, progression }) {
  const { add, button } = ui;
  const { item, source, aliases, category } = entry;
  const preference = athlete?.preferences?.[item.id];
  const labels = [
    source.archived ? "Archived" : preference && title(preference),
    item.id.startsWith("custom:") && "Custom",
    title(category), item.knowledge?.loadingMode && title(item.knowledge.loadingMode),
    ...entry.equipment.map(id => equipmentChoices[id]), ...entry.muscles.map(title),
  ];
  add(panel, "p", labels.filter(Boolean).join(" · "));
  const available = !source.archived && preference !== "excluded";
  if (available && action) button(panel, action.label, () => action.choose(item.id));
  if (athlete && available) addToTemplate?.(panel, item);
  if (athlete) performance(panel, ui, athlete, item.id);
  if (item.movementTags?.length) add(panel, "p", item.movementTags.map(title).join(" · "));
  const otherNames = aliases.filter(alias => normalize(alias) !== normalize(item.name));
  if (otherNames.length) add(panel, "p", "Also known as " + otherNames.join(", "));
  if (source.instructions?.length) {
    const list = add(panel, "ol");
    for (const instruction of source.instructions) add(list, "li", instruction);
  }
  for (const relation of relationships(source)) {
    const other = packaged.get(relation.exerciseId);
    if (other) add(panel, "p", title(relation.kind) + " · " + other.item.name);
  }
  if (!athlete) return;
  if (available) progression?.(panel, { ...item, category });
  manage(panel, ui, athlete, entry);
}

// Retain search context across a journal redraw, without writing keystrokes
// into the athlete's backup or sharing a search with another athlete.
let lastSearch;
export function library(parent, ui, options) {
  const { add, details, field } = ui;
  const { athlete, catalog } = options;
  const index = libraryIndex(athlete, catalog);
  const filters = lastSearch && lastSearch.athleteId === athlete?.id ? lastSearch.filters : {};
  lastSearch = { athleteId: athlete?.id, filters };
  const root = add(parent, "div", null, "exercise-library");
  const query = field(root, "Search exercises", filters.text ?? "");
  query.type = "search";
  query.placeholder = "Name or alias";
  const grid = add(root, "div", null, "library-grid");
  const controls = { text: query };
  const select = (key, label, choices) => {
    controls[key] = field(grid, label, filters[key] ?? "", choices);
  };
  select("muscle", "Muscle group", { "": "All muscles", ...muscles });
  select("movement", "Movement pattern", { "": "All movements", ...movements });
  select("modality", "Modality", { "": "All modalities", ...categories, ...modes });
  select("equipment", "Equipment", { "": "All equipment", ...equipmentChoices });
  if (athlete) {
    select("show", "Show", {
      "": "All active", preferred: "Preferred", excluded: "Excluded", custom: "Custom", archived: "Archived",
    });
    select("available", "Availability", { "": "Any setup", yes: "My equipment" });
  }
  const reset = add(grid, "button", "Clear filters", "secondary");
  reset.onclick = () => {
    for (const input of Object.values(controls)) input.value = "";
    refresh();
    query.focus();
  };
  if (athlete) customForm(root, ui, athlete);
  const status = add(root, "p");
  status.role = "status";
  const results = add(root, "div", null, "library-results");
  const more = add(root, "button", "Show more exercises", "secondary");
  let items, count;
  function nextPage() {
    const end = Math.min(count + 32, items.length);
    for (; count < end; count++) {
      const entry = items[count];
      const panel = details(results, entry.item.name);
      panel.ontoggle = () => {
        if (!panel.open || panel.childElementCount > 1) return;
        inspect(panel, entry, ui, options);
      };
    }
    more.hidden = count === items.length;
    status.textContent = count ? count + " of " + items.length + " exercises" : "No matches. Try clearing filters.";
  }
  function refresh() {
    for (const [key, input] of Object.entries(controls)) filters[key] = input.value;
    items = matches(index, athlete, filters);
    results.replaceChildren();
    count = 0;
    nextPage();
  }
  more.onclick = () => {
    const start = count;
    nextPage();
    results.children[start]?.querySelector("summary").focus();
  };
  for (const input of Object.values(controls)) input.oninput = refresh;
  refresh();
}
