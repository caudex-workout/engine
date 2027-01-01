import { planners } from "./program-state.js";
import { guided, validProgressions, validGuidedPolicies } from "./guided.js";
import { acceptedLoads } from "./corrections.js";
import { validateLibrary, validCustomProjection } from "./library.js";
import { activeCollection, validateCollections, validInventory } from "./collections.js";
import { laneId, programRounds, validPrograms } from "./authored.js";
import { validateTemplates } from "./templates.js";
import { resolveNextSession, validateProgram, proposeProgramAdvancement, seconds } from "@caudex-workout/engine";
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
  async function commit(id, expected, next, recoveryKind, selectedId) {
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
              const historyKey = [id, "history"];
              if (recoveryKind === "history") {
                recovery.put({ athlete: current.result, digest: seal.result }, historyKey);
              } else if (recoveryKind) {
                // Keep history edits from consuming the independent pre-restore journal.
                recovery.delete(historyKey);
                if (recoveryKind !== "undoHistory") recovery.delete(id);
                if (damaged.has(id)) {
                  recovery.put(current.result, [id, "isolated"]);
                } else if (recoveryKind === "restore" && current.result) {
                  recovery.put({ athlete: current.result, digest: seal.result, selectedId }, id);
                }
              }
              store.put(next);
              seals.put(digest, id);
            } else {
              store.delete(id);
              seals.delete(id);
              recovery.delete(id);
              recovery.delete([id, "history"]);
              recovery.delete([id, "isolated"]);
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
    known.set(row.id, { revision: row.revision, stamp: row.stamp,
      seal, serialized: JSON.stringify(row) });
  }

  function summary(row) {
    const workout = workoutOf(row.tracking);
    return (row.config.name || row.id) + " (" + row.id.slice(0, 8) + "), revision " + row.revision +
      ", " + row.entries.length + " journal entries, " + (workout ? workout.status + " workout" : "no current workout") +
      (row.pending ? ", pending review" : "");
  }

  async function replace(data, kind, selectedId) {
    const previous = known.get(data.id);
    const undo = kind !== "restore";
    const current = previous && !damaged.has(data.id) ? JSON.parse(previous.serialized) : null;
    if (current && !undo) {
      // Ordinary saves can skip cold-start validation. Prove the copy can be
      // reopened before promising undo, then compare the exact row in commit.
      try {
        validateAthlete(current);
        checkRuntime(current);
        check(previous.seal === await checksum(current));
      } catch {
        throw new Error("Cannot verify the current journal for undo. No data was replaced. Export it and reload.");
      }
    }
    const warning = !previous ? "Add a separate athlete? There is no previous journal to undo."
      : damaged.has(data.id) ? "Replace isolated record " + data.id + "? Its raw data will be kept for download only."
      : "Replace " + summary(current) + "? " +
        (undo ? "This consumes the undo copy and replaces all intervening edits, including any current workout."
          : "This replaces the entire journal and earlier undo copies. You can undo this restore once.");
    if (!confirm(warning + "\nIncoming data: " + summary(data) +
        "\nOther athletes are unchanged. Cancel to export first.")) return;
    const revision = Number.isSafeInteger(previous?.revision) ? previous.revision + 1 : 1;
    await commit(data.id, previous, { ...data, stamp: crypto.randomUUID(), revision }, kind, selectedId);
    return undo && selectedId && known.has(selectedId) && !damaged.has(selectedId) ? selectedId : data.id;
  }

  async function recoveryCopy(id, history) {
    const key = history ? [id, "history"] : id;
    const copy = await read(db.transaction("recovery").objectStore("recovery").get(key));
    check(copy?.athlete?.id === id && copy.digest === await checksum(copy.athlete));
    validateAthlete(copy.athlete);
    checkRuntime(copy.athlete);
    return copy;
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
      this.recoveryKeys = backups;
      if (valid.length) protectJournal();
      return valid;
    },
    recoveryCopy,
    async undo(id, history) {
      const copy = await recoveryCopy(id, history);
      return replace(copy.athlete, history ? "undoHistory" : "undoRestore", copy.selectedId);
    },
    async isolated(id) {
      return read(db.transaction("recovery").objectStore("recovery").get([id, "isolated"]));
    },
    async export(id) {
      const row = await read(db.transaction("athletes").objectStore("athletes").get(id));
      if (!row || JSON.stringify(row) !== known.get(id)?.serialized) throw new Error(changed);
      return row;
    },
    async save(athlete, { history = false } = {}) {
      const tracking = staged.get(athlete.id);
      if (athlete.workoutId && tracking?.workoutId !== athlete.workoutId) throw new Error(changed);
      const next = { ...athlete, revision: (athlete.revision ?? 0) + 1, stamp: crypto.randomUUID() };
      if (athlete.workoutId) next.tracking = tracking;
      else delete next.tracking;
      if (history) {
        validateAthlete(next);
        checkRuntime(next);
      }
      await commit(athlete.id, known.has(athlete.id) ? athlete : undefined, next, history ? "history" : undefined);
      validated.set(next.id, known.get(next.id).seal);
      athlete.stamp = next.stamp;
      if (!athlete.workoutId) staged.delete(athlete.id);
    },
    async restore(file, selectedId) {
      let data;
      try {
        data = await decodeBackup(file);
        checkRuntime(data);
      } catch { throw new Error("Invalid or incompatible Caudex backup. No data was replaced."); }
      return replace(data, "restore", selectedId);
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

function checkPlanReceipt({ estimatedDurationMinutes: minutes, resolvedAt }) {
  if (minutes != null) check(Number.isInteger(minutes) && minutes >= 1 && minutes <= 240);
  if (resolvedAt !== undefined) check(typeof resolvedAt === "string" && Number.isFinite(Date.parse(resolvedAt)));
}

function checkPlanner({ planner }, expected) {
  // Untagged backups retain their original shape and replay rules.
  if (planner === undefined) return;
  check(planner?.model === expected.model && planner.version === expected.version);
}

function checkRotation(rotation, customIds, programs) {
  checkPlanReceipt(rotation);
  checkPlanner(rotation, rotation.selection.equipment === "authored" ? planners.authored : planners.recipe);
  const { before, next, selection, accepted, decision, evaluation, prescription, members } = rotation;
  check([1, 2].includes(selection.version) && selection.version === before.definition.version && typeof selection.equipment === "string" &&
    typeof selection.id === "string" && selection.id === before.definition.id.bytes &&
    before.instance_id.bytes && before.instance_id.bytes === next.instance_id.bytes &&
    next.definition.id.bytes === selection.id && next.definition.version === selection.version &&
    before.definition.fingerprint === next.definition.fingerprint &&
    Number.isSafeInteger(before.revision) && before.revision >= 0 && next.revision === before.revision + 1 &&
    Number.isInteger(rotation.minutes) && rotation.minutes >= 1 && rotation.minutes <= 240 &&
    (rotation.definitionMinutes === undefined || (Number.isInteger(rotation.definitionMinutes) &&
      rotation.definitionMinutes >= 1 && rotation.definitionMinutes <= 240)) &&
    (rotation.nextRole === undefined || (typeof rotation.nextRole === "string" && rotation.nextRole.length <= 256)) &&
    [undefined, "hold", "advance"].includes(decision));
  check(rotation.freshStart === undefined || (selection.equipment !== "authored" &&
    (rotation.freshStart === false || (rotation.freshStart === true && before.revision === 0))));
  check(rotation.restTaken === undefined || (selection.equipment === "authored" && decision === "advance" &&
    Number.isInteger(rotation.restTaken) && rotation.restTaken >= 1 && rotation.restTaken <= 7));
  checkPrescription(prescription);
  checkCatalog(rotation.catalog, prescription.exercises, customIds);
  // Deleted or replaced definitions leave independent historical receipts.
  const program = programs.get(selection.id);
  if (program) {
    const role = program.roles[before.session_cursor];
    // Authored runs have a single block and advance exactly once per
    // resolved turn, including a miss. A valid role alone cannot prove order.
    const length = program.roles.length;
    const end = length * programRounds;
    check(!before.complete && before.revision < end && next.complete === (next.revision === end));
    for (const cursor of [before, next]) {
      check(cursor.session_cursor === cursor.revision % length &&
        cursor.microcycle_index === Math.floor(cursor.revision / length));
    }
    check(selection.equipment === "authored" && Number.isInteger(before.session_cursor) &&
      role?.template.id === rotation.templateId && role.template.revision === rotation.templateRevision &&
      (next.complete || (Number.isInteger(next.session_cursor) && program.roles[next.session_cursor])) &&
      (rotation.missed && !prescription.exercises.length ||
        prescription.exercises.length === role.template.exercises.length));
    for (const [i, lift] of prescription.exercises.entries()) {
      const original = role.template.exercises[i];
      check(original.exerciseId === lift.exerciseId && (role.modes[i] === "adaptive"
        ? lift.programming?.stateId === laneId(before.session_cursor, i)
        : !lift.programming && JSON.stringify(lift.sets) === JSON.stringify(original.sets)));
    }
  }
  if (rotation.missed !== undefined) {
    check(rotation.missed === true && decision === "advance" && rotation.resolvedAt &&
      !accepted && !evaluation && !members && !prescription.exercises.length &&
      Array.isArray(rotation.catalog) && !rotation.catalog.length);
    return;
  }
  const memberships = new Set();
  const setIds = new Set();
  check(Array.isArray(members) && members.length === prescription.exercises.length);
  for (const [i, member] of members.entries()) {
    const lift = prescription.exercises[i];
    check(typeof member.membershipId === "string" && member.membershipId && !memberships.has(member.membershipId) &&
      member.exerciseId === lift.exerciseId && Array.isArray(member.sets) && member.sets.length === lift.sets.length);
    memberships.add(member.membershipId);
    for (const { setId } of member.sets) {
      check(typeof setId === "string" && setId && !setIds.has(setId));
      setIds.add(setId);
    }
  }
  if (accepted) check(decision === "advance" && evaluation?.ok && evaluation.progressionStateProposals.length);
  for (const { stateId, state } of evaluation?.progressionStateProposals ?? []) {
    check(prescription.exercises.some(e => e.programming?.stateId === stateId &&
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
  if (!draft && record?.setDrafts === undefined) return;
  const sets = new Map(workout.exercises.flatMap(exercise => exercise.sets.map(set => [set.id, set.status])));
  function checkDraft(saved, id) {
    check(saved.setId === id && sets.has(id) && sets.get(id) !== "skipped" &&
      Array.isArray(saved.values) && saved.values.every(value => typeof value === "string") &&
      (saved.durationSource === undefined || source(saved.durationSource)) &&
      (saved.prefill === undefined || Array.isArray(saved.prefill)));
  }
  if (draft) {
    checkDraft(draft, draft.setId);
    if (draft.effortStartedAt != null) {
      check(workout.status === "active" && sets.get(draft.setId) === "open" &&
        Number.isSafeInteger(draft.effortStartedAt));
    }
  }
  for (const [id, saved] of Object.entries(record.setDrafts ?? {})) {
    check(id !== draft?.setId && saved.effortStartedAt == null);
    checkDraft(saved, id);
  }
}

function checkHistoryDetails(entry, workout) {
  const { historical, membershipIds, elapsedMs, activeMs, exerciseDurations, utcOffsetMinutes } = entry;
  if (historical !== undefined) {
    check(historical === true && !entry.tracked && !entry.acceptedProgression && membershipIds &&
      Date.parse(entry.recordedAt) >= Date.parse(entry.date) &&
      entry.date === workout.completedAt && (elapsedMs !== undefined || workout.startedAt === entry.date) &&
      (entry.manual ? !entry.intent : entry.intent && entry.advanced) &&
      workout.exercises.some(exercise => exercise.sets.some(set => set.status !== "skipped")));
  }
  if (historical || utcOffsetMinutes !== undefined) {
    check(Number.isInteger(utcOffsetMinutes) && Math.abs(utcOffsetMinutes) <= 840);
  }
  if (elapsedMs !== undefined) {
    check(Number.isSafeInteger(elapsedMs) && elapsedMs >= 0 &&
      elapsedMs === Date.parse(workout.completedAt) - Date.parse(workout.startedAt));
  }
  if (activeMs !== undefined) {
    check(Number.isSafeInteger(activeMs) && activeMs >= 0 && activeMs <= elapsedMs);
    if (entry.tracked) check(activeMs === entry.tracked.timing?.activeMs);
  }
  if (membershipIds === undefined && exerciseDurations === undefined) return;
  check(Array.isArray(membershipIds) && membershipIds.length === workout.exercises.length &&
    membershipIds.every((id, i) => typeof id === "string" && id &&
      (!entry.tracked || entry.tracked.exercises[i].id === id)));
  const ids = new Set(membershipIds);
  check(ids.size === membershipIds.length);
  check(exerciseDurations && typeof exerciseDurations === "object" && !Array.isArray(exerciseDurations));
  for (const [id, duration] of Object.entries(exerciseDurations)) {
    check(ids.has(id) && duration.unit === "s" && typeof duration.amount === "string" &&
      duration.amount.length <= 38 && Number(seconds(duration.amount).amount) > 0);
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

// Today can subtract equipment. Historical snapshots are independent of live IDs.
function checkAvailability(context, environment) {
  const ids = context?.equipmentIds;
  if (ids === undefined) return;
  check(Array.isArray(ids) && ids.length <= environment.available.length &&
    new Set(ids).size === ids.length && ids.every(id => environment.available.includes(id)));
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
    check(!planning && !preview && !pending && validGuidedPolicies(config));
  } else {
    checkPlanner(planning, planners.structural);
    check(planning.instance.athleteId === id &&
      ["full", "home"].includes(config.equipment) && ["strength", "hypertrophy"].includes(config.goal) &&
      ["upper", "split", "full-body"].includes(config.program) &&
      Number.isInteger(config.sessions) && config.sessions >= 1 && config.sessions <= 12 &&
      validProgressions(config) &&
      ["either", "only-db", "only-cable", "none"].includes(config.fly ?? "either") &&
      ["", "novice", "intermediate", "advanced"].includes(config.experience ?? "") &&
      Array.isArray(config.days ?? []) && (config.days ?? []).every(day =>
        ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"].includes(day)));
    check(validateProgram(planning.definition).valid && planning.state.instanceId === planning.instance.id);
    if (!planning.state.completed) resolveNextSession({ ...planning, occurrence: { id: "restore" } });
  }
  const { activeProgramId, pausedGuided, programPreferences } = athlete;
  if (activeProgramId !== undefined) {
    check(!preview && !pending && (activeProgramId === null ||
      typeof activeProgramId === "string" && activeProgramId.length > 0 && activeProgramId.length <= 128));
  }
  if (pausedGuided !== undefined) {
    check(pausedGuided && typeof pausedGuided === "object" && !Array.isArray(pausedGuided));
    const cycles = new Set([athlete.cycle]);
    for (const [key, saved] of Object.entries(pausedGuided)) {
      const plan = saved.planning;
      checkPlanner(plan, planners.structural);
      check(Object.hasOwn(guided, key) && key !== config.program &&
        Number.isSafeInteger(saved.cycle) && saved.cycle > 0 && !cycles.has(saved.cycle) &&
        plan.definition.id === "journal-" + key && plan.instance.athleteId === id &&
        validateProgram(plan.definition).valid && plan.state.instanceId === plan.instance.id);
      cycles.add(saved.cycle);
      if (!plan.state.completed) resolveNextSession({ ...plan, occurrence: { id: "restore" } });
    }
  }
  if (programPreferences !== undefined) {
    check(programPreferences && typeof programPreferences === "object" && !Array.isArray(programPreferences));
    for (const { minutes, main, support, step } of Object.values(programPreferences)) {
      check(Number.isInteger(minutes) && minutes >= 1 && minutes <= 240 &&
        [main, support, step].every(n => Number.isFinite(n) && n >= 0.001 && n <= 1e9));
    }
  }
  validateLibrary(athlete);
  check(validateCollections(athlete) && validateTemplates(athlete) && validPrograms(athlete));
  checkAvailability(preview?.context ?? pending?.context, activeCollection(athlete));
  const programs = new Map((athlete.authoredPrograms ?? []).map(program => [program.id, program]));
  const customIds = new Set((athlete.customExercises ?? []).map(e => e.id));
  const ids = new Set();
  for (const entry of [...entries, ...(pending?.completion ? [pending] : [])]) {
    checkPlanReceipt(entry);
    if (entry !== pending) check(Number.isFinite(Date.parse(entry.date)));
    check(Array.isArray(entry.corrections ?? []) && (entry.corrections ?? []).every(note =>
      Number.isFinite(Date.parse(note.date)) && typeof note.text === "string" && note.text.length <= 500));
    if (entry.environment !== undefined) {
      const environment = entry.environment;
      check(typeof environment?.name === "string" && environment.name.trim() &&
        environment.name.length <= 60 && validInventory(environment));
      checkAvailability(entry.context, environment);
    }
    checkTiming(entry.tracked, entry);
    checkIndependentTargets(entry);
    if (entry.prescription) checkPrescription(entry.prescription);
    if (entry.rotation) {
      checkRotation(entry.rotation, customIds, programs);
      if (entry.rotation.missed) check(!entry.completion && !entry.deleted && !entry.tracked &&
        !entry.acceptedProgression && !entry.volumeDecision && entry.date === entry.rotation.resolvedAt);
      check(entry.manual && (entry.completion || entry.deleted || entry.rotation.missed) &&
        JSON.stringify(entry.prescription) === JSON.stringify(entry.rotation.prescription));
    }
    const workout = entry.completion;
    if (entry.deleted !== undefined) {
      check(entry.deleted === true && entry.superseded && Number.isFinite(Date.parse(entry.deletedAt)) &&
        !workout && !entry.tracked && !entry.acceptedProgression && !entry.volumeDecision &&
        (entry.rotation ? entry.rotation.decision && entry.rotation.superseded
          : !entry.manual && entry.advanced !== false && (entry.intent || entry.seeded)));
      continue;
    }
    if (!workout) {
      if (!entry.rotation?.missed) check(!entry.tracked && !entry.manual && !entry.acceptedProgression && entry.intent);
      continue;
    }
    check(workout.id && !ids.has(workout.id) && Number.isFinite(Date.parse(workout.completedAt)));
    ids.add(workout.id);
    checkExercises(workout.exercises);
    checkHistoryDetails(entry, workout);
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
  const volume = entries.findLast(entry => entry.cycle === athlete.cycle && entry.volumeDecision);
  check(JSON.stringify(athlete.volume) === JSON.stringify(volume?.volumeDecision.accepted));
  const accepted = acceptedLoads(entries);
  check(Object.keys(lanes).length === accepted.size);
  for (const [key, state] of accepted) {
    check(Object.hasOwn(lanes, key) && Number.isSafeInteger(state.schemaVersion) &&
      Object.hasOwn(state, "data") && JSON.stringify(lanes[key]) === JSON.stringify(state));
  }
  if (preview) {
    if (preview.estimate) checkPlanReceipt(preview.estimate);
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
    check(["active", "paused", "completed", "abandoned"].includes(workout.status) &&
      Number.isFinite(Date.parse(workout.startedAt)));
    const { extras = [], restUntil = 0, autoRest = 0 } = athlete.training ?? {};
    check(Array.isArray(extras) && Number.isSafeInteger(restUntil) &&
      Number.isInteger(autoRest) && autoRest >= 0 && autoRest <= 1800);
    checkTiming(workout, athlete.training);
    checkIndependentTargets(athlete.training);
    checkExercises(workout.exercises, true);
    checkCatalog(athlete.training?.extras, workout.exercises, customIds);
    if (athlete.training?.rotation) {
      checkRotation(athlete.training.rotation, customIds, programs);
      check(!preview && !athlete.training.rotation.decision);
    }
  } else check(!tracking && !athlete.training);
  return athlete;
}

export function dataControls(parent, store, athlete, run, render) {
  const section = document.createElement("section");
  parent.append(section);
  function element(tag, text, container = section) {
    const node = document.createElement(tag);
    node.textContent = text;
    container.append(node);
    return node;
  }
  function action(label, callback, style = "secondary", container = section) {
    const button = element("button", label, container);
    button.type = "button";
    button.className = style;
    button.onclick = () => run(callback);
  }
  element("h3", "Local data");
  element("p", "This browser holds your records. Clearing site data or storage eviction can erase them. Keep a private backup of each athlete.");
  async function download(id, isolated = false, archived = false) {
    const saved = archived ? await store.isolated(id) : await store.export(id);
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
  }
  for (const key of store.recoveryKeys) {
    const [id, kind] = Array.isArray(key) ? key : [key, "restore"];
    if (id !== athlete?.id && !store.damaged.has(id)) continue;
    if (kind === "isolated") {
      action("Download displaced isolated record · " + id, () => download(id, true, true));
      continue;
    }
    const history = kind === "history";
    if (!history && kind !== "restore") continue;
    const controls = element("div", "Checking recovery copy…");
    store.recoveryCopy(id, history).then(copy => {
      controls.textContent = "Previous journal for " + copy.athlete.config.name + ", revision " + copy.athlete.revision +
        ". Undo replaces every later edit and current workout. Export first to keep them.";
      const title = history ? "Undo last history change" : "Undo last restore";
      action(store.damaged.has(id) ? title + " · " + id : title, async () => {
        const selected = await store.undo(id, history);
        if (selected) await render(selected);
      }, "secondary", controls);
    }, () => { controls.textContent = "Recovery copy unavailable or incompatible. Use an exported backup."; });
  }
  element("p", "Backups contain one athlete. Matching IDs replace the whole journal. Undo survives reopening until used, another restore for that athlete, deletion or loss of site data.");
  const label = element("label", "Restore backup");
  const file = document.createElement("input");
  file.type = "file";
  file.accept = ".json,application/json";
  label.append(file);
  file.onchange = () => run(async () => {
    const selected = file.files[0];
    file.value = "";
    if (!selected) return;
    const id = await store.restore(selected, athlete?.id);
    if (id) await render(id);
  });
  storageControls(element);
  if (athlete) action("Delete athlete", async () => {
    if (!confirm("Delete " + athlete.config.name + " (" + athlete.id.slice(0, 8) + ")? This permanently removes their workouts, including any active workout, history, programs, equipment, settings and recovery copies from this device. Exported files and other athletes are unaffected. This cannot be undone.")) return;
    await store.remove(athlete);
    await render(null);
  }, "destructive");
}

const protectionKey = "caudex-eviction-requested";
let pendingProtection;
let attempted = false;
let requestFailed = false;

async function requestProtection(manual) {
  if (!manual) {
    // Without a durable attempt marker leave the decision to a user gesture.
    try {
      if (localStorage.getItem(protectionKey) || await navigator.storage.persisted()) return;
      if (localStorage.getItem(protectionKey)) return;
    } catch { return; }
  }
  try { localStorage.setItem(protectionKey, "1"); } catch { if (!manual) return; }
  try {
    const granted = await navigator.storage.persist();
    requestFailed = false;
    return granted;
  } catch {
    requestFailed = true;
  }
}

function protectJournal(manual = false) {
  if (pendingProtection) return pendingProtection;
  if (!manual && (attempted || !navigator.storage?.persist || !navigator.storage.persisted)) return;
  attempted = true;
  // A permission prompt must never delay loading or saving a workout.
  pendingProtection = requestProtection(manual).finally(() => { pendingProtection = undefined; });
  return pendingProtection;
}

function storageControls(element) {
  element("p", "Eviction protection reduces the risk of losing records when space runs low. It cannot prevent clearing site data or replace a backup.");
  const status = element("p", "Checking eviction protection…");
  status.role = "status";
  const retry = element("button", "Ask browser for eviction protection");
  retry.type = "button";
  retry.className = "secondary";
  retry.hidden = true;
  async function refresh(manual) {
    retry.hidden = true;
    const storage = navigator.storage;
    if (!storage?.persisted && !storage?.persist) {
      status.textContent = "Eviction protection unavailable in this browser.";
      return;
    }
    status.textContent = manual || pendingProtection ? "Waiting for browser decision…" : "Checking eviction protection…";
    let granted;
    try {
      granted = await (manual ? protectJournal(true) : pendingProtection);
      if (storage.persisted) granted = await storage.persisted();
    } catch { /* Preserve a direct grant if the status query failed. */ }
    status.textContent = granted ? "Eviction protection granted."
      : requestFailed ? "Eviction protection request failed. Check browser settings and try again."
      : granted === false ? "Eviction protection not granted. The browser may remove records when space runs low."
      : "Eviction protection status unknown.";
    retry.hidden = !!granted || !storage.persist;
  }
  retry.onclick = () => refresh(true);
  void refresh(false);
}
