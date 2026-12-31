import { activeProgram } from "./program-state.js";
import { loadSeries, programChoice, resolutionTime, weeklySeries } from "./progress-series.js";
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
    const track = add(bar, "span", null, "plot-track");
    track.setAttribute("aria-hidden", "true");
    add(track, "span", null, "plot-fill").style.width = (max ? value / max * 100 : 0) + "%";
    if (plan != null && max) {
      bar.classList.add("comparison");
      bar.style.setProperty("--plan", plan / max * 100 + "%");
    }
  }
}

// Column charts share a zero baseline. The visible, dated readings remain
// available at high zoom, via keyboard scrolling and without color.
function columns(parent, title, rows, add, ceiling) {
  if (!rows.length) return;
  const figure = add(parent, "figure", null, "trend");
  add(figure, "figcaption", title);
  const plot = add(figure, "div", null, "plot");
  plot.role = "group";
  plot.setAttribute("aria-label", title);
  plot.tabIndex = 0;
  const max = ceiling ?? Math.max(...rows.map(([, value]) => value));
  for (const [date, value, label = value] of rows) {
    const cell = add(plot, "div", null, "plot-cell");
    add(cell, "strong", label);
    const scale = add(cell, "div", null, "plot-scale");
    scale.setAttribute("aria-hidden", "true");
    add(scale, "div", null, "plot-column").style.height = (max ? value / max * 100 : 0) + "%";
    add(cell, "small", date);
  }
  plot.scrollLeft = plot.scrollWidth;
  if (rows.length === 1) add(figure, "small", "One reading · log another to compare.");
}

function muscleVolume(parent, recent, weeks, { add, engine, field }) {
  const totals = new Map();
  const creditsByEntry = new Map();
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
      creditsByEntry.set(entry, credits);
    } catch {
      // An incompatible snapshot cannot be interpreted as zero training.
      continue;
    }
  }
  add(parent, "h2", "Muscle volume · last 12 workouts");
  add(parent, "p", "Credited working sets. Each set can count toward several muscles. Secondary muscles receive partial credit.");
  if (creditsByEntry.size !== recent.length) add(parent, "p", "Some workouts could not be analyzed and are omitted.");
  if (!totals.size) return add(parent, "p", "No credited muscle work available. Complete working sets with a defined muscle group.");
  const ordered = [...totals].sort((a, b) => b[1] - a[1]);
  bars(parent, ordered.map(([name, credit]) => [name, credit / 1_000_000]), add);
  const muscle = field(parent, "Muscle group", ordered[0][0], Object.fromEntries(ordered.map(([name]) => [name, name])));
  const graph = add(parent, "div");
  muscle.onchange = () => {
    graph.replaceChildren();
    const sets = [], visits = [];
    for (const { label, workouts } of weeks) {
      if (!workouts.length || !workouts.every(entry => creditsByEntry.has(entry))) continue;
      const credits = workouts.map(entry => creditsByEntry.get(entry).get(muscle.value) ?? 0);
      sets.push([label, credits.reduce((sum, n) => sum + n, 0) / 1_000_000]);
      visits.push([label, credits.filter(n => n > 0).length]);
    }
    add(graph, "p", "Weeks ending on each date. Includes only training weeks fully analyzed within the last 12 workouts.");
    columns(graph, "Weekly credited working sets", sets, add);
    columns(graph, "Weekly sessions training this muscle", visits, add);
    if (!sets.length) add(graph, "p", "No complete training week in this window.");
    add(graph, "h3", "Credit per workout");
    bars(graph, [...creditsByEntry].map(([entry, credits]) =>
      [dateLabel(entry), (credits.get(muscle.value) ?? 0) / 1_000_000]), add);
  };
  muscle.onchange();
}

function workoutTrends(parent, recent, weeks, ui) {
  const { add } = ui;
  add(parent, "h2", "Workouts");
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
  if (!rows.length) add(parent, "p", "Record elapsed time to compare workout duration.");
  const timed = weeks.filter(row => row.timed);
  if (timed.length) {
    const span = ms => formatDuration({ amount: String(Math.round(ms / 1000)), unit: "s" });
    add(parent, "p", "Timed workouts only · weeks ending on each date. Untimed sessions are excluded from both totals and averages.");
    columns(parent, "Total weekly duration", timed.map(r => [r.label, r.elapsed, span(r.elapsed)]), add);
    columns(parent, "Average workout duration", timed.map(r =>
      [r.label, r.elapsed / r.timed, span(r.elapsed / r.timed)]), add);
  }
  muscleVolume(parent, recent, weeks, ui);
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
  if (estimates.size) {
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

function loadTrends(parent, id, sessions, unit, { engine, add, field }) {
  const { maxima, records, volume, byLoad, omitted } = loadSeries(engine, id, sessions);
  if (omitted) add(parent, "p", "Some sessions could not be analyzed. Their recorded sets remain available.");
  if (!maxima.length) return;
  const display = grams => +(grams / (unit === "kg" ? 1000 : 453.59237)).toFixed(2);
  const readings = rows => rows.map(([date, grams]) => [date, grams, display(grams)]);
  add(parent, "h3", "Loaded work · last 12 exercise sessions");
  add(parent, "p", "Unassisted working sets with load and reps. Records start with the first qualifying load in this window.");
  columns(parent, "Maximum load · " + unit, readings(maxima), add);
  columns(parent, "Personal records · new load highs in window · " + unit, readings(records), add);
  columns(parent, "Training volume · " + unit + " × reps", readings(volume), add);
  const repeated = [...byLoad].filter(([, points]) => points.length > 1)
    .sort(([a], [b]) => b - a);
  if (!repeated.length) return add(parent, "p", "Repeat a load in another session to compare repetitions.");
  const choices = repeated.map(([grams]) => [String(grams), display(grams) + " " + unit]);
  const load = field(parent, "Compare at load", choices[0][0], Object.fromEntries(choices));
  const graph = add(parent, "div");
  load.onchange = () => {
    graph.replaceChildren();
    columns(graph, "Best repetitions at this load", byLoad.get(Number(load.value)), add);
  };
  load.onchange();
}

function performance(parent, id, sessions, now, unit, ui) {
  const { add, metrics, details } = ui;
  const latest = sessions.at(-1);
  const line = set => set.kind + " · " + (set.status === "completed" ? "" : set.status + " · ") +
    metrics(set.actualMetrics);
  add(parent, "h3", "Last session · " + dateLabel(latest.entry));
  for (const set of latest.sets) if (set.status !== "skipped") add(parent, "p", line(set));
  const series = new Map();
  const volume = [];
  let best;
  for (const { entry, sets, definition } of sessions) {
    const seen = new Set();
    let completed = 0;
    function point(title, value, text) {
      if (seen.has(title) || !Number.isFinite(value) || value < 0) return;
      seen.add(title);
      if (!series.has(title)) series.set(title, []);
      series.get(title).push([dateLabel(entry), value, text]);
    }
    for (const set of sets) {
      if (set.status !== "completed" || set.kind === "warmup") continue;
      completed++;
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
    if (completed) volume.push([dateLabel(entry), completed]);
  }
  if (series.size) add(parent, "p", "First completed non-warmup set with each measure per session. Up to 12 readings, oldest first. Missing readings are omitted.");
  else add(parent, "p", "No comparable completed sets in this range.");
  for (const [title, rows] of series) {
    add(parent, "h4", title);
    if (title.startsWith("Actual assistance")) add(parent, "small", "Less assistance means more work at the same reps.");
    bars(parent, rows.slice(-12), add);
  }
  columns(parent, "Exercise volume · completed non-warmup sets", volume.slice(-12), add);
  if (best) {
    add(parent, "p", "Heaviest set · " + best.weight + " " + unit + " × " + best.reps);
    loadTrends(parent, id, sessions, unit, ui);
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

function frequency(parent, resolved, weeks, goal, historical, add) {
  const { numerator, denominator } = programAdherence(resolved);
  const counts = weeks.map(({ label, workouts, turns }) => {
    const result = programAdherence(turns);
    const adherence = result.denominator ? " · Program " + result.numerator + "/" + result.denominator : "";
    return [label, workouts.length, workouts.length + (workouts.length === 1 ? " workout" : " workouts") + adherence];
  });
  const period = historical ? "4 weeks through " + weeks.at(-1).label : "last " + weeks.length + " weeks";
  columns(parent, "Weekly workouts · " + period, counts, add);
  if (historical) add(parent, "p", "No recent activity. Weekly charts end at the latest selected workout or resolved turn.");
  add(parent, "p", "Seven days ending on each date" + (goal ? " · current goal " + goal : ""));
  if (denominator) {
    add(parent, "p", `${numerator} of ${denominator} resolved program sessions completed`);
    add(parent, "small", "Turns count when resolved. Missed and deleted turns receive no completion credit. Extra workouts count only toward frequency.");
    const turns = weeks.filter(row => row.turns.length);
    columns(parent, "Program adherence · completed turns", turns.map(row => {
      const { numerator, denominator } = programAdherence(row.turns);
      return [row.label, numerator / denominator, numerator + " / " + denominator];
    }), add, 1);
    columns(parent, "Missed sessions · excludes deletions", turns.map(row =>
      [row.label, row.turns.filter(entry => !entry.completion && !entry.deleted).length]), add);
  } else add(parent, "p", "No resolved program sessions in this range.");
}

export function progress(parent, athlete, ui, catalog) {
  const { add, field, names } = ui;
  const now = Date.now() + (athlete.offset ?? 0);
  const history = athlete.entries.filter(e => e.completion || resolvedTurn(e))
    .sort((a, b) => Date.parse(a.date) - Date.parse(b.date));
  if (!history.length) return add(parent, "p", "Complete a workout to see your trends.");
  const filters = add(parent, "div", null, "trend-filters");
  const current = activeProgram(athlete);
  const choices = new Map(history.map(programChoice));
  for (const program of athlete.authoredPrograms ?? []) {
    if (choices.has("program:" + program.id)) choices.set("program:" + program.id, program.name + " · authored");
  }
  // Editing a saved definition starts a new run, often with the same name.
  const counts = new Map();
  for (const name of choices.values()) counts.set(name, (counts.get(name) ?? 0) + 1);
  const seen = new Map();
  for (const [key, name] of choices) {
    if (counts.get(name) < 2) continue;
    const ordinal = (seen.get(name) ?? 0) + 1;
    seen.set(name, ordinal);
    choices.set(key, name + " · " + ordinal + " of " + counts.get(name));
  }
  const program = field(filters, "Program filter", "all", { all: "All workouts", ...Object.fromEntries(choices) });
  const range = field(filters, "Time range", "all", { all: "All history", 4: "Last 4 weeks", 12: "Last 12 weeks" });
  const report = add(parent, "div");
  let selected;
  program.onchange = range.onchange = () => {
    report.replaceChildren();
    const span = Number(range.value);
    // Exclusive upper bound includes a workout finished at this clock tick.
    const end = now + 1;
    const inRange = time => time < end && (!span || time >= end - span * 7 * 86400000);
    const entries = program.value === "all" ? history : history.filter(entry => programChoice(entry)[0] === program.value);
    const completed = entries.filter(e => e.completion && inRange(Date.parse(e.completion.completedAt)));
    const resolved = entries.filter(e => resolvedTurn(e) && inRange(resolutionTime(e)));
    const latest = resolved.reduce((time, entry) => Math.max(time, resolutionTime(entry)),
      completed.length ? Date.parse(completed.at(-1).completion.completedAt) : -Infinity);
    const historical = !span && Number.isFinite(latest) && latest < end - 28 * 86400000;
    const weeks = weeklySeries(completed, resolved, historical ? latest + 1 : end, span || 4);
    const goal = !historical && program.value === "all" && current?.kind === "guided" && athlete.config.frequency;
    frequency(report, resolved, weeks, goal, historical, add);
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
      workoutTrends(report, recent, weeks, ui);
    } else add(report, "p", "No completed workouts in this range.");
  };
  range.onchange();
  plateauReview(parent, athlete, ui);
  if (current) add(parent, "a", "See your program recommendations on Today").href = "#today";
}
