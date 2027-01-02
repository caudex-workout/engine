# Changelog

## Unreleased

- Added [experimental hypertrophy dose scoring](docs/research/hypertrophy-v1.md)
  through Zig and [adaptive v1](docs/contracts/adaptive-volume.md#experimental-dose-scoring)
  for C, WASM and npm. Zig also exposes credit provenance.
  Exhaustive switches over composer bindings
  must handle `marginal_utility`. Existing budgets keep their default ranking.
  Volume replay now rejects repeated contributing set IDs within a workout
  phase and estimation rejects duplicate muscle rows. Deduplicate inputs
  as described in the [volume contract](docs/contracts/muscle-volume.md).

- Added [visit load planning](docs/contracts/adaptive-volume.md#visit-load-planning)
  through Zig and adaptive v1 `plan_loads` for C, WASM and initialized npm
  consumers. The reference PWA now keeps setup and load decisions with new
  prescriptions. Existing workouts and manual actuals retain their values.

- Added `resolveTrainingContext` to the v1 executor and initialized npm
  engine. The guided PWA and Lab use the same Zig rules as recommendations.
  The resolver now rejects later exclusions of exercises required by
  the profile. When migrating from the synchronous helper, use
  [explicit readiness clears](docs/athlete-profiles-and-training-context.md#query-contract-and-migration)
  in place of empty arrays.

- Added checked program restore and advancement through the
  [v1 executor](docs/contracts/operation-index.md) and initialized npm engine.
  Authored and library visits can be skipped without composing a workout.
  Existing structural runs retain their original counters. In the reference
  PWA, choose **Restart at visit 1** to change a running recipe’s equipment
  kit. Existing history stays available.

- New reference PWA plans and rotation receipts record the
  [planner model and version](docs/contracts/planner-identity.md).
  Existing backups remain readable without converting counters or cursors.

- CLI v1 JSON history detail now includes set IDs, statuses and exact actual
  metrics under each membership. Program previews return JSON for every
  completion outcome. Human output and exit codes are unchanged. Check each
  [batch result](apps/caudex-cli/README.md#shell-scripting-json-and-exit-codes).
  The [C](examples/c/README.md) and [Zig](docs/zig-package.md) examples now
  use the staged consumer bundles.

- Use the synchronous npm `meters(value)` helper for distance targets.
  Existing measurement objects remain valid. Browser suggestions now use
  UTF-8 ID order within match groups before the candidate limit. Display
  order, progression rules, wire formats and ABI signatures are unchanged.

- Request structured [programming diagnostics](docs/contracts/operation-index.md#diagnose-a-rejected-request)
  with the optional v1 envelope flag `diagnostics`. Existing raw calls retain
  their status behavior. Upgrade npm and WASM together. Direct and persisted
  recommendations now share Zig validation. Handle composition errors via
  `invalid.code` and check all numeric inputs and outputs for safe integers.
  TypeScript narrows adaptive responses by operation.

- Discover all 28 executor operations and use the [offline index](docs/contracts/operation-index.md)
  with native and npm artifacts. Fix workflow schema references and export
  tracking and workflow schemas. TypeScript now checks command fields and
  original prescriptions. Callers using generic records should follow the
  [migration guide](docs/contracts/tracking-v1.md#typescript-migration).
  JSON, runtime aliases and ABI signatures are unchanged.

- Publish [portable transfer limits](docs/persistence/portable-data.md#transfer-capacity)
  in the C header and npm `portableTransferLimits`. Handle new ABI v2 status 8
  for oversized requests or payloads previously reported as invalid input.
  Status 6 remains a hard output limit. Only status 7 permits a buffer retry.

- Make CLI `set log` atomic with SQLite `quickLog` and `replayQuickLog`.
  Retry with the same explicit command ID and arguments to recover the first
  result, even after later edits. Older receipts retain conflict behavior.

- Fix silent loss of accepted program recommendations, progression states and
  program states in IndexedDB portable transfers. Schema 7 upgrades existing
  databases in place. Merge previews now report destination conflicts.
  [Recover earlier incomplete imports](docs/persistence/portable-data.md#recover-an-incomplete-indexeddb-import)
  from a retained source.

- Follow one [browser program](examples/browser/README.md#build-your-own-program)
  across Programs, Today and Upcoming. Order reusable workouts and rest days,
  choose linear or double progression and confirm missed visits. Changing
  equipment or time keeps your place and compatible targets. Existing journals
  retain their guided enrollment, template pins and visit history.

- Inspect guided, library and authored workouts under **Training → Upcoming**
  without advancing a program. **Training → History** retains existing links.
  [Progress](examples/browser/README.md#history-and-progress) adds dated
  exercise, volume, duration, frequency and adherence comparisons.

- Manage [named equipment collections](examples/browser/README.md#exercises-templates-and-equipment)
  in the browser. Copy a setup between athletes, set load limits and switch
  environments for one workout while retaining progression and history.

- Clarify browser enrollment, switch local athletes from the training
  header and preserve active set drafts. Configure progression by lift
  and edit library rotation loads and increments in pounds or kilograms.

- Add [browser history management](examples/browser/README.md#history-and-progress)
  for previous sessions, workout edits and confirmed deletion. Reconcile
  dependent targets and volume while preserving resolved turns and later
  results. Settings can restore the journal before the last history change.

- Track elapsed and active workout time across pauses, reloads and completion.
  New tracking snapshots include an optional [timing checkpoint](docs/contracts/tracking-v1.md#workout-time).
  Upgrade strict readers before exchanging these snapshots. SQLite migration
  015 leaves prior totals unknown. Browser set timers and duration fields
  support fractional seconds and manual corrections.

- Clarify [browser workout completion](examples/browser/README.md#finishing-a-guided-session).
  Scheduled, extra and missed sessions have distinct effects. Guided chest
  volume reviews use comparable bench evaluations. Library programs resume
  across changes to equipment and the session time limit.

- Accept alternative complete equipment setups and descriptive modalities in
  [exercise knowledge](docs/catalog/exercise-knowledge.md). Selection favors
  primary over secondary involvement. Catalog projections resolve duplicate
  source muscles in favor of primary. Custom browser exercises now retain
  multiple setups, classifications, recording dimensions and secondary
  muscles. Training backups export as v2 and still read v1. Upgrade readers
  before sending the new fields to strict consumers.

- Add optional activity timing and utilization diagnostics to session
  composition. Guided previews price complementary work against today's
  budget. New browser rotations opt into library v2 timing. V1 remains
  available for existing rotations and callers. See
  [session composition](docs/session-composition.md).

- Reject inconsistent tracking receipts, invalid program transitions,
  future workout evidence and incompatible exercise selections. Preserve
  held loads and repetition targets and handle full-precision RPE and RIR.
  Correct volume interval comparisons, duplicate workout handling and
  recovery attribution for anonymous sets. Adaptive volume contributions
  gain an optional `anonymous_set_index`. See the
  [correctness ledger](docs/development/engine-correctness.md) for replay
  and compatibility details.

- Expose the existing Zig plateau policy through npm `reviewPlateaus` and
  the additive adaptive v1 operations `plateau_rows` and `plateau_review`.
  Progress shows comparable sessions and advisory options. The developer
  laboratory supports replaying the underlying evidence.

- Browse first-party rotations in the PWA, preview workouts with local
  equipment and history, and review progression separately from advancement.
  Guided plans explain changes and let athletes edit targets before starting.
  Mixed loads or added exercises no longer discard unrelated progression.

- Upgrade the personal browser journal to schema 3 with atomic integrity
  checks, visible save failures, isolation of damaged records and undo for
  backup replacement. Existing version 1 training backups remain supported.
  Verify cached runtime assets on resume and repair them on reconnect.

- Duplicate browser workout templates or create them from finished sessions.
  Filter history and correct recorded sets with an explicit rollback of
  affected programming decisions. Progress now shows exercise logs, engine
  strength estimates, trends and muscle volume credits.

- Add a searchable exercise library, custom exercises, reusable templates,
  equipment settings and engine-ranked alternatives to the browser app.
  New journal entries retain exercise definitions across later edits.

- Add independent workout tracking and repeat-from-history to the browser
  app. Edit targets, record timed and distance efforts, and change prescribed
  workouts while retaining the original plan. Manual work informs future
  recommendations without advancing the program.

- Update bundled SQLite from 3.49.1 to 3.55.0. Existing migrations are unchanged.

- Protect existing CLI preferences from replacement after a failed read.
  Only a missing configuration file now selects defaults.

- Add an [offline host handoff](docs/host-handoff.md) that resumes a tracked
  workout in a fresh process and verifies progression, retry handling and
  the next prescription with its explanations.

- Add optional [exercise content manifests](docs/contracts/exercise-content.md)
  to the Zig and npm catalogs. Hosts can resolve localized resources without
  changing programming snapshots or the pinned catalog.

- Add [Zig workout logging utilities](docs/contracts/workout-logger.md) for
  rest timers, countdowns, stopwatches, set copying, unit conversion and
  scoped catalog and history queries. The portable example covers template
  selection through completion, plate loading and personal records.

- Add [native progression and ranking policies](docs/contracts/programming-extensions.md),
  portable ranker discovery and exact selection, and replay provenance.
  Existing requests retain their defaults. Exhaustive Zig error switches
  should handle the new ranker resolution and output errors.

- Add a [policy backtest runner](docs/development/backtesting.md) for recorded
  and seeded histories, with resumable comparisons outside the shipped engine.

- Add [session scenarios](docs/contracts/session-scenarios.md) and optional
  load inventories to adaptive composition. Exhaustive operation and result
  switches must handle `compare` and `comparison`.

- Add opt-in [decision traces](docs/contracts/decision-traces.md) to Zig and
  the adaptive JSON workflow. Follow targets, exclusions, prescriptions,
  recovery, host overrides and constrained volume without changing results.

- Add [programming bounds](docs/contracts/programming-bounds.md) to Zig and
  the portable adaptive workflow. Check final prescriptions and grouped work,
  reject inconsistent planning credit and adaptive overlays, and hold progression
  on suspect actuals. See the contract for new exhaustive switch cases.

- Add optional Zig [body and readiness observations](docs/contracts/observations.md)
  with as-of bodyweight, correction history and confidence-aware recovery.

- Add optional Zig [external activity](docs/contracts/external-activity.md) for
  conditioning history, scheduling and systemic readiness. Exhaustive matches
  must handle the new external activity factor and invalid activity error.

- Compile [declarative program documents](docs/contracts/declarative-programs.md)
  into shared planning inputs. Add `prepareProgram` to C/WASM and npm.
  Existing fixed-session documents and saved instances need no migration.

- Add eleven [versioned program presets](docs/contracts/program-library.md)
  with equipment and time modifiers, example inputs and replayable snapshots
  for Zig, C/WASM and npm. Existing requests need no migration.

- Add [multiple training goals](docs/contracts/goals.md) to athlete context
  and adaptive composition in Zig, C/WASM and npm. Goal-managed prescriptions
  are opt-in. Existing snapshots need no migration.

- Add optional [exercise preference review](docs/contracts/preferences.md) to Zig,
  C/WASM dispatch and npm. Accepted preferences can influence soft ranking.
  Existing requests and persisted state require no migration.

- Add Zig [programs.plateaus](docs/contracts/plateaus.md) v1 for local and
  systemic findings, ranked alternatives and follow-up after host acceptance.
  Existing programming policies and wire formats are unchanged.

- Add Zig `history.analytics` queries for exercise records, block comparisons,
  program adherence and versioned strength, volume and readiness history.
  Existing history helpers and wire formats are unchanged.

- Replace the loose athlete/session settings contract with first-class athlete
  profiles, reusable training locations, session-scoped training context,
  deterministic resolution/provenance, and profile persistence/portable state.
  This is an intentional canonical and TypeScript request-shape change:
  `athlete` becomes `athleteProfile`, and `session` becomes `trainingContext`.

All notable changes to Caudex Workout Engine will be documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and releases use [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Add [optional Zig conditioning](docs/contracts/workflows-v1.md#conditioning-in-zig)
  to program roles and timed sessions. Existing template and tracking formats
  carry phase targets and actuals. The four reserved `caudex.conditioning.*`
  kinds bypass automatic strength stress. Measured work is opt-in.

- Add [finite equipment inventories](docs/contracts/exercise-policy.md#finite-equipment-in-zig)
  for Zig prescriptions, evaluation and warmups. Equipped sessions use the
  new `caudex.fixed-session.equipped` strategy. Existing methods and saved
  states retain their versions. Exhaustive Zig switches over
  `double_progression.RecommendationDecision` must handle `.equipment_held`.

- Add [ordered session execution](docs/contracts/workflows-v1.md#ordered-execution-in-zig)
  to the Zig composer and workflows. Generate movement ramps, schedule
  grouped sets with overlapping recovery, check duration and credit, and
  map steps to host-owned tracking IDs. Existing wire formats are unchanged.

- Extend active workouts with pause, resume, abandonment, substitutions,
  set duplication and revision, grouped and segmented efforts, and notes.
  The original prescription survives edits and replay. Zig tracking contract
  7 adds command and status tags. Tracking JSON v1 retains existing documents.
  SQLite migration 014 stores lifecycle details. Upgrade readers before
  writing the new statuses. See [tracking v1](docs/contracts/tracking-v1.md).

- Add Zig `programs.schedule` continuations for missed, moved, shortened and
  extra sessions. Preserve occurrence identity across dates, recompose with
  temporary availability and check history before accepting advancement.

- Add [mesocycle policies](docs/programs.md#phases-and-deloads) to the Zig
  planner with explicit volume and lane targets, revision-checked deload
  proposals and optional adaptive composition phase provenance. Exhaustive
  phase switches now need specialization, maintenance, transition and recovery.

- Add [exercise capability estimates](docs/contracts/capability.md) to Zig and
  the adaptive v1 protocol. Exhaustive consumers must handle the new
  `estimate` operation and `capability` result. No stored state changes.

- [Mixed exercise policies](docs/contracts/exercise-policy.md) for programmed
  sessions, including assistance, timed holds, percentage work, effort targets
  and structured techniques. Existing state needs no migration. Zig exhaustive
  switches on progression methods and proposals need a new `.policy` arm.

- Feedback-driven hypertrophy volume and fixed-volume control policies.
  The additive Zig modules and ABI v2 `adaptVolume` operation support
  accounting, recovery, explicit host decisions and budgeted composition.
  See the [v1 contract](docs/contracts/adaptive-volume.md) for portable
  snapshots and examples. Existing program state requires no migration.

- Optional, replayable exercise-knowledge snapshots with normalized movement,
  multi-equipment, laterality, tracking, progression-capability, restriction,
  provenance, family, variant, substitute, and distinct progression-state
  relationship semantics across Zig, canonical JSON, npm, and the CLI.
- A versioned Caudex-curated enrichment layer for the optional first-party
  exercise catalog, with deterministic validation, coverage diagnostics, rich
  search/filtering, relationship discovery, and engine projection APIs.

### Changed

- Equipment and movement filtering now prefer structured exercise knowledge,
  and fixed-session progression assignment rejects explicitly incompatible
  duration-only or otherwise non-load-and-repetition exercises while leaving
  partial/minimal custom catalogs backward compatible.

## [0.1.0] - 2026-08-08

### Added

- Versioned canonical active-workout tracking protocol with bounded atomic
  batches, standalone snapshots, replay receipts, deterministic fixtures, and
  structured results.
- Pure recommendation/template-to-tracking workflows, immutable prescription
  provenance, completed-workout evaluation conversion, explicit methodology
  state acceptance proposals, and structured modification reporting.
- Minimal versioned workout-template model, canonical JSON schema, optional
  persistence capability, and deterministic template fixture.
- Initial stateless Zig workout engine, C ABI, and npm/WebAssembly package.
- Direct Zig source package, public module guide, and custom-methodology
  consumer.
- Native C static/shared release matrix with checksums, build metadata, size
  reports, and artifact-first link tests.
- Double-progression and RPE top-set/backoff recommendation support in the
  official npm/WebAssembly runtime.

### Changed

- C and WebAssembly ABI version 2 uses caller-owned output with exact required
  size reporting; the pre-release v1 `caudex_buffer` disposal API was removed.
- Recommendation and evaluation now use one versioned, explicitly
  discriminated C/WASM execution envelope.
- Canonical tracking snapshots now carry their explicit catalog projection and
  single-command results carry the resulting replay-bearing snapshot.
- Recommendation/template instantiation and tracked-workout completion
  conversion are available through Zig, C, WASM, and npm workflow operations.
- The npm package provides an injected/default clock and secure-ID workflow
  facade with active-workout reload, revision-aware optional persistence,
  idempotent low-level retries, and explicit methodology-state acceptance.
- Persistence contract v2 and IndexedDB schema v2 add transactional
  revision-aware active workouts, workout templates, and workflow recovery
  records.
- SQLite schema v8 adds immutable tracking provenance and prescriptions,
  revision-aware workout templates, and workflow recovery records. Databases at
  supported schema versions migrate forward automatically; newer schemas remain
  rejected.
- The npm workflow facade can assemble recommendation/evaluation requests from
  optional persistence capabilities and journal resumable recommendation-start
  and workout-completion workflows with explicit idempotency keys.
- Public methodology discovery now lists/describes compiled methodologies,
  reports operation capabilities and UI-neutral field metadata, and validates
  configuration/state through the same Zig registry across C, WASM, and npm.
- Added the optional `caudex_exercise_catalog` Zig module and
  `@caudex-workout/exercise-catalog` npm package, generated offline from pinned
  free-exercise-db commit `b0eed061e1c832b3ed815fbaa4b45b3cdc14df49`.
  The 873-record textual artifact excludes all upstream image data.
