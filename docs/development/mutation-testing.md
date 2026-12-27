# Mutation testing

The mutation harness tests double progression, RPE top sets and backoffs,
load rounding, exercise selection and mesocycle policy provenance. Each
descriptor in `tests/mutation/mutations.json` names the file to change, the
exact expression and replacement, and a Zig test root relative to `src/`.
The root may differ from the mutated file when tests live in another module.
See the [test effectiveness audit](test-effectiveness.md) for the scope and
limitations of the sample.

```sh
zig build mutation-smoke
zig build mutation-test
zig build mutation-test -- --id dp_success_threshold
```

Every mutant runs in a fresh temporary copy of `src/`; the real working tree
and uncommitted changes are never modified. The runner requires exactly one
source match and a passing unmodified run for each distinct test root. It
allows 30 seconds per Zig invocation and writes `.zig-cache/mutation/report.json`.

Results are `killed`, `survived-actionable`, `equivalent`, `invalid`,
`compile-error`, `runner-error`, or `timeout`. Only a Zig test failure summary or a
panic with a terminated test process counts as a kill. All modes fail for a survivor
or an inconclusive result. A failed baseline aborts before writing a new
report, so check the exit status before using an existing report.

The score is killed divided by killed plus survived-actionable, or null
with no scored mutants. Equivalent mutants must be explicitly checked into
`tests/mutation/equivalents.json` with a reason; they are never silently
ignored. A surviving actionable mutant requires investigation and usually a
regression test. Do not lower a threshold merely to make the report pass.

Add a mutation only when it represents a plausible domain defect, use a narrow
exact expression, and confirm the relevant test target kills it. If the
mutation is truly equivalent over the validated input domain, document the
proof in `equivalents.json` for review.
