import { usualEquipmentField } from "./collection-ui.js";
import { guided, mainLifts, liftPolicy, laneId } from "./guided.js";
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
  const control = ui.button(parent, direction === "up" ? "↑" : "↓", move, "secondary");
  control.setAttribute("aria-label", label);
  control.title = label;
}

export function preferences(parent, ui, athlete, submit) {
  const { field, row, add, details, button, names } = ui;
  const current = athlete?.config;
  const c = current ?? {};
  const lanes = athlete?.lanes ?? {};
  if (!current) {
    add(parent, "h2", "Set up your training");
    add(parent, "p", "Choose a guided program for Today or track independently. Either way, you can start a separate rotation in Program → Program library. Each schedule keeps its own position and targets.");
  }
  const basic = row(parent);
  const name = field(basic, "Name", c.name ?? "Athlete");
  name.maxLength = 60;
  name.required = true;
  name.onfocus = () => { if (!current && name.value === "Athlete") name.select(); };
  if (!current) add(parent, "small", "Edit the name above to identify this athlete on this device.");
  const unit = field(basic, "Display loads", c.unit ?? "lb", { lb: "Pounds", kg: "Kilograms" });
  const restFields = parent => durationFields(parent, { field, add }, { amount: String(c.rest ?? 90), unit: "s" }, "Rest");
  const rest = current ? restFields(basic) : null;
  const gear = usualEquipmentField(parent, ui, athlete);
  function applyPreferences(input) {
    // The original config field remains a preset for older guided snapshots.
    const equipment = ["home", "full"].includes(gear.value) ? gear.value : c.equipment ?? "full";
    return submit({ ...input, equipment }, gear.value);
  }
  if (!current) button(parent, "Track without a program", () => applyPreferences({
    name: name.value, unit: unit.value, program: "manual", rest: 90,
  }));
  if (!current) add(parent, "h3", "Optional guided program for Today");
  const planRow = row(parent);
  const goal = field(planRow, "Primary goal", c.goal ?? "hypertrophy", { hypertrophy: "Build muscle", strength: "Build strength" });
  const program = field(planRow, "Program", c.program ?? "upper", { manual: "No program", upper: "Adaptive chest", split: "Upper / lower", "full-body": "Full body A / B" });
  const minutes = field(planRow, "Session minutes", c.minutes ?? 45);
  const frequency = field(planRow, "Sessions per week", c.frequency ?? 3);
  const guidance = add(parent, "p");
  guidance.role = "status";
  const methodRow = row(parent);
  const policies = add(parent, "div");
  const edits = new Map();
  function policyFields() {
    policies.replaceChildren();
    const key = program.value;
    for (const id of mainLifts(key)) {
      const saved = liftPolicy(c, id);
      const accepted = lanes[laneId(c, id, "rpe")]?.data.exercises
        .find(item => item.exerciseId === id)?.estimatedOneRepMax;
      const initial = c.program === key || c.progressions?.[id] || c.estimate !== undefined ? saved
        : guided[key].defaults?.[id] ?? { method: "double" };
      const draft = edits.get(key + "/" + id) ?? { ...initial };
      edits.set(key + "/" + id, draft);
      const fields = row(policies);
      const method = field(fields, "Progression for " + names[id], draft.method, {
        rpe: "RPE top set & backoffs", double: "Double progression",
      });
      method.onchange = () => {
        draft.method = method.value;
        renderEstimate();
      };
      const seed = add(fields, "div");
      function renderEstimate() {
        seed.replaceChildren();
        seed.hidden = draft.method !== "rpe";
        if (seed.hidden) return;
        if (accepted) {
          add(seed, "small", "Using your accepted estimated max for " + names[id] + ".");
          draft.estimate ??= +Number(accepted.amount).toFixed(4);
          return;
        }
        const target = unit.value;
        const estimate = field(seed, names[id] + " starting max (" + target + ")", 0);
        estimate.value = draft.estimate == null ? "" : convert({ amount: draft.estimate, unit: "lb" }, target, 4);
        estimate.oninput = () => {
          const boundary = [10, 1500].find(amount => convert({ amount, unit: "lb" }, target, 4) === +estimate.value);
          draft.estimate = estimate.value ? boundary ?? +convert({ amount: estimate.value, unit: target }, "lb", 4).toFixed(4) : null;
        };
      }
      renderEstimate();
    }
  }
  function readPolicies() {
    return Object.fromEntries(mainLifts(program.value).map(id => {
      const { method, estimate } = edits.get(program.value + "/" + id);
      if (method === "double") return [id, { method }];
      if (!Number.isFinite(estimate) || estimate < 10 || estimate > 1500) {
        const bounds = [10, 1500].map(amount => convert({ amount, unit: "lb" }, unit.value, 4));
        throw new Error("Enter a starting max for " + names[id] + " between " + bounds.join(" and ") + " " + unit.value + " or choose double progression.");
      }
      return [id, { method, estimate }];
    }));
  }
  const experience = field(methodRow, "Experience", c.experience ?? "", {
    "": "Unspecified", novice: "New", intermediate: "Intermediate", advanced: "Advanced",
  });
  const methodGuide = add(parent, "p");
  methodGuide.textContent = "RPE uses a one-rep max to set the first target of 5 reps at effort 8 out of 10, followed by lighter sets. Double progression builds from 8 to 12 reps before adding weight. Each method keeps its own targets.";
  const more = details(parent, "Schedule, exercises & progression");
  const options = row(more);
  const fly = field(options, "Fly preference", c.fly ?? "either", flyOptions);
  const sessions = field(options, "Build sessions per role", c.sessions ?? 4);
  const duration = rest ?? restFields(options);
  add(more, "p", "Choose 1–12 rounds of the listed workouts before a lighter session. Preferred days are reminders. You can train whenever you’re ready.");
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
    if (!current) {
      apply.textContent = manual ? "Create athlete without a program" : "Create athlete & start guided program";
      outcome.textContent = manual ? "No schedule or workout will start." :
        program.selectedOptions[0].textContent + " will open at session 1 on Today. Recording begins only when you accept a workout.";
    }
    for (const input of [goal, minutes, frequency]) input.parentElement.hidden = manual;
    methodRow.hidden = policies.hidden = methodGuide.hidden = more.hidden = manual;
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
      ? ` ${count} build workout${count === 1 ? "" : "s"}, then a deload with two sets each of ${guided[program.value].deload.map(id => names[id]).join(", ")}.` : "";
    guidance.textContent = plan[program.value] + cycle + " Check estimated time on Today before starting.";
  }
  program.onchange = () => { policyFields(); describe(); };
  unit.onchange = policyFields;
  policyFields();
  minutes.oninput = sessions.oninput = describe;
  if (current) add(parent, "p", "Equipment and time limits shape the next guided workout without advancing the schedule. Library rotations keep their own position.");
  const outcome = current ? null : add(parent, "p");
  if (current && c.program !== "manual") add(parent, "p", "Changing the guided program, build length, progression method or starting estimate starts a new cycle at session 1 with a new volume window. History and accepted loads stay intact. Estimates apply before the first accepted progression.");
  const apply = button(parent, "Save preferences", () => {
    const restSeconds = Number(duration.read()?.amount);
    if (!Number.isInteger(restSeconds) || restSeconds < 1 || restSeconds > 1800) {
      throw new Error("Enter 1–1800 whole seconds for rest.");
    }
    if (program.value === "manual") return applyPreferences({ ...c, name: name.value, unit: unit.value, program: "manual", rest: restSeconds });
    for (const [input, max] of [[frequency, 7], [minutes, 240]]) {
      if (!Number.isInteger(+input.value) || +input.value < 1 || +input.value > max) {
        throw new Error(`Enter 1–${max} for ${input.parentElement.textContent}.`);
      }
    }
    return applyPreferences({ name: name.value, program: program.value, goal: goal.value,
      progressions: readPolicies(), minutes: +minutes.value, sessions: +sessions.value, unit: unit.value,
      frequency: +frequency.value, experience: experience.value, fly: program.value === "full-body" ? "either" : fly.value,
      days: boxes.filter(box => box.checked).map(box => box.value), rest: restSeconds });
  });
  describe();
}

export function profile(config) {
  return {
    goals: { primary: { id: config.goal } },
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

export function convert({ amount, unit }, target, precision = 2) {
  if (unit === target || !["kg", "lb"].includes(unit)) return Number(amount);
  return +(+amount * (unit === "lb" ? 0.45359237 : 1 / 0.45359237)).toFixed(precision);
}

// Library policies compare whole grams, including when a logged metric
// already uses kilograms but has more than three decimal places.
export function rotationKilograms(value) {
  return value.unit === "kg" ? +Number(value.amount).toFixed(3) : convert(value, "kg", 3);
}

// Avoid displaying 50 lb as 50.001 lb after a policy rounds it to 22.680 kg.
// Use a third decimal only when needed to recover the original gram count.
export function rotationLoad(value, unit) {
  const short = convert(value, unit);
  if (value.unit !== "kg" || unit === "kg" || rotationKilograms({ amount: short, unit }) === +value.amount) return short;
  return convert(value, unit, 3);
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
export function elapsedMilliseconds(completion, entry) {
  return entry?.tracked?.timing?.elapsedMs ?? (entry?.historical ? entry.elapsedMs :
    Date.parse(completion.completedAt) - Date.parse(completion.startedAt));
}

export function summary(parent, completion, { add, names: current, metrics }, entry) {
  const names = recordedNames(entry, current);
  const tracked = entry?.tracked;
  if (entry?.templateName) add(parent, "small", "Template · " + entry.templateName);
  const count = completion.exercises.reduce((n, e) => n + e.sets.filter(s => s.status !== "skipped").length, 0);
  const time = ms => Number.isFinite(ms) && ms >= 0
    ? formatDuration({ amount: String(Math.floor(ms / 1000)), unit: "s" }) : "unavailable";
  add(parent, "p", count + " sets logged · Active " + time(tracked?.timing?.activeMs ?? entry?.activeMs) +
    " · Elapsed " + time(elapsedMilliseconds(completion, entry)));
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
