# Move an in-progress block between hosts

Run the [offline host example](../examples/typescript-node/handoff.mjs) from a
checkout with the [development prerequisites](../CONTRIBUTING.md) installed.

```sh
zig build test-npm-examples
```

The test installs the locally packed engine in a separate project. The example
uses synthetic data, explicit times and the public npm API. It needs no account,
credentials or remote service. It models a six-week asynchronous hypertrophy
block with chest and side-delt priorities. Bench stays fixed with an RPE top
set and backoffs. The composer selects double-progression accessories. The
host accepts a feedback-driven volume adjustment and handles a missed visit
and a shorter session with different equipment.

The fixture uses one rolling upper-body role per week. Each completion
advances the host cursor once. After two completed visits, low stimulus and
recovery before the next exposure raise the fly prescription from three to
four sets. The host exports after the first logged set of week three. A new
Node process reads only the JSON checkpoint from stdin and uses the same
installed package and local definitions. Its next prescription and explanations
must match the uninterrupted control run exactly. These are isolated copies,
so only one completion is committed in each run.

When the August 22 visit is missed, the pending occurrence stays open.
On August 23 the athlete has 40 minutes instead of 45 and dumbbells instead
of a cable station. The composer selects three dumbbell fly sets and keeps
bench and lateral raises. No phantom workout or extra cursor advance is
needed. All six visits finish by September 6.

## What crosses the boundary

Keep one consistent revision of these values. A host can use its own storage
as long as it preserves the inputs needed to reconstruct each decision.

| Domain | Supply and retain | Show or use |
| --- | --- | --- |
| Athlete | Opaque `AthleteProfile.id`, revision, goals and `musclePriorities`. Keep today's equipment and time in `compose.constraints`. | Show the current priorities and visit constraints separately. A shorter visit leaves the profile intact. |
| Program | Keep the definition ID, version and fingerprint, instance, block, role, occurrence and planning revision from `compose.origin`, plus the window, slots and original targets. | Use `session.plan.origin` to match a completion to its occurrence. Keep missed visits out of completed history. |
| Catalog and lanes | Pin catalog ID and version, exercise IDs and relevant equipment and muscle facts. Save the prescribed exercise's `programming` including `slotId`, `stateId`, progression ID, version, config version and config. Apply accepted `evaluateProgram` results from `progressionStateProposals` by `stateId`. | Render `session.prescription.exercises[].sets` with kind, target metrics and units. Resolve `explanationRefs` against `session.explanations`. Never join lanes by display order. |
| Adaptation | Keep the evidence and policy behind the decision. Pass the complete `resolve` result's `accepted` state back in `compose.accepted` for its instance and muscle. Preserve `original`, `target`, `revision`, `consumed_through` and expiry. | Show the proposal's decision and reason before acceptance. Use `session.realization` to distinguish what fit today from the accepted target. |
| Workout | Save the original prescription and entire [tracking snapshot](contracts/tracking-v1.md), including workout revision, membership and set IDs, actuals, start receipts and catalog projection. Supply command IDs, `occurredAt` and `expectedRevision`. | Restore progress from the accepted snapshot. Evaluate the converted completion against the original prescription. Retain exact decimal strings and units. |

The example's versioned JSON envelope belongs to the host.
[Portable data v1](persistence/portable-data.md) defines the interoperable
record collections, including `athleteProfiles`, `programInstances`,
`progressionStates`, `activeWorkouts` and `completedWorkouts`. Its
`exportPortable` and `validatePortableImport` operations cover those records.
Adaptive composition inputs, [accepted volume overlays](contracts/adaptive-volume.md)
and a host's concurrency and retry metadata require separate fields alongside
the portable document. Preserve them together across a restart. A portable
dry run alone cannot check another host's latest revision.

For this fixture, envelope v1 carries the portable `document` plus the
host-authored `program` (a compose template), completion `cursor`, original
`prescription`, `feedback` inputs and proposal, `accepted` overlay, `missed`
visits, host `revision` and finish `receipts`. The program uses the
[adaptive path](adr/ADR-0012-feedback-driven-volume.md) with a host cursor.
It does not manufacture a released program instance. Completed sets feed
feedback preparation. The accepted lane states already incorporate those
sets, so this fixture supplies no additional progression history. The
tracking template carries the planned sets while the original prescription
retains the programming context needed by `evaluateProgram`.

The reader targets this specific offline checkpoint and starts with an empty
destination. Its assertions exercise compatibility and conflicts, not a full
validator for untrusted files. The synchronous in-memory store models one
authoritative writer. A finish request contains only the workout ID and
expected revision. The ID doubles as its receipt key because the store
supplies all actuals and the completion time.

## Restore and finish safely

1. Bound and validate incoming data before use. Reject an unsupported envelope
   or nested schema. Keep the source intact for a compatible reader or explicit
   migration. Resolve the exact catalog and policy versions locally. If one is
   missing, stop and acquire that version before resuming. Substituting current
   defaults can silently change the next prescription.
2. Resume the accepted snapshot with the same workout and set identities.
   Finish once and commit completion, accepted lane changes, cursor, active
   workout removal and finish receipt together, conditional on the expected
   host revision. A production store must enforce this check atomically across
   writers. A tracking revision protects one workout only.
3. After a lost acknowledgement, look up the original operation and return
   its receipt for an identical retry. Reject reuse with different inputs.
   On a stale write, reload the winning revision. Recompute still-applicable
   intent or ask the athlete to resolve divergent edits. Never overwrite a
   newer snapshot or combine two evaluations of the same completion.
4. Compare the next prescription **and explanations** using equal accepted
   inputs, including history, as-of time, constraints, policy versions and
   evidence. Changing the cutoff alone can change recovery and expiry.

## Product responsibilities

These integrations are optional. The host controls disclosure, retention and
all external effects. The Zig projections below are independent of the npm
example.

| Host responsibility | Engine boundary |
| --- | --- |
| Accounts and authentication | Map an authorized account to `hostScopeKey` and athlete ID. Enforce access before reading or writing. Keep account data, tokens and keys outside training documents. |
| Cloud sync | Transport and protect the versioned bytes, scope writes and resolve conflicts using revisions and receipts. Caudex supplies deterministic proposals. |
| Billing | Check entitlements in the host. No payment, subscription or customer record enters planning. |
| Notifications | Schedule delivery from an accepted occurrence or [timer](contracts/workout-logger.md) transition. Persist timer state and deduplicate `completed_now` before notifying. |
| Wearable connectors | Normalize timestamps and units. Supply [activity reports](contracts/external-activity.md) with source, report ID, revision, `activity_id` and any tracked `workout_id` link. Inspect projection decisions to avoid counting work twice. |
| Health connectors | Obtain consent and map supported measurements to [observation reports](contracts/observations.md) with subject, time, revision, validity and confidence. Show conflicts and unknowns. |
| Social sharing | Project only user-selected completed exercises, actual metrics and units. Keep private notes, identity mappings and the full snapshot out of shared summaries. |
| Media delivery | Join [manifest resources](contracts/exercise-content.md) by exercise ID, kind and locale. Resolve `resourceId` and version, check rights, cache and display attribution. |
| Analytics UI | Supply accepted history, exercise and explicit window to [analytics](contracts/analytics.md). Render rows, summary and record source IDs. Recompute after corrections. |
