# Canonical Workflow Protocol v1

Workflow v1 is the pure cross-language bridge between programming results,
templates, tracked workouts, and evaluation input. Its public Zig types live in
`caudex_workflows`; JSON schemas live under `schemas/workflows/v1/`.

The protocol supports recommendation instantiation, template instantiation,
and completed tracked-workout conversion. Every instantiation supplies the
catalog, scope, stable workout/membership/set IDs, and creation timestamp
explicitly. Recommendation acceptance additionally supplies its own stable ID
and optional methodology-state revision or fingerprint.

Instantiation returns either a provenance-bearing active tracked workout or
structured workflow issues. Completion conversion returns either the canonical
`CompletedWorkout` accepted by evaluation or structured issues. Neither
operation persists data, reads a clock, generates IDs, or accepts proposed
methodology state.

Documents are bounded by the canonical 1 MiB transport limit, 128 exercises,
256 sets, 32 tags per exercise, and the canonical tracking/catalog limits.
Unknown schema versions and malformed transport fail before domain execution.

## Ordered execution in Zig

After composition, call `OwnedSession.finalizeExecution` with execution
options, the catalog, a credit policy and optional current volume. It uses
the tighter of the planner's hard maximum and the supplied seconds budget.
Check `plan.conflict` before acceptance. Use `plan.impact` for the expanded
session and keep the original composition's impact for the source work.
A policy mismatch is an input error. A hard cap violation identifies the
muscle, current credit, proposed credit and cap.

For an already resolved `SessionRecommendation`, use
`session_composer.execution.build(allocator, source, options)` and
`plan.project(allocator, catalog, policy)` directly. Deinitialize both
owned results. Keep the source, catalog and option IDs alive while using
the borrowed views. Neither operation changes the source or records time.

### Ordering and constraints

Supply one exercise configuration per source occurrence, in source order.
Use up to 16 source exercises, 16 previously warmed movement IDs and 256
total steps. Group proposals use sorted, disjoint, zero-based contiguous
ranges and distinct IDs. The host identifies antagonist relationships.
Supersets and antagonist pairs take two members, circuits at least two
and giant sets at least four. Leading warmups run before the first round.
Each round visits the remaining members once in order. A 2/1/3 circuit
therefore executes A1 B1 C1, A2 C2, C3.

A lock preserves straight sets and prevents added ramps. A lock, host
grouping exclusion, shared exclusive station, straight-only station,
intersecting host overlap masks or entry cost over the transition limit
rejects the proposed group. See `plan.rejected` for the group, offending
source index and reason. Members then run straight. A fully unavailable
station blocks acceptance until the host changes availability or recomposes.

### Optional work and time

Moderate demand adds five repetitions at 50% of the first working load.
Heavy demand adds another three at 80%. Missing or nonpositive loads and
bodyweight work use one unloaded primer. Existing leading warmups, earlier
ramps for the same movement and explicitly warmed movements suppress
redundant ramps. The original mass unit and exact decimal arithmetic apply.
Without an inventory these are nominal targets. With a
[finite inventory](exercise-policy.md#finite-equipment-in-zig), each ramp
uses the session snapshot. Select at most the requested external load.
For assistance, select at least 150% and 120% of the working assistance
instead, since greater assistance makes the primer easier. Omit impossible
or duplicate ramp selections and check `plan.omitted_ramps`. Search
exhaustion is an error. Each selected ramp exposes its requested, displayed
and effective loads and any per-side plates through `step.ramp_load`.
The default policy excludes warmup, mobility and cooldown kinds from credit.
A custom policy can count them. If the budget or step bound is exceeded,
drop optional mobility and cooldown together, then generated ramps. Never
drop source sets. A remaining time conflict reports required and available
seconds.

The following example uses two 30-second sets each of press and row, with
no setup or travel. Times are in seconds from session start.

| Policy | Order and starts | Recovery per movement | Round break after rounds 1 / 2 | Idle before press 2 | Total |
| --- | --- | ---: | ---: | ---: | ---: |
| Strength | P1 0, R1 30, P2 210, R2 240 | 180 | 60 / 0 | 150 | 270 |
| Time saving | P1 0, R1 30, P2 90, R2 120 | 60 | 15 / 0 | 30 | 150 |

Each step exposes the prescribed recovery and round minimum separately
from projected idle time. Setup applies once and transitions on each change
of membership use the incoming exercise's cost. Other work and overhead
consume recovery. Wait only until both deadlines have passed. There is no
trailing recovery. Timed targets override active-set defaults. Explicit
rest overrides built-in policies, which otherwise give warmups 30 seconds.
A deterministic custom callback receives the expanded exercise and set,
source exercise index, local set index, group and round context. It can
replace unlocked rest. Fractional times round up to whole seconds.

### Tracking handoff

Use `instantiateExecution` with a feasible `session_composer.execution.Plan`
built from the same borrowed exercise slice as the accepted recommendation.
The host assigns membership IDs and set IDs in the expanded recommendation's
membership order, including any mobility, warmups and cooldown. Supply one
`ExecutionReference` per step. On acceptance, use the first `plan.steps.len`
references in order to address tracking commands by membership and set ID.
The workflow rejects conflicts and incomplete or out-of-order local set
references. A short reference buffer returns `SetBufferTooSmall`.

The immutable tracking prescription preserves the expanded targets. The
recommendation ID and fingerprints identify the original programming result.
Tracking records antagonist pairs as supersets and giant sets as circuits
with the original group ID. Keep the plan for the finer group kind, order and
prescribed recovery, and supply actual timestamps when logging. The workout
borrows its input and output storage, including the plan. This typed bridge
leaves workflow JSON v1 unchanged.

## Tracked completion

The completion input uses the tracking v1 workout shape, including its
optional lifecycle fields. The canonical evaluation output keeps one set
per live set ID in current order, the current exercise ID, revised targets,
parent actuals and execution status. The immutable prescription and granular
effort data remain in the tracked workout. An exercise annotation can override
the prescribed exercise note. Unknown extensions have no evaluation effect.

Both `completeForEvaluation` and the Zig history bridge `completeForHistory`
reject non-completed sessions with `workflow.workout_not_completed`, including
abandoned sessions whose terminal timestamp is present. Unresolved open sets
or executed sets lacking parent actuals yield `workflow.actual_value_required`.
The typed bridges enforce tracking bounds of 128 memberships, 256 sets per
membership, 32 metrics per vector, 32 prescribed tags per exercise and 4,096
catalog entries. Oversized catalogs, memberships, set collections or tag
collections yield `workflow.completion_limit_exceeded`. Invalid metric vectors
yield `workflow.invalid_metric`. The JSON workflow retains its 256-set total
document bound. See the [history and credit rules](../tracking/workflows-and-templates.md#completion-history-and-credit).
