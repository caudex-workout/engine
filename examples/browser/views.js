import { records } from "@caudex-workout/exercise-catalog";

const recordById = new Map(records.map(record => [record.id, record]));
const weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"];
const flyOptions = {
  either: "Automatic", "only-db": "Exclude cable fly", "only-cable": "Exclude dumbbell fly", none: "No fly work",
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
  const rest = current ? field(basic, "Rest seconds", c.rest ?? 90) : null;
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
  const duration = rest ?? field(options, "Rest seconds", 90);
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
    if (!Number.isInteger(+duration.value) || +duration.value < 1 || +duration.value > 1800) {
      throw new Error("Enter 1–1800 whole seconds for rest.");
    }
    if (program.value === "manual") return submit({ ...c, name: name.value, unit: unit.value, program: "manual", rest: +duration.value });
    for (const [input, max] of [[frequency, 7], [minutes, 240]]) {
      if (!Number.isInteger(+input.value) || +input.value < 1 || +input.value > max) {
        throw new Error(`Enter 1–${max} for ${input.parentElement.textContent}.`);
      }
    }
    return submit({ name: name.value, program: program.value, goal: goal.value, equipment: gear.value,
      estimate: +estimate.value, minutes: +minutes.value, sessions: +sessions.value, unit: unit.value,
      frequency: +frequency.value, experience: experience.value, fly: fly.value, method: method.value,
      days: boxes.filter(box => box.checked).map(box => box.value), rest: +duration.value });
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
    const summary = e.summary || e.message;
    const exercise = names[e.subject?.exerciseId];
    return exercise && summary ? exercise + " · " + summary : summary;
  }).filter(Boolean))];
  // Structural ordering traces belong in the laboratory.
  if (messages[0]?.includes("exercise-slot order")) messages.shift();
  if (!messages.length) return;
  add(parent, "p", messages.shift());
  if (messages.length) {
    const panel = details(parent, "Why this decision?");
    for (const message of messages) add(panel, "p", message);
  }
}

export function recordedNames(entry, names) {
  const saved = Object.fromEntries((entry?.extras ?? []).map(item => [item.id, item.name]));
  return { ...names, ...saved };
}

export const label = (id, names) => names[id] ?? recordById.get(id)?.name ?? id;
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
