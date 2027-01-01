# Host-to-library responsibility audit

31 December 2026 · Source snapshot `4499c78cea577cdfa6a22032f7ef06d74a6129f7` · Investigative review

## Decision

Prioritize **the boundaries where two hosts can give the same recorded work different training consequences**. Start with a stable link between a prescription and tracked work, checked application of accepted progression state, and read-only validation on restore. These have independent consumers or high recovery costs. Keep the PWA journal, enrollment model and coaching defaults out of the engine.

The clearest example is a lifter who replaces a prescribed movement and later adds the same lift back. The journal needs both the actual work and the original prescription. Matching by exercise name or ID alone can credit a new membership to an old progression lane. Today the PWA reconstructs that distinction at start, finish, history reuse and plateau review. A durable library contract would preserve the relationship through all four steps, while the host still decides whether to advance the visit or accept new targets.

| Order | Boundary | Recommendation |
| --- | --- | --- |
| First | A1–A4, R1–R2 | Preserve provenance, validate accepted inputs and separate invalid evidence from invalid requests. |
| First, independently | P1–P3, R4 | Check physical load feasibility, program continuity and atomic logging. These touch different contracts and can be evaluated separately. |
| Next | P4–P7, E1–E5, R3, R5–R6 | Make existing behavior reachable and compose it safely. Require explicit inputs for policy choices. |
| Hold | H1–H7 and deferred portions below | Keep product, platform and experimental choices local. Revisit only with evidence of a common contract. |

## Evidence and scope

This is a static audit of the repository after the four recorded rounds, including W22. The [frozen intake and remediation log](../implementation-plans/v0.2.0-stabilization/dogfooding.md) and [qualification matrix](../implementation-plans/v0.2.0-stabilization/qualification.md) explain the pressure behind the implementation. The latter still distinguishes local checks from installed-phone and release gates. This review neither reran those trials nor inferred external app behavior from them. In particular, older separate-schedule descriptions predate the single active program. See [browser coverage](../../examples/browser/coverage.md) for the distinction between athlete, demo and lab reachability.

The [earlier external developer audit](../external-consumer-dx-audit.md) concerned distribution at an older revision. The [ergonomics review](v0.2-library-ergonomics-review.md) records subsequent facade work. Neither establishes a current packaging failure. This report traces the remaining work in callers, including code written to resolve user complaints.

| Dogfooding signal | Where the remediation left responsibility |
| --- | --- |
| DF02, DF04, DF13, DF21 · time limits, changes and targets for added work | A1–A2 and P5–P6 cover feasibility and attribution. H7 covers copying values. |
| DF20, DF23, DF29–DF31 · feedback, advancement, missed or corrected work | A3–A4, P2–P3, E3 and R3 separate new evidence from accepted decisions. |
| DF27–DF28, DF38–DF40, DF42 · equipment, units and progression | P1, E5 and H4 distinguish physical constraints from inventory selection. |
| DF32, DF34–DF37, DF47, DF50–DF52 · templates, projections, charts and one active program | P4, P7, E2 and H1 distinguish program semantics from navigation and enrollment. |
| DF08, DF12, DF17, DF44–DF46, DF48 · timers, storage, debugging and recovery | R1–R2 and H2–H3, H6 separate compatibility checks from device capabilities. |

**Reading the findings.** Evidence paragraphs describe verified source behavior. Test references identify existing scenarios, not new test runs. Recommendations, possible failure modes, beneficiaries and costs are architectural judgments. No production defect, field incidence or demand from an unobserved host is inferred from duplication alone. High priority means investigate correctness or recovery before adding convenience APIs. Medium means a plausible reusable operation with a bounded contract. Hold means retain locally. Low, moderate and high migration costs reflect whether adoption changes only call sites, crosses a protocol boundary, or affects persisted meaning and replay.

Paths are relative to the repository at the snapshot above. Short browser filenames refer to [examples/browser](../../examples/browser/), `npm/` to [packages/npm/workout-engine/src](../../packages/npm/workout-engine/src/), `node/` to [examples/typescript-node](../../examples/typescript-node/), `cli/` to [apps/caudex-cli/src](../../apps/caudex-cli/src/) and `specs/` to [tests/e2e/specs](../../tests/e2e/specs/). Ranges identify the relevant functions even where line numbers later move.

| Consumer family examined | Role in the evidence |
| --- | --- |
| Personal and sandbox PWA, developer lab and demos, standalone IndexedDB sample | Full longitudinal client, isolated protocol examples and a simpler persistence control |
| CLI and TUI, SQLite and npm persistence clients | Durable commands, lookup, prompting, revisions and transaction semantics |
| TypeScript quickstart, recommendation/evaluation, custom program, mixed progression, adaptive, mapping and handoff examples, custom repository | Independent composition, state reuse, schema translation and restart paths |
| Zig logger, adaptive and mixed examples, external package consumer, C conformance caller | Native capabilities, caller storage, extensions and ABI obligations |
| Browser journeys, package smoke/conformance and backtest tooling | Evidence of expected use. Synthetic fixtures, replay assertions and experiment policies do not count as independent product requirements. |

The decision rule follows [ADR 2](../adr/ADR-0002-library-first-product-and-distribution.md), [ADR 3](../adr/ADR-0003-persistence-as-optional-adapter.md), [ADR 6](../adr/ADR-0006-programming-and-active-tracking-sdk.md) and [ADR 12](../adr/ADR-0012-feedback-driven-volume.md). Put invariant checks and training consequences in deterministic Zig. Put repeatable transformations of complete caller-supplied snapshots in workflows. Use language facades for construction, narrowing, ownership and transport. Adapters may commit proposals under an explicit persistence contract. Hosts supply identity, time, policy and consent. A helper that needs to understand the PWA's entire journal fails this test.

## A. What counts as training evidence

### A1 · High · Bridge adaptive prescriptions into tracking

**Evidence.** Guided customization starts through `startProgramWorkout` (`customization.js:126–157`). Rotations instead start an empty workout, expand lifts into commands and retain a separate membership/set map (`training.js:48–68,89–128`). The Node handoff builds a template and retains the prescription separately (`node/handoff-tracking.mjs:29–48`, `node/handoff.mjs:138–159`, [handoff contract](../host-handoff.md)). The npm start paths accept composition or program recommendation results (`npm/index.ts:1790–1852`). An adaptive session carries a plan and prescription in a different envelope (`src/adaptive_workflow.zig:66–77`).

**Extract a workflow, moderate cost.** Accept a validated adaptive session, explicit catalog, scope, IDs and times. Return a proposed tracking snapshot and stable correspondence from occurrence and prescription item to membership and set, retaining the original programming context. Reuse instantiation checks. Reject mismatched sources and duplicate IDs. Mobile loggers and headless handoffs could start without manufacturing a different result type. Preserve legacy side maps on read. Never synthesize provenance, copy targets into actuals or assume a start implies durable acceptance.

### A2 · High · Derive an evaluation view without changing history

**Evidence.** `workflows/root.zig:550–650` converts tracked work in membership order. The PWA additionally joins by array position and membership plus exercise ID, restores original set targets by ID for guided evaluation, converts kg to lb at four places, and filters out unprogrammed authored lifts and normalizes rotation actuals to gram precision (`history-input.js:14–26`, `training.js:757–779,817–871`, `views.js:204–222`). Evaluation errors can coexist with a saved workout. See `specs/training.spec.mjs:405,743,781,922`.

**Extract a Zig workflow, high cost.** Offer a separate projection with the original prescription, tracked identities and an explicit comparison policy. Return eligible work, excluded members and reasons, or no eligible work. Distinguish an added set on a prescribed membership from a new membership, a substitution and an edited target. Use method-specific units and checked rounding. Do not change the existing completion conversion. Coaching clients and importers need both the lossless record and the comparable subset. Test repeated exercise IDs, moved sets, partial and failed work, replacement with the same lift, and mixed units. Older records missing links must report uncertainty. Preserve the host's ability to save and defer evaluation.

### A3 · High · Carry only accepted, compatible progression state

**Evidence.** `node/mixed-progression.ts:67–71` looks up state after reordering. `examples/zig/mixed-progression.zig:79–85` patches matching slots. `node/handoff.mjs:95–98,161–167,192–205` checks versions and rejoins state. Guided code writes accepted lanes (`athlete.js:1269–1278`). Authored visits fold accepted, unsuperseded entries by instance and state ID, while library visits also key by exercise and family and handle older kit instances (`authored.js:207–219`, `rotations.js:36–60,128–143`). Zig already checks method, version, state tag, lane and exercise in `src/programs/lifecycle.zig:122–161`. Single-method acceptance in `workflows/root.zig:450–466` and schedule acceptance in `npm/programs.ts:532–551` solve different problems.

**Expose and compose, moderate cost.** Build a pure checked patch over explicitly selected proposals and current slots using the existing lane checks. Require instance and revision context where available, preserve untouched lanes and report incompatible, duplicate or unknown bindings. Surface it to mixed-program npm and native clients. Keep the decision, old journal traversal and compare-and-set in the host. A state ID alone cannot authorize reuse across programs. Exercise reorder, partial acceptance, family changes and stale revisions need parity cases.

### A4 · High · Identify incompatible history without trial recommendations

**Evidence.** `athlete.js:944–974` scans up to 32 completions and suppresses already reviewed work, including declined proposals, to avoid progressing twice. `history-input.js:28–64` retries a generic `protocol.invalid_request` by incrementally including lifts and calling the engine again. `athlete.js:1049–1055` separately retries unsuccessful composition with no history. The handoff deliberately sends no additional progression history for already incorporated work ([host handoff](../host-handoff.md)). These paths can lose useful evidence or obscure an unrelated failure. The source does not establish that every retry discards valid work.

**Extract diagnostics first, high cost for automatic filtering.** Method validators should identify the failing workout, lift, lane and reason, distinguishing malformed requests, incompatible evidence and infeasible planning. Offer a bounded workflow to partition whole lifts against explicit reviewed-through references only after specifying ordering and same-lift additions. Never automatically discard history on a runtime failure. Offline loggers and coach dashboards can explain exclusions and let users choose a fallback. Preserve existing error codes and strict calls. Test mixed working loads alongside valid neighbors, unrelated invalid configuration and corrections that reopen evidence.

## P. Planning, equipment and program continuity

### P1 · High · Resolve a usable setup and physical load before issuing targets

**Evidence.** Catalog matching already exists (`packages/exercise-catalog/src/index.ts:78–105`). The PWA still selects a setup and load source, aliases plates, converts units with floating point, clamps and rounds relative to a minimum, and changes rounding, increment and regression configuration (`equipment.js:14–93,146–158`). It adjusts generated prescriptions after recommendation or composition and rejects conflicting fixed targets (`athlete.js:1080–1087`, `authored.js:185–200,229–246`, `rotations.js:145–160`). The public adaptive input already has `load_equipment` (`packages/npm/workout-engine/types/adaptation.d.ts:1007`). Zig has setup matching, inventory search, ceilings and explicit outcomes (`src/exercise_knowledge.zig:157–199`, `src/inventory.zig:8–70,276`, `src/equipment.zig:29–100`).

**Reuse first, moderate to high cost.** Test which collections can already be represented by bindings, including the machine start, increment and finite step count in `src/inventory.zig:40–47`. Expose the selected feasible setup and requested versus effective load with reasons. Add an exact bounded arithmetic grid only for cases the inventory cannot express economically. Specify unit conversion, origin, ties, assistance direction, total versus per-hand scope, impossible ranges and search exhaustion. Preserve the issued prescription for replay. A post-processing edit risks disagreement with explanations and subsequent evaluation. Gym and home-equipment clients benefit. The host still chooses the inventory, preferred setup and whether an increment also changes progression policy. Do not silently reround old targets.

### P2 · High · Make recipe discovery and resumption explicit

**Evidence.** `rotations.js:62–116` instantiates `full_body_2` at 60 minutes to discover a shared kit catalog, projects history, then instantiates the requested recipe. The custom Node program borrows the same preset solely for exercise facts (`node/custom-program.ts:18–29`). It retains the original definition budget, sometimes uses 240 minutes for a miss, and replaces the saved definition reference on a kit change after local checks. `rotations.js:118–145` edits the day's budget and derives primary versus support loads from slot names and a preset ID. The library offers list, select, example, instantiate and prepare. It fingerprints frozen inputs and checks saved snapshots (`src/programs/library.zig:16–73,264–350`). See `specs/training.spec.mjs:249,300`.

**Extract in the versioned program library, high cost.** Expose kit catalog and slot roles without sample history or an unrelated instantiation. Separate immutable recipe inputs from supported visit overrides. Provide a checked transition for compatible kit changes with explicit carried and reset lanes, or return restart-required. Do not generalize fingerprint replacement. Travel clients and program editors need a stable answer even if a future kit changes schedule shape. Preserve old recipe versions, legacy per-kit interpretation and accepted receipts. Require tests for changed role order, version, equipment, missing history and differing definition and visit budgets.

### P3 · High · Resolve a missed visit without composing work

**Evidence.** `authored.js:148–171` prepares with empty catalog and history and uses the completion successor. `athlete.js:325–333` records a miss against the same successor without performance. Guided skips explicitly request `skipped` (`athlete.js:927`). `program-state.js:13–19` selects the successor or predecessor from the decision. The Node example manually checks revision and occurrence before taking the successor (`node/custom-program.ts:44–49`). Both preparation paths request completion (`src/programs/compiler.zig:610`, `src/programs/library.zig:459`). The current skip and completion successors coincide but explanation codes differ (`src/programs/lifecycle.zig:435–478`). Zig already separates resolution, proposal and acceptance (`src/programs/lifecycle.zig:164,411,484`, `src/programs/schedule.zig:67,101`).

**Expose a workflow, moderate cost.** Let declarative and preset clients request a disposition for an identified occurrence with expected revision, without satisfying workout feasibility. Expose proposal and checked acceptance for this state shape, including occurrence binding. Return an occurrence record. The structural npm helper in A3 uses a different state shape. Preserve readiness-based selection and distinguish skip, hold, extra work and completion even when cursors coincide. Calendar clients and offline planners benefit. Keep confirmation and persistence local. Test terminal, stale, infeasible and double-submitted visits. Do not assume every strategy advances on a skip.

### P4 · Medium · Represent fixed work alongside adaptive work honestly

**Evidence.** `program-editor.js:24–49` checks uniform sets, loading mode and capabilities. `authored.js:60–95,207–246` compiles fixed work as a one-rep bodyweight policy, uses a one-gram placeholder for loaded progression, binds actual increments later, then substitutes fixed sets and removes programming and explanation references. `training.js:849–860` filters evaluation accordingly. The compiler validates the intermediate definition (`src/programs/compiler.zig:499–558`). Its success alone cannot certify the substituted prescription.

**Investigate a first-class fixed item, high cost.** A mixed template compiler could carry explicit non-progressing sets through feasibility, duration, explanation and tracking, with typed per-visit equipment inputs. Reuse policy compatibility (`src/exercise_knowledge.zig:73–106`). Test heterogeneous sets, timed work and duplicate lifts. Template products and prescribed circuits would benefit. A new item semantics affects fingerprints, schemas, evaluation and replay, so version it and retain prior compiled runs. Keep the PWA's strategy menu, rep range of two, inheritance, pinned revisions and restart prompts local. Defer a general template-to-program compiler until another authoring model supports it.

### P5 · Medium · Check the feasibility of adding or swapping work

**Evidence.** `targets.js:13–89,100–155` subtracts retained activity and rest, selects the latest working evidence, chooses a method, fabricates a one-slot intent and decreases the set count on a time violation. It assumes 30 seconds or eight reps in some starter cases and reduces work on a low-readiness, deload or recovery signal. `authored.js:97–105` uses a separate per-rep estimate. `volume-coach.js:189–199` supplies exercise-specific costs. Zig already estimates durations and builds execution plans (`src/duration.zig:87,358–400`, `src/execution.zig:435`).

**Split the operation, moderate cost.** Trial a pure remaining-budget and candidate-fit query over retained sets, proposed replacements, explicit timing assumptions, allowed set counts and policy. Reuse the planner's rest, setup, transition and rounding semantics. Report infeasible separately from insufficient evidence. Circuit editors and live coaching tools can use this without adopting the PWA's starter methods. Retain preferred defaults, readiness response, fallback to manual logging and measured clock time in the host. Test swapped partial work and rounding at the minute boundary before replacing either estimate.

### P6 · Medium · Plan edits without reimplementing command sequencing

**Evidence.** `training.js:48–87,130–192` splits a started lift from its replacement, preserves logged work, creates or revises open sets, fills expected revisions and batches in groups of 16 to limit intermediate snapshots. `customization.js:126–157` stages a start, swaps, additions and indexed overrides. Tracking already applies commands and batches (`npm/index.ts:1857–1867`). The browser's chunk size is a local choice.

**Offer a bounded workflow, moderate cost.** Start with a plan for replacing remaining work identified by membership and set IDs. Return explicit commands or a proposed snapshot with an identity map and indexed failures. Preserve host-supplied metadata, ordering and the original prescription. A tablet logger and a coach editor need the same distinction between replacing open work and rewriting actuals. Keep selection, prompts and draft layout local. Multiple batches do not guarantee durable atomicity. Require a stale-revision and late-chunk failure case before adoption.

### P7 · Medium · Project a bounded sequence of hypothetical visits

**Evidence.** `athlete.js:461–500` resolves up to six guided visits and accepts hypothetical completions into a local copy. `rotations.js:400–457` projects up to four visits using a fixed instant and current history, accounts for a pending visit and stops after one readiness-dependent choice by checking a preset ID. `node/custom-program.ts:30–49` repeats preparation and advancement across sample dates.

**Prototype a read-only workflow, moderate cost.** Given a saved run, bounded horizon, explicit dates or instant and assumed dispositions, return projected roles, provenance and a stopping reason such as new evidence required. Expose whether selection depends on future observations. Use P3 for transitions. A planning calendar and a coach preview could share this without fabricating workouts, feedback or accepted loads. Preserve the different state types and cap cumulative work. Start with role projections. Defer speculative prescriptions until the caller can supply the assumptions. Keep reminders, horizon preferences and pending-visit labels local.

## E. Evidence conversion, analytics and language ergonomics

### E1 · Medium · Convert canonical evidence once

**Evidence.** `volume-coach.js:38–44,93–131,141–153` parses decimal strings into mantissa and scale, wraps identifiers, builds prescribed evidence and assigns request-local IDs when muscle roles changed. `node/handoff.mjs:61–76,168–172` also translates measurements and workouts. `authored.js:107–133` and `rotations.js:12–24` choose different historical catalogs. `history-input.js:1–12` repairs repeated muscle contributions in legacy source projections without changing saved records.

**Extract an exact mapper, moderate cost.** Provide typed canonical-to-adaptive workout and prescription conversions with stable source IDs, explicit ID mapping, safe-integer checks, bounds and rejected paths. Share wire fixtures with Zig. Preserve missing values and distinguish missing catalog facts from an intentional exclusion. This helps any Node importer or browser using adaptive APIs. Versioned attribution is a separate design question. A mapper must not invent aliases, merge changed definitions or silently drop sets. Keep historical repairs and mappings such as bench to bench-press local until a versioned catalog establishes equivalence.

### E2 · Medium · Expose analytics without using plateau review as a chart adapter

**Evidence.** `progress-series.js:6–30,43–102` separates resolution from completion time, requests `plateau_rows` in 32-set chunks and derives maxima, records within a recent slice, rep bests and gram-reps. Failed chunks omit a measurement. `progress.js:54–82,141–156,216–276` aggregates per-workout volume, limits estimator inputs, picks a five-rep/two-RIR estimate and plots first qualifying values. `plateaus.js:40–60` counts advanced turns with a completion over all advanced turns. Zig already has summaries, comparison and occurrence queries (`src/analytics.zig:57–85,263–280`, `src/analytics_occurrences.zig:61`). The [occurrence contract](../contracts/analytics-occurrences.md) requires a single definition and instance, distinguishes partial outcomes and returns null for an empty denominator.

**Expose bounded queries, moderate cost.** Offer paged summaries, source rows and adherence through the portable runtime where semantics match. Preserve complete-workout totals and explicit omission or overflow signals. A reporting service or mobile chart can share eligibility and exact arithmetic. Require an explicit mapping of accepted dispositions, especially deleted and backfilled visits. Never concatenate page summaries as if all metrics were additive. Keep chart windows, labels, first-set selection, frequency goals and date attribution inputs local. See `specs/history.spec.mjs:438` and `specs/progress.spec.mjs:4`.

### E3 · Medium · Separate comparability facts from coaching policy

**Evidence.** `plateaus.js:6–38,49–81` picks the first prescribed working or top set, matches its set ID, restores original targets and reorders time-sorted rows by accepted occurrence. Set kind stands for technique and absent equipment falls back to bodyweight. `training.js:793–816` and `volume-coach.js:61–91,141–186` gate chest feedback on bench work and substitutions, use credited volume for extra exposures and pair feedback with evaluation before prepare, evaluate and resolve. The engine already owns plateau findings and adaptive decisions (`src/adaptive_workflow.zig:49–99`).

**Extract joins only, moderate cost.** Build on A1–A2 and E1 to link prescribed sets, observations, actuals and revisions and report missing or ambiguous context. Support explicit representative-set and exposure policies. A multi-muscle coach and a retrospective reviewer need traceability. Unknown equipment is not evidence of bodyweight work, and set type alone cannot establish technique. Retain the chosen benchmark, questionnaire, sequence windows and subjective attribution in the product. Defer a universal plateau sample selector until comparability rules are agreed. Preserve prior feedback decisions.

### E4 · Medium · Narrow adaptive results and expose decision facts

**Evidence.** `node/adaptive.ts:14–44`, `node/handoff.mjs:18–21,111–127`, `examples/zig/adaptive.zig:22–54` and `volume-coach.js:133–139` dispatch tagged operations. `authored.js:223–227` treats a missing session as a fit or target problem. The response union also represents conflicts, invalid input and exhausted work (`packages/npm/workout-engine/types/adaptation.d.ts:2299–2315`). `decisions.js:4–18,47–67` inspects state internals, set kinds, known IDs and formatted target equality to explain outcomes. `views.js:242–258` also renders supplied explanations.

**Add npm conveniences first, low cost.** Follow the operation-specific precedent in `npm/index.ts:1754–1759` while preserving all applicable result variants, trace and runtime errors. Prefer existing structured reasons and original measurements over inferring causes from labels. If a decision lacks a stable fact, add it at the Zig decision site with a compatibility fixture. Developer tools and localized clients benefit. Keep translations and comparisons such as “same as last prescribed” in the product. Avoid a universal English explanation generator or a parallel decision tree in TypeScript.

### E5 · Medium · Validate public documents separately from editor drafts

**Evidence.** `templates.js:7–52` checks text, counts, metric codes, units and duplicates and borrows `seconds` to construct meters. `decisions.js:20–45` adds target checks. `library.js:113–178` derives required dimensions and capabilities from a single loading mode and insists on that exact custom shape on restore. Zig already converts template documents and instantiates them (`workflows/root.zig:157–212,857`). npm has mass, effort, repetition and duration helpers (`npm/measurements.ts:19–51`). Catalog projections and capability queries exist (`packages/exercise-catalog/src/index.ts:144–177`).

**Expose validation and fill a small facade gap, low to moderate cost.** Add a distance constructor and read-only validation of public template and exercise facts with field issues, sharing the real conversion and compatibility checks. Authoring tools and import previews should not have to start a workout. Allow the host to retain incomplete drafts, restrict supported units, limit its editor and enforce local reference integrity. Do not elevate one primary muscle, total-only scope, UUID syntax or a fixed set of custom fields into global validity rules. Distinguish a draft from an instantiable document.

## R. Restore, corrections and durable writes

### R1 · High · Validate workout snapshots without exercising transitions

**Evidence.** `store.js:288–329,415–430,595–610,668–685` checks identity, scope, timing, statuses and record shape. `athlete.js:201–224` probes active or paused snapshots with a discarded pause or resume using a generated command ID and constructed time. It probes historical work with volume calculation and compares a rebuilt completion via JSON strings. Reload wraps a loaded record (`npm/index.ts:2008–2012`). Tracking bounds and portable active-record checks exist (`tracking/protocol.zig:480–489,524–548`, `portable/protocol.zig:312–346`).

**Expose read-only validators, moderate cost.** Accept a bounded snapshot, expected identity, scope and catalog, plus an optional completion to reconcile. Share tracking invariants and compare canonical values independently of object property order. Distinguish active, paused, terminal and history-only records. Return field issues separately from resource failures. Backup tools, sync readers and offline loggers gain a real preflight without consuming a revision or inventing a valid next command. Test cross-athlete records, unsupported versions, altered metrics, maximum revisions and older valid shapes. Leave quarantine and replacement policy local. See `specs/athlete-storage.spec.mjs:103,427`.

### R2 · High · Validate saved programs and pending proposals directly

**Evidence.** `store.js:344–412,516–529,539–546,648–666` checks authored cursor arithmetic and lanes, resolves unfinished guided plans with a synthetic occurrence and reconstructs pending advancement. `athlete.js:168–200` compiles and instantiates to compare fingerprints and tries a discarded volume rejection. Structural npm snapshot assertions are internal (`npm/programs.ts:663–672`). Compiler preparation validates cursor and binding (`src/programs/compiler.zig:529–558`). IndexedDB also validates stored program references (`packages/persistence-indexeddb/src/index.ts:1000–1057`).

**Expose contract-specific preflight, moderate to high cost.** Check definition, instance, terminal state, revision, occurrence and proposal against supplied inputs without preparing another workout or resolving a choice. Keep structural npm state distinct from Zig compiler and library snapshots. Report unsupported versions separately from mismatches. Migration tools and multi-device hosts can check compatibility before replacement. Preserve existing completed runs and pinned revisions. A valid proposal is neither accepted nor guaranteed current in storage. Keep local cycle numbering and which programs remain followable in the host. See `specs/authored.spec.mjs:423,468,497`.

### R3 · Medium · Report correction impact without owning rollback

**Evidence.** `corrections.js:9–72,74–116,118–171,200–252` corrects tracked work, reconstructs earlier accepted targets, supersedes later decisions, invalidates previews and handles backfills, replacement of misses and deletion. The rollback is deliberately broader than a single set. `tracking/root.zig:1684` validates the set correction. It lacks the host's later decision history. See `specs/history.spec.mjs:4,76,166,251,305,348,399`.

**Defer automatic reconciliation.** An optional pure impact query could identify affected receipts given explicit evidence references, accepted revisions and ordering. Start by documenting those links for coaches and journal importers. High migration cost if old proposals lack lineage. Report unknown dependencies conservatively. Distinguish performance time from decision order and preserve later actuals. Never silently replay acceptance, undo intervening decisions, advance twice or assume the PWA's suffix rollback is universally correct. Confirmation, undo depth and whether a deleted turn stays resolved are product policy.

### R4 · High · Make quick logging atomic at the adapter boundary

**Evidence.** `cli/main.zig:953–995` persists an added working set for an absent or unknown set ID, then prepares the log command with a new revision. SQLite commits individual mutations and receipts (`adapters/sqlite.zig:326–334,1238–1287,1307–1333`). A failure between writes could leave an open set. This is a static failure path, not a reproduced incident. Tracking has a pure atomic proposal (`tracking/root.zig:715–748`). `tests/cli_set_commands_test.sh:21–26` expects both successful revision increments.

**Investigate an optional adapter transaction, moderate cost.** Validate both commands before writing, commit both transitions and receipts together, and keep stable retry identity, expected revisions and conflict reporting. Native loggers and offline imports benefit. Preserve CLI output, successful revision sequence and the separate JSONL command stream (`cli/main.zig:404–425`). Test a rejected second operation, interrupted commit, concurrent writer and exact retry. A pure batch alone cannot guarantee storage rollback. Keep database transactions out of tracking.

### R5 · Medium · Preserve a coherent commit boundary for npm hosts

**Evidence.** `store.js:164–183,251–265` stages cloned snapshots with revision checks so the journal can commit tracking and decisions together. In contrast, `indexeddb-workout.js:27–68` uses a direct adapter. `npm/active-workout.ts:40–52` awaits persistence before updating the handle. The interface is per record (`npm/index.ts:1153–1157,1175–1178`, `packages/persistence/src/index.ts:104–137,161–175`). The evaluation workflow reads state while acceptance separately takes an expected revision (`npm/index.ts:2017–2051`).

**Document a staging recipe first, low cost.** Show how to use pure commands and an explicit final compare-and-set, discard a staged handle on abort and retain the revision used for evaluation. Consider an additive evaluation result paired with source scope and revision if callers otherwise reread state. Hosts with application databases benefit. Avoid implying that parallel reads are one consistent snapshot or that an IndexedDB transaction survives arbitrary awaits. Keep transaction ownership and conflict recovery in the adapter or application. No required journal schema or automatic acceptance.

### R6 · Medium · Keep portable validation consistent across implementations

**Evidence.** The optional IndexedDB package consumes the portable contract and checks byte and record limits, references, ordering, metrics and program records before importing (`packages/persistence-indexeddb/src/index.ts:619–649,726–850,1000–1057`). Zig has a dry-run plan and document checks (`portable/protocol.zig:225–266,277–374,574–604`). This establishes parallel validation, without demonstrating a divergent result.

**Prioritize parity over a new API, low initial cost.** Exercise the same valid and invalid portable fixtures against both validators, distinguishing transport limits, JavaScript safe integers and destination conflicts from shared domain issues. If behavior drifts, consider an injected validated plan with explicit document binding and rechecks at commit. Browser importers and native exchanges benefit. Avoid forcing WASM initialization into every storage operation, trusting an unchecked plan or moving destination conflict handling into the core. Keep released database migrations adapter-specific.

## H. Responsibilities to retain

Each item below is a **hold** decision. No new public API or stored-data migration is recommended. The identified costs and risks apply if the behavior were generalized.

### H1 · Enrollment, programming preferences and rest-day bookkeeping

`program-state.js:1–56` distinguishes absent enrollment from explicit pause, guards switches, reconstructs runs from accepted visits and consumes rest days on a prior turn. `athlete.js:306–380`, `guided.js:1–45` and `authored-policy.js:24–68` choose one active program, keep paused cycles, inherit defaults and restart edited runs. These are product rules. A team coach may run concurrent plans, and a calendar app may count actual dates. Moving the journal sentinel values, restart prompts or manual rest counter would entangle the scheduler with one history format. Reuse P2–P3 for valid transitions underneath these choices.

### H2 · Backup format, migration and recovery policy

`store.js:23–110,128–161,192–236,266–281,331–337,690–757` manages database version 3, retries split-store migration without deleting the source, checks seals and stale writers, isolates damaged rows and offers recovery copies. A single-athlete `caudex-training` backup accepts versions 1 and 2 with a 128 MiB file limit and a checksum. That checksum detects corruption and does not authenticate the author. `collections.js:19–47` preserves legacy inventory. `athlete.js:225–229` separates local selection by mode. These details belong to the PWA. The optional IndexedDB adapter has its own schema version 6 (`packages/persistence-indexeddb/src/index.ts:54`).

The [portable record boundary](../host-handoff.md) leaves some adaptive inputs, decisions and concurrency metadata alongside the document. A portable subset export could benefit another app only with explicit omissions and independent validation. It cannot substitute for full journal recovery. Cloud clients need different conflict, retention, identity and privacy policies. Reinterpreting either existing format would risk losing pending decisions, drafts or undo data. Retain import consent, file limits, replacement, quarantine and retention locally. See `specs/athlete-storage.spec.mjs:292,336,585,696`.

### H3 · Device behavior, display and user interaction

`install.js:8–75`, `worker.js:9–81`, `wake.js:12–82`, `rest.js:5–76,146–174`, `duration.js:60–104` and `store.js:770–826` handle offline resources, wake locks, notifications, timers and storage permission. `training.js:379–486`, `history-editor.js:16–85` and `history.js:51–66,116–130` handle input steps, local-time editing, notes and search. The host supplies timestamps, time zone, permissions and accessibility behavior. Other platforms can use the same duration and tracking facts with different clocks and alert guarantees. Extracting device behavior would add browser dependencies and hidden time to deterministic paths. Keep localized display rounding out of equality and progression checks.

### H4 · Discovery, filtering and command shorthand

`picker.js:7–43` limits candidates to 2,047 before ranking, expands equipment IDs and delegates ranking and substitution. `library.js:26–98` handles local facets, custom records and references. `cli/use_cases.zig:35–89` and `cli/resolution.zig:11–86` use identifier, exact and substring lookup with a bounded managed search. `cli/main.zig:1031–1064,1106–1131,1344–1371` infers shorthand and parses metrics, IDs and times. `cli/program_commands.zig:45–91` checks command options and `cli/tui/session.zig:18–67` handles interactive actions.

Keep query text, alias preferences, archive visibility, implicit selection and prompts local. A multilingual picker and a shell have different ambiguity costs. Prefix truncation can omit a better match. A rejected or incomplete search should not be presented as proof of absence. If a second consumer needs the same resolver, evaluate typed ambiguous, truncated and failed outcomes on top of `catalog/root.zig:103–116`. Do not change global ranking to mimic command shorthand.

### H5 · Legacy schema translation, writer identity and custom policy

`node/data-mapping.ts:49–123` translates keys, archive state, units and statuses. `examples/custom-repository/index.ts:135–178,206–276,288–333` assumes a legacy row structure, first-set exercise identity, working sets, timestamp ordering and numeric revision handling. These assumptions need local checks for empty or mixed rows and ties. Copying them into a universal importer could silently misattribute work. `node/handoff.mjs:147–150,184–212` models one writer and a specific receipt scheme. Its restart assertions cannot validate arbitrary backup files. Other repositories benefit from explicit mapping examples and opaque revision contracts, not a mandatory schema.

`examples/zig/consumer/src/main.zig:18–78` and `examples/zig/consumer/src/policies.zig:7–43` demonstrate host methodology and ranking extensions. Keep those preferences and custom policies injectable. A different application can choose a different reward or ranking rule without changing Caudex defaults.

### H6 · Examples, ABI mechanics and experiment design

`node/quickstart.ts:18–41` already binds context through `createProgram` (`npm/application.ts:28–98`). `node/recommend-and-evaluate.ts:10–35` deliberately exposes configuration. `examples/zig/logger.zig:121–149,168–194` supplies storage and actuals. `examples/c/conformance.c:53–119,138–184` negotiates output size and checks fixture markers. Buffer ownership, lifecycle and error checks are real caller obligations. Marker scanning is a test technique. Neither warrants importing application state into the ABI.

`app.js:331–448,547–601` and `lab.js:17–28` demonstrate scenarios, display failures and restrict imported requests to pure operations. `node/handoff-tracking.mjs:22–26,51–61` simulates results. `tools/dev/backtest.mjs:86–103,183–222` builds experimental observations and compares scenario outcomes. Other integrators benefit from reproducible examples. Generalizing simulated completions, fixture-specific receipts, lab permissions or experiment scores could turn synthetic data into training evidence. Keep these in tooling.

### H7 · Copying a workout into new targets

`training.js:55–66,102–108` and `templates.js:133–151` prefer logged actual metrics over previous targets when repeating work or saving a template. Skipped sets without actuals retain targets. The pinned program model also checks consistent template content for a given revision across deleted or superseded sources (`authored.js:14–35`). Keep those copy and retention choices local. A rehabilitation logger might repeat the original plan while a training diary repeats performance. Treating failed or partial results as the next prescription by default would silently encode a coaching decision. If additional callers need this transform, require an explicit source policy and fresh execution identities. E5 can validate the resulting document independently.

## How to challenge the recommendations

1. **Try the existing operation first.** For P1 compare binding results against the current PWA grids. For E2 check whether accepted occurrence records can be supplied without inventing data. If equivalent, prefer a recipe or facade over a new wire type.
2. **Use two independent callers.** Reconstruct A1–A3 with the browser and Node handoff, then check the native mixed example. Require identical identities, eligibility, prior-state handling and explicit rejection reasons. A function taking a browser athlete object is too broad.
3. **Replay before migrating.** Compare current and proposed results on held, skipped, substituted, edited, corrected and backfilled visits. Include stale writers, rejected second commands, terminal restores and missing legacy provenance. Record intentional differences. Never rewrite accepted history to fit a newer definition.
4. **Keep additive changes narrow.** For any later implementation, update only affected schemas, fixtures, bindings, declarations, compatibility snapshots and documentation. Version changes to stored meaning or fingerprints. Preserve existing strict entry points, structured domain issues, runtime failures and bounded resource limits. No recommendation here requires publishing an application framework or changing the C ABI by default.

The strongest unresolved question is how much provenance older records retain. A validator can establish internal consistency. It cannot recover a lost membership link, infer why a host accepted a choice or prove that a stored revision is still current. Where those facts are unavailable, the safe result is an explicit unknown and a host decision.
