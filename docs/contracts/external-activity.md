# External activity v1

Zig hosts supply a complete borrowed snapshot to `history.activity.project`.
The engine never contacts a device or stores a revision. Hosts handle consent,
authorization, vendor units, timezone boundaries and matching to tracked workouts.
Keep the reports and their strings alive and unchanged while using projections
or readiness factors. Provide one caller-owned `Decision` per input report.

## Identity and replay

Supply up to 256 reports, including old revisions. Each has version 1, a source
category (manual, wearable or imported), a stable source ID and a report ID
within that source. Use validated Caudex IDs. Positive u32 revisions replace
the entire report. The highest revision wins, even outside the query window.
A null event retracts just that report. Repeated revision keys are errors.
For historical replay supply the revisions known at the desired cutoff.

Give reports of one real session the same host-wide `activity_id`. Each event
has a kind, RFC 3339 start and end, and `conditioning.Actual` with positive
active seconds no longer than the elapsed span. Optional fields are meters,
mean watts and beats per minute. Instants use whole UTC seconds. Keep missing
metrics and easy/moderate/hard intensity null. Confidence defaults to unknown.

1. A live `workout_id` reserves the entire activity for that tracked workout.
   Supply its ordinary workout or measured conditioning evidence once. Even if
   that evidence is absent, the engine excludes linked external reports.
   Conflicting workout links for one activity fail validation.
2. Among unlinked peers, prefer highest confidence, then ascending source and
   report ID bytes. Use one complete report without filling gaps from peers.
   Decisions follow this same order, then descending revision.
3. Different identities with intersecting half-open spans are ambiguous.
   Linked spans take precedence, then earlier winners in the above order.
   The later candidate stays visible with `ambiguous_overlap` and a `related`
   report but contributes no additional load. Touching endpoints are disjoint.
   Hosts can correct identities or spans and replay. Resolution precedes
   windowing so adjacent queries agree on the winner.

## Independent policies

All projections default off. Set `minimum_confidence` to filter winners.
Inspect each decision's `reason`, `related`, outputs and `demand_reason`.
The query window is [start, end) in Unix seconds.

- Enable `conditioning` to read completed actuals from `decision.history`
  for events ending in the window. The source report retains kind and units.
- Enable `scheduling` and query the host's proposed time slot or local day.
  Assign `projection.availability(request.availability)` to the program schedule
  request. Any winning span intersecting the window marks an available slot
  occupied. Existing restrictions survive.
- Set `systemic` to nondecreasing easy, moderate and hard costs from zero to
  1,000,000 readiness millionths per event. Pass the same input as `external`
  to `recovery.evaluate` or `history.analytics.snapshots.recompute`.
  Version the costs together with the host recovery policy. Recovery includes
  completions from as-of minus the evidence window through as-of inclusive,
  and applies the normal linear systemic decay. Zero cost and missing intensity
  provide no readiness evidence. Low or unknown confidence caps the estimate
  at low. Each external factor borrows its winning report including revision.

These are programming estimates. Duration never implies fatigue, mechanical
work, local muscle demand or set credit. No persistent state migration is
needed. Exhaustive Zig matches should handle `FactorCode.external_activity`
and `EvaluateError.InvalidActivity`. C, WASM and npm contracts are unchanged.
