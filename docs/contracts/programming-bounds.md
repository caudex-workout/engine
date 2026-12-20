# Programming bounds

A host can check proposed sets with `caudex.bounds.check(arena, request)`
or pass canonical exercise recommendations to `bounds.realized(arena, policy,
exercises)`. The report borrows the request and arena. Use the same policy
when reviewing a proposal, accepting an edit and finalizing its replacement.
The engine never persists an acceptance. These thresholds are configurable
programming choices. They provide no guarantee of safety.

For fixed sessions, `programming.reviewChanges` previews a subset of
`StateProposal` values against a host-supplied next request. It checks lane,
method, version and exercise identity, then calls the ordinary prescriber
with the proposed state. An empty subset checks the request as supplied.
Inspect the report before accepting the changes. A hard violation leaves
`prescription` null. The request, proposal data and caller arena must
outlive the result.

## Portable use

The version 1 adaptive workflow accepts the following request through Zig
`adaptive_workflow.run`, the C and WASM adaptive entry points and npm
`adaptVolume`. The [schema](../../schemas/adaptation/v1/adaptation.schema.json)
and generated TypeScript declarations describe the same operation.

```json
{
  "version": 1,
  "operation": {
    "check_bounds": {
      "policy": {
        "max_repetitions": 12,
        "warn_repetitions": 10,
        "jumps": [{
          "exercise_id": "press",
          "baseline": {"amount": "40", "unit": "kg"},
          "maximum_increase": {"amount": "2.5", "unit": "kg"}
        }]
      },
      "exercises": [{
        "exercise_id": "press",
        "sets": [{
          "kind": "working",
          "targetMetrics": [
            {"code": "load", "value": {"amount": "42.5", "unit": "kg"}},
            {"code": "repetitions", "value": {"amount": "11", "unit": "count"}}
          ]
        }]
      }]
    }
  }
}
```

This returns a valid report with a `repetitions_limit` warning. A load of
42.501 returns a hard `load_jump` violation. Limits are inclusive. A diagnostic
contains a stable code, a path relative to the checked work, requested and
allowed strings, severity and policy ID. Reports retain up to 32 warnings,
mark further warnings with `truncated`, and stop at the first hard violation.
Always check `valid`. An invalid envelope or primitive can fail decoding
before a domain report exists.

Pass the policy as `compose.bounds` to enforce it after selection, rounding,
readiness and volume adjustments. A hard violation returns `result.bounds`
without a session. Valid sessions retain `session.bounds` and their independent
`constrained` flag. Omitting the policy preserves existing methodology limits.
In Zig, pass `execution.Options.bounds` to repeat the check after grouping,
warmups and accessories. Inspect `plan.bounds` and reject any `plan.conflict`,
including `programming_bounds`. An earlier time or station conflict takes
precedence. Use `OwnedSession.finalizeExecution` with current volume to check
aggregate credit as well.

## Which limit applies

| Boundary | Rule |
| --- | --- |
| Load math and inventory | Use exact decimals and a positive same-unit quantum. Inventory search distinguishes exhaustion from an impossible load or a ceiling. A jump rule compares the realized mass with the host's accepted baseline in g, kg or lb. For assistance, a reduction increases difficulty. Supply rules for each eligible replacement exercise. No baseline is inferred for an unlisted exercise. |
| Exercise progression | The exercise policy allows 32 parent sets. Double progression allows 64. RPE permits one top set plus up to 64 backoffs. Each method retains its configuration and state checks. |
| Checked work | Defaults allow 32 sets per occurrence, 256 total and 100 repetitions per parent including technique segments. The host can set 1–65, 1–256 and 1–65535 respectively. There is no default warning threshold. At most 16 jump rules and 18 occurrences (16 exercises and two accessories) are checked. |
| Effort and techniques | RPE is 1–10 and RIR is 0–10. RPE top-set conversion specifically requires RIR 0–9. Only one effort metric is allowed. Technique segments follow the exercise policy, including descending drops and positive rest for rest-pause and myoreps. Segments do not become extra volume sets. |
| Planning and volume | Up to 512 catalog entries, 512 double-progression overrides, 64 distinct qualifying kinds and 32 retained candidates per slot. Invalid credit, duplicate targets and conflicting ranges fail validation. Exhausting the search budget yields `search_exhausted`. Infeasible required work and optional omissions retain their separate outcomes. Final aggregate cap checks include indirect credit under the selected credit policy. |
| Recovery and adaptation | Readiness uses the recovery policy's million-unit scale. Adaptation bounds evidence, cooldown, per-change and per-window credit, frequency and hard caps. Resolve recomputes the proposal and validates overrides. Accepted overlays cannot accumulate more than one frequency step or one bounded volume change per revision. |

## Completed work

A completed set remains in the host's history. Built-in progression checks
flag more than 100 repetitions or more than twice the reference load with
`progression.suspect_actual` and hold progression. Double progression uses
accepted or initial load. Exercise policies use realized non-assisted load
and also check the AMRAP reference. RPE compares estimated maxima. A held
result cannot establish successful performance for adaptation. Hosts can
apply custom review thresholds with `progression.evidence.Limits.suspect`.
Malformed units and invalid metric scales still follow method validation.

Zig exhaustive switches must handle the new adaptive operation and result,
`policy.Outcome.suspect_actual`, `RecommendationDecision.suspect_actual_held`
and the execution conflict. Existing stored snapshots need no migration.
