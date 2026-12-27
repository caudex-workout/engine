# Engine test effectiveness audit

The strongest evidence came from progression tests that specify exact outcomes,
loads, state and explanation codes. All ten double-progression faults failed
tests, including changing the successful-set threshold from inclusive to
exclusive and advancing only above the repetition target. Tests were weaker
when the output still looked plausible after losing identity, provenance or
a boundary case.

## Controlled faults

These are results for the **named test roots** with Zig 0.16.0. A survivor
means the selected tests passed with one fault present. A different integration
test may still detect it. Each run used a disposable copy and a clean baseline.
The 26 descriptors include five added probes and a repaired missing-effort
probe. The original harness could report a perfect score when all 20 matched
mutants hit compiler cache permission errors and one matched no source.
Those runs provide no evidence and are excluded.

| Test scope | Detected before | What passed incorrectly |
| --- | ---: | --- |
| Double progression | 10/10 | None in this sample |
| RPE top set and backoff | 10/11 | Missing exertion caused an error instead of fallback |
| Exercise selection | 1/3 | Session exclusion omitted, rejected ID tie reversed |
| Load math | 0/1 | Upward rounding advanced an exact multiple |
| Core root, mesocycle | 0/1 | A temporary cap reported the muscle ID as its policy source |
| Volume module | 1/6 | Per-set exposures, either endpoint excluded, upper bound omitted, start time substituted |
| Tracking | 1/2 | Historical correction accepted a stale revision |
| Portable protocol | 0/1 | First export discarded accepted program recommendations |

After strengthening the tests, the curated run detected **26/26** with no
invalid descriptors, compile errors or timeouts. The separate probes detected
**6/6** in volume, **2/2** in tracking and **1/1** in portable serialization.
All twelve previously surviving faults failed on replay.

Run the first five rows with [the mutation harness](mutation-testing.md).
Two RPE detections were test-process panics (denominator and scale), weaker
evidence than an assertion pinpointing the wrong prescription. The other
rows were separate one-off injections, with these reproduction scopes.

- In `zig test src/volume.zig`, doubling completed credit already failed.
  Count every completed set as an exposure instead of deduplicating workouts,
  change either inclusive comparison in `includes` to strict, drop the upper
  comparison, or pass `started_at` instead of `completed_at`. The new checks
  require one exposure for multiple sets and three specific workouts worth
  3,000,000 units. Starting before the window and finishing inside it offsets
  the opposite mistake in another workout, so totals alone cannot decide.
- In `zig build test-tracking-contract`, replacing revision inequality with
  less-than already failed for catalog restore. The same change in
  `validateCorrection` survived even with `test-persistence-sqlite` included.
  Revision 5 must advance to 6, while 4 and 6 must yield a revision conflict.
- In `zig build test-portable`, clear `acceptedProgramRecommendations` on a
  document copy before encoding. An empty first export can re-encode stably.
  A separate Zig wire reader now checks the first export against literal IDs,
  methods and fingerprint. `zig build test-typescript` compares both record
  arrays against the same mixed-method fixture through WASM.

## Assertion quality and limits

- The equipment test left only one eligible candidate, so it could not
  establish its advertised tie behavior. Three catalog permutations now
  force bounded selection and rejection with excluded favorites. The
  extreme-weight check compared an i64 to its own maximum. Exact winner
  and runner-up scores replace that tautology.
- The missing-effort case now supplies load and repetitions with no RPE or
  RIR and requires the state-derived 195 lb prescription and warning.
  The rounding table anchors zero and 99.99, 100 and 100.01 kg against
  a 2.5 kg increment. The cap test checks the source ID as well as its kind.
- Changing a fixed byte offset in a portable fixture tested its layout.
  An explicit unsupported schema version now isolates the rejection.
  Likewise, `tests/zig/tracking/contract_test.zig` constructs applied and
  replayed values itself. Those checks establish type shape only. The
  lifecycle and persistence tests supply behavioral evidence.
- Repeating a calculation establishes determinism, and comparing RPE with
  equivalent RIR checks consistency. A shared formula error can satisfy both.
  The neighboring history test independently fixes the estimate at 225.083
  and load at 182.500 lb for the same RPE input, giving this pair more weight.
- In `tests/zig/c/trace_test.zig`, comparing each scenario to a direct plan
  with the same adjusted inputs tests how deltas are applied. Both paths use
  the planner. Their agreement alone cannot prove a correct exercise choice.
  Keep the explicit omission and selected-exercise checks alongside parity.

The sample does not establish exhaustive correctness. Higher-value follow-up
work includes independent multi-session progression models across deloads,
combined policy overrides, mixed-unit inventory constraints, and randomized
replay and rollback sequences. The portable check covers one successful
mixed export. It does not establish C, Zig and WASM parity for malformed
imports or migration conflicts. The smoke subset exercises only the first
six double-progression descriptors.
