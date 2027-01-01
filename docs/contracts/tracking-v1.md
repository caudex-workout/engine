# Canonical Tracking Protocol v1

Canonical tracking v1 exposes the typed pure Zig tracking lifecycle to other
languages without making JSON the domain model. The public Zig boundary module
is `caudex_tracking_protocol`; the reducer remains `caudex_tracking`.

## Documents

- `SnapshotDocument` carries a standalone versioned tracking snapshot for
  deterministic interchange and persistence boundaries.
- `CommandRequest` applies one explicitly discriminated command to a supplied
  snapshot.
- `AtomicBatchRequest` applies 1–128 commands sequentially as one proposal.
- `CommandResult` contains an accepted or rejected structured outcome.
- `AtomicBatchResult` contains every accepted intermediate outcome and the final
  snapshot, or one rejection and the unchanged original snapshot.

Schema version 1 rejects unknown versions. The JSON schemas are under
`schemas/tracking/v1/` and deterministic fixtures are under
`fixtures/tracking/`.

## TypeScript migration

The npm root exports `TrackingCommand` for all 19 command tags.
`TrackedWorkout.prescription` now contains `PrescribedExercise` entries with
optional `PrescribedSet` arrays. A prescribed set has a `setId`, a `kind` and
optional `targetMetrics`. Match it to the live set by membership and set ID.
Keep the original prescription when editing live targets.

Tracking v1 JSON and JavaScript calls are unchanged. TypeScript callers that
previously widened payloads to `Record<string, unknown>` or prescriptions to
`JsonValue[]` should check the object where it is constructed. For example,
given a loaded `workout` and the host's command ID and UTC timestamp, use

```ts
import type { TrackingCommand } from "@caudex-workout/engine";

const command = {
  skipSet: {
    metadata: { commandId, occurredAt },
    scope: workout.scope,
    workoutId: workout.id,
    expectedRevision: workout.revision,
    membershipId,
    setId,
    at: occurredAt,
  },
} satisfies TrackingCommand;

const result = caudex.applyTrackingCommand({ schemaVersion: 1, snapshot, command });
```

For stored JSON, accept `unknown` at the host boundary and narrow it with a
schema validator before calling the typed API. Register
`@caudex-workout/engine/schema/tracking` by its declared ID and validate against
`@caudex-workout/engine/schema/tracking-command-request` for a
`TrackingCommandRequest` or `@caudex-workout/engine/schema/tracking-atomic-batch-request`
for a `TrackingBatchRequest`. This checks the envelope and payload shape,
including the single command tag. The engine still determines whether the
command can be applied to the supplied snapshot.

## Determinism and ownership

A start replay must agree with its receipt on command ID, workout ID, scope
and start timestamp. An inconsistent receipt produces a conflict. End and
session-edit ordering compares the full UTC instant, including fractional
seconds. A correction with an empty supplied athlete ID is invalid.

Snapshots contain workouts, start-command replay receipts, and the explicit
active/archived exercise-catalog projection needed to validate membership
changes. IDs, timestamps,
revisions, command IDs, ordering, target values, actual values, and units are
explicit. Decimal amounts are canonical base-10 strings and never pass through
floating point.

Every single-command result includes the resulting snapshot. A rejection
returns the unchanged snapshot; an accepted start includes its replay receipt,
so the next deterministic call can retry the same command idempotently.

Recommendation/template origin, provenance, and the immutable original
prescription are also snapshot data. Live edits never overwrite prescription
targets; workflow consumers can derive structured modifications.

The typed batch reducer allocates nothing and writes only to caller workspace.
Workspace contents are unspecified after rejection, but are never returned;
the original input snapshot is immutable and remains the result snapshot. Hosts
persist only an accepted final snapshot.

## Bounds

Default transport limits are 1 MiB input, nesting depth 32, 4,096 structural
items, and 64 KiB per string. Domain document limits are 128 commands per
batch, 256 workouts and replay receipts, 128 exercise memberships per workout,
256 sets per membership, 32 target or actual metrics per set, and 32 tags per
prescribed exercise. The 32-metric bound also applies to add-set targets and
complete-set actuals in individual and batched commands. Bounds apply equally
to workouts embedded in replay receipts. Callers also provide explicit output
capacity. Edits that would exceed the membership or set limit return
`tracking.workout_limit_exceeded`.

Malformed UTF-8/JSON, excessive documents, and unsupported schema versions are
transport errors. Valid commands rejected for revision, lifecycle, reference,
or validation reasons return stable structured tracking issues.

## Editable sessions (Zig tracking contract 7)

The JSON version stays at 1. Older documents omit the new optional fields.
Zig consumers must handle the new status and command tags in exhaustive
switches. Use `commandToDomainWithSegments` or `batchCommandsToDomainWithSegments`
and supply segment storage for commands with a breakdown. The original
conversion functions still work for commands without segments. Allocate
segment storage for snapshot and result conversions as well.

| Current status | Command | Result |
| --- | --- | --- |
| Absent | `startWorkout` or workflow instantiation | Active, revision 1 |
| Active | `pauseWorkout` | Paused, still discoverable as an unfinished workout |
| Paused | `resumeWorkout` | Active, with the same workout ID and recorded work |
| Active or paused | `abandonWorkout` | Abandoned, with `completedAt` set to the command time |
| Active | `completeWorkout` | Completed, with a warning for short workouts |
| Active | `cancelWorkout` | Cancelled at the supplied cancellation time |

Only active sessions accept exercise, set and annotation edits. The three
terminal statuses reject further lifecycle commands with
`tracking.workout_not_active`. A completed workout can still use the separate
historical correction API. Cancellation and abandonment preserve the tracking
record but produce no completed history, evaluation, recovery or volume.
Completion exports resolved sets according to the
[workflow contract](workflows-v1.md). Resolve or skip remaining sets before
finishing if the host needs an evaluation.

Each mutation supplies scope, workout ID, command metadata and the expected
revision. An applied change increments the revision once. A stale edit to
an editable session returns `tracking.revision_conflict`. A repeated start
returns its original receipt without rolling back the latest snapshot.
Pure snapshots carry only start receipts. Retry other commands with their
original expected revision so that they cannot apply twice. SQLite additionally
replays matching persisted command receipts and rejects conflicting reuse of a
command ID. Portable transfer preserves start receipts and current revisions.

### Workout time

New starts, including template and recommendation instantiation, initialize
`timing: { elapsedMs: 0, activeMs: 0 }`. Zig exposes `Workout.timing` with
`elapsed_ms` and `active_ms`. These are measured totals through the last
lifecycle transition. The host supplies all instants. Each RFC 3339 instant
is converted to UTC and floored to milliseconds before subtraction.

At pause, resume or abandonment use `metadata.occurredAt`. Completion uses
`completedAt` and cancellation uses `cancelledAt`. Set elapsed time to the
interval from `startedAt` to that boundary. Add the increase in elapsed time
to active time only if the previous status was active. Ordinary rest counts.
An end before start or a boundary before the saved checkpoint is rejected
with `tracking.invalid_timestamp_order`. Terminal totals are final. Set edits,
annotations, corrections and replay do not advance the checkpoint.

During a session project the two totals with the same rule using the current
host instant. Never save a display tick as another interval. Missing timing
on an older workout stays unknown throughout its lifecycle. Endpoints still
give elapsed time, but say nothing about pauses. Upgrade strict v1 readers
before exchanging the additive field. Preserve the tracked workout or the
[portable timing record](../persistence/portable-data.md) alongside the
canonical evaluation input.

### Prescription and execution

The immutable `prescription` holds the original membership IDs, exercises and
set targets. The ordered live `exercises` hold the current prescription.
`actualMetrics`, status, recording time and optional `effort` describe execution.

- `swapExercise` retains the membership and set IDs, requires an active catalog
  replacement and stores the first exercise ID in `substitutedFrom`. All sets
  must be open. Add a new membership to switch movements after logging work.
- `duplicateSet` copies the source kind, targets and group into an open set
  with a fresh workout-wide ID, a `duplicatedFrom` reference and an explicit
  insertion anchor. It copies no actuals. `reviseSet` replaces an open set's
  kind, targets and group. Omitted targets and group clear those fields.
- Reordering moves the whole membership or set by ID. Completing an open set
  records completed, partial or failed work. Skipping resolves it without work.
  Explicit reopening clears recording time, actuals and effort. Removal deletes
  the live item and its recorded work. Neither action changes the original plan.
- `kind` is an extensible identifier. Examples include `warmup`, `working`,
  `amrap`, `drop`, `myoreps` and `rest_pause`. Sets sharing a workout-local
  group ID and kind (`superset` or `circuit`) belong together in live order.
  Metrics include repetitions, load, RPE, RIR, duration and distance with
  matching units. Optional effort side is `left`, `right` or `both`. Up to
  16 ordered segments each carry 1–32 actual metrics. Supply parent actuals
  for the effort as a whole. Only that parent is credited.
- `annotate` replaces workout annotations, or exercise annotations when
  `membershipId` is supplied. Notes allow 4,096 UTF-8 bytes. Up to 16 opaque
  extensions each have a unique dotted ASCII namespace (128 bytes, letters,
  digits, hyphens and underscores in each component) and a UTF-8 string value
  of at most 1,024 bytes. Invalid annotations return `tracking.invalid_annotations`
  or a transport limit error for oversized documents. Extensions never drive
  tracking or scoring.

See the [editable batch fixture](../../fixtures/tracking/edit-session-v1.json)
for the command shapes and revision sequence.
