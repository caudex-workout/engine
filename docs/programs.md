# Program planning

Program planning lets a host describe reusable training structure and resolve
one intended session at a time without making Caudex own a calendar or stored
program. It extends the [programming hierarchy](programming-hierarchy.md): the
lifecycle resolves a `PlannedSessionIntent`; a strategy expresses the slots and
their lanes; the shared planner resolves the session; and progression
prescribes and evaluates each selected lane.

The typed Zig lifecycle API and its current v0.1 protocol snapshots are
authoritative for the released contract. The generic canonical execution
boundary and npm facade expose the planning kernel through `composeSession`;
the C ABI remains the same caller-buffer operation boundary rather than adding
a convenience object model. See [session composition](session-composition.md)
for the result and constraint semantics.

The v0.1 lifecycle `program_planning.PlannedSessionIntent` and the direct-Zig
`programs.intent.PlannedSessionIntent` consumed by `planning.buildProblem` are
not interchangeable protocol records. The latter is the kernel's new strategy
output. Until a versioned migration adds an explicit conversion, the planner
portion of the diagram below describes the architecture and direct Zig path,
not a newly available end-to-end v0.1 binding workflow.

## The planning model

```text
ProgramDefinition --instantiate--> ProgramInstance + ProgramState
      |                                        |
      |                             SessionOccurrence
      |                                        |
      +-----------------resolvePlannedSession-+
                                               v
                                  PlannedSessionIntent
                                               |
                              build PlanningProblem -> solve
                                               |
                                  ResolvedSessionPlan -> prescribe
                                               |
                                  recommend / track / evaluate
                                               |
                                      proposeAdvancement
                                               v
                                   ProgramStateProposal
                                               |
                                      host accepts or rejects
```

The values in that diagram are deliberately distinct:

| Value | What it represents |
| --- | --- |
| `ProgramDefinition` | A reusable versioned blueprint: session roles, schedule policy, phases, ordered slots, program strategy configuration, and program training context. |
| `ProgramInstance` | One host-owned run of a captured definition. It is not an account, a mutable authoring record, or a calendar subscription. |
| `ProgramState` | The accepted dynamic planning position for that instance. It is input to a calculation, never hidden engine state. |
| `SessionRole` | A stable reusable session identity, such as `upper-a`; schedules refer to roles. |
| `SessionOccurrence` | One explicit occurrence of a role in an instance/sequence. It can be planned or previewed without being completed. |
| `PlannedSessionIntent` | The immutable result of resolving one occurrence: applicable phase, role, slots, and planning provenance. The released lifecycle intent and the kernel strategy intent are distinct transitional values. |
| `ProgramStateProposal` | A proposed successor to the supplied state after explicit evidence. Only the host can accept/persist it. |

Do not use a display name or a bare exercise ID in place of any of these stable
identities. `SessionRole`, slot, exercise, and progression-lane identifiers
are all different.

## Author a definition

A definition declares the structure that repeats. Give the definition a stable
host ID and an explicit revision/version. It must contain bounded schedule and
phase data and reference stable `SessionRole` values. A role resolves to an
ordered list of slots; a slot preserves the existing programming identities:

```text
slotId       the role within its planned session
exerciseId   the catalog movement
stateId      the progression-method lane
```

For example, a three-role plan might use the roles `upper-a`, `lower-a`, and
`upper-b`. `upper-a` can have a `primary-press` slot using
`host:incline-press` and the `block-1-primary-press` progression lane. If a
later phase changes it to a flat press, the host chooses an explicit lane
policy; the new exercise does not silently inherit `block-1-primary-press`.
Two slots may prescribe the same exercise, but they need distinct active
`slotId` and `stateId` values when their configuration or progress differs.

Validate before storing or instantiating:

```zig
// Schematic: consult the current typed Zig declarations for exact fields.
const checked = try programs.validateDefinition(allocator, definition);
defer checked.deinit();
```

Validation catches structural problems such as unsupported strategy/method
references, duplicate identities that make slot routing ambiguous, an unknown
role referenced by a schedule, invalid bounded phase/schedule data, and
incompatible configuration. A rejected definition is not partially
instantiated.

## Schedules and occurrences

Schedules say which role is intended next; they do not read time. A
weekday-oriented host supplies the relevant local date/time-zone interpretation
as explicit input. A rolling host supplies the current accepted sequence facts
and the occurrence it wants to resolve. In both cases, Caudex receives an
explicit `SessionOccurrence`.

This is intentional:

- Caudex does not decide the device time zone, daylight-saving behavior,
  holidays, reminders, or calendar-provider synchronization.
- It does not infer whether a missed occurrence is skipped, deferred, or
  completed late. The host records and supplies that choice.
- Planning the same definition, instance, state, occurrence, context, catalog,
  and explicit `asOf` value gives the same intent. Previewing does not advance
  the program.

When a product needs a “next workout” button, its orchestration layer derives
the requested occurrence from its own calendar/rolling-cadence policy and then
calls the deterministic planner. That keeps calendar policy out of the core
and makes the requested occurrence replayable.

## Phases and deloads

Use `programs.definition.ProgramBlockDefinition` (also exported as `Block`)
with `programs.lifecycle` for planner-facing Zig programs. A block without a
`mesocycle` keeps its original phase and lanes. The optional version 1 policy
works on both rolling and finite schedules. Its positions count accepted
microcycles or occurrences within the block, starting at zero. They never
count elapsed weeks. For a weekly rotation, six completed rotations represent
six training weeks. The host still owns calendar interpretation.

Declare up to 64 strictly increasing steps starting at zero. Each step applies
until the next start and describes the complete working phase. For example,
the following policy assumes an existing percentage bench lane and a
dynamic-RIR accessory lane.

```zig
const policy: programs.mesocycle.Policy = .{
    .steps = &.{
        .{ .start = 0, .phase = .accumulation, .targets = .{
            .volume_targets = chest_and_delt_targets,
            .assignments = &.{.{ .lane_id = raise, .rir = 3 }},
        } },
        .{ .start = 2, .phase = .specialization, .targets = .{
            .volume_targets = chest_and_delt_targets,
            .assignments = &.{.{ .lane_id = raise, .rir = 1 }},
        } },
    },
    .scheduled_at = 5,
    .allow_early = true,
    .deload = .{ .assignments = &.{
        .{ .lane_id = bench, .load_percentage = 60, .set_ceiling = 2 },
        .{ .lane_id = raise, .rir = 5, .set_ceiling = 1 },
    } },
};
```

Maintenance, transition and recovery are authored phases with the same
rules. Phase names carry no implicit prescription. Up to 64 assignments
per step address inherited lanes by unique state ID. A replacement uses a
fresh ID. Set ceilings can only reduce an exercise policy's budget. RIR,
whole RPE and percentage apply to dynamic RIR, strength RPE and percentage
or AMRAP respectively. The progression method still owns rounding and
evaluation. Unsupported combinations fail definition validation.

### Volume and lane state

1. Resolve the session through `programs.lifecycle.resolvePlannedSession`.
   Phase assignments apply to copies of the original lanes. A deload has
   its own assignments and inherits the current step's volume targets when
   it supplies none.
2. Pass the intent to `programs.mesocycle.resolveVolume` with caller-owned
   target storage. Nonempty phase ranges replace strategy preferences.
   Accepted adaptations must match the authored target, instance, evidence
   policies and window. Retain inapplicable adaptations separately during a
   deload. Athlete overrides replace preferences. Strategy and phase hard
   caps remain binding, and temporary limits can tighten them further.
   A missing muscle with a strategy cap is an error. Use the returned
   targets for volume accounting and pass that evidence into composition.
3. Use `lifecycle.carryLane` on a copy of a resolved slot to attach a
   separately accepted exercise proposal. Keep the same state ID, method,
   compatible configuration and exercise. Adaptive carry requires an
   exercise policy whose state pins the movement during selection. For
   other methods use fixed slots. Reset explicitly on substitution or
   incompatibility. A phase change never commits exercise progress.
   A host can retain the last working state across a deload by declining
   its lane proposals.

### Decisions and replay

Omit `scheduled_at` for no scheduled reduction. A declared deload lasts one
position. `fatigueAdvisory` interprets an explicit recovery status and issues
no proposal. Call `proposeDeload` for an allowed early intervention before
the scheduled position, or for an authored `modified` alternative at that
position. Microcycle decisions must precede its first session. Discarding
the proposal preserves the original schedule. Accepting it through
`acceptAdvancement` changes the revision without moving the cursor. Resolve
again before completing the workout. The next position resumes its ordinary
step, and an accepted early decision consumes the block's scheduled deload.
The decision clears when entering another block.

The intent and resolved plan origin carry versioned phase, position, step
start and source. Keep these with the definition fingerprint, instance,
occurrence and revision. The adaptive composition protocol accepts and
returns this optional origin metadata for already resolved work. Completion
proposals carry `from_phase` and `to_phase` alongside the proposed cursor.
Persist only after a revision check. Duplicate completion against the new
revision fails. Previewing never advances either state.

The released canonical v1 `ProgramBlockDefinition` and its fixed-session
bindings stay unchanged under ADR-0011. Their opaque configuration does not
activate this policy. Include policy changes in the planner definition's
revision and fingerprint. Hosts using exhaustive Zig switches over
`definition.Phase` should handle the four added cases.

## Resolve a session and make a recommendation

Instantiate a validated definition once the host has chosen the instance ID,
scope, definition snapshot, and any explicit anchor values. Keep the returned
instance and accepted initial state beside one another in host storage if the
application persists programs.

```zig
const instantiated = try programs.instantiate(allocator, .{
    .definition = definition_snapshot,
    .instance_id = "host:program-instance:42",
    // Host-supplied scope and anchor facts belong here.
});
defer instantiated.deinit();

const intent = try programs.resolvePlannedSession(allocator, .{
    .definition = definition_snapshot,
    .instance = instantiated.instance,
    .state = accepted_program_state,
    .occurrence = requested_occurrence,
    .as_of = "2026-08-10T14:00:00Z",
    .training_context = today_context,
    .catalog = catalog_snapshot,
});
defer intent.deinit();
```

For new direct-Zig session selection, a program strategy produces the kernel
`programs.intent.PlannedSessionIntent`; use it to build a `PlanningProblem`
from the same explicit context and catalog snapshot. `solve` first resolves all
fixed and adaptive slots into a `ResolvedSessionPlan`; only then does the
programming layer prescribe each selected progression lane. The direct Zig
`PlannedRecommendation` keeps the full borrowed resolved plan beside the owned
prescription so planner, occurrence, slot, score, reason, and progression-lane
provenance are not lost at that crossing. A host accepting this result must
persist both parts. The existing canonical/C/WASM/npm program representation
does not yet encode the planner half; it remains a transitional protocol
surface and must not be presented as planner-conformant. Do not rebuild routing
from current definition data or bare exercise IDs.

The solver returns one of `resolved`, `infeasible`, or `search_exhausted`.
`infeasible` means a hard-constraint contradiction was proved; it is not a
generic rejection. `search_exhausted` means the configured candidate or search
bound prevented a conclusion, so it must never be represented as proof that no
workout exists. See [Programming hierarchy](programming-hierarchy.md#bounded-solver-outcomes)
for the direct-Zig bounds and workspace ownership rules.

The following timeline illustrates a rolling plan without implying a calendar
implementation:

```text
definition v3: upper-a -> lower-a -> upper-b (phase: accumulation)
instance 42:  accepted state rev 7; next occurrence = 12
request:      occurrence 12 / role upper-b / explicit asOf + context
result:       planned upper-b intent with its stable slots and lane provenance
host:         accepts recommendation, records a completed workout
evaluation:   produces lane proposals and program advancement proposal
```

If the host edits the definition to v4 before occurrence 12 is completed,
instance 42 still uses its captured v3 snapshot. The host may explicitly start
a new instance from v4; it must not silently reinterpret v3 history.

## Advance only by accepting a proposal

After a completed workout has been evaluated, ask the planner for its state
proposal using that accepted recommendation, the completed-workout snapshot,
the same instance, and the state revision that was current when the occurrence
was planned:

```zig
const proposed = try programs.proposeAdvancement(allocator, .{
    .instance = instance_snapshot,
    .state = accepted_program_state,
    .recommendation = accepted_recommendation,
    .completed_workout = completed_workout,
    .as_of = completed_workout.completed_at,
});
defer proposed.deinit();

// Application code—not Caudex—checks the expected revision and persists an
// explicit decision to accept or reject `proposed.program_state_proposal`.
```

An `ok` calculation and a `ProgramStateProposal` do not mean the state has
advanced. The host may discard a proposal for a preview, reject it because the
workout was edited, or compare-and-set it against the stored state revision.
It can atomically persist an accepted program state, accepted recommendation,
completed workout, and compatible per-slot progression proposals when its
database supports that transaction.

Program-state advancement and exercise progression are separate acceptance
decisions. A program proposal does not automatically persist every `stateId`
lane proposal; accepting a lane proposal does not automatically advance phase
or occurrence state. Store their recorded provenance and resolve a conflict at
the host boundary rather than turning a persistence conflict into an engine
validation error.

## Snapshot, version, and portability rules

Keep these values with an accepted planning decision:

- definition ID, schema version, host revision/version, and content fingerprint;
- instance ID and its captured definition identity/fingerprint;
- program-state schema/version and host persistence revision/fingerprint;
- occurrence, role, phase, and stable ordered-slot identities;
- selected program strategy and each progression method's ID, version,
  configuration version, configuration, and input state;
- normalized planning-problem fingerprint, planner ID/version, configured
  candidate/search bounds, tie-break policy, and explored-state count;
- resolved-session-plan slots, optional omissions and reasons, and the
  planner's selection/order rationale;
- resolved training-context/profile provenance and exact catalog projection;
- accepted recommendation, completed-workout evidence, and proposal/acceptance
  provenance.

Those snapshots make replay possible after a user changes their profile, a
catalog record changes, or an author publishes a new definition revision.
Missing information stays unknown—do not fill it with a current profile,
catalog, or calendar lookup while replaying history.

For export/import, use the canonical portable types. They carry host-neutral
program definitions, instances, accepted state, and accepted recommendation/
progression evidence as versioned records. The portable protocol validates
ordering and references, then lets the host choose its merge/replace and
conflict policy. It is not an account sync protocol and must never carry
credentials, authorization data, calendar tokens, or instructions to overwrite
unrelated/newer host state.

## What program planning does not do

Program planning does not provide a hosted calendar, schedule UI, reminders,
notifications, recovery or fatigue estimation, medical assessment, inferred
deloads, volume optimization, wearable import, user accounts, synchronization,
or required persistence. It also does not turn a program definition into a
workout template or a planned occurrence into an accepted/active workout.

For profile/context precedence, see [athlete profiles and training
context](athlete-profiles-and-training-context.md). For slot and progression
routing, see [programming hierarchy](programming-hierarchy.md). ADR-0011 now
governs the session-planning kernel; it supersedes the fixed-session and
generic-methodology portions of [ADR-0010](adr/ADR-0010-deterministic-program-planning.md),
not its lifecycle guarantees.

## Protocol migration status

The v0.1 C, WASM/npm, portable, persistence, canonical engine, and generic
methodology records remain released compatibility surfaces. They currently
retain their historical fixed-session or single-methodology contracts. Do not
encode a `PlanningProblem`, planner outcome, or progression lane by
overloading one of those existing records. A future protocol migration must be
explicitly versioned and preserve historical methodology records rather than
reinterpreting them as lanes.
