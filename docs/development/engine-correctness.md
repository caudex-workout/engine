# Engine correctness investigation

This ledger prioritizes invalid accepted state, incorrect prescriptions and
cross-scope data ahead of diagnostics and efficiency. Each fixed entry has a
deterministic regression. The examples describe the failing input and the
invariant used to judge the result. They do not establish training efficacy.

## Confirmed defects and fixes

| Priority | Minimal case and observed failure | Corrected behavior and regression location |
| --- | --- | --- |
| High | A matching start command carried a receipt whose accepted workout belonged to another athlete. Replay returned that workout. | Bind the receipt to command, workout, scope and start time. Reject an inconsistent receipt. See `tests/zig/tracking/lifecycle_test.zig`. |
| High | Remove the required dumbbell or exclude the prescribed exercise without supplying a profile. Single-method and fixed prescriptions could ignore session constraints. A duration-only exercise could receive an RPE load. | Resolve constraints with or without a profile, check selected exercises and use the shared progression requirements. See `tests/wasm_conformance.mjs` and `tests/zig/c/c_api_test.zig`. |
| High | Resolve against fingerprint A and advance against B with identical role IDs. A completed cursor or a fabricated lifecycle proposal could also advance or reopen a run. | Check the definition, occurrence instance, schema, lifecycle and terminal state at the applicable boundaries. Reject contradictory portable completion counts. See `src/program_planning.zig`, `src/programs/lifecycle.zig` and `tests/program_planning_test.ts`. |
| High | An explicit pool containing only a missing ID selected an unrelated catalog entry. Family and required equipment filters were ignored. | Bound basic selection to the pool and apply all filter groups. See the basic selection test in `src/program_planning.zig`. |
| High | A 45 lb load with a 1 lb step rounded back to 45 on a 5 lb grid while resetting reps and reporting a change. A held 47 lb state could drift to 47.5. | Preserve the held load and rep target, explain the rounding block and reject historical targets outside the resolved range. See `src/double_progression.zig`. |
| High | Two copies of a completed workout credited both copies with one exposure. Two anonymous working sets following a warmup reused its effort and timestamp, yielding 2,000,000 local stress units instead of 2,250,000. | Reject duplicate contributing workouts per phase. Join anonymous contributions by original workout position. See `src/volume.zig` and `src/recovery.zig`. |
| High | An offset made an in-window workout appear outside its interval. A later workout within the same second could win by ID or pass an earlier cutoff. Feedback and workout edits could precede their source. | Compare full instants before age bucketing, filtering or ID ties. Test equal offsets, fractional bounds and reversed inputs in history, volume, adaptation, capability, tracking and WASM. |
| High | Duplicate RIR readings were order-dependent. A malformed native load scale reached unchecked arithmetic. Decimal padding made valid RPE tolerance and effective-rep calculations fail. | Reject contradictory metrics and invalid scales. Use wide intermediate values. See the padding and invalid-history tests in `src/rpe_top_set_backoff.zig`. |
| Medium | A failed warmup revoked an otherwise high-confidence 120 kg reference. | Classify unsupported kinds before failure evidence. See `src/capability_test.zig`. |
| Medium | Two empty knowledge records earned 30 similarity points. Shared legacy movement tags earned none, reversing the winner and its explanation. | Require positive evidence and respect legacy fallback. See the catalog permutation test in `src/exercise_selection.zig`. |
| Medium | A schedule longer than the declared 366-entry limit reached cursor narrowing. Volume exposure tracking scanned every previous contribution. Oversized supplied credits could overflow recovery scaling. | Reject invalid shapes before traversal, use per-workout exposure flags and validate credit bounds. See schedule boundary, compound exposure and forged-credit tests. |
| Low | An empty optional athlete ID in a correction reported a missing workout. | Return the identifier validation issue. See the tracking lifecycle tests. |

## Evidence and replay

- The state-machine oracle enumerates all 1,024 five-command sequences over
  pause, resume, abandon and stale abandon. A separate transition table
  predicts acceptance, status, revision and terminal timestamp presence.
- The capability oracle uses 30 kg so each additional effective repetition
  adds exactly 1 kg under the specified Epley rule, except for the single.
  Fifty combinations compare kilograms and grams, RPE and RIR, and metric
  order. This checks arithmetic against the published policy.
- The volume oracle enumerates 256 completion masks in both workout orders.
  Two workouts yield two direct sets and one secondary set-equivalent per
  enabled bit. An exposure counts once per qualifying workout. Both
  timestamps denote the same instant in different offsets.
- The WASM matrix varies profile presence, methodology, timing, exclusions,
  required exercises, equipment and progression capabilities. It checks
  rejection status and zero result length. Shared valid fixtures check C,
  WASM and TypeScript fingerprints. Existing direct Zig/C tests also compare
  adaptive results. Fingerprints alone cannot establish correctness.
- Reproduce with `zig build check-release` and
  `zig build fuzz-c-abi fuzz-json fuzz-decimal fuzz-methodology-config`.
  Each manual target uses 10,000 cases with seed `0xca0de5f00d`. These are
  robustness checks. The independent calculations and transition models
  exercise domain semantics. Release validation includes six smoke mutants.

## Verification record

Zig 0.16.0 completed all 155 combined release and fuzz steps with 491 tests
passing. All four manual fuzz targets finished, totaling 40,000 inputs.
The separate `zig build mutation-test` run killed all 26 curated mutants
with no survivors, invalid mutations, timeouts or compiler failures. The
first attempt exhausted disk space before completing its baselines. The
reported results are from the full rerun after clearing compiler artifacts.

## Compatibility and residual risk

1. **Accepted history remains a host responsibility.** Keep the original
   recommendation, athlete, instance, configuration and revision together.
   The engine cannot detect omitted corrections or a coherent but stale
   snapshot. Persist related decisions atomically. Existing adaptation tests
   check stale proposals, rejected watermarks and corrected consumed exposures.
   No automated rollback of accepted decisions was added.
2. **Replay can change under corrected rules.** Preserve previously accepted
   results for audit. Recompute derived volume and recovery from the exact
   ordered history. The optional adaptive v1 `anonymous_set_index` field is
   additive. Older strict decoders need the updated schema. Older ambiguous
   anonymous joins fail closed. No released migration or stored ID changed.
3. **Product decisions remain open.** Set timestamps outside the workout
   interval may represent retrospective entry. Zero-credit stabilizers still
   have raw provenance. RPE and mixed-session set budgets need a specified
   policy for trimming top sets versus backoffs. No new rules were imposed
   for those cases. Whole-second observation projection retains its documented
   precision. Native schedule consumption and portable completed-workout
   counts have different skip semantics and must not be interchanged.
4. **Resource coverage is bounded.** Named-set recovery still searches supplied
   history, and large catalog joins can dominate work. Fuzzing cannot exclude
   all pathological shapes, allocation failures or host integration faults.
   The transition oracle covers a subset of commands, not every edit,
   persistence interleaving or batch. A broader generated model and stress
   benchmarks would extend coverage.
5. **Scientific uncertainty remains.** Credit fractions, fatigue multipliers,
   confidence thresholds and transfer policies are assumptions. Arithmetic
   agreement does not establish physiological validity, safety or optimality.
