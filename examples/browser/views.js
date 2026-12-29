import { durationFields, formatDuration } from "./duration.js";
import { records } from "@caudex-workout/exercise-catalog";

const recordById = new Map(records.map(record => [record.id, record]));
const weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"];
const flyOptions = {
  either: "Automatic", "only-db": "Exclude cable fly", "only-cable": "Exclude dumbbell fly", none: "No fly work",
};
export const excluded = choice => ({
  "only-db": ["fly"], "only-cable": ["db-fly"], none: ["fly", "db-fly"],
})[choice] ?? [];

export function moveButton(parent, ui, item, direction, move) {
  const label = "Move " + item + " " + direction;
  const control = ui.button(parent, label, move, "secondary");
  const arrow = ui.add(control, "span", direction === "up" ? "↑ " : "↓ ");
  arrow.setAttribute("aria-hidden", "true");
  control.prepend(arrow);
}

export function preferences(parent, { field, row, add, details, button }, current, submit) {
  const c = current ?? {};
  if (!current) {
    add(parent, "h2", "Set up your training");
    add(parent, "p", "Choose a guided program for Today or track independently. Either way, you can start a separate rotation in Program → Program library. Each schedule keeps its own position and targets.");
  }
  const basic = row(parent);
  const name = field(basic, "Name", c.name ?? "Athlete");
  const unit = field(basic, "Display loads", c.unit ?? "lb", { lb: "Pounds", kg: "Kilograms" });
  const restFields = parent => durationFields(parent, { field, add }, { amount: String(c.rest ?? 90), unit: "s" }, "Rest");
  const rest = current ? restFields(basic) : null;
  if (!current) button(parent, "Track without a program", () => submit({
    name: name.value, unit: unit.value, program: "manual", rest: 90,
  }));
  if (!current) add(parent, "h3", "Optional guided program for Today");
  const planRow = row(parent);
  const goal = field(planRow, "Primary goal", c.goal ?? "hypertrophy", { hypertrophy: "Build muscle", strength: "Build strength" });
  const program = field(planRow, "Program", c.program ?? "upper", { manual: "No program", upper: "Adaptive chest", split: "Upper / lower", "full-body": "Full body A / B" });
  const gear = field(planRow, "Usual equipment", c.equipment ?? "full", { full: "Full gym", home: "Home gym" });
  const estimate = field(planRow, "Bench estimated max (lb)", c.estimate ?? 135);
  const minutes = field(planRow, "Session minutes", c.minutes ?? 45);
  const frequency = field(planRow, "Sessions per week", c.frequency ?? 3);
  const guidance = add(parent, "p");
  guidance.role = "status";
  const methodRow = row(parent);
  const method = field(methodRow, "Bench progression", c.method ?? "rpe", {
    rpe: "RPE top set & backoffs", double: "Double progression",
  });
  const experience = field(methodRow, "Experience", c.experience ?? "", {
    "": "Unspecified", novice: "New", intermediate: "Intermediate", advanced: "Advanced",
  });
  const methodGuide = add(parent, "p");
  methodGuide.role = "status";
  const more = details(parent, "Schedule, exercises & progression");
  const options = row(more);
  const fly = field(options, "Fly preference", c.fly ?? "either", flyOptions);
  const sessions = field(options, "Build sessions per role", c.sessions ?? 4);
  const duration = rest ?? restFields(options);
  add(more, "p", "Choose 1–12 rounds of the listed workouts before a two-set bench deload. Preferred days are reminders. You can train whenever you’re ready.");
  add(more, "p", "Mark preferred or excluded lifts in Exercises. Fine-tune your equipment and weight increments in Settings.");
  const days = row(more);
  const boxes = weekdays.map(day => {
    const box = field(days, day, day);
    box.type = "checkbox";
    box.checked = c.days?.includes(day) ?? false;
    return box;
  });
  function describe() {
    const manual = program.value === "manual";
    for (const input of [goal, gear, estimate, minutes, frequency]) input.parentElement.hidden = manual;
    methodRow.hidden = methodGuide.hidden = more.hidden = manual;
    if (manual) {
      guidance.textContent = "Track independently. Choose a program here whenever you want recommendations.";
      return;
    }
    const full = program.value === "full-body";
    fly.parentElement.hidden = full;
    const plan = {
      upper: "Bench press with optional cable or dumbbell fly work. Report recovery to review changes in chest volume.",
      split: "Alternate chest work with squats and Romanian deadlifts. Optional rows and presses support upper days, calf raises and lunges support lower days.",
      "full-body": "Alternate squat, bench and row with Romanian deadlift, shoulder press and row. Add a short complementary hinge or squat when time allows.",
    };
    const count = +sessions.value * (program.value === "upper" ? 1 : 2);
    const cycle = Number.isInteger(+sessions.value) && +sessions.value >= 1 && +sessions.value <= 12
      ? ` ${count} build workout${count === 1 ? "" : "s"}, then one bench deload.` : "";
    guidance.textContent = plan[program.value] + cycle + " Check estimated time on Today before starting.";
    methodGuide.textContent = (method.value === "rpe"
      ? "Bench for 5 reps at effort 8 out of 10, then do lighter sets at 90% of that load. Your starting max sets the first target. Record effort to update it."
      : "Build from 8 to 12 reps before adding weight and returning to 8. Bench starts at 45 lb. Each bench method keeps its own progress.")
      + " Other lifts use double progression.";
  }
  program.onchange = method.onchange = describe;
  minutes.oninput = sessions.oninput = describe;
  describe();
  if (current && c.program !== "manual") add(parent, "p", "Equipment and session minutes keep your place. Changing the guided program, build length, bench method or starting estimate starts a new cycle at session 1 with a new volume window. History and accepted loads stay intact. Estimates apply before the first accepted progression.");
  button(parent, current ? "Save preferences" : "Create athlete", () => {
    const restSeconds = Number(duration.read()?.amount);
    if (!Number.isInteger(restSeconds) || restSeconds < 1 || restSeconds > 1800) {
      throw new Error("Enter 1–1800 whole seconds for rest.");
    }
    if (program.value === "manual") return submit({ ...c, name: name.value, unit: unit.value, program: "manual", rest: restSeconds });
    for (const [input, max] of [[frequency, 7], [minutes, 240]]) {
      if (!Number.isInteger(+input.value) || +input.value < 1 || +input.value > max) {
        throw new Error(`Enter 1–${max} for ${input.parentElement.textContent}.`);
      }
    }
    return submit({ name: name.value, program: program.value, goal: goal.value, equipment: gear.value,
      estimate: +estimate.value, minutes: +minutes.value, sessions: +sessions.value, unit: unit.value,
      frequency: +frequency.value, experience: experience.value, fly: fly.value, method: method.value,
      days: boxes.filter(box => box.checked).map(box => box.value), rest: restSeconds });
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
    if (code === "assistance") return amount + " " + unit + " assistance";
    if (code === "load") return amount + " " + unit;
    if (code === "repetitions") return amount + " reps";
    if (code === "duration") return formatDuration(value);
    if (code === "distance") return amount + " " + value.unit;
    return code.toUpperCase() + " " + amount;
  }).join(" · ");
}

export function convert({ amount, unit }, target) {
  if (unit === target || !["kg", "lb"].includes(unit)) return Number(amount);
  return +(+amount * (unit === "lb" ? 0.45359237 : 1 / 0.45359237)).toFixed(2);
}

const reasons = new Map([
  ["double_progression.prescribed.initial", "Start at the low end of the rep range and build up."],
  ["double_progression.prescribed.state_without_history", "Use your saved weight and rep target."],
  ["repetitions.increased.completed_target", "Meeting the target supports more reps at the same weight."],
  ["load.increased.rep_range_completed", "Reaching the top of the range supports more weight and fewer reps."],
  ["load.held.partial_completion", "Partial completion keeps the weight and rep target steady."],
  ["load.regressed.partial_completion", "A partial session prompted a lower target weight."],
  ["load.held.failed_completion", "The missed target keeps weight and reps steady."],
  ["load.regressed.failed_completion", "The missed target prompted a lower weight."],
  ["load.held.insufficient_successful_sets", "Complete more sets at the target before moving up."],
  ["load.held.equipment_limit", "Your equipment limits the weight change. Keep the same rep target."],
  ["load.selected.history_estimated_one_rep_max", "Your logged top set determined this weight."],
  ["load.selected.state_estimated_one_rep_max", "This weight uses your saved estimated max."],
  ["load.selected.initial_estimated_one_rep_max", "This weight uses your starting estimated max."],
  ["estimate.decreased.rpe_overshoot", "Higher effort than planned lowered the estimate from this set."],
  ["estimate.increased.rpe_undershoot", "Lower effort than planned raised the estimate from this set."],
  ["estimate.held.rpe_within_tolerance", "Effort was on target, so the estimate from this set stands."],
]);

export function explanations(parent, result, { add, details, names }) {
  const messages = new Set();
  for (const decision of result?.explanations ?? []) {
    if (decision.code === "program.strategy.fixed_session") continue;
    const reason = reasons.get(decision.code) ?? (decision.summary || decision.message);
    const exercise = names[decision.subject?.exerciseId];
    if (reason) messages.add(exercise ? exercise + " · " + reason : reason);
  }
  const [first, ...others] = messages;
  if (!first) return;
  add(parent, "p", first);
  if (others.length) {
    const panel = details(parent, "Why this decision?");
    for (const message of others) add(panel, "p", message);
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
  const span = Date.parse(completion.completedAt) - Date.parse(completion.startedAt);
  const time = ms => Number.isFinite(ms) && ms >= 0
    ? formatDuration({ amount: String(Math.floor(ms / 1000)), unit: "s" }) : "unavailable";
  add(parent, "p", count + " sets logged · Active " + time(tracked?.timing?.activeMs ?? entry?.activeMs) +
    " · Elapsed " + time(tracked?.timing?.elapsedMs ?? (entry?.historical ? entry.elapsedMs : span)));
  for (const [index, exercise] of completion.exercises.entries()) {
    add(parent, "h3", label(exercise.exerciseId, names));
    const member = tracked?.exercises[index];
    const duration = entry?.exerciseDurations?.[member?.id ?? entry.membershipIds?.[index]];
    if (duration) add(parent, "small", "Exercise duration · " + formatDuration(duration));
    if (member?.substitutedFrom) add(parent, "small", "Replaced " + label(member.substitutedFrom, names));
    if (tracked?.origin === "recommendation" && !tracked.prescription?.some(p => p.membershipId === member?.id)) {
      add(parent, "small", "Extra exercise");
    }
    for (const [i, set] of exercise.sets.entries()) {
      const suggested = entry?.dynamic?.[member?.sets[i]?.id]?.targetMetrics;
      if (suggested?.length && metrics(suggested) !== metrics(set.targetMetrics ?? [])) {
        add(parent, "small", "Originally suggested · " + metrics(suggested));
      }
      add(parent, "p", [set.kind, set.status, metrics(set.actualMetrics ?? [])].filter(Boolean).join(" · "));
      const source = entry?.durationSources?.[set.id];
      if (source) add(parent, "small", source === "measured" ? "Timed effort" : "Manually entered duration");
      if (set.targetMetrics?.length) add(parent, "small", "Planned · " + metrics(set.targetMetrics));
    }
  }
}
