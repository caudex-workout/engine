import { records } from "@caudex-workout/exercise-catalog";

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
    add(parent, "p", "Track on your own or choose a program below. You can change this in Settings.");
  }
  const basic = row(parent);
  const name = field(basic, "Name", c.name ?? "Athlete");
  const unit = field(basic, "Display loads", c.unit ?? "lb", { lb: "Pounds", kg: "Kilograms" });
  if (!current) button(parent, "Track without a program", () => submit({
    name: name.value, unit: unit.value, program: "manual", rest: 90,
  }));
  if (!current) add(parent, "h3", "Optional program");
  const planRow = row(parent);
  const goal = field(planRow, "Primary goal", c.goal ?? "hypertrophy", { hypertrophy: "Build muscle", strength: "Build strength" });
  const program = field(planRow, "Program", c.program ?? "upper", { manual: "No program", upper: "Adaptive chest", split: "Upper / lower", "full-body": "Full body A / B" });
  const gear = field(planRow, "Usual equipment", c.equipment ?? "full", { full: "Full gym", home: "Home gym" });
  const estimate = field(planRow, "Bench estimated max (lb)", c.estimate ?? 135);
  const minutes = field(planRow, "Session minutes", c.minutes ?? 45);
  const frequency = field(planRow, "Sessions per week", c.frequency ?? 3);
  const guidance = add(parent, "p");
  const describe = () => {
    const manual = program.value === "manual";
    for (const input of [goal, gear, estimate, minutes, frequency]) input.parentElement.hidden = manual;
    more.hidden = manual;
    if (manual) {
      guidance.textContent = "Track independently. Choose a program here whenever you want recommendations.";
      return;
    }
    const plan = {
      upper: "Bench press and optional fly work.",
      split: "Alternate chest work with squats and Romanian deadlifts.",
      "full-body": "Alternate squat, bench and row with Romanian deadlift, shoulder press and row. Allow 45 minutes.",
    };
    guidance.textContent = plan[program.value] + " Customize equipment and increments in Settings. The bench estimate sets the starting RPE load. Double progression starts at 45 lb.";
  };
  program.onchange = describe;
  const more = details(parent, "Schedule, exercises & progression");
  const options = row(more);
  const experience = field(options, "Experience", c.experience ?? "", { "": "Unspecified", novice: "New", intermediate: "Intermediate", advanced: "Advanced" });
  const fly = field(options, "Fly preference", c.fly ?? "either", flyOptions);
  const method = field(options, "Bench progression", c.method ?? "rpe", { rpe: "RPE top set & backoffs", double: "Double progression" });
  const sessions = field(options, "Build sessions per role", c.sessions ?? 4);
  const rest = field(options, "Rest seconds", c.rest ?? 90);
  add(more, "p", "Fly preferences apply to programming. Double progression starts at 45 lb. Each method keeps its own progress. Preferred days are reminders and never block training.");
  const days = row(more);
  const boxes = weekdays.map(day => {
    const box = field(days, day, day);
    box.type = "checkbox";
    box.checked = c.days?.includes(day) ?? false;
    return box;
  });
  describe();
  if (current && c.program !== "manual") add(parent, "p", "Changing the split, build length, bench method or starting estimate starts a new cycle and volume window. History and accepted loads stay intact. Estimates apply before the first accepted progression.");
  button(parent, current ? "Save preferences" : "Create athlete", () => {
    if (program.value === "manual") return submit({ ...c, name: name.value, unit: unit.value, program: "manual", rest: c.rest ?? 90 });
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
    if (code === "duration" || code === "distance") return amount + " " + value.unit;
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

function recordedNames(entry, names) {
  const saved = Object.fromEntries((entry?.extras ?? []).map(item => [item.id, item.name]));
  return { ...names, ...saved };
}

function primaryMuscles(snapshot, id) {
  if (snapshot) {
    return (snapshot.muscleContributions ?? []).filter(item => item.role === "primary").map(({ muscleId }) => {
      const name = muscleId.split(":").at(-1).replaceAll("-", " ");
      return name.charAt(0).toUpperCase() + name.slice(1);
    });
  }
  // Older journal entries predate captured exercise definitions.
  return ({ bench: ["Chest"], fly: ["Chest"], "db-fly": ["Chest"], squat: ["Quadriceps"],
    hinge: ["Hamstrings"], row: ["Back"], press: ["Shoulders"] })[id]
    ?? recordById.get(id)?.primaryMuscles.map(m => m.sourceValue) ?? [];
}

const label = (id, names) => names[id] ?? recordById.get(id)?.name ?? id;
export function summary(parent, completion, { add, names: current, metrics }, entry) {
  const names = recordedNames(entry, current);
  const tracked = entry?.tracked;
  if (entry?.templateName) add(parent, "small", "Template · " + entry.templateName);
  const count = completion.exercises.reduce((n, e) => n + e.sets.filter(s => s.status !== "skipped").length, 0);
  const minutes = Math.round((Date.parse(completion.completedAt) - Date.parse(completion.startedAt)) / 60000);
  add(parent, "p", count + " sets logged · " + (minutes < 1 ? "Under a minute" : minutes + " min"));
  for (const [index, exercise] of completion.exercises.entries()) {
    add(parent, "h3", label(exercise.exerciseId, names));
    const member = tracked?.exercises[index];
    if (member?.substitutedFrom) add(parent, "small", "Replaced " + label(member.substitutedFrom, names));
    if (tracked?.origin === "recommendation" && !tracked.prescription?.some(p => p.membershipId === member?.id)) {
      add(parent, "small", "Added during training");
    }
    for (const set of exercise.sets) {
      add(parent, "p", [set.kind, set.status, metrics(set.actualMetrics ?? [])].filter(Boolean).join(" · "));
      if (set.targetMetrics?.length) add(parent, "small", "Planned · " + metrics(set.targetMetrics));
    }
  }
}

export function historyPage(parent, athlete, ui, repeat) {
  const { add, details } = ui;
  if (!athlete.entries.length) return add(parent, "p", "Your first finished session will appear here.");
  add(parent, "p", "Add correction notes to keep a record of mistakes. Completed sets, charts and later programming keep the original values because this engine cannot replay history here.");
  for (const entry of athlete.entries.toReversed()) {
    const panel = details(parent, new Date(entry.date).toLocaleDateString() + " · " + (entry.manual ? "Manual workout" : entry.intent?.roleId ?? entry.phase) + " · " + (entry.completion ? "Completed" : "Missed"));
    panel.ontoggle = () => {
      if (!panel.open || panel.childElementCount > 1 || !entry.completion) return;
      if (repeat) ui.button(panel, "Repeat workout", () => repeat(entry));
      summary(panel, entry.completion, ui, entry);
      if (entry.prescription) {
        const plan = details(panel, "Original prescription");
        const originalNames = recordedNames(entry, ui.names);
        for (const lift of entry.prescription.exercises) {
          add(plan, "h3", label(lift.exerciseId, originalNames));
          for (const set of lift.sets) add(plan, "p", ui.metrics(set.targetMetrics));
        }
        if (entry.historyWarning) add(plan, "p", entry.historyWarning);
        explanations(plan, entry, { ...ui, names: originalNames });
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
        add(panel, "p", entry.seeded ? "Sample history" : entry.advanced === false ? "Program position kept" : entry.acceptedProgression ? "Progression accepted" : "Loads held");
        explanations(panel, entry.evaluation, ui);
      }
      if (entry.volumeDecision) add(panel, "p", "Volume · " + entry.volumeDecision.action + " · " + entry.volumeDecision.proposal.reason.replaceAll("_", " "));
    };
  }
}

export function progress(parent, athlete, { add, field, names }) {
  const unit = athlete.config.unit ?? "lb";
  const completed = athlete.entries.filter(e => e.completion);
  if (!completed.length) return add(parent, "p", "Complete a workout to see your trends.");
  const now = Date.now() + (athlete.offset ?? 0);
  const week = completed.filter(e => Date.parse(e.date) <= now && now - Date.parse(e.date) < 7 * 86400000);
  const planned = athlete.entries.filter(e => !e.manual && e.advanced !== false);
  add(parent, "h2", `${week.length} workouts in the last 7 days${athlete.planning ? " · goal " + (athlete.config.frequency ?? 3) : ""}`);
  if (planned.length) add(parent, "p", `${planned.filter(e => e.completion).length} of ${planned.length} resolved program sessions completed`);
  const groups = new Map();
  const lifts = new Map();
  const volume = [];
  for (const { date, completion, extras } of completed) {
    let sets = 0;
    for (const { exerciseId: id, sets: work } of completion.exercises) {
      const snapshot = extras?.find(item => item.id === id);
      const muscles = primaryMuscles(snapshot, id);
      for (const set of work.filter(s => s.status === "completed")) {
        sets++;
        for (const muscle of muscles) groups.set(muscle, (groups.get(muscle) ?? 0) + 1);
        const metric = code => set.actualMetrics.find(m => m.code === code)?.value;
        const load = metric("load");
        const reps = Number(metric("repetitions")?.amount);
        if (!load || !["lb", "kg"].includes(load.unit) || !(reps > 0)) continue;
        const weight = convert(load, unit);
        if (!lifts.has(id)) lifts.set(id, []);
        lifts.get(id).push({ date, weight, reps, name: snapshot?.name });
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
      for (const s of sets.toReversed()) add(list, "p", new Date(s.date).toLocaleDateString() + " · " +
        (s.name && s.name !== names[select.value] ? s.name + " · " : "") + s.weight + " " + unit + " × " + s.reps);
    };
    select.onchange();
  }
  add(parent, "h3", "Completed sets · last 12 workouts");
  bars(parent, volume.slice(-12));
  add(parent, "h3", "Primary muscles · all completed sets");
  add(parent, "p", "A set can count for multiple muscles. Unclassified exercises are omitted.");
  bars(parent, [...groups]);
}
