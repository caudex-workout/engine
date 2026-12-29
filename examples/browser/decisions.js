import { chestMain } from "./guided.js";
import { convert } from "./views.js";

export function progressionChanges(parent, proposals, accepted, { add, metrics, names }) {
  function target(item) {
    if (!item) return "Starting prescription";
    const load = metrics([{ code: "load", value: item.estimatedOneRepMax ?? item.load }]);
    return item.estimatedOneRepMax ? "Estimated max " + load : load + " × " + item.targetRepetitions + " reps";
  }
  for (const { stateId, state } of proposals) {
    for (const item of state.data?.exercises ?? []) {
      const before = accepted?.[stateId]?.data.exercises.find(e => e.exerciseId === item.exerciseId);
      const change = accepted ? target(before) + " → " : "";
      add(parent, "p", (names[item.exerciseId] ?? item.exerciseId) + " · " + change + target(item));
    }
  }
}

export function editTargets(parent, exercise, exerciseIndex, { details, add, row, field }, unit = "lb") {
  const panel = details(parent, "Edit targets");
  add(panel, "small", "Changes apply when you start. The original prescription stays in History.");
  const readers = exercise.sets.map((set, setIndex) => {
    const fields = row(panel);
    const initial = set.targetMetrics.map(m => convert(m.value, unit));
    const controls = set.targetMetrics.map(({ code }, i) => {
      const label = code === "repetitions" ? "reps" : code === "load" ? "load (" + unit + ")" : code.toUpperCase();
      return field(fields, "Set " + (setIndex + 1) + " " + label, initial[i]);
    });
    return () => {
      if (controls.every((input, i) => input.value === String(initial[i]))) return [];
      const targetMetrics = set.targetMetrics.map(({ code, value }, i) => {
        const amount = controls[i].value;
        if (amount === String(initial[i])) return set.targetMetrics[i];
        if (!/^\d+(\.\d+)?$/.test(amount) || (code === "repetitions" && (!Number.isInteger(+amount) || +amount < 1)) ||
            (["rpe", "rir"].includes(code) && +amount > 10)) {
          throw new Error("Check your targets. Use positive whole reps, non-negative loads and effort from 0 to 10.");
        }
        return { code, value: { unit: code === "load" ? unit : value.unit, amount } };
      });
      return [{ exerciseIndex, setIndex, targetMetrics }];
    };
  });
  return () => readers.flatMap(read => read());
}

export function explainPrescription(parent, exercise, athlete, { add, metrics, details }) {
  const { exerciseId, sets } = exercise;
  const { context, realization } = athlete.preview;
  const top = sets.some(set => set.kind === "top");
  const required = realization ? exerciseId === chestMain : context.intent.program.exercises.some(e => e.exerciseId === exerciseId);
  const reason = context.intent.phase === "deload" ? "Scheduled deload · two sets per lift reduce work after the build."
    : realization && ["fly", "db-fly"].includes(exerciseId) ? "Optional chest work selected within today’s time, equipment and volume limits."
    : !required ? "Optional support work fits after the main lifts."
    : "Required by the " + context.intent.roleId + " session.";
  add(parent, "p", reason + (top ? " Rate the hardest set out of 10, then use lighter backoff sets."
    : " Build reps at the same load before increasing weight."));
  const previous = athlete.entries.findLast(e => e.completion && e.prescription?.exercises.some(l => l.exerciseId === exerciseId));
  if (!previous) return;
  const prior = previous.prescription.exercises.find(l => l.exerciseId === exerciseId);
  const describe = list => list.map(s => metrics(s.targetMetrics)).join(" / ");
  if (describe(prior.sets) === describe(sets)) {
    add(parent, "small", "Same targets as last prescribed.");
  } else {
    const panel = details(parent, "Changed since last prescription · " + prior.sets.length + " → " + sets.length + " sets");
    for (const set of prior.sets) add(panel, "p", "Previously · " + metrics(set.targetMetrics));
  }
}
