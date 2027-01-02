# Planner identity and replay mapping v1

Use the planner that produced a saved run. New reference PWA planning and
rotation records carry `planner: { model, version: 1 }` alongside the snapshot.
The model is `structural` for synchronous guided plans, `authored` for compiler
snapshots or `recipe` for frozen library snapshots. Keep the definition ID,
definition version, fingerprint and instance separately. A v2 recipe still
uses the v1 library protocol. Preserve legacy snapshots and their original
interpretation. This mapping authorizes no cursor migration.

## Which identity to compare

| Model or surface | v1 reference and defaults | Mapping to another identity |
| --- | --- | --- |
| [Structural](../../packages/npm/workout-engine/src/programs.ts) | `defineProgram` includes schema version 1 and the supplied definition before adding the fingerprint. Sort object keys recursively by JS default order, omit undefined object fields, preserve array order and use JSON spelling for primitives. Apply 64-bit FNV-1a once per UTF-16 code unit of that string and prefix the 16 lowercase hex digits with `fnv1a64:`. | Unsupported. Key order is immaterial. A renamed display label, explicit empty configuration in place of omission or changed configuration budget can change the reference. Preserve non-ASCII text including surrogate pairs. |
| [Classic](../../src/program_planning.zig) and [classic executor](../../src/c_api.zig) | Caller-supplied fingerprint. The wire reference retains the version string. Translation parses its positive numeric prefix before the first dot as a u32. | Unsupported. A matching token alone cannot detect a rename or budget change. Two versions with the same numeric prefix can differ on the wire. |
| [Authored](declarative-programs.md) | `auto` requests normalization on a new draft. The [compiler](../../src/programs/compiler.zig) clears the fingerprint and hashes typed UTF-8 JSON in Zig field order with defaults, including labels, policies, pools and catalog reference. Save the normalized document with its lowercase SHA-256 hex digest. | Unsupported. Reordering typed fields or omitting the default anchor preserves identity. Omitting nullable `optional` instead of writing `false` changes the digest even though both require the item. Renaming a role or changing its definition budget requires a new pin. Session constraints are separate inputs. |
| [Lifecycle](../../src/programs/lifecycle.zig) | The typed definition supplies its ID, numeric version and fingerprint. Lifecycle derives a separate occurrence ID from instance, block, role, scheduled date and cursor under the v1 occurrence domain. | Exact for the reference supplied by its own compiler or library producer. Unsupported as a general definition normalizer. |
| [Recipe](program-library.md) | The [library](../../src/programs/library.zig) freezes selection defaults including version 1, the catalog entry's default equipment and the recipe's minutes unless overridden. SHA-256 covers typed UTF-8 JSON of the program with cleared fingerprint, equipment, focus, minutes, catalog and behavior in that order. | Unsupported. Changing frozen minutes changes identity. History and observations can change preparation independently of this digest. Keep the entire saved snapshot. |
| Program recommendation metadata | The executor uses SHA-256 for the reserialized request payload and the serialized recommendation with null optional fields omitted under separate v1 request and result domains. | Unsupported. Even a key reorder can change request bytes. Neither fingerprint identifies a saved definition. |

## Comparing facts across models

**Exact** applies only to the stated fact on inputs valid in both models.
**Explicitly convertible** requires the stated projection and all its inputs.
**Unsupported** means the comparison would invent or discard semantics.
For authored and recipe runs, lifecycle governs the cursor. Their public
preparers return a conditional `on_completion` proposal. Use
[`programVisit`](declarative-programs.md#restore-and-resolve-a-visit) for
checked acceptance, explicit skips and terminal restore.

| Fact | Classification | Conditions and limits |
| --- | --- | --- |
| Definition structure | Explicitly convertible | Preserve ID, display name, description, ordered blocks, role IDs and ordered slots as items. Restrict to common bounds and positive decimal versions. Structural accepts up to 64 blocks, classic and authored up to 32. Classic translates source to its ID only. |
| Strategy and configuration | Unsupported | Structural source metadata, arbitrary JSON configuration and strategy state cannot generally become classic fixed-session or authored declarative policy. The compiler requires its own authoring and catalog facts. A matching preset name proves no equivalence. |
| Initial state | Exact | Revision, block, microcycle, cursor and counts start at zero with the completion flag false. |
| Lifecycle defaults | Explicitly convertible | Structural defaults to planned and empty configuration. Classic wire requires configuration and translates planned to created and abandoned to ended. Compare active instances explicitly. Structural resolution can preview an unfinished planned instance. Classic resolution requires active. Authored instantiation accepts planned or active with empty configuration and no strategy state. Preparation requires active. |
| Rolling order | Exact | Structural rolling and Zig rotation select the role at the cursor for identical lists. Exclude recovery-based recipe reordering, which depends on observations. |
| Frequency | Explicitly convertible | Expand structural role IDs modulo their length to exactly `sessionsPerMicrocycle` entries. Zig traverses the supplied list and needs a separate sessions/days target. Without that target only the role sequence can be compared. |
| Calendar | Explicitly convertible | Supply an ISO date and weekday for Zig. Compare the same cursor and matching weekday or exact date. Structural rejects a mismatched explicit date while Zig can report upcoming or overdue. |
| Hybrid overrides and occurrence IDs | Unsupported | Structural uses a host ID to replace the current role for that occurrence. Zig hybrid uses a sequence with target and preferred weekdays. Classic generates a colon-separated occurrence ID and lifecycle generates a digest. Preserve each original ID. |
| Fixed choices | Explicitly convertible | Bind each slot ID and exercise ID explicitly. Classic wire requires catalog membership and resolves progression from item, role then block. Structural requires the slot assignment. Authored adds document fallback and separately validated policies. |
| Dynamic choices | Unsupported | Structural takes the host selection by slot and checks a nonempty candidate list. Classic basic selection takes the first eligible pool or catalog match. Lifecycle emits intent, authored composition solves constraints and recipes freeze fixed choices. |
| Phase | Explicitly convertible | Compare explicit common block labels only. Omitted structural phase remains absent. Zig defaults to base. Typed classic exposes the block phase while classic wire intent omits it. Lifecycle mesocycle provenance and a scheduled authored deload need their own policy. A bare deload label cannot supply it. |
| Priorities | Exact | Structural and classic wire concatenate block priorities before role training-context priorities. Typed classic keeps block priorities separate. |
| Authored priorities | Unsupported | A nonempty role priority list replaces the block list. Missing weights become 4, 3, 2, 1 for emphasize, balanced, maintain, deprioritize respectively. Recipe focus is a separate input. |
| Block rollover | Exact | For equal finite microcycle lengths, identical schedule lengths and array-order successors, wrap cursor to zero, increment microcycle and reset both on entering the next block. Zig also resets its block count. |
| Other endings | Unsupported | Explicit successor edges, occurrence-count blocks, manual rotations and calendar length policies cannot be inferred from structural microcycle counts. A manual recipe need never finish. |
| Finite terminal state | Exact | After the last full microcycle in the common case, retain the last block index, microcycle equal to its count, cursor zero and completion flag true. This does not change the instance lifecycle. Preserve terminal snapshots without resolving an extra turn. |
| Counters | Explicitly convertible | Compare consumed turns and actual completions using accepted dispositions. Without those records recovering actual completions from a Zig consumed-turn count is unsupported. |

## Completion followed by skip

Start active at revision zero. The independent regression cases use different block lengths and schedules.
The accepted dispositions consume **two turns** and record **one completion**.
Only compare those two facts across these fixtures. Terminal status depends on the schedule.

| Surface | Revision | Stored count after completion, then skip | Terminal |
| --- | --- | --- | --- |
| Structural v1 (override then final block) | 2 | `completedOccurrenceCount` 1 → 1 | yes |
| Classic v1 typed (one of two microcycles, two roles each) | 2 | `completed_occurrences` and block count 1 → 2 | no |
| Classic v1 C/WASM (two one-role microcycles) | 2 | `completedOccurrenceCount` 1 → 1 | yes |
| Lifecycle v1 typed (two-occurrence limit) | 2 | `completed_occurrences` and block count 1 → 2 | yes |
| Authored and recipe `programVisit` | 2 | `completed_occurrences` 1 → 2 | depends on the saved run |

The classic executor explicitly projects a completion-only count after typed
advancement. It omits the block count. Never treat the two state shapes as
aliases. Applying a second completion proposal to represent a skip would
invalidate this comparison. A revision alone cannot establish adherence.
