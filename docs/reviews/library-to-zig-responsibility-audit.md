# Library-to-Zig responsibility audit

31 December 2026 · Source revision `4499c78cea577cdfa6a22032f7ef06d74a6129f7` and the accompanying [host-to-library audit](host-to-library-responsibility-audit.md) · Investigative review

## Decision

**Make the meaning of a workout portable before making every helper portable.** The most consequential independent TypeScript implementation is the structural program API. It decides which session comes next, what a skip counts toward and which saved state a definition identifies. Next come training-context precedence, validation diagnostics and the links between prescribed work, tracked work and accepted progression. These decisions should be reproducible by a native caller given the same versioned inputs.

Much of the requested authority already exists in Zig. The gaps differ in kind.

| Priority | Finding | First action |
| --- | --- | --- |
| High | 1–2 · Structural programs and identity | Freeze TypeScript behavior in cross-language cases before selecting a compatible native representation. |
| High | 3–5 · Context, validation and ABI decisions | Expose existing resolution, preserve actionable failures and remove parallel decision paths. |
| High | 8–11 · Workout provenance, state and restore | Add checked, pure operations. Keep writes and consent separate. |
| Medium | 6–7, 12–16 · Configuration, catalog, planning, analytics and interchange | Prefer parity fixtures or a bounded query over another framework. High-risk exceptions are called out below. |
| Retain | 17 · Language and platform services | Keep binding lifecycle, presentation, storage and host policy outside the deterministic engine. |

### Scope and evidence

This is a static comparison of the npm engine, exercise catalog, persistence contracts and IndexedDB adapter, their Zig counterparts, and the consumer candidates in the preceding audit. The latter supplies the consumer locations and dogfooding evidence. Its IDs below refer to that document. This review also inspected the CLI and example responsibilities through those findings. It does not claim field failures, benchmark results or test execution. **Current** statements below are source observations. Proposed boundaries, costs, risks and expected benefits are judgments. Different contracts can legitimately produce different answers.

Paths are repository-relative. `npm/` abbreviates [packages/npm/workout-engine/src](../../packages/npm/workout-engine/src/), `catalog-ts` means [packages/exercise-catalog/src/index.ts](../../packages/exercise-catalog/src/index.ts), and `idb` means [packages/persistence-indexeddb/src/index.ts](../../packages/persistence-indexeddb/src/index.ts). Line numbers refer to the revision above. Low cost means local or fixture work, moderate means a new projection or operation, high means persisted identity, replay or execution semantics may change.

### Public surface and decision criteria

- **Typed Zig** exposes more than the top-level names suggest. See `src/root.zig:15–45`, `src/programs/root.zig:3–13`, `src/load_math.zig:5`, `src/programming.zig:10` and `src/session_composer.zig:10`. Tracking, protocols, workflows, catalog, portable data and persistence also have separate build modules (`build.zig:233–282`). A function in an ABI implementation is not automatically callable from typed Zig.
- **C and WebAssembly** share the operation dispatcher (`include/caudex.h:27–40`, `src/c_api.zig:123–211`, `src/wasm_api.zig:5–45`). The runtime already handles recommendation, evaluation, ranking, substitution, composition, tracking, portability, discovery and program operations. Adaptive capabilities are also nested under `adaptVolume` (`src/adaptive_workflow.zig:49–77`). An absent top-level verb alone does not establish a missing capability.
- **TypeScript** includes pure synchronous exports, initialized runtime methods and stateful asynchronous conveniences. An operation in the internal execute union (`npm/index.ts:1614`) does not establish a public method. Likewise a synchronous export may implement its own algorithm. Keep the [earlier ergonomics review](v0.2-library-ergonomics-review.md) distinction between convenient handles and a compact C interface.

For every recommendation below, **shared operation** means a typed pure Zig entry point in the named module, an additive versioned operation or result in the existing C envelope and therefore raw WASM, and an initialized typed npm method. No dedicated C symbol or second WASM algorithm is implied. **Typed only** means no new crossing. **Parity** means independently usable local helpers checked against authoritative vectors, without a new runtime call. **Retain** means no new engine surface.

Choose a shared operation when a decision affects legal state, prescribed work, evidence, attribution or explanation and another runtime needs that decision. Give it caller-supplied time, IDs, scope, versions and bounded snapshots. Return reasons and a proposal, never an implicit commit. Borrow input only for documented lifetimes, use caller storage or explicit allocator ownership and deinitialization, and copy serialized outputs before freeing runtime buffers. Sizing and retry can execute the operation twice (`src/c_api.zig:93–117`, `tests/wasm_conformance.mjs:80–95,115–140`). A per-set round trip, an unbounded journal scan or a write during sizing fails this design test.

## Existing library responsibilities

### 1. Structural program execution · High · Shared operation · High cost

**Current.** `npm/programs.ts:231–389,391–529` validates and instantiates definitions, resolves schedules including occurrence-specific hybrid overrides, binds dynamic choices, combines priorities, rolls blocks and constructs proposals. Acceptance checks the state and proposal without the full definition (`532–564`). The browser uses these synchronous helpers for guided plans. The raw dispatcher already validates and instantiates classic or authored definitions and resolves and proposes classic sessions (`src/c_api.zig:370–455,527`, `tests/wasm_conformance.mjs:235–243`). The compiler and frozen recipe library have their own preparers. These are not interchangeable wire models.

**Verified distinction.** After one completion and one skip, the TypeScript test expects a finished two-turn sequence and one completed occurrence (`tests/program_planning_test.ts:137–139`). Both Zig paths advance their completed-occurrence counters on a skip (`src/program_planning.zig:317–379`, `src/programs/lifecycle.zig:435–478`). The TS hybrid override test at line 163 also differs from the frequency and sequence model in `src/program_planning.zig:100–105,475`. Renaming fields cannot establish equivalence.

**Decision.** Give Zig responsibility for versioned structural resolution, legal successors and checked acceptance. First map each schedule, choice, phase, counter and lifecycle state. Distinguish consumed turns from actual completions. Reuse existing planners for equivalent cases and explicitly reject unsupported mappings. Include definition, instance, current revision, occurrence and disposition when verifying a successor. Preserve existing TS v1 synchronous behavior until matched. Do not introduce hidden asynchronous initialization or silently switch stored counters. Expose classic resolve and propose through typed npm methods alongside the existing helpers. See P3, P7 and R2.

### 2. Definition identity and replay · High · Shared result · High cost

**Current.** `npm/programs.ts:231–243,663–672,721–744` derives identity from sorted JavaScript JSON and iterates UTF-16 code units. The compiler normalizes authored definitions and checks saved configuration (`src/programs/compiler.zig:499–558`). Preset fingerprints include frozen inputs (`src/programs/library.zig:264–350`). Program recommendation metadata separately fingerprints input and serialized output (`src/c_api.zig:2108–2112`). These identifiers answer different questions.

**Decision.** Zig definition normalization should return a versioned reference and compatibility result as part of item 1. Document exactly which fields, defaults and text representation participate. Keep the existing recipe and request identities separate. Preserve legacy references with their original rules or require explicit re-enrollment when equivalence cannot be established. Test non-ASCII labels, reordered keys, absent fields, renamed templates and changed budgets. Avoid extra FFI calls for hashing and avoid promoting JS object equality to a replay rule. This constrains P2, P4 and R2.

### 3. Athlete context and goals · High · Shared operation · Moderate to high cost

**Current.** `npm/index.ts:552–688` defines and diffs profiles, resolves profile, program, session and explicit layers, tags sources, applies equipment changes, reconciles required and excluded exercises and converts goals to adaptive shapes. Zig already resolves and validates these layers (`src/athlete_profile.zig:257–331,531–558`). Recommendation dispatch supplies an empty final request layer (`src/c_api.zig:1812–1830`). It does not provide a standalone four-layer query.

**Verified distinction.** With nonempty session readiness and an explicit empty request list, TS selects the empty list via nullish coalescing at line 647. Zig selects session readiness when the request length is zero at line 300. TS copies override arrays while Zig builds unique equipment entries. These are helper-level differences. There is no claim that a specific recorded workout changed.

**Decision.** Expose the validated Zig resolver with source attribution and field issues. Specify absence versus explicit clearing before changing either path. Keep goal identity, precedence, requirements and defaults authoritative there. Field casing and wrapping an ID remain local. Test duplicate gear, conflicting deltas, required/excluded collisions, custom goals and empty overrides. Return the resolved snapshot once and respect the lifetime of `OwnedResolved`. Keep profile editing, field diffs, revision allocation and durable compare-and-set local. A profile ID and revision token (`src/athlete_profile.zig:615–621`) cannot independently attest to identical content. See E1, E5 and H1.

### 4. Diagnostic authority and preflight · High · Shared result · Moderate cost

**Current.** `npm/index.ts:1469–1524,1819–1824` checks strategy and method allowlists, versions, duplicate slot and state IDs, capabilities and the first state entry's shape. It can reject before WASM and synthesize unresolved metadata. The persistence recommendation path goes directly to execute (`1907–1932`). Native translation and validation already check strategy, slots, context and progression (`src/c_api.zig:2064–2106,2128–2174`), but many programming errors collapse to invalid request (`2255–2262`). The wrapper then constructs generic issues (`npm/index.ts:2090–2169`). This explains why eliminating preflight alone could degrade diagnostics.

**Decision.** Return stable domain issues with path, source ID, severity and deterministic precedence from the relevant Zig validator. Include which history item is incompatible and why (A4). Keep malformed envelopes, unsupported transport versions, allocation failures and disposed handles distinct. Preserve existing status behavior for old clients. Test a duplicate lane plus a wrong method, incompatible later state entries and invalid history through direct, persisted and raw calls. Retire local semantic gates only after parity. Keep JS shape and representability checks before encoding. Do not retry by silently dropping evidence.

### 5. Decisions embedded in the Zig ABI · High · Typed only initially · Moderate cost

**Current.** `src/c_api.zig:432–455,1362–1416,1922–1988,2159–2174` constructs initial state, resolves fallback and priority or date details, assembles RPE prescriptions and distinguishes excluded exercises from missing setup. Related typed logic exists in `src/program_planning.zig:205,385` and `src/programming.zig:480–519`. Similar assembly does not prove identical inputs or provenance.

**Decision.** Share pure policy checks and common prescription construction inside typed modules wherever the same rule applies. Keep protocol field conversion, route-specific provenance and status encoding in the facade. Compare identical method inputs across single and mixed paths, including top and backoff sets, ordering, rounding and explanation references. Preserve route-specific metadata and buffer ownership. This removes a potential native-versus-ABI split without adding a new verb. Expose newly shared facts only if absent from existing results (E4).

### 6. Methodology recipes and measurements · Medium · Parity · Low to moderate cost

**Current.** `npm/methodologies.ts:112–167,169–487,538–615` constructs methods and validates configuration and decimal ranges. The hypertrophy preset chooses 8–12 reps, three sets and a default increment of five in the input unit. `npm/measurements.ts:19–118` parses JS inputs and creates typed metrics. Exact decimal and methodology rules already exist in `src/primitives.zig:33–111`, `src/double_progression.zig:79` and `src/rpe_top_set_backoff.zig:817`. Runtime configuration and state validation are already dispatched.

**Decision.** Use Zig for final validity, arithmetic, rounding and state compatibility. Make any promised cross-language preset an inspectable versioned configuration with common test vectors, including kg and lb. Do not infer that five in each unit means equivalent resistance. Keep synchronous builders, a meters helper (E5), numeric parsing and editor feedback local. Test zero, scale, overflow, effort endpoints, unknown keys and conflicting policies. Avoid one FFI call per field. A new preset operation is unjustified unless its expansion depends on domain state.

### 7. Exercise facts, eligibility and search · Medium · Parity plus shared selection results · Moderate cost

**Current.** `catalog-ts:78–177,191–201` and `catalog/root.zig:103–160,239–244,290–353` match setups, project knowledge and muscle contributions and merge overrides. TS orders merged IDs with English locale comparison. Zig compares bytes. The PWA limits candidates before ranking (`examples/browser/picker.js:7–43`), so input order can matter when a caller truncates. The optional catalog's inventory search and generic engine eligibility have different unknown-equipment policies (`catalog/root.zig:137`, `src/exercise_knowledge.zig:199–232`). Ranking and substitution already dispatch to Zig (`npm/index.ts:1781–1789`).

**Decision.** Keep final setup eligibility, progression compatibility, selection scores, substitution and rejection reasons in Zig. Return the chosen setup where needed (P1). Specify canonical ordering for semantic truncation separately from display ordering. Compare mixed-case and punctuation IDs, missing facts, alternative setups, capability flags and duplicate muscles. Preserve catalog-specific search semantics. Keep the optional catalog independently usable with shared projection fixtures. Avoid shipping the entire catalog through WASM for each search. Locale, text matching, resource lookup and licensing display stay outside core (`catalog-ts:250–295`, `catalog/content.zig:32–76`). See E1, E5 and H4.

## Workflows, persistence and consumer candidates

### 8. Start and evaluation provenance · High · Shared operation · High cost

**Current.** `npm/index.ts:1790–1810,1825–1852,1933–2007` adapts composer or program strategy metadata into a methodology-shaped result, supplies IDs and constructs a single-workout snapshot with active catalog entries. The earlier A1–A2 audit shows adaptive callers instead reconstructing membership and filtering completions. Zig already has modification detection, history and evaluation conversion, execution references and recommendation or template instantiation (`workflows/root.zig:388–436,550–650,710–857`). Execution instantiation checks shared source slice identity at lines 720–723. Two independently decoded JSON documents cannot convey pointer identity.

**Decision.** Add a workflow accepting a discriminated source and explicit acceptance metadata. Build execution references inside one ownership scope or validate stable source identities across serialization. Preserve occurrence, membership, set, original target and method provenance. Return an evaluation view with exclusions and unit policy alongside, or independently of, the lossless record. Reuse modification detection. Never synthesize actuals or change existing completion semantics. Test removed and re-added lifts, substitutions, repeated IDs, edited loads, failed evaluation and historical records missing links. Avoid returning redundant copies of the plan and snapshot. This refines A1–A2 and supplies facts for E3.

### 9. Active edits, completion and retry · High · Split workflow and adapter · Moderate to high cost

**Current.** `npm/active-workout.ts:31–109` binds the current revision, resolves set shorthand, rejects ambiguous or closed sets, serializes asynchronous edits and updates the handle after saving. The engine applies the actual commands. Completion at lines 110–137 persists the terminal transition before conversion and subsequent recovery and history writes. `npm/index.ts:1933–1987,2069–2089` can resume recommendation instantiation by recovery ID. Program and template starts do not follow that same recovery sequence. A failure between steps could leave different durable subsets. This is a recovery design risk, not a demonstrated lost workout.

**Decision.** Retain the handle, shorthand, promises and retry loop. Use Zig tracking for legal edits and bounded atomic proposals (`tracking/root.zig:715–748`). For P6, add a shared replacement plan only where preserving completed work requires domain choices. For completion, offer a pure prepare operation linking the proposed terminal record and conversion outcome without making successful evaluation a prerequisite for saving. For R4, the CLI add-then-log sequence (`apps/caudex-cli/src/main.zig:953–995`) needs a SQLite transaction over commands and receipts, not a new core write verb. Test rejection of the second command, stale revisions, retry with changed input and interruption after each save. Keep IDs stable across retries and treat a mismatched receipt as a conflict.

### 10. Accepted state and correction impact · High · Shared operation for binding · Moderate cost

**Current.** `npm/application.ts:62–98` replaces history by workout ID and advances cached state after local or persisted acceptance. `npm/index.ts:2017–2051` fetches state with other inputs, passes its data to evaluation and takes an expected revision separately at acceptance. Zig already proposes a write including revision and evaluation fingerprint (`workflows/root.zig:450–466`) and checks lane method, version, state tag and exercise (`src/programs/lifecycle.zig:122–161`). Neither operation establishes durable freshness.

**Decision.** For A3 and R5, bind selected proposals to a supplied instance, current slots, evaluation identity and source revision. Return an all-or-rejected patch preserving unselected lanes. Expose the source revision alongside the evaluation in the persistence wrapper. Keep storage compare-and-set, choice and history cache local. A native host should not infer compatibility from array order. Test reordered lanes, partial selection, stale revisions and mismatched methods. For R3, defer a generic rollback engine. If evidence references are available a pure query can identify dependencies, otherwise report unknown. Never assume a journal suffix must be undone or reaccept prior proposals after correction.

### 11. Restore and portable validation · High · Shared operation plus adapter parity · High cost

**Current.** R1–R2 identified discarded pause, resume, resolution and volume decisions used as validation probes (`examples/browser/athlete.js:168–224`). Reload in `npm/index.ts:2008–2012` wraps a supplied record. Portable planning and validation exist in `portable/protocol.zig:225–346,374–409,574–604`. The optional adapter also checks limits, references, ordering, metrics and program records (`idb:619–650,726–850,1000–1057`). Its private schema version at line 54 is distinct from portable document versions.

**Decision.** Expose read-only scoped validators for tracking snapshots, terminal and history-only records, templates, saved program references and pending decisions. Share existing domain checks and return bounded issues. Compare canonical values rather than serialized object property order. Distinguish incompatible versions from invalid records and missing provenance. Do not require a feasible next action to validate terminal state. For R6 prioritize a common corpus over injecting WASM into every database transaction. Adapter checks must still handle JS representation, destination conflicts, transaction lifetime, migration and recovery. See `packages/persistence-indexeddb/tests/adapter_test.ts:15–30,66–97,227–242`. Preserve older accepted documents and test cross-scope data, forged successors, changed metrics and maximum revisions.

### 12. Physical loads and program continuity · High exception · Shared operations · High cost

**Current.** P1–P3 document post-composition load edits, extracting a kit catalog by instantiating another recipe, replacing a definition reference on equipment change and interpreting a completion successor as a miss. Zig has inventory search including finite machine grids, constraints and binding checks (`src/inventory.zig:40–70,276`, `src/equipment.zig:29–100`). Adaptive input already supports `load_equipment` (`packages/npm/workout-engine/types/adaptation.d.ts:1007`). The recipe library offers list, select, example, instantiate and prepare (`src/programs/library.zig:16–73`). Both prepare paths propose completion (`src/programs/compiler.zig:610`, `src/programs/library.zig:459`).

**Decision.** First exercise existing bindings. Return requested and effective loads, equipment scope and infeasibility reasons during planning. Add a stand-alone batched feasibility query only for independent editors. Keep inventory selection local. Expose recipe facts without fake history, a checked kit transition with reset reasons, and outcome-aware proposal and acceptance independent of composing feasible work. Reuse item 1 where compatible. Test ceilings, rounding ties, assistance, changed schedule shape, missing history and skip-specific explanations. Do not mutate old prescriptions, bypass frozen identity or imply an accepted write. Prefer one bounded visit result over per-slot calls.

### 13. Mixed fixed work, timing and forecast · Medium · Conditional shared operations · High cost for new semantics

**Current.** P4–P5 and P7 show fixed sets replacing placeholder policies after composition, separate estimates for retained work and repeated hypothetical completions. See `examples/browser/authored.js:60–105,207–246`, `examples/browser/targets.js:13–89,100–155` and `examples/browser/rotations.js:400–457`. Zig already estimates time and builds execution plans (`src/duration.zig:87,358–400`, `src/execution.zig:435`).

**Decision.** If supported as a library feature, model non-progressing sets in the compiler so duration, constraints, evaluation eligibility and explanation agree. Version the item and fingerprint semantics. Reuse timing rules in a bounded retained-work fit query with explicit setup, transition and rest assumptions. A forecast may remain a caller loop over item 1 until repeated serialization is shown to matter. Expose a reason to stop when new observations are required. Never create synthetic accepted history. Keep starter targets, display horizon and coaching defaults local. Reject a general PWA template compiler without another compatible authoring model.

### 14. Adaptation, recovery and comparability · Medium · Existing authority plus shared projection · Moderate cost

**Current.** Zig already interprets performance and recovery, derives targets and evidence, evaluates and resolves feedback (`src/adaptation.zig:61,98,283,430,649,659`), evaluates recovery (`src/recovery.zig:179`) and proposes fatigue or deload decisions (`src/programs/lifecycle.zig:316–411`). The adaptive wire exposes a subset including preparation, composition, estimation and plateau review (`src/adaptive_workflow.zig:49–99`). The browser builds samples, reorders observations and interprets set type and missing equipment (`examples/browser/plateaus.js:6–81`). No independent TS fatigue model was identified in the reviewed library.

**Decision.** Keep policy in Zig. Build E1 and E3 around item 8 with exact decimal conversion, explicit identity maps, original set references, accepted occurrence order and unknown context. Preserve the difference between missing evidence and a negative observation. Expose independent fatigue or deload proposals only when needed outside existing planning results. Return decision codes and source references. Retain questionnaire, representative-set choice, attribution and feedback consent in the host. Test corrected work, equipment changes, skipped prescribed sets and repeated exercises. Avoid copying full historical catalogs per observation.

### 15. Derived metrics and result interpretation · Medium · Shared queries plus local narrowing · Moderate cost

**Current.** E2 and E4 identify chart aggregation from plateau rows and generic handling of missing sessions. Native summaries, comparisons, occurrence adherence and recorded or recomputed points exist (`src/analytics.zig:57–85,263–280`, `src/analytics_occurrences.zig:61`, `src/analytics_snapshots.zig:70,176`). The adaptive result distinguishes several failure and conflict alternatives (`packages/npm/workout-engine/types/adaptation.d.ts:2299–2315`). npm already narrows plateau review (`npm/index.ts:1754–1759`).

**Decision.** Expose paged analytics with stable windows, units, eligibility, source references, totals and omission reasons. Distinguish adherence by accepted disposition from workout frequency by completion time. A global maximum or ratio cannot be reconstructed by summing page summaries. Preserve empty denominators, tie order and overflow behavior. Return missing decision facts from Zig, then let TS narrow tagged unions and format localized explanations. No per-point ABI or chart model. Keep experimental scores and recent-window labels local.

### 16. Serialization and schema translation · Medium · Parity first · Moderate cost

**Current.** `npm/canonical.ts:1–65` re-exports types. `npm/index.ts:1599–1639,1682–1703` serializes envelopes and checks safe integers for selected operation families. `examples/browser/volume-coach.js:38–44,93–131` and `examples/typescript-node/handoff.mjs:61–76` transform decimal and identity representations. A transport guard cannot recover precision already lost in a JS number.

**Decision.** Keep UTF-8 encoding, JS number checks and mechanical field mapping local. Zig owns exact scaling, limits, order, duplicate rejection and any conversion that changes evidence eligibility. Prefer accepting existing canonical evidence in item 14 to serializing a second equivalent history. Define representability per field and test the safe-integer edge, decimal scale, omitted versus empty lists and duplicate IDs. Version any wider integer representation. Do not automatically rewrite old catalog aliases or migration data. See E1, R6 and H5.

### 17. Intentional outer layers · Retain · No migration

| Responsibility and evidence | Why it stays outside domain authority |
| --- | --- |
| Initialization, runtime allocation, disposal and copying (`npm/index.ts:1588–1608,1641–1703`, `npm/wasm-runtime.ts`) | JS owns asynchronous loading and memory views. C callers own buffers. Zig must bound allocations and release owned results. A cross-language handle holding an athlete journal would introduce hidden state. |
| IDs, clocks, history caching and asynchronous persistence (`npm/application.ts:22–98`, `packages/persistence/src/index.ts:22–168`) | Provider choice and writer concurrency are platform concerns. Pass their values explicitly. Parallel reads do not guarantee one transaction. |
| H1–H3 · Enrollment, manual rest days, PWA backup and platform UX (`examples/browser/program-state.js:1–56`, `store.js:23–110,331–337` in that directory, `examples/browser/rest.js:5–76`) | A one-program rule, recovery copies, notifications and device time are product choices. A portable dry run cannot establish current destination state or replace an entire app backup. |
| H4–H5 · Search shorthand, custom policies and legacy mappings (`apps/caudex-cli/src/resolution.zig:11–86`, `examples/custom-repository/index.ts:135–178`) | Local names and database identities have no universal meaning. Preserve explicit extension points and reject ambiguous mappings. |
| H6–H7 · Fixtures, copy policies and presentation (`npm/testing.ts:30–113`, `examples/browser/templates.js:133–151`) | Test builders and repeating previous actuals as targets are optional choices. A copied failed set must not become an implicit progression rule. |

## Reconciliation and verification plan

| Prior audit | Refined disposition |
| --- | --- |
| A1–A4 | Items 8, 10 and 4. Use existing execution references and lane checks, add durable identity and diagnostic context. |
| P1–P3 | Items 1–2 and 12. Existing native capabilities cover part of the need. Preserve distinct counters and recipe identities. |
| P4–P7 | Items 9 and 13. Model fixed work only with explicit semantics. Leave projections as caller composition initially. |
| E1–E5 | Items 3–7, 11 and 14–16. Centralize meaning and exact calculations. Retain builders, narrowing and display. |
| R1–R3 | Items 1, 10–11. Validate without advancing. Defer automatic rollback. |
| R4–R6 | Items 9–11 and 16. Separate proposed atomic state from durable transactions and adapter validation. |
| H1–H7 | Item 17. Retain all seven host decisions. None justifies moving an entire consumer model into Zig. |

Before any migration, capture the existing TS helper output, typed Zig result and raw C/WASM response for equivalent inputs. Run the same documents through the packed npm facade. Mark non-equivalent inputs explicitly. Compare decision facts, issue paths, provenance, revisions and unchanged input snapshots. Compare bytes only where the contract promises byte stability. Start with the skip and hybrid cases in `tests/program_planning_test.ts`, the raw runtime cases in `tests/wasm_conformance.mjs`, and the browser histories cited in the preceding audit.

For each prospective crossing, measure encoded size, peak live storage, sizing retries and calls per visit before adding convenience operations. Exercise undersized buffers, exhausted bounds, repeated calls, stale revisions and interrupted writes. Preserve old entry points and archived replay cases. Update affected schemas, compatibility records, declarations, fixtures and migration guidance together if a later implementation changes public behavior. No implementation, public contract or release decision is part of this report.
