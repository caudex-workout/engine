import { project, records, relationships } from "@caudex-workout/exercise-catalog";
import { availableEquipment, equipmentChoices, equipmentId, equipmentSatisfied, requirements } from "./equipment.js";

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
const modalityId = category => category.replaceAll(" ", "_");
const categories = choices(records.map(r => r.category).filter(Boolean).map(modalityId));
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
    modalities: item.knowledge?.modalities?.length ? item.knowledge.modalities :
      [modalityId(source.category ?? "strength")],
    terms: [item.name, ...aliases].map(normalize),
    muscles: (item.muscleContributions ?? []).map(c => shortId(c.muscleId)),
    equipment: requirements(item),
  };
}

// Index the package's projections once. A single catalog search is capped at
// 256 records, while browsing and athlete-specific filters need every match.
const packaged = new Map(records.map(record => [record.id, indexed(project(record), record)]));
export function customProjection({ id, name, movementTags, equipmentIds, muscleContributions, knowledge }) {
  return { id, name, movementTags, equipmentIds, muscleContributions, ...(knowledge && { knowledge }) };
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

// Unicode scalar order agrees with Zig's UTF-8 byte order, including IDs
// outside the BMP where JavaScript's default UTF-16 comparison differs.
function compareIds({ item: { id: a } }, { item: { id: b } }) {
  for (let i = 0; i < a.length && i < b.length;) {
    const left = a.codePointAt(i);
    const right = b.codePointAt(i);
    if (left !== right) return left - right;
    i += left > 0xffff ? 2 : 1;
  }
  return a.length - b.length;
}

function matches(index, athlete, filters) {
  const text = normalize(filters.text ?? "");
  const words = text.split(" ");
  const available = filters.available ? new Set(availableEquipment(athlete)) : null;
  const groups = [[], [], []];
  for (const entry of index) {
    const { item, terms, source, modalities, equipment } = entry;
    const preference = athlete?.preferences?.[item.id];
    if (item.id === filters.omit || Boolean(source.archived) !== (filters.show === "archived")) continue;
    if (filters.show === "custom" && !item.id.startsWith("custom:")) continue;
    if (["preferred", "excluded"].includes(filters.show) && preference !== filters.show) continue;
    if (filters.picking && preference === "excluded") continue;
    if (filters.muscle && !entry.muscles.includes(filters.muscle)) continue;
    if (filters.movement && !item.movementTags?.includes(filters.movement)) continue;
    if (filters.modality && !modalities.includes(filters.modality) && item.knowledge?.loadingMode !== filters.modality) continue;
    if (filters.equipment && !equipment.includes(filters.equipment)) continue;
    if (available && !equipmentSatisfied(item, available, filters.equipment || undefined)) continue;
    if (text && !terms.some(term => words.every(word => term.includes(word)))) continue;
    const exact = text && terms.includes(text);
    groups[exact ? 0 : preference === "preferred" ? 1 : 2].push(entry);
  }
  // Keep exact and preferred matches ahead of other candidates. Display
  // order must never decide which IDs reach the engine at the ranking cap.
  if (filters.ranking) for (const group of groups) group.sort(compareIds);
  return groups.flat();
}

export function searchExercises(athlete, catalog, { text, omit, limit = 50, ranking = false } = {}) {
  return matches(libraryIndex(athlete, catalog), athlete, { text, omit, picking: true, ranking })
    .slice(0, limit).map(entry => entry.item);
}

function referenced(athlete, id) {
  const includes = workout => workout?.exercises?.some(e => e.exerciseId === id || e.substitutedFrom === id);
  const saved = entry => includes(entry?.completion) || includes(entry?.tracked) ||
    includes(entry?.prescription) || entry?.extras?.some(e => e.id === id);
  return athlete.preview?.changes?.some(row => row.custom?.exerciseId === id) ||
    includes(athlete.preview?.result?.recommendation) ||
    athlete.training?.extras?.some(e => e.id === id) ||
    athlete.tracking?.snapshot.workouts.some(includes) || saved(athlete.pending) ||
    athlete.authoredPrograms?.some(p => p.roles.some(role => includes(role.template))) ||
    athlete.entries.some(saved) || athlete.templates?.some(includes) || Object.hasOwn(athlete.lanes, id);
}

function validText(value, max) {
  return typeof value === "string" && value.trim() && value.length <= max;
}

const maxSetups = 16;
const dimensions = {
  external_load: ["load", "repetitions"], repetitions_only: ["repetitions"],
  duration: ["duration"], distance: ["distance"], distance_duration: ["distance", "duration"],
};
const recordingChoices = {
  external_load: "Load and reps", repetitions_only: "Reps only", duration: "Duration",
  distance: "Distance", distance_duration: "Distance and duration",
};

function recording(loadingMode) {
  const metrics = dimensions[loadingMode];
  return {
    loadingMode,
    trackingDimensions: metrics.map(metricCode => ({ metricCode, requirement: "required", scope: "total" })),
    progressionCapabilities: {
      externalLoad: metrics.includes("load"), repetitions: metrics.includes("repetitions"),
      duration: metrics.includes("duration"), distance: metrics.includes("distance"),
    },
  };
}

function validChoices(list, options, minimum = 0) {
  return Array.isArray(list) && list.length >= minimum && list.length <= Object.keys(options).length &&
    list.every(id => typeof id === "string" && Object.hasOwn(options, id)) &&
    new Set(list).size === list.length;
}

// Host-authored facts are derived from one performance choice. Reject contradictory
// restored capabilities instead of letting different consumers choose different modes.
function validKnowledge(knowledge) {
  if (!knowledge || typeof knowledge.loadingMode !== "string" ||
      !Object.hasOwn(recordingChoices, knowledge.loadingMode) ||
      !validChoices(knowledge.modalities, categories, 1)) return false;
  const setups = knowledge.equipmentConfigurations;
  if (!Array.isArray(setups) || setups.length > maxSetups ||
      !setups.every(setup => validChoices(setup, equipmentChoices, 1)) ||
      new Set(setups.map(setup => [...setup].sort().join(","))).size !== setups.length) return false;
  const expected = recording(knowledge.loadingMode);
  const sameFields = (object, fields) => object && Object.keys(object).length === Object.keys(fields).length &&
    Object.entries(fields).every(([key, value]) => object[key] === value);
  return Object.keys(knowledge).length === 5 &&
    sameFields(knowledge.progressionCapabilities, expected.progressionCapabilities) &&
    Array.isArray(knowledge.trackingDimensions) &&
    knowledge.trackingDimensions.length === expected.trackingDimensions.length &&
    expected.trackingDimensions.every((d, i) => sameFields(knowledge.trackingDimensions[i], d));
}

export function validCustomProjection(item) {
  if (!item || typeof item.id !== "string" || !/^custom:[a-f0-9-]{36}$/.test(item.id) ||
      !validText(item.name, 100) || !validChoices(item.movementTags, movements) ||
      item.movementTags.length > 1 || !Array.isArray(item.equipmentIds)) return false;
  const contributions = item.muscleContributions;
  if (!Array.isArray(contributions) || contributions.length > Object.keys(muscles).length ||
      !contributions.every((c, i) => c && Object.keys(c).length === 2 &&
        c.role === (i === 0 ? "primary" : "secondary") &&
        typeof c.muscleId === "string" && c.muscleId === "caudex.muscle:" + shortId(c.muscleId) &&
        Object.hasOwn(muscles, shortId(c.muscleId))) ||
      new Set(contributions.map(c => c.muscleId)).size !== contributions.length) return false;
  if (item.knowledge !== undefined) return !item.equipmentIds.length && validKnowledge(item.knowledge);
  return contributions.length <= 1 && item.equipmentIds.length <= 1 &&
    item.equipmentIds.every(id => typeof id === "string" && id.startsWith("caudex.equipment:") &&
      Object.hasOwn(equipmentChoices, equipmentId(id)));
}

export function validCustom(item) {
  return validCustomProjection(item) && typeof item.archived === "boolean" &&
    Array.isArray(item.aliases) && item.aliases.join(", ").length <= 400 &&
    item.aliases.every(text => validText(text, 100)) &&
    Array.isArray(item.instructions) && item.instructions.join("\n").length <= 2000 &&
    item.instructions.every(text => validText(text, 2000)) &&
    typeof item.category === "string" && Object.hasOwn(categories, modalityId(item.category)) &&
    (!item.knowledge || item.knowledge.modalities.includes(modalityId(item.category)));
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

function checklist(parent, ui, label, choices, selected, locked) {
  const panel = ui.details(parent, label);
  const summary = panel.querySelector("summary");
  summary.replaceChildren();
  const heading = ui.add(summary, "span", label);
  const description = ui.add(summary, "small");
  const grid = ui.add(panel, "div", null, "library-checklist");
  const boxes = new Map();
  const read = () => [...boxes].filter(([, box]) => box.checked).map(([id]) => id);
  function refresh() {
    description.textContent = read().map(id => choices[id]).join(", ") || "None selected";
  }
  for (const [id, name] of Object.entries(choices)) {
    const box = ui.field(grid, name, id);
    box.type = "checkbox";
    box.checked = selected.includes(id);
    box.disabled = locked;
    box.onchange = refresh;
    boxes.set(id, box);
  }
  refresh();
  return { panel, heading, boxes, read, refresh };
}

function equipmentEditor(parent, ui, existing, locked) {
  ui.add(parent, "p", "Select everything needed together. Add another setup if either works. " +
    "Choose bodyweight for no gear. Leave blank if unknown.");
  const container = ui.add(parent, "div");
  const setups = [];
  const addSetup = ui.add(parent, "button", "Add alternative setup", "secondary");
  function refresh() {
    setups.forEach(({ heading }, i) => { heading.textContent = "Equipment setup " + (i + 1); });
    addSetup.disabled = locked || setups.length >= maxSetups;
  }
  function append(selected) {
    const setup = checklist(container, ui, "", equipmentChoices, selected, locked);
    setups.push(setup);
    if (!locked) {
      const remove = ui.add(setup.panel, "button", "Remove setup", "secondary");
      remove.onclick = () => {
        setup.panel.remove();
        setups.splice(setups.indexOf(setup), 1);
        if (!setups.length) append([]);
        refresh();
      };
    }
    refresh();
    return setup.panel;
  }
  const initial = existing?.knowledge?.equipmentConfigurations;
  if (initial?.length) initial.forEach(append);
  else append(existing?.equipmentIds.map(equipmentId) ?? []);
  addSetup.onclick = () => {
    for (const { panel } of setups) panel.open = false;
    const panel = append([]);
    panel.open = true;
    panel.querySelector("summary").focus();
  };
  return () => {
    const groups = setups.map(setup => setup.read());
    if (groups.length === 1 && !groups[0].length) return [];
    if (groups.some(group => !group.length)) throw new Error("Choose equipment or remove the empty setup.");
    if (new Set(groups.map(group => group.join(","))).size !== groups.length) {
      throw new Error("Each equipment setup must be different.");
    }
    return groups;
  };
}

function editFields(panel, ui, athlete, existing) {
  const { add, button, field, save } = ui;
  const name = field(panel, "Exercise name", existing?.name ?? "");
  name.maxLength = 100;
  const aliases = field(panel, "Aliases", existing?.aliases.join(", ") ?? "");
  aliases.maxLength = 400;
  aliases.placeholder = "Separate names with commas";
  const inUse = Boolean(existing && referenced(athlete, existing.id));
  if (inUse) add(panel, "p", "This exercise is in use. Create a new exercise to change its definition.");
  const grid = add(panel, "div", null, "library-grid");
  const primary = field(grid, "Primary muscle", shortId(existing?.muscleContributions[0]?.muscleId ?? ""),
    { "": "Unspecified", ...muscles });
  const movement = field(grid, "Exercise movement", existing?.movementTags[0] ?? "",
    { "": "Unspecified", ...movements });
  const secondary = checklist(panel, ui, "Secondary muscles", muscles,
    existing?.muscleContributions.slice(1).map(c => shortId(c.muscleId)) ?? [], inUse);
  primary.onchange = () => {
    for (const [id, box] of secondary.boxes) {
      box.disabled = inUse || primary.value === id;
      if (primary.value === id) box.checked = false;
    }
    secondary.refresh();
  };
  primary.onchange();
  const modalities = checklist(panel, ui, "Modalities", categories,
    existing?.knowledge?.modalities ?? [modalityId(existing?.category ?? "strength")], inUse);
  add(panel, "p", "Modalities help you find the exercise. Choose what to record for progression.");
  const legacy = existing && !existing.knowledge;
  const mode = field(panel, "Record performance", legacy ? "" : existing?.knowledge?.loadingMode ?? "external_load",
    legacy ? { "": "Unspecified (legacy)", ...recordingChoices } : recordingChoices);
  for (const control of [primary, movement, mode]) control.disabled = inUse;
  const configurations = equipmentEditor(panel, ui, existing, inUse);
  const instructions = add(add(panel, "label", "Instructions"), "textarea");
  instructions.value = existing?.instructions.join("\n") ?? "";
  instructions.maxLength = 2000;
  button(panel, existing ? "Save changes" : "Create exercise", async () => {
    const item = {
      ...existing, id: existing?.id ?? "custom:" + crypto.randomUUID(), name: name.value.trim(), archived: false,
      aliases: [...new Set(aliases.value.split(",").map(text => text.trim()).filter(Boolean))],
      instructions: instructions.value.split("\n").map(line => line.trim()).filter(Boolean),
    };
    if (!inUse) {
      const tags = modalities.read();
      if (!tags.length) throw new Error("Select at least one modality.");
      if (!primary.value && secondary.read().length) throw new Error("Choose a primary muscle first.");
      item.category = tags[0].replaceAll("_", " ");
      item.movementTags = movement.value ? [movement.value] : [];
      const setups = configurations();
      if (mode.value) {
        item.equipmentIds = [];
        item.knowledge = { modalities: tags, equipmentConfigurations: setups, ...recording(mode.value) };
      } else {
        if (tags.length > 1 || secondary.read().length || setups.length > 1 || setups[0]?.length > 1) {
          throw new Error("Choose how to record performance before adding these details.");
        }
        item.equipmentIds = (setups[0] ?? []).map(id => "caudex.equipment:" + id);
      }
      item.muscleContributions = [primary.value, ...secondary.read()].filter(Boolean).map((id, i) =>
        ({ muscleId: "caudex.muscle:" + id, role: i ? "secondary" : "primary" }));
    }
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
    add(panel, "p", "This exercise is referenced by a workout, template or program and cannot be permanently deleted.");
  } else {
    button(panel, "Delete permanently", () => {
      if (!confirm("Permanently delete " + item.name + " from this device?")) return;
      athlete.customExercises = athlete.customExercises.filter(e => e.id !== item.id);
      if (athlete.preferences) delete athlete.preferences[item.id];
      return save();
    }, "secondary");
  }
}

function describeEquipment({ item, equipment }) {
  const label = raw => equipmentChoices[equipmentId(raw)] ?? title(equipmentId(raw));
  const setups = item.knowledge?.equipmentConfigurations;
  if (setups?.length) return setups.map(group => group.map(label).join(" + ")).join(" or ");
  const groups = new Map();
  const required = [];
  const optional = [];
  for (const rule of item.knowledge?.equipmentRequirements ?? []) {
    const name = label(rule.equipmentId);
    if (rule.requirement === "optional") optional.push(name);
    else if (rule.requirement === "one_of") {
      if (!groups.has(rule.alternativeGroup)) groups.set(rule.alternativeGroup, []);
      groups.get(rule.alternativeGroup).push(name);
    } else required.push(name);
  }
  for (const group of groups.values()) required.push("(" + group.join(" or ") + ")");
  const binding = required.length ? required : equipment.map(label);
  return [binding.join(" + "), optional.length && "Optional · " + optional.join(", ")]
    .filter(Boolean).join(" · ");
}

function inspect(panel, entry, ui, { athlete, action, addToTemplate, progression }) {
  const { add, button } = ui;
  const { item, source, aliases, category } = entry;
  const preference = athlete?.preferences?.[item.id];
  const labels = [
    source.archived ? "Archived" : preference && title(preference),
    item.id.startsWith("custom:") && "Custom",
    ...entry.modalities.map(title), item.knowledge?.loadingMode && title(item.knowledge.loadingMode),
  ];
  add(panel, "p", labels.filter(Boolean).join(" · "));
  const gear = describeEquipment(entry);
  if (gear) add(panel, "p", gear);
  for (const role of ["primary", "secondary", "stabilizer", "custom"]) {
    const involved = item.muscleContributions?.filter(c => c.role === role);
    if (involved?.length) add(panel, "p", title(role) + " · " +
      involved.map(c => title(shortId(c.muscleId))).join(", "));
  }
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
  select("modality", "Modality", { "": "All modalities", ...categories, ...modes, ...recordingChoices });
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
