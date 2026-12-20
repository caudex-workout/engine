# Session scenarios v1

Use `adaptive_workflow.execute` in Zig or the existing C, WASM and npm
`adaptVolume` envelope. Exhaustive switches on the operation and result
must handle `compare` and `comparison`. The baseline is an ordinary
[adaptive compose request](adaptive-volume.md). All slices borrow the
request or the caller's arena. Keep both alive through selection.

```js
// baseline has a 45-minute target and catalog IDs matching these examples.
const id = bytes => ({ bytes });
const { result } = caudex.adaptVolume({
  version: 1, detail: "concise",
  operation: { compare: { version: 1, baseline, scenarios: [
    { id: id("short"), delta: { budget_minutes: 30 } },
    { id: id("extra"), delta: { extra_minutes: 15 } },
    { id: id("busy"), delta: { station_lost: id("bench-station") } },
    { id: id("focus"), delta: { priority: { muscle_id: id("chest"), weight: 5 } } },
    { id: id("today"), delta: { exclude: id("fly") } },
  ] } },
});

function select(comparison, chosenId) {
  const row = comparison.scenarios.find(s => s.id.bytes === chosenId);
  if (!row || !("plan" in row.outcome)) return null;
  const i = row.outcome.plan;
  const session = i === 0 ? comparison.baseline : comparison.alternatives[i - 1];
  return { ...session, ...row.evidence };
}
```

The host explicitly chooses an ID after reviewing the previews. Call
`comparison.select(id)` in Zig or the helper above with `result.comparison`.
Only then pass the chosen prescription to normal workout instantiation.
Comparison and selection never advance a program, resolve a proposal,
persist a choice or transfer progression state.

## Interpretation

- Supply one to eight unique scenario IDs. Results are sorted by ID bytes.
  Each preview starts from the same original request and has one delta.
  The baseline must compose successfully or its ordinary failure is returned.
- Positive minutes set a soft session target. Extra minutes add to the
  explicit target, then fall back to the goal target or hard maximum.
  Missing reference time and overflow are invalid. Required work may
  exceed a soft target. Hard time, exercise, volume and programming bounds
  remain in force.
- Station loss adds an equipment or equipment-family exclusion. Exercise
  exclusion lasts for this preview only. Hosts may choose it in response
  to discomfort. The engine makes no diagnosis. A priority replaces or
  adds one muscle weight without changing eligibility.
- To permit replacement of a newly unavailable fixed slot, supply a sibling
  `substitution` with `slot_id`, a specific `exercise_id` and an independent
  `progression` lane with a distinct state ID. The substitute selector
  checks that candidate and the composer enforces the remaining constraints,
  including separate required exercise IDs. Ordinary adaptive slots retain
  their existing candidate pools. Optional `load_equipment` on compose binds
  up to 16 slots to exact inventories. Supply a replacement binding on the
  substitution if the slot's original grid is unavailable or incompatible.
  No unavailable grid silently falls back to an unrestricted load.
- A feasible row includes slot identities, positions, set counts, retention
  or change reasons, estimated minutes (null if unknown), projected muscle
  credit under the baseline policy, adjusted constraints and omitted intent.
  Compare with `baseline_constraints` and the baseline plan. Equal ordered
  slot IDs and exact prescriptions share a plan number within the response.
  Zero denotes the baseline. Positive numbers index alternatives from one.
  For shared work, overlay the row's evidence to recover its own plan,
  explanations, goal intent and volume realization. Persist stable IDs
  instead of response-local numbers.
- Invalid deltas, proved conflicts, exhausted planner searches and exhausted
  load searches remain distinct. Invalid envelopes fail as a unit. Each
  solve inherits the ordinary limits of 16 slots, 512 catalog exercises,
  32 candidates per slot, a u16 assignment bound and up to eight budget
  trials. [Decision traces](decision-traces.md) share one graph, starting
  with the baseline and delimiting previews with `scenario.begin`. The
  existing 1 MiB portable input and output limits apply to the whole batch.
