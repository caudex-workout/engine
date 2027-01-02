# Hypertrophy programming policy v1

The [baseline matrix](hypertrophy-matrix-v1.md) maps the supplied January
2027 report to revision `3cbf117`. The [evidence register](hypertrophy-sources-v1.md)
links the studies and identifies uncertain matches. This increment implements
parts of V1–V2, weekly and session utility, and P2–P3. Other matrix checks
are acceptance criteria for follow-up work.

## Reading the evidence

Use the report's A for convergent support, B for moderate or incomplete
evidence, C for preliminary or context-specific findings and D for unsupported
claims. Record direction explicitly, especially evidence against necessity.
Separately identify mechanism, practice convention, engineering choice and
athlete preference. A mechanism can motivate a comparison but cannot supply
a measured coefficient. A preference can prioritize work without changing
estimates of muscle involvement. For each change retain policy ID/version,
configuration, population, source, uncertainty and a test that could reverse
the decision. Keep these records in the repository and persist the exact
policy inputs with host snapshots.

Scope is healthy adults pursuing hypertrophy. Young men dominate the weekly
analysis. Study duration, training experience, measurement site, exercise
selection and inferred effort limit transfer. These estimates cannot assess
clinical conditions, rehabilitation, pediatric training or individual growth.
The report describes only about 22% of variation explained by fixed effects
in the weekly model. Never infer a personal optimum from its fitted curve.

## Accounting and provenance

[Volume v1](../contracts/muscle-volume.md) remains authoritative. Count each
qualifying event once per listed muscle. Sum its resolved credits in integer
millionths. Preserve physical event counts separately from this expansion.
For `caudex.contribution-sets` v1 the role defaults are primary 1, secondary
0.5, stabilizer and custom 0. Pelland supports partial credit (B), with
limited justification for that exact fraction (C). These are estimates of
exposure before any effort adjustment. Default qualification excludes
warmups, partial, failed and skipped sets. Failure to complete a prescription
does not establish momentary muscular failure.

Use Zig `volume.explainCredit(policy, row)` on the actual catalog row.
A role estimate, direct-only rule, explicit catalog weight and missing-weight
role fallback have distinct sources. No row means unknown. Explicit zero
remains a catalog estimate. In catalog mode a press can thus have two different
synergist weights. For sensitivity analysis replay the same events under
direct-only, half, full and catalog credit using distinct policy identities.
Compare caps, local readiness and target shortfall as well as the chosen plan.
Do not revise the defaults from short-term strength change alone.

## Experimental policy, DosePolicyV1

The [adaptive v1 contract](../contracts/adaptive-volume.md#experimental-dose-scoring)
exposes the same policy in Zig, C, WASM and npm.
The default remains closest feasible credit to the scheduled share. To opt in,
supply `session_composer.CompositionEvidence.dose_policy` and a set budget to
`composeWithEvidence`. Supply a bounded rolling history for weekly use. The
engine honors the supplied scope, including irregular program windows, and
never rescales a lifetime total into a weekly rate. Use the same scope and
credit policy for targets and history. A new planning visit starts with zero
session credit. Do not use this for mid-visit continuations.

For completed credit H, goal G and remaining opportunities N, the original
request is R = ceil(max(0, G − H) / max(1, N)). A feasible trial contributes
X = min(R, total proposed target-muscle credit across all slots). Let W be
`window_step`, S the optional `session_step` and C `cost_per_set`.

    b1 = min(max(0, W − H), S)
    b2 = min(max(0, 2W − H), 2S)
    benefit = X + min(X, b2) + 2 min(X, b1)
    net = benefit − C × actual sets in the adjustable slot

Omitting S removes the session terms from the minima. Both steps are integer
credits in 1 through `volume.max_state_credit`. C ranges from 0 through
4,000,000 utility units per physical set. W and C have no implicit defaults.
The slopes 4, 2 and 1 are engineering weights. Benefit remains increasing
past both bends before the scheduling limit. The lower marginal slope wins
when both schedules apply, avoiding two discounts. No frequency reward is
added. The session effect is experimental because of confounding with weekly
volume. The reported point near 11 fractional sets is about detectability,
not an upper bound. The report's suggested 8–12 weekly starting region is
a possible host prior, never a minimum or a default imposed here.

Piecewise linear scoring permits exact fractional integration across bends
and deterministic ties. A square-root alternative follows the reported group
fit more closely near zero. An exponential imposes a finite ceiling with
unknown scale. Compare these against held-out adherence and performance
before adding complexity. Neither a biological asymptote nor precise marginal
growth is established.

The cost is a configurable practical trade-off, independent of recovery.
Existing fatigue limits, time and compound caps still govern feasibility.
Higher net wins, then smaller absolute residual, then earlier (smaller)
budget. A tie at zero marginal net can therefore favor meeting the goal.
`OwnedSession.dose` returns the configuration, completed credit, breaks,
benefit, cost and net. Read alongside `realization` for requested and achieved
credit, residual, actual sets and deferral eligibility. `marginal_utility`
means a closer feasible trial lost on net. Deferral never books future work.
`DosePolicyV1.evaluate` evaluates the credit supplied directly, without the
composer's scheduling limit.

For example, with two fixed chest credits, six requested, W = 10 sets,
S = 5 sets and C = 3 million, three adjustable direct sets yield 20 million
benefit less 9 million cost. Four yield 22 less 12. The fifth total set wins.
With S absent the sixth wins. These numbers exercise a decision boundary.
They have no empirical calibration. Monitor repeated shortfalls, especially
when indirect work earns less credit than the cost of adding a set. This
single-lane search does not value all displaced work or optimize the split.

## Dependency order and verification gates

1. **Accounting and local allocation, this increment.** Run `zig build test-core`
   and `zig build check`. Volume tests cover phase isolation, duplicate IDs,
   substitution, unknown weights and zero. Composer tests compare the same
   trials with and without session discount, test fractional crossings,
   overlapping tiers and weekly partition invariance over 2–6 visits.
   Before promotion, resolve V3 and measure local recovery sensitivity to
   changing credit. Current exposures still count zero-credit listed rows.
2. **Portable opt-in and diagnostic parity, implemented.** The adaptive v1
   schema, declarations, trace and response carry the selected and closest
   feasible scores, exhaustion and residual. Native tests compare Zig and C
   bytes. The packed npm consumer checks WASM results against the same
   example and compares absent, concise and detailed traces. Per-row
   credit source inspection remains a Zig helper.
3. **Effort, loading and exercise knowledge.** Complete E1–E3 and R1 before
   adding exertion to allocation. Compare 1–3 RIR as a practitioner target
   with broader 0–3 and missing observations. Do not discount missing reports.
   Distinguish technical failure, actual failure, inferred and reported effort.
   Compare practical moderate ranges with other feasible loads, reset
   incomparable progression lanes and test a loaded-length tie-break only
   where muscle-specific torque evidence and tolerance support it.
4. **Joint allocation and scheduling.** Complete V3, P1 and P2. Compare
   adding a set, another exercise, another available visit and stopping.
   Use one credit policy for scoring and caps. Preserve explicit maintenance,
   exclusions, hard time limits and finite search. Swap priorities under a
   fixed budget, including compound overlap, missed visits and irregular
   windows straddling Sunday. Report deferred and infeasible work separately.
5. **Individualization.** Apply R2–R3 to accepted comparable observations
   only. Compare existing hysteresis with confidence-weighted updates.
   Require no escalation from elapsed time, isolated noise, missed reports
   or progression alone. Verify bounded reductions after sustained adverse
   feedback, stable productive volume, interruption recovery and no repeated
   consumption of evidence. Track local and systemic restrictions separately.
6. **Longitudinal comparison and reconciliation.** Replay identical histories
   first, then run closed-loop hypothetical athletes for three eight-week
   blocks with fixed seeds. Cross novice and experienced baselines, low/high
   recovery, adherence, noisy effort, changing time, tolerance, limited
   equipment, specialization and interruptions. Include both saturating and
   flat-response generators independent of the ranking formula. Sweep W, S,
   C and indirect weights one at a time against the existing composer.
   Report target shortfall by priority, modeled benefit and cost separately,
   minutes used, exercise switches, reversals, maximum target change, missed
   work, constraint violations and trials/runtime. Require identical replay,
   zero hard violations, bounded changes and investigation of persistent
   shortfalls or escalation before promotion. Publish seeds and adverse
   counterexamples. Synthetic stability tests establish neither clinical
   validity nor real-world hypertrophy superiority.
