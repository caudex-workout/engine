import { records, relationships, search } from "@caudex-workout/exercise-catalog";

const recordById = new Map(records.map(record => [record.id, record]));
const weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"];
const flyOptions = {
  either: "Engine choice", "only-db": "Exclude cable fly", "only-cable": "Exclude dumbbell fly", none: "No fly work",
};
export const excluded = choice => ({
  "only-db": ["fly"], "only-cable": ["db-fly"], none: ["fly", "db-fly"],
})[choice] ?? [];

export function preferences(parent, { field, row, add, details, button }, current, submit) {
  const c = current ?? {};
  if (!current) {
    add(parent, "h2", "Set up your training");
    add(parent, "p", "Start with a rolling program. Check the example starting weights before lifting. You can change preferences in Settings.");
  }
  const basic = row(parent);
  const name = field(basic, "Name", c.name ?? "Athlete");
  const goal = field(basic, "Primary goal", c.goal ?? "hypertrophy", { hypertrophy: "Build muscle", strength: "Build strength" });
  const program = field(basic, "Program", c.program ?? "upper", { upper: "Adaptive chest", split: "Upper / lower", "full-body": "Full body A / B" });
  const gear = field(basic, "Usual equipment", c.equipment ?? "full", { full: "Full gym", home: "Home gym" });
  const unit = field(basic, "Display loads", c.unit ?? "lb", { lb: "Pounds", kg: "Kilograms" });
  const estimate = field(basic, "Bench estimated max (lb)", c.estimate ?? 135);
  const minutes = field(basic, "Session minutes", c.minutes ?? 45);
  const frequency = field(basic, "Sessions per week", c.frequency ?? 3);
  const guidance = add(parent, "p");
  const describe = () => {
    const plan = {
      upper: "Bench press and optional fly work.",
      split: "Alternate chest work with squats and Romanian deadlifts.",
      "full-body": "Alternate squat, bench and row with Romanian deadlift, shoulder press and row. Allow 45 minutes.",
    };
    guidance.textContent = plan[program.value] + " Both gyms include barbells and dumbbells. Full gym adds cables. The bench estimate sets the starting RPE load. Double progression starts at 45 lb.";
  };
  program.onchange = describe;
  describe();
  const more = details(parent, "Schedule, exercises & progression");
  const options = row(more);
  const experience = field(options, "Experience", c.experience ?? "", { "": "Unspecified", novice: "New", intermediate: "Intermediate", advanced: "Advanced" });
  const fly = field(options, "Fly preference", c.fly ?? "either", flyOptions);
  const method = field(options, "Bench progression", c.method ?? "rpe", { rpe: "RPE top set & backoffs", double: "Double progression" });
  const sessions = field(options, "Build sessions per role", c.sessions ?? 4);
  const rest = field(options, "Rest seconds", c.rest ?? 90);
  add(more, "p", "Double progression starts at 45 lb. Each method keeps its own progress. Preferred days are reminders and never block training.");
  const days = row(more);
  const boxes = weekdays.map(day => {
    const box = field(days, day, day);
    box.type = "checkbox";
    box.checked = c.days?.includes(day) ?? false;
    return box;
  });
  if (current) add(parent, "p", "Changing the split, build length, bench method or starting estimate starts a new cycle and volume window. History and accepted loads stay intact. Estimates apply before the first accepted progression.");
  button(parent, current ? "Save preferences" : "Create athlete", () => {
    for (const [input, max] of [[frequency, 7], [minutes, 240], [rest, 1800]]) {
      if (!Number.isInteger(+input.value) || +input.value < 1 || +input.value > max) {
        throw new Error(`Enter 1–${max} for ${input.parentElement.textContent}.`);
      }
    }
    return submit({ name: name.value, program: program.value, goal: goal.value, equipment: gear.value,
      estimate: +estimate.value, minutes: +minutes.value, sessions: +sessions.value, unit: unit.value,
      frequency: +frequency.value, experience: experience.value, fly: fly.value, method: method.value,
      days: boxes.filter(box => box.checked).map(box => box.value), rest: +rest.value });
  });
}

export function profile(config, equipment) {
  return {
    goals: { primary: { id: config.goal } },
    locations: [{ id: "usual", equipment: equipment[config.equipment].map(equipmentId => ({ equipmentId })) }],
    schedule: { cadence: "rolling", preferredSessionsPerWeek: config.frequency, preferredDays: config.days },
    duration: { preferredMinutes: config.minutes },
    experience: config.experience ? { resistanceTraining: config.experience } : undefined,
    exercisePreferences: excluded(config.fly).map(targetId => ({ targetId, targetKind: "exercise", level: "excluded" })),
  };
}

export function displayMetrics(list, unit) {
  return list.map(({ code, value }) => {
    const amount = convert(value, unit);
    if (code === "load") return amount + " " + unit;
    if (code === "repetitions") return amount + " reps";
    return code.toUpperCase() + " " + amount;
  }).join(" · ");
}

function convert({ amount, unit }, target) {
  if (unit === target || !["kg", "lb"].includes(unit)) return Number(amount);
  return +(+amount * (unit === "lb" ? 0.45359237 : 1 / 0.45359237)).toFixed(2);
}

export function explanations(parent, result, { add, details, names }) {
  const decisions = result?.explanations ?? [];
  const messages = [...new Set(decisions.map(e => {
    const summary = e.summary || e.message || e.code?.replaceAll(/[._]/g, " ");
    const exercise = names[e.subject?.exerciseId];
    return exercise && summary ? exercise + " · " + summary : summary;
  }).filter(Boolean))];
  // Lead with the prescription, keeping the structural ordering trace in details.
  if (messages.length > 1 && messages[0].includes("exercise-slot order")) messages.push(messages.shift());
  if (!messages.length) return;
  add(parent, "p", messages.shift());
  if (messages.length) {
    const panel = details(parent, "Why this decision?");
    for (const message of messages) add(panel, "p", message);
  }
}

export function exercises(parent, { add, field, details }) {
  const query = field(parent, "Search exercises", "");
  query.type = "search";
  const results = add(parent, "div");
  function refresh() {
    results.replaceChildren();
    const matches = search({ text: query.value.trim() || undefined, limit: 40 });
    add(results, "p", matches.length === 40 ? "First 40 results · refine your search" : matches.length + " results");
    for (const record of matches) {
      const panel = details(results, record.name);
      add(panel, "p", [record.equipment?.sourceValue ?? "Equipment unspecified", ...record.primaryMuscles.map(m => m.sourceValue)].join(" · "));
      const list = add(panel, "ol");
      for (const instruction of record.instructions) add(list, "li", instruction);
      for (const link of relationships(record)) {
        add(panel, "p", link.kind.replaceAll("_", " ") + " · " + recordById.get(link.exerciseId)?.name);
      }
    }
  }
  query.oninput = refresh;
  refresh();
}

const label = (id, names) => names[id] ?? recordById.get(id)?.name ?? id;
export function summary(parent, completion, { add, names, metrics }) {
  for (const exercise of completion.exercises) {
    add(parent, "h3", label(exercise.exerciseId, names));
    for (const set of exercise.sets) {
      add(parent, "p", set.status + " · " + metrics(set.actualMetrics ?? []));
      if (set.targetMetrics?.length) add(parent, "small", "Planned · " + metrics(set.targetMetrics));
    }
  }
}

export function historyPage(parent, athlete, ui) {
  const { add, details } = ui;
  if (!athlete.entries.length) return add(parent, "p", "Your first finished session will appear here.");
  add(parent, "p", "Add correction notes to keep a record of mistakes. Completed sets, charts and later programming keep the original values because this engine cannot replay history here.");
  for (const entry of athlete.entries.toReversed()) {
    const panel = details(parent, new Date(entry.date).toLocaleDateString() + " · " + (entry.intent?.roleId ?? entry.phase) + " · " + (entry.completion ? "Completed" : "Missed"));
    panel.ontoggle = () => {
      if (!panel.open || panel.childElementCount > 1 || !entry.completion) return;
      summary(panel, entry.completion, ui);
      if (entry.prescription) {
        const plan = details(panel, "Original prescription");
        for (const lift of entry.prescription.exercises) {
          add(plan, "h3", label(lift.exerciseId, ui.names));
          for (const set of lift.sets) add(plan, "p", ui.metrics(set.targetMetrics));
        }
        explanations(plan, entry, ui);
      }
      for (const note of entry.corrections ?? []) add(panel, "p", new Date(note.date).toLocaleDateString() + " · Correction · " + note.text);
      const correction = details(panel, "Add a correction note");
      const note = ui.field(correction, "Correction", "");
      note.maxLength = 500;
      ui.button(correction, "Save note", async () => {
        if (!note.value.trim()) throw new Error("Enter a correction first.");
        (entry.corrections ??= []).push({ date: new Date().toISOString(), text: note.value.trim() });
        await ui.save();
      }, "secondary");
      if (!entry.manual) {
        add(panel, "p", entry.seeded ? "Sample history" : entry.acceptedProgression ? "Progression accepted" : "Loads held");
        explanations(panel, entry.evaluation, ui);
        if (entry.volumeDecision) add(panel, "p", "Volume · " + entry.volumeDecision.action + " · " + entry.volumeDecision.proposal.reason.replaceAll("_", " "));
      }
    };
  }
}

export function progress(parent, athlete, { add, field, names }) {
  const unit = athlete.config.unit ?? "lb";
  const completed = athlete.entries.filter(e => e.completion);
  if (!completed.length) return add(parent, "p", "Complete a workout to see your trends.");
  const now = Date.now() + (athlete.offset ?? 0);
  const week = completed.filter(e => Date.parse(e.date) <= now && now - Date.parse(e.date) < 7 * 86400000);
  const planned = athlete.entries.filter(e => !e.manual);
  add(parent, "h2", `${week.length} workouts in the last 7 days · goal ${athlete.config.frequency ?? 3}`);
  add(parent, "p", `${planned.filter(e => e.completion).length} of ${planned.length} resolved program sessions completed`);
  const groups = new Map();
  const lifts = new Map();
  const volume = [];
  for (const { date, completion } of completed) {
    let sets = 0;
    for (const { exerciseId: id, sets: work } of completion.exercises) {
      const muscles = ({ bench: ["Chest"], fly: ["Chest"], "db-fly": ["Chest"], squat: ["Quadriceps"], hinge: ["Hamstrings"], row: ["Back"], press: ["Shoulders"] })[id]
        ?? recordById.get(id)?.primaryMuscles.map(m => m.sourceValue) ?? [];
      for (const set of work.filter(s => s.status === "completed")) {
        sets++;
        for (const muscle of muscles) groups.set(muscle, (groups.get(muscle) ?? 0) + 1);
        const metric = code => set.actualMetrics.find(m => m.code === code)?.value;
        const load = metric("load");
        const reps = Number(metric("repetitions")?.amount);
        if (!load || !["lb", "kg"].includes(load.unit) || !(reps > 0)) continue;
        const weight = convert(load, unit);
        if (!lifts.has(id)) lifts.set(id, []);
        lifts.get(id).push({ date, weight, reps });
      }
    }
    volume.push([new Date(date).toLocaleDateString(), sets]);
  }
  function bars(root, rows) {
    const max = rows.reduce((m, [, n]) => Math.max(m, n), 1);
    for (const [title, value] of rows) {
      const bar = add(root, "div", title + " · " + value, "bar");
      bar.style.setProperty("--width", value / max * 100 + "%");
    }
  }
  if (lifts.size) {
    const select = field(parent, "Exercise", lifts.keys().next().value, Object.fromEntries([...lifts.keys()].map(id => [id, label(id, names)])));
    const graph = add(parent, "article");
    select.onchange = () => {
      graph.replaceChildren();
      const sets = lifts.get(select.value);
      const best = sets.reduce((a, b) => a.weight > b.weight || (a.weight === b.weight && a.reps >= b.reps) ? a : b);
      add(graph, "h3", `Heaviest set · ${best.weight} ${unit} × ${best.reps}`);
      const trend = new Map();
      for (const s of sets) {
        if (s.reps > 10 || s.weight <= 0) continue;
        const estimate = s.reps === 1 ? s.weight : s.weight * (1 + s.reps / 30);
        if (estimate > (trend.get(s.date)?.estimate ?? 0)) trend.set(s.date, { ...s, estimate });
      }
      add(graph, "p", "Best estimated max per session · Epley for 2–10 reps, actual singles (" + unit + ")");
      if (!trend.size) add(graph, "p", "No qualifying loaded sets.");
      bars(graph, [...trend.values()].slice(-12).map(s => [new Date(s.date).toLocaleDateString() + " · " + s.weight + " × " + s.reps, +s.estimate.toFixed(1)]));
      const list = add(graph, "details");
      add(list, "summary", "All completed sets");
      for (const s of sets.toReversed()) add(list, "p", new Date(s.date).toLocaleDateString() + " · " + s.weight + " " + unit + " × " + s.reps);
    };
    select.onchange();
  }
  add(parent, "h3", "Completed sets · last 12 workouts");
  bars(parent, volume.slice(-12));
  add(parent, "h3", "Primary muscles · all completed sets");
  add(parent, "p", "A set can count for multiple muscles. Unclassified exercises are omitted.");
  bars(parent, [...groups]);
}
