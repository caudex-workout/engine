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
