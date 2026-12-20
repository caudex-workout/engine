# Historical estimates and policy replay

Use `history.analytics.snapshots` for point-in-time strength, muscle-volume and
readiness history. Each `Point` uses the readiness evaluation instant as its
as-of time. Its ID identifies the host's input snapshot and policy configuration.
Retain the accepted history revision, catalog, observations, policy parameters
and targets behind that ID to reproduce the result after edits.

## Recorded history

Supply previously accepted policy outputs as a `Point` with origin `.recorded`
(the default). `query(points, window, page, out)` returns pointers into the
original points, ordered by UTC second and then ID bytes. Use distinct IDs for
a recorded estimate and a replay at the same instant. Duplicate keys within
the window fail. The half-open window filters evaluation instants. It does
not truncate the underlying policy evidence. Up to 1,024 points are accepted,
with 1–256 rows per page. The total counts all matches before pagination.

The query checks policy identities, consistency between volume and readiness,
and collection bounds. It treats the stored values as historical evidence,
including older positive policy versions. It never updates or re-evaluates them.

## Recompute from accepted inputs

`recompute(allocator, request)` returns an `OwnedPoint` with origin
`.recomputed`. Call `deinit()` after consuming the point and any pages that
borrow it. Source identifiers and timestamps still borrow the request.
Supply a complete accepted history through `as_of`, or the exact subset for
an asynchronous program window identified by the snapshot ID. Future workouts
and recovery evidence are errors. Supply each corrected workout once, with
unique workout IDs and unique set IDs within each workout. IDs let recovery
link each muscle contribution to the correct source even for repeated exercises.

The input bounds are 512 catalog exercises, 256 workouts, 4,096 exercise
entries and 4,096 sets overall, 32 actual metrics per set, 32 qualifying set
kinds, and 128 muscle targets and contributions per exercise. Native policy
bounds also apply. The projection computes the following results.

- [Muscle volume](muscle-volume.md) covers the supplied history. The default
  policy credits completed working, top and backoff sets. Credit uses millionths
  of a set. Contributions identify workouts, exercises and sets.
- [Readiness](training-readiness.md) consumes that exact volume state. Local
  and systemic estimates retain their own confidence, factors and policy
  version. Recovery applies its own evidence window. Missing readiness stays
  unknown. Conditioning requires explicit measured evidence.
- An optional [capability](capability.md) target adds strength estimates,
  trend, confidence and evidence with source IDs and set indices. The version
  selects the supported calculation. `Point.e1rmRange()` reports the minimum
  and maximum e1RM in integer grams and the number of positive-weight samples.
  The range describes observed spread, not statistical uncertainty. No
  contributing estimate yields null.

Changing a policy requires a new configuration identity. Compare like
exercise variants, evidence windows and policy versions, or replay both
histories under the same explicit policies before comparing them.
