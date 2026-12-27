# Implementation and invariants

[Overview](README.md) · [Capability matrix](capabilities.md) · [Next work](roadmap.md)

## Public boundary

The two completed slices changed the browser host, tests and documentation.
**No new public engine or package contract was introduced.** No Zig, C ABI,
WASM operation, npm export, schema, tracking version, SQLite migration or
production dependency changed in these slices. Existing capabilities sufficed.
The additive journal fields below are a host compatibility concern even though
the public SDK and backup envelope versions did not change.

Follow [ADR-0003](../../adr/ADR-0003-persistence-as-optional-adapter.md),
[ADR-0006](../../adr/ADR-0006-programming-and-active-tracking-sdk.md),
[ADR-0008](../../adr/ADR-0008-exercise-knowledge-architecture.md) and
[ADR-0012](../../adr/ADR-0012-feedback-driven-volume.md). The browser supplies
IDs, time, snapshots, policy inputs and user decisions. Deterministic transitions
and proposals belong to Caudex. Keep domain behavior reachable from the
[packaged facade](../../../packages/npm/workout-engine/src/index.ts). Do not
import private Zig or package internals into the PWA.

## Source map and data flow

Paths below are relative to [examples/browser](../../../examples/browser/).
The personal journal and developer sandbox have separate storage and flows.
When both contain similar controls, test the personal app at `#coach`.

| Source | Start here | Responsibility |
| --- | --- | --- |
| [athlete.js](../../../examples/browser/athlete.js) | mountAthlete, personal, session, startIndependent | Routes, selection, preview, start, reload and review |
| [training.js](../../../examples/browser/training.js) | startManual, applyChanges, edit, exerciseControls, finish | Tracking commands, measurement input, active edits and completion |
| [library.js](../../../examples/browser/library.js) | libraryIndex, matches, referenced, validateLibrary | Discovery, custom identities, preferences and retirement |
| [equipment.js](../../../examples/browser/equipment.js) | requirements, configureMethod, progression | Equipment namespaces, increments and standalone suggestions |
| [templates.js](../../../examples/browser/templates.js) | addToTemplate, templates, validateTemplates | Revisioned public template documents and editor |
| [views.js](../../../examples/browser/views.js) | historyPage, summary, progress | Historical names, targets, actuals, notes and charts |
| [volume-coach.js](../../../examples/browser/volume-coach.js) | chestCatalog, volumeEvidence, history, reviewVolume | Adaptation inputs and conversion to the adaptive wire format |
| [store.js](../../../examples/browser/store.js) | openStore, commit, decodeBackup | Staging, optimistic concurrency, migration and recovery |

### Independent and prescribed sessions

- A tracker-only athlete has `config.program === "manual"` and no planning
  instance. A programmed athlete can also start an independent session.
  A new independent start clears an unaccepted preview. It must never inherit
  its occurrence or silently resolve a pending review.
- Empty and repeat starts use `startWorkout` and tracking commands. Repeats
  allocate new workout, membership and set IDs. Actuals become editable targets
  where present, otherwise existing targets carry over. No set starts completed.
  `repeatedFrom` identifies the source completion. Templates use
  `engine.workflows.startTemplate`. Recommendations use `startProgramWorkout`.
- Tracking IDs identify occurrences within a workout. Exercise IDs identify
  the movement across workouts. Never key a set by display name or list index.
  Edits use revisions and command metadata. Batches of 16 bound intermediate
  snapshots. Only the final snapshot is staged for the journal write.
- Original prescription, edited targets and actual metrics are distinct.
  A swap after logging splits remaining open work into a new membership.
  Recorded sets retain their original exercise. Preserve skipped, partial and
  failed statuses. Active amendments are distinct from historical corrections.
- Finish retains `tracked` for provenance and detail and `completion` for the
  canonical history projection. See [workflow conversion](../../tracking/workflows-and-templates.md).
  Independent work goes directly to `entries` with `manual: true`. This flag
  describes scheduling, not origin. A standalone load suggestion can still
  have recommendation provenance. Programmed work goes through `pending`
  before review. Evaluation errors must not destroy recorded work. Progression
  acceptance and occurrence advancement are separate decisions.

### How actual work affects programming

[ADR-0007](../../adr/ADR-0007-program-strategies-and-exercise-progression.md)
separates program position from progression state. In `athlete.js`,
`trainingHistory` walks the latest 32 completed sessions and returns them in
chronological order. Composition sees actual history. For load progression,
the newest resolved program prescription cuts off that lift and older work,
including declined adjustments. More recent independent work remains eligible.
This prevents double application of accepted state. The cutoff is by exercise
ID, a constraint to revisit before supporting multiple lanes for the same lift.

`forEvaluation` converts a copy of kg loads to lb for the example programs.
Recorded units remain intact. A protocol rejection with history can trigger a
retry without history and a visible fallback warning. This is a compatibility
fallback, not evidence that all sets informed the target.

The chest example derives eligible exposure from `calculateVolume`, including
manual and substituted exercises with chest attribution. Preserve original
scheduled credit separately from performed work. Warm-ups or skips alone do
not create unprescribed exposures. `reviewVolume` uses the last 32 eligible
exposures in the current cycle with stable sequence numbers. Preserve the
legacy evidence cutoff for decisions lacking `evidenceVersion`. Inserting older
manual work before an accepted decision can shift its watermark. If one ID
has two muscle definitions, `history` assigns a request-local key to conflicting
definitions because the adaptive wire request has one catalog. Never persist
those temporary keys as exercise identities.

### Catalog, selection and templates

- Index [package records and projections](../../../packages/exercise-catalog/src/index.ts)
  once, then combine with authored program lifts and the athlete's custom
  records. Search terms include aliases and common abbreviations. Results
  render 32 at a time, active pickers show up to 60 and explicit engine ranking
  considers up to 2,047 candidates plus the substitution source. Search is
  local. `rankExercises` and `findSubstitutes` own equipment-aware ranking.
- Custom IDs are `custom:` plus a UUID. Snapshot effective definitions into
  `training.extras` and retain them on finished entries. Saved names and muscle
  assignments govern historical display and credit. Referenced custom lifts
  allow text changes but lock muscle, modality, movement and equipment.
  Archive hides a lift from new selection. Restore keeps its ID. Permanent
  deletion requires an archived, unreferenced lift and confirmation.
  Legacy entries can lack snapshots. Never infer a past rename from today's name.
- `preferences` maps IDs to preferred or excluded. Explicit exclusions block
  new selections. A required excluded lift blocks generation and explains why.
  Fly-specific program restrictions still apply. Equipment availability guides
  suggestions but does not prohibit logging actual work.
- `inventory.available` uses short equipment IDs. Map package namespaces at
  the boundary and honor curated required equipment. Bodyweight is always
  available. `inventory.increments` stores amount and unit per loadable item.
  Apply steps to rounding and double progression with unit conversion.
  Standalone suggestions use the latest matching session with eligible
  working sets and do not enroll an athlete or alter a scheduled lane.
- `templates` contains public v1 workout template documents. The editor allows
  128 exercises and 256 total sets, with uniform working targets per exercise.
  Each start creates fresh IDs and preserves source revision. Archived or
  excluded references block new starts without deleting template contents.

## Persistence and recovery

The existing personal IndexedDB database is `caudex-journal-v1`, version 2,
store `athletes`. Its name and schema predate these changes. The legacy
split-database migration copies referenced active workouts without erasing
the source. The browser stages active snapshot writes across async calls.
`save` commits the athlete, tracking snapshot, pending decisions and cursor
together. Check both the workout revision and the athlete revision/write stamp.
Restore assigns a fresh stamp to invalidate stale tabs. On failure reload the
persisted athlete rather than showing a staged mutation as committed.

The host backup remains `caudex-training` version 1, one athlete, SHA-256
checksum, 128 MiB import limit. It is unencrypted. The checksum detects damage,
not trustworthiness. Validate before confirming replacement, including active
workout scope, tracked/completion correspondence, custom references, templates
and inventory. New collections are optional on old records. Preserve old
completion-only entries. Do not assume older clients understand new backups.
This is distinct from engine portable documents and sandbox scenarios.
Offline shell caching cannot recover an evicted journal.

## Verification record

At the implementation handoff on 2026-12-27, `zig build check`,
`zig build test-npm-examples`, `git diff --check` and
`node tests/e2e/run.mjs extended` passed. The final extended run had **204
passing tests** across desktop and mobile Chromium and WebKit. These are
local packaged-artifact results, not evidence of a production rollout,
physical-device usability or exhaustive accessibility testing. The recorded
environment used Zig 0.16.0 and Node 23.2.0. Follow current
[browser setup](../../development/browser-e2e.md) for new runs.

From the repository root, run builds sequentially because outputs are shared.

```sh
node tests/e2e/run.mjs local training.spec.mjs library.spec.mjs equipment.spec.mjs templates.spec.mjs
node tests/e2e/run.mjs local athlete-storage.spec.mjs athlete.spec.mjs offline.spec.mjs
zig build test-npm-examples
node tests/e2e/run.mjs extended
zig build check
```

See [Playwright specs](../../../tests/e2e/specs/) for reload, offline repeat,
prescription deviation, archive/rename/restore, template lineage, custom load
steps, preference conflicts and concurrent writes. The
[packed example test](../../../tests/npm_examples_test.mjs) checks volume
credit, removed prescriptions, legacy evidence and conflicting muscle roles.
Use `zig build check-release` when qualifying public artifacts for release.
