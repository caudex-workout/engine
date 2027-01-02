# Declarative programs v1

A host can author a [program definition](../../examples/typescript-node/upper-lower.json)
as JSON. The [TypeScript consumer](../../examples/typescript-node/custom-program.ts)
runs an upper/lower rotation with chest emphasis, quad maintenance, three
fixed lifts, and accessories selected from four pools. Run it from the
repository root with `zig build test-npm-examples`. That check packs the npm
artifact, installs it in a clean project and verifies all four sessions.

## Compile, save and prepare

Use the existing [execution envelope](../../schemas/operations/v1/execution-request.schema.json)
for C or WASM. The npm engine and its runtime expose the following methods.
The package-level TypeScript `defineProgram` and `instantiateProgram`
helpers keep their separate existing format.

| Operation | Input | Output |
| --- | --- | --- |
| `validateProgramDefinition` | `{ definition }` | `valid`, issues, and a normalized definition for valid declarative input |
| `instantiateProgram` | Normalized definition, instance and athlete IDs, `lifecycle: "active"`, `configuration: {}` | Saved definition, instance and initial state |
| `prepareProgram` | Saved snapshot, catalog ID and version, observation snapshot and today's constraints | `compose` request and conditional `on_completion` proposal |
| `programVisit` | Saved run, action and any disposition or proposal | Checked state, occurrence and proposal when applicable |
| `adaptVolume` | `{ version: 1, operation: { compose } }` | Shared session prescription, conflict or planning failure |

The [canonical schema](../../schemas/v0/canonical.schema.json) defines
`programDefinitionDocument`. The [adaptive schema](../../schemas/adaptation/v1/adaptation.schema.json)
contains the generated `AdaptiveProgramsCompilerSaved`,
`AdaptiveProgramsCompilerPrepare` and `AdaptiveProgramsCompilerPrepared`
definitions. The compiler reuses program lifecycle resolution, mesocycles,
progression lanes, goal resolution and the session planner. There is no
expression language, dynamic code loading or callback execution.

Zig callers use `caudex.programs.compiler.compile`, `instantiate` and
`prepare` with a caller-owned arena allocator. The compiled program and
results borrow input strings and arena storage. Preserve the inputs and
arena until the outputs have been copied or serialized. Pass the prepared
request to `caudex.adaptive_workflow.execute` with operation `.compose`.

Set `configurationFingerprint` to `"auto"` on a new draft. The compiler
hashes the typed document with its fingerprint cleared, including defaults,
pool contents and catalog references. Revalidating the normalized document
preserves the fingerprint. Save the entire instantiation result. Preparation
recompiles that exact document and checks the pinned digest, instance, state
and catalog reference. It rejects `auto` on replay. To edit a program, issue
a new definition version and instantiate it deliberately. A fingerprint is
an identity check, not proof of authenticity.

The host supplies catalog facts matching the declared reference, plus
workouts, time, available equipment and restrictions for the session.
An absent barbell can make the shared plan `unsatisfiable` without
invalidating the definition. A host must only apply `on_completion` after
the matching occurrence has actually completed and its revision still
matches. Store accepted progression and volume changes separately. Attach
them to the prepared lanes and `compose.accepted` as appropriate.

## Restore and resolve a visit

Use `caudex.programs.visit.execute(arena, request)` in Zig, `programVisit` in
the v1 executor or the initialized npm method below. Zig results borrow
the request and arena. Both [recipe](program-library.md) and authored
sources use the same actions.

```ts
const source = { authored: saved };
const restored = engine.programVisit({ schemaVersion: 1, source, action: "validate" });
if (!restored.state.complete) {
  const request = { schemaVersion: 1, source, disposition: "skipped" } as const;
  const { proposal } = engine.programVisit({ ...request, action: "propose" });
  const accepted = engine.programVisit({ ...request, action: "accept", proposal });
  // Persist accepted.state and accepted.occurrence together if still current.
}
```

- Validate with the source alone. Validation checks the pinned definition,
  instance, reachable block, counters and exact terminal position. It needs
  no catalog, time, session or history for an authored run. A finished run
  validates but cannot produce another turn.
- Propose with `completed` or `skipped` and, for an authored calendar, the
  same `localDate` used to resolve the session. The state stays unchanged.
  The occurrence records the requested disposition. Both consume one turn
  in lifecycle v1. A skip records no performance. For a hold or unrelated
  workout retain the prior state.
- Accept against the current source with the original scheduling inputs and
  proposal. For an actual completion use the prepared `on_completion`.
  The engine recomputes the occurrence, disposition, revision, provenance
  and entire successor. A stale or modified proposal fails. Save the returned
  state atomically against the expected revision. The engine holds no journal.
- On a completed proposal or acceptance, supply up to 16 optional `lanes`.
  Each has a unique `stateId`, the proposed policy `state` and any
  `initialLoad` and `loadIncrement` overrides used for that visit. The
  selected role must support the exercise, method and state. An open catalog
  choice cannot prove membership without catalog evidence. Omit lanes for
  skips and snapshot-only validation. Checking a lane does not commit it.

## Document rules

- Use schema version 1, a positive decimal integer string for the definition
  version, and strategy `caudex.declarative` with `configVersion: 1` and
  empty `config`. If supplied, `versionRequirement` must be `0.1.0`.
  `authoring.catalogId` and a positive `catalogVersion` pin host exercise
  facts. The exercise policy version defaults to 1. No latest-version lookup
  or implicit migration occurs.
- Blocks follow array order unless `nextBlockId` selects a successor.
  The last block ends the run unless it names a successor. Each block
  specifies a positive microcycle count and a rotation, frequency target,
  fixed weekday schedule, dated schedule or hybrid. Supply `localDate` with
  the host's ISO date and weekday for calendar-based resolution.
- Each slot is required by default. A fixed lift names its exercise.
  A dynamic slot can name a pool with `poolId`, supply one inline pool,
  or search the supplied catalog. A named pool lists stable exercise IDs.
  Candidate requirements and exclusions still apply. Do not combine an
  explicit pool with `requiredExerciseIds`. Before/after references are
  local to one role. Required and block anchors cannot be optional.
- The first available policy wins in slot, role, block, document order.
  Use `policy` on an item or `defaultPolicy` elsewhere. Assignments replace
  whole configurations. Existing `progression` and `defaultProgression`
  assignments can reference `caudex.exercise-policy` v1 instead. Never set
  both forms at one level. State IDs default to `roleId/slotId` and must
  be unique in the block. Keep accepted state outside the definition.
  For `fixed_double` or `dynamic_double`, `target` starts the rep range
  and `maximum` must be greater. The defaults are 8 and 12.
- Document goals apply to every role. Role `trainingContext.goals` takes
  precedence for scalar values, while practice and maintenance requirements
  accumulate. Put a slot-specific requirement on the role containing it.
  Explicit progression policies remain authoritative. A nonempty role
  `musclePriorities` list replaces the block list. Default weights are 4
  for emphasize, 3 for balanced, 2 for maintain and 1 for deprioritize.
  `expectedDurationMinutes` supplies a fallback soft goal. Provide candidate
  durations when using time limits.
- `authoring.muscleTargets` specifies whole set equivalents per microcycle.
  Minimum sets default to zero and desired exposures to one. Preferred sets
  are required. Optional maximum sets become a hard cap. Each role may
  delegate one `adaptiveBudget` with `slotId`, `muscleId`, `minimumSets`,
  `maximumSets` and `minutesPerSet`. Reference a declared muscle target and
  allow at most eight candidate counts. The shared composer accounts for
  actual work, readiness and accepted adjustments.
- Set `deload.microcycle` to a zero-based position in the block. Its
  `setCeiling` defaults to one. Optional `targetRir` requires dynamic RIR
  lanes. The scheduled deload suspends adaptive set budgeting for that
  session. Use this rule instead of a bare deload phase.

## Bounds and diagnostics

Allow up to 32 blocks, 64 roles per block, 16 items per role, 256 items
in total, 32 named pools and 32 IDs per pool or candidate filter. Ordering
lists have at most 16 references. Schedules allow 366 entries or seven
distinct weekdays. A block with a deload supports 64 lanes. Use up to 16
priorities, 128 muscle targets and 128 combined goal requirements.
IDs are nonempty UTF-8 strings of at most 200 bytes.

Validation returns a structured issue with a document path. For example,
`program.pool_unknown` at
`/definition/blocks/0/sessionRoles/0/items/1/dynamic/poolId` identifies the
unresolved pool. Cycles include implicit block edges and transitive item
ordering. Malformed wire values, stale snapshots and unsupported operation
versions use the runtime error channel. Fix authoring issues before
instantiation.

## Relationship to first-party programs

The [program library](program-library.md) and custom programs share the
planner. The consumer tests compare both roles of an independently authored
`full_body_2` with the preset, including complete slot assignments and
prescriptions. The other full-body frequencies, upper/lower, push/pull/legs,
novice linear, intermediate strength/hypertrophy, powerlifting and scheduled
specialization can likewise be authored for finite blocks. Use role budgets
for feedback-adaptive hypertrophy and supply accepted adjustments at runtime.

The library's indefinite manual rotations and readiness-based reordering
of `rolling_recovered` are outside this format. The compiler also excludes
conditional branching, executable policies, opaque role or block settings
and embedded accepted state. Host restrictions and availability belong in
the preparation request. Existing fixed-session documents retain their
original validation, instantiation and resolution paths.
