import { validateLibrary } from "./library.js";
import { validateEquipment } from "./equipment.js";
import { validateTemplates } from "./templates.js";
import { resolveNextSession, validateProgram } from "@caudex-workout/engine";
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

export async function openStore() {
  const request = indexedDB.open("caudex-journal-v1", 2);
  request.onupgradeneeded = event => {
    if (event.oldVersion === 0) request.result.createObjectStore("athletes", { keyPath: "id" });
  };
  const db = await new Promise((resolve, reject) => {
    request.onblocked = () => reject(new Error("Close older Caudex tabs and reload to upgrade your journal."));
    read(request).then(resolve, reject);
  });
  db.onversionchange = () => db.close();
  const legacy = new IndexedDbPersistenceAdapter({ databaseName: "caudex-journal-tracking-v1" });

  // A new stamp on every write also rejects stale tabs after deletion and
  // restoration of a backup containing the same numeric revision.
  function commit(id, expected, next) {
    return new Promise((resolve, reject) => {
      const tx = db.transaction("athletes", "readwrite");
      const store = tx.objectStore("athletes");
      const current = store.get(id);
      current.onsuccess = () => {
        if (current.result?.revision !== expected?.revision || current.result?.stamp !== expected?.stamp) {
          tx.abort();
          return;
        }
        if (next) store.put(next);
        else store.delete(id);
      };
      tx.oncomplete = resolve;
      tx.onabort = () => reject(tx.error ?? new Error(changed));
    });
  }

  // Engine calls may span multiple promises. Stage their tracking changes
  // until the host can atomically commit the workout, proposal and cursor.
  const staged = new Map();
  let known = new Map();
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
    async list() {
      const rows = await read(db.transaction("athletes").objectStore("athletes").getAll());
      // Version 1 kept tracking in a separate database. Copy only referenced
      // snapshots. Interrupted upgrades retry safely without erasing the source.
      for (const row of rows) {
        if (row.workoutId && !row.tracking) {
          const tracking = await legacy.loadActiveWorkout(row.id, row.workoutId);
          if (!tracking) continue;
          const next = { ...row, tracking, stamp: crypto.randomUUID() };
          await commit(row.id, row, next);
          Object.assign(row, next);
        }
      }
      known = new Map(rows.map(({ id, revision, stamp, config }) => [id, { revision, stamp, name: config.name }]));
      staged.clear();
      for (const row of rows) if (row.tracking) staged.set(row.id, row.tracking);
      return rows;
    },
    async save(athlete) {
      const tracking = staged.get(athlete.id);
      if (athlete.workoutId && tracking?.workoutId !== athlete.workoutId) throw new Error(changed);
      const next = { ...athlete, revision: (athlete.revision ?? 0) + 1, stamp: crypto.randomUUID() };
      if (athlete.workoutId) next.tracking = tracking;
      else delete next.tracking;
      await commit(athlete.id, athlete, next);
      athlete.stamp = next.stamp;
      if (!athlete.workoutId) staged.delete(athlete.id);
    },
    async restore(file) {
      let data;
      try { data = await decodeBackup(file); }
      catch { throw new Error("Invalid or incompatible Caudex backup. No data was replaced."); }
      const previous = known.get(data.id);
      if (!confirm(previous
        ? "Replace all local data for " + previous.name + " with this backup, including any current workout?"
        : "Restore " + data.config.name + " as a local athlete?")) return;
      await commit(data.id, previous, { ...data, stamp: crypto.randomUUID(), revision: (previous?.revision ?? 0) + 1 });
      return data.id;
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
  for (const exercise of exercises) {
    check(typeof exercise.exerciseId === "string" && Array.isArray(exercise.sets));
    for (const set of exercise.sets) {
      check(["completed", "partial", "failed", "skipped"].includes(set.status) || tracking && set.status === "open");
      check(Array.isArray(set.actualMetrics) || tracking && set.actualMetrics == null);
      for (const metric of [...(set.targetMetrics ?? []), ...(set.actualMetrics ?? [])]) {
        check(typeof metric.code === "string" && typeof metric.value.unit === "string" &&
          typeof metric.value.amount === "string" && Number.isFinite(Number(metric.value.amount)));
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
    if (item.id.startsWith("custom:")) check(customIds.has(item.id));
    ids.add(item.id);
  }
  for (const { exerciseId } of exercises) {
    if (exerciseId.startsWith("custom:")) check(ids.has(exerciseId));
  }
}

export async function decodeBackup(file) {
  check(file.size <= 128 * 1024 * 1024);
  const { format, version, athlete, sha256 } = JSON.parse(await file.text());
  check(format === "caudex-training" && version === 1 && sha256 === await checksum(athlete));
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
    const workout = entry.completion;
    if (!workout) continue;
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
  if (preview) {
    check(preview.result.ok && Array.isArray(preview.result.recommendation.exercises) && preview.context.intent &&
      Number.isFinite(Date.parse(preview.context.asOf)) && preview.context.intent.instanceId === planning.instance.id);
    for (const exercise of preview.result.recommendation.exercises) {
      check(typeof exercise.exerciseId === "string" && Array.isArray(exercise.sets) &&
        exercise.sets.every(set => Array.isArray(set.targetMetrics) && set.targetMetrics.every(m => m.value?.unit && m.code)));
    }
  }
  if (pending) check(pending.volume?.proposal || pending.intent && pending.proposal?.nextState);
  if (workoutId) {
    const workout = workoutOf(tracking);
    check(!pending && !ids.has(workoutId) && tracking.hostScopeKey === id && tracking.workoutId === workoutId &&
      workout.scope.hostScopeKey === id && Number.isSafeInteger(workout.revision));
    check(["active", "paused", "completed", "abandoned"].includes(workout.status));
    check(Array.isArray(athlete.training?.extras ?? []) && Number.isFinite(athlete.training?.restUntil ?? 0));
    checkExercises(workout.exercises, true);
    checkCatalog(athlete.training?.extras, workout.exercises, customIds);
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
  if (athlete) action("Export backup", async () => {
    const backup = { format: "caudex-training", version: 1, athlete, sha256: await checksum(athlete) };
    const blob = new Blob([JSON.stringify(backup)], { type: "application/json" });
    const link = document.createElement("a");
    link.download = "caudex-" + new Date().toISOString().slice(0, 10) + ".json";
    link.href = URL.createObjectURL(blob);
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 30000);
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
    if (!confirm("Delete " + athlete.config.name + " and their entire training journal on this device? This cannot be undone.")) return;
    await store.remove(athlete);
    await render(null);
  });
}
