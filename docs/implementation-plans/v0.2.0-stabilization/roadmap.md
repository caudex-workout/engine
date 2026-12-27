# Remaining stabilization work

[Overview](README.md) · [Capability matrix](capabilities.md) · [Implementation](implementation.md)

This sequence is a recommendation. It records dependencies and decisions still
needed, without promising a release scope. Preserve the manual and catalog
regression suites throughout. Start with the repository and subtree
`AGENTS.md` files, then inspect the named callers and tests.

## 1. Correct a completed set

**Highest priority.** Finish a manual workout, open History and add a correction
note. The original weight, previous performance, charts and later training inputs
remain unchanged. This is a known functional gap. Editing a logged set before
finish already works. Do not route historical edits through the active editor.

### Establish the shared contract first

1. Read [CWE-133](../../tracking/history-and-corrections-cwe-133.md),
   [tracking v1](../../contracts/tracking-v1.md) and
   [native tests](../../../tests/zig/persistence/sqlite_tracking_test.zig).
   Compare `CorrectSetCommand` and `validateCorrection` in
   [tracking/root.zig](../../../tracking/root.zig) with `correctTrackedSet`
   in [adapters/sqlite.zig](../../../adapters/sqlite.zig).
   Validation returns a revision decision with the existing exercise slice.
   SQLite performs the replacement and reload. Exposing validation alone
   would report success without producing corrected metrics.
2. Specify a deterministic, persistence-independent result for a supplied
   completed workout and correction. Reuse validation and reconcile behavior
   with SQLite. Make revision and receipt ownership explicit. Keep durable
   deduplication, transaction boundaries and timestamps with the host.
   Check scope, membership, set, expected revision, command identity,
   completion time, metrics and allowed replacement statuses. Decide what to
   do with sides, segments and annotations before permitting edits to them.
3. Trace [tracking protocol](../../../tracking/protocol.zig),
   [WASM facade](../../../src/wasm_api.zig),
   [C facade](../../../src/c_api.zig) and
   [npm source](../../../packages/npm/workout-engine/src/). Choose an additive
   public operation or a versioned extension after reviewing compatibility.
   Update applicable declarations, schemas, fixtures, snapshots, contract
   docs and release metadata. Test direct Zig and the packed browser boundary.
   A new persistent database API is not a prerequisite.

### Integrate the journal after the operation is tested

Use a new entry with both `tracked` and `completion`. Reproject the corrected
record through the public completion path. Save the revision, audit information,
updated projection and stale-decision markers in one guarded write. Preserve
the immutable plan and previous values for audit. Resolve the effect on an
open preview or pending review explicitly. Keep old entries without sufficient
lineage readable and note-only until a safe migration is defined.

**Acceptance**

- Correct one set of a repeated exercise by membership and set ID. Reload
  offline and round-trip a backup. History, Last time, Progress and the next
  eligible history input agree. Original targets, units of unaffected metrics,
  other memberships and earlier prescription provenance are unchanged.
- Identical retries apply once. Changed payload reuse, stale tabs, invalid
  scope, missing IDs, invalid metrics and rejected statuses leave storage
  untouched. Test a failed write and reload. Check native and browser parity.
- Explain affected decisions to the athlete. A correction alone must not
  silently advance a cursor, rewrite accepted state or count old work twice.
  Test manual, templated, substituted, recommended and legacy records.

## 2. Define downstream reconciliation and analytics

Depends on a stable correction identity and revision from item 1. Decide
whether to invalidate only future inputs, offer explicit replay from a known
checkpoint, or both. Identify which saved requests include the original
catalog, method versions, effective context, feedback, acceptance choices
and time. If replay is underdetermined, surface that limitation and retain
the accepted state. Never manufacture missing historical policy inputs.

- Compare [analytics queries](../../contracts/analytics.md),
  [snapshots](../../contracts/analytics-snapshots.md),
  [occurrences](../../contracts/analytics-occurrences.md) and
  [plateau review](../../contracts/plateaus.md) with the packaged facade.
  Bind reusable missing calculations before claiming equivalent reports.
  Keep graph display, date selection and journal indexing in the host.
- Acceptance requires a correction before and after an accepted decision,
  declined progression, a missed occurrence, a manual session and a window
  crossing 32 exposures. Repeated recomputation must be stable. Show the
  difference between raw sets, credited volume and display-only strength
  estimates. Include timed and bodyweight history without inventing load.

## 3. Harden data portability and recovery

Can begin with read-only export now. Mutation and merge depend on correction
and receipt semantics. Inspect [portable](../../../portable/),
`exportPortable`, `validatePortableImport` and `store.js`. Inventory which
journal fields survive portable conversion. Preserve a separate full local
backup for host data. Define collision handling for athlete, exercise,
template, workout and command IDs before enabling merge.

**Acceptance** — Preview a dry run without writes. Explain omissions and
conflicts. Confirm destructive replacement. Test corrupt, oversized, duplicate,
older and newer documents, missing custom references, an active workout,
cancel, stale-tab failure and recovery. Verify a full backup restores custom
history, templates, preferences, inventory, pending review and cursor together.

## 4. Expand training and programming after the invariants are stable

These are separate deliverables. The first two can proceed independently of
historical replay where they only create new workouts.

| Work | Dependency and owner | Acceptance |
| --- | --- | --- |
| Template authoring and advanced logging | Public tracking and workflow documents, host editor | Save from history, edit heterogeneous targets and order, preserve group and side semantics on repeat, or explain unsupported fields before copying |
| Equipment and catalog refinement | Package metadata and host inventory | Multiple setups, multi-item custom requirements, clear unknown equipment, reversible overrides and unit-safe increments. Log actual work even when equipment is unavailable |
| Program configuration | Stable exercise and lane IDs, compiler and structural APIs | Author or select a program beyond the three presets, validate before activation, explain infeasible slots, preserve prior cycles and test two lanes for one exercise |
| Wider adaptation | Reliable corrected evidence, target policy and per-muscle attribution | Exercise multiple muscle targets with independent feedback and acceptance, verify warm-up, indirect and substituted credit through the public engine |
| Preference learning | Record voluntary versus forced opportunities | Preview reviewPreferences proposals, let athletes decline and preserve explicit exclusions |

## Known limits and investigation cases

The following are source-backed limits or risks to reproduce. They are not
claims that a particular deployed artifact failed a test.

- `equipment.js:progression` selects the latest matching workout before
  checking for qualifying loaded sets. A later skipped-only appearance can
  hide a previous eligible session. Decide whether to fall back and disclose
  the date. Test skipped, mixed-load and timed sessions.
- `templates.js` writes uniform working targets per exercise. Rich imported
  targets could be flattened by Save targets. Before expanding import,
  either preserve per-set variation or require an explicit conversion.
- `library.js` permits one primary muscle, movement and equipment item per
  custom exercise. Missing package metadata limits discovery. Authored lifts
  and similarly named package records have different IDs. Do not merge by
  text or assume progression transfers between them.
- `store.js` reads whole athlete rows and saves the entire athlete. Measure
  long histories, backup size, quota failures and search latency on real
  phones before choosing pagination or storage migration. Exercise keyboard
  navigation, screen readers, touch reach and offline updates on device.
- Legacy entries without saved definitions cannot prove the original name
  or classification. Decide how to mark fallback labels. Validate any
  migration against an old backup without altering its accepted decisions.

**Deferred by design** — Whole-workout deletion or replacement, automatic
rewriting of accepted methodology state, cloud sync, accounts, device
integrations and hosted backup have no implicit authorization or contract
here. Body observations, external activity and standalone schedule interventions
need separate scope and binding review. The browser roadmap does not require
moving IndexedDB, templates storage, UI policy or wall-clock access into Zig.
