import { capturedExercise } from "./history-input.js";
import { plateauReview } from "./plateaus.js";
import { exerciseById } from "./library.js";
import { workout as adaptiveWorkout } from "./volume-coach.js";

const dateLabel = entry => new Date(entry.completion.completedAt).toLocaleDateString();
const bytes = value => ({ bytes: value });
const shortMuscle = id => id.split(":").at(-1).replaceAll("-", " ")
  .replace(/^./, letter => letter.toUpperCase());

function bars(parent, rows, add) {
  const max = rows.reduce((n, [, value]) => Math.max(n, value), 1);
  for (const [label, value] of rows) {
    const bar = add(parent, "div", label + " · " + value, "bar");
    bar.style.setProperty("--width", value / max * 100 + "%");
  }
}

// Keep the captured definition for each workout, even when a custom exercise
// has since changed muscle groups or been archived.
function muscleVolume(parent, recent, { add, engine }) {
  const totals = new Map();
  let missing = false;
  for (const { entry, definitions } of recent) {
    try {
      const volume = engine.calculateVolume({
        schemaVersion: 1, catalog: [...definitions.values()],
        history: { workouts: [entry.completion] },
      });
      for (const { muscleId, completedCredit } of volume.muscles) {
        const name = shortMuscle(muscleId);
        if (completedCredit) totals.set(name, (totals.get(name) ?? 0) + completedCredit);
      }
    } catch {
      missing = true;
    }
  }
  add(parent, "h3", "Muscle volume · last 12 workouts");
  add(parent, "p", "Each set can count toward several muscles. Secondary muscles receive partial credit.");
  if (missing) add(parent, "p", "Some workouts could not be analyzed and are omitted.");
  if (!totals.size) add(parent, "p", "No credited muscle work available.");
  bars(parent, [...totals].sort((a, b) => b[1] - a[1])
    .map(([name, credit]) => [name, credit / 1_000_000]), add);
}

function capability(engine, id, sessions, now) {
  const selected = new Set([id]);
  const workouts = [];
  let count = 0;
  // The estimator accepts at most 4,096 sets. Keep whole sessions together.
  for (const { entry, sets } of sessions.slice(-32).reverse()) {
    count += sets.length;
    if (count > 4096) break;
    workouts.push(adaptiveWorkout(entry.completion, selected, new Map()));
  }
  const exercise = { id: bytes(id), knowledge: sessions.at(-1).definition?.knowledge };
  const estimate = {
    exercise_id: exercise.id, target_reps: 5, target_rir: 2, as_of: bytes(new Date(now).toISOString()),
    catalog: { exercises: [exercise] }, history: { workouts: workouts.reverse() },
  };
  return engine.adaptVolume({ version: 1, operation: { estimate } }).result.capability;
}

function strength(parent, id, sessions, now, unit, { engine, add }) {
  let estimate;
  try {
    estimate = capability(engine, id, sessions, now);
  } catch {
    // Preserve the observed log if the portable request exceeds engine limits.
  }
  if (!estimate) return add(parent, "p", "Strength estimate unavailable for this history.");
  if (estimate.e1rm_grams == null) {
    return add(parent, "p", "No recent qualifying sets for a strength estimate.");
  }
  const weight = grams => +(grams / (unit === "kg" ? 1000 : 453.59237)).toFixed(1);
  add(parent, "h3", "Estimated max · " + weight(estimate.e1rm_grams) + " " + unit);
  const trend = estimate.trend === "unknown" ? "Trend unknown" : "Trend " + estimate.trend;
  add(parent, "p", trend + " · " + estimate.confidence + " confidence" +
    (estimate.stale ? " · older evidence" : ""));
  add(parent, "small", "Based on up to 32 recent sessions with this exercise. " +
    "Estimates account for load, reps, effort and recency. Missing effort assumes no reps left.");
  const estimates = new Map(estimate.evidence
    .filter(item => item.weight > 0 && item.e1rm_grams != null)
    .map(item => [item.source_id, weight(item.e1rm_grams)]));
  if (estimates.size > 1) {
    add(parent, "h4", "Contributing set estimates · " + unit);
    bars(parent, sessions.filter(({ entry }) => estimates.has(entry.completion.id)).slice(-12)
      .map(({ entry }) => [dateLabel(entry), estimates.get(entry.completion.id)]), add);
  }
  if (!estimate.stale && estimate.target_low_grams != null && estimate.target_high_grams != null) {
    add(parent, "p", "Estimated range for 5 reps with 2 in reserve · " +
      weight(estimate.target_low_grams) + "–" + weight(estimate.target_high_grams) + " " + unit +
      ". This does not set your next load.");
  }
}

function performance(parent, id, sessions, now, unit, ui) {
  const { add, metrics, details } = ui;
  const latest = sessions.at(-1);
  const line = set => set.kind + " · " + (set.status === "completed" ? "" : set.status + " · ") +
    metrics(set.actualMetrics);
  add(parent, "h3", "Last session · " + dateLabel(latest.entry));
  for (const set of latest.sets) if (set.status !== "skipped") add(parent, "p", line(set));
  let best;
  for (const { sets } of sessions) {
    for (const set of sets) {
      if (set.status !== "completed") continue;
      const metric = code => set.actualMetrics.find(m => m.code === code)?.value;
      const load = metric("load");
      const reps = Number(metric("repetitions")?.amount);
      if (!load || !["lb", "kg"].includes(load.unit) || !(reps > 0)) continue;
      const weight = Number(load.amount) * (load.unit === unit ? 1 : unit === "kg" ? 0.45359237 : 1 / 0.45359237);
      if (!best || weight > best.weight || (weight === best.weight && reps > best.reps)) {
        best = { weight, reps };
      }
    }
  }
  if (best) {
    add(parent, "p", "Heaviest set · " + +best.weight.toFixed(2) + " " + unit + " × " + best.reps);
    strength(parent, id, sessions, now, unit, ui);
  }
  const log = details(parent, "All recorded sets");
  log.ontoggle = () => {
    if (!log.open || log.childElementCount > 1) return;
    for (const { entry, definition, sets } of sessions.toReversed()) {
      add(log, "h4", dateLabel(entry) + " · " + (definition?.name ?? ui.names[id] ?? id));
      for (const set of sets) if (set.status !== "skipped") add(log, "p", line(set));
    }
  };
}

export function progress(parent, athlete, ui, catalog) {
  const { add, field, names } = ui;
  const now = Date.now() + (athlete.offset ?? 0);
  const completed = athlete.entries.filter(e => e.completion)
    .sort((a, b) => Date.parse(a.completion.completedAt) - Date.parse(b.completion.completedAt));
  if (!completed.length) return add(parent, "p", "Complete a workout to see your trends.");
  const week = completed.filter(e => {
    const age = now - Date.parse(e.completion.completedAt);
    return age >= 0 && age < 7 * 86400000;
  });
  const planned = athlete.entries.filter(e => !e.manual && e.advanced !== false);
  add(parent, "h2", `${week.length} workouts in the last 7 days` +
    (athlete.planning ? " · goal " + (athlete.config.frequency ?? 3) : ""));
  if (planned.length) add(parent, "p", `${planned.filter(e => e.completion).length} of ${planned.length} resolved program sessions completed`);
  plateauReview(parent, athlete, ui);
  const lifts = new Map();
  const recent = [];
  for (const entry of completed) {
    const definitions = new Map((entry.extras ?? []).map(item => [item.id, capturedExercise(item)]));
    const byExercise = new Map();
    let count = 0;
    for (const { exerciseId: id, sets } of entry.completion.exercises) {
      if (!definitions.has(id)) definitions.set(id, exerciseById(athlete, catalog, id) ?? { id });
      if (!byExercise.has(id)) byExercise.set(id, []);
      byExercise.get(id).push(...sets);
      count += sets.filter(set => set.status === "completed").length;
    }
    for (const [id, sets] of byExercise) {
      if (!sets.some(set => set.status !== "skipped")) continue;
      if (!lifts.has(id)) lifts.set(id, []);
      lifts.get(id).push({ entry, sets, definition: definitions.get(id) });
    }
    recent.push({ entry, definitions, count });
    if (recent.length > 12) recent.shift();
  }
  if (lifts.size) {
    add(parent, "h2", "Recorded performance");
    const choices = [...lifts.keys()].map(id =>
      [id, names[id] ?? lifts.get(id).at(-1).definition.name ?? id]);
    // Lead with the most recent exercise while keeping workout order for ties.
    const lastTime = id => Date.parse(lifts.get(id).at(-1).entry.completion.completedAt);
    choices.sort(([a], [b]) => lastTime(b) - lastTime(a));
    const select = field(parent, "Exercise", choices[0][0], Object.fromEntries(choices));
    const graph = add(parent, "article");
    select.onchange = () => {
      graph.replaceChildren();
      performance(graph, select.value, lifts.get(select.value), now, athlete.config.unit ?? "lb", ui);
    };
    select.onchange();
  }
  add(parent, "h3", "Completed sets · last 12 workouts");
  bars(parent, recent.map(({ entry, count }) => [dateLabel(entry), count]), add);
  muscleVolume(parent, recent, ui);
  if (athlete.planning) add(parent, "a", "See your program recommendations on Today").href = "#today";
}
