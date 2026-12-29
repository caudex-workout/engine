import { exerciseById, searchExercises } from "./library.js";
import {
  availableEquipment, equipmentId, equipmentReferences, equipmentSatisfied,
} from "./equipment.js";
import { capturedExercise } from "./history-input.js";

const pageSize = 60;
const rankingLimit = 2047; // Reserve one catalog entry for the exercise being replaced.

function suggestions(ui, omit, compatible, available) {
  if (!compatible.length) return [];
  const { athlete, catalog, engine, active } = ui;
  const candidates = compatible.slice(0, rankingLimit).map(capturedExercise);
  if (omit) {
    const original = athlete.training?.extras?.find(item => item.id === omit) ??
      exerciseById(athlete, catalog, omit);
    if (!original) return [];
    candidates.push(capturedExercise(original));
  }
  // The selection engine compares provider-specific IDs, while the inventory
  // stores one short ID for each kind of equipment.
  const equipment = new Set(available);
  for (const item of candidates) {
    for (const id of equipmentReferences(item)) {
      if (available.has(equipmentId(id))) equipment.add(id);
    }
  }
  const preferredExercises = candidates.filter(item => athlete.preferences?.[item.id] === "preferred")
    .map(item => item.id);
  const request = {
    catalog: candidates, role: {}, alternativeLimit: 7, rejectionLimit: 0,
    context: {
      availableEquipmentIds: [...equipment],
      alreadySelectedExerciseIds: [...new Set(ui.selectedIds ??
        active?.workout.exercises.map(e => e.exerciseId) ?? [])],
      policy: { preferredExercises },
    },
  };
  const result = omit ? engine.findSubstitutes({ ...request, exerciseId: omit })
    : engine.rankExercises(request);
  const byId = new Map(compatible.map(item => [item.id, item]));
  return [result.selected, ...result.alternatives].map(c => byId.get(c?.exerciseId)).filter(Boolean);
}

export function picker(parent, ui, omit) {
  const { field, add, catalog, athlete, button, row } = ui;
  const available = new Set(ui.equipmentIds ?? athlete.preview?.context?.equipmentIds ??
    availableEquipment(athlete));
  const group = add(parent, "div");
  group.role = "group";
  group.setAttribute("aria-label", omit ? "Choose a replacement" : "Choose an exercise");
  const query = field(group, omit ? "Search alternatives" : "Search exercises", "");
  query.type = "search";
  query.enterKeyHint = "search";
  const controls = row(group);
  const all = "All exercises";
  const ranked = omit ? "Suggested alternatives" : "Suggestions";
  const modes = [all, "My equipment", ranked];
  const buttons = modes.map(label => button(controls, label, () => refresh(label), "secondary"));
  button(controls, "Clear filters", () => {
    query.value = "";
    refresh(all);
  }, "secondary");
  const status = add(group, "p");
  status.role = "status";
  const choice = field(group, omit ? "Replacement" : "Exercise to add", "", {});
  const more = button(group, "Show more matches", appendPage, "secondary");
  let mode, matches, shown;

  function appendPage() {
    for (const item of matches.slice(shown, shown + pageSize)) {
      add(choice, "option", item.name).value = item.id;
      shown++;
    }
    more.hidden = shown >= matches.length;
    status.textContent = mode + " · " + (shown ? `Showing ${shown} of ${matches.length}` :
      "No matches. Change your search or clear filters.");
  }

  function refresh(next) {
    mode = next;
    buttons.forEach((control, index) => {
      control.setAttribute("aria-pressed", String(modes[index] === mode));
      control.className = modes[index] === mode ? "primary" : "secondary";
    });
    matches = searchExercises(athlete, catalog, { text: query.value, omit, limit: Infinity });
    if (mode !== all) matches = matches.filter(item => equipmentSatisfied(item, available));
    const count = matches.length;
    if (mode === ranked) matches = suggestions(ui, omit, matches, available);
    choice.replaceChildren();
    choice.disabled = !matches.length;
    shown = 0;
    appendPage();
    if (mode === ranked) {
      status.textContent += ` · Ranked from ${Math.min(count, rankingLimit)} of ${count} ` +
        "compatible matches using your equipment and preferences.";
    }
    choice.dispatchEvent(new Event("change", { bubbles: true }));
  }

  query.oninput = () => refresh(mode);
  query.onkeydown = event => {
    if (event.key === "Enter" && !event.isComposing) {
      event.preventDefault();
      if (!choice.disabled) choice.focus();
    }
  };
  refresh(all);
  add(group, "a", "Browse exercise library").href = "#exercises";
  if (!omit && parent.matches("details")) {
    parent.querySelector("summary")?.addEventListener("click", () => {
      if (!parent.open) requestAnimationFrame(() => query.focus());
    });
  }
  const choose = () => {
    if (!choice.value) throw new Error("Search for an exercise and choose a match.");
    return choice.value;
  };
  choose.choice = choice;
  return choose;
}
