import { capturedExercise } from "./history-input.js";
import { plateauReview, programAdherence, resolvedTurn } from "./plateaus.js";
import { exerciseById } from "./library.js";
import { workout as adaptiveWorkout } from "./volume-coach.js";
import { formatDuration } from "./duration.js";
import { convert, elapsedMilliseconds } from "./views.js";

const dateLabel = entry => new Date(entry.completion.completedAt).toLocaleDateString();
const bytes = value => ({ bytes: value });
const shortMuscle = id => id.split(":").at(-1).replaceAll("-", " ")
  .replace(/^./, letter => letter.toUpperCase());

// The complete text is the chart's accessible representation. A thin marker
// compares the original plan to the filled bar on the same zero-based scale.
function bars(parent, rows, add) {
  const max = rows.reduce((n, [, value, , plan]) => Math.max(n, value, plan ?? 0), 0);
  for (const [label, value, text = value, plan] of rows) {
    const bar = add(parent, "div", label + " · " + text, "bar");
    bar.style.setProperty("--width", (max ? value / max * 100 : 0) + "%");
    if (plan != null && max) {
      bar.classList.add("comparison");
      bar.style.setProperty("--plan", plan / max * 100 + "%");
    }
  }
}

function muscleVolume(parent, recent, { add, engine, field }) {
  const totals = new Map();
  const sessions = [];
  for (const { entry, definitions } of recent) {
    try {
      const volume = engine.calculateVolume({
        schemaVersion: 1, catalog: [...definitions.values()],
        history: { workouts: [entry.completion] },
      });
      const credits = new Map();
      for (const { muscleId, completedCredit } of volume.muscles) {
        const name = shortMuscle(muscleId);
        if (completedCredit) {
          credits.set(name, (credits.get(name) ?? 0) + completedCredit);
          totals.set(name, (totals.get(name) ?? 0) + completedCredit);
        }
      }
      sessions.push({ entry, credits });
    } catch {
      // An incompatible snapshot cannot be interpreted as zero training.
      continue;
    }
  }
  add(parent, "h3", "Muscle volume · last 12 workouts");
  add(parent, "p", "Credited working sets. Each set can count toward several muscles. Secondary muscles receive partial credit.");
  if (sessions.length !== recent.length) add(parent, "p", "Some workouts could not be analyzed and are omitted.");
  if (!totals.size) return add(parent, "p", "No credited muscle work available.");
  const ordered = [...totals].sort((a, b) => b[1] - a[1]);
  bars(parent, ordered.map(([name, credit]) => [name, credit / 1_000_000]), add);
  const muscle = field(parent, "Muscle group", ordered[0][0], Object.fromEntries(ordered.map(([name]) => [name, name])));
  const graph = add(parent, "div");
  muscle.onchange = () => {
    graph.replaceChildren();
    bars(graph, sessions.map(({ entry, credits }) =>
      [dateLabel(entry), (credits.get(muscle.value) ?? 0) / 1_000_000]), add);
  };
  muscle.onchange();
}

function workoutTrends(parent, recent, ui) {
  const { add } = ui;
  add(parent, "h3", "Completed sets · last 12 workouts");
  add(parent, "p", "Raw sets including warmups and extras. The marker shows the original prescription when saved.");
  bars(parent, recent.map(({ entry, count }) => {
    const plan = entry.prescription?.exercises.reduce((n, e) => n + e.sets.length, 0);
    return [dateLabel(entry), count, "Actual " + count + (plan == null ? "" : " · Prescribed " + plan), plan];
  }), add);
  add(parent, "h3", "Workout duration");
  const rows = [];
  for (const { entry } of recent) {
    const elapsed = elapsedMilliseconds(entry.completion, entry);
    if (!Number.isFinite(elapsed) || elapsed < 0) continue;
    const plan = entry.estimatedDurationMinutes ?? entry.rotation?.estimatedDurationMinutes;
    const limit = entry.context?.minutes ?? entry.rotation?.minutes;
    const time = formatDuration({ amount: String(Math.floor(elapsed / 1000)), unit: "s" });
    const comparison = plan != null ? " · Planned estimate " + plan + " min" :
      limit != null ? " · Time limit " + limit + " min" : "";
    rows.push([dateLabel(entry), elapsed / 60000, "Elapsed " + time + comparison, plan]);
  }
  add(parent, "p", "Elapsed time includes pauses. Markers show estimates, not time limits.");
  if (rows.length < recent.length) add(parent, "p", "Workouts without elapsed time are omitted.");
  bars(parent, rows, add);
  muscleVolume(parent, recent, ui);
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
  const series = new Map();
  let best;
  for (const { entry, sets, definition } of sessions) {
    const seen = new Set();
    function point(title, value, text) {
      if (seen.has(title) || !Number.isFinite(value) || value < 0) return;
      seen.add(title);
      if (!series.has(title)) series.set(title, []);
      series.get(title).push([dateLabel(entry), value, text]);
    }
    for (const set of sets) {
      if (set.status !== "completed" || set.kind === "warmup") continue;
      const metric = code => set.actualMetrics.find(m => m.code === code)?.value;
      const reps = metric("repetitions");
      const load = metric("load");
      const assistance = metric("assistance");
      const duration = metric("duration");
      const distance = metric("distance");
      const reading = code => metrics(set.actualMetrics.filter(m => m.code === code));
      if (reps?.unit === "count") point("Actual repetitions", Number(reps.amount), reading("repetitions"));
      if (duration && ["min", "s"].includes(duration.unit)) {
        point("Actual set duration", Number(duration.amount) * (duration.unit === "min" ? 60 : 1), reading("duration"));
      }
      if (distance) point("Actual distance · " + distance.unit, Number(distance.amount), reading("distance"));
      if (assistance && ["kg", "lb"].includes(assistance.unit)) {
        point("Actual assistance · " + unit, convert(assistance, unit), reading("assistance"));
      }
      if (!load || assistance || !["lb", "kg"].includes(load.unit)) continue;
      const weight = convert(load, unit);
      point("Actual load · " + unit, weight, reading("load"));
      const mode = definition?.knowledge?.loadingMode;
      if (mode && !["external_load", "machine_load"].includes(mode)) continue;
      if (!(weight > 0 && reps?.unit === "count" && Number(reps.amount) > 0)) continue;
      if (!best || weight > best.weight || (weight === best.weight && Number(reps.amount) > best.reps)) {
        best = { weight, reps: Number(reps.amount) };
      }
    }
  }
  if (series.size) add(parent, "p", "First completed non-warmup set with each measure per session. Up to 12 readings, oldest first. Missing readings are omitted.");
  else add(parent, "p", "No comparable completed sets in this range.");
  for (const [title, rows] of series) {
    add(parent, "h4", title);
    if (title.startsWith("Actual assistance")) add(parent, "small", "Less assistance means more work at the same reps.");
    bars(parent, rows.slice(-12), add);
  }
  if (best) {
    add(parent, "p", "Heaviest set · " + best.weight + " " + unit + " × " + best.reps);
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

// Rolling turns belong to the acceptance window even when logged later.
// Legacy journals may only have the completion or original skip date.
function resolutionTime(entry) {
  return Date.parse(entry.rotation?.resolvedAt ?? entry.resolvedAt ?? entry.originalMissDate ??
    (entry.historical ? entry.recordedAt : undefined) ?? entry.date);
}

const weekMs = 7 * 86400000;

function frequency(parent, completed, resolved, now, weeks, goal, add) {
  add(parent, "h2", "Frequency & adherence");
  const { numerator, denominator } = programAdherence(resolved);
  if (denominator) {
    add(parent, "p", `${numerator} of ${denominator} resolved program sessions completed`);
    add(parent, "small", "Across programs, turns count when resolved. Missed and deleted turns receive no completion credit. Extra workouts count only toward frequency.");
  } else add(parent, "p", "No resolved program sessions in this range.");
  const rows = [];
  for (let i = weeks - 1; i >= 0; i--) {
    const end = now - i * weekMs;
    const inWeek = time => time >= end - weekMs && time < end;
    const turns = programAdherence(resolved.filter(entry => inWeek(resolutionTime(entry))));
    const workouts = completed.filter(entry => inWeek(Date.parse(entry.completion.completedAt))).length;
    const adherence = turns.denominator ? " · Program " + turns.numerator + "/" + turns.denominator : "";
    if (i === 0) add(parent, "p", workouts + " workouts in the last 7 days" + (goal ? " · current goal " + goal : ""));
    rows.push([new Date(end - 1).toLocaleDateString(), workouts, workouts + (workouts === 1 ? " workout" : " workouts") + adherence]);
  }
  add(parent, "p", "Workouts per 7 days ending on each date · last " + weeks + " weeks");
  bars(parent, rows, add);
}

export function progress(parent, athlete, ui, catalog) {
  const { add, field, names } = ui;
  const now = Date.now() + (athlete.offset ?? 0);
  const history = athlete.entries.filter(e => e.completion || resolvedTurn(e))
    .sort((a, b) => Date.parse(a.date) - Date.parse(b.date));
  if (!history.length) return add(parent, "p", "Complete a workout to see your trends.");
  const range = field(parent, "Time range", "all", { all: "All history", 4: "Last 4 weeks", 12: "Last 12 weeks" });
  const report = add(parent, "div");
  let selected;
  range.onchange = () => {
    report.replaceChildren();
    const weeks = Number(range.value);
    // Exclusive upper bound includes a workout finished at this clock tick.
    const end = now + 1;
    const inRange = time => time < end && (!weeks || time >= end - weeks * weekMs);
    const completed = history.filter(e => e.completion && inRange(Date.parse(e.completion.completedAt)));
    const resolved = history.filter(e => resolvedTurn(e) && inRange(resolutionTime(e)));
    if (completed.length) {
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
        add(report, "h2", "Recorded performance");
        const choices = [...lifts.keys()].map(id =>
          [id, names[id] ?? lifts.get(id).at(-1).definition.name ?? id]);
        const lastTime = id => Date.parse(lifts.get(id).at(-1).entry.completion.completedAt);
        choices.sort(([a], [b]) => lastTime(b) - lastTime(a));
        const select = field(report, "Exercise", lifts.has(selected) ? selected : choices[0][0], Object.fromEntries(choices));
        const graph = add(report, "article");
        select.onchange = () => {
          selected = select.value;
          graph.replaceChildren();
          performance(graph, selected, lifts.get(selected), now, athlete.config.unit ?? "lb", ui);
        };
        select.onchange();
      }
      workoutTrends(report, recent, ui);
    } else add(report, "p", "No completed workouts in this range.");
    frequency(report, completed, resolved, end, weeks || 4, athlete.planning && athlete.config.frequency, add);
  };
  range.onchange();
  plateauReview(parent, athlete, ui);
  if (athlete.planning) add(parent, "a", "See your program recommendations on Today").href = "#today";
}
