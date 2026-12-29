# Session composition

For accepted muscle targets and current readiness together, use
[`composeWithEvidence`](contracts/adaptive-volume.md#realization). An explicit
set budget lets a compatible double-progression lane realize a session share.

Session composition is the deterministic boundary that turns an already
resolved program occurrence into the workout an athlete can perform today.
It preserves a strict distinction between program intent and the composed
result:

```text
program lifecycle -> planned session intent -> planning problem
                  -> resolved exercise slots -> progression prescriptions
                  -> composed session result
```

Program lifecycle owns the due role and its required and optional slots. The
planning subsystem owns exercise eligibility, ranking, global assignment,
ordering, duration feasibility, and bounded alternatives. Progression methods
own exercise-local loads, repetitions, sets, and state proposals. The composer
only orchestrates these capabilities and retains their provenance.

## Inputs

A composition request contains an immutable planned-session intent, catalog,
history snapshot, explicit `asOf` timestamp, solve bounds, and today's
constraints. Today's equipment, exclusions, required exercises, and time limit
are request facts; they never mutate the athlete profile, program definition,
or accepted program state.

Slots distinguish required from optional work and fixed from adaptive exercise
selection. Each slot carries its own progression lane, so one session may use
double progression for accessories and RPE top-set/backoff for a focus lift.
Explicit before/after edges and priority tiers control ordering without
embedding a universal training philosophy.

## Results

Composition returns a tagged result:

- `successful`: all requested slots were composed;
- `constrained`: a useful valid session was composed, but optional intent was
  omitted;
- `unsatisfiable`: a proved hard constraint cannot be met;
- `invalid`: the supplied snapshot or options are invalid; or
- `searchExhausted`: the configured deterministic search bound ended before a
  solution or infeasibility proof was established.

Successful and constrained results include both the prescribed workout and
the structural plan. The plan records required, target, optional, composed,
and omitted slot counts. This preserves what the program requested rather than
rewriting a shortened workout as the original intent.

An unavailable fixed or required exercise is never silently substituted.
Optional work may be omitted under a hard time or exercise-count limit, with
the omission and reason retained. Estimated duration is explicitly an
estimate; unknown estimates either remain unknown or make a candidate
ineligible according to the request's unknown-duration policy.

## Activity timing and unused time

A hard limit bounds useful work. A larger budget can admit optional slots or
an additional set toward an accepted volume goal. The solver never creates a
new movement or raises a muscle target solely to use spare minutes.

In a C/WASM or npm `composeSession` request, supply either the original
`minutes` or an `activity` object for each entry in `durationEstimates`.
For example, this unilateral row allowance includes both sides.

```json
{
  "slotId": "pull",
  "exerciseId": "row",
  "activity": {
    "sets": 3,
    "activeSeconds": 90,
    "restSeconds": 90,
    "setupSeconds": 90,
    "transitionSeconds": 60
  }
}
```

The result is ten minutes. Zig `duration.WorkTiming.minutes` sums active
seconds for every set, rest for the gaps between sets, setup including any
warm-up, and one incoming transition. It rounds up once per candidate.
Use zero transition for the opening lift. Supply the projected set count
and positive active seconds. Each input and the rounded minutes must fit
a u16. The estimate is a host assumption and does not prescribe a timer.
Zig consumers reading `canonical.CompositionDurationEstimate.minutes`
must now unwrap the optional when handling both representations.

For adaptive v1 `compose.durations`, supply `minutes: 0` with
`activity: { sets, timing: { active_seconds, rest_seconds, setup_seconds,
transition_seconds } }`. Use the original lane count for the budgeted slot.
Each trial recomputes cost including the actual number of rest gaps. The
required positive `minutes_per_set` remains the fallback for legacy entries.
See the [library policy](contracts/program-library.md) for version selection.

With activity timing and known spare minutes under a hard limit,
`plan.utilization` in the canonical response reports `remainingMinutes`
and a reason. `program_complete` means all authored slots fit. `eligibility`
means an omitted slot had no eligible candidate. `assignment_tradeoff`
means eligible work was left out of the chosen assignment, which can reflect
time or other constraints. `mixed_constraints` covers both omission kinds.
Inspect `omittedReasons` for individual slots. Zig callers can use
`ResolvedSessionPlan.utilization(limit)`. In adaptive traces, the
`planning.duration` node gives the limit, estimate and, for spare time,
the volume binding when available or the assignment reason. Read
`realization` for requested and achieved credit, recovery limits and caps.
Legacy minute-only inputs retain their previous wire results.

## Selection, alternatives, and explanations

The planner consumes the exercise catalog and selection requirements. It uses
typed objectives for target match, preferences, movement variety, exercise
reuse, equipment transitions, and target duration. Hard constraints are never
converted to score weights. Ties use an explicit stable-ID or seeded policy,
and candidate and complete-assignment search spaces are bounded.

Each selected adaptive slot includes bounded alternatives from the same
selector pass, including local rank, score contribution, duration estimate,
and whether it ranked lower because of score, deterministic tie-breaking, or a
global assignment tradeoff. Planner decisions and omissions use stable typed
reason codes and retain planner provenance. Exercise-local prescription
explanations remain attributed to the progression method that produced them.

## State and active workouts

Composition is pure and proposes no durable program change. Hosts may pass the
resulting multi-exercise recommendation into the existing recommendation
instantiation and active-workout lifecycle. Completion and program/progression
state acceptance remain separate explicit host decisions.

Future recovery, volume, capability, and preference-learning systems can feed
typed intent, eligibility, or objectives into the composer. They do not need
to take over exercise selection, progression prescription, or state
acceptance.
