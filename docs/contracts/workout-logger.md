# Workout logging in Zig

Use `caudex_workflows.logger` for independent operations on host snapshots.
The [portable example](../../examples/zig/logger.zig) runs under
`zig build test-workflows`. It finds a squat, inspects yesterday's performance,
starts a saved template, calculates plates, logs a set and a note, finishes
the workout and checks the new record against analytics.

These are additive Zig APIs. Tracking and workflow v1 wire documents are
unchanged. The host supplies IDs, times, storage and acceptance decisions.
Keep borrowed inputs and output buffers alive and immutable while referenced.
Use separate buffers for each proposed change.

## Find and start

- Use the optional `caudex_exercise_catalog.search` for category, equipment,
  muscle and movement filters. Keep the selected record for category and
  source metadata. Use `project` for its canonical exercise and stable ID.
- For a managed catalog, `searchExercises` matches ASCII case-insensitive
  prefixes of IDs, names and aliases in one host scope. Archived entries
  require opt-in. Supply 1–200 bytes of UTF-8 and storage for the requested
  1–100 results. Results are ordered by exercise ID. A snapshot supports
  4,096 entries with up to 128 aliases each.
- `savedWorkout` looks up a stored snapshot by scope and workout ID, including
  active or paused sessions. `lastPerformance` returns the latest completed
  workout containing the exercise in that host and athlete scope. Both take
  up to 256 workouts. Recency uses UTC whole seconds, then ascending workout
  ID as in `previous`, the typed history lookup. Supply accepted, corrected
  snapshots with one current value per scoped workout ID.
- `selectTemplate` picks the highest revision of an ID in a host-scoped
  library of up to 10,000 entries. Supply one value per ID and revision.
  `startTemplate` uses the existing instantiation contract. Supply fresh
  workout, membership and set IDs. The workout retains its template ID,
  revision and original prescription. Store edits as new immutable revisions.
  Keep old borrowed metrics, notes, tags and ID bytes alive or serialize the
  workout before replacing storage. Edits affect future starts only.

## Copy and log

`copySet` (also `caudex_tracking.copy.prepare`) takes the catalog exercise,
source membership, source set ID, fresh host-supplied set ID and unit
preferences. The new open set retains kind and uses actual metrics when
present, otherwise targets. The draft carries the source side as a hint for
completion and the catalog load scope when declared. A per-hand or per-side
load stays a single hand's or side's load. Missing scope stays unknown. Copy accepts version 1 exercise knowledge with
up to 32 tracking dimensions and rejects ambiguous load definitions.
The draft omits completion, recorded time, effort segments, groups, notes
and duplication links. Existing destination annotations remain in place.

Use `draft.addCommand` for the destination membership of the same exercise,
then `caudex_tracking.applyCommand` for revision and ID checks. This works
across sessions. The existing in-session `duplicate_set` command retains its
own provenance and behavior. Use `logSet` with explicit actuals and effort,
`annotate` for workout or membership notes, and `finish` to end the workout.
Check each result before accepting the next snapshot.

Display preferences never rewrite stored metrics. Changed mass units display
at three decimal places. `convert` supports compatible units at scales 0–18
and rounds halfway away from zero. For `loading`, use the original measurement
and a matching inventory. The inventory solver returns effective and displayed
loads, semantics and plate counts **per side**, or its usual infeasible or
exhausted result.

Convert accepted completions with `completeForHistory`. Pass one athlete's
history and an explicit window to `records`, the [analytics query](analytics.md).
Its summary identifies best load, repetitions, volume, benchmark and estimated
maximum with their original set IDs. Compare the source IDs before announcing
a record. An equal performance retains the earlier winner.

## Run and restore timers

`logger.timer` is also available as `caudex_tracking.timer`. Call
`start(kind, duration_ms, now_ms)` with a positive duration for rest or
countdown and null for stopwatch. Supply nondecreasing unsigned milliseconds
from one timebase across restoration. The host owns scheduling, notifications
and any mapping between clocks.

Persist the whole `State` value, including kind, duration, elapsed time,
last timestamp and status. It round-trips with Zig's standard JSON codec.
Call `advance(state, event, now_ms)` with tick, pause or resume. Running time
accrues before the event. Paused time never accrues. Repeated pause or resume
leaves the requested mode in place. Equal timestamps add zero. Backwards time
returns `error.BackwardsTime` without changing state.

A late event clamps elapsed time to the duration, even on pause.
`remainingMs()` returns zero at completion and null for a stopwatch.
Only the transition into completion returns `completed_now = true`. Accept
the returned state before notifying. Replaying an older input reproduces its
result, so hosts handling concurrent ticks must serialize acceptance. Start
a new timer for the next interval.
