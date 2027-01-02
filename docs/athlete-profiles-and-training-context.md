# Athlete profiles and training context

Caudex models persistent training intent separately from the facts of today’s
session. Resolve them once, pass the resulting snapshot to recommendation
logic, and retain the relevant resolved values with the recommendation.

## What belongs where

`AthleteProfile` answers “what is generally true about this athlete?” It has a
stable opaque `id`, programming revision, optional display metadata, structured
goals, experience, schedule/duration/unit preferences, exercise preferences,
muscle priorities, persistent restrictions, reusable equipment locations, and
capability observations. It is not an account, authentication user, program,
workout record, or derived athlete state.

`TrainingContext` answers “what is true right now?” It selects a location and
equipment delta, sets today’s time constraint/goal, and carries temporary
preferences, restrictions, required/excluded exercises, and readiness
observations. It does not persist by implication.

`ProgramTrainingContext` is a program block’s specialization. A program may
fix bench press or emphasize chest for six weeks without changing a profile that
normally likes incline dumbbell press. Calculated volume, recovery, and
capability estimates are future derived state, not profile fields.

## TypeScript example

```ts
import {
  defineAthleteProfile,
  createCaudex,
  type TrainingContextLayer,
} from "@caudex-workout/engine";

const profile = defineAthleteProfile({
  id: "athlete-1",
  revision: 17,
  goals: { primary: { id: "hypertrophy" } },
  experience: { resistanceTraining: "intermediate" },
  schedule: { preferredSessionsPerWeek: 4, cadence: "rolling" },
  duration: {
    preferredMinutes: 60,
    acceptableMinimumMinutes: 45,
    acceptableMaximumMinutes: 75,
  },
  units: { load: "pounds" },
  exercisePreferences: [
    {
      targetKind: "exercise",
      targetId: "incline-dumbbell-press",
      level: "preferred",
    },
    {
      targetKind: "exercise",
      targetId: "bulgarian-split-squat",
      level: "excluded",
    },
  ],
  musclePriorities: [
    { muscleId: "chest", priority: "emphasize" },
    { muscleId: "lateral-delts", priority: "emphasize" },
  ],
  locations: [
    {
      id: "commercial-gym",
      equipment: [
        { equipmentId: "dumbbell" },
        { equipmentId: "barbell" },
        { equipmentId: "cable-station" },
        { equipmentId: "adjustable-bench" },
      ],
    },
    {
      id: "home",
      equipment: [
        { equipmentId: "dumbbell" },
        { equipmentId: "adjustable-bench" },
        { equipmentId: "pull-up-bar" },
      ],
    },
  ],
});

const session: TrainingContextLayer = {
  locationId: "home",
  availableMinutes: 35,
  equipment: { removals: ["pull-up-bar"] },
  restrictions: [{
    id: "no-overhead-today",
    targetKind: "movement_pattern",
    targetId: "overhead-push",
  }],
};
const engine = await createCaudex();
const { resolved, issues } = engine.resolveTrainingContext({ profile, session });
engine.dispose();
if (!resolved) throw new Error(issues[0]?.message);
```

`resolved` preserves the normal 60-minute preference and exposes 35 minutes as
today’s hard limit. Its effective equipment is dumbbells plus adjustable bench,
not commercial-gym equipment; it carries the temporary overhead restriction,
persistent chest priority, and profile revision/fingerprint. Supply the same
profile and context in `athleteProfile` and `trainingContext` on a canonical
recommendation/program request. Recommendation provenance captures the
resolved training context needed for explanation and replay.

## Query contract and migration

Use the [v1 executor operation](contracts/operation-index.md) or the initialized
npm method for the same rules as recommendations. Supply a profile and optional
program, session and final request layers. A successful query returns an empty
`issues` array and a `resolved` snapshot with `goalSources` and `readinessSource`. A rejected query omits the snapshot and
returns the first domain issue with its code, path and message. A merged
required/excluded conflict includes the exercise ID. Malformed wire data
and resource failures remain executor errors.

Omitted and empty readiness lists inherit. A nonempty list replaces earlier
observations. Set `clearReadiness: true` to discard them. Combining a clear
with nonempty observations in one layer is invalid. The standalone synchronous
npm helper retains its original behavior, including clearing with an empty
array and preserving duplicate override IDs. When migrating, make clears
explicit and expect equipment overrides to retain only the first occurrence
of each ID. An absent equipment override inherits, while `override: []`
removes all prior equipment before applying that layer’s deltas.

The Zig entry points are `athlete_profile.resolve` and `resolveWithIssue`.
Keep input slices alive while using the snapshot and call `deinit` once on
the owned result. The profile fingerprint identifies an ID and revision.
Different content can share both. Preserve the actual snapshot for replay.

## Combining goals in adaptive planning

Use a primary outcome and optional weighted secondary outcomes. The built-in
training goals are `hypertrophy`, `strength`, `powerlifting-practice`,
`general-fitness`, and `muscular-endurance`. The sum of supplied outcome
weights cannot exceed 1000. Body composition is descriptive context. A
workout prescription cannot determine whether someone loses body fat.

Use `equipmentMode` to constrain exercise eligibility independently of the
outcome. Choose `bodyweight_only`, `limited_equipment`, or `unrestricted` and
supply the actual inventory and restrictions to the planner. The legacy
`limited-equipment` goal ID remains readable. Use `targetMinutes` for a time
objective and the session's hard maximum for a strict limit.

Each goal field uses the most specific supplied value, from profile through
program and session to explicit request. A nonempty secondary list replaces
the earlier list. Promoting an inherited secondary to primary removes it from
the secondary list. Slot requirements accumulate across all four layers.
Up to 128 secondary goals and 128 combined requirements are supported.
Each requirement names an authored slot and can specify an exercise,
positive set bounds, and a positive weight. Minimum sets and weight each
default to one. The resolver preserves conflicting requirements so the planner
can report which slot is infeasible.

```ts
import { createCaudex, toAdaptiveGoals } from "@caudex-workout/engine";

const engine = await createCaudex();
const { resolved, issues } = engine.resolveTrainingContext({
  profile: {
    id: "athlete-1",
    goals: {
      primary: { id: "powerlifting-practice" },
      secondary: [{ id: "strength", weight: 2 }],
      requirements: [{ slotId: "arms", kind: "maintenance", minimumSets: 2 }],
    },
  },
  session: { goals: { targetMinutes: 30 } },
  program: { goals: { requirements: [
    { slotId: "squat", kind: "practice", exerciseId: "back-squat" },
  ] } },
});
engine.dispose();
if (!resolved) throw new Error(issues[0]?.message);
const intent = toAdaptiveGoals(resolved);
```

Spread `...intent` into the adaptive `compose` request alongside the authored
slots and `goal_managed_slots`. The helper translates field names and goal
IDs, including custom IDs. Supply equipment, restrictions and hard limits
through the usual planning inputs. The projection carries goal intent only.
`goalSources.requirements` identifies the source of each requirement at the
same array index. Legacy canonical recommendations without the new goal
fields omit `goalSources` to preserve their serialized fingerprints.

## Locations and equipment

A `TrainingLocation` is a reusable equipment inventory, not a physical address.
Selecting it establishes the baseline. Equipment `override` replaces that
baseline, then `removals` are applied, then `additions` are added. Session
deltas apply before a final explicit request delta. Do not also build a second
effective-equipment list elsewhere; use the resolved list. Structured exercise
knowledge evaluates required equipment and restriction metadata, not names.

## Preferences and restrictions

`preferred` affects ranking, `deprioritized` reduces ranking, `excluded`
forbids a target, and `required` carries an inclusion constraint. These are
different values, not aliases for a list of exercise IDs. Targets can be a
specific exercise, family, movement pattern, or equipment category.

Persistent restrictions and temporary restrictions accumulate. A session cannot
silently erase a persistent hard restriction. Required and excluded exercises
also accumulate across program, session, and explicit request layers. If the
same exercise appears on both sides, resolution fails with a structured issue;
it does not guess a winner. Equivalent checks expose an active restriction that
makes a required exercise incompatible, or unavailable effective equipment.

## Resolution and explanations

The resolver uses field-specific rules, summarized in
[ADR-0009](adr/ADR-0009-athlete-profiles-and-training-context.md): session or
explicit goals/time override normal preferences, equipment applies location
deltas, while restrictions/requirements accumulate. `ResolvedTrainingContext`
retains each preference, restriction, priority, and exercise constraint with
its source (`athlete_profile`, `program`, `location_profile`, `session`, or
`explicit_request`). Hosts can use this structured provenance in an interface
without parsing prose.

Invalid ranges, duplicate stable IDs, contradictory preferences, unknown
locations, malformed observations, invalid capability measurements, and
contradictory equipment deltas are validation issues. Missing data has no
invented default: no experience means unknown, no readiness means no
observation, and no muscle priority means no explicit priority.

## Observations, not calculated state

Readiness is time-bound input such as an athlete-reported soreness value and
provenance. It is not a recovery score. Capability observations are evidence
such as a recent performance or externally supplied estimated 1RM. They are not
progression method state. Future models may interpret either value, but do not
silently change explicit preferences or profile fields from behavior.

## Historical behavior and persistence

Hosts advance the profile revision for programming-relevant changes; the
resolved snapshot records that revision and its fingerprint. Persist or export
the profile/location state when an adapter supports it, but persistence is never
required: a custom host can provide a minimal `{ id: "opaque-id" }` profile and
direct request snapshots. Do not export host account/auth details.

The recommendation stores the minimal resolved decision inputs it used. If a
profile changes from chest emphasis at revision 17 to back emphasis at revision
18, replaying a revision-17 recommendation still uses its captured context; it
does not query revision 18. Workout swaps likewise remain workout events, not
implicit profile edits.

## Current scope

Context resolution supplies an explicit snapshot. The adaptive composer
applies goal policies when given that intent. Passing a profile to a legacy
recommendation alone does not opt an authored slot into goal management.
The legacy externally loaded session and fixed-session endpoints reject
`bodyweight_only`, `limited_equipment`, and mandatory practice or maintenance
requirements as invalid requests. Use adaptive composition for these inputs.
