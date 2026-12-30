# Browser capability audit

For the original athlete-facing gaps, current implementation and next work,
see the [v0.2.0 stabilization roadmap](../../docs/implementation-plans/v0.2.0-stabilization/README.md).

The original page could recommend with two methodologies, compose a mixed
session, suggest swaps, preview three program schedules, calculate muscle
volume and run a two-workout feedback example. Those panels used independent
snapshots. Only the [separate IndexedDB sample](indexeddb-workout.js) could
reload a workout, log prescribed results, evaluate and accept state. There
was no way on the page to train repeatedly, log actual performance, follow a
proposal into the next workout or reproduce most programming decisions.

The tables use the [public npm facade](../../packages/npm/workout-engine/src/index.ts)
and [adaptive request types](../../packages/npm/workout-engine/types/adaptation.d.ts)
as the browser boundary. **Athlete** means a guided local workflow. **Demo**
means an isolated panel. **Lab** means the operation can be run with a valid
JSON input. Start with the supplied samples or paste a snapshot from an earlier
run. Running them does not modify an athlete. Coverage describes reachable
operations, not exhaustive tests of every policy combination.

## Personal and sandbox journals

Today uses the packaged tracking commands for independent, repeated and
prescribed workouts. The editor supports timed and distance efforts, target
revisions, set duplication, set types, corrections, skips and substitutions
before or after an exercise has started. History retains the tracking record
alongside the public completion projection for new workouts. The program cursor and tracking
snapshot commit together. History annotations do not replay past decisions.
Set corrections revise the tracked workout and rebuild its completion with
`completeForEvaluation`. The host rolls back downstream decisions after
confirmation. Progress uses `calculateVolume` and adaptive capability estimates. The original scenario
journal, request inspector, replay tools and independent demos live under
`#developer` with separate storage. See the [app guide](README.md) for
installation, migration and backup behavior.

## Public operations

| Capability | Where | Exercise it |
| --- | --- | --- |
| Profile and today's context | Athlete, Lab | Change equipment or goals. Compare durable facts with a temporary constraint. Inspect `defineAthleteProfile`, `diffAthleteProfiles`, `resolveTrainingContext` and `toAdaptiveGoals`. |
| Discovery and validation | Lab | Run `listCapabilities`, `listMethodologies`, `describeMethodology`, `validateMethodologyConfiguration` and `validateMethodologyState` against the loaded build. |
| Standalone prescription | Demo, Lab | Switch between double progression and RPE top set/backoff. Edit the `recommendSession` snapshot and inspect explanation references. |
| Standalone evaluation | Lab | Replay `evaluatePerformance` with changed results and inspect the proposed methodology state. |
| Exercise library | Athlete | Search package aliases and custom exercises, filter by setup, inspect past sets, archive a referenced lift and restore it. |
| Templates | Athlete | Save from History, add or swap with the exercise picker, reorder, duplicate, edit per-set targets and start independent sessions with `workflows.startTemplate`. |
| My programs | Athlete | Pin template revisions, validate and instantiate a declarative rotation, prepare and compose visits, then evaluate and accept adaptive lanes through rotation review. |
| Selection and substitution | Athlete, Demo, Lab | Use `rankExercises` or `findSubstitutes` with explicit equipment, exclusions and preferences. Inspect rejected candidates and score components. |
| Preference learning | Lab | Supply opportunity revisions to [`reviewPreferences`](../../docs/contracts/preferences.md). A forced swap and a voluntary one provide different evidence. |
| Mixed progression | Athlete, Demo, Lab | Edit `composeSession` constraints. Run `recommendProgram` and `evaluateProgram` with stable state IDs for each lane. See the [mixed example](../typescript-node/mixed-progression.ts). |
| Structural programs | Athlete, Demo, Lab | Run `defineProgram`, `validateProgram`, package-level `instantiateProgram` (shown as `instantiateStructuralProgram`), `resolveNextSession`, `proposeProgramAdvancement` and `acceptProgramAdvancement`. Compare a rolling rotation, fixed weekdays and an accumulation/deload block. |
| Declarative compiler | Athlete, Lab | Wrap [upper-lower.json](../typescript-node/upper-lower.json) in `{ "definition": … }` for `validateProgramDefinition`. Use the normalized result with **engine** `instantiateProgram`, then `prepareProgram` and adaptive `compose`. The [compiler](../../docs/contracts/declarative-programs.md) and structural helpers use distinct documents. |
| Tracking and conversion | Athlete, Lab | Run `instantiateRecommendation` or `instantiateTemplate`, then `applyTrackingCommand` or `applyTrackingBatch` with explicit IDs, timestamps and revisions. Use `completeForEvaluation` on a finished snapshot. See [tracking fixtures](../../fixtures/tracking/). |
| Durable workout lifecycle | Athlete | Use `startProgramWorkout`, `completeSet`, reload and `complete`. Inspect the `evaluateProgram` proposal and decide whether to accept state. Inspect history and continue, including missed sessions and deloads. |
| Volume accounting | Athlete, Demo, Lab | Compare `calculateVolume` and `estimateVolume` for prescribed versus completed work, direct and indirect credit, caps and remaining targets. |
| Portable documents | Lab | Run `exportPortable` and `validatePortableImport` with [portable fixtures](../../fixtures/portable/). Validation is a dry run. Scenario loading is a separate host action. |

## Adaptive programming

Choose `adaptVolume` in the lab. Use one operation per request. For example,
this lists the first-party program library in the installed engine.

```json
{"version":1,"detail":"detailed","operation":{"program_library":{"list":{}}}}
```

Use [adaptive.json](adaptive.json) as a source of payloads. For example, put
its `compose` value under `operation.compose` or use it as the baseline in
[`compare`](../../docs/contracts/session-scenarios.md). Set `detail` to
`concise` or `detailed` to inspect the [decision trace](../../docs/contracts/decision-traces.md)
alongside the result. Preserve the complete request, including policy
configuration, catalog, accepted state and evaluation time, for replay.

| Operation | Where | What to inspect |
| --- | --- | --- |
| `observe` | Lab | Volume and readiness from timestamped history, prescriptions, observations, targets and policies. |
| `prepare` | Athlete, Demo, Lab | Join exposure references and feedback with explicit evidence. Compare absent and low stimulus. |
| `evaluate` | Athlete, Demo, Lab | Compare fixed and hypertrophy policies, local and systemic readiness, guardrails and proposed state. |
| `resolve` | Athlete, Demo, Lab | Accept or reject the same proposal. Inspect the resulting state before sending it to planning. |
| `compose` | Athlete, Demo, Lab | Exclude an exercise and recompose for a substitution. Vary accepted overlays, goals, priorities, progression lanes, equipment and time limits. Compare requested and realized work. |
| `estimate` | Athlete, Lab | Inspect [exercise capability](../../docs/contracts/capability.md) using a target effort, evidence and optional transfer. |
| `plateau_rows`, `plateau_review` | Athlete, Lab | Inspect [plateau findings](../../docs/contracts/plateaus.md) on Progress or replay `reviewPlateaus` in the lab. |
| `program_library` | Athlete, Lab | Preview a kit on Program, log actual work and review advancement and exercise targets. Run [list, select, example, instantiate and prepare](../../docs/contracts/program-library.md) against pinned preset versions. |
| `check_bounds` | Lab | Test [programming bounds](../../docs/contracts/programming-bounds.md) and distinguish warnings from hard diagnostics. |
| `compare` | Lab | Compare time budgets, extra time, station loss, priority or exclusion against one baseline. Inspect conflicts and optional replacement lanes. |

The [completed feedback roadmap](../../docs/implementation-plans/completed/feedback-driven-volume.md)
covers evidence, proposal, resolution and realization. The athlete flow
supplies its own chest sessions and feedback to `prepare`, `evaluate`,
`resolve` and `compose`. The demo uses two fixed exposures so testers can
reproduce the [reference result](../../docs/contracts/adaptive-volume.md).
Cross-ABI parity, long policy simulations and artifact qualification remain
repository checks.

## Deliberate exclusions

- The lab accepts data, never executable policies. Native registration of
  compiled ranking or progression extensions is [Zig-only](../../docs/contracts/programming-extensions.md).
- The npm facade has no direct equivalents for Zig's full [analytics queries](../../docs/contracts/analytics.md), [adherence reports](../../docs/contracts/analytics-occurrences.md),
  [snapshot recomputation](../../docs/contracts/analytics-snapshots.md),
  [body observation projection](../../docs/contracts/observations.md),
  [external activity projection](../../docs/contracts/external-activity.md)
  or standalone schedule ledger and mesocycle interventions. Browsing saved
  sessions and running authored blocks do not reproduce those APIs.
- The playground exercises one persistence workflow. It does not expose
  arbitrary adapter writes, portable merge/replace, the stateful `createProgram`
  wrapper, `startComposedWorkout`, every `workflows` or active-workout
  convenience method, or `dispose` as JSON operations. Use raw tracking
  requests to test individual transitions without writing to an athlete.
- Native ABI and memory management, SQLite, CLI/TUI, device integrations,
  account management and synchronization are outside the browser consumer.
