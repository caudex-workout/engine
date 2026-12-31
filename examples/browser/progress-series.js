import { workout } from "./volume-coach.js";
import { elapsedMilliseconds } from "./views.js";

const week = 7 * 86400000;

// Align workout, volume and adherence charts on the same half-open windows.
// An accepted backfill may resolve a turn weeks after the actual workout.
export function resolutionTime(entry) {
  return Date.parse(entry.rotation?.resolvedAt ?? entry.resolvedAt ?? entry.originalMissDate ??
    (entry.historical ? entry.recordedAt : undefined) ?? entry.date);
}

export function weeklySeries(completed, resolved, end, count) {
  const rows = Array.from({ length: count }, (_, i) => ({
    label: new Date(end - (count - i - 1) * week - 1).toLocaleDateString(),
    workouts: [], turns: [], elapsed: 0, timed: 0,
  }));
  function bucket(time) {
    return rows[count - 1 - Math.floor((end - 1 - time) / week)];
  }
  for (const entry of completed) {
    const row = bucket(Date.parse(entry.completion.completedAt));
    if (!row) continue;
    row.workouts.push(entry);
    const elapsed = elapsedMilliseconds(entry.completion, entry);
    if (Number.isFinite(elapsed) && elapsed >= 0) {
      row.elapsed += elapsed;
      row.timed++;
    }
  }
  for (const entry of resolved) bucket(resolutionTime(entry))?.turns.push(entry);
  return rows;
}

export function programChoice(entry) {
  if (entry.rotation) {
    const { selection, name } = entry.rotation;
    const kit = selection.equipment;
    return ["rotation:" + kit + ":" + selection.id, name + " · " + kit.replaceAll("_", " ")];
  }
  const id = entry.intent?.definition?.id;
  if (id) {
    const titles = { "journal-upper": "Adaptive chest", "journal-split": "Upper / lower", "journal-full-body": "Full body A / B" };
    return ["guided:" + id, titles[id] ?? id];
  }
  return entry.manual ? ["manual", "Independent workouts"] : ["unknown", "Unassigned history"];
}

// The portable analytics projection owns set eligibility, gram rounding,
// effort adjustment and volume. Its wire operation accepts 32 sets per call.
// Keep all chunks of a workout together or omit the entire measurement.
function measuredSets(engine, id, { entry, sets }) {
  const seconds = Math.floor(Date.parse(entry.completion.completedAt) / 1000);
  const rows = [];
  for (let i = 0; i < sets.length; i += 32) {
    const selected = { ...entry.completion, exercises: [{ exerciseId: id, sets: sets.slice(i, i + 32) }] };
    const input = {
      exercise: { id: { bytes: id } }, window: { start: seconds, end: seconds + 1 },
      history: { workouts: [workout(selected, new Set([id]), new Map())] },
    };
    rows.push(...engine.adaptVolume({ version: 1, operation: { plateau_rows: input } }).result.plateau_rows);
  }
  return rows;
}

export function loadSeries(engine, id, sessions) {
  const maxima = [], records = [], volume = [], byLoad = new Map();
  let omitted = 0, record = 0;
  for (const session of sessions.slice(-12)) {
    const mode = session.definition?.knowledge?.loadingMode;
    if (mode && !["external_load", "machine_load"].includes(mode)) continue;
    let rows;
    try {
      rows = measuredSets(engine, id, session);
    } catch {
      omitted++;
      continue;
    }
    const label = new Date(session.entry.completion.completedAt).toLocaleDateString();
    const reps = new Map();
    let maximum = 0, total = 0;
    for (const row of rows) {
      const grams = row.load_grams;
      if (!grams) continue;
      maximum = Math.max(maximum, grams);
      total += row.volume_gram_reps;
      reps.set(grams, Math.max(reps.get(grams) ?? 0, row.reps));
    }
    if (!maximum) continue;
    maxima.push([label, maximum]);
    if (maximum > record) {
      record = maximum;
      records.push([label, maximum]);
    }
    if (Number.isSafeInteger(total)) volume.push([label, total]);
    else omitted++;
    for (const [grams, count] of reps) {
      if (!byLoad.has(grams)) byLoad.set(grams, []);
      byLoad.get(grams).push([label, count]);
    }
  }
  return { maxima, records, volume, byLoad, omitted };
}
