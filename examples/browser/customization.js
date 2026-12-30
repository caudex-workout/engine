import { picker } from "./picker.js";
import { exerciseTargets } from "./targets.js";
import { editTargets, explainPrescription } from "./decisions.js";
import { applyChanges, includeExercise, measurementFields, newExercise, rememberProposal, reviseTargets, swapChanges, workoutCatalog } from "./training.js";

// Keep the recommendation immutable. Only append/remove extras at the tail of
// the program rows, so each original index still identifies its membership.
function draft(preview) {
  return preview.changes ?? preview.result.recommendation.exercises.map(() => ({}));
}

export function planned(preview, rows = draft(preview)) {
  return rows.map((row, i) => row.custom ?? preview.result.recommendation.exercises[i]);
}

function customExercise(ui, rows, exerciseId, index) {
  if (index === undefined && rows.length >= 128) throw new Error("This workout already has 128 exercises.");
  const plannedExercises = planned(ui.athlete.preview, rows).map((exercise, i) => ({
    exerciseId: exercise.exerciseId,
    sets: exercise.sets.map((set, j) => ({ ...set, targetMetrics: rows[i].overrides?.[j] ?? set.targetMetrics })),
  }));
  const proposal = exerciseTargets({ ...ui, plannedExercises }, exerciseId, index);
  return { exerciseId, ...proposal, sets: proposal.sets.length ? proposal.sets : [{ targetMetrics: [] }] };
}

export function addToPreview(ui, exerciseId) {
  const preview = ui.athlete.preview;
  const rows = draft(preview);
  rows.push({ custom: customExercise(ui, rows, exerciseId) });
  preview.changes = rows;
  return ui.save();
}

function customEditor(parent, exercise, ui) {
  const panel = ui.details(parent, "Edit targets");
  ui.add(panel, "small", "Optional for this workout. Leave all fields blank to record without a target.");
  const controls = exercise.sets.map((set, i) => {
    ui.add(panel, "strong", "Set " + (i + 1));
    const { fields, read } = measurementFields(panel, ui, set.targetMetrics, exercise.exerciseId);
    const initial = fields.map(input => input.value);
    return () => {
      if (fields.every((field, j) => field.value === initial[j])) return set.targetMetrics;
      return fields.some(input => input.value) ? read() : [];
    };
  });
  return () => controls.map(read => read());
}

export function customize(parent, ui) {
  const { add, athlete, button, details, metrics, names, save } = ui;
  const preview = athlete.preview;
  const originals = preview.result.recommendation.exercises;
  const rows = draft(preview);
  const exercises = planned(preview, rows);
  const selection = { ...ui, selectedIds: exercises.map(e => e.exerciseId) };
  const readers = [];
  function collect() {
    for (const read of readers) read();
    if (rows.some(row => row.custom || row.overrides)) preview.changes = rows;
    else delete preview.changes;
  }
  function change(index, next) {
    collect();
    if (rows[index].custom && rows[index].overrides &&
        !confirm("Discard the edited targets for this exercise? Other exercises will stay unchanged.")) return;
    if (!next) rows.splice(index, 1);
    else rows[index] = next();
    preview.changes = rows;
    return save();
  }

  for (const [index, exercise] of exercises.entries()) {
    const row = rows[index];
    const original = originals[index];
    const card = add(parent, "article");
    add(card, "h4", names[exercise.exerciseId] ?? exercise.exerciseId);
    if (row.custom) {
      add(card, "p", (original ? "Instead of " + names[original.exerciseId] : "Extra exercise") +
        " · Independent work. This won’t advance a program lift.");
      add(card, "p", row.custom.reason);
    } else explainPrescription(card, exercise, athlete, ui);
    const sets = exercise.sets.map((set, i) => {
      const targetMetrics = row.overrides?.[i] ?? set.targetMetrics;
      const rest = set.restDuration;
      const label = targetMetrics.length ? metrics(targetMetrics) : "No target · record as you go";
      const edited = JSON.stringify(targetMetrics) !== JSON.stringify(set.targetMetrics);
      add(card, "p", (edited ? "Your target · " : "") + label + (rest ? " · Rest " + rest.amount + " " + rest.unit : ""));
      if (edited && set.targetMetrics.length) add(card, "small", "Originally · " + metrics(set.targetMetrics));
      return { ...set, targetMetrics };
    });
    const displayed = { ...exercise, sets };
    const read = row.custom ? customEditor(card, displayed, ui) : editTargets(card, displayed, index, ui, athlete.config.unit);
    readers.push(() => {
      const targets = row.custom ? read() : sets.map(s => s.targetMetrics);
      if (!row.custom) for (const edit of read()) targets[edit.setIndex] = edit.targetMetrics;
      if (targets.some((metrics, i) => JSON.stringify(metrics) !== JSON.stringify(exercise.sets[i].targetMetrics))) {
        row.overrides = targets;
      } else delete row.overrides;
    });
    const swap = details(card, "Swap exercise");
    const choose = picker(swap, selection, exercise.exerciseId);
    button(swap, "Swap exercise", () => {
      const exerciseId = choose();
      return change(index, () => original?.exerciseId === exerciseId ? { overrides: row.originalOverrides } : {
        custom: customExercise(ui, rows, exerciseId, index),
        originalOverrides: row.custom ? row.originalOverrides : row.overrides,
      });
    }, "secondary");
    if (row.custom && original) button(card, "Restore " + names[original.exerciseId],
      () => change(index, () => ({ overrides: row.originalOverrides })), "secondary");
    if (!original) button(card, "Remove exercise", () => change(index), "secondary");
  }
  const panel = details(parent, "Add exercise");
  const choose = picker(panel, selection);
  button(panel, "Add exercise", () => {
    collect();
    return addToPreview(ui, choose());
  });
  button(parent, "Save preview edits", () => {
    collect();
    return save();
  }, "secondary");
  return collect;
}

export async function startCustomized({ athlete, engine, persistence, catalog }) {
  const { preview } = athlete;
  const rows = draft(preview);
  const training = athlete.training = {};
  for (const { exerciseId } of [...preview.result.recommendation.exercises, ...planned(preview, rows)]) {
    includeExercise(athlete, catalog, exerciseId);
  }
  // Start from the accepted prescription for attribution. The journal stages
  // these transitions and commits them together only once all edits succeed.
  const { workout, snapshot } = await engine.startProgramWorkout(preview.result, {
    catalog: workoutCatalog(athlete, catalog), scope: { hostScopeKey: athlete.id, athleteId: athlete.id },
  });
  const changes = [], edits = [];
  for (const [index, row] of rows.entries()) {
    if (row.custom) {
      const { exerciseId, sets } = row.custom;
      const member = workout.exercises[index];
      const membershipId = member?.id ?? crypto.randomUUID();
      changes.push(...(member ? swapChanges(member, exerciseId, sets, training)
        : newExercise(exerciseId, membershipId, sets, undefined, training)));
      rememberProposal(training, membershipId, row.custom);
    }
    row.overrides?.forEach((targetMetrics, setIndex) => edits.push({ exerciseIndex: index, setIndex, targetMetrics }));
  }
  delete training.selected;
  if (changes.length) {
    await persistence.saveActiveWorkout({ hostScopeKey: athlete.id, workoutId: workout.id,
      snapshot: applyChanges(engine, athlete, snapshot, workout.id, changes) }, workout.revision);
  }
  await reviseTargets(engine, athlete, persistence, workout.id, edits);
  athlete.workoutId = workout.id;
}
