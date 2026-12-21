# Comparing programming policies

Run from the repository root. The focused test builds the npm and WASM artifacts
used by the runner. The runner is a development host and ships in no runtime.

```sh
zig build test-backtest
node tools/dev/backtest.mjs fixtures/backtest/simulation.json
node tools/dev/backtest.mjs fixtures/backtest/replay.json
```

Use [simulation](../../fixtures/backtest/simulation.json) to compare two policies
under common assumptions. Both switch to dumbbells after an absence. At occurrence
`d`, the third accepted opportunity, the structured arm schedules a one-set
deload and regresses after a stall. The rolling arm holds 20 kg for three sets.
The change in feedback at `e` also crosses the structured readiness threshold.
Several policy settings differ here. To isolate one setting, copy the first
policy into the second position and change just that setting.

Use [replay](../../fixtures/backtest/replay.json) to test compatibility with a
recorded plan. The fixture illustrates the format with example records. At
`d` only the rolling prescription matches. An incompatible arm receives no
outcome or advancement. A later exact match can contribute evidence again.
Differences in coverage, common feedback supplied after divergence, and
synthetic adherence all limit interpretation. Neither mode establishes causal
superiority.

## Scenario v1

Provide two ordered policies and 1–32 ordered occurrences in a JSON file of
at most 65,536 bytes. IDs use 1–48 ASCII letters, digits, underscores or hyphens.
Use unique workout and occurrence IDs and strictly increasing UTC times at
whole-second precision. Each occurrence is an independent target window.
The host models one chest exercise per session with uniform whole-kg working
sets. All catalog exercises contribute primary chest credit.

- `snapshot` provides the athlete ID, shared `targetSets` (1–6), a map of
  1–8 exercise IDs to required equipment IDs and up to 32 prior workouts.
  A workout has `id`, `at`, `exercise`, `kg` (0–1000) and `reps` (1–6 counts
  of 1–100). Prior workouts inform recovery and progression. Both programs
  begin at their first role.
- Each policy has an ID and positive integer version, a `rolling` or
  `structured` strategy, `sets` (1–6), `preferred` exercise, `reduceBelow`
  (0–1000000), `incrementKg` (1–10) and `failure` action (`hold` or `regress`).
  Public program operations advance a single upper role. Structured blocks
  alternate two accumulation sessions with one deload. The host requests one
  set for deload or systemic readiness below the threshold. The adaptive
  composer selects from the preferred exercise when equipped or the catalog
  otherwise. Double progression uses 8–12 reps, 20 kg initially and the
  configured increment for advancement and regression.
- Each occurrence supplies `id`, `at`, available `equipment` (up to eight
  distinct IDs) and systemic readiness `feedback` (`low`, `moderate`, `high`).
  Set `missed` to true to skip work and omit acceptance and outcomes. Otherwise
  `accept` controls program advancement after a compatible completion. Declining
  advancement retains performed work in history. Infeasible sessions add none.
- In `replay`, supply `plan` and `actual` using the workout fields without ID
  or time. Exercise, load and every ordered target count must match the
  generated plan. Actuals can have a different load, fewer sets or different
  counts on that exercise. Omit seed and synthetic response.
- In `simulate`, provide a uint32 `seed` and a `response` per attended occurrence.
  The `stall` assumption subtracts two reps per set. The `seeded` model uses
  the first SHA-256 hex digit of the compact JSON pair [seed, occurrence ID]
  modulo four minus one as a common rep adjustment. Each arm feeds its own
  resulting work into subsequent decisions. Omit recorded plans and actuals.

## Reports and checkpoints

Reports identify the parsed input by SHA-256 of compact JSON in supplied key
order. Keep the same checkout, built artifacts and input order for reproduction.
The ordered decisions include progression versions and reason codes.
`differences` lists changed fields and `firstDivergence` preserves both decisions.
Policy labels alone do not count as differences.

Read totals in policy order. Feasibility is `feasible / attempted` excluding
misses. Substitutions count plans away from the preferred exercise. Interventions
count triggered deload and readiness rules separately. Realized credit uses
engine microcredits (one million per primary set). Target attainment counts
outcomes meeting the shared target. Workload volatility sums absolute changes
in completed set count between successive credited outcomes. Use `outcomes`
as the coverage denominator and inspect `incompatible` before comparing totals.

From a Node ES module at the repository root, resume a trusted checkpoint with
the same scenario. The checksum detects accidental edits. It does not
authenticate external data.

```js
import { compare } from "./tools/dev/backtest.mjs";
import { readFileSync } from "node:fs";

const scenario = JSON.parse(readFileSync("fixtures/backtest/simulation.json"));
const prefix = await compare(scenario, { stopAfter: 4, budget: 8 });
const checkpoint = JSON.parse(JSON.stringify(prefix.checkpoint));
const suffix = await compare(scenario, { checkpoint, budget: 4 });
```

`stopAfter` is an absolute occurrence count. Each requested occurrence reserves
two policy steps including misses, up to 64 per call. Insufficient budget fails
before execution. Resumption returns only new steps with cumulative totals and
first divergence. Invalid inputs and planner exhaustion raise errors. The CLI
reports failures on stderr and exits nonzero.

### Ranking policy identity

Each arm can specify `"ranker":{"id":"caudex.session-preference","version":1,"config":1}`
to neutralize local adaptive preference. Omission pins version 1 with config 0.
The runner checks runtime discovery and records the resolved reference in
each attempted decision, including infeasible plans. Changing the requested
reference invalidates a checkpoint. A native-only ranker requires replay in
its original Zig host. See [extension contracts](../contracts/programming-extensions.md).
