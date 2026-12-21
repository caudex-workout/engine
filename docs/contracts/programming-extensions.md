# Programming policy extensions

A host supplies a snapshot, chooses policies and accepts or rejects proposals.
Caudex owns composition, eligibility, ordering, bounds, evidence checks and
validation. A policy never writes history or advances another lane. This follows
[ADR 7](../adr/ADR-0007-program-strategies-and-exercise-progression.md) and
[ADR 11](../adr/ADR-0011-deterministic-session-planning-kernel.md).
The older `methodology.Registry` remains available for standalone typed dispatch.
Its opaque writers do not participate in session planning.

## Capability matrix

| Capability | Direct Zig | C | WASM | JS |
| --- | --- | --- | --- | --- |
| Supply a catalog, intent, constraints and accepted state | Typed snapshots | JSON | JSON | Typed JSON |
| Discover compiled methods, strategies and rankers | `discovery.registry()` | `listCapabilities` | `listCapabilities` | `listCapabilities()` |
| Choose built-in ranking and progression | Solve options and lanes | JSON | JSON | Typed JSON |
| Register a compiled ranker or progression rule | Borrowed tables | No | No | No |
| Load code from policy data | No | No | No | No |

C and WASM use the shared executor. JS uses the same WASM runtime. See
[discovery](discovery-v1.md) for wire shapes. Only entries in the running
distribution are portable. A host can supply different data or precompute a
fixed intent on every surface. Doing so does not install a new implementation.

## Decision boundaries

All input slices and IDs are immutable and borrowed for the call. Keep them
alive while using results that reference them. The host owns native workspaces,
output buffers and arenas and releases owned results with their deinitializer.
Copy results before freeing a buffer or persisting a proposal. Portable hosts
use the executor's ordinary buffer ownership rules. For replay retain the
complete inputs, configuration, implementation versions and accepted state.
A policy label alone cannot reconstruct coefficients or a catalog.

| Boundary and identity | Input and configuration → output | Bounds and validation |
| --- | --- | --- |
| Catalog provider, host snapshot ID and revision | Map host records to `training.ExerciseCatalog`. The optional catalog schema 2 includes upstream identity and fingerprint. | Provider owns stable unique IDs and mappings. Catalog loader caps records at 2,000. Pass a validated subset of up to 512 to the planner. |
| Strategy, `caudex.fixed-session` 0.1.0 or `caudex.adaptive-hypertrophy` 1 | Definition ID, version, fingerprint, instance, occurrence and revision plus roles and targets → ordered intent. Hosts can construct intent directly. | Check assignment and state IDs, definition and revision. Fixed sessions allow 16 slots. Hypertrophy allows eight primary and eight accessory slots. |
| Allocation, `caudex.session.set_budget` 1 | Session targets, measured credit, readiness, priorities and set ranges → realized sets or conflicts. | Engine owns allocation. Up to 128 muscles and eight budget trials per range. Reject inconsistent ranges and enforce [bounds](programming-bounds.md) on realized prescriptions. |
| Session ranking, `caudex.session-preference` 1 | Eligible adaptive candidate, slot, preference and signed 32-bit config → local preference. Config 0 preserves scoring, 1 neutralizes this term. | Solver retains at most 32 candidates per slot. Native scores must fit signed 16 bits. Engine owns feasibility, other score components, ties and search limits. |
| Standalone ranking and substitution, `caudex.exercise_selection` 1 | Role or source, catalog, context, continuity and nonnegative weights → ordered alternatives, rejections or conflict. | Up to 2,048 exercises, 64 alternatives and 64 rejections. Enforce equipment, restrictions, compatibility and exclusions. Session callbacks do not replace these operations. |
| [Volume credit](muscle-volume.md), default `caudex.contribution-sets` 1 | Catalog contributions, set kinds, completion flags, scope and mode → credit ledger in millionths of a set. | Validate coefficients and per-set ceiling, 128 muscles and 32,768 contributions. Host IDs and versions label coefficient sets. |
| [Adaptation](adaptive-volume.md), `caudex.adaptation.fixed` or `caudex.adaptation.hypertrophy` 1 | Explicit exposures, feedback, readiness, thresholds, floors, ceilings and prior state → proposal, then host resolution. | Up to 32 exposures and 16 feedback entries each. Validate source policies, window, state and cooldown. |
| [Recovery](training-readiness.md), default `caudex.baseline-recovery` 1 | As-of time, credit, observations, recovery windows and costs → readiness and factors. | Validate policy identity, time and capacity. Up to 512 observations and 32,768 completed sets. Coefficients are data. |
| [Capability](capability.md), estimate request v1 | Exercise, reps, RIR, history, observations and optional transfer → estimate, evidence or calibration. | Up to 4,096 evidence rows. Validate version, target, transfer and compatibility. Host explicitly accepts a reference. |
| [Progression](exercise-policy.md), `progressionMethods` descriptors | Per-lane state ID, method ID, exact version, config, accepted state and actuals → prescription and state proposal. | Check schema, exercise, family and mode. Up to 16 fixed-session lanes. Exercise policy permits 32 working sets and eight technique segments. |

## Native registration and replay

Run `zig build run` in [the external consumer](../../examples/zig/consumer/src/policies.zig).
Its ranker selects inverted rows. A bonus-repetition rule advances push-ups
from eight to ten while the row target stays at six.

Both registries borrow up to 64 compiled entries. Use a nonempty UTF-8 ID of
at most 200 bytes outside `caudex.*` and a positive u32 version. Increment the
version when behavior or configuration meaning changes. Registering the same
pair twice returns `DuplicateIdentity`. Multiple versions can coexist. Supply
pure, bounded callbacks and optionally a configuration validator. Native code
is trusted and runs in process. Caudex validates its results.

- Resolve a `planning.problem.RankingRef` with `RankerRegistry.resolve`.
  Pass the binding in `SolveOptions.ranker`. Replay the reference from
  `plan.planner.ranker` through the same registry. Serialization drops the
  function pointer. A missing implementation returns `UnknownRanker`.
- Bind a `progression.extensions.Reference` with `Registry.bind` to one
  state ID and exercise. Use its lane for prescription. The base exercise
  policy handles bodyweight `rep_increment` or `set_increment` without
  techniques. The callback receives the validated base evaluation, prior
  state and configuration including a signed 32-bit host parameter. It may
  change only the target or working-set count permitted by the family.
- Evaluate the matching completed exercise through `Binding.evaluate`.
  Save the reference with the original lane even before the first evaluation.
  The prescription identifies the base method. The returned v1 envelope
  records the custom rule, configuration, state ID and exercise state.
  Persist it only on acceptance. Rebind it on replay. A bare base lane
  cannot reproduce the native transition. An absent rule returns
  `UnknownMethod`. Reset explicitly when changing configuration or exercise.

Both registries distinguish `UnavailableVersion`, `InvalidConfiguration` and
`InvalidPolicyOutput`. A mismatched persisted envelope returns
`IncompatibleState`. Never retry a failed resolution with an omitted policy.
