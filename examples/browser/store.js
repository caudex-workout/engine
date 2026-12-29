import { acceptedLoads } from "./corrections.js";
import { validateLibrary, validCustomProjection } from "./library.js";
import { validateEquipment } from "./equipment.js";
import { validateTemplates } from "./templates.js";
import { resolveNextSession, validateProgram, proposeProgramAdvancement } from "@caudex-workout/engine";
import { IndexedDbPersistenceAdapter } from "@caudex-workout/persistence-indexeddb";

const changed = "This athlete changed in another tab. Reload and check the latest workout before retrying.";

function read(request) {
  return new Promise((resolve, reject) => {
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error);
  });
}

function workoutOf(record) {
  return record?.snapshot.workouts?.find(w => w.id === record.workoutId);
}

export async function openStore(checkRuntime) {
  const request = indexedDB.open("caudex-journal-v1", 3);
  request.onupgradeneeded = event => {
    const db = request.result;
    const seals = db.createObjectStore("integrity");
    db.createObjectStore("recovery");
    if (!event.oldVersion) db.createObjectStore("athletes", { keyPath: "id" });
    else {
      const keys = request.transaction.objectStore("athletes").openKeyCursor();
      keys.onsuccess = () => {
        if (!keys.result) return;
        seals.put("legacy", keys.result.key);
        keys.result.continue();
      };
    }
  };
  const db = await new Promise((resolve, reject) => {
    let blocked = false;
    request.onblocked = () => {
      blocked = true;
      reject(new Error("Close older Caudex tabs and reload to upgrade your journal."));
    };
    read(request).then(connection => blocked ? connection.close() : resolve(connection), reject);
  });
  db.onversionchange = () => db.close();
  const legacy = new IndexedDbPersistenceAdapter({ databaseName: "caudex-journal-tracking-v1" });

  // A new stamp on every write also rejects stale tabs after deletion and
  // restoration of a backup containing the same numeric revision.
  async function commit(id, expected, next, replacing = false) {
    if (next && !Number.isSafeInteger(next.revision)) throw new Error("Revision limit reached. Changes not saved.");
    let digest;
    try {
      digest = next && await checksum(next);
      await new Promise((resolve, reject) => {
        const tx = db.transaction(["athletes", "integrity", "recovery"], "readwrite", { durability: "strict" });
        const store = tx.objectStore("athletes");
        const seals = tx.objectStore("integrity");
        const recovery = tx.objectStore("recovery");
        const current = store.get(id);
        const seal = seals.get(id);
        let failure;
        seal.onsuccess = () => {
          try {
            if (!!current.result !== !!expected || current.result?.revision !== expected?.revision ||
                current.result?.stamp !== expected?.stamp || seal.result !== known.get(id)?.seal ||
                (expected && JSON.stringify(current.result) !== known.get(id)?.serialized)) {
              throw new Error(changed);
            }
            if (next) {
              if (replacing && current.result && !damaged.has(id)) {
                recovery.put({ athlete: current.result, digest: seal.result }, id);
              }
              store.put(next);
              seals.put(digest, id);
            } else {
              store.delete(id);
              seals.delete(id);
              recovery.delete(id);
            }
          } catch (error) {
            failure = error;
            tx.abort();
          }
        };
        tx.oncomplete = resolve;
        tx.onabort = () => reject(failure ?? tx.error ?? new Error("Write interrupted."));
      });
    } catch (error) {
      if (error.message === changed) throw error;
      throw new Error(error.name === "QuotaExceededError"
        ? "Changes not saved. Storage quota exceeded. Free space and retry."
        : "Changes not saved. Check browser storage and reload before retrying.");
    }
    if (next) remember(next, digest);
    else known.delete(id);
  }

  const known = new Map();
  const damaged = new Set();
  const validated = new Map();
  function remember(row, seal) {
    known.set(row.id, { revision: row.revision, stamp: row.stamp, name: row.config?.name,
      seal, serialized: JSON.stringify(row) });
  }

  async function replace(data) {
    const previous = known.get(data.id);
    if (!confirm(previous
      ? "Replace all local data for " + (previous.name || data.id) + " with this backup, including any current workout?"
      : "Restore " + data.config.name + " as a local athlete?")) return;
    const revision = Number.isSafeInteger(previous?.revision) ? previous.revision + 1 : 1;
    await commit(data.id, previous, { ...data, stamp: crypto.randomUUID(), revision }, true);
    return data.id;
  }

  // Engine calls may span multiple promises. Stage their tracking changes
  // until the host can atomically commit the workout, proposal and cursor.
  const staged = new Map();

  const persistence = {
    async loadActiveWorkout(scope, id) {
      const record = staged.get(scope);
      return record?.workoutId === id ? structuredClone(record) : null;
    },
    async saveActiveWorkout(record, expectedRevision) {
      const before = staged.get(record.hostScopeKey);
      const after = workoutOf(record);
      if (before && before.workoutId !== record.workoutId ||
          (workoutOf(before)?.revision ?? null) !== expectedRevision ||
          after?.scope.hostScopeKey !== record.hostScopeKey || !Number.isSafeInteger(after.revision)) {
        throw new Error(changed);
      }
      staged.set(record.hostScopeKey, structuredClone(record));
    },
  };

  return {
    persistence,
    damaged,
    async stale(id) {
      const row = await read(db.transaction("athletes").objectStore("athletes").get(id));
      return JSON.stringify(row) !== known.get(id)?.serialized;
    },
    async list() {
      const tx = db.transaction(["athletes", "integrity", "recovery"]);
      const [rows, seals, backups, keys] = await Promise.all([
        read(tx.objectStore("athletes").getAll()),
        read(tx.objectStore("integrity").getAll()),
        read(tx.objectStore("recovery").getAllKeys()),
        read(tx.objectStore("integrity").getAllKeys()),
      ]);
      const integrity = new Map(keys.map((key, i) => [key, seals[i]]));
      known.clear();
      damaged.clear();
      staged.clear();
      const valid = [];
      for (const row of rows) {
        const seal = integrity.get(row.id);
        try {
          remember(row, seal);
          if (seal === "legacy") {
            // Retry interrupted split-database upgrades without deleting the source.
            const next = { ...row, stamp: crypto.randomUUID() };
            if (row.workoutId && !row.tracking) next.tracking = await legacy.loadActiveWorkout(row.id, row.workoutId);
            validateAthlete(next);
            checkRuntime(next);
            await commit(row.id, row, next);
            Object.assign(row, next);
          } else {
            check(seal === await checksum(row));
            // Recheck compatibility on cold launch or a write from another instance.
            if (validated.get(row.id) !== seal) {
              validateAthlete(row);
              checkRuntime(row);
            }
          }
          validated.set(row.id, known.get(row.id).seal);
        } catch (error) {
          if (error.message === changed || error.message?.includes("not saved")) throw error;
          damaged.add(row.id);
          continue;
        }
        valid.push(row);
        if (row.tracking) staged.set(row.id, row.tracking);
      }
      this.backups = backups;
      return valid;
    },
    async undo(id) {
      const copy = await read(db.transaction("recovery").objectStore("recovery").get(id));
      check(copy?.athlete.id === id && copy.digest === await checksum(copy.athlete));
      validateAthlete(copy.athlete);
      checkRuntime(copy.athlete);
      return replace(copy.athlete);
    },
    async export(id) {
      const row = await read(db.transaction("athletes").objectStore("athletes").get(id));
      if (!row || JSON.stringify(row) !== known.get(id)?.serialized) throw new Error(changed);
      return row;
    },
    async save(athlete) {
      const tracking = staged.get(athlete.id);
      if (athlete.workoutId && tracking?.workoutId !== athlete.workoutId) throw new Error(changed);
      const next = { ...athlete, revision: (athlete.revision ?? 0) + 1, stamp: crypto.randomUUID() };
      if (athlete.workoutId) next.tracking = tracking;
      else delete next.tracking;
      await commit(athlete.id, known.has(athlete.id) ? athlete : undefined, next);
      validated.set(next.id, known.get(next.id).seal);
      athlete.stamp = next.stamp;
      if (!athlete.workoutId) staged.delete(athlete.id);
    },
    async restore(file) {
      let data;
      try {
        data = await decodeBackup(file);
        checkRuntime(data);
      } catch { throw new Error("Invalid or incompatible Caudex backup. No data was replaced."); }
      return replace(data);
    },
    remove: athlete => commit(athlete.id, athlete, null),
  };
}

async function checksum(data) {
  const bytes = new TextEncoder().encode(JSON.stringify(data));
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return Array.from(new Uint8Array(digest), b => b.toString(16).padStart(2, "0")).join("");
}

function check(valid) {
  if (!valid) throw new Error("Invalid or incompatible Caudex backup. No data was replaced.");
}

function checkExercises(exercises, tracking = false) {
  check(Array.isArray(exercises));
  const memberships = new Set();
  for (const exercise of exercises) {
    check(typeof exercise.exerciseId === "string" && exercise.exerciseId && Array.isArray(exercise.sets));
    const sets = new Set();
    if (tracking) {
      check(typeof exercise.id === "string" && exercise.id && !memberships.has(exercise.id));
      memberships.add(exercise.id);
    }
    for (const set of exercise.sets) {
      if (tracking) {
        check(typeof set.id === "string" && set.id && !sets.has(set.id));
        sets.add(set.id);
      }
      check(["completed", "partial", "failed", "skipped"].includes(set.status) || tracking && set.status === "open");
      check(Array.isArray(set.actualMetrics) || tracking && set.actualMetrics == null);
      for (const metric of [...(set.targetMetrics ?? []), ...(set.actualMetrics ?? [])]) {
        check(typeof metric.code === "string" && typeof metric.value.unit === "string" &&
          typeof metric.value.amount === "string" && metric.value.amount.trim() && Number.isFinite(Number(metric.value.amount)));
      }
    }
  }
}

function checkCatalog(items = [], exercises = [], customIds) {
  check(Array.isArray(items) && items.length <= 4096);
  const ids = new Set();
  for (const item of items) {
    check(typeof item.id === "string" && item.id && !ids.has(item.id) &&
      typeof item.name === "string" && item.name.trim() &&
      [item.equipmentIds, item.movementTags].every(list => Array.isArray(list ?? []) &&
        (list ?? []).every(id => typeof id === "string")) &&
      Array.isArray(item.muscleContributions ?? []) && (item.muscleContributions ?? []).every(c =>
        typeof c.muscleId === "string" && ["primary", "secondary"].includes(c.role)));
    if (item.id.startsWith("custom:")) check(customIds.has(item.id) && validCustomProjection(item));
    ids.add(item.id);
  }
  for (const { exerciseId } of exercises) {
    if (exerciseId.startsWith("custom:")) check(ids.has(exerciseId));
  }
}

export async function decodeBackup(file) {
  check(file.size <= 128 * 1024 * 1024);
  const { format, version, athlete, sha256 } = JSON.parse(await file.text());
  check(format === "caudex-training" && [1, 2].includes(version) && sha256 === await checksum(athlete));
  if (version === 1) check(!(athlete.customExercises ?? []).some(item => item.knowledge !== undefined));
  return validateAthlete(athlete);
}

function checkRotation(rotation, customIds) {
  const { before, next, selection, accepted, decision, evaluation, prescription, members } = rotation;
  check([1, 2].includes(selection.version) && selection.version === before.definition.version && typeof selection.equipment === "string" &&
    typeof selection.id === "string" && selection.id === before.definition.id.bytes &&
    before.instance_id.bytes && before.instance_id.bytes === next.instance_id.bytes &&
    before.definition.fingerprint === next.definition.fingerprint &&
    Number.isSafeInteger(before.revision) && before.revision >= 0 && next.revision === before.revision + 1 &&
    Number.isInteger(rotation.minutes) && rotation.minutes >= 1 && rotation.minutes <= 240 &&
    (rotation.definitionMinutes === undefined || (Number.isInteger(rotation.definitionMinutes) &&
      rotation.definitionMinutes >= 1 && rotation.definitionMinutes <= 240)) &&
    (rotation.nextRole === undefined || (typeof rotation.nextRole === "string" && rotation.nextRole.length <= 256)) &&
    [undefined, "hold", "advance"].includes(decision));
  checkPrescription(prescription);
  checkCatalog(rotation.catalog, prescription.exercises, customIds);
  check(members.length === prescription.exercises.length && members.every((m, i) =>
    m.membershipId && m.exerciseId === prescription.exercises[i].exerciseId));
  if (accepted) check(decision === "advance" && evaluation?.ok && evaluation.progressionStateProposals.length);
  for (const { stateId, state } of evaluation?.progressionStateProposals ?? []) {
    check(prescription.exercises.some(e => e.programming.stateId === stateId &&
      e.exerciseId === state.data.exerciseId && e.programming.config.family === state.data.family));
  }
}

function checkPrescription(prescription) {
  check(Array.isArray(prescription.exercises));
  for (const exercise of prescription.exercises) {
    check(typeof exercise.exerciseId === "string" && Array.isArray(exercise.sets) &&
      exercise.sets.every(set => Array.isArray(set.targetMetrics) && set.targetMetrics.every(m =>
        m.code && m.value?.unit && typeof m.value.amount === "string" && Number.isFinite(Number(m.value.amount)))));
  }
}

function checkTiming(workout, record) {
  const timing = workout?.timing;
  if (timing != null) {
    check(Number.isSafeInteger(timing.elapsedMs) && Number.isSafeInteger(timing.activeMs) &&
      timing.activeMs >= 0 && timing.elapsedMs >= timing.activeMs);
    if (workout.completedAt) check(timing.elapsedMs === Date.parse(workout.completedAt) - Date.parse(workout.startedAt));
  }
  const source = value => value === "manual" || value === "measured";
  for (const value of Object.values(record?.durationSources ?? {})) check(source(value));
  const draft = record?.draft;
  if (draft?.effortStartedAt != null) {
    check(workout?.status === "active" && Number.isSafeInteger(draft.effortStartedAt) &&
      Array.isArray(draft.values) && workout.exercises.some(exercise =>
        exercise.sets.some(set => set.id === draft.setId && set.status === "open")));
  }
  for (const saved of Object.values(record?.setDrafts ?? {})) {
    check(saved.effortStartedAt == null && Array.isArray(saved.values));
  }
}

function checkIndependentTargets(record) {
  for (const proposal of Object.values(record?.independent ?? {})) check(typeof proposal.reason === "string");
  for (const set of Object.values(record?.dynamic ?? {})) {
    checkPrescription({ exercises: [{ exerciseId: "independent", sets: [set] }] });
    const rest = set.restDuration;
    if (rest) check(["s", "min"].includes(rest.unit) && Number.isFinite(Number(rest.amount)) && Number(rest.amount) >= 0);
  }
}

function validateAthlete(athlete) {
  const { id, config, profile, planning, entries, lanes, log, workoutId, tracking, preview, pending } = athlete;
  check(Number.isSafeInteger(athlete.cycle) && athlete.cycle > 0 && Number.isSafeInteger(athlete.offset ?? 0));
  check(typeof id === "string" && id && profile.id === id &&
    typeof config.name === "string" && config.name.trim() && config.name.length <= 60 &&
    ["lb", "kg"].includes(config.unit ?? "lb") &&
    Array.isArray(entries) && Array.isArray(log) &&
    lanes && typeof lanes === "object" && !Array.isArray(lanes));
  for (const [value, max] of [[config.minutes, 240], [config.frequency, 7], [config.rest, 1800]]) {
    if (value !== undefined) check(Number.isInteger(value) && value >= 1 && value <= max);
  }
  if (config.program === "manual") {
    check(!planning && !preview && !pending);
  } else {
    check(planning.instance.athleteId === id &&
      ["full", "home"].includes(config.equipment) && ["strength", "hypertrophy"].includes(config.goal) &&
      ["upper", "split", "full-body"].includes(config.program) &&
      Number.isInteger(config.sessions) && config.sessions >= 1 && config.sessions <= 12 &&
      Number.isInteger(config.estimate) && config.estimate >= 10 && config.estimate <= 1500 &&
      ["rpe", "double"].includes(config.method ?? "rpe") &&
      ["either", "only-db", "only-cable", "none"].includes(config.fly ?? "either") &&
      ["", "novice", "intermediate", "advanced"].includes(config.experience ?? "") &&
      Array.isArray(config.days ?? []) && (config.days ?? []).every(day =>
        ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"].includes(day)));
    check(validateProgram(planning.definition).valid && planning.state.instanceId === planning.instance.id);
    if (!planning.state.completed) resolveNextSession({ ...planning, occurrence: { id: "restore" } });
  }
  validateLibrary(athlete);
  check(validateEquipment(athlete) && validateTemplates(athlete));
  const customIds = new Set((athlete.customExercises ?? []).map(e => e.id));
  const ids = new Set();
  for (const entry of [...entries, ...(pending?.completion ? [pending] : [])]) {
    if (entry !== pending) check(Number.isFinite(Date.parse(entry.date)));
    check(Array.isArray(entry.corrections ?? []) && (entry.corrections ?? []).every(note =>
      Number.isFinite(Date.parse(note.date)) && typeof note.text === "string" && note.text.length <= 500));
    checkTiming(entry.tracked, entry);
    checkIndependentTargets(entry);
    if (entry.prescription) checkPrescription(entry.prescription);
    if (entry.rotation) {
      checkRotation(entry.rotation, customIds);
      check(entry.manual && entry.completion && JSON.stringify(entry.prescription) === JSON.stringify(entry.rotation.prescription));
    }
    const workout = entry.completion;
    if (!workout) {
      check(!entry.tracked && !entry.manual && !entry.acceptedProgression && entry.intent);
      continue;
    }
    check(workout.id && !ids.has(workout.id) && Number.isFinite(Date.parse(workout.completedAt)));
    ids.add(workout.id);
    checkExercises(workout.exercises);
    checkCatalog(entry.extras, workout.exercises, customIds);
    if (entry.tracked) {
      const tracked = entry.tracked;
      check(tracked.id === workout.id && tracked.status === "completed" && tracked.scope.hostScopeKey === id &&
        tracked.completedAt === workout.completedAt && tracked.exercises.length === workout.exercises.length);
      checkExercises(tracked.exercises, true);
      for (const [index, member] of tracked.exercises.entries()) {
        const actual = workout.exercises[index];
        check(member.exerciseId === actual.exerciseId && member.sets.length === actual.sets.length &&
          member.sets.every((set, i) => set.id === actual.sets[i].id && set.status === actual.sets[i].status));
      }
    }
  }
  // Never replay proposals into the journal. Verify the supplied accepted
  // state against the same decision history used by corrections.
  const accepted = acceptedLoads(entries);
  check(Object.keys(lanes).length === accepted.size);
  for (const [key, state] of accepted) {
    check(Object.hasOwn(lanes, key) && Number.isSafeInteger(state.schemaVersion) &&
      Object.hasOwn(state, "data") && JSON.stringify(lanes[key]) === JSON.stringify(state));
  }
  if (preview) {
    check(preview.result.ok && Array.isArray(preview.result.recommendation.exercises) && preview.context.intent &&
      Number.isFinite(Date.parse(preview.context.asOf)) && preview.context.intent.instanceId === planning.instance.id);
    check(preview.context.intent.planningStateRevision === planning.state.revision);
    checkPrescription(preview.result.recommendation);
    if (preview.changes !== undefined) {
      const originals = preview.result.recommendation.exercises;
      check(Array.isArray(preview.changes) && preview.changes.length >= originals.length && preview.changes.length <= 128);
      for (const [index, row] of preview.changes.entries()) {
        const original = originals[index];
        const current = row.custom ?? original;
        check(current && current.sets.length > 0 && current.sets.length <= 256);
        if (row.custom) {
          checkPrescription({ exercises: [current] });
          check(current.exerciseId !== original?.exerciseId && typeof current.reason === "string" &&
            (!current.exerciseId.startsWith("custom:") || customIds.has(current.exerciseId)));
        }
        for (const [exercise, targets] of [[current, row.overrides], [original, row.originalOverrides]]) {
          if (targets === undefined) continue;
          check(exercise && Array.isArray(targets) && targets.length === exercise.sets.length);
          checkPrescription({ exercises: [{ exerciseId: exercise.exerciseId, sets: targets.map(targetMetrics => ({ targetMetrics })) }] });
        }
      }
    }
  }
  if (pending?.volume) {
    check(!pending.completion && !preview && pending.volume.proposal && pending.volume.inputs &&
      pending.context.intent.instanceId === planning.instance.id &&
      pending.context.intent.planningStateRevision === planning.state.revision);
  } else if (pending) {
    check(pending.intent.instanceId === planning.instance.id && pending.intent.planningStateRevision === planning.state.revision);
    if (pending.completion) {
      check(preview && pending.intent.occurrenceId === preview.context.intent.occurrenceId);
      if (pending.evaluation?.ok) {
        const proposals = pending.evaluation.progressionStateProposals;
        check(Array.isArray(proposals) && proposals.every(lane =>
          typeof lane.stateId === "string" && lane.stateId && lane.stateId !== "__proto__" &&
          Number.isSafeInteger(lane.state.schemaVersion) && Object.hasOwn(lane.state, "data")));
        check(new Set(proposals.map(lane => lane.stateId)).size === proposals.length);
      }
    } else check(!pending.evaluation && !pending.tracked && !preview);
    const proposal = proposeProgramAdvancement({ ...planning, intent: pending.intent,
      status: pending.completion ? "completed" : "skipped" });
    check(JSON.stringify(proposal) === JSON.stringify(pending.proposal));
  }
  if (workoutId) {
    const workout = workoutOf(tracking);
    check(tracking.snapshot.workouts.length === 1 && typeof workoutId === "string" && !pending &&
      !ids.has(workoutId) && tracking.hostScopeKey === id && tracking.workoutId === workoutId &&
      workout.scope.hostScopeKey === id && (workout.scope.athleteId ?? id) === id && Number.isSafeInteger(workout.revision) && workout.revision >= 0);
    check(["active", "paused", "completed", "abandoned"].includes(workout.status));
    check(Array.isArray(athlete.training?.extras ?? []) && Number.isFinite(athlete.training?.restUntil ?? 0));
    checkTiming(workout, athlete.training);
    checkIndependentTargets(athlete.training);
    checkExercises(workout.exercises, true);
    checkCatalog(athlete.training?.extras, workout.exercises, customIds);
    if (athlete.training?.rotation) {
      checkRotation(athlete.training.rotation, customIds);
      check(!preview && !athlete.training.rotation.decision);
    }
  } else check(!tracking);
  return athlete;
}

export function dataControls(parent, store, athlete, run, render) {
  const section = document.createElement("section");
  parent.append(section);
  function element(tag, text) {
    const node = document.createElement(tag);
    node.textContent = text;
    section.append(node);
    return node;
  }
  function action(label, callback) {
    const button = element("button", label);
    button.type = "button";
    button.className = "secondary";
    button.onclick = () => run(callback);
  }
  element("h3", "Local data");
  element("p", "This browser holds your records. Clearing site data or storage eviction can erase them. Keep a private backup of each athlete.");
  async function download(id, isolated = false) {
    const saved = await store.export(id);
    const backup = isolated ? { format: "caudex-isolated-record", version: 1, athlete: saved }
      : { format: "caudex-training", version: 2, athlete: saved, sha256: await checksum(saved) };
    const blob = new Blob([JSON.stringify(backup)], { type: "application/json" });
    if (!isolated && blob.size > 128 * 1024 * 1024) throw new Error("Backup exceeds the 128 MiB restore limit. No file was exported.");
    const link = document.createElement("a");
    link.download = (isolated ? "isolated-" : "caudex-") + id.slice(0, 8) + "-" + new Date().toISOString().slice(0, 10) + ".json";
    link.href = URL.createObjectURL(blob);
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 30000);
  }
  if (athlete) action("Export backup", () => download(athlete.id));
  for (const key of store.damaged) {
    element("p", "Save a private copy for troubleshooting before replacing isolated data. This copy cannot be restored as a backup.");
    action("Download isolated record · " + key, () => download(key, true));
    if (store.backups.includes(key)) action("Recover previous journal · " + key, async () => {
      const id = await store.undo(key);
      if (id) await render(id);
    });
  }
  if (athlete && store.backups.includes(athlete.id)) action("Undo last restore", async () => {
    const id = await store.undo(athlete.id);
    if (id) await render(id);
  });
  const label = element("label", "Restore backup");
  const file = document.createElement("input");
  file.type = "file";
  file.accept = ".json,application/json";
  label.append(file);
  file.onchange = () => run(async () => {
    const selected = file.files[0];
    file.value = "";
    if (!selected) return;
    const id = await store.restore(selected);
    if (id) await render(id);
  });
  if (navigator.storage?.persist) {
    const status = element("p", "");
    status.role = "status";
    action("Request persistent storage", async () => {
      status.textContent = await navigator.storage.persist()
        ? "Persistent storage granted. Keep backups in case you clear site data."
        : "Persistent storage unavailable. Export backups regularly.";
    });
  }
  if (athlete) action("Delete athlete", async () => {
    if (!confirm("Delete " + athlete.config.name + " and their entire training journal including local recovery copies on this device? This cannot be undone.")) return;
    await store.remove(athlete);
    await render(null);
  });
}
