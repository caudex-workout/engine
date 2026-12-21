import { createHash } from "node:crypto";
import { open } from "node:fs/promises";
import { pathToFileURL } from "node:url";
import { createCaudex } from "../../packages/npm/workout-engine/dist/index.js";
import { start, resolve, advance, maxOccurrences } from "./backtest-schedule.mjs";

const maxBytes = 65536;
const id = bytes => ({ bytes });
const kg = amount => ({ amount: String(amount), unit: "kg" });
const digest = value => createHash("sha256").update(JSON.stringify(value)).digest("hex");
const name = s => typeof s === "string" && /^[a-zA-Z0-9_-]{1,48}$/.test(s);
const integer = (n, min, max) => Number.isInteger(n) && n >= min && n <= max;
const timestamp = s => typeof s === "string" && /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/.test(s)
  && Number.isFinite(Date.parse(s)) && new Date(s).toISOString() === s.replace("Z", ".000Z");

function check(ok, message) {
  if (!ok) throw new Error(message);
}

function validate(s) {
  check(Buffer.byteLength(JSON.stringify(s)) <= maxBytes, "Scenario exceeds 65536 bytes");
  check(s?.version === 1 && ["simulate", "replay"].includes(s.mode), "Expected v1 simulate or replay");
  check(s.mode === "simulate" ? integer(s.seed, 0, 0xffffffff) : s.seed === undefined,
    "Simulation requires a uint32 seed, replay forbids seeds");
  const snapshot = s.snapshot;
  check(name(snapshot?.athlete) && integer(snapshot.targetSets, 1, 6), "Invalid athlete or targetSets");
  check(snapshot.catalog && typeof snapshot.catalog === "object" && !Array.isArray(snapshot.catalog),
    "Expected catalog mapping exercise IDs to equipment IDs");
  const catalog = Object.entries(snapshot.catalog);
  check(integer(catalog.length, 1, 8) && catalog.every(([key, value]) => name(key) && name(value)),
    "Expected 1–8 exercise and equipment IDs");
  const known = key => name(key) && Object.hasOwn(snapshot.catalog, key);
  check(Array.isArray(s.policies) && s.policies.length === 2, "Expected two policies");
  for (const [i, p] of s.policies.entries()) {
    check(name(p?.id) && integer(p.version, 1, 65535) && ["rolling", "structured"].includes(p.strategy)
      && integer(p.sets, 1, 6) && integer(p.reduceBelow, 0, 1000000) && known(p.preferred)
      && integer(p.incrementKg, 1, 10) && ["hold", "regress"].includes(p.failure),
    `Invalid policies[${i}] identity, strategy, volume, readiness, selection or progression`);
  }
  check(Array.isArray(snapshot.history) && snapshot.history.length <= 32, "Expected up to 32 prior workouts");
  check(Array.isArray(s.occurrences) && integer(s.occurrences.length, 1, maxOccurrences),
    `Horizon must contain 1–${maxOccurrences} occurrences`);
  const ids = new Set();
  let last = "";
  function event(e, path) {
    check(name(e?.id) && !ids.has(e.id) && timestamp(e.at) && e.at > last,
      path + " requires unique id and increasing UTC time");
    ids.add(e.id);
    last = e.at;
  }
  function work(w, path) {
    check(known(w?.exercise) && integer(w.kg, 0, 1000) && Array.isArray(w.reps)
      && integer(w.reps.length, 1, 6) && w.reps.every(n => integer(n, 1, 100)),
    path + " requires a catalog exercise, whole kg and 1–6 completed sets");
  }
  snapshot.history.forEach((w, i) => {
    event(w, "history[" + i + "]");
    work(w, "history[" + i + "]");
  });
  s.occurrences.forEach((e, i) => {
    const path = "occurrences[" + i + "]";
    event(e, path);
    check(Array.isArray(e.equipment) && e.equipment.length <= 8 && e.equipment.every(name)
      && new Set(e.equipment).size === e.equipment.length
      && ["low", "moderate", "high"].includes(e.feedback)
      && (e.missed === undefined || typeof e.missed === "boolean"), path + " invalid equipment or feedback");
    if (e.missed) {
      check(e.actual === undefined && e.response === undefined && e.accept === undefined
        && e.plan === undefined, path + " missed work cannot carry decisions or outcomes");
      return;
    }
    check(typeof e.accept === "boolean", path + " requires boolean accept");
    if (s.mode === "simulate") {
      check(["stall", "seeded"].includes(e.response) && e.actual === undefined && e.plan === undefined,
        path + " requires synthetic response only");
    } else {
      check(e.response === undefined, path + " replay forbids synthetic response");
      work(e.plan, path + ".plan");
      work(e.actual, path + ".actual");
      check(e.actual.exercise === e.plan.exercise && e.actual.reps.length <= e.plan.reps.length,
        path + " actuals must belong to recorded work");
    }
  });
}

function workout(w) {
  const metric = (code, unit, mantissa) => ({
    code: id(code), value: { unit, value: { mantissa, scale: 0 } },
  });
  return {
    id: id(w.id), started_at: id(w.at), completed_at: id(w.at),
    exercises: [{ exercise_id: id(w.exercise), sets: w.reps.map(n => ({
      kind: id("working"), status: "completed",
      actual_metrics: [metric("load", "kg", w.kg), metric("repetitions", "count", n)],
    })) }],
  };
}

function operation(engine, operation) {
  const result = engine.adaptVolume({ version: 1, operation }).result;
  check(!result.invalid, Object.keys(operation)[0] + " rejected input: " + result.invalid);
  check(!result.search_exhausted, "Planner search budget exhausted");
  return result;
}

function compose(engine, snapshot, p, e, state, intent) {
  const catalog = { exercises: Object.entries(snapshot.catalog).map(([key, equipment]) => ({
    id: id(key), equipment_ids: [id(equipment)],
    muscle_contributions: [{ muscle_id: id("chest"), role: "primary" }],
  })) };
  const facts = { catalog, as_of: id(e.at), observations: [{
    id: id(e.id), observed_at: id(e.at), valid_for_seconds: 3600,
    subject: { systemic: {} }, kind: "subjective_readiness", level: e.feedback,
  }] };
  const history = { workouts: state.history.map(workout) };
  const { recovery, volume } = operation(engine, { observe: { ...facts, history } }).observed;
  const readiness = recovery.systemic.readiness;
  const interventions = [];
  if (intent.phase === "deload") interventions.push("scheduled_deload");
  if (readiness !== null && readiness < p.reduceBelow) interventions.push("low_readiness");
  const sets = interventions.length ? 1 : p.sets;
  const config = {
    repRange: { min: 8, max: 12 }, workingSets: sets,
    advancementCriteria: { minimumSuccessfulSets: sets, minimumRepetitions: 12 },
    initialLoad: kg(20), loadIncrement: kg(p.incrementKg),
    failurePolicy: { onPartial: "hold", onFailure: p.failure, regressionAmount: kg(p.incrementKg) },
    rounding: { mode: "nearest", quantum: kg(1) },
  };
  const index = intent.planningStateRevision;
  const origin = {
    definition_id: id(intent.definition.id), definition_version: 1,
    definition_fingerprint: intent.definition.configurationFingerprint,
    instance_id: id(intent.instanceId), occurrence_id: id(e.id), block_id: id(intent.blockId),
    role_id: id(intent.roleId), planning_state_revision: index,
    phase: { version: 1, position: "microcycle", index,
      step_start: index - state.context.state.microcycleIndex,
      phase: intent.phase, source: intent.phase === "deload" ? "scheduled" : "authored" },
  };
  const available = e.equipment.includes(snapshot.catalog[p.preferred]);
  const selection = {
    adaptive: { universe: { allowlist: { exercise_ids: (available ? [p.preferred] : Object.keys(snapshot.catalog)).map(id) } },
      requirements: { muscles: { ids: [id("chest")] } } },
  };
  const result = operation(engine, { compose: {
    options: { ranker: { ...p.ranker, id: id(p.ranker.id) } },
    origin, window: index, prior_history: history,
    snapshot: { ...facts, targets: [{ muscle_id: id("chest"),
      preferred_minimum: snapshot.targetSets * 1000000, source: { kind: "block", id: origin.block_id } }] },
    slots: [{ id: id("accessory"), selection, progression: {
      state_id: id("fly-lane"), method: { double_progression: { config } },
    } }],
    constraints: { available_equipment_ids: e.equipment.map(id) },
  } });
  const resolved = (result.session?.plan ?? result.unsatisfiable)?.planner.ranker;
  check(resolved, "Missing composition ranker in " + Object.keys(result));
  const decision = {
    ranker: { id: resolved.id.bytes, version: resolved.version, config: resolved.config },
    phase: intent.phase, readiness, interventions,
    recoveryPolicy: { id: recovery.policy_id.bytes, version: recovery.policy_version },
    creditPolicy: { id: volume.policy_id.bytes, version: volume.policy_version },
  };
  if (!result.session) {
    return { decision: { ...decision, plan: null, reason: "unsatisfiable" } };
  }
  const exercise = result.session.prescription.exercises[0];
  const amount = (set, code) => Number(set.targetMetrics.find(m => m.code === code).value.amount);
  const plan = { exercise: exercise.exerciseId, kg: amount(exercise.sets[0], "load"),
    reps: exercise.sets.map(set => amount(set, "repetitions")) };
  return { catalog, decision: { ...decision, plan, substitution: plan.exercise !== p.preferred,
    progression: exercise.programming.progression,
    reasons: result.session.explanations.map(item => item.code) } };
}

function initial(s, policy) {
  return {
    context: start(policy.strategy, s.snapshot.athlete, s.occurrences[0].at.slice(0, 10)),
    history: [...s.snapshot.history], previousSets: null,
    totals: { attempted: 0, feasible: 0, incompatible: 0, realizedCredit: 0,
      outcomes: 0, targetAttained: 0, substitutions: 0, workloadVolatility: 0, interventions: 0 },
  };
}

function step(engine, s, p, e, state) {
  if (e.missed) return { evidence: "missed" };
  const intent = resolve(state.context, e.id, e.at.slice(0, 10));
  const { decision, catalog } = compose(engine, s.snapshot, p, e, state, intent);
  const { plan } = decision;
  const totals = state.totals;
  totals.attempted++;
  totals.interventions += decision.interventions.length;
  if (plan) totals.feasible++;
  if (decision.substitution) totals.substitutions++;
  if (s.mode === "replay" && (!plan || e.plan.exercise !== plan.exercise
      || e.plan.kg !== plan.kg || e.plan.reps.join() !== plan.reps.join())) {
    totals.incompatible++;
    return { ...decision, evidence: "incompatible", recordedPlan: e.plan };
  }
  if (!plan) return { ...decision, evidence: "unperformed" };

  // Key draws by occurrence so a skipped opportunity cannot shift the other arm's stream.
  let actual = e.actual;
  if (s.mode === "simulate") {
    const delta = e.response === "stall" ? -2 : parseInt(digest([s.seed, e.id])[0], 16) % 4 - 1;
    actual = { ...plan, reps: plan.reps.map(n => Math.max(1, n + delta)) };
  }
  const evidence = s.mode === "simulate" ? "synthetic" : "observed";
  const row = { ...actual, id: e.id, at: e.at, evidence };
  const { volume } = operation(engine, { observe: {
    catalog, as_of: id(e.at), history: { workouts: [workout(row)] },
  } }).observed;
  const credit = volume.muscles[0].completed_credit;
  const attained = credit >= s.snapshot.targetSets * 1000000;
  totals.outcomes++;
  totals.realizedCredit += credit;
  if (attained) totals.targetAttained++;
  const workloadChange = Math.abs(actual.reps.length - (state.previousSets ?? actual.reps.length));
  totals.workloadVolatility += workloadChange;
  state.previousSets = actual.reps.length;
  state.history.push(row);
  if (e.accept) state.context = advance(state.context, intent);
  return { ...decision, evidence,
    actual, credit, attained, workloadChange, advanced: e.accept };
}

export async function compare(scenario, { checkpoint, stopAfter, budget = 64 } = {}) {
  validate(scenario);
  // Freeze the input identity across asynchronous WASM initialization.
  const s = structuredClone(scenario);
  const input = digest(s);
  const end = stopAfter ?? s.occurrences.length;
  check(integer(end, 1, s.occurrences.length), "stopAfter must be within horizon");
  let run;
  if (checkpoint !== undefined) {
    check(checkpoint?.data?.version === 1 && checkpoint.data.input === input && checkpoint.hash === digest(checkpoint.data)
      && integer(checkpoint.data.next, 1, end - 1), "Checkpoint damaged, mismatched or outside requested suffix");
    run = structuredClone(checkpoint.data);
  } else {
    run = { version: 1, input, next: 0, arms: s.policies.map(p => initial(s, p)), firstDivergence: null };
  }
  const required = 2 * (end - run.next);
  check(integer(budget, 0, 64), "Expected a policy step budget of 0–64");
  check(budget >= required, `Decision budget exhausted: need ${required} policy steps (maximum 64)`);
  const engine = await createCaudex();
  const available = engine.listCapabilities().rankingPolicies;
  const policies = s.policies.map(p => {
    const ranker = p.ranker === undefined
      ? { id: "caudex.session-preference", version: 1, config: 0 } : p.ranker;
    check(available.some(r => r.id === ranker?.id && r.version === ranker.version),
      "Unavailable replay ranker for " + p.id);
    check(integer(ranker.config, 0, 1) && Object.keys(ranker).length === 3,
      "Invalid replay ranker configuration");
    return { ...p, ranker };
  });
  const steps = [];
  for (; run.next < end; run.next++) {
    const e = s.occurrences[run.next];
    const decisions = run.arms.map((state, i) => {
      try {
        return step(engine, s, policies[i], e, state);
      } catch (error) {
        throw new Error(`Occurrence ${e.id}, policy ${s.policies[i].id}: ${error.message}`, { cause: error });
      }
    });
    const fields = new Set(decisions.flatMap(Object.keys));
    const differences = [...fields].filter(k =>
      JSON.stringify(decisions[0][k]) !== JSON.stringify(decisions[1][k]));
    if (differences.length && !run.firstDivergence) {
      run.firstDivergence = { id: e.id, differences, decisions };
    }
    steps.push({ id: e.id, at: e.at, equipment: e.equipment, feedback: e.feedback,
      ...(e.response && { assumption: e.response }), decisions, differences });
  }
  return { version: 1, input, mode: s.mode, ...(s.mode === "simulate" && { seed: s.seed }),
    targetSets: s.snapshot.targetSets, policies, steps,
    firstDivergence: run.firstDivergence, totals: run.arms.map(a => a.totals),
    checkpoint: { data: run, hash: digest(run) } };
}

async function readScenario(path) {
  check(path, "Usage: node tools/dev/backtest.mjs scenario.json");
  const file = await open(path);
  try {
    const bytes = Buffer.alloc(maxBytes + 1);
    let length = 0;
    while (length <= maxBytes) {
      const { bytesRead } = await file.read(bytes, length, bytes.length - length);
      if (!bytesRead) return JSON.parse(bytes.toString("utf8", 0, length));
      length += bytesRead;
    }
    throw new Error("Scenario exceeds 65536 bytes");
  } finally {
    await file.close();
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    console.log(JSON.stringify(await compare(await readScenario(process.argv[2])), null, 2));
  } catch (error) {
    console.error("Backtest failed:", error.message);
    process.exitCode = 1;
  }
}
