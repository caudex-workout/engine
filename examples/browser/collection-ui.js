import {
  activeCollection, collections, deleteCollection, saveCollection, selectCollection, usualCollection,
} from "./collections.js";
import { equipmentChoices, inventoryFields } from "./equipment.js";

function options(items) {
  return Object.fromEntries(items.map(item => [item.id, item.name]));
}

export function inventory(parent, add, collection) {
  const list = add(parent, "ul", null, "equipment-list");
  for (const id of collection.available) {
    const step = collection.increments[id];
    const { min, max } = collection.limits?.[id] ?? {};
    const labels = [equipmentChoices[id]];
    for (const [label, value] of [["min", min], ["max", max], ["step", step]]) {
      if (value) labels.push(label + " " + value.amount + " " + value.unit);
    }
    add(list, "li", labels.join(" · "));
  }
}

export function usualEquipmentField(parent, { add, row, field, details }, athlete) {
  const owner = athlete ?? { config: { equipment: "full" } };
  const items = collections(owner);
  const picker = field(row(parent), "Usual equipment", usualCollection(owner).id, options(items));
  const panel = details(parent, "Inspect usual equipment");
  const contents = add(panel, "div");
  picker.onchange = () => {
    contents.replaceChildren();
    inventory(contents, add, items.find(item => item.id === picker.value));
  };
  picker.onchange();
  if (athlete?.temporaryCollectionId) {
    add(panel, "p", "Changing your usual equipment also ends the temporary selection.");
  }
  return picker;
}

function confirmEquipmentChange(athlete) {
  return !athlete.preview || confirm("Changing equipment clears the proposed workout, including your edits. Generate a new workout on Today. Your program position and history stay intact. Continue?");
}

export function equipmentHeader(context, { root, add, save, run }, athlete) {
  const active = activeCollection(athlete);
  const locked = athlete.workoutId || athlete.pending;
  const label = add(context, "label", athlete.temporaryCollectionId ? "Temporary" : "Usual", "equipment-context");
  const picker = add(label, "select");
  picker.setAttribute("aria-label", "Switch equipment");
  picker.title = active.name + " · Switch for one workout";
  for (const { name, id } of collections(athlete)) add(picker, "option", name).value = id;
  picker.value = active.id;
  picker.disabled = Boolean(locked);
  if (locked) add(context, "small", "Finish or review this workout before switching equipment.");
  picker.onchange = () => {
    const next = picker.value;
    picker.value = active.id;
    run(() => {
      if (next === active.id) return;
      if (root.querySelector("[data-rotation-preview]") &&
          !confirm("Switch equipment and clear the library workout preview? Preview it again to check the new equipment. Your rotation stays in place.")) return;
      if (!confirmEquipmentChange(athlete)) return;
      delete athlete.preview;
      selectCollection(athlete, next);
      return save();
    });
  };
}

function copyName(items, name) {
  const names = new Set(items.map(item => item.name.toLowerCase()));
  for (let n = 1; n <= items.length + 1; n++) {
    const suffix = " copy" + (n > 1 ? " " + n : "");
    const candidate = name.slice(0, 60 - suffix.length).trimEnd() + suffix;
    if (!names.has(candidate.toLowerCase())) return candidate;
  }
}

export function equipmentSettings(parent, ui, athlete, list) {
  const { add, details, row, field, button, save } = ui;
  const section = details(parent, "Equipment & load increments");
  add(section, "h3", "Equipment collections");
  add(section, "p", "Switch in the header for one workout. Set your usual equipment in preferences. Copies are independent and travel with this athlete’s backup.");
  const local = collections(athlete);
  const usual = usualCollection(athlete);
  const active = activeCollection(athlete);
  const locked = athlete.workoutId || athlete.pending;
  const picker = field(row(section), "Inspect collection", active.id, options(local));
  const others = new Map();
  for (const other of list) {
    if (other.id === athlete.id) continue;
    for (const item of collections(other)) {
      if (item.builtin) continue;
      const key = other.id + "/" + item.id;
      others.set(key, item);
      const duplicate = list.some(a => a.id !== other.id && a.config.name === other.config.name);
      const suffix = duplicate ? " · " + other.id.slice(0, 8) : "";
      add(picker, "option", item.name + " · " + other.config.name + suffix).value = key;
    }
  }
  const actions = row(section);
  const editor = add(section, "div");
  if (!locked) button(actions, "New collection", () => {
    edit({ name: "", available: ["bodyweight"], increments: {}, limits: {} });
  }, "secondary");
  function inspect() {
    const item = others.get(picker.value) ?? local.find(item => item.id === picker.value);
    editor.replaceChildren();
    add(editor, "h4", item.name);
    inventory(editor, add, item);
    if (locked) return;
    button(editor, "Duplicate collection", () => {
      edit({ ...item, id: undefined, builtin: false, name: copyName(local, item.name) });
    }, "secondary");
    if (others.has(picker.value)) return;
    if (item.builtin) {
      add(editor, "p", "Save your changes as a new usual collection. The preset stays available.");
      fields({ ...item, id: undefined, name: copyName(local, item.name) }, true);
    } else {
      const referenced = item.id === usual.id || item.id === active.id;
      const remove = button(editor, "Delete collection", () => {
        if (!confirm("Delete “" + item.name + "” from this athlete? Recorded workouts and other athletes’ copies stay intact.")) return;
        deleteCollection(athlete, item.id);
        return save();
      }, "destructive");
      remove.disabled = referenced;
      if (referenced) add(editor, "small", "Switch away from this collection and choose another usual collection before deleting it.");
      fields(item, false);
    }
  }
  function edit(item) {
    editor.replaceChildren();
    add(editor, "h4", "New collection");
    add(editor, "p", "Save this collection, then choose it in the header or in preferences.");
    button(editor, "Cancel", inspect, "secondary");
    fields(item, false).focus();
  }
  function fields(item, makeUsual) {
    const name = field(row(editor), "Collection name", item.name);
    name.maxLength = 60;
    name.required = true;
    const read = inventoryFields(editor, ui, athlete, item);
    const message = add(editor, "div");
    button(editor, "Save equipment", () => {
      message.replaceChildren();
      const affectsWorkout = makeUsual || item.id === active.id;
      try {
        const values = read();
        if (affectsWorkout && !confirmEquipmentChange(athlete)) return;
        const saved = saveCollection(athlete, { id: item.id, name: name.value, ...values });
        if (makeUsual) selectCollection(athlete, saved.id, true);
      } catch (error) {
        add(message, "p", error.message).role = "alert";
        return;
      }
      if (affectsWorkout) delete athlete.preview;
      return save();
    });
    return name;
  }
  picker.onchange = inspect;
  inspect();
}
