# First-party program library

Use `caudex.programs.library.execute(arena.allocator(), request)` in Zig.
C and WASM callers use the existing `adaptVolume` operation with the
[adaptive v1 payload](../../schemas/adaptation/v1/adaptation.schema.json).
The [npm example](../../packages/npm/workout-engine/README.md) shows the
same calls in TypeScript. No new ABI symbols or persistence are required.

## Choosing a program

Start with `{"version":1,"operation":{"program_library":{"list":{}}}}`.
Each entry reports a stable ID, version, applicability, trade-offs, supported
equipment, minimum completed workouts, initial sets and repetitions,
frequency, rotation length, default minutes and permitted overrides.

| ID | Sessions per week | Rotation | Intended use |
| --- | ---: | ---: | --- |
| `full_body_2` | 2 | 2 | More work per visit |
| `full_body_3` | 3 | 3 | Alternate squat, hinge and press emphasis |
| `full_body_4` | 4 | 4 | Fewer primary sets per visit |
| `upper_lower` | 4 | 4 | Two exposures per region |
| `push_pull_legs` | 3 | 3 | Dedicated movement days |
| `hypertrophy_specialization` | 3 | 3 | Chest emphasis with a scheduled fourth-week deload |
| `adaptive_hypertrophy` | 3 | 3 | Adjust primary volume from accepted feedback |
| `rolling_recovered` | 3 | 3 | Prioritize the readiest region at each opportunity |
| `novice_linear` | 3 | 2 | Alternate two sessions across week boundaries |
| `intermediate_strength_hypertrophy` | 4 | 4 | Heavy primaries and higher-rep assistance |
| `powerlifting` | 3 | 3 | Fixed squat, bench press and deadlift practice |

Discovery lists the original v1 recipes. To opt into activity-based time
estimates, explicitly pass `"version":2` in the **selection**, for example
`{"example":{"id":"full_body_2","version":2,"equipment":"barbell"}}`
inside the same `program_library` operation. The envelope stays at version 1.
This creates a distinct definition and fingerprint. Start a new instance to
switch timing policies. Existing v1 snapshots retain their costs and behavior.

Every selection accepts a version (default 1) and an equipment profile
(default `barbell`). The barbell kit requires a barbell, plates, rack and
bench. `home_gym` adds a dumbbell. The single-equipment profiles are
`dumbbell` and `machine`. The `travel` profile uses unloaded bodyweight
work. Powerlifting requires the barbell or home kit. The intermediate program
requires at least one workout with a completed set in the selected catalog.
Other programs can start without history.

## Running a rotation

The following Zig excerpt assumes a caller-owned arena and the caudex module.
The result borrows request data and arena storage. Keep both alive or serialize
the complete snapshot before releasing them.

```zig
const library = caudex.programs.library;
const allocator = arena.allocator();
const sample = try library.execute(allocator, .{ .example = .{
    .id = .full_body_2, .version = 1, .equipment = .dumbbell,
} });
var input = sample.example;
input.minutes = 28;
const run = try library.execute(allocator, .{ .instantiate = input });
if (run != .saved) return error.MissingPrerequisite;
const next = try library.execute(allocator, .{ .prepare = .{
    .saved = run.saved,
    .as_of = try caudex.training.Timestamp.parse("2026-01-04T12:00:00Z"),
} });
const result = try caudex.adaptive_workflow.execute(&arena, .{
    .version = 1, .operation = .{ .compose = next.prepared.compose },
});
if (result != .session) return error.CompositionFailed;
```

1. Use `select` for an exact version and equipment check. `example` returns
   a runnable instantiation request with sample IDs, equipment and, when
   required, a workout ending on 2026-01-01 at 12:30 UTC. Use real host
   identifiers, inventory and history for a real run.
2. `instantiate` returns `saved` with the complete definition, exercise
   catalog, active instance, initial state, history and composition settings.
   A `missing` result names the failed requirement, relevant ID or minimum.
   An unknown version never silently selects a newer version.
3. `prepare` accepts the saved snapshot, an explicit timestamp and optional
   recovery observations. Send `prepared.compose` through the normal
   [composition pipeline](adaptive-volume.md). Apply host restrictions and
   accepted exercise states to that request before composing. The example
   external loads of 20 kg for main work and 5 kg for assistance, with
   2.5 kg increments, demonstrate the protocol. Calibrate them to the
   athlete and actual equipment before use.
4. After completion use [checked acceptance](declarative-programs.md#restore-and-resolve-a-visit)
   with `source: { recipe: saved }`, `action: "accept"`, `disposition: "completed"`,
   the original `as_of` and observations, and `proposal: prepared.on_completion`.
   Save the checked state and occurrence atomically. Save exercise progress
   separately by lane. A partial or abandoned session requires a host decision.

## Recipe visits without a workout

Supply a frozen snapshot as above or reconstruct it from the exact version,
equipment, definition minutes, any accessory override, instance and athlete
IDs and current state. Omit state only when starting a run. For example,
the [executor fixture](../../fixtures/operations/program-visit-v1.json)
proposes a first skip with `source.selection`. Scheduling needs no inventory,
successful prescription or minimum history. A changed kit or budget cannot
reuse an existing cursor. Start a new instance deliberately to change the pin.

For rolling order, save and replay the original bounded history in the source,
plus `as_of` and any observations in the request. This uses preparation's
readiness ranking. Without `as_of`, visits use cursor order and reject
observations. Missing history contributes no evidence. A true
`future_observations_required` means readiness can change the next role.
For validation alone omit the instant and observations. Never infer a
readiness-selected occurrence from an old cursor alone.

## Overrides, readiness and replay

To replace the accessory on the first barbell full-body day, supply
`"accessory":{"role_id":{"bytes":"squat-day"},"exercise_id":{"bytes":"barbell-calf-raise"}}`
at instantiation. The exercise must exist in the selected catalog and cannot
duplicate required work. Each role has one optional accessory. The v1 hard
`minutes` budget charges 12 minutes for the primary and 8 for each other
slot before volume adjustments. A 28-minute full-body session drops the
accessory. A budget below the required work returns the minimum.

Version 2 keeps the same finite roles, progression and set targets. Prepared
candidates carry `activity` with `minutes: 0` so composition can recalculate
time when the set budget changes. Read the estimate from the composed plan.
The policy charges
three seconds per rep (six for lunges and single-leg calf raises), 180 seconds
between sets at five reps or fewer, otherwise 150 for the primary, 105 for
support and 75 for the accessory. Setup costs 30 seconds unloaded, 120 with
a barbell and 60 otherwise. Loaded primary work includes another 180 seconds
for warm-up. Each subsequent exercise adds a 60-second transition. Round up
each slot to whole minutes after summing its costs. Scheduled set ceilings
reduce the estimate. Feedback adjustments change it by three minutes per
primary set. These are planning assumptions based on configured targets,
not measured times or predictions of individual rep speed.

Instantiation requires enough minutes for the most expensive required role
in a normal rotation. For example, v2 barbell `full_body_2` requires 27 minutes
and includes the first accessory at 33. At 45 or 60 minutes that day still
ends after the four authored lifts. No extra volume is authorized by spare time.

Rolling selection uses the shared recovery model with prior workouts and
current observations. Unknown readiness scores 500,000 out of 1,000,000.
Ties follow rotation from the accepted cursor. Stronger evidence can repeat
or defer a role. The choice affects only the pending occurrence.
Specialization keeps the primary fixed and uses the mesocycle policy to
limit each lane to one set at five reps in reserve in microcycle index 3.
The block ends after that rotation.

Feedback-adaptive sessions supply a muscle target and a bounded primary
set budget. Pass accepted volume adjustments in `compose.accepted`. Separate
current-window workouts in `compose.snapshot.history` from earlier workouts
in `compose.prior_history` so each contributes once. The host decides
whether to retain proposed adjustments.

Persist the full snapshot and replay with the same state, history, timestamp
and evidence. Preparation reads the frozen definition and exercise facts
without consulting current catalog defaults. Its fingerprint covers program
configuration, exercise facts, equipment, focus, time and selection behavior.
History and accepted state can evolve separately. Instantiate a new snapshot
to change the underlying prescription. The fingerprint detects mismatches
and is not an authentication mechanism.
