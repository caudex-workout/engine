import {
  acceptProgramAdvancement,
  defineProgram,
  instantiateProgram,
  programs,
  proposeProgramAdvancement,
  resolveNextSession,
} from "../../packages/npm/workout-engine/dist/index.js";

export const maxOccurrences = 32;

function block(id, phase, microcycleCount) {
  return {
    id,
    phase,
    microcycleCount,
    schedule: programs.schedules.rolling(["upper"]),
    // The adaptive composer selects exercises after the schedule resolves.
    sessionRoles: [{ id: "upper", slots: [] }],
  };
}

function schedule(strategy) {
  const blocks = [];
  if (strategy === "rolling") {
    blocks.push(block("build", "accumulation", maxOccurrences));
  } else {
    for (let i = 0; i < maxOccurrences; i += 3) {
      const remaining = maxOccurrences - i;
      blocks.push(block(`build-${i}`, "accumulation", Math.min(2, remaining)));
      if (remaining >= 3) blocks.push(block(`deload-${i + 2}`, "deload", 1));
    }
  }
  return defineProgram({
    id: `backtest-${strategy}`,
    version: "1",
    displayName: `Backtest ${strategy}`,
    source: { kind: "host_custom" },
    strategy: {
      id: "caudex.fixed-session",
      versionRequirement: "^0.1.0",
      configVersion: 1,
      config: {},
    },
    blocks,
  });
}

// Only the versioned reference and accepted cursor travel in checkpoints.
const definitions = new Map(["rolling", "structured"].map((name) => [name, schedule(name)]));

function definitionFor(strategy) {
  const definition = definitions.get(strategy);
  if (!definition) throw new TypeError("Expected rolling or structured strategy");
  return definition;
}

export function start(strategy, athleteId, date) {
  const program = instantiateProgram(definitionFor(strategy), {
    instanceId: `backtest-${strategy}`,
    athleteId,
    startedOn: date,
    lifecycle: "active",
  });
  return { strategy, ...program };
}

export function resolve(context, id, date) {
  return resolveNextSession({
    ...context,
    definition: definitionFor(context.strategy),
    occurrence: { id, date },
  });
}

export function advance(context, intent) {
  const proposal = proposeProgramAdvancement({
    ...context,
    definition: definitionFor(context.strategy),
    intent,
    status: "completed",
  });
  return { ...context, state: acceptProgramAdvancement(context.state, proposal) };
}
