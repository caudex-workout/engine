import {
  ProgramDefinitionError,
  acceptProgramAdvancement,
  acceptCheckedProgramAdvancement,
  validateProgramSnapshot,
  defineProgram,
  instantiateProgram,
  programs,
  proposeProgramAdvancement,
  resolveNextSession,
  validateProgram,
  type ProgramDefinition,
  type ProgramDefinitionInput,
  type ProgramStrategyRef,
} from "../packages/npm/workout-engine/src/index.ts";

const strategy: ProgramStrategyRef = {
  id: "caudex.fixed-session",
  versionRequirement: "^0.1.0",
  configVersion: 1,
  config: {},
};
const progression = {
  stateId: "lane:press",
  methodology: {
    id: "caudex.double-progression",
    versionRequirement: "^0.1.0",
    configVersion: 1,
    config: {},
  },
};
const authored = {
  id: "host:program:upper-lower",
  version: "3",
  displayName: "Upper / Lower",
  strategy,
  source: { kind: "host_custom" as const },
  blocks: [{
    id: "main",
    microcycleCount: 1,
    schedule: programs.schedules.rolling(["upper", "lower"]),
    sessionRoles: [{
      id: "upper",
      slots: [
        programs.slots.fixed({ slotId: "press", exerciseId: "bench-press", progression }),
        programs.slots.dynamic({
          slotId: "row",
          candidateExerciseIds: ["barbell-row", "cable-row"],
          progression: { ...progression, stateId: "lane:row" },
        }),
      ],
    }, { id: "lower", slots: [] }],
  }],
};

const definition = defineProgram(authored);
assert(definition.schemaVersion === 1, "definition is versioned");
assert(definition.configurationFingerprint.startsWith("fnv1a64:"), "definition is fingerprinted");
assert(validateProgram(definition).valid, "defined program validates");
authored.blocks[0]!.id = "changed-after-definition";
assert(definition.blocks[0]?.id === "main", "definition snapshots caller input");
assert(
  defineProgram({ ...authored, blocks: [{ ...authored.blocks[0]!, id: "main" }] }).configurationFingerprint === definition.configurationFingerprint,
  "equivalent definitions fingerprint identically",
);

expectError(() => defineProgram({ ...authored, blocks: [] }), ProgramDefinitionError);
const damaged = structuredClone(definition) as ProgramDefinition;
damaged.blocks[0]!.schedule = programs.schedules.rolling(["missing-role"]);
const invalid = validateProgram(damaged);
assert(!invalid.valid && invalid.issues.some((issue) => issue.code === "program.schedule_unknown_role"), "validation reports schedule routing errors");

const instantiated = instantiateProgram(definition, {
  instanceId: "host:instance:42",
  athleteId: "athlete:7",
  startedOn: "2026-08-10",
  lifecycle: "active",
});
assert(instantiated.state.revision === 0 && instantiated.state.instanceId === instantiated.instance.id, "instantiation returns separate versioned instance and state");

expectError(() => resolveNextSession({
  definition,
  ...instantiated,
  occurrence: { id: "occurrence:1" },
}), TypeError);
const firstIntent = resolveNextSession({
  definition,
  ...instantiated,
  occurrence: { id: "occurrence:1" },
  dynamicSelections: { row: "cable-row" },
});
const replayedIntent = resolveNextSession({
  definition,
  ...instantiated,
  occurrence: { id: "occurrence:1" },
  dynamicSelections: { row: "cable-row" },
});
assert(JSON.stringify(firstIntent) === JSON.stringify(replayedIntent), "session resolution is deterministic");
assert(firstIntent.roleId === "upper" && firstIntent.program.exercises[1]?.exerciseId === "cable-row", "resolution preserves role order and explicit dynamic choice");
expectError(() => resolveNextSession({
  definition,
  ...instantiated,
  occurrence: { id: "occurrence:bad-choice" },
  dynamicSelections: { row: "invented-row" },
}), TypeError);

const firstProposal = proposeProgramAdvancement({
  definition,
  ...instantiated,
  intent: firstIntent,
  status: "completed",
});
assert(instantiated.state.revision === 0, "proposing does not mutate accepted state");
for (const lifecycle of ["paused", "completed", "abandoned"] as const) {
  expectError(() => proposeProgramAdvancement({
    definition, ...instantiated, instance: { ...instantiated.instance, lifecycle },
    intent: firstIntent, status: "completed",
  }), TypeError);
}
expectError(() => acceptProgramAdvancement({ ...instantiated.state, completed: true }, firstProposal), TypeError);
expectError(() => acceptProgramAdvancement(instantiated.state, {
  ...firstProposal, occurrence: { ...firstProposal.occurrence, status: "skipped" },
}), TypeError);
const afterFirst = acceptProgramAdvancement(instantiated.state, firstProposal);
assert(afterFirst.revision === 1 && afterFirst.sessionCursor === 1 && afterFirst.completedOccurrenceCount === 1, "acceptance advances exactly one occurrence");
expectError(() => acceptProgramAdvancement(afterFirst, firstProposal), TypeError);

const secondIntent = resolveNextSession({
  definition,
  instance: instantiated.instance,
  state: afterFirst,
  occurrence: { id: "occurrence:2" },
});
assert(secondIntent.roleId === "lower", "rolling schedules use the accepted cursor");
const afterSecond = acceptProgramAdvancement(afterFirst, proposeProgramAdvancement({
  definition,
  instance: instantiated.instance,
  state: afterFirst,
  intent: secondIntent,
  status: "skipped",
}));
assert(afterSecond.completed && afterSecond.completedOccurrenceCount === 1, "skips consume schedule position without becoming completions");
expectError(() => resolveNextSession({
  definition,
  instance: instantiated.instance,
  state: afterSecond,
  occurrence: { id: "occurrence:3" },
}), TypeError);

// Structural v1 only. The budget is opaque host configuration, and the
// supplementary character exercises both UTF-16 code units in the reference.
const baseline: ProgramDefinitionInput = {
  id: "guided", version: "1", displayName: "Défi 🏋", strategy,
  blocks: [{
    id: "base", microcycleCount: 1, phase: "custom",
    musclePriorities: [{ muscleId: "chest", priority: "emphasize" }],
    schedule: programs.schedules.hybrid(["upper"], [{ occurrenceId: "swap", roleId: "lower" }]),
    sessionRoles: [
      { id: "upper", slots: [] },
      { id: "lower", slots: [], trainingContext: { musclePriorities: [{ muscleId: "chest", priority: "maintain" }] } },
    ],
    configuration: { minutes: 35, unit: "kg" },
  }, {
    id: "end", microcycleCount: 1, schedule: programs.schedules.rolling(["rest"]),
    sessionRoles: [{ id: "rest", slots: [] }],
  }],
};
const guided = defineProgram(baseline);
assert(guided.configurationFingerprint === "fnv1a64:6ee16bb65b4156d0", "structural v1 Unicode reference");
const reordered = structuredClone(baseline);
reordered.blocks[0]!.configuration = { unit: "kg", minutes: 35 };
assert(defineProgram({ schemaVersion: 1, ...reordered }).configurationFingerprint === guided.configurationFingerprint,
  "sorted nested keys and explicit default schema preserve identity");
assert(defineProgram({ ...baseline, displayName: "Défi" }).configurationFingerprint === "fnv1a64:759ffd4ed9ac384b",
  "structural v1 rename changes identity");
reordered.blocks[0]!.configuration = { unit: "kg", minutes: 40 };
assert(defineProgram(reordered).configurationFingerprint === "fnv1a64:3149e7a51b09ff8c",
  "structural v1 budget edit changes identity");

const run = instantiateProgram(guided, { instanceId: "run", athleteId: "athlete:7" });
assert(run.instance.lifecycle === "planned" && JSON.stringify(run.instance.configuration) === "{}", "instance defaults");
const start = { definition: guided, ...run, instance: { ...run.instance, lifecycle: "active" as const } };
assert(resolveNextSession({ ...start, occurrence: { id: "ordinary" } }).roleId === "upper", "unmatched override");
const swap = resolveNextSession({ ...start, occurrence: { id: "swap" } });
assert(swap.roleId === "lower" && swap.phase === "custom", "matching override retains custom phase");
assert(swap.program.trainingContext?.musclePriorities?.map((item) => item.priority).join() === "emphasize,maintain",
  "block priorities precede role priorities even for the same muscle");
expectError(() => proposeProgramAdvancement({ definition: guided, ...run, intent: swap, status: "completed" }), TypeError);
const completed = proposeProgramAdvancement({ ...start, intent: swap, status: "completed" });
const rolled = acceptProgramAdvancement(run.state, completed);
assert(rolled.blockIndex === 1 && rolled.microcycleIndex === 0 && rolled.sessionCursor === 0 && !rolled.completed,
  "override consumes the original turn and rolls to the next block");
const end = { ...start, state: rolled };
const last = resolveNextSession({ ...end, occurrence: { id: "last" } });
const skipped = proposeProgramAdvancement({ ...end, intent: last, status: "skipped" });
const terminal = acceptProgramAdvancement(rolled, skipped);
const turns = [completed.occurrence, skipped.occurrence];
assert(turns.map((turn) => turn.status).join() === "completed,skipped" && terminal.revision === turns.length,
  "two accepted turns retain their dispositions");
assert(terminal.completedOccurrenceCount === 1 && terminal.completed && terminal.blockIndex === 1 &&
  terminal.microcycleIndex === 1 && terminal.sessionCursor === 0, "structural v1 terminal cursor and actual completions");

// Restore requires neither a dynamic selection nor a hypothetical next turn.
assert(validateProgramSnapshot({ definition, ...instantiated }).valid, "restore before a dynamic selection");
assert(validateProgramSnapshot({ ...end, state: terminal }).valid, "restore a completed run");
for (const forged of [
  { ...terminal, revision: 1 },
  { ...terminal, completedOccurrenceCount: 3 },
  { ...terminal, blockIndex: 0 },
  { ...terminal, sessionCursor: 1 },
  { ...terminal, completed: false },
  { ...rolled, microcycleIndex: 1 },
]) {
  assert(!validateProgramSnapshot({ ...end, state: forged }).valid, "reject unreachable cursor");
}
assert(!validateProgramSnapshot({ ...end, instance: { ...end.instance, athleteId: "" } }).valid,
  "reject missing athlete identity");
assert(!validateProgramSnapshot({ ...end, state: {
  ...rolled, strategyState: { schemaVersion: -1, data: {} },
} }).valid, "reject invalid stored strategy state");
const acceptance = { ...end, intent: last, status: "skipped" as const, proposal: skipped };
assert(acceptCheckedProgramAdvancement(acceptance).completed, "accept a checked skip");
expectError(() => acceptCheckedProgramAdvancement({ ...acceptance, state: terminal }), TypeError);
expectError(() => acceptCheckedProgramAdvancement({ ...acceptance, proposal: {
  ...skipped, nextState: { ...terminal, sessionCursor: 1 },
} }), TypeError);
expectError(() => acceptCheckedProgramAdvancement({ ...acceptance, proposal: {
  ...skipped, occurrence: { ...skipped.occurrence, occurrenceId: "substitute" },
} }), TypeError);

const fixedDefinition = programs.presets.fixedWeekdayUpperLower({ id: "fixed", version: "1", strategy });
const fixed = instantiateProgram(fixedDefinition, { instanceId: "fixed:1", athleteId: "athlete:7" });
expectError(() => resolveNextSession({
  definition: fixedDefinition,
  ...fixed,
  occurrence: { id: "fixed-occurrence", weekday: "tuesday" },
}), TypeError);
assert(resolveNextSession({
  definition: fixedDefinition,
  ...fixed,
  occurrence: { id: "fixed-occurrence", weekday: "monday" },
}).roleId === "upper", "weekday interpretation remains explicit host input");

for (const [schedule, occurrence, expectedRole] of [
  [programs.schedules.frequencyTargeted(3, ["upper", "lower"]), { id: "frequency:1" }, "upper"],
  [programs.schedules.explicitDates([{ date: "2026-08-10", roleId: "upper" }]), { id: "dated:1", date: "2026-08-10" }, "upper"],
  [programs.schedules.hybrid(["upper", "lower"], [{ occurrenceId: "hybrid:1", roleId: "lower" }]), { id: "hybrid:1" }, "lower"],
] as const) {
  const scheduledDefinition = defineProgram({
    id: `schedule:${schedule.kind}`, version: "1", displayName: schedule.kind, strategy,
    blocks: [{ id: "main", microcycleCount: 1, schedule, sessionRoles: [{ id: "upper", slots: [] }, { id: "lower", slots: [] }] }],
  });
  const scheduled = instantiateProgram(scheduledDefinition, { instanceId: `instance:${schedule.kind}`, athleteId: "athlete:7" });
  assert(resolveNextSession({ definition: scheduledDefinition, ...scheduled, occurrence }).roleId === expectedRole, `${schedule.kind} schedule resolves explicit host facts`);
}

for (const create of [
  programs.presets.asynchronousUpperLower,
  programs.presets.fixedWeekdayUpperLower,
  programs.presets.pplRotation,
  programs.presets.structuredHypertrophyBlock,
]) {
  const preset = create({ id: `preset:${create.name}`, version: "1", strategy });
  assert(preset.source?.kind === "built_in_preset" && programs.validate(preset).valid, "structural preset is embedded and replayable");
}

console.log("first-class TypeScript program planning lifecycle validated");

function assert(condition: unknown, message: string): asserts condition {
  if (!condition) throw new Error(message);
}

function expectError(action: () => unknown, errorType: abstract new (...args: never[]) => Error): void {
  try {
    action();
    throw new Error("expected operation to fail");
  } catch (error) {
    if (!(error instanceof errorType)) throw error;
  }
}
