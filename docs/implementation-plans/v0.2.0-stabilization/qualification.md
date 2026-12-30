# Sole-tracker qualification · W15

**Decision for 30 December 2026 — supervised field trial only.** A person can
plan, train, correct and recover a local journal across sessions. Keep an
independent log during the trial. An untested phone storage boundary or
unrecoverable workout would cost a person weeks of evidence. No physical
phone, live deployment or signed v0.2.0 release is certified by this review.

## What can still interrupt a training week

- **Confirmed in scope** — the matrix gives local evidence for all 46
  mechanisms. Three needed W15 fixes (DF09, DF15, DF30). No outstanding
  reproducible journal-loss case was found in the exercised paths.
- **Partial from a user's perspective** — DF04 permits additions in a guided
  preview. Library and pinned program visits accept extras once started.
  DF27 matches an inventory to the library's finite kit recipes. If no recipe
  fits, the person needs a different program or a template. These are limits
  of the current contracts. DF02 still needs real elapsed-time comparisons.
- **Platform-dependent** — DF12, DF17 and DF44 report available capabilities.
  Failure to stay awake, deliver an alert while suspended or retain site
  storage may still interrupt use. No evidence here guarantees any of them.
- **Recovery boundary** — losing the profile also loses local undo. A backup
  kept elsewhere is the only independent recovery path tested. Changes since
  export could be lost. Do a recovery drill before relying on this workflow.
- **Deferred** — calendar scheduling, richer charts and cross-device merging
  did not block the single-device journeys. These are separate requests if
  pursued. See the field gate for users whose requirements differ.

## Traceability matrix

Read against [both frozen rounds and W01–W14](dogfooding.md#immutable-intake).
The four sections partition the 46 IDs. Each row tests the original concern
against the mechanism, the choice visible to the user, a regression and a
limit. “Resolved” means supported in the packaged app within that limit.
Clarity is a review of the interaction and wording. Whether a new lifter
understands it unaided remains a field question. Paths below refer to
[app sources](../../../examples/browser/) and [specs](../../../tests/e2e/specs/)
with the `.spec.mjs` suffix omitted.

- [Athletes, exercises, equipment and settings](qualification-configuration.md)
- [Active workout, time and feedback](qualification-active.md)
- [Completion, history, storage and developer tools](qualification-integrity.md)
- [Prescription, authoring and inspection](#prescription-authoring-and-inspection)

### Prescription, authoring and inspection

| ID | Acceptance and decision | Implementation and user explanation | Packaged regression | Residual limit |
| --- | --- | --- | --- | --- |
| DF02 | Resolved for composition. Fit complementary work without padding completed roles or overrunning the budget. | W02 `e98c995`, `src/duration.zig`, `src/session_composer.zig`, `volume-coach.js`. Price setup, work, rests and transitions. Show estimate, budget and limiting reason. | `athlete` “guided … uses today's budget” checks 21/34/44 min at 45, unchanged work at 60, reduced readiness, exclusions and untouched lanes. “longer rest” protects required work. | Six chest sets can finish early. Validate estimates against wall time and gym queues in the field. |
| DF04 | Resolved for guided proposals. Add, edit, remove or cancel before accepting. | W04 `022c3c7`, `customization.js` and `picker.js`. Editable rows sit beside the original recommendation. Accept & start commits once. | `customization` checks retained edits and original plan across reload, substitution, quota rejection and retry. | Authored and library previews preserve their required structure. Edit a source and repin, or customize during training. |
| DF21 | Resolved where evidence permits. Never inherit a displaced lift’s prescription. | W04 `targets.js`, `training.js`. Compose one independent slot through `composeSession`. Explain unavailable targets, offer starter targets or Apply suggested targets. | `customization` timed preview, `training` partial swap, `authored` tracker v1 and `tests/browser_targets.mjs` check independent metrics, overrides, remaining time and no false program credit. | Compatible history needed for load or assistance. Distance stays manual. The host estimates reserved minutes. |
| DF32 | Resolved. Append inside a populated template, retain existing targets and isolate started copies. | W12 `4b9689b`, `templates.js` uses the shared Add exercise picker, cancel and revisioned saves. | `templates` “template pickers cancel, append and swap” and `authored` “repeating a mixed template” check active copies and later use. | A swap retains targets for review. Saved programs require explicit revision adoption. |
| DF34 | Resolved. Inspect the next real role and conditional successors without moving the schedule. | W13 `18b0de0`, `athlete.js`, `rotations.js`. Training → Upcoming distinguishes saved, pending and projected work. Resolve on a copied cursor. | `mobile-workout` “Training projects guided turns”, `training` library switching and `authored` tracker v1 check holds, role order, offline inspection and unchanged journal. | Up to six guided turns or four rotation visits. No promised date, readiness or future increase. |
| DF35 | Resolved. Show trends from reconciled actuals with units and readable values. | W13 `progress.js`, `plateaus.js`. Labeled bars, plan markers, range controls and engine muscle credits distinguish work from adherence. | `history` older manual edit replaces 150 lb with 100, leaves later 125, changes range and kg view. `equipment` checks secondary credits. `training` checks plateau evidence. | Exercise trends use up to 12 first qualifying sets per measure. Heaviest set is separate. Missing data is absent. |
| DF37 | Resolved. Follow multiple templates with stable revisions and independent adaptive positions. | W12 `program-editor.js`, `authored.js`, `rotations.js`. Save ordered pins, choose fixed or adaptive where supported, explicitly complete a visit or keep it extra. | `authored` tracker v1, mixed template, loaded adaptive, deletion, tampered pins and restored rotation tests check actual proposals, cursor, lane isolation and replay. | 16 positions, 12 rounds. Changing the definition starts a new run. Timed or varied work can remain fixed. |

## Integrated evidence

The runners install four local archives into an isolated consumer, bundle the
site and serve verified bytes under `/engine/`. These journeys use the training
UI for writes. IndexedDB reads independently check saved inputs, outputs,
receipts and history. Smoke compares the fetched WASM digest. The [runner
guide](../../development/browser-e2e.md) describes the profile boundaries.

- **Tracker v1** in `authored` starts Rae on 1 December UTC. Build a cable
  and flat-bench fly, Studio and its benchless copy Annex, then pin Lower
  and Upper. Reject one minute, start at 45, edit the source from 8 to 15
  and reopen offline at 8. Pause across reload, add three suggested
  30-second planks and keep the extra visit. Two days later complete Lower
  for a proposed 9. On day five Annex cannot start Upper. Studio restores
  the pinned 20 lb × 10 prescription. Compare custom facts in the receipt.
  Check 9, abandon that previewed workout, correct the earlier 8 to 6,
  preserve Upper actuals and inspect Upcoming and Progress. Export, start at
  8 and pause. Restore, reload, undo, reload and finish the displaced visit.
  Both comparisons cover the entire athlete row except the fresh concurrency
  stamp and revision. This includes logs, custom definitions, pins, gear,
  corrected entries, timing, active tracking and progression decisions.
- **Shared phone v1** exercises two live journals at 360 × 740. Follow a
  2.5 kg step into the public recommendation request, copy equipment into
  an lb journal, switch drafts offline, delete the guest, compare the full
  survivor and finish once. **Compact phone v1** at 375 × 667 combines a
  cancelled swap, set removal, rest, a timed plank and offline correction.
  Expect 37 measured seconds, 160 active seconds and 220 elapsed.
- **History** replaces a missed session after changing guided programs.
  Check the former instance, next engine request and A → B advance.
  **Adaptive, manual and portable journeys** separately exercise correction
  reversal, independent template reuse and clean-profile offline recovery.
  **Offline** rejects mixed shell/WASM versions before a compatible update.
  Storage tests interrupt transactions and race tabs. A simulated outage
  cannot establish durability under OS eviction.

## Architecture review and follow-up

Keep the original prescription immutable. The editable preview, tracking
snapshot, completion and accepted successor answer different questions.
The significant guard is whether one command can count twice. Inspection,
held visits, concurrent finishes, edited evidence and undo all need the
persisted checks above. Reconciliation invalidates dependent decisions
without automatically accepting replay. The selected athlete and temporary
equipment are context, never a rewrite of recorded exercise facts.

For a separate architecture audit, compare the following against a shared
corpus before moving any boundary.

1. Compare `targets.js` retained-set costing, `authored.js` estimates and
   `volume-coach.js` assumptions with Zig duration rounding, including partial
   swaps and measured durations. A reusable remaining-budget operation could
   prevent a host and the composer disagreeing near a minute boundary.
2. Compare the guided projection in `athlete.js`, visit preparation in
   `rotations.js` and historical replay in `corrections.js`. Consider a
   public projection and invalidation helper with explicit acceptance and
   occurrence identity. Preserve the different save points of guided and
   library review.
3. Audit exercise setup projection, methodology defaults, unit conversion
   and lane mapping across `equipment.js`, `targets.js` and `authored.js`.
   Keep catalog choices and display policy in the host. Inspect the Rollup
   cycle through views, collection UI and equipment before extracting shared
   policy. Keep browser transactions, permissions and clocks outside Zig.

## Field gate for the owner and volunteers

Use a stable HTTPS origin with a recorded build identity. The owner keeps a
private backup and a short parallel log for three weeks. Recruit at least one
Android Chrome and one iPhone Safari tester, with both installed and tab use,
one manual and one guided or authored routine, kg and lb. Aim for nine
sessions each, including at least two returns to the same role. Use disposable
athletes for destructive drills. Never share an unredacted export.

1. **Before training** record OS, browser, install mode, build, available
   storage and permission state. Wait for Offline ready. Export and restore
   into a spare profile. Check whether installed and tab storage are shared.
   Without coaching, ask each person to explain target versus actual, extra
   versus scheduled, miss versus backfill and what undo will replace.
2. **Week one** train normally with one hand. Count taps, scrolling, keyboard
   obstruction, mistaken presses and corrections. Try large text, reduced
   motion, VoiceOver or TalkBack. Compare predicted and actual work, rest,
   transitions and waiting separately. Note any need for another timer or log.
3. **Week two** travel with limited equipment, switch athletes during a draft,
   change units and correct an older set. At rest, background, lock, revoke
   permissions, try battery saver and force-close offline. Verify visible
   deadlines, notification count, actual dimming, release after finish,
   recovered sets and paused time. Record unsupported capabilities separately.
4. **Week three** use a disposable long journal and a second tab. Exercise
   low storage, an interrupted save, compatible update with an open workout,
   miss replacement, deletion and undo. Export before and after a change.
   Restore the older backup and undo it. Check every set, pending decision,
   current athlete, next role and targets against the later copy. Reopen
   offline and complete the next session. Test fresh-profile recovery too.

After each session record build, scenario, expected and observed next role
and load, actual sets, timer discrepancy, workaround and reproducible steps.
Stop on lost or duplicated work, leakage, wrong advancement, silent failure
or an unrecoverable backup. Preserve the affected profile, avoid further
writes, and reproduce on a copy. Reopen the relevant ID and rerun its journey
after a fix. Require zero unexplained discrepancies, independent recovery on
both platforms and ordinary sessions without an external workaround before
retiring the parallel log. Calendar planning, cross-device merge and richer
chart choices are separate enhancements. Anyone needing automatic sync or
guaranteed closed-app alerts still needs another solution.
