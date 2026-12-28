# Plateau detection and intervention review v1

`caudex.programs.plateaus` is a deterministic Zig advisory policy. A finding
describes a training pattern. It does not diagnose a cause or write state.

```zig
const p = caudex.programs.plateaus;
var findings: [p.max_lifts]p.Finding = undefined;
const review = try p.evaluate(.{
    .instance_id = state.instance_id,
    .revision = state.revision,
    .lifts = lifts,
    .systemic = readiness.systemic,
    .accepted = last_accepted,
}, &findings);
for (review.ranked()) |action| {
    try showAlternative(action, review.exercise_id, review.findings);
}
```

## Browser, Node and portable callers

Call `caudex.reviewPlateaus(input)` or `caudex.runtime.reviewPlateaus(input)`
with an `AdaptiveProgramsPlateausRequest`. Both return the same synchronous
`AdaptivePlateauReview`. Its `options` array contains exactly the ranked
alternatives. An empty array means the policy offers no action. The method
throws `CaudexRuntimeError` for rejected evidence. The underlying adaptive
v1 operation `plateau_review` preserves the `result.invalid` discriminator
for domain errors. Neither path records an acceptance.

Use `plateau_rows` to project selected sets with the same analytics code
used in Zig. Pass an exercise, history and half-open Unix-second window.
The operation accepts at most 32 workouts and 32 total sets, and rejects
larger requests without truncation. It returns eligible rows in analytics
order. Source workout and set IDs are plain strings. Indices refer to the
submitted projection. Match by ID and restore accepted revision order before
reviewing. The host supplies the original prescription and selects one set
per workout. A completed workout by itself does not establish advancement.

Both operations use the existing [adaptive envelope](adaptive-volume.md).
The browser exposes evaluation only. The acceptance helpers below remain
Zig APIs.

## Building the review

Supply one current block or comparable training window for a single instance.
Use up to 16 distinct exercise IDs in host priority order. For each lift supply
up to 32 distinct workouts in strictly increasing accepted occurrence revision
order. Join [analytics rows](analytics.md) by workout ID to
[accepted occurrences](analytics-occurrences.md). Use the record's
`afterRevision`, no later than the current program revision, and the adherence
ratio for the relevant opportunities, including skipped sessions.

Select one representative set using the same rule throughout, for example the
first prescribed top set. Keep the exact exercise ID, assistance, technique,
equipment, accepted phase and loading convention. Do not substitute a different
lift or count multiple sets from one session as independent observations.
Only eligible analytics rows count. A target miss means a comparable completed
set missed its prescription. Missing targets are unknown. The host owns the
join, the set selection rule and the window. Keep the input revision and policy
parameters with each review. Findings use caller storage and all IDs, including
those in acceptance records, borrow input bytes. Copy them before releasing
that storage. Keep the findings intact through selection.

Use `adaptation.fromRecovery` for local and systemic readiness. Supply optional
completed workload and preferred ceiling in the same volume credit units for
each observation, and the configured progression increment and prescribed load
in grams. Set continuity to fixed for a fixed slot, which is also the default.
An adaptive slot still needs its actual continuity constraint.

## Policy and decisions

- By default three observations are required. Only the trailing uninterrupted
  run counts. Maintenance, deload, recovery and transition stop the run, as
  do changes in technique, equipment or assistance. RPE in tenths or 100 minus
  RIR in tenths must be present. The entire run may span at most five tenths.
  Unknown adherence or completion below 75% prevents a finding.
- Two consecutive target misses or two consecutive estimates at least 5%
  below the best estimate preceding the confirmation run establish persistence.
  Latest ties win. Compare integer grams without rounding the percentage up.
  Missing estimates break a decline streak. Repeated misses alone suffice.
  Otherwise insufficient capability evidence can prompt a benchmark.
- Repeated workload above the ceiling alongside poor response favors a
  volume reduction. Repeated jumps above 5% with repeated misses favor a
  progression change. A decline favors load reduction. Local fatigue also
  favors volume review. Readiness at or below 400,000 millionths requires
  moderate or high confidence to count as fatigue.
- Two or more persistent lifts with systemic fatigue produce one program-wide
  review headed by a deload. Otherwise the first persistent lift takes
  priority over benchmark requests. All peer findings remain visible.
  Options are mutually exclusive, ordered and unique. A fixed lift never
  receives a swap or rotation option.

## Acceptance and follow-up

Recheck the current snapshot before accepting one alternative. For an early
deload use `review.proposeDeload` and `programs.lifecycle.acceptAdvancement`.
The mesocycle must permit it. For volume use `adaptation.evaluate` and
`review.acceptVolume`, which delegates to `adaptation.resolve` for a fresh
decrease. Supply the local lift's `volume_muscle_id` to bind that target.
For systemic review the host selects the affected muscle. A recommendation
cannot override an existing controller veto.

For other alternatives the host confirms a hold, requests a benchmark, or
reviews a new prescription, selection or progression configuration through its
usual programming workflow. Preserve lane and method identity checks when
carrying accepted state. A suggested swap grants no eligibility exception.

Only after the chosen action succeeds, persist `try review.recordAccepted(action)`
with the accepted change atomically. Pass it as `accepted` on the next review.
Discarded proposals consume nothing. One review consumes the whole program
snapshot through its revision, including peer evidence, so replay cannot
cascade into a second change. Each lift needs fresh observations after that
revision. The cooldown defaults to two exposures and the minimum sample still
applies. A longer cooldown delays reconsideration.

A fresh persistent run can reopen the issue. Resolution requires a sustained
healthy run in the original context. Misses require explicit target hits,
declines require estimates above the original cutoff, and a benchmark needs
usable estimates. A changed context starts an independent comparison and
cannot demonstrate recovery of the original lift.
