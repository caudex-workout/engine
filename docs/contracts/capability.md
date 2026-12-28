# Exercise capability v1

Use `caudex.progression.capability.estimate(arena.allocator(), request)` or the
[adaptive v1 protocol](adaptive-volume.md). Results borrow input identifiers
and live in the caller's arena. The estimator reads no clock, readiness,
prescriptions or progression state. The host supplies the decision time and
decides whether to use a reference or schedule a calibration.

```ts
const estimate = {
  exercise_id: { bytes: "bench" }, target_reps: 5, target_rir: 1,
  as_of: { bytes: "2026-03-11T09:00:00Z" },
  catalog, history, observations: profile.capability_observations,
};
const review = caudex.adaptVolume({ version: 1, operation: { estimate } });
```

Inspect `result.capability` or handle `result.invalid`. A null `e1rm_grams`
and null target bounds mean unknown. For a compatible lift with low confidence,
`calibration` offers one set of five, stopping at three reps in reserve.
The host chooses a feasible load and can decline. No set is automatically
inserted. Explicitly incompatible lifts receive neither a test nor a reference.

After approval, repeat the **same snapshot** with `accept_reference: true`.
Only moderate or high confidence yields a `reference_load`. Supply it as
`referenceLoad` with a kg increment on a fresh [percentage lane](exercise-policy.md).
Existing accepted lane state remains authoritative. The range describes the
requested effort and repetitions. The host still chooses the percentage.

## Fixed comparisons

The [executable histories](../../src/capability_test.zig) use five repetitions
at one RIR. All loads below are kg. These are transparent programming heuristics
with no claim of physiological accuracy or statistical coverage.

| History | Latest-set Epley | v1 e1RM | Decision |
| --- | ---: | ---: | --- |
| Three recent sessions at 100 | 116.667 | 120 | One reserve rep raises effective reps to six. The target range is 95–105. Accepted 80% work rounds to 96 with a 1 kg increment. |
| Same sessions followed by 200 | 233.333 | 120 | The last test falls outside median tolerance. Flag it and offer calibration. |
| Same three sessions aged 96–102 days | 116.667 | 120 | Stale evidence widens the range to 80–120. Even with approval the reference stays null. |
| New paused variant, explicit 90% mapping | Unknown for that lift | 108 | Transfer alone cannot authorize percentage work. |

## Replay rules

- Use a catalog entry for the target. Respect known percentage, external-load
  and repetition incompatibilities. A transfer requires a distinct catalog
  source, a 1–200 percent mapping and matching loading mode, laterality and
  repetition semantics. Require a shared knowledge family or direct
  `variantOf` or `variantIds` relationship. Similarity alone has no effect.
- Evaluate actual working, top, backoff, AMRAP and test sets. Convert g, kg
  and lb (453.59237 g) to nearest grams, ties up, within 1–10,000,000 g.
  Use whole repetitions plus whole RIR (or 10 minus RPE). Require 1–12 reps,
  0–4 reserve and at most 12 combined, including for the target. An effective
  single uses the load directly. Otherwise multiply by (30 + effective reps)
  divided by 30. Round estimates and mapped values to nearest grams, ties up.
- Quality is 4 for completed sets with effort, 2 with missing effort (use zero
  reserve), 1 for partial work. Multiply by 13 minus absolute distance from
  target reps. Scoped profile e1RMs have base weight 24. Other profile kinds
  lack an unambiguous maximum. Failed, skipped, assisted, invalid and unrelated
  sets have zero weight. Each evidence row identifies its workout and zero-based
  exercise/set indices, or its observation ID with null indices.
- Multiply direct weights by four. Multiply by four through age 14 days, two
  through 42, one through 180. Use whole elapsed days from workout completion
  or observation time at second precision. Compare full timestamps, including
  fractions, for workout ordering and future evidence. Future and expired rows have zero
  weight. Keep the highest weight per workout, breaking ties by input order.
  Hosts should omit profile estimates derived from the same workouts.
- With at least three candidates, reject values outside 80–120% of the median
  (middle pair averaged down). Use direct candidates for the median when at
  least three exist. Report the weighted mean and compare weighted means on
  either side of the age midpoint. Changes within 3% are stable. A single
  age yields unknown trend. The newest contributor older than 42 days is stale.
- Moderate confidence requires two direct completed workouts with effort
  within 42 days, spread at most 10% of the mean and no eligible failure or
  outlier. Failed sets of unsupported kinds, such as warmups, do not count
  as eligible failures. High requires three, one within 14 days, and spread at most 5%.
  Otherwise confidence is low. Expand the mean by 5%, 10% or 20% respectively
  for high, moderate or low, encompass retained extremes, invert the same
  rep formula and round the target endpoints outward.
- Bound inputs to 512 catalog exercises, 256 workouts, 4,096 exercise entries,
  128 profile observations, 4,096 total sets plus observations and 32 actual
  metrics per set. Catalog, workout and observation IDs must each be unique
  within their collection. Portable byte limits still apply.
