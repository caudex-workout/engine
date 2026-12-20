# Exercise preference review v1

Use `caudex.programs.preferences.review(request, storage)` or the
`reviewPreferences` operation through C ABI v2, WASM or npm. The
[request and result schema](../../schemas/preferences/v1/preferences.schema.json)
defines the payload. Check discovery before sending this operation to older
runtimes. Existing requests have unchanged behavior.

## Joining recommendations to workouts

Review one athlete, exercise, location and session role at a time. Use whole
days on a single host-defined timeline. Supply up to 256 opportunities including
corrections. IDs are nonempty, at most 200 UTF-8 bytes. Zig callers supply one
`Source` per matching opportunity and retain the input IDs and output storage
for the lifetime of the review.

Join accepted recommendations to actual workout entries by stable slot
occurrence. Give each occurrence an athlete-unique `opportunityId`, including
a new ID for each unplanned addition. Keep the recommendation and workout IDs
as source references. Never use display order or a set number as identity.
Pass both positions to detect reordering and compare the original and logged
prescriptions to set `prescriptionEdited`. A missing actual needs an explicit
`skipped` flag to count as a skip. Supply only the actual exercise for an
addition. Report a replacement as one opportunity with both exercise IDs.

Increase the revision to correct an opportunity. Highest revision wins before
scope filtering. Identical duplicates collapse, conflicting equal revisions
fail, and sources sort by opportunity ID bytes. Omit all revisions of deleted
opportunities. Future events and future rejection cutoffs are invalid.

## Evidence and decisions

Only mark an unconstrained, eligible choice as `voluntary`. A missing station
is `unavailable_equipment`. Forced changes, time limits, restrictions, unknown
causes and missing logs earn no votes. Sources retain those explanations.
A voluntary swap supports the incoming exercise and counts against the
outgoing exercise in their respective reviews. Additions support and explicit
skips oppose. Keeping an exercise counters avoidance but cannot establish
a preference. Reordering and prescription edits supply context only.

Use the latest 90 days including the review day. Confidence is the winning
vote count divided by all directional votes, rounded down to a whole percent.
When avoidance leads or ties, include voluntary keeps in the denominator.
No votes gives zero. Require at least three supporting choices and 75%
confidence. Three swaps toward an exercise and one away give 75%. A second
opposing choice lowers confidence to 60% and removes the proposal.

The host may discard the review, save its rejection record, or explicitly
accept its proposal. On rejection pass the record back for this scope to
suppress both directions through that review day. Fresh evidence must meet
the same thresholds. An accepted preference expires at the start of the day
90 days after the latest supporting event, capped at the maximum u32 day.
Remove it earlier to revoke it. Replaying a review never writes state.

## Ranking

Supply only accepted records in `context.preferenceReview` for `rankExercises`
or `findSubstitutes`, or `preference_review` in Zig selection and planning
contexts. Supply the current location, role and day. At most 64 records are
allowed, with one active record per exercise in scope. A match adds or
subtracts one preference point. Any explicit preferred or disliked exercise
or preferred family in selection disables learned scores for that request.
Planning also checks the intent role and defers to explicit exercise or family
objectives and inline slot preferences. Reserve one objective per active
preference in planning storage. Hard eligibility, fixed slots and bound
progression lanes still apply. Acceptance never resets progression state.
