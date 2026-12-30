import { workout } from "./volume-coach.js";

const bytes = value => ({ bytes: value });

// Use the first prescribed working or top set, even when the athlete
// reordered the session. An added set must never stand in for a skipped one.
function representative(entry, lift) {
  const index = lift.sets.findIndex(set => ["top", "working"].includes(set.kind));
  if (index < 0 || !entry.tracked) return;
  const members = entry.rotation?.members ?? entry.tracked.prescription;
  const member = members?.find(m => m.exerciseId === lift.exerciseId);
  const setId = member?.sets?.[index]?.setId;
  if (!setId) return;
  const position = entry.tracked.exercises.findIndex(e => e.id === member.membershipId && e.exerciseId === lift.exerciseId);
  const actual = entry.completion.exercises[position]?.sets.find(s => s.id === setId);
  if (!actual || actual.kind !== lift.sets[index].kind) return;
  const selected = { ...actual, targetMetrics: lift.sets[index].targetMetrics };
  const projected = workout({ ...entry.completion, exercises: [{ exerciseId: lift.exerciseId, sets: [selected] }] },
    new Set([lift.exerciseId]), new Map());
  projected.exercises[0].sets[0].id = bytes(setId);
  return projected;
}

function projectLift(engine, id, observations) {
  const times = observations.map(o => Math.floor(Date.parse(o.workout.completed_at.bytes) / 1000));
  const { plateau_rows: rows } = engine.adaptVolume({ version: 1, operation: { plateau_rows: {
    exercise: { id: bytes(id) }, history: { workouts: observations.map(o => o.workout) },
    window: { start: Math.min(...times), end: Math.max(...times) + 1 },
  } } }).result;
  const byId = new Map(rows.map(row => [row.source.workout_id, row]));
  // Analytics is time ordered. The policy requires accepted occurrence order.
  return observations.flatMap(({ workout, ...context }) => {
    const row = byId.get(workout.id.bytes);
    return row ? [{ ...context, row }] : [];
  });
}

// Held visits are extra training. A deleted advance still resolves a turn.
export function resolvedTurn(entry) {
  return entry.rotation ? entry.rotation.decision === "advance" : entry.advanced === true;
}

export function programAdherence(entries) {
  const turns = entries.filter(resolvedTurn);
  return { numerator: turns.filter(entry => entry.completion).length, denominator: turns.length };
}

export function plateauRequests(athlete, engine) {
  const rotation = athlete.entries.findLast(e => e.rotation?.decision === "advance")?.rotation;
  const requests = [];
  for (const instance of [athlete.planning?.instance.id, rotation?.next.instance_id.bytes]) {
    if (!instance) continue;
    const recent = [];
    for (let i = athlete.entries.length - 1; i >= 0 && recent.length < 32; i--) {
      const entry = athlete.entries[i];
      if (resolvedTurn(entry) && (entry.rotation?.next.instance_id.bytes ?? entry.intent?.instanceId) === instance) {
        recent.push(entry);
      }
    }
    if (!recent.length) continue;
    const lifts = new Map();
    const adherence = programAdherence(recent);
    let revision;
    for (const entry of recent.reverse()) {
      revision = entry.rotation?.next.revision ?? entry.proposal.occurrence.afterRevision;
      if (!entry.completion) continue;
      for (const lift of entry.prescription?.exercises ?? []) {
        const projected = representative(entry, lift);
        if (!projected) continue;
        const id = lift.exerciseId;
        const definition = entry.extras?.find(e => e.id === id);
        const equipment = definition?.equipmentIds?.join("+") || "bodyweight";
        if (!lifts.has(id)) lifts.set(id, []);
        lifts.get(id).push({ revision, workout: projected, phase: entry.rotation?.phase ?? (entry.rotation ? "base" : entry.phase),
          technique: projected.exercises[0].sets[0].kind, equipment: bytes(equipment) });
      }
    }
    if (lifts.size) requests.push({ instance_id: bytes(instance), revision,
      lifts: [...lifts].map(([id, samples]) => ({
        exercise_id: bytes(id), adherence, observations: projectLift(engine, id, samples),
      })) });
  }
  return requests;
}

const reasons = {
  persistent: "Repeated missed targets or lower estimated strength at comparable effort.",
  stable: "Performance is steady.", improving: "Estimated strength is improving.",
  insufficient_observations: "Log at least three comparable sessions with effort.",
  incomparable_effort: "Record RPE or reps in reserve at similar effort to compare sessions.",
  insufficient_capability: "More evidence is needed to compare strength.",
  deload: "Recovery work breaks the comparison window.", maintenance: "Maintenance work breaks the comparison window.",
  low_adherence: "Too many missed sessions to distinguish a plateau.",
  changed_technique: "Set type changed.", changed_equipment: "Equipment changed.",
};
const actions = {
  hold: "Keep current targets", reduce_load: "Review a lighter load", reduce_volume: "Review fewer sets",
  change_rep_range: "Review the rep range", switch_progression: "Review the progression method",
  request_benchmark: "Record a comparable benchmark", consider_deload: "Consider a deload", swap_or_rotate: "Review alternatives",
};

export function plateauReview(parent, athlete, { engine, names, add, details }) {
  try {
    for (const request of plateauRequests(athlete, engine)) {
      const report = engine.reviewPlateaus(request);
      const guided = request.instance_id.bytes === athlete.planning?.instance.id;
      const name = guided ? athlete.planning.definition.displayName :
        athlete.entries.findLast(e => e.rotation?.next.instance_id.bytes === request.instance_id.bytes)?.rotation.name;
      const panel = details(parent, "Plateau review · " + (name ?? "Rotation"));
      add(panel, "p", "Compares the first prescribed top or working set across up to 32 advanced sessions regardless of the chart range. This review does not change your plan.");
      for (const finding of report.findings) {
        const id = finding.exercise_id.bytes;
        add(panel, "h3", (names[id] ?? id) + " · " + finding.comparable + " comparable sessions");
        add(panel, "p", reasons[finding.reason] ?? finding.reason.replaceAll("_", " "));
        if (finding.reason === "persistent") {
          add(panel, "p", finding.misses + " consecutive misses · " + finding.declines + " consecutive strength declines");
          panel.open = true;
        }
      }
      if (report.options.length) {
        const id = report.exercise_id?.bytes;
        add(panel, "strong", "Options for " + (report.systemic ? "the program" : names[id] ?? id));
        const list = add(panel, "ol");
        for (const option of report.options) add(list, "li", actions[option]);
      }
    }
  } catch {
    add(parent, "p", "Plateau review unavailable for this history. Your recorded results are unchanged.");
  }
}
