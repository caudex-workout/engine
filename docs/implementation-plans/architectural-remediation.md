# Caudex architectural remediation plan

1 January 2027 · Planning baseline `4499c78` · S1–S3, B1–B4 and P-A–P-D complete · V1 next

This is the implementation reference for the three responsibility audits.
Use the package dependencies and dispositions here when their recommendations
differ. Existing contracts and accepted ADRs remain in force. This plan proposes
release gates, grants no release approval and changes no behavior.

**Release objective.** A second host can resume an edited visit, preserve the
actual work, review a proposal once and get the same next prescription from the
same accepted inputs. A failed write leaves no partial work. A successful transfer
preserves every supported record. S1 and S2 are independent.

## Scope and evidence

- [Host-to-library](../reviews/host-to-library-responsibility-audit.md) uses A, P, E, R and H identifiers below.
- [Library-to-Zig](../reviews/library-to-zig-responsibility-audit.md) uses Z1–Z17 here.
- [Cross-consumer](../reviews/cross-consumer-portability-and-public-api-audit.md) uses C1–C9 here. Its numbered sections include reproduction instructions. C numbers identify findings across consumers, independent of the C ABI.

The first two reviews identify risks by inspection. C1 and C2 demonstrate
loss and partial mutation in local probes. They outrank broad planner convergence.
C3 demonstrates input sensitivity under documented methodology rules. It
justifies a safer continuation workflow without changing double progression v1.
C4 demonstrates helper differences, with no proof of identical wire inputs or
a changed real prescription. Preserve those distinctions in regression tests.

Follow [ADR 6](../adr/ADR-0006-programming-and-active-tracking-sdk.md),
[ADR 7](../adr/ADR-0007-program-strategies-and-exercise-progression.md),
[ADR 10](../adr/ADR-0010-deterministic-program-planning.md) and
[ADR 12](../adr/ADR-0012-feedback-driven-volume.md). Continue the
[SDK](programming-tracking-sdk.md) and [ergonomics](v0.2-library-ergonomics.md)
plans through supported entry points. The [stabilization roadmap](v0.2.0-stabilization/roadmap.md)
gives the sequence for correction, reconciliation, transfer and expansion.
[Dogfooding W09 and W22](v0.2.0-stabilization/dogfooding.md#re-entry) and
`examples/browser/corrections.js` supersede its note-only and separate-schedule
assumptions. Preserve existing correction, backfill, deletion and one-active-program
behavior as browser policy. Close the shared correctness gaps behind it.
Repair existing imports now. New journal merge and destructive replacement UI
still depend on reconciliation. [W15 field qualification](v0.2.0-stabilization/qualification.md)
remains separate, including installed-device recovery. Later milestones below
name work streams, without assigning unannounced release numbers.

## Target responsibility matrix

Dependencies point inward. Apps compose bindings and optional adapters.
Bindings call public typed APIs or the ABI. Adapters consume public contracts,
including pure workflows where useful. Facades call typed operations. Workflows
compose tracking, programs and core. No inner module imports an outer module.
A callback supplied by a host confers no authority over domain rules.

| Layer | Authority and state | Public responsibility and boundary |
| --- | --- | --- |
| Zig domain, including tracking and programs | Sole authority for validity, identity compatibility, exact arithmetic, methodology, context precedence, eligibility, legal transitions and reasons. Inputs are immutable snapshots. | Typed, bounded decisions and proposals with explicit storage lifetimes. No I/O, clock, generated IDs, cache or implicit acceptance. |
| Reusable library workflows in Zig | Own joins across prescription, execution, actuals, occurrence, review and next input. Own temporary results only. | Compose existing rules once in workflows or the owning protocol. Return checked mappings, exclusions and proposed changes. Require caller policy where outcomes legitimately vary. |
| Native C and raw WASM | Own runtime resources and transport validation. WASM delegates to the same dispatcher. | Keep ABI v2 lifecycle and executor. Version payloads, map fields and statuses, expose discovery and bounds. No training decisions during translation. |
| Language bindings | Own runtime lifetime, encoding, representability, typed narrowing and local builders. | Offer an initialized typed path to shared decisions. Preserve synchronous legacy contracts. Keep errors specific to the requested operation. |
| Higher-level library conveniences | Own temporary handles, queues, shorthand, cached views and retry orchestration within a host session. | Compose public operations and explicit persistence capabilities. Publish cache changes after successful commit. No independent progression, scheduling or eligibility rules. |
| Optional adapters | Own database transactions, scoped receipts, migrations, conflict detection and durable compare-and-set. | Implement declared capabilities and report unsupported operations before mutation. Keep SQLite, IndexedDB and platform lifecycle optional. |
| Consumer applications | Own authoritative stored snapshots, tenant selection, IDs, time, catalog choices, enrollment, consent, presentation and recovery policy. | Supply explicit inputs, select proposals, commit through a repository and retain audit history. Authentication and authorization remain host duties. |

### Decisions that hold the layers together

1. **Separate three records.** Freeze the accepted prescription and its context.
   Keep revisioned actuals, including unplanned work. Derive eligible evidence
   for a specified purpose from both. A tracked terminal workout may exist without
   a published programming history row or a successful evaluation. Exports must
   say which projection they contain.
2. **Separate three decisions.** Resolving a scheduled turn, accepting exercise
   state and accepting a volume overlay have distinct identities and revisions.
   A skip can consume a turn without a performance. Declining a change records
   review without advancing that lane. An unreviewed proposal stays pending.
   Neither a completed workout count nor a cursor proves adherence.
3. **Make review replayable.** Bind each review to scope, instance and occurrence
   where applicable, prescription and method version, lane, workout revision,
   evidence references, evaluation identity and source state revision. Record
   selected and declined decisions separately. Exclude already reviewed evidence
   from another advancement for that same decision stream. Preserve it for other
   uses such as volume and trends. Use explicit sets of references for gaps and
   backfills. Missing lineage yields an unknown result requiring host resolution.
4. **Prepare, then publish.** A pure result can check a supplied revision. Only
   a guarded write can establish freshness. Bind a scoped operation ID to the
   original intent and result before reconstructing mutable inputs on retry.
   Commit related records together or persist recoverable progress with stable
   IDs and explicit pending status. Never advertise atomicity for a sequence of
   independent callbacks. A failed evaluation cannot erase performed work.
5. **Pay for compatibility deliberately.** Separate versioned planner models cost
   fixtures and temporary duplication. A universal cursor would corrupt old
   replay. Keep existing counters, fingerprints, statuses and aliases readable.
   Use explicit opt-in for changed meaning. Reject unprovable conversions.
6. **Limit crossings.** Prefer one bounded visit or window to per-field calls.
   Keep simple builders local under parity tests. Shared decisions go directly
   into typed Zig, with no interim TypeScript implementation. Avoid a new verb
   when an existing result can convey the fact compatibly. Additional schemas
   and tests cost maintenance but let independent clients decode failures and
   resume without copying browser code.

## Execution rules

Each package below is a separate session. Read the cited audit sections, current
callers, closest AGENTS.md and [engineering style](../development/engineering-style.md).
Start with a reproducer. Dependencies below are hard prerequisites, not a demand
to serialize unrelated packages. Parallelize independent contracts. Integrate
changes to shared dispatcher, declarations and fixtures sequentially.

For each shared operation, deliver the typed Zig entry, versioned existing
executor route for C and WASM, initialized npm method, a migrated caller and
equivalent success and failure fixtures in the same package. Typed-only work
and local fixes are explicitly identified. Compare facts, reasons, paths,
ordering, provenance and unchanged inputs. Require byte equality only where
promised. Preserve legacy replay cases separately. Test bounds, allocation
failure, repeated sizing, short buffers and disposal. Record payload size, peak
live storage, retry count and calls per visit for new crossings. Reject unbounded
history scans and unexplained per-set crossings.

For each public change classify compatibility, update applicable schemas,
declarations, discovery, fixture snapshots, contract docs, changelog, migration
instructions and release metadata together. Never edit released migrations.
Run the named leaf steps below with `zig build`, then `zig build check` before
merge. For shared changes include `test-c-api`, `wasm`, `test-typescript`
and `test-npm-clean`. The wasm step runs raw conformance cases. Review the diff
independently for stale state, scope leaks and compatibility. Record revision,
commands, outcomes, migration and remaining limits against the package here.
A failed gate leaves the package open.

## Phase 1 — Stop silent loss and partial writes

### S1 · Portable import and export safety · C1, R6, Z11, Z16

**Depends on** nothing. In `packages/persistence-indexeddb`, compare store,
count, conflict and export coverage against `portable/protocol.zig` and SQLite.
For accepted program recommendations, progression states and program states,
implement exact round trips where supported. Otherwise reject the entire
affected operation in both preview and execution before any deletion or write.
Protect existing destination data on replace. Consumers retain originals until
verified and surface unsupported collections. Document recovery from a retained
source for previously incomplete imports. Missing data cannot be reconstructed.

**Accept and verify** with `test-portable`, `test-persistence-indexeddb` and
`test-persistence-sqlite`. Replay `tests/zig/portable/mixed-v1.json` plus a
nonempty program-state case. Compare scoped keys, counts and values after
reopen. Cover merge, replace, duplicate keys, cross-scope references, malformed
metrics, versions, unsafe JS integers, destination races and aborted transactions.
Compare shared validation issues separately from adapter conflicts. Preview
writes nothing. Refusal leaves the complete destination unchanged.

**Implementation record · 31 December 2026 · working tree based on `4499c78`.**
Reproduced C1 on the baseline. The adapter accepted the mixed fixture but
omitted the counts and exported neither the recommendation nor its two states.
IndexedDB schema 7 adds three scoped stores and a history lookup index.
Preview checks incoming keys read-only. Execution rechecks the private request
snapshot against the destination in the write transaction. Replace uses scoped
ranges across all stores. The upgrade preserves existing rows. See
[recovery instructions](../persistence/portable-data.md#recover-an-incomplete-indexeddb-import)
for earlier losses. Retain the source through verified re-export.

This is an adapter correctness fix and forward-only private schema upgrade.
Portable v1, SQLite, Zig, C, WASM and npm engine interfaces already support the
records. No new crossing or revised architectural decision was needed. The PWA
uses separate journal backups and its Lab retains the source for engine checks.
The regression corpus checks shared issues separately from adapter conflicts
and unsafe JS numbers. Invalid decimal syntax fails at the runtime boundary
before a plan is available. IndexedDB reports a decimal issue.

**Verification passed.** After the sandbox denied npm cache writes, reran
`zig build test-portable test-persistence-indexeddb test-persistence-sqlite check`
with cache access. The fake IndexedDB suite covers upgrade, reopen, scoped
merge and replace, invalid inputs, competing writes and abort rollback.
`node tests/e2e/run.mjs local athlete-storage` passed all 15 desktop Chromium
cases including offline resume, migration and recovery. Installed-device
qualification remains separate.

S1 resolves dropped collections (C1), import parity for these rows (R6),
destination rechecks (Z11) and JS integer safety on import (Z16). S3 owns directional capacity. V1 and P-B retain restore work.
Q1 still requires independent transfer replay.

### S2 · Atomic quick log · C2, R4, Z9

**Depends on** nothing. Replace the two durable calls in CLI `changeSet` with
one optional SQLite transaction over add if needed, log and receipts. Use
tracking decisions and preserve successful revision increments. Look up the
user operation before generating defaults or rereading the current revision.
Store resolved IDs and time with the result. Compare original supplied intent
on replay. Scripts reuse the same explicit command ID for retries.

**Accept and verify** with `test-persistence-sqlite` and `test-caudex-cli`.
Reproduce C2 in separate processes. Lose the response after commit, retry after
further edits, change only set ID, omit generated fields, reject the second
command and inject a crash between writes. Identical intent recovers the first
result once. Conflict, stale revision or failure adds no set, revision or
success receipt. Exercise existing-set logging too.

**Implementation record · 31 December 2026 · working tree based on `4499c78`.**
Reproduced C2 across CLI processes. The original retry conflicted and changing
only the set ID advanced revision 4 to 5 despite exit 6. A rejected load also
left an extra set. The CLI now calls SQLite `replayQuickLog` before inference,
time and set ID generation. `quickLog` checks again under `BEGIN IMMEDIATE`,
uses the same tracking decisions as individual set edits and saves the final
workout and both applicable receipts together. New sets advance twice and
existing sets once. Replays return the first snapshot with disposition
`replayed` and leave later edits intact.

This additive SQLite API and CLI correctness fix resolves R4, C2 retry safety
and the quick-log part of Z9. No decision, schema migration, engine crossing,
PWA change or batch semantics change was needed. Use the same explicit command
ID and preserve omitted options on retry. Inspect pre-upgrade logs manually.
Older receipts lack original intent and snapshots. Each new operation retains
a bounded snapshot (64 MiB maximum) in the existing local receipt table.
Portable v1 does not transfer these receipts.

**Verification passed.** `zig build test-persistence-sqlite test-caudex-cli`
and `zig build check` passed with compiler cache access. Tests cover lost
responses, changed defaults and input, subsequent edits, stale writers, invalid
metrics, legacy conflicts, an aborted final receipt and a child process exiting
between receipt writes on macOS. `node tests/e2e/run.mjs local athlete-storage`
passed all 15 Chromium cases. Installed-device qualification remains separate.

B4 can use S2 retry examples. V4 still needs V1 and V3.
Q1 retains independent replay.

### S3 · Transfer size contract · C1, Z16

**Depends on** nothing. Align portable documentation, C/WASM status reporting
and npm guidance with the 4 MiB document limit and 1 MiB executor output cap.
Expose directional limits and an explicit size failure. A valid import cannot
promise re-export through that route. Require transfer callers to check capacity
or retain the original before relying on a round trip. Preserve existing valid
imports and direct adapter paths. Never split replace into independent writes.

**Accept and verify** using `test-portable` and shared boundary tests with C1's
1,000 and 3,000 rows, exact byte edges including envelope overhead, multibyte
text and repeated sizing. Distinguish insufficient caller capacity from a hard
limit. No truncated success or destructive fallback.

**Implementation record · 31 December 2026 · working tree based on `4499c78`.**
Replayed C1 through WASM. Both import plans fit in 443 bytes. The 1,000-row
export returned 388,537 bytes. The 3,000-row document (1,164,494 bytes)
exceeded the result cap on every sizing call. The shared executor now reports
oversized envelopes and compact payloads as ABI v2 status 8 instead of 3.
Keep status 6 for hard output refusal and retry only 7. Both hard failures
return zero required bytes and no result. The C header and npm
`portableTransferLimits` publish [directional limits](../persistence/portable-data.md#transfer-capacity).
Update exhaustive status switches. npm checks envelope size before allocation.

S3 resolves C1 capacity reporting and the byte-limit portion of Z16. No new
crossing, schema, migration or architectural decision was needed. The Node
handoff retains its state through checked export and restore. The PWA Lab
retains its input and journal backups use a separate path. Direct adapter
transfers are unchanged. Keep the original until verified and never chunk
replace. B2 and V2 retain representation work, Q1 retains
independent replay and L8 still depends on Q1 for larger transfers.

**Verification passed.** After sandbox cache denials, ran
`zig build test-portable test-c-api wasm test-typescript test-npm-clean check`
with cache access. Coverage includes exact envelope, compact import and wrapped
result edges, multibyte text, short buffers, repeated sizing and runtime reuse.
`node tests/e2e/run.mjs local athlete-storage portable-journey developer`
passed all 20 desktop Chromium cases. Installed-device qualification remains
separate.

## Phase 2 — Make the public contract reliable

### B1 · Discoverable operations and decodable payloads · C6, C8, C9

**Depends on** nothing. Reconcile `src/discovery.zig`, dispatcher, schemas and
guides. Check the six missing ranking, substitution, volume and portable verbs
against executable fixtures. Publish an offline operation index linking request,
result, nested versions, bounds, errors, examples and actual binding availability.
Repair all five workflow references. Ship resolvable schemas with native artifacts
and npm tracking/workflow exports. Type the eleven generic tracking alternatives
and prescription payloads with a compatibility path for existing callers.

**Accept and verify** with `test-c-release`, `test-npm-clean` and shared tests.
Resolve from both declared IDs and installed paths with network disabled. Compare
registry and executable set in both directions, including nested adaptive
operations separately. Compile representative valid and invalid commands.
Move examples to one documented route per task. Explain top-level, runtime,
workflow and program handles, type-only /runtime and discovery aliases.
Keep discovery descriptive and separate from permissions.

**Implementation record · 31 December 2026 · working tree based on `4499c78`.**
The baseline registry omitted six working operations. The executor now
switches exhaustively on `caudex.discovery.ExecutionOperation`. Discovery
preserves the original 22 entries in order and appends ranking, substitution,
both volume queries and both portable operations. The [offline index](../contracts/operation-index.md)
maps all 28 envelope tags and separately exercises all 11 adaptive tags.
It links concrete requests and results where standalone schemas are absent.
Two classic planning operations remain raw-only on the initialized npm
interface. Structural helpers retain their own contracts. Discovery never
grants permission.

Native and npm packages carry the index, 33 schemas and 46 example files.
Five workflow references now resolve from both IDs and installed paths.
Prerelease stems exposed truncation of nested paths beyond 100 bytes, fixed
using the USTAR prefix field. The npm package exports the index and eight
additional schema paths. TypeScript now describes preset metadata, all 19
commands and original prescriptions. Generic record callers should
[check command construction or narrow stored JSON](../contracts/tracking-v1.md#typescript-migration).
The declaration tightening is source-sensitive. Existing JS calls, wire
versions and ABI signatures are unchanged. No new crossing or revised
architectural decision was necessary.

B1 resolves C6 and the entry guidance and schema distribution portions of
C8 and C9. B2 can publish diagnostics. B3, B4 and P-A remain independent.
B4 retains standalone consumer instructions and CLI readback. Q1 still
requires independent replay. Wider distribution stays with L9.

**Verification passed.** With cache access after the sandbox denied compiler
cache writes, ran
`zig build test-c-release test-c-api wasm test-typescript test-npm-clean test-release-workflow check`
and repeated `zig build test-npm-clean`. Host linking covered Apple Silicon
macOS. Tests checked registry equality, nested tags, executable examples,
installed references and positive and negative TypeScript cases.
`node tests/e2e/run.mjs local developer journal active-journey adaptive-journey portable-journey athlete-storage`
passed all 30 desktop Chromium cases. Installed devices remain unqualified.

### B2 · Diagnostic authority and representation · A4, E4, Z4, Z16, C7

**Depends on** B1 for publication. In `src/c_api.zig`, typed validators and
npm `src/index.ts`, preserve stable issue code, severity, path, rule, source
and workout/lift/lane identity with deterministic precedence. Separate runtime
failure, malformed transport, domain rejection, infeasibility, exhausted search
and stale writes. Fix the composition failure variant. Narrow adaptive results
locally, retaining trace and conflicts. Retire semantic preflight only after
direct and persisted calls agree. Keep shape and safe-number checks before
encoding, define exact decimal and integer ranges on input and output, and
version any wider representation.

**Accept and verify** through shared tests and `test-npm-examples`. Exercise
schemaVersion 999 composition, duplicate lane plus wrong method, invalid later
state, incompatible history, disposed runtime, scale and safe-integer edges.
Every returned variant matches its declaration. Browser and Node callers branch
on structured reasons. Remove trial recommendations only with V2's replacement.

**Implementation record · 1 January 2027 · working tree based on `4499c78`.**
Reproduced C7 with an initialized package. An incomplete composition with
`schemaVersion: 999` returned recommendation metadata. It now returns
`invalid.code`. A complete request with an unsupported version retains the
separate version diagnostic. Infeasibility, exhausted search, runtime failure
and persistence conflicts remain separate outcomes.

The [v1 execution envelope](../contracts/operation-index.md#diagnose-a-rejected-request)
accepts the optional `diagnostics` flag for both recommendation and evaluation
families. Existing raw clients retain their status codes. Update npm and its
WASM together. The binding opts in automatically, checks shape and safe integer
representation, and delegates profile, lane, capability and progression
validation to Zig. Direct and persisted recommendation failures agree.
A duplicate lane wins over an unknown method on the same slot. Method
diagnostics retain the selected workout and exercise with the rule and
lane where applicable. The [typed and wire contract](../contracts/issues-and-explanations.md#programming-diagnostics)
describes ownership and migration. Adaptive TypeScript results narrow by
operation and retain trace, conflicts and failure alternatives. Decimal
scale is bounded to 18. No wider integer encoding was introduced.

The [mixed-load fixture](../../fixtures/operations/incompatible-history-v1.json)
used 1,416 compact request bytes and 618 response bytes in a fresh WASM
instance. Linear memory grew from 1,507,328 to 13,107,200 bytes, a capacity
measurement rather than a live allocation count. The existing crossing used
one sizing call and one exact fill. No new call per set or visit was added.
The PWA retains trial recommendations for incompatible history pending V2.
Malformed transport and unrelated configuration errors no longer start that
filter. V2 owns partition, conversion and lineage. V3 owns reviewed evidence.

B2 resolves E4, Z4, the narrowing part of Z15, the diagnostic part of A4
and the current representation and error portions of Z16 and C7. No approved
decision or dependency changed. B3 is next in plan order. B4 and P-A remain
independently ready. P-C and V1 are unblocked. P-B still requires P-A and
P-D requires both P-C and B3. V2 still requires V1 and P-B.

**Verification passed.** After restoring compiler cache access, freeing
disk space and refreshing stale Zig manifests, ran
`zig build -j3 test-c-api wasm test-typescript test-npm-clean test-npm-examples check --summary failures`.
Covered allocation failure, short buffers, deterministic sizing, method
precedence, later state errors, direct and persisted history, safe input and
output limits, disposal and packed declarations. An intermediate browser
run caught a changed unsupported-version path. Restored the legacy `/`
and reran `node tests/e2e/run.mjs local --output /private/tmp/caudex-b2-playwright`.
All 166 desktop Chromium cases passed. Installed-device qualification remains
separate.

### B3 · One implementation for equivalent policy · Z5–Z7, E5, C8

**Depends on** nothing. Typed-only consolidation in `src/programming.zig`,
`src/program_planning.zig` and methodology modules. Compare initialization,
priority/date fallback, setup rejection and RPE assembly in `src/c_api.zig`.
Delegate proven common rules, preserving route-specific provenance. Keep
synchronous factories, parsing and catalog search. Add a local meters builder
and migrate the browser seconds workaround. Specify canonical semantic ordering
before candidate truncation in the picker. Preserve locale display separately.

**Accept and verify** with `test-exercise-catalog`, `test-typescript`,
`test-c-api` and npm examples. Compare top/backoff ordering, rounding, references,
kg/lb preset expansions, effort endpoints, conflicting policies, zero and
overflow. Test punctuation, mixed case, duplicate muscles, alternative setups,
missing facts and capability flags. Preserve intentional differences between
catalog search and engine eligibility. No new runtime call for a field.

**Implementation on baseline `4499c78` (1 January 2027).** Before B3,
reversing search input changed which exercises reached the ranking limit.
Exact matches, preferred exercises and remaining matches now use ascending
UTF-8 ID order within each group before the 2,047-candidate cut. Substitution
reserves the last slot for the original exercise. Display order stays local.
Catalog inventory search still needs setup evidence. Generic eligibility
still permits absent constraints.

Classic instantiation uses typed initial state and preserves the original
definition reference and strategy state. Classic and authored dates share
one calendar check. Validation, materialization and wire projection share
item-over-role-over-block precedence. Direct composition retains its
100/50/25/1 defaults, distinct from authored objectives. Shared selection
checks distinguish missing kit from a restriction removing the last viable
setup. Single and mixed RPE routes share set assembly and retain their own
explanation references, metadata and fingerprints.

The additive npm `meters` export replaces the template editor and restore
workaround. Existing distance objects need no migration. Preset vectors
check the same five-unit increment separately in kg and lb against Zig.
No new executor operation, runtime crossing, schema or persisted version
is needed. B3 resolves Z5, Z6 and the ordering, parity and distance portions
of Z7, C8 and E5. No decision or dependency changed. B4 is next. P-A, P-C
and V1 are also ready. P-D still needs P-C. Ten packages remain through Q1,
followed by the nine L packages.

**Verification passed.** After refreshing generated Zig caches and fixing
a shadowed test variable, ran
`zig build -j3 test-exercise-catalog test-methodology-factories test-typescript test-c-api wasm test-npm-clean test-npm-examples check --summary failures`.
C, WASM and TypeScript reported identical conformance fingerprints. The packed
examples exercise both sides of the picker limit. Ran
`node tests/e2e/run.mjs local --output /private/tmp/caudex-b3-playwright`.
All 167 desktop Chromium cases passed, including exact meter targets through
save, reload and start. Installed-device qualification remains separate.

### B4 · Independent consumer entry and CLI readback · C2, C5, C8, C9

**Depends on** S2 for retry examples. Fix `examples/c/README.md` artifact path
and fixture argument, both Zig guides' separate SQLite dependency and CLI
`program_commands.zig` JSON branches. Provide version-compatible detailed
history with membership, set ID, status and actual metrics including units.
Document batch per-item failures and existing aggregate exit behavior. Require
scripts to inspect each outcome. Label program commands as previews without
durable enrollment and distinguish tracked history from published history.

**Accept and verify** with `example-c`, `test-zig-package`, `test-cli-programs`
and `test-caudex-cli`. Run printed instructions verbatim in isolated consumers.
Log, restart, read and correct a repeated exercise. Parse JSON for completed,
skipped, partial and unrelated results and a mixed-success batch. Preserve
existing text and exit contracts. No TUI scraping or private table access.

**Implementation on baseline `d160f78` (1 January 2027).** Reproduced
missing sets on fresh-process history detail and prose for partial and
unrelated JSON previews. The CLI now projects ordered set IDs, status and
actual metrics with exact amount strings and units from each tracked
membership in `caudex.history.show`. The additive v1 field is `sets`.
Use membership and set IDs for correction, even when exercise IDs repeat.
Summary commands and human output are unchanged. Tracking finish and
correction still do not publish programming history.

All six completion inputs now produce JSON in JSON mode. Only an advancement
proposal has `nextState`. The other outcomes report host policy required or
no change, with the planner's reason. Program previews do not enroll athletes.
Batch scripts must check every record, count and process exit. A returned
item error can precede successful replay and aggregate exit 0.

The C guide uses the host bundle and its fixture. Both Zig guides use
separate staged core and SQLite dependencies. The clean package test now
builds and runs both guide examples. This resolves C2 automation and the
readback, entry and guide portions of C5, C8 and C9. No shared operation,
ABI, storage format, PWA behavior or approved decision changed.

**Verification passed.** Ran
`zig build -j3 example-c test-zig-package test-cli-history test-cli-programs test-caudex-cli check --summary failures`
and `zig build -j3 example-c test-c-release package-zig --summary failures`.
On Apple silicon macOS, compiled the standalone C example with the staged
archive and ran the bundled request. Its fingerprint matched conformance.
Ran both printed Zig examples in a fresh Zig 0.16.0 project. SQLite opened
and the recommendation returned eight reps at 45.0 lb. Ran the first workout,
correction, summary and batch examples in a temporary CLI database. Focused
CLI tests also verified a skipped set with empty actuals and an unchanged
sibling membership after correction. Packed browser examples passed in
`check`. The desktop Playwright run remains the B3 baseline.

P-A is next in plan order. P-C and V1 are also ready. P-B needs P-A,
P-D needs P-C and L9 still needs Q1. Nine packages remain through Q1,
followed by nine roadmap packages.

## Phase 3 — Establish compatible planning inputs

### P-A · Planner identity and parity baseline · Z1–Z2, C4, R2

**Depends on** nothing. Freeze synchronous `programs.ts`, classic
`src/program_planning.zig`, compiler, lifecycle and recipe cases separately.
Produce a versioned mapping table for definition fields, defaults, text encoding,
choices, hybrid overrides, phases, priorities, block rollover, counters and
terminal states. Mark each mapping exact, explicitly convertible or unsupported.
Keep JS sorted JSON and UTF-16 references, normalized authored references,
frozen recipes and request fingerprints distinct. No stored cursor migration.

**Accept and verify** with `test-program-planning` and raw WASM fixtures.
Replay completion then skip, occurrence overrides, non-ASCII labels, reordered
keys, omitted defaults, rename and budget changes. Record consumed turns and
actual completions independently. A non-equivalent fixture cannot be used as
a parity assertion. Consumers persist model and version with new records.

**Implemented 1 January 2027 against `62494a3`.** The
[v1 mapping](../contracts/planner-identity.md) records the identity and replay
baseline for Z1–Z2, C4 and R2. Structural tests pin sorted UTF-16 references,
overrides, priorities and block transitions. Typed classic and lifecycle tests
separate two consumed turns from one performance. Raw WASM pins classic,
authored and frozen recipe behavior independently, including changed labels,
defaults and budgets. The classic executor projects a completion-only count
after typed advancement. This refines C4 without changing the decision to
keep models separate.

New guided plans and authored and library rotation receipts persist the model
and version outside the definition. Restore rejects conflicting tags and keeps
untagged legacy records unchanged. No cursor migration, public operation,
crossing or change to planner semantics. No decision or dependency changed.

**Verification passed** with Zig 0.16.0 at `zig build test-program-planning check`
and `zig build wasm`. The raw recommendation case also distinguishes reordered
request payloads from identical results. All 46 Chromium cases passed with
`node tests/e2e/run.mjs local training.spec.mjs authored.spec.mjs` after granting
the package build access to the npm cache.

P-B is next with both prerequisites met. P-C and V1 remain independently
ready. P-D awaits P-C and L1 still requires P-B and Q1. Eight packages
remain through Q1 and nine on the subsequent roadmap.

### P-B · Checked occurrence and restore · P2–P3, R2, Z1–Z2, Z11–Z12, C4–C5

**Depends on** P-A and B2. In `src/programs`, classic planning and workflows,
validate saved definitions, instances, terminal cursors, lanes and pending
proposals without generating a session. Check legal successors against supplied
definition, occurrence, disposition and revision. Expose existing classic
instantiate/resolve/propose routes in initialized npm. Supply outcome-aware
proposal and acceptance for authored and recipe visits independent of feasible
work. Return an occurrence record and any dependence on future observations.
Use the exact legacy validator for TS-only shapes pending L1. Label unverifiable
records and block automatic advancement.

Migrate `athlete.js`, `authored.js`, `program-state.js` and `store.js` away
from fake sessions and completion-as-miss. Reject identity substitution on kit
change. Require explicit restart where compatibility is unproven.

**Accept and verify** with `test-program-planning`, `test-workflows` and browser
restore tests. Skip with no catalog or history, reload a finished run, forge a
successor, change schedule shape, replay stale acceptance and restore pending
volume decisions without rejecting them. No fabricated performance, duplicate
turn, reset without consent or alteration of legacy counters.

**Implementation record · 1 January 2027 · working tree based on `3609e08`.**
P-A and B2 satisfied both prerequisites. P-B resolves P3 and R2, closes the
unsafe reference replacement in P2 and covers the planning portions of Z1,
Z2, Z11, Z12, C4 and C5. No architectural decision or dependency changed.

Classic Zig validates a reachable cursor from the revision without replaying
each turn. The [executor](../contracts/operation-index.md) checks the full
wire occurrence and successor, retaining completion-only counts. The
initialized package exposes classic instantiation, resolution, proposal,
restore and acceptance. Guided plans keep the exact synchronous structural
model and use checked acceptance. The old two-argument helper remains
available to existing clients that only need a local consistency check.

[Program visits](../contracts/declarative-programs.md#restore-and-resolve-a-visit)
share compiler and library validation, readiness selection, disposition and
successor checks. The PWA saves the proposal metadata alongside its existing
successor and retains rolling evidence. A miss requires no prescription or
performance. Restore checks visit order, lane state and pending volume
without applying a decision. Legacy deterministic receipts can reconstruct
a proposal. A legacy rolling visit without evidence is labelled unverifiable
and can only be held if pending. Deleted definitions leave history only.
Changing kits requires an explicit new run. No automatic cursor or lane
conversion. The Node authoring example also uses checked acceptance.

**Crossing measurements.** Compact fixture request/result bytes and peak
live native debug allocator backing bytes, measured over sizing and exact
fill with Zig 0.16.0 on arm64 macOS, excluding caller buffers:

| Operation | Request | Result | Peak bytes |
| --- | ---: | ---: | ---: |
| `validateProgramSnapshot` | 856 | 32 | 6,160,992 |
| `programVisit` (recipe skip) | 252 | 1,306 | 6,377,138 |
| `acceptProgramAdvancement` | 2,143 | 239 | 6,160,992 |

All three returned to zero backing bytes after disposal. In fresh WASM
instances the corresponding linear memory capacities reached 12,976,128,
13,238,272 and 13,107,200 bytes from 1,310,720. One sizing call and one
fill per operation, zero retries. One new visit call checks a prepared
completion or saved receipt. An explicit skip or replay of an older receipt
uses two (propose and accept). No per-set crossing. Rolling history still
uses the existing catalog lookup pending L2.

**Verification.** `zig build test-program-planning test-workflows test-c-api wasm test-typescript test-npm-clean check`
and the Chromium training, authored, guided retry and journal cases cover
terminal restore, low-budget skips without history, stale state, forged
proposals, lanes, pending volume, explicit restart and offline reload.
The first browser pass caught an omitted versus null field comparison.
Typed validation now checks the supplied successor directly. The architecture
scan also caught a time namespace reference in calendar arithmetic. The
validator now uses the same day length as the timestamp parser.
After fixing an unavailable documentation link in the standalone C bundle
and freeing local build cache space, `zig build check --summary all` passed
all 133 steps and 521 tests. All 83 Chromium cases passed with
`node tests/e2e/run.mjs local training.spec.mjs authored.spec.mjs athlete.spec.mjs athlete-storage.spec.mjs backup-integrity.spec.mjs journal.spec.mjs --workers=4`.

P-C is next in plan order. V1 is independently ready. P-D awaits P-C,
V2 awaits V1, L1 awaits Q1 and L2 awaits P-D and Q1. Seven packages
remain through Q1 and nine on the subsequent roadmap.

### P-C · Effective training context · Z3, C4

**Depends on** B2. Expose `src/athlete_profile.zig` resolution for profile,
program, session and request with source attribution, goal identity and issues.
Specify absence, clear and replace distinctly in the new contract. Preserve
legacy empty-list behavior by route. Use the same typed resolution for equivalent
recommendation inputs. Migrate initialized callers to the resolved snapshot.
Keep editor diffs, revision assignment and synchronous compatibility helpers local.

**Accept and verify** through shared tests. Compare absent, empty and explicit
clear readiness, duplicate gear, conflicting deltas, required/excluded overlap
and custom goals. Check owned result cleanup and equal tokens with differing
content. A token alone cannot certify identical inputs.

**Implemented against `b217ad4`.** P-C resolves Z3 and the context portion of
C4. No architectural decision or dependency changed. The additive v1
`resolveTrainingContext` operation and initialized npm method use the same
typed resolver and goal IDs as recommendation dispatch. The query reports
goal and readiness sources even when a legacy recommendation omits them.
The first issue identifies its field or merged context. A profile-required
exercise excluded by another layer now fails the same overlap check as the
reverse order. Existing recommendation wire formats and the ABI are unchanged.

Migrate initialized consumers to the [snapshot query](../athlete-profiles-and-training-context.md#query-contract-and-migration).
An absent or empty readiness list inherits, a nonempty list replaces and
`clearReadiness: true` explicitly clears. The synchronous helper still treats
an empty request list as a clear. Equipment replacement keeps first occurrences.
Profile identity and revision alone cannot establish content equality.
The guided PWA queries once per generation before composition. Lab uses the
query directly and for its adaptive goal example. Neither adds a per-set call.
Profile editing, revision assignment and local compatibility helpers stay local.

Measured the checked-in envelopes including trailing newline with Zig 0.16.0
on arm64 macOS. Native peaks count live debug allocator backing bytes excluding
caller buffers. Each fixture used one sizing call, one exact fill, zero retries
and zero backing bytes after disposal. Fresh WASM memory started at 1,310,720
bytes. Capacity is distinct from live storage.

| Fixture | Request bytes | Result bytes | Native peak bytes | WASM capacity bytes |
| --- | ---: | ---: | ---: | ---: |
| Four layers | 450 | 930 | 6,029,920 | 12,845,056 |
| Required/excluded conflict | 246 | 177 | 5,898,848 | 12,779,520 |

**Verification passed.** After retrying with compiler cache access,
`zig build test-c-api wasm test-typescript test-npm-clean` passed.
`zig test src/athlete_profile.zig` passed 16 tests including allocation
failure injection. `zig build check --summary all` passed all 133 steps
and 527 tests. Shared fixtures cover sizing, short writes and success and
conflict results. The loader checks disposal, explicit clearing, duplicate
gear, conflicting deltas and changed content under equal tokens.
All 76 Chromium cases passed with
`node tests/e2e/run.mjs local developer.spec.mjs lifecycle.spec.mjs athlete.spec.mjs library.spec.mjs journal.spec.mjs equipment.spec.mjs training.spec.mjs adaptive-journey.spec.mjs --workers=4`.

P-D is next with B3 and P-C complete. V1 is independently ready. V2 still
needs V1. L1 awaits Q1 and L2 awaits P-D and Q1. Six packages remain through
Q1 and nine on the subsequent roadmap.

### P-D · Feasible prescriptions · P1, Z7, Z12, C8

**Depends on** P-C and B3. Exercise existing inventory, equipment and adaptive
load bindings first. In the typed planner expose selected setup, equipment
scope, requested and effective load and rejection reasons before finalizing
targets. Migrate `equipment.js` and rotations off floating-point post-processing
for represented setups. Report unsupported grids explicitly. Keep manual
actuals, inventory selection and display units available independently.

**Accept and verify** with `test-exercise-catalog`, shared cases and browser
equipment tests. Cover finite machine steps, minimum, ceiling, ties, assistance,
plate aliases, kg/lb, alternatives and unavailable gear. Check duration,
explanation and tracked target agree. No mutation of an old prescription.

**Implemented on parent `4a5513d` (2 January 2027).** P1 and the
feasibility portions of Z7, Z12 and C8 are resolved. The existing adaptive
`load_equipment` machine binding correctly selected 12 kg from 6, 9 and
12 kg for a 30 kg request. It requires a finite step count and a single
unit. Collection steps may have no upper bound, limits may be continuous,
and a kg lane can use lb equipment. Enumerating an arbitrary finite stock
would change those prescriptions.

The additive [adaptive v1 visit operation](../contracts/adaptive-volume.md#visit-load-planning)
therefore uses exact grid arithmetic in Zig. One ordered decision per
requested metric carries scope, requested and effective amounts and reason
with the selected setup. Guided and independent recommendations, authored
visits and library rotations share the same finalization step. It preserves
set counts, repetitions, rest and duration. The host retains the draft and
applies decisions only to new targets. Fixed conflicts fail before tracking.
Adjusted proposals retain source metadata and mark draft fingerprints
unresolved for the new values. Full lineage remains V2. Inventory choice,
progression increments, display and actuals stay independent.

The shared fixture measured 295 input and 212 output bytes, one additional
visit call, one normal sizing retry and 12,976,128 bytes peak WASM linear
memory including the runtime in a fresh instance. Repeated sizing and a
211-byte buffer returned the same required size. Tests exercise allocation
failure, aliases, ties, scopes, mixed units and explicit refusal.

**Verification.** `zig test src/inventory.zig`, `zig test src/load_plan.zig --test-filter visit --global-cache-dir .zig-cache/global`,
`zig build test-exercise-catalog test-c-api wasm test-typescript test-npm-clean -j2`
and `zig build check -j2` passed. The P-C Chromium command above passed
all 76 tests. The library grid test also passed with explicit checks on
stored decisions, duration and tracked loads.

V1 is next. V2 requires V1, V3 follows V2 and V4 follows V3. L2 and L5
now await Q1. Five packages remain through Q1 and nine on the later roadmap.

## Phase 4 — Make a visit replayable

### V1 · Read-only validation and correction · R1, R3, E5, Z11, C5

**Depends on** B2. Reuse tracking and workflow checks for public templates,
exercise facts, active, paused, terminal and history-only documents. Validate
scope, catalog and optional completion by canonical value. Add a pure completed
set correction producing revised actuals and projection using
`tracking.validateCorrection` and SQLite behavior as references. Preserve
originals, reject unsupported nested edits explicitly and identify superseded
revisions. Keep receipts durable outside Zig.

Replace discarded transitions, volume probes and manual tracked mutation in
browser restore/corrections and validate npm reload. Retain legacy history-only
editing under its explicit host rules without inventing tracking provenance.
Keep stricter draft constraints in the editor.

**Accept and verify** with `test-tracking-contract`, `test-workflows`,
`test-persistence-sqlite` and browser backup tests. Exercise reordered keys,
changed metrics, wrong scope, repeated exercises, maximum revision, status,
side and segment restrictions. Validation consumes no command ID. Correct one
set, reload and compare native projection, audit values and untouched targets.

### V2 · Prescription lineage and evidence · A1–A2, A4, E1, E3, Z8, Z14, Z16, C3

**Depends on** V1 and P-B. In `workflows/root.zig` accept a tagged prescription
or execution source, explicit acceptance, catalog, scope, IDs and times.
Establish stable occurrence/item/membership/set links within one ownership
scope. Validate serialized identities across restarts. Reuse modification and
completion logic. Return lossless actuals separately from an eligible evaluation
view with original targets, exact conversion policy, source IDs and reasons for
excluded, ambiguous or missing evidence. Convert canonical evidence directly
in Zig with explicit historical identity maps. Preserve unknown context.

Migrate `training.js`, `history-input.js`, `volume-coach.js`, `plateaus.js`
and Node handoff away from positional joins, decimal reconstruction and retry
filtering. Keep representative-set choice and legacy aliases explicit in hosts.

**Accept and verify** with `test-workflows`, `test-npm-examples` and browser
edit tests. Serialize, reallocate and resume. Swap then re-add the same lift,
add a set to an existing member, edit load, skip, mix units and omit links.
Distinguish no eligible work from invalid data. Reject duplicate maps. No pointer
equality across documents, guess that missing gear means bodyweight, or loss
of excluded work. Test corrected observations in accepted occurrence order.

### V3 · Checked review and next input · A3–A4, R3, Z10, Z14, C3

**Depends on** V2. Compose lane carry and state acceptance in Zig. Validate
the review bindings above, current slots, state tag, exercise and method version.
Return an all-or-rejected selected patch, unchanged other lanes, reviewed
references and a bounded next-input partition with reasons. Keep explicit
feedback and volume consent independent. A correction marks dependent pending
decisions stale. Preserve prior decisions for audit and report unknown links.

Migrate mixed Zig and Node examples, npm application caches and browser guided
and authored folds off array order, latest-only filtering and private state
inspection. Preserve host choice of history window and explicit supersession.

**Accept and verify** with `test-workflows` and npm handoff tests. Preserve
C3's raw 65 lb × 8 → 9 → 10 reproduction. With the new continuation path,
the same reviewed completion alone leaves the next target at 9 after restart.
Test declined, pending and partial reviews, duplicate or reordered lanes,
incompatible methods, backfills, superseded revisions and genuinely new evidence.
A stale selection applies nothing. No global removal of history.

### V4 · Durable finish and recovery · R5, Z9–Z10, C5

**Depends on** S2, V1 and V3. Compose a pure terminal proposal with independent
conversion outcome. Pair evaluation with source scope and revision. In npm
`active-workout.ts`, `application.ts`, persistence examples and browser
`store.js`, demonstrate guarded publication or resumable stages for each start
kind, finish, projection, review and correction. Bind retries to stable inputs.
Discard aborted handles. Make explicit when a host calls
`appendCompletedWorkout` and how a corrected projection supersedes a stale one.
Keep CLI tracked-only completion and separate host-scope programming history.
Require explicit athlete isolation before publishing across these scopes.

**Accept and verify** with both persistence adapter suites, npm examples and
browser offline tests. Interrupt after each save, race tabs, retry changed
input, lose a response and fail conversion. Reopen in another process. Recover
one terminal record and at most one current projection, or show pending repair.
Never serve a stale projection as current, advance cache before commit or
assume parallel reads form a consistent snapshot.

## Phase 5 — Release decision

### Q1 · Independent replay · C1–C9 and all pre-release rows

**Depends on** all S, B, P-A through P-D and V packages. Migrate the public
walkthroughs and fixture runners to the supported paths. Run one fixed and one
adaptive visit through typed Zig, native C, raw WASM and packed npm. Exchange
serialized records between runtimes after a swap. Resume, re-add the original
exercise, finish twice under one receipt, decline one proposal, skip a turn,
correct evidence and prescribe again. Use a host receipt store around pure
calls. Compare lineage, exclusions, actual completions, accepted revisions,
next targets and explanation codes. Include old snapshots and explicitly
unsupported translations. Run S1–S3 refusal and recovery cases and B4's smaller
CLI scenario independently. A second consumer must need no browser internals.

**Accept and verify** with `zig build check-release`, isolated package tests,
the browser qualification cases affected by migrations and an independent
review of the compatibility diff. Record artifacts, versions, failures and
untested targets. Block release on silent loss, partial mutation, replay drift
for equivalent inputs or undocumented contract breaks. Keep W15 and actual
platform qualification open until their own evidence exists.

## Phase 6 — Subsequent roadmap packages

These packages are independent after their listed prerequisites. Apply the same
contract and verification rules. Investigation produces a recorded decision
with evidence before authorizing any new interface.

| Package and findings | Dependency, end state and consumer migration | Acceptance and task-specific verification |
| --- | --- | --- |
| L1 · Program configuration · Z1–Z2, C4 | After P-B and Q1, implement remaining structural v1-equivalent decisions in typed Zig and expose opt-in initialized resolution and checked acceptance. Move guided plans only for proven mappings. | Replay P-A through all surfaces and browser backups. Test hybrid choices, skipped counters, block end and stale revisions. Preserve synchronous v1 and require explicit re-enrollment for incompatible identity. |
| L2 · Recipe continuity · P2, Z12 | After P-B, P-D and Q1, expose usable kit facts and slot roles from the recipe library. Replace unrelated preset instantiation in rotations and Node. Offer checked carry/reset or restart. | Run program planning and npm examples with missing history, changed gear, budget and schedule. Frozen references remain reproducible. No lane crosses incompatible setups. |
| L3 · Reconciliation and reporting · E2, Z15, C8 | After V4 and Q1, bind existing Zig analytics, occurrence and snapshot queries. Replace plateau chart aggregation in progress-series. Keep labels and charts local. | Compare typed and packed paged results across 32 exposures, corrections, misses, timed and bodyweight sets. Verify whole-window totals, maxima, tie order, overflow, omissions, empty ratios, recorded versus recomputed and resolution versus completion time. |
| L4 · Active editing · P6, Z9 | After V2 and Q1, compose bounded replacement of remaining work in workflows where preserving actuals needs domain decisions. Migrate training and customization sequencing only. | Run tracking model and workflow tests for partial swaps, order, stale revision, indexed late failure and preserved identity. No committed prefix across chunks. |
| L5 · Editor feasibility · P5, Z13, C8 | After P-D and Q1, prototype retained-work fit with explicit rest, transition and setup inputs using duration and execution. Compare targets.js before migration. | Run planner fixtures at minute boundaries and partial swaps. Adopt only if two editor paths share semantics and distinguish missing evidence from infeasibility. |
| L6 · Fixed items · P4, Z13 | After L5, assess a versioned non-progressing compiler item against authored.js and a second authoring model. Keep placeholders isolated from authoritative claims pending decision. | Compare heterogeneous and timed sets, duration, credit, explanations and fingerprints. Require a compatible migration and no fictitious progression before adopting. |
| L7 · Correction impact · R3, Z10 | After V4 and Q1, inventory actual evidence coverage for a pure dependency query. Keep journal supersession policy local. | Replay corrections before and after review, missing provenance, deletion and backfill. Require exact affected references or explicit unknown. No automatic rollback. |
| L8 · Transfer capacity · C1 | After S3 and Q1, assess large-document transfer. Keep callers on documented routes pending evidence. | Measure memory and recovery at contract bounds before choosing larger output or atomic staged transfer. Verify replace under interruption. |
| L9 · Distribution · C9 | After B4 and Q1, assess a requested mobile target. Keep existing C integration guidance until qualified. | Require SDK linkage, loader, device restart and memory tests before claiming support. |

## Traceability and final dispositions

**Before** means implement before v0.2.0. **Later** means defer to the named
roadmap package. **Keep** retains current ownership. **Reject** rules out the
proposal under this plan. **Study** requires the named investigation before
deciding. Split rows distinguish independently actionable recommendations.
Package references give the implementation and verification criteria.

### Host-to-library

| Finding | Disposition | Rationale |
| --- | --- | --- |
| A1 · Start mapping | Before V2 | Only the accepted source can establish durable membership lineage. |
| A2 · Evaluation view | Before V2 | Edited work must remain in history even when ineligible. |
| A3 · Selected state | Before V3 | Matching exercise or array position cannot establish lane compatibility. |
| A4 · History diagnosis and partition | B2 diagnosis implemented. Before V2–V3 for partition and review. | Valid reviewed evidence can advance twice. Invalid evidence needs a precise reason. |
| P1 · Physical setup | P-D implemented | Post-hoc rounding disconnects explanations from targets. |
| P1 · New grid or standalone batch query | P-D visit grid implemented. Study editor fit in L5. | Open steps and mixed units exceed finite machine bindings. |
| P2 · Unsafe reference replacement | P-B implemented | Frozen recipe identity protects replay. |
| P2 · Kit discovery and carry | Later L2 | List and example already cover basic discovery. Restart is a safe interim outcome. |
| P3 · Missed visit | P-B implemented | A miss needs neither feasible work nor completion credit. |
| P4 · Mixed fixed work | Study L6 | New item semantics affect duration, identity and evidence together. |
| P5 · Candidate fit | Study L5 | Timing can be shared only under explicit comparable assumptions. |
| P6 · Replacement planning | Later L4 | Existing batches cover legal edits while lineage stabilizes. |
| P7 · Forecast | Keep host loop | Short horizons already compose transitions. Use P-B stop facts. Reject synthetic history and a dedicated forecast API absent measured need. |
| E1 · Evidence conversion | Before V2 | Scaling and identity errors change eligibility. |
| E2 · Analytics | Later L3 | Correct attribution and revisions must precede portable summaries. |
| E3 · Comparability | Before V2 | Unknown context must survive joins. Keep representative-set and coaching choices local. |
| E4 · Result narrowing and facts | B2 implemented | Missing sessions have distinct causes that callers must handle. |
| E5 · Document validation and distance | B3 distance implemented. Before V1 for validation. | Public validity must be usable independently of a draft or start. |
| R1 · Snapshot restore | Before V1 | Trial transitions exclude valid terminal and boundary states. |
| R2 · Saved programs | P-A and P-B implemented | A plausible cursor cannot prove a legal successor. |
| R3 · Revision links and stale decisions | Before V1–V4 | Reusing a superseded evaluation violates freshness. |
| R3 · General impact query | Study L7 | Historical references may be incomplete. Reject automatic rollback because acceptance is a host decision. |
| R4 · Quick logging | S2 implemented | One transaction covers the workout and receipts. |
| R5 · Staging and recovery | Before V4 | Per-record saves cannot guarantee a coherent restart. |
| R6 · Portable parity | S1 and S3 implemented | Validators alone missed entire collections. |
| H1 · Enrollment and rest | Keep host | One active program and manual rest days are product choices. |
| H2 · Backup and recovery | Keep host | Portable data omits host preferences and recovery state. |
| H3 · Device UX | Keep host | Permissions, clocks and notifications depend on platform lifecycle. |
| H4 · Search and shorthand | Keep host | Local names and display order vary. B3 protects semantic truncation. |
| H5 · Legacy translation and policy | Keep host | Writer identities, aliases and custom policies require local knowledge. |
| H6 · Examples and experiments | Keep examples and bindings | Buffer mechanics, fixtures and experiment design depend on the caller. |
| H7 · Copy workout | Keep host | Repeating actuals as targets requires explicit intent. |

### Library-to-Zig

| Finding | Disposition | Rationale |
| --- | --- | --- |
| Z1 · Planner execution | P-A parity baseline implemented. P-B classic access implemented. Later L1 for remaining structural execution. | Existing wire models differ. Silent replacement would change schedules. |
| Z2 · Identity | P-A references pinned. P-B replay guards implemented. Later L1 for shared structural normalization. | JS text rules and frozen inputs cannot be interchanged. |
| Z3 · Context and goals | P-C implemented | Empty overrides and deduplication affect effective inputs. Keep profile editing local. |
| Z4 · Preflight | B2 implemented | Direct and persistence-backed callers need the same actionable issues. |
| Z5 · ABI policy | B3 implemented | Equivalent calculations warrant one typed authority. Keep route-specific metadata. |
| Z6 · Presets and measurements | B3 vectors implemented. Keep builders. | Exact arithmetic belongs in Zig. Local constructors avoid per-field calls. |
| Z7 · Exercise facts and selection | B3 parity implemented. P-D feasibility implemented. Keep optional catalog. | Selection can change after truncation. Inventory search legitimately has different semantics. |
| Z8 · Start and evaluation | Before V2 | Serialized records cannot preserve slice identity. |
| Z9 · Completion and retry | S2 implemented for quick logging. Before V4 for finish. Later L4 for edit planning. Keep handles. | Legal changes, durable writes and promise sequencing require different owners. |
| Z10 · Acceptance and corrections | Before V3–V4. Study L7 for dependency discovery. | Checked bindings cannot establish database freshness or infer missing lineage. |
| Z11 · Restore and import | S1 and P-B implemented. V1 pending | Document validity and destination conflicts need separate checks. Reject mandatory WASM inside database transactions. |
| Z12 · Load and continuity | P-B and P-D implemented. Later L2 for compatible kit changes. | Stop unsafe mutations now while preserving existing planner distinctions. |
| Z13 · Fixed work, timing, forecast | Study L5–L6. Keep forecast loop. Reject general PWA compiler. | No shared authoring contract or demonstrated crossing bottleneck supports broader APIs. |
| Z14 · Adaptive interpretation | Before V2–V3 for projections. Keep Zig policy. | Existing recovery and fatigue decisions suffice. Reject independent verbs without a standalone use case. |
| Z15 · Result interpretation | B2 narrowing implemented. Later L3 for analytics. | Failure handling is immediately actionable. Aggregates require stable evidence. |
| Z16 · Serialization | S1 import checks, S3 byte limits and B2 ranges implemented. Before V2 for exact conversion. Keep mechanical codecs. | Lost numeric precision cannot be repaired after decoding. |
| Z17 · Outer layers | Keep H1–H7, runtime ownership, queues, caching and I/O | These services depend on platform resources or user policy. |

### Cross-consumer portability and public API

| Finding | Disposition | Rationale |
| --- | --- | --- |
| C1 · Dropped collections | S1 implemented | Schema 7 preserves all three collections. |
| C1 · Directional capacity | S3 implemented for limits and refusal. Study L8 for larger transfers. | Buffer retry cannot raise the hard cap. Reject chunked replace because it can erase earlier chunks. |
| C2 · CLI retries | S2 implemented | Replay uses supplied intent and the original result. |
| C2 · Automation | B4 JSON and batch semantics implemented. Keep aggregate exit behavior. | Scripts need parseable results. Silently changing exit policy breaks existing automation. |
| C3 · Consumed evidence | Before V2–V4 | Correct raw calls alone cannot prevent duplicate advancement. Keep existing method rules. |
| C4 · Planning and context | P-A differences pinned. P-B and P-C implemented. Later L1 for structural convergence. | Name similarity cannot establish replay equivalence. |
| C5 · Restore, history and recovery | B4 and P-B implemented. V1 and V4 pending | Tracking, reporting and programming have different scopes. Reject implicit publication on CLI finish. |
| C6 · Registry, schemas and types | B1 implemented | A clean client needs an executable, offline-decodable contract. |
| C7 · Errors and representation | B2 diagnostics and ranges implemented. Before V2 for conversion. | A generic recommendation error violates other result types. Shape checks cannot decide evidence validity. |
| C8 · Existing decisions and entry points | B1 guidance, B2 diagnostics, B3 parity and B4 CLI entry implemented. P-D implemented. Before V2–V3. Later L3–L4. Study L5. | Reach existing facts first. Keep aliases, bounded preview and compact ABI. Reject a symbol per method, mutable athlete runtime and chart framework. |
| C9 · Packaging guidance | B1 offline bundles and B4 guides implemented. Before Q1 | Broken instructions undermine otherwise usable staged artifacts. |
| C9 · Wider distribution | Study L9 for mobile qualification. Reject new SDKs, MCP service and full programming CLI in this remediation. | Host Swift and Python probes and mobile compilation establish neither device support nor demand for maintained distributions. |

## Final scope check

The release path establishes one authority per decision while leaving storage
optional. A native caller can use the typed path without npm. A language binding
can reconstruct a visit without private Zig types. A CLI user can verify a
write without inheriting the programming workflow. A remote tool host still
owns tenant isolation, authorization, opaque references and durable retries.
No package authorizes accounts, synchronization, hosted backup, a new template
language, preference learning, wider coaching policies or a database redesign.
Reopen a deferred decision only with its listed evidence and update this
reference when its disposition changes.
