# Hypertrophy research-to-implementation matrix v1

This audit freezes the **pre-change baseline at `3cbf117`**. Paths below are
relative to [src](../../src). The final column defines acceptance scenarios,
including work still to implement. It does not report passing tests.
See the [policy reference and bibliography](hypertrophy-v1.md) for the
report grades. Grades apply to the specific proposition, never automatically
to its numerical implementation. They apply to nonclinical adult resistance training. Study length,
training history, age, exercise choice and site-specific growth measurements
limit transfer. A group trend cannot calibrate an individual coefficient.

## Execution path

1. `athlete_profile.zig` resolves sourced goals, experience, availability and
   preferences. The caller supplies applicable context to planning.
   `programs/hypertrophy.zig` builds required and optional slots with distinct
   progression lanes. It does not select exercises. In contrast,
   `programs/library.zig:makeItem` creates **fixed** selections, so improving
   adaptive ranking alone cannot change those exercises.
2. `adaptive_session.zig:observe` joins volume and readiness. The
   [adaptive workflow](../contracts/adaptive-volume.md) prepares exposures,
   evaluates a proposal and resolves a host choice. An accepted target overlay
   must match the original target, instance, window and evidence policies.
   Rejection also records consumed evidence. A time-limited prescription does
   not rewrite the authored goal.
3. `session_composer.zig:composeWithEvidence` can try different set counts.
   Each trial runs planning and prescription. The solver filters candidates,
   compares feasible combinations and records alternatives. A progression lane
   governs the selected exercise. Optional [decision traces](../contracts/decision-traces.md)
   describe the result. The host owns persistence and the next snapshot.

## Exposure and distribution

| ID and proposition | Evidence and limit | Baseline assessment | Change and behavioral check |
| --- | --- | --- | --- |
| V1. Separate planned work, completed work and inferred exposure | Accounting invariant. A logged set alone does not measure stimulus. | **Partial for event identity.** `volume.zig:calculate` separates phases, qualifies sets and uses the actual exercise. One unilateral event stays one event. Duplicate contributing workouts within a phase are invalid. Repeated set IDs inside one workout and duplicate prospective muscle rows can inflate totals. | Retain. Replay a substituted press, a warmup, a skipped set and a missing accessory. Only the performed qualifying exercise adds history. Count physical events before expanding by muscle. |
| V2. Indirect work can contribute | B for including overlap, C for an exact half. Exact fractions depend on exercise and muscle. | **Partial.** `contributionCredit` supports direct-only, role and catalog modes. Default primary/secondary credits are 1/0.5. A missing catalog weight falls back to role. An absent muscle row supplies no estimate. | Extend provenance. Compare a known zero, an omitted weight, an unlisted muscle and two differently weighted secondary muscles. Reconcile estimate and actual under the same policy. |
| V3. Exposure frequency differs from credited stimulus | Engineering definition. No universal minimum productive exposure. | **Potential conflict.** `creditSet` records listed roles even at zero credit, updates last exposure and counts each workout once per muscle. `composeWithEvidence` uses remaining exposures in its divisor. Zero-credit work can affect distribution. | Preserve raw semantics. Distinguish positive-credit opportunities in a versioned distribution policy. Test a stabilizer-only visit followed by direct work, including both in one workout. |
| V4. More productive weekly work can help with diminishing returns | A for the trend, D for a universal optimum. No individual saturation point follows from a pooled curve. | **Partial.** `resolveTarget` provides deficits, ranges and caps. `composeWithEvidence` minimizes absolute distance to a requested share. Neither estimates diminishing benefit. | Add an opt-in marginal policy over credited units. At fixed costs and readiness, compare equal increments at low and high exposure, including fractional band crossings. Keep hard caps independent. |
| V5. Concentration may reduce marginal value within a session | Preliminary. D for a hard 11-set ceiling. Weekly evidence cannot establish a session threshold. | **Absent as marginal utility.** Set limits and allocation across exposures provide implicit distribution only. | Compare disabled versus experimental concentration adjustment at identical weekly credit. Score each added unit once. Test another set, another exercise for the same muscle, another muscle, deferral and stopping. |
| V6. Frequency can distribute volume | B for distribution, C for independent benefit under equated volume. Split, adherence and time can change actual workload. | **Partial.** `volume.includes` accepts explicit inclusive time windows. `programs/schedule.zig` handles one offered date. `adaptation.interpret` can request redistribution and a rotation change. No joint search across future dates. | Use host-supplied opportunities. Replay 2–6 days, irregular visits, a blackout and a week boundary. Equal volume alone must score equally with concentration disabled. Never count a future reservation as completed. |

## Exercise, effort and recovery

| ID and proposition | Evidence and limit | Baseline assessment | Change and behavioral check |
| --- | --- | --- | --- |
| E1. Hard sets need not all reach failure | A against mandatory failure, B for training near failure. Reported RIR is noisy and task dependent. | **Partial.** `progression/policy.zig` prescribes dynamic RIR and checks actual effort. `recovery.effortMultiplier` uses the first RIR or RPE metric, then status fallback. A failed prescription does not identify technical or muscular failure. | Add effort source, failure type and uncertainty. Test discordant RPE/RIR in either order, missing reports, failed targets and explicit failure. Preserve observations and avoid unwarranted escalation. |
| E2. Multiple loads and repetition ranges can work | A across studied loads with sufficient effort. Practical constraints differ. | **Partial.** `double_progression.zig` supports ranges. Library primary and accessory targets differ. `programs/mesocycle.zig` can override effort. Configurability alone does not select a suitable range. | Extend prescription policy using tolerance, skill, equipment and time. Check different compound and isolation targets, unavailable increments and [lane resets](../contracts/exercise-policy.md). Tonnage alone must not increase credit. |
| E3. Loaded muscle length may matter | Muscle-specific, C for a universal advantage. Joint excursion alone cannot establish loaded length. | **Absent for length preference.** `canonical.ExerciseKnowledge` already includes stability, setup, skill, loading, fatigue and evidence. `exercise_knowledge.zig` checks compatibility. | Add optional qualitative muscle/variant evidence to catalog and projection. Compare equally feasible variants. Unknown remains eligible, discomfort and exclusions override preference, and accounting stays unchanged. |
| R1. Local and systemic demands can diverge | Plausible model. Decay times and multipliers are heuristics. | **Partial.** `recovery.evaluateLocal` scales completed contributions by effort and demand. `evaluateSystemic` walks physical sets separately, excluding skips and conditioning phase kinds. A failed set excluded from local volume can still add systemic cost. | Audit local cost independently of stimulus eligibility. Compare failed, partial and successful work. Adding a secondary muscle row must not duplicate systemic cost. Vary credit policy and inspect changed local readiness. |
| R2. Repeated feedback can guide bounded adjustments | Engineering inference, D for inferring excessive volume from one bad week. Strength, soreness and subjective stimulus cannot establish growth. | **Partial with safeguards.** `adaptation.accumulate` gives one vote per exposure. `interpret` checks comparability, runs, cooldown, reversals and bounds. Repeated poor performance **or** persistent soreness can trigger reduction. Readiness gates increases. | Retain guards. Compare missing, contradictory, favorable, productive and adverse runs. Check a single anomaly, replayed evidence, interrupted sessions and re-entry. Evaluate confidence weighting before changing thresholds. |
| R3. Phase changes and plateaus need context | Practitioner convention. No universal escalation or deload cadence. | **Supported as selectable behavior.** Mesocycle assignments can constrain sets or effort. `programs/plateaus.zig` ranks advisory alternatives. Fixed volume and athlete overrides constrain adaptation. | Keep authored decisions separate from temporary limits. Test a plateau during a deload, a rejected proposal and resumed training. Advancing a cursor alone must not count as favorable evidence. |

## Allocation and public accountability

| ID and proposition | Evidence and limit | Baseline assessment | Change and behavioral check |
| --- | --- | --- | --- |
| P1. Priorities allocate scarce resources | Athlete preference, subject to explicit requirements. | **Potential conflict.** `planning/solver.zig:localScore` rewards primary weight and half secondary weight by role even when `catalog_weight` or `direct_only` governs caps. It does not price remaining need. `programs/goals.zig` already resolves maintenance and practice requirements. | Version a credit-aware objective. Compare two exercises with identical roles but different weights. Swap priorities under fixed minutes, protect required maintenance and report the displaced objective. |
| P2. Optimize useful work within constraints | Engineering trade-off. Filling time is not a physiological goal. | **Partial.** Solver scores retained optional work, preferences and configured objectives. The composer tries one muscle budget against the ceiling of remaining preferred credit divided by remaining exposures, favoring fewer sets on ties. Without a budget it skips this adjustment. | Extend bounded search with joint marginal comparisons and explicit costs. Test short and long visits, limited equipment, continuity, exhausted search and impossible required work. Distinguish infeasibility from a feasible plan with an unmet preference. |
| P3. Decisions should be reproducible and inspectable | Software invariant. Reproducibility cannot establish efficacy. | **Partial.** `adaptive_workflow.explain`, `trace.zig` and `trace_volume.zig` expose optional detail through Zig and the shared C/WASM/npm payload. Policy identity alone cannot explain scientific uncertainty. | Link stable policy/version to rationale, inputs, fallback, selected marginal values and rejected alternatives. Compare no trace, concise and detailed results across facades. Replay older fixtures unchanged. |

A release review should check V2, V3, R1 and P1 together. Changing fractional
credit can move a hard-cap decision, the local readiness estimate and the
remaining dose while leaving role-based selection unchanged. Test each output
separately before attributing a change in the final prescription to one cause.
