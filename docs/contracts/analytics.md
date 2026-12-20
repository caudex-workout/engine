# Training history and progress analytics v1

The Zig namespace `caudex.history.analytics` projects accepted host snapshots.
No query reads a clock, persists records, accepts proposals or changes programming.
Keep a revision of the input and exercise definition alongside each report.
Replace a corrected workout by ID, omit deleted workouts and restart paging.
Duplicate workout IDs fail even outside the window.

## Exercise records

```zig
const analytics = caudex.history.analytics;
var rows: [32]analytics.Row = undefined;
const request = analytics.Request{
    .exercise = bench,
    .history = accepted_history,
    .window = .{ .start = block_start, .end = block_end },
    .benchmark_reps = 5,
};
const result = try analytics.query(allocator, request, .{ .limit = 32 }, &rows);
const five_rep_record = result.summary.benchmark;
const blocks = try analytics.compare(allocator, request, next_window);
```

Every page includes the whole filtered summary. Use `summary.sets` as the total.
Advance the zero-based offset by the number returned. Limits are 1–256 and
an offset beyond the end returns an empty page. Insufficient output space fails.
Scratch allocations are released on return. Rows use caller storage and all
IDs borrow the input. Up to 4,096 workouts, 4,096 exercise entries and 4,096
sets in total are accepted, with 32 metrics each for actuals and targets.

Windows include the start and exclude the end, in whole UTC Unix seconds.
Use workout completion for every set, including sessions crossing midnight.
Hosts resolve civil dates and time zones. Rows sort by completion, workout ID
bytes, then exercise and set indices within that workout. Ties keep the first
row. Each winner carries those coordinates and any set ID. Stable input order
within the workout is part of its revision.

- Match the exact exercise ID and assistance in grams. A missing assistance
  metric and explicit zero assistance are distinct. Use separate exercise IDs
  for different variants or loading conventions. No family transfer applies.
- Include completed working, top, backoff, amrap and test sets with positive
  whole repetitions up to 1,000,000. Exclude warmups, partial, failed, skipped
  and non-repetition work. Unloaded sets contribute to reps and exposures.
- Compare external mass in integer grams. Convert kg, g and lb once, rounding
  to nearest gram with halves up (1 lb equals 453.59237 g). Explicit zero is
  valid. Positive loads must round to 1–10,000,000 g. The capability helpers
  `grams` and `whole` return null for unsupported mass or non-whole counts
  respectively. Invalid units, duplicate recognized metrics and out-of-range
  values fail the query.
- Records are maximum set load, repetitions and load times reps in gram-reps.
  The benchmark is maximum load at the exact requested reps (default one).
  Missing records are null. `loaded_sets` is the volume denominator.
- RPE and RIR histograms count reported values independently at indices
  0–100 in tenths. Missing ratings contribute nothing. Target completion is
  `targets_met / targets` over eligible sets with comparable prescribed reps,
  load or assistance. Meet every specified minimum for reps and load and
  maximum for assistance. Missing required actuals exclude the comparison.
  A zero denominator means unavailable. This measures completed work separately
  from [program adherence](analytics-occurrences.md).

## Comparing blocks

`compare` applies the same exercise and benchmark to two explicit windows.
Each side retains its own evidence and elapsed duration. For asynchronous
blocks use accepted boundaries, or query separate host-selected histories
when membership overlaps in time. No calendar cadence is inferred. Each distinct
qualifying workout is one exposure. `weeklyFrequency()` returns an exact ratio
of exposures times 604,800 to window seconds, including inactive time.

`progression.capability.setEstimate` shares the v1 per-set calculation with
[capability](capability.md). The raw observed range keeps its source rows
before recency weighting, session selection or outlier filtering. Velocity
is the signed difference in grams between the first and last workout peaks
divided by elapsed seconds. It is unavailable without two distinct instants.
The block's confidence describes sample coverage only. Zero qualifying
estimate exposures means unavailable, one low, two or three moderate and
four or more high. It does not assess physiological certainty.

Use [snapshot history and replay](analytics-snapshots.md) for the policy's
weighted trend, confidence, muscle credits and readiness at each evaluation
instant. Preserve recorded results separately when replaying a correction
or changing policy versions.
