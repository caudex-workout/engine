import { inventory } from "./collection-ui.js";
import { historyEditor } from "./history-editor.js";
import { associations } from "./corrections.js";
import { progressionChanges } from "./decisions.js";
import { templateFromWorkout } from "./templates.js";
import { measurementFields } from "./training.js";
import { explanations, label, recordedNames, summary } from "./views.js";

function correctionEditor(panel, athlete, entry, ui, names, correct) {
  const { add, details, field, button, metrics } = ui;
  const choices = {};
  for (const [i, exercise] of entry.completion.exercises.entries()) {
    for (const [j, set] of exercise.sets.entries()) {
      choices[i + ":" + j] = [label(exercise.exerciseId, names), "Set " + (j + 1),
        set.status, metrics(set.actualMetrics)].filter(Boolean).join(" · ");
    }
  }
  const first = Object.keys(choices)[0];
  if (!first) return;
  const editor = details(panel, "Correct a set");
  editor.ontoggle = () => {
    if (!editor.open) return;
    editor.ontoggle = null;
    renderCorrection();
  };
  function renderCorrection() {
    const selected = field(editor, "Recorded set", first, choices);
    const form = add(editor, "div");
    selected.onchange = () => {
      form.replaceChildren();
      const [i, j] = selected.value.split(":").map(Number);
      const exercise = entry.completion.exercises[i];
      const set = exercise.sets[j];
      const outcome = field(form, "Outcome", set.status === "skipped" ? "completed" : set.status, {
        completed: "Completed", partial: "Partial", failed: "Failed",
      });
      const inputs = add(form, "div");
      const { read } = measurementFields(inputs, {
        ...ui, athlete: { ...athlete, training: { extras: entry.extras } },
      }, set.actualMetrics, exercise.exerciseId);
      inputs.querySelector(".set-numbers").classList.add("actions");
      add(form, "p", "This changes recorded results and progress. Review any changes to programming before saving.");
      button(form, "Save correction", () => correct(entry, i, j, {
        status: outcome.value, actualMetrics: read(),
      }));
    };
    selected.onchange();
  }
}

function notes(panel, entry, ui) {
  for (const note of entry.corrections ?? []) {
    ui.add(panel, "p", new Date(note.date).toLocaleDateString() + " · Correction · " + note.text);
  }
  const correction = ui.details(panel, "Add a correction note");
  ui.add(correction, "small", "Notes alone leave recorded results and programming unchanged.");
  const note = ui.field(correction, "Correction", "");
  note.maxLength = 500;
  ui.button(correction, "Save note", async () => {
    if (!note.value.trim()) throw new Error("Enter a correction first.");
    (entry.corrections ??= []).push({ date: new Date().toISOString(), text: note.value.trim() });
    await ui.save();
  }, "secondary");
}

function decisions(panel, entry, ui, names) {
  const { add, details } = ui;
  if (entry.environment) {
    const gear = details(panel, "Equipment · " + entry.environment.name);
    const available = entry.context?.equipmentIds ?? entry.environment.available;
    inventory(gear, add, { ...entry.environment, available });
  }
  if (entry.historical) add(panel, "p", entry.originalMissDate
    ? "Recorded later · replaced a missed session without advancing again."
    : entry.manual ? "Recorded later · independent workout." : "Recorded later · advanced one session.");
  if (entry.prescription?.exercises.length) {
    const plan = details(panel, "Original prescription");
    for (const lift of entry.prescription.exercises) {
      add(plan, "h3", label(lift.exerciseId, names));
      for (const set of lift.sets) add(plan, "p", ui.metrics(set.targetMetrics));
    }
    if (entry.historyWarning) add(plan, "p", entry.historyWarning);
    explanations(plan, entry, { ...ui, names });
  }
  const original = entry.superseded
    ? details(panel, "Original decisions · superseded after a correction") : panel;
  if (entry.rotation) {
    const rotation = entry.rotation;
    add(original, "p", rotation.name + " · " + rotation.role +
      (rotation.templateRevision ? " · template v" + rotation.templateRevision : "") + " · " +
      (!rotation.decision ? "Awaiting review" : rotation.decision === "hold" ? "Position kept" : rotation.missed ? "Missed · program advanced" : "Program advanced"));
    if (rotation.selection.id === "rolling_recovered" && !rotation.recovery) {
      add(original, "p", "Original readiness selection cannot be verified.");
    }
    add(original, "p", rotation.superseded ? "Targets superseded after a correction" :
      rotation.accepted ? "Targets accepted" : "Previous targets kept");
    explanations(original, rotation.evaluation, { ...ui, names });
  }
  if (!entry.manual) {
    add(original, "p", entry.seeded ? "Sample history" : entry.advanced === false ? "Program position kept"
      : !entry.completion ? "Missed session" : entry.acceptedProgression ? "Progression accepted" : "Loads held");
    if (entry.evaluation?.progressionStateProposals?.length) {
      const targets = details(original, entry.acceptedProgression ? "Accepted targets" : "Declined targets");
      progressionChanges(targets, entry.evaluation.progressionStateProposals, null, { ...ui, names });
    }
    explanations(original, entry.evaluation, { ...ui, names });
  }
  function volume(parent, { action, proposal }) {
    const sets = range => [range.preferred_minimum, range.preferred_maximum]
      .map(n => n == null ? "unset" : n / 1e6).join("–");
    add(parent, "p", "Proposed chest sets · " + sets(proposal.current) + " → " + sets(proposal.proposed));
    add(parent, "p", "Volume · " + action + " · " + proposal.reason.replaceAll("_", " "));
  }
  if (entry.originalVolumeDecision) volume(original, entry.originalVolumeDecision);
  for (const decision of entry.supersededVolumeDecisions ?? []) volume(original, decision);
  if (entry.volumeDecision) volume(panel, entry.volumeDecision);
}

function session(entry, currentNames) {
  const date = new Date(entry.date);
  // Compare date inputs in the same local calendar used by the session heading.
  const day = [date.getFullYear(), date.getMonth() + 1, date.getDate()]
    .map(n => String(n).padStart(2, "0")).join("-");
  const type = !entry.completion ? "missed" : entry.templateName ? "template"
    : entry.manual && !entry.rotation ? "manual" : "program";
  const exercises = entry.completion?.exercises ?? [];
  const saved = new Map((entry.extras ?? []).map(item => [item.id, item.name]));
  const lifts = exercises.map(({ exerciseId }) => saved.get(exerciseId) ?? label(exerciseId, currentNames));
  const title = entry.rotation?.name ?? entry.templateName ?? (entry.manual ? "Manual workout" : entry.intent?.roleId ?? entry.phase);
  const search = [title, ...lifts, ...exercises.map(e => currentNames[e.exerciseId])].join(" ").toLowerCase();
  const count = exercises.reduce((n, e) => n + e.sets.filter(s => s.status !== "skipped").length, 0);
  const heading = [date.toLocaleString(undefined, { dateStyle: "medium", timeStyle: "short" }), title,
    !entry.completion ? "Missed" : entry.advanced === false || entry.rotation?.decision === "hold" ? "Extra workout" : "Completed", entry.completion && count + (count === 1 ? " set" : " sets"),
    ...lifts.slice(0, 2), lifts.length > 2 && "+" + (lifts.length - 2)].filter(Boolean).join(" · ");
  return { entry, date, day, type, search, heading };
}

export function historyPage(parent, athlete, ui, repeat, correct, change) {
  const { add, row, field, details, button } = ui;
  const editable = repeat && !athlete.entries.some(e => e.rotation && !e.rotation.decision);
  if (editable) historyEditor(parent, athlete, ui, null, associations(athlete), draft => change(null, draft));
  else add(parent, "p", "Finish your workout and review any open program visit before changing history.");
  const visible = athlete.entries.filter(e => !e.deleted);
  if (!visible.length) return add(parent, "p", "Your first finished session will appear here.");
  const filters = row(parent);
  const query = field(filters, "Exercise or template", "");
  query.type = "search";
  const type = field(filters, "Workout type", "", {
    "": "All sessions", manual: "Manual", template: "From template", program: "Program", missed: "Missed",
  });
  const from = field(filters, "From date", "");
  const through = field(filters, "Through date", "");
  from.type = through.type = "date";
  const results = add(parent, "p");
  results.role = "status";
  const list = add(parent, "div");
  const sessions = visible.toReversed().map(entry => session(entry, ui.names))
    .sort((a, b) => b.date - a.date);
  for (const item of sessions) {
    const { entry } = item;
    const panel = details(list, item.heading);
    item.panel = panel;
    panel.ontoggle = () => {
      if (!panel.open) return;
      panel.ontoggle = null;
      const names = recordedNames(entry, ui.names);
      if (entry.completion) {
        if (repeat) button(panel, "Repeat workout", () => repeat(entry));
        templateFromWorkout(panel, athlete, entry, ui);
        summary(panel, entry.completion, ui, entry);
        if (editable) {
          correctionEditor(panel, athlete, entry, ui, names, correct);
          historyEditor(panel, athlete, ui, entry, null, draft => change(entry, draft));
          button(panel, "Delete workout", () => change(entry), "secondary destructive");
        }
      }
      decisions(panel, entry, ui, names);
      notes(panel, entry, ui);
    };
  }
  function filter() {
    const term = query.value.trim().toLowerCase();
    const matches = sessions.filter(item =>
      (!type.value || type.value === item.type) && (!from.value || item.day >= from.value) &&
      (!through.value || item.day <= through.value) && item.search.includes(term));
    const count = matches.length;
    const fragment = document.createDocumentFragment();
    for (const item of matches) fragment.append(item.panel);
    list.replaceChildren(fragment);
    results.textContent = through.value && from.value > through.value ? "Check the date range."
      : count ? count + (count === 1 ? " session" : " sessions") + " · Newest first" : "No matching sessions.";
  }
  filters.oninput = filter;
  button(filters, "Clear filters", () => {
    query.value = type.value = from.value = through.value = "";
    filter();
  }, "secondary");
  filter();
}
