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

  const earlier = athlete.entries.slice(0, index);
  const affected = athlete.entries.slice(index);
  const lanes = acceptedLoads(affected);
  const resetVolume = affected.some(e => e.cycle === athlete.cycle && e.volumeDecision);
  const name = definitions.find(item => item.id === exercise.exerciseId)?.name ?? exercise.exerciseId;
  const text = name + " · set " + (setIndex + 1) + " · " + before + " → " + describe(change);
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
  if (affected.some(e => e.rotation?.accepted)) impacts.push("Roll back rotation targets from this workout onward.");
  if (resetVolume) impacts.push("Roll back adaptive volume and review corrected evidence on Today.");
  if (athlete.preview) impacts.push("Discard the current preview and generate it again on Today.");
  if (athlete.planning) impacts.push("Your program position stays the same.");
  if (!confirm(text + "\n\n" + impacts.join(" "))) return;

  const duration = item => item.actualMetrics.find(metric => metric.code === "duration")?.value;
  const previousTime = duration(set);
  const nextTime = duration(change);
  if (!nextTime && entry.durationSources) delete entry.durationSources[set.id];
  else if (nextTime && (previousTime?.unit !== nextTime.unit || previousTime.amount !== nextTime.amount)) {
    (entry.durationSources ??= {})[set.id] = "manual";
  }
  entry.completion = completion;
  if (tracked) entry.tracked = tracked;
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
    if (!item.manual || item.volumeDecision) item.superseded = true;
    if (item.volumeDecision) {
      item.originalVolumeDecision = item.volumeDecision;
      delete item.volumeDecision;
    }
  }
  delete athlete.preview;
  (entry.corrections ??= []).push({ date: new Date().toISOString(), text: text.slice(0, 500) });
  await save();
}
