import {
  resolveNextSession, proposeProgramAdvancement, acceptCheckedProgramAdvancement,
} from "@caudex-workout/engine";
import { workoutCatalog } from "./training.js";

// Program position records which occurrences the athlete resolved. Only loads
// and adaptive volume depend on the results of those occurrences. Restore the
// last accepted values before the edit, without accepting proposals on replay.
export function acceptedLoads(entries) {
  const lanes = new Map();
  for (const entry of entries) {
    if (entry.superseded || !entry.acceptedProgression) continue;
    for (const lane of entry.evaluation?.progressionStateProposals ?? []) {
      lanes.set(lane.stateId, lane.state);
    }
  }
  return lanes;
}

export async function correctSet({ athlete, engine, catalog, save, metrics }, entry, exerciseIndex, setIndex, change) {
  const index = athlete.entries.indexOf(entry);
  if (index < 0 || athlete.pending || athlete.workoutId) {
    throw new Error("Finish or review the current session before correcting history.");
  }
  const exercise = entry.completion.exercises[exerciseIndex];
  const set = exercise.sets[setIndex];
  const describe = set => [set.status, metrics(set.actualMetrics)].filter(Boolean).join(" · ");
  const before = describe(set);
  const same = set.status === change.status && set.actualMetrics.length === change.actualMetrics.length &&
    set.actualMetrics.every(({ code, value }) => change.actualMetrics.some(m =>
      m.code === code && m.value.unit === value.unit && Number(m.value.amount) === Number(value.amount)));
  if (same) throw new Error("Change the outcome or a measurement first.");
  const definitions = workoutCatalog({ training: entry }, catalog);
  const tracked = structuredClone(entry.tracked);
  let completion;
  if (tracked) {
    const recorded = tracked.exercises[exerciseIndex].sets[setIndex];
    if (recorded.id !== set.id || !Number.isSafeInteger(tracked.revision + 1)) {
      throw new Error("Cannot safely revise this workout.");
    }
    tracked.revision++;
    Object.assign(recorded, change);
    const { outcome } = engine.completeForEvaluation({
      schemaVersion: 1, workout: tracked, catalog: definitions,
    });
    if (outcome.rejected) throw new Error(outcome.rejected[0].message);
    completion = outcome.accepted;
  } else {
    // Older backups predate retention of the full tracking snapshot.
    completion = structuredClone(entry.completion);
    Object.assign(completion.exercises[exerciseIndex].sets[setIndex], change);
  }
  engine.calculateVolume({ schemaVersion: 1, catalog: definitions, history: { workouts: [completion] } });

  const name = definitions.find(item => item.id === exercise.exerciseId)?.name ?? exercise.exerciseId;
  const text = name + " · set " + (setIndex + 1) + " · " + before + " → " + describe(change);
  if (!reconcile(athlete, index, definitions, text, "Program position stays the same.")) return;

  const duration = item => item.actualMetrics.find(metric => metric.code === "duration")?.value;
  const previousTime = duration(set);
  const nextTime = duration(change);
  if (!nextTime && entry.durationSources) delete entry.durationSources[set.id];
  else if (nextTime && (previousTime?.unit !== nextTime.unit || previousTime.amount !== nextTime.amount)) {
    (entry.durationSources ??= {})[set.id] = "manual";
  }
  entry.completion = completion;
  if (tracked) entry.tracked = tracked;
  (entry.corrections ??= []).push({ date: new Date().toISOString(), text: text.slice(0, 500) });
  await save(athlete);
}

// Invalidate the dependent suffix before replacing or removing its first row.
// Only explicit acceptances before the boundary can seed a future suggestion.
function reconcile(athlete, index, definitions, text, schedule) {
  const earlier = athlete.entries.slice(0, index);
  const affected = athlete.entries.slice(index);
  const lanes = acceptedLoads(affected);
  const resetVolume = affected.some(e => e.cycle === athlete.cycle && e.volumeDecision);
  const impacts = ["Progress and future suggestions will use the corrected history."];
  if (lanes.size) {
    const lifts = new Set();
    for (const state of lanes.values()) {
      for (const { exerciseId } of state.data?.exercises ?? []) {
        lifts.add(definitions.find(item => item.id === exerciseId)?.name ?? exerciseId);
      }
    }
    impacts.push("Restore the rep and weight targets you had before this workout for " +
      ([...lifts].join(", ") || "affected exercises") + ".");
  }
  if (affected.some(e => e.rotation?.accepted)) impacts.push("Roll back program targets from this workout onward.");
  if (resetVolume) impacts.push("Roll back adaptive volume and review corrected evidence on Today.");
  if (athlete.preview) impacts.push("Discard the current preview and generate it again on Today.");
  impacts.push(schedule, "This replaces the previous recovery copy. Undo in Settings restores the whole journal.");
  if (!confirm(text + "\n\n" + impacts.join(" "))) return false;
  const previous = acceptedLoads(earlier);
  for (const id of lanes.keys()) {
    if (previous.has(id)) athlete.lanes[id] = previous.get(id);
    else delete athlete.lanes[id];
  }
  if (resetVolume) {
    const prior = earlier.findLast(e => e.cycle === athlete.cycle && e.volumeDecision);
    if (prior) athlete.volume = prior.volumeDecision.accepted;
    else delete athlete.volume;
  }
  for (const item of affected) {
    if (item.rotation) item.rotation.superseded = true;
    if ((item.completion && !item.manual) || item.volumeDecision) item.superseded = true;
    if (item.volumeDecision) {
      if (item.originalVolumeDecision) (item.supersededVolumeDecisions ??= []).push(item.volumeDecision);
      else item.originalVolumeDecision = item.volumeDecision;
      delete item.volumeDecision;
    }
  }
  delete athlete.preview;
  return true;
}

export function associations({ planning, entries, activeProgramId }) {
  const options = { independent: "Independent or extra workout · no advancement" };
  if (activeProgramId === undefined && planning && !planning.state.completed) {
    const intent = resolveNextSession({ ...planning, occurrence: { id: "history-preview" } });
    options.current = planning.definition.displayName + " · session " +
      (planning.state.revision + 1) + " · " + intent.roleId + " · advance once";
  }
  for (const [i, entry] of entries.entries()) {
    if (!entry.completion && !entry.deleted && entry.intent && entry.advanced !== false) {
      options["missed:" + i] = "Replace miss · cycle " + entry.cycle + " · " + entry.intent.roleId +
        " · " + new Date(entry.date).toLocaleString() + " · no further advancement";
    }
  }
  return options;
}

function link(athlete, association, date, id) {
  const { planning, entries } = athlete;
  if (!Object.hasOwn(associations(athlete), association)) throw new Error("Choose a valid session.");
  if (association === "independent") {
    // Independent work before enrollment cannot be attributed to today's volume window.
    const cycle = planning && date.slice(0, 10) < planning.instance.startedOn ? null : athlete.cycle;
    return { record: { cycle, manual: true, phase: "unplanned" },
      schedule: "Independent workout. Your program stays in place." };
  }
  const current = association === "current";
  const index = current ? entries.length : Number(association.split(":")[1]);
  const resolved = e => !e.manual && e.advanced !== false;
  const before = entries.slice(0, index).findLast(resolved);
  const after = entries.slice(index + 1).find(resolved);
  if (before && Date.parse(before.date) >= Date.parse(date) ||
      after && Date.parse(after.date) <= Date.parse(date)) {
    throw new Error("Choose a time between the neighboring program turns or record independent work.");
  }
  if (!current) {
    const miss = entries[index];
    if (miss.cycle === athlete.cycle && date.slice(0, 10) < planning?.instance.startedOn) {
      throw new Error("This workout predates the missed session’s program. Choose independent work.");
    }
    return { index, record: { ...miss, advanced: true, originalMissDate: miss.date },
      schedule: "Replace the missed " + miss.intent.roleId + " session. No additional advancement." };
  }
  if (date.slice(0, 10) < planning.instance.startedOn) {
    throw new Error("This workout predates the current program. Choose independent work or an explicit miss.");
  }
  const intent = resolveNextSession({ ...planning, occurrence: { id } });
  const proposal = proposeProgramAdvancement({ ...planning, intent, status: "completed" });
  planning.state = acceptCheckedProgramAdvancement({ ...planning, intent, status: "completed", proposal });
  return { record: { cycle: athlete.cycle, intent, proposal, phase: intent.phase, advanced: true },
    schedule: "Complete " + intent.roleId + " and " + (planning.state.completed ? "finish this cycle."
      : "advance to session " + (planning.state.revision + 1) + ".") + " No new targets are accepted." };
}

function project(entry, draft, id, engine, catalog) {
  const { date, exercises, elapsedMs, activeMs, durationSources, exerciseDurations, extras, utcOffsetMinutes } = draft;
  const startedAt = new Date(Date.parse(date) - (elapsedMs ?? 0)).toISOString();
  Object.assign(entry, { date, elapsedMs, activeMs, durationSources, exerciseDurations, extras,
    utcOffsetMinutes, membershipIds: exercises.map(e => e.id) });
  const definitions = workoutCatalog({ training: entry }, catalog);
  const tracked = entry.tracked;
  if (tracked) {
    if (!Number.isSafeInteger(++tracked.revision)) throw new Error("Cannot safely revise this workout.");
    tracked.exercises = exercises;
    if (elapsedMs != null) {
      tracked.startedAt = startedAt;
      if (activeMs != null) tracked.timing = { elapsedMs, activeMs };
    }
    for (const exercise of exercises) for (const set of exercise.sets) {
      if (Date.parse(set.recordedAt) < Date.parse(tracked.startedAt)) {
        throw new Error("The workout must start before its recorded sets.");
      }
    }
    const { outcome } = engine.completeForEvaluation({ schemaVersion: 1, workout: tracked, catalog: definitions });
    if (outcome.rejected) throw new Error(outcome.rejected[0].message);
    entry.completion = outcome.accepted;
  } else {
    entry.completion = { id, startedAt, completedAt: date,
      exercises: exercises.map(({ id, ...exercise }) => exercise) };
  }
  engine.calculateVolume({ schemaVersion: 1, catalog: definitions, history: { workouts: [entry.completion] } });
}

export async function changeWorkout({ athlete, engine, catalog, save, clock }, original, draft) {
  const next = structuredClone(athlete);
  const { entries } = next;
  const index = athlete.entries.indexOf(original);
  if (athlete.pending || athlete.workoutId || (original && !entries[index]?.completion)) {
    throw new Error("Reload History and finish any open session first.");
  }
  const now = clock.now();
  if (original) {
    const entry = entries[index];
    const action = draft ? "Update" : "Delete";
    const text = action + " workout from " + new Date(entry.date).toLocaleString() + "?" +
      (draft ? "" : " Remove its sets from History, records, volume and recovery estimates." +
        (entry.rotation?.decision === "advance" || entry.advanced ? " This turn loses completion credit." : ""));
    if (draft) {
      project(entry, draft, entry.completion.id, engine, catalog);
      if (JSON.stringify(entry.completion) === JSON.stringify(original.completion) &&
          entry.activeMs === (original.tracked?.timing?.activeMs ?? original.activeMs) &&
          JSON.stringify(entry.exerciseDurations) === JSON.stringify(original.exerciseDurations ?? {})) {
        throw new Error("Change a workout detail first.");
      }
    }
    const schedule = "Resolved turns stay in place. Later workouts and prescriptions stay unchanged.";
    if (!reconcile(next, index, catalog, text, schedule)) return;
    if (draft) {
      (entry.corrections ??= []).push({ date: now, text: "Updated workout details" });
    } else if (entry.rotation || !entry.manual && entry.advanced !== false) {
      // Retain the schedule receipt even for a held visit that started a new rotation.
      const { cycle, date, rotation, intent, proposal, phase, advanced, manual, prescription } = entry;
      entries[index] = { cycle, date, rotation, intent, proposal, phase, advanced, manual, prescription,
        resolvedAt: entry.resolvedAt ?? entry.originalMissDate ?? (advanced ? entry.recordedAt : undefined),
        seeded: entry.seeded, deleted: true, deletedAt: now, superseded: true };
    } else entries.splice(index, 1);
  } else {
    const { date, association } = draft;
    const time = Date.parse(date);
    if (!Number.isFinite(time) || time > Date.parse(now)) throw new Error("Enter a past workout time.");
    if (entries.some(e => e.completion && Date.parse(e.date) === time)) {
      throw new Error("A workout already ends at that time. Edit it or choose a different time.");
    }
    const id = crypto.randomUUID();
    const linked = link(next, association, date, id);
    const record = { ...linked.record, historical: true, recordedAt: now, performance: "unknown", attribution: "unknown" };
    if (record.advanced) record.resolvedAt ??= record.originalMissDate ?? now;
    project(record, draft, id, engine, catalog);
    if (linked.index != null) entries.splice(linked.index, 1);
    const position = entries.findIndex(e => Date.parse(e.date) > time);
    const insert = position < 0 ? entries.length : position;
    if (!reconcile(next, insert, catalog, "Add previous session?", linked.schedule)) return;
    entries.splice(insert, 0, record);
  }
  await save(next);
}
