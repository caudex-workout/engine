# Feedback-driven volume v1

A program sets the preferred range. Caudex proposes a change. Only the host
can make that change part of subsequent planning. A credited set equivalent
is **1,000,000** units. A secondary contribution under the default accounting
policy is 500,000. Counts of raw sets, exposure frequency and readiness
millionths are separate quantities.

## Run the loop

From the repository root with Zig 0.16, run the [direct Zig example](../../examples/zig/adaptive.zig).

```sh
zig run --dep caudex -Mroot=examples/zig/adaptive.zig -Mcaudex=src/root.zig
zig build test-npm-examples
```

The second command packs the local engine, compiles and runs the
[TypeScript example](../../examples/typescript-node/adaptive.ts) in a clean
project and exercises the [browser playground](../../examples/browser/README.md).
All three use [the same snapshots](../../examples/browser/adaptive.json).
The fixture includes both raw work and corresponding summary inputs for
consumers that already maintain accounting. The examples recompute the
summaries from the raw work.

The athlete completes two upper-body sessions eight days apart. Each has a
bench top set, two backoffs and three fly sets. Each session credits chest
with six direct sets and triceps with 1.5 indirect sets. The host reports
comparable performance meeting prescription, low chest stimulus immediately
after each session and recovery before the next exposure. At the next
decision, local and systemic readiness are sufficient. The policy proposes
moving the preferred chest interval from 6–7 to 7–8, leaving the cap at 10.
With a cable station and 45 minutes, acceptance produces four fly sets.
Rejection retains three. A 32-minute limit leaves one equivalent outstanding.
The top set and both backoffs survive every branch.

## Calls and ownership

Zig hosts can call `caudex.adaptive_workflow.execute(&arena, request)`.
Keep the request and arena alive until done with the result. The lower-level
`caudex.adaptation` functions borrow inputs and allocate nothing.
`adaptive_workflow.run(allocator, bytes)` returns caller-owned JSON.
C and WASM use the existing runtime executor with this outer envelope.

```json
{"schemaVersion":1,"operation":"adaptVolume","payload":{"version":1,"operation":{"observe":{"as_of":{"bytes":"2026-08-16T12:00:00Z"},"catalog":{"exercises":[]}}}}}
```

TypeScript calls `caudex.adaptVolume(payload)` directly. Use one operation per
call and inspect the discriminant in `{version: 1, result: ...}`. The
[wire schema](../../schemas/adaptation/v1/adaptation.schema.json) and
[TypeScript declarations](../../packages/npm/workout-engine/types/adaptation.d.ts)
specify the exact shapes. Identifiers and RFC 3339 timestamps use
`{bytes: string}`. Measurements in history use a mantissa and decimal scale.
Progression configuration uses canonical decimal strings. A tagged union uses
one property, with an empty object for a tag without a payload.

| Operation | Result | Responsibility |
| --- | --- | --- |
| `estimate` | `capability` | [Estimate exercise capability](capability.md) independently of readiness and volume. |
| `observe` | `observed` | Derive accounting, contribution rows, local/systemic readiness, confidence and factors from snapshots. |
| `prepare` | `prepared` | Join exposure references with workouts and prescriptions. Compute each exposure's volume and the current readiness pair. |
| `evaluate` | `proposal` | Evaluate prepared inputs or equivalent host-supplied summaries without applying a decision. |
| `resolve` | `accepted` | Supply current inputs, the exact proposal and a choice. Save the returned state, including a rejection watermark. |
| `plateau_rows` | `plateau_rows` | Project up to 32 selected sets into eligible [analytics rows](plateaus.md). |
| `plan_loads` | `loads` | Select available setups and resolve requested loads before issuing a visit. |
| `plateau_review` | `plateau_review` | Review comparable accepted occurrences and return [ranked alternatives](plateaus.md). |
| `program_library` | `program_library` | [Discover, instantiate and prepare first-party programs](program-library.md). |
| `compose` | `session` | Apply accepted overlays to the original targets and prescribe against the new window's accounting and today's readiness. |

The optional [multi-goal policy](goals.md) resolves practice, maintenance,
equipment and time constraints before composition. Omit the set budget for
a session without volume adjustment. Inspect `session.goal_intent` for decisions.

A failed composition can return `goal_conflict`, `volume_conflict`, `unsatisfiable` or
`search_exhausted`. Domain failures are `invalid` with a code. Malformed
wire input, allocation and output failures use the runtime error channel.
The payload and result are limited to 1 MiB each. Use safe integers, up to
512 exercises, 256 completed and 256 prescribed workouts, 128 targets,
512 recovery observations, 32 exposure references and 16 feedback records per
exposure. Standard accounting and planner limits also apply. Regenerate
declarations and schema with `node tools/dev/generate-adaptation.mjs`.

## Experimental dose scoring

A budgeted `compose` request can opt into `dose_policy` on Zig, C, WASM
and initialized npm runtimes. The same field applies to a `compare`
baseline. Omit it or use null for existing closest-credit behavior. Current
runtimes omit `session.dose` in that case. Older runtimes may reject the
new input field. Upgrade before sending it and add `marginal_utility` to
exhaustive handling of realization bindings.

With the unmodified `compose` object from the [shared example](../../examples/browser/adaptive.json),
try this comparison before accepting any target overlay.

```js
const dose_policy = {
  version: 1, window_step: 10_000_000, session_step: 5_000_000,
  cost_per_set: 3_000_000,
};
const { result, trace } = caudex.adaptVolume({
  version: 1, detail: "concise",
  operation: { compose: { ...compose, dose_policy } },
});
if ("session" in result) {
  const { realization, dose } = result.session;
  console.log(realization.binding, dose.net, dose.closest_net);
}
```

Three fixed press sets and two fly sets yield 5,000,000 chest credit.
The closest feasible trial has three fly sets and meets the 6,000,000
request. With these experimental weights, the extra set adds 2,000,000
utility and costs 3,000,000. The chosen net is 14,000,000 versus 13,000,000.
No target or history changes. This comparison illustrates an engineering
trade-off, without predicting muscle growth.

The policy version defaults to 1. Supply `window_step` in millionths of a
set-equivalent and `cost_per_set` in utility units per adjustable set.
Optional `session_step` uses the same units as the window step. Null
disables session discounting. Each step must be 1–3,276,800,000,000 and
cost 0–4,000,000. Unsupported versions, out-of-range decoded values or
missing budgets yield `invalid: "InvalidDosePolicy"`. Wrong wire types or
unrepresentable integers can fail earlier at decoding.

`scored_credit` is the achieved credit up to the request. `first_break`
and `second_break` locate the marginal changes in additional credit.
`closest_achieved_credit` is uncapped and comes from the smallest budget
with minimum absolute residual among feasible trials. It can equal the
chosen trial. `closest_net` and `net` are signed. If `search_exhausted`
is true, at least one trial exhausted search and comparisons cover only
known feasible trials. Keep each scenario's evidence when sharing plans.
See the [policy rationale](../research/hypertrophy-v1.md) for equations,
scope and calibration limits.

## Evidence and provenance

Use a stable, positive, increasing sequence per instance and muscle across
all windows. Window numbers are monotonic host ordinals. Nothing infers a
weekday. For `prepare`, provide the entire bounded recent snapshot with
`all_history` scope and select relevant exposures explicitly. Each reference
joins on workout ID and optionally a different prescription ID. Include
occurrence IDs when known. Omit unperformed events from completed history.
A host that only has summaries can mark missed, interrupted, substituted or
unknown work explicitly. Only comparable exposures count toward trends.
Use a canonical exercise evaluation when it represents the target's performance.
Advancement and regression map to exceeded and declined. A held progression
alone cannot establish successful work. Supply `performance` directly when
the host knows more, for example from a comparison at similar effort.

Feedback belongs to the referenced exposure. `observed_at` is the collection
time, from completion through the decision instant. Use `immediate`, `delayed`
or `before_next`. Report stimulus, pump, soreness, perceived workload, session
difficulty and discomfort on the recovery system's five-level scale. Omit
unknown fields. Optional exercise and muscle IDs retain specificity.
Session difficulty applies to the whole exposure. Current readiness observations
have their own subject and validity period and can be supplied separately.
No observation creates a medical restriction.

The highest revision of each stable ID wins. Identical duplicates count once,
a withdrawn revision removes a report, and contradictory copies at one
revision are invalid. Distinct incompatible reports block a favorable vote.
The evidence mask at index i references exposure i. Bit j selects report j.
Keep the input alongside the proposal for attribution. Each exposure contributes
at most one vote to a trend. Recovery can veto an increase, never supply a
second adverse vote for soreness. A missing credit split remains unknown.
The preparation operation derives direct and indirect credit from contribution
rows. Change source policy IDs or versions when changing their meanings.

## Policy and acceptance

The fixed control preserves the target. Hypertrophy v1 applies these rules in
order. Defaults are configurable programming heuristics, independent of any
proprietary algorithm or physiological claim.

1. Systemic readiness below 400,000 requests workload review. Athlete overrides,
   absent preferred targets, pending adjustments and bounds prevent automatic
   changes. High discomfort requests review.
2. Require two comparable exposures and two fresh exposures after an adjustment.
   Two consecutive comparable misses, declines or reports of unresolved soreness
   can reduce the preferred range by one equivalent. This takes precedence over
   poor stimulus. Severe soreness at the next exposure counts as unresolved.
   Objective misses alone can suffice. An interruption never supplies this vote.
3. Increases and productive maintenance need both readiness estimates at least
   600,000 with moderate or high confidence. Two satisfactory, fully credited
   exposures with low stimulus can support an increase. Adequate stimulus
   supports maintenance. Pump alone cannot establish either. A prescription
   below half the known average share cannot justify an increase. A hard
   session or unresolved conflicting reports can defer a decision.
4. With explicit frequency permission, repeated demanding workloads despite
   successful performance can favor spreading the same target over an extra
   exposure. Acceptance requires `rotation_confirmed: true`. The host must
   already have a way to provide it. No new occurrence is inserted.

The default one-equivalent step, two-equivalent total absolute movement per
decision window and extra exposure for a reversal limit oscillation. Retain
overlapping evidence until a pending reversal or hold is resolved. Short
opposing streaks require extra persistence in either direction. Uneven splits,
specialization blocks, novice reporting, deliberately low-volume sessions or
frequent substitutions may need other thresholds or fixed control.

The floor and ceiling bound the lower preferred anchor, falling back to the
upper preference when supplied alone. Move both preferred endpoints together.
Preserve the program minimum, interval width, hard cap and original source.
`continuing` starts in the decision window, `remainder` expires with it and
`next_window` applies only to its successor. The last two provide temporary
limits. Current fatigue can independently restrict one session.

Resolve per muscle with `{action: "accept"}`, `{action: "reject"}` or a
validated same-direction replacement such as `{action: "override", delta: 500000}`.
Recompute against the latest snapshot. A changed proposal or snapshot fails
as stale. Commit using a conditional write on the stored revision. Stateless
replay of an old request against an old snapshot necessarily reproduces the
old result. The snapshot key is for equality checking, never authentication.
Persist original targets, accepted state and policy configuration separately
from occurrence and progression state. Material decisions, productive
maintenance and explicit rejection consume evidence. Late reports can change
an unresolved evaluation. Corrections to consumed history cannot spend it
again. Replaying history from an earlier checkpoint is a separate host action.

## Realization

Direct Zig hosts can use `programs.hypertrophy.resolveVolumeTargets` with
caller-owned target storage before `volume.calculate`. It checks source
policies, instance, time, scope and authored target compatibility.

Pass original targets, accepted states, occurrence origin, slots and progression
lanes to `compose`. Supply current-window workouts in `snapshot.history` and
older relevant workouts in `prior_history`. Both inform readiness and exercise
progression. Only the current window spends credit. The released program
cursor does not automatically opt fixed exercises into variable work.

`session_composer.composeWithEvidence` divides outstanding preferred credit
by remaining desired exposures, rounding up to a millionth. An unspecified
frequency uses one share. Authorize one flexible slot and at most eight candidate counts.
Double progression permits 1–64 sets. Its minimum must support the authored
advancement criteria. Per-exercise set overrides are protected.
[Exercise policy](exercise-policy.md) permits 1–32 sets up to the current
prescription, preserving a mandatory top set. Legacy RPE work stays fixed. Durations
refer to the original set count, adjusted by explicit minutes per set. A hard
time budget requires known duration. Substantially fatigued readiness limits
the flexible slot to its minimum for this session. Required work remains
mandatory. The planner still enforces equipment, exclusions and ordering.

Inspect `session.realization` even on success. It compares authored and actual
sets, reports requested and achieved credit across the session, signed outstanding
credit, the binding constraint, any cap conflict, and whether another desired
exposure remains. The closest feasible credit wins, with smaller counts winning
ties. Deferred work is advisory. Recalculate from actual completions on the
next call. This search cannot optimize across several flexible slots or repair
the rotation. The [ADR](../adr/ADR-0012-feedback-driven-volume.md) explains
the distinction between the two planning paths.

## Visit load planning

Use [the request](../../fixtures/operations/adapt-plan-loads-v1.json) with
the C or WASM executor, or pass its payload to initialized
`engine.adaptVolume`. Zig callers can use
`caudex.adaptive_workflow.load_plan.plan(arena, request)`. Keep the request
and arena alive through consumption. This additive v1 operation takes one
visit's proposed load and assistance metrics in set order. Apply the
[decisions](../../fixtures/operations/adapt-plan-loads-result-v1.json) to a
new prescription before starting tracking. Keep the decision alongside
each target. A draft fingerprint identifies only the draft. Do not recompute
older targets against today's inventory.

Supply up to 128 available IDs, 64 unique grid IDs and 64 lanes with at
most 1,024 targets in total. Each lane offers at most 32 ordered setups
of up to 32 IDs. The first fully available setup wins. Use `[[]]` for
no required gear. The first member with a grid supplies the load, including
an empty grid for unrestricted equipment. A barbell includes plates.
Dumbbells default to per hand, other equipment to total. Specify a different
scope when required. Assistance uses numeric mass, so progress can mean
less weight. Independent left and right grids return `UnsupportedGrid`.

Use canonical nonnegative kg or lb amounts. Steps start at the minimum or
zero. Without a minimum, a positive request needs at least one step.
Nearest ties go up. The maximum excludes higher steps. Omit the step
for a continuous range. Mixed units use exactly 0.45359237 kg per pound
before rounding converted output to six decimals in the requested unit.
Use `kilogram_millis` for configured kg lanes that store whole grams.
Reasons distinguish an exact target, a binding minimum or ceiling, and
other rounding. No setup returns `EquipmentUnavailable`, impossible grids
return `InvalidInventory`, and arithmetic overflow fails the visit.
No partial decisions are issued. For finite stock, pairs, ratios or
plate counts use the existing adaptive compose `load_equipment` binding.
