// Journal metadata stays outside engine inputs and definition fingerprints.
export const planners = {
  structural: Object.freeze({ model: "structural", version: 1 }),
  authored: Object.freeze({ model: "authored", version: 1 }),
  recipe: Object.freeze({ model: "recipe", version: 1 }),
};

// Older journals have only guided enrollment or independent tracking. An
// explicit null pauses all programs, even if a guided cycle remains saved.
export function activeProgram(athlete) {
  const id = athlete.activeProgramId;
  if (id === undefined) {
    return athlete.planning && { kind: "guided", id: athlete.config.program, ...athlete.planning };
  }
  if (id === null) return;
  const definition = athlete.authoredPrograms?.find(program => program.id === id);
  return { kind: definition ? "authored" : "library", id, definition, ...programRun(athlete, id) };
}

// Visits are immutable snapshots of the supplied cursor and proposed successor.
// Derive the current position from the decision so restore and replay agree.
export function programRun(athlete, id) {
  const prior = athlete.entries.findLast(entry => entry.rotation?.selection.id === id)?.rotation;
  const state = prior?.decision === "advance" ? prior.next : prior?.before;
  return { prior, state };
}

export function canSwitch(athlete) {
  const last = athlete.entries.findLast(e => e.rotation)?.rotation;
  return !athlete.workoutId && !athlete.pending && !athlete.preview && (!last || Boolean(last.decision));
}

// Rest belongs to the preceding resolved turn. Extra work and switching
// programs cannot consume it or start another countdown.
function restTurn(athlete, program, prior) {
  if (!prior || prior.selection.id !== program.id || !prior.decision) return;
  const turn = prior.decision === "advance" ? prior : athlete.entries.findLast(({ rotation }) =>
    rotation?.decision === "advance" && rotation.before.instance_id.bytes === prior.before.instance_id.bytes)?.rotation;
  if (turn && !turn.next.complete) return turn;
}

export function restRemaining(athlete, program, prior) {
  const turn = restTurn(athlete, program, prior);
  if (!turn) return 0;
  const days = program.roles[turn.before.session_cursor].restDays ?? 0;
  return Math.max(0, days - (turn.restTaken ?? 0));
}

export function finishRest(athlete, program, prior) {
  if (!canSwitch(athlete) || athlete.activeProgramId !== program.id || !restRemaining(athlete, program, prior)) {
    throw new Error("Check the active program before finishing a rest day.");
  }
  const turn = restTurn(athlete, program, prior);
  turn.restTaken = (turn.restTaken ?? 0) + 1;
}

export function nextCycleNumber(athlete) {
  // Resuming an older instance must never reuse a later volume window.
  let latest = athlete.cycle;
  for (const saved of Object.values(athlete.pausedGuided ?? {})) latest = Math.max(latest, saved.cycle);
  for (const entry of athlete.entries) if (entry.cycle) latest = Math.max(latest, entry.cycle);
  return latest + 1;
}
