# Multiple training goals

The [adaptive compose operation](adaptive-volume.md) accepts a resolved
`goals` snapshot, optional `goal_sources` and up to 16 `goal_managed_slots`.
Zig callers can pass `athlete_profile.Resolved.goals` and `.goal_sources`
directly or call `programs.goals.resolve` with a caller-owned arena before
planning. Keep the request and arena alive while reading the result.
C, WASM and npm share the [adaptive v1 schema](../../schemas/adaptation/v1/adaptation.schema.json).
Existing requests can omit all three fields.

## Example

Given a program with a squat lane and an optional arm lane, merge these
fields into the existing compose request. The program supplies the catalog,
candidate pools, hard restrictions, load calibration and duration estimates.

```json
{
  "goals": {
    "primary": { "family": { "powerlifting_practice": {} } },
    "secondary": [{ "family": { "strength": {} }, "weight": 1 }],
    "requirements": [
      { "slot_id": "squat", "kind": "practice", "exercise_id": "back-squat" },
      { "slot_id": "arms", "kind": "maintenance", "minimum_sets": 2 }
    ],
    "target_minutes": 35
  },
  "goal_managed_slots": [{ "bytes": "squat" }, { "bytes": "arms" }]
}
```

The squat must use the specified exercise and the arm lane must survive
trimming. Without the secondary, the squat defaults to five triples.
With strength as a secondary it gets four sets of four. Changing the primary
to hypertrophy, dropping the secondary and replacing both requirements with
a squat priority gives five sets of ten and four optional arm sets.

## Policy and precedence

These are deterministic programming defaults for fresh exercise-policy
lanes explicitly delegated by the host. They express session intent.
The host's schedule determines how often the role occurs.

| Outcome | Sets × reps | Target RIR | Progression |
| --- | --- | --- | --- |
| Hypertrophy | 4 × 10 | 2 | Dynamic RIR |
| Strength | 3 × 5 | 2 | Load increment, rep increment for bodyweight |
| Powerlifting practice | 5 × 3 | 3 | Dynamic RIR |
| General fitness | 2 × 8 | 3 | Rep target |
| Muscular endurance | 3 × 18 | 3 | Rep increment |
| Maintenance | 1 × 8 | 4 | Rep target |

The primary selects progression and effort. Only effort-aware policies use
RIR directly. Secondary weights average sets and reps, rounded half up.
The primary weight defaults to two and is raised to at least the total
secondary weight. Each secondary defaults to one. Zero-weight secondaries
have no vote. Without a primary the highest weighted positive secondary
leads, with ties settled by ascending family tag. The explicit weight sum
cannot exceed 1000. Custom outcomes and the legacy `limited_equipment`
goal return `UnsupportedGoal` in this strategy. Use `equipment_mode` for
constraints. Body composition is descriptive. No fat loss is predicted.

- A priority adds one managed set and ranks otherwise unranked slots by
  descending weight then ascending slot ID. An optional priority may be
  omitted. Practice and maintenance each require an exposure in this role.
  Maintenance uses the requested floor. Bounds intersect on each slot.
  Exercise pins narrow existing selection, including exclusions and restrictions.
- Authored lanes remain intact unless delegated. Accepted state, techniques,
  reference-load prescriptions, timed work and other methodologies stay
  under program control. Explicit set ceilings remain in force. An optional
  volume `budget` delegates adjustment of one lane inside the allowed range.
  Without a budget the existing composer checks the resulting prescription.
- `bodyweight_only` requires both a bodyweight policy and affirmative
  bodyweight loading metadata. `limited_equipment` requires declared
  equipment for loaded work. Both respect available equipment and exclusions.
- Supply duration estimates for the resolved work before any budget trials.
  A direct `constraints.short_session_minutes` overrides the goal target.
  The solver minimizes unknown estimates, then minutes over target, then
  rewards retained optional work. Required work can exceed a soft target.
  A hard maximum still rejects unknown or excessive duration.

## Reading the result

`session.goal_intent` records sorted goals and aligned sources, blended
defaults, each slot's purpose, source and bounds, optional omissions and
time outcome. Compare it with `plan.omitted_slots`, the realized prescription
and volume accounting to see which work was sacrificed. A null source map
means the caller supplied goals directly without layer provenance.

`goal_conflict` identifies incompatible exercise pins, disjoint set ranges,
unknown slots, too many mandatory exposures or a final prescription outside
the bounds. The existing `unsatisfiable`, `volume_conflict` and
`search_exhausted` results retain their more specific evidence.
No result mutates a profile, schedule or accepted lane.
