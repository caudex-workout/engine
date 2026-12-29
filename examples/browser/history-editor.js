import { durationFields } from "./duration.js";
import { picker } from "./picker.js";
import { includeExercise, measurementFields } from "./training.js";
import { label, moveButton, recordedNames } from "./views.js";

// Match the tracking snapshot bounds even for direct history entries.
const maxExercises = 128;
const maxSetsPerExercise = 256;

function seconds(ms) {
  if (!(ms > 0)) return;
  const amount = Math.floor(ms / 1000) + "." + String(ms % 1000).padStart(3, "0");
  return { amount, unit: "s" };
}

function milliseconds(fields, previous) {
  const value = fields.read();
  if (!value) return previous === 0 ? 0 : undefined;
  const [whole, fraction = ""] = value.amount.split(".");
  const ms = Number(whole + fraction.padEnd(3, "0"));
  if (fraction.length > 3 || !Number.isSafeInteger(ms)) {
    throw new Error("Use hours, minutes and seconds with up to three decimal places for workout time.");
  }
  return ms;
}

function offsetText(date) {
  const minutes = -date.getTimezoneOffset();
  const pad = n => String(n).padStart(2, "0");
  return (minutes < 0 ? "-" : "+") + pad(Math.floor(Math.abs(minutes) / 60)) +
    ":" + pad(Math.abs(minutes) % 60);
}

function workoutTime(parent, ui, entry) {
  const { add, row, field } = ui;
  let finished, offset;
  if (!entry) {
    const controls = row(parent);
    finished = field(controls, "Finished at", "");
    finished.type = "datetime-local";
    finished.step = "1";
    offset = field(controls, "UTC offset", offsetText(new Date()));
    add(parent, "small", "Enter local time and the offset where you trained, such as −05:00 or +05:30.");
    let custom = false;
    offset.oninput = () => { custom = true; };
    finished.oninput = () => {
      if (!custom && finished.value) offset.value = offsetText(new Date(finished.value));
    };
  }
  const timing = entry?.tracked?.timing ?? entry;
  const span = timing?.elapsedMs ?? (entry && !entry.historical
    ? Date.parse(entry.date) - Date.parse(entry.completion.startedAt) : undefined);
  add(parent, "p", "Times are optional. Elapsed time includes pauses. Active time excludes only explicit pauses.");
  const elapsed = durationFields(parent, ui, seconds(span), "Elapsed time");
  const active = durationFields(parent, ui, seconds(timing?.activeMs), "Active time");
  return () => {
    let date = entry?.date;
    let utcOffsetMinutes = entry?.utcOffsetMinutes;
    if (!entry) {
      const zone = offset.value.trim().replace("−", "-");
      if (!finished.value || !finished.checkValidity() ||
          !/^[+-](?:(?:0\d|1[0-3]):[0-5]\d|14:00)$/.test(zone)) {
        throw new Error("Enter a finish date, time and UTC offset such as +01:00.");
      }
      const instant = Date.parse(finished.value + zone);
      if (!Number.isFinite(instant) || instant > Date.now()) {
        throw new Error("Choose a date and time in the past.");
      }
      date = new Date(instant).toISOString();
      utcOffsetMinutes = (Date.parse(finished.value + "Z") - instant) / 60000;
    }
    const elapsedMs = milliseconds(elapsed, span);
    const activeMs = milliseconds(active, timing?.activeMs);
    if (entry?.tracked && (elapsedMs == null || timing?.activeMs != null && activeMs == null)) {
      throw new Error("Keep the recorded workout times or enter corrected values.");
    }
    if (activeMs != null && (elapsedMs == null || activeMs > elapsedMs)) {
      throw new Error("Enter elapsed time at least as long as active time.");
    }
    return { date, utcOffsetMinutes, elapsedMs, activeMs };
  };
}

// Move the mounted fields so unfinished edits survive reordering.
function orderedList(parent, ui, noun, limit) {
  const items = [];
  function refresh(start = 0) {
    for (let i = start; i < items.length; i++) {
      const { panel, controls, title } = items[i];
      panel.querySelector("summary").textContent = title(i + 1);
      controls.replaceChildren();
      function move(to) {
        const [moved] = items.splice(i, 1);
        items.splice(to, 0, moved);
        refresh();
      }
      if (i) moveButton(controls, ui, noun, "up", () => move(i - 1));
      if (i + 1 < items.length) moveButton(controls, ui, noun, "down", () => move(i + 1));
      ui.button(controls, "Remove " + noun, () => {
        items.splice(i, 1);
        panel.remove();
        refresh();
      }, "secondary destructive");
      parent.append(panel);
    }
  }
  function append(title, build) {
    if (items.length >= limit) {
      const alert = ui.add(parent, "p", "The maximum number of " + noun + "s is " + limit + ".");
      alert.role = "alert";
      return;
    }
    const panel = ui.details(parent, "");
    const controls = ui.row(panel);
    const read = build(panel);
    items.push({ panel, controls, title, read });
    panel.open = true;
    refresh(Math.max(0, items.length - 2));
  }
  return { items, append };
}

function setEditor(panel, ui, entry, exerciseId, set) {
  const id = set?.id ?? crypto.randomUUID();
  const row = ui.row(panel);
  const kind = ui.field(row, "Set type", set?.kind ?? "working", {
    warmup: "Warm-up", working: "Working", top: "Top set", backoff: "Backoff",
  });
  if (!kind.value) ui.add(kind, "option", set.kind).selected = true;
  const outcome = ui.field(row, "Outcome", set?.status ?? "completed", {
    completed: "Completed", partial: "Partial", failed: "Failed", skipped: "Skipped",
  });
  const values = ui.add(panel, "div");
  const originalMetrics = set?.actualMetrics ?? [];
  const { read } = measurementFields(values, ui, originalMetrics, exerciseId);
  let edited = false;
  values.oninput = () => { edited = true; };
  outcome.onchange = () => { values.hidden = outcome.value === "skipped"; };
  outcome.onchange();
  return ({ durationSources }) => {
    let actualMetrics = originalMetrics;
    if (values.hidden) actualMetrics = [];
    else if (edited || !originalMetrics.length) {
      const fields = ["load", "assistance", "repetitions", "duration", "distance", "rpe", "rir"];
      actualMetrics = [...read(), ...originalMetrics.filter(metric => !fields.includes(metric.code))];
    }
    const duration = actualMetrics.find(m => m.code === "duration")?.value;
    if (duration) {
      const original = set?.actualMetrics?.find(m => m.code === "duration")?.value;
      if (duration.amount !== original?.amount || duration.unit !== original?.unit) durationSources[id] = "manual";
      else if (entry?.durationSources?.[id]) durationSources[id] = entry.durationSources[id];
    }
    // The workout finish does not tell us when an added set was performed.
    return { ...set, id, kind: kind.value, status: outcome.value, actualMetrics };
  };
}

function exerciseEditor(panel, ui, entry, member) {
  const duration = durationFields(panel, ui, entry?.exerciseDurations?.[member.id], "Exercise duration");
  const sets = orderedList(ui.add(panel, "div"), ui, "set", maxSetsPerExercise);
  const append = set => sets.append(n => "Set " + n, form =>
    setEditor(form, ui, entry, member.exerciseId, set));
  for (const set of member.sets ?? []) append(set);
  if (!member.sets) append();
  ui.button(panel, "Add set", () => append(), "secondary");
  return draft => {
    const time = duration.read();
    if (time) draft.exerciseDurations[member.id] = time;
    if (!sets.items.length) throw new Error("Add a set or remove the empty exercise.");
    return { ...member, sets: sets.items.map(item => item.read(draft)) };
  };
}

export function historyEditor(parent, athlete, ui, entry, associations, submit) {
  const panel = ui.details(parent, entry ? "Edit workout" : "Add previous session");
  panel.classList.add("history-editor");
  let editor;
  panel.ontoggle = () => {
    if (!panel.open) return editor?.remove();
    if (editor) return panel.append(editor);
    editor = ui.add(panel, "div");
    const extras = [...(entry?.extras ?? [])];
    const local = { ...ui, athlete: { ...athlete, training: { extras } } };
    const association = entry ? null : ui.field(editor, "Program association", "independent", associations);
    if (!entry) ui.add(editor, "small", "Choose a scheduled turn only if you performed it. " +
      "Library visits require a live rotation. Recording extra work leaves all schedules in place.");
    const time = workoutTime(editor, ui, entry);
    ui.add(editor, "p", "Enter actual results only. Exercise duration is optional and separate from set times.");
    const exercises = orderedList(ui.add(editor, "div"), ui, "exercise", maxExercises);
    function append(member) {
      const name = label(member.exerciseId, recordedNames({ extras }, ui.names));
      exercises.append(n => n + " · " + name, panel => exerciseEditor(panel, local, entry, member));
    }
    const source = entry?.tracked ?? entry?.completion;
    if (source && (source.exercises.length > maxExercises ||
        source.exercises.some(e => e.sets.length > maxSetsPerExercise))) {
      ui.add(editor, "p", "This workout exceeds the tracking limits. Use Correct a set for individual changes.");
      return;
    }
    for (const [i, member] of (source?.exercises ?? []).entries()) {
      append({ ...member, id: member.id ?? entry.membershipIds?.[i] ?? crypto.randomUUID() });
    }
    const choose = picker(editor, local);
    function report(error) {
      const alert = ui.add(editor, "p", error.message);
      alert.role = "alert";
      alert.scrollIntoView({ block: "center" });
    }
    ui.button(editor, "Add exercise", () => {
      try {
        const exerciseId = choose();
        includeExercise(local.athlete, ui.catalog, exerciseId);
        append({ exerciseId, id: crypto.randomUUID() });
      } catch (error) { report(error); }
    }, "secondary");
    ui.button(editor, entry ? "Save changes" : "Save previous session", async () => {
      try {
        const draft = { ...time(), association: association?.value, extras,
          durationSources: {}, exerciseDurations: {} };
        draft.exercises = exercises.items.map(item => item.read(draft));
        if (!draft.exercises.some(e => e.sets.some(set => set.status !== "skipped"))) {
          throw new Error("Record at least one performed set.");
        }
        await submit(draft);
      } catch (error) { report(error); }
    });
  };
}
