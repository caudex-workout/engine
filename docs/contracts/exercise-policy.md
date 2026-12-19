# Mixed exercise progression

Use `caudex.exercise-policy` version 0.1.0, config and state schema 1, on
individual program slots. The [Zig example](../../examples/zig/mixed-progression.zig)
and [TypeScript example](../../examples/typescript-node/mixed-progression.ts)
prescribe bench, flyes, assisted pull-ups and holds, simulate completed sets,
then prescribe again before and after accepting proposals. Run the Zig example
from the repository root.

```sh
zig run --dep caudex -Mroot=examples/zig/mixed-progression.zig -Mcaudex=src/root.zig
```

## Identity and acceptance

Choose a stable, unique `stateId` per lane. Store the returned method version,
state schema and data under that ID only when accepting a proposal. The next
request reads only the state the host supplies. Keep the recommendation with
its original config and input state for evaluation. Match actuals by exercise
ID and preserve occurrence order for repeated movements per ADR-0007. An
omitted exercise receives no proposal.

Changing order keeps the lane. To swap an exercise, family or loading mode,
omit that lane's state or use Zig `Lane.reset(replacement)`. The planner filters
other movements while the previous exercise is bound. Reusing mismatched state
fails validation. Reset when changing the meaning of a target or reference
even within a family. Other lanes and the program cursor remain independent.
The two earlier standalone methodologies remain available with unchanged
configs and states. Zig exhaustive switches over Method and ProgressionState
need a `.policy` arm.

## Rules

Start with `workingSets` (default 1, range 1–32) and `target` (default 8,
positive whole repetitions or seconds). Loaded modes require a positive
`loadIncrement` and an `initialLoad`, except the two reference families below
which require `referenceLoad` instead. Use exact decimal strings in the same
mass unit (kg, g or lb), representable to thousandths. Round to the nearest
increment with ties up. A missing or invalid reference rejects the configuration.
Use discovery validation to get `progression.policy.invalid_config` or
`progression.policy.invalid_state` before requesting a program.

All prescribed parent sets must be completed in order at or above target,
with at least the prescribed resistance or at most the prescribed assistance.
A failed set or missed target triggers the failure rule. Missing or extra sets,
wrong kinds, skipped or partial sets and missing quantities hold the lane.
Missing required effort holds with `progression.policy.missing_effort`.
Other outcomes use `progression.policy.success`, `.partial` and `.failure`.
Malformed metrics such as duplicate load values are invalid input.

| Family | Success | Failure |
| --- | --- | --- |
| `rep_target` | Repeat fixed work | Repeat fixed work |
| `rep_increment`, `timed` | Add one rep or second | Subtract one, minimum one |
| `set_increment` | Add one set up to 32 | Remove one down to one |
| `load_increment` | Increase difficulty one increment | Reduce difficulty one increment |
| `dynamic_rir` | Require RIR ≥ `targetRir` (2). Increase difficulty one step, or one rep for bodyweight | Reverse one step |
| `strength_rpe` | Require RPE ≤ `targetRpeWhole` (8). Add one increment | Remove one increment |
| `fixed_double` | Add one rep until `maximum` (12), then raise difficulty and restart at the initial target | Reverse one rep, or reduce difficulty at the initial target |
| `dynamic_double` | Use the lowest achieved rep count plus one, capped at maximum. At the prescribed maximum follow fixed double | Same as fixed double |
| `percentage` | Prescribe `loadPercentage` (80) percent of reference. Raise the reference one increment | Lower the reference one increment |
| `top_backoff` | Add one increment to the top. Backoffs use `backoffPercentage` (90) percent of the rounded top | Remove one increment from the top |
| `amrap` | Use percentage work with a final AMRAP. Raise reference to the rounded Epley estimate if higher | Lower reference one increment |

The AMRAP marker is a target metric `amrap` of 1 count on the final working
set. The estimate uses load × (30 + reps) / 30. Invalid zero-load regressions
hold. For estimated-max top sets and RPE-based backoffs use the existing
`caudex.rpe-top-set-backoff` lane alongside these families.

External and weighted bodyweight work use `load` for resistance added.
Assisted work uses `assistance`, decreasing toward zero on advancement.
Assisted mode excludes percentage, AMRAP and top/backoff. Unloaded bodyweight
supports rep targets, rep or set increments, dynamic RIR and timed holds.
Timed work uses `duration` in seconds. Catalog facts can exclude incompatible
choices. Unknown capabilities allow hosts with sparse catalogs to opt in.

## Workload and techniques

[Session budgets](adaptive-volume.md) cap parent sets via `setBudget`.
A top set remains first and mandatory, with only the remaining backoffs
adjustable. A temporary reduction never rewrites the stored set count.
A set increment lane holds its count when assigned fewer sets than accepted.

An optional `technique` on the final parent contains 1–8 ordered segments.
Each has positive repetitions. Drop sets use strictly descending percentages
of the parent load, below 100, with external or weighted resistance.
Myoreps and rest-pause use 100 percent and positive rest seconds before each
mini-set. Timed work excludes techniques. Report the parent effort and reps
separately from any segment work. Segments earn no extra set credit and
cannot satisfy another parent. Segment-level active logging is deferred to
Roadmap 14. Preserve the nested prescription for that handoff.
