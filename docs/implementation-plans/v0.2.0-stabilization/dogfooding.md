# v0.2.0 browser dogfooding remediation

## Re-entry

**Round four · DF52, 31 December 2026.** [W22](#w22--one-active-program)
supersedes the separate schedule model in W05, W10, W12, W13 and W21.
Use the revised W15 field gate for the combined workflow. Earlier counts
and dated build records describe their original runs.

Make the offline PWA reliable enough to be someone's only everyday workout
tracker. Keep decisions reproducible from explicit inputs and explainable
across hosts. **W01 complete at `4a08ef6`. W02 complete at `e98c995`.
W03 complete at `e159991`. W04 complete at `022c3c7`. W05 verified locally on 2026-12-29.
W06 verified locally on 2026-12-29.
W07 verified locally on 2026-12-29.
W08 verified locally on 2026-12-29.
W09 verified locally on 2026-12-29.
W10 verified locally on 2026-12-29.
W11 verified locally on 2026-12-29.
W12 verified locally on 2026-12-30.
W13 verified locally on 2026-12-30.
W14 verified locally on 2026-12-30.**
**W15 local qualification recorded on 2026-12-30. Field and final release
gates remain open.** See the [qualification matrix and trial plan](qualification.md).
Use a parallel log until installed phones demonstrate reliable recovery over
several weeks. The frozen intake and initial probes below remain the baseline.

**Round three · DF47–DF51.** W17–W20 extend W10/W12, W08, W07 and W13
respectively. W21 revisits the W05/W10/W12 program distinction. W16 was
unassigned. Source review at `384aaf4` reopened DF01, DF40, DF17, DF15,
DF35 and DF25. No report establishes a regression from a known good build.
The [round-three checks](#round-three-qualification) supersede those
earlier closure decisions. Next, use the [integrated evidence and field gate](qualification.md#integrated-evidence)
to qualify the same build on installed phones. Keep the release on hold.

Use this sequence for dogfooding. Reuse the [stabilization roadmap](roadmap.md)
for contracts and gates, [implementation notes](implementation.md) for prior
work and [capabilities](capabilities.md) for original scope. The older handoff
recommends correction first. This checkout already has browser set corrections
and varied template editing. W09 reopens the deferred browser journal scope.
The journal requires confirmation for dependent state changes and never
accepts replayed proposals.

Keep the intake frozen. Update the audit by ID with decision, status, change
reference, failing then passing regression and verification date. Split work
under the same ID if necessary. Close only after its acceptance checks pass.
Repeat W15 against all 52 IDs after W22. Open decisions and dependencies appear
in the sequence and corresponding entries. Check the checkout and build
identity before comparing a deployed app with these results.

## Immutable intake

### First round

- DF01 — why does the optional program show a bench estimated max (that's one exercise, why hardcode that and why there)?
- DF02 — each workout seems to only have two or three exercises with each having three sets, even when it's obvious that you could fit more into 45 minutes
- DF03 — The create athlete button is confusing in that it doesn't specify that it starts a program
- DF04 — you should be able to add exercises at the proposed workout page
- DF05 — during the workout, what is the "use as target" button?
- DF06 — in the workout, after hitting "add exercise", hitting "suggest for my equipment" limits the drop-down options without notifying the user and there's no way to reset the drop-down list to all exercises
- DF07 — "add set" doesn't use the current set to automatically fill the load, reps, etc values
- DF08 — probably need a timer to help populate actual duration, also need a better field for time than just numbers of seconds
- DF09 — is there a way to have holding the plus and minus buttons increment the values repeatedly while holding?
- DF10 — "remove exercise" button should be red
- DF11 — "search alternatives" isn't clear that it's filtering the "replacement" drop-down; make it a better UX
- DF12 — "keep screen on" toggling to " allow lock screen" is confusing, especially because it doesn't prevent the lock screen
- DF13 — there's an "add set" but no "remove set"
- DF14 — "x logged • y left" should include "set" or "sets"
- DF15 — integrate the current exercise drop-down with the current exercise's title/name so it's one thing
- DF16 — auto rest should be "default" or a number input instead of a drop-down of hardcoded values
- DF17 — it should slowly blink several times (or otherwise visually indicate) and do a notification when the rest is done
- DF18 — the page should flash (or otherwise visually indicate) when finishing the last set of an exercise and transitioning to the next exercise
- DF19 — "record set" should be as big a button as "start rest"
- DF20 — workout summary's "performance" drop-down is confusing because we've already recorded load/sets/reps/duration; "conditions" drop-down is also confusing
- DF21 — why can't added or swapped exercises get program targets?
- DF22 — "cancel edit" should be red
- DF23 — what does "save without advancing" do? Advance vs don't advance is confusing
- DF24 — show a settings icon for the link/button instead of the word "settings" in the header
- DF25 — what's the training rotation drop-down values vs the original drop-down choosing a program when creating an athlete
- DF26 — should be able to provide name when creating an athlete
- DF27 — "equipment kit" drop-down options are too limited
- DF28 — "main load", "assistance load", and "increment" all say "(kg)" even when lbs has been selected
- DF29 — "New rotation · changing the program, kit or time limit starts at visit one." Does that mean the next visit?
- DF30 — what does "missed session" do? Because it seems like it should allow you to record a session at a different time because you forgot to record it (but it should be "add previous session"). "Missed session" should stay "mark session as missed" to actually miss the session in the program/progression
- DF31 — there's no button to delete a workout from history (make sure it's red)
- DF32 — there's no way to add an exercise to an existing template
- DF33 — "move exercise up" and "move exercise down" should have arrows
- DF34 — the history page should have a subpage showing the upcoming scheduled workouts (or wherever makes the most sense to put that, maybe a new page or a renaming of the history page)
- DF35 — the progress page should have a few graphs
- DF36 — there should be a timer for the whole workout that pauses when you press "pause" (do we have a field for total recorded workout time and/or for each exercise?)
- DF37 — should also be able to make a program from a collection of templates

### Second round

- DF38 — in "new custom exercise", "exercise equipment" should be multiple choice (the engine should support this), "exercise modality" should also be multiple choice, there should be a "secondary muscle" input that's multiple choice
- DF39 — the items in "Usual equipment" should have a place where you can view what equipment that entails, they should be duplicate-able, and the user should be able to make custom equipment collections
- DF40 — "bench progression" drop-down seems too specific to one exercise to hardcode (there are a number of things hardcoded to "bench" when they shouldn't be)
- DF41 — the athlete name at the top should be a drop-down when there is more than one athlete saved (make it fit in visually)
- DF42 — next to athlete name at the top should be the equipment set game (as a drop-down; make it fit in visually)
- DF43 — "Delete athlete" should be red
- DF44 — what does " request persistent storage" do? Isn't that automatic?
- DF45 — I'm convinced that half the things on the developer page don't actually work (the values don't seem to change when I change inputs)
- DF46 — does "undo last restore" restore what was there before the backup was loaded or does it just delete?

### Third round

- DF47 — when creating a new athlete, why are there progression drop-downs for specific exercises? That seems like a per exercise preference to establish at a different time/maybe within the exercises page (having a default for the program, then a per program per exercise preference savable on the exercise page)
- DF48 — the flashing part of the rest timer doesn't return to normal when it's done flashing
- DF49 — "Barbell squat · Set 1 recorded." Feels like a duplicate of the "Barbell squat · 2 sets left" drop-down; have the former disappear after a few seconds (keep the drop-down, but make it fit in better visually like the equipment selector in the top
- DF50 — I also don't see any graphs on the progress page; there should be a bunch of graphs
- DF51 — why is programs separate from library programs?

### Fourth round

- DF52 — During dogfooding, the distinction between selecting a program and independently selecting a training rotation remains unintelligible.

## Investigation and verification baseline

DF42 means equipment set **name**. The observation above preserves “game”.

Ran `node tests/e2e/run.mjs local` against the fresh package with Zig 0.16.0
and Node v23.2.0 (guide specifies Node 24). Initial sandboxed npm pack lacked
cache access. Rerun with access passed **72/72 desktop Chromium**. See
[runner and profile guide](../../development/browser-e2e.md), `tests/e2e/artifacts.mjs`
and generated `zig-out/e2e/provenance.json`. This is local evidence only.
No installed-device, OS notification, screen-lock or release qualification.

Additional one-off Playwright checks used the same packaged site on loopback,
fresh pages at 360 × 720. Repeat with the accessible selectors in
`athlete.spec.mjs` and `mobile-workout.spec.mjs`.

1. Leave initial defaults, choose each guided Program in turn, Create athlete,
   Generate workout. Adaptive chest and Upper / lower each gave three dumbbell
   fly and three bench sets. Full body A / B gave three sets each of squat,
   bench and dumbbell row. All headers said 45 min. No elapsed work measured.
2. Select No program, Create athlete, Start empty workout, search bench press,
   choose `bench`, Add exercise. Record set measured 160 × 54 CSS pixels,
   Start rest 328 × 48. Enter 81 lb and 7 reps without recording, Add set.
   Both new fields were empty. Edit exercise & sets exposed Remove set.
3. Expand Add exercise with empty search. Suggestions changed 60 choices to
   8 with “Suggested for your equipment and preferences”. Type b and clear
   to return to 60. This is a capped search, not the entire catalog.

## Sequential work and acceptance register

Each heading owns its entries. See each workstream for current resolution and verification status. Findings below are source inspections unless measured
above or explicitly exercised by a named test. Spec names abbreviate
`tests/e2e/specs/<name>.spec.mjs`. They identify existing adjacent coverage,
not proof of the new checks after the arrow. Browser paths are relative to
`examples/browser/`. Host owns UI, clock, permissions, identities and storage.
Shared decisions belong in Zig. For changed contracts follow the
[SDK plan](../programming-tracking-sdk.md) and [npm plan](../v0.2-library-ergonomics.md),
including relevant JSON/schema, C/WASM, TypeScript, compatibility fixtures,
migration, release metadata and deterministic cross-surface tests.

### W01 — Dogfooding preservation and architectural audit

Complete for DF01–DF46. Preserve this baseline, including counterexamples.
The sequence is cumulative. Resolve a later dependency at its first consumer
or block that work explicitly. Do not simulate missing rules in JavaScript.

### W02 — Prescription quality and session utilization

**DF02 · resolved locally on 2026-12-28.** Probe 1 reproduced the
underfilled split and full-body roles. Fixed roles priced each lift at 15
minutes and passed every authored slot back to recommendation regardless of
selection. Upper days shared a chest-only target. Bench cost 20 minutes and
fly work cost four per set. Library v1 used 12/8 minutes. More time alone
could neither select missing movement patterns nor justify more chest sets.
The old heading reported the budget alone.

The objective is to preserve required work, realize the accepted muscle share
within caps and recovery limits, then admit complementary work in program
priority order. Stop when the role is complete. With default rest and full
equipment, the packaged first visits now give the following estimates.

| Guided program | Work at 45 minutes | Estimated minutes | At 60 minutes |
| --- | --- | ---: | --- |
| Adaptive chest | Bench 3, dumbbell fly 3 | 21 | Same volume target |
| Upper / lower | Bench 3, dumbbell fly 3, row 2, shoulder press 2 | 34 | Same completed role |
| Full body A | Squat 3, bench 3, row 3, Romanian deadlift 2 | 44 | Same completed role |

For the focused block, six chest sets satisfy the initial share. Extra time
does not authorize a higher target. Accepted history can change that share.
Split lower can add calf raises and lunges. Full body B can add squats.
Low readiness and novice status withhold support. The two-set deload stays
short. Support uses its own exercise lanes, sharing accepted progression
when that exercise becomes required. Fly substitutions and volume evidence
remain chest-specific.

Implementation references are [composition and diagnostics](../../session-composition.md),
[library v2](../../contracts/program-library.md), `src/duration.zig`,
`src/session_composer.zig`, `athlete.js`, `volume-coach.js` and `rotations.js`.
The host authors finite slots and per-lift assumptions. Zig charges setup,
ramp-up, execution, between-set rest and incoming transitions, reprices
volume trials, and returns omissions and unused-time reasons. The preview
shows the original estimate and limiting reason. A shorter eligible plan
is distinct from infeasible required work.

- **W03/W11 prerequisite.** Reuse stable exercise IDs and explicit equipment
  requirements. Every listed requirement must be available in today's
  inventory. Alternative implements remain separate candidates. New guided
  support uses only single-implement definitions. No inference from a name,
  kit label or custom category, and no new persisted exercise shape.
- **W05/W06 boundary.** Today's guided minutes are transient. New library
  rotations opt into definition v2. Existing rotations keep their version
  and frozen time identity. Integer seconds are planning inputs, rounded up
  per slot to minutes. Never write these estimates as performed duration.
- **Regression.** The old previews lacked estimates, support and omission
  explanations. `tests/e2e/specs/athlete.spec.mjs` checks all three probes,
  repeat generation, 44-minute inclusion ±1, 150-second rest, unavailable
  dumbbells, exclusions, readiness, novice, progression and deload.
  `journal`, `programming` and `training` cover lower, seeded evidence, legacy
  timings and rotation replay. Zig composer tests cover 29/30/31 minutes,
  indirect caps and fatigue. `src/programs/library_test.zig` covers both
  versions, no equipment, unilateral cost and 27/33-minute boundaries.
  `tests/typescript_loader_test.ts` compares public aliases and stop reasons.
  `node tests/e2e/run.mjs local` passed 76/76 packaged Chromium tests.
  After clearing stale local build outputs for disk space,
  `zig build check --cache-dir .zig-cache/w02-verify --summary all`
  passed 133/133 steps and 492/492 tests.
- **Limits.** Assumptions are uncalibrated. No elapsed-time measurement,
  post-edit recalculation, general custom timing editor or automatic search
  outside the authored role. Library timing uses program rest assumptions.
  W15 still needs device validation. W03 owns richer requirements, muscle
  attribution and custom authoring.

### W03 — Exercise domain model and custom exercise authoring

**DF38 · resolved locally on 2026-12-29.** The single-choice editor
discarded classification on projection and could not express indirect work
or a pair of alternative setups. The original availability filter flattened
requirements. Selecting only a barbell could admit a bench press, while
requiring the union of two setups could reject both valid pairs.

- **Eligibility.** [Exercise knowledge](../../catalog/exercise-knowledge.md)
  now accepts up to 16 `equipmentConfigurations`. Each is a complete set
  of 1–32 distinct IDs. For example, barbell + flat bench or dumbbell +
  adjustable bench admits either full pair and rejects both cross-pairs.
  Availability, exclusions and requested equipment must agree on a setup.
  A slot pinned to a barbell still needs the barbell even if the exercise
  also permits a cable.
  A nonempty list supersedes legacy IDs and cannot mix with structured
  rules. Existing `required` items and independent `one_of` groups retain
  their semantics. Optional equipment never binds. With no binding rule
  every legacy ID is required. Missing metadata leaves the core unconstrained.
  Inventory search and suggestions omit unknown gear. Select bodyweight
  explicitly for work without implements.
- **Classification and performance.** Up to 16 descriptive `modalities`
  support filtering. The browser falls back to the original category.
  One recording choice defines loading mode, tracking dimensions and
  progression capabilities. Labels cannot enable loaded progression, multiply
  observations or change a prescription. The editor prioritizes the relevant
  measurements while manual logging stays flexible. Only suitable recorded
  load and reps support standalone double progression. Alternative setups
  share an exercise history. The first complete setup supplies the browser
  increment. Use separate IDs for incompatible units, scopes or progression.
- **Muscles.** The editor supports one primary and several distinct secondary
  muscles. Ranking and substitution favor direct involvement. Default volume
  credit is one per primary and half per secondary per qualifying set.
  Recovery scales that credit by demand and effort. Systemic work is still
  attributed by set. Host conflicts fail validation. Nine upstream records
  repeated a primary muscle in the secondary list and broke packaged ranking
  under stricter validation. Zig and npm projections keep the primary once.
  The browser applies the same rule when reading older catalog snapshots
  for calculations, without modifying saved history.
- **W02 integration.** `volume-coach.js` supplies the same requirements to
  adaptive planning and final prescription. The journal bench press and
  dumbbell fly require a flat bench with the implement. Existing timing,
  forced roles, optional support and rotation versions remain intact.
  Custom lifts participate in ranking, substitution, templates, generated
  library workouts and muscle evidence. Guided plans keep their authored
  candidate lists. W04 owns adding extras to a scheduled preview.
- **Migration and W14 prerequisite.** Canonical and adaptive v1 knowledge
  fields are additive. Upgrade strict readers first. SQLite and IndexedDB
  retain embedded definitions with no table migration. Browser backup v2
  carries the new definitions. Restore still accepts v1 and validates the
  checksum, library, captured definitions and references before replacement.
  Existing definitions retain unspecified recording semantics until explicitly
  edited. Used definitions lock semantic edits. Renaming and archiving retain
  the ID and captured names. No accepted state is regenerated.
- **Regressions.** Zig knowledge, selection, solver, load binding, recovery,
  tracking and SQLite portable round-trip tests cover complete and partial
  setups, incompatible modes, role credit, duplicate rejection and replay.
  Catalog tests exercise Zig, npm and a clean package. The TypeScript loader
  exercises WASM eligibility. Packaged `library`, `equipment` and `regression`
  cover editing, restore, cross-pairs, incremental loads and the incline press
  projection. The generated workout test checks three primary credits and
  1.5 for each secondary before starting the next prescription. It then
  restores the generated session from a v2 backup. A missing flat bench
  blocks the guided press without advancing the athlete.
- **Verification on 2026-12-29.** `zig build check --summary failures` passed.
  `node tests/e2e/run.mjs local` passed 79/79 in Chromium. The same package
  passed 10/10 in mobile Chromium with `--reuse --project=mobile-chromium
  equipment.spec library.spec regression.spec`. Physical device and
  deployment checks remain with W15.

### W04 — Exercise selection, customization, and dynamic targets

**Resolved locally on 2026-12-29.** The scheduled proposal and active
workout share selection. The existing laboratory fly example still demonstrates
whole-session recomposition.

- **DF04.** The proposal previously supported only set edits and one fly
  alternative. `customization.js` keeps additions, replacements and overrides
  beside the immutable recommendation. Save edits, remove extras, restore a
  program lift, or cancel before starting. The library offers Add to preview.
  Acceptance stages the original memberships and tracking changes in one
  journal commit. An unchanged proposal retains its original backup shape.
- **DF06 and DF11.** The old suggestion buttons silently replaced a separate
  list and typing dropped the filter. `picker.js` groups search and results,
  exposes the selected mode, counts, pagination and reset, and excludes the
  current exercise on swaps. All exercises includes manual choices. My
  equipment requires a complete W03 setup. Engine suggestions use today's
  available gear, selected lifts, preferences and the exercise being replaced.
  A new query retains the mode and clears stale matches.
- **DF21.** Additions previously had no programming path and swaps copied
  unrelated targets. `targets.js` requests one independent fixed slot through
  `composeSession` with an exercise-specific state ID. The host supplies
  methodology configuration, equipment, the latest matching working session
  and the time left after reserving retained work. The engine checks the
  budget and produces the prescription. Up to three sets are requested, fewer
  on recovery days, partial swaps or tight budgets. The rest of the workout
  stays fixed. Unloaded and timed starter policies can work without history.
  Loaded and assisted work needs compatible evidence. Distance is manual.
  The UI explains missing equipment, incompatible history, unsupported
  dimensions and insufficient time.
- **Ownership for W05.** A change applies to this occurrence. Independent
  work can inform later history but cannot update a displaced program lane.
  `training.js` retains the independent method and original set suggestions,
  tracking revisions and actuals separately. Active additions offer opt-in
  targets. Swaps protect edited sets and drafts, split off only open work
  after logging, and leave blank targets when programming is unavailable.
  Program evaluation still requires the prescribed membership and exercise.
  No engine protocol, accepted progression or released migration changed.
- **Regressions.** Packaged `customization` exercises preview isolation, edits,
  removal, cancellation, reload, failed write and retry, and independent
  targets through acceptance. `library` and `mobile-workout` cover complete
  setups, search, paging, reset, empty results, keyboard and touch. `training`
  replaces the old bench-to-squat target-copy expectation and checks timed
  overrides, actuals, partial swaps and unchanged attribution. The existing
  restore test caught empty customization rows on unchanged starts.
  `tests/browser_targets.mjs` exercises packed WASM with built-in and custom
  lifts, alternative setups, multiple modalities, time limits, readiness,
  mixed loads, kg/lb increments, history, assistance and manual fallback.
- **Verification on 2026-12-29.** `zig build check --summary failures` passed.
  `node tests/e2e/run.mjs local` passed 85/85 in Chromium. The same build
  passed 32/32 with `node tests/e2e/run.mjs local --reuse --project=mobile-chromium customization.spec training.spec library.spec mobile-workout.spec`.
  Physical device and deployment checks remain with W15.

### W05 — Workout lifecycle and program advancement semantics

**Resolved locally on 2026-12-29.** The [browser guide](../../../examples/browser/README.md#finishing-a-guided-session)
describes the actions. The engine still proposes and the host still decides.
See [programs](../../programs.md), [library](../../contracts/program-library.md)
and `tests/program_planning_test.ts`. No change to engine or wire semantics.

#### Schedule and prescription

- **DF25, DF52.** A program resolves its own workout and rest sequence,
  strategy, progression, adaptation and settings. Each athlete follows one
  program at a time. A visit identifies a turn. Its prescription depends on
  current constraints and evidence. Rolling recovery may select a different
  role on a later preview. Independent starts consume no turn.
- **DF29.** Resume the latest instance per athlete and program. Retain the
  frozen version and original definition budget for same-kit replay. A kit
  change rebinds the existing position to the same preset and version with
  its new equipment-specific definition. Match accepted targets by slot,
  exercise and policy. New runs, completed runs and explicit restarts begin
  at visit 1. Previews and abandonment leave the previous position intact.
- Guided cycles pause on switching. Compatible re-entry restores the cycle
  and its last accepted volume decision. A changed build length or effective
  method can require a new cycle. Budget and inventory changes do not.

#### Finishing and missing

| Action | Performed history | Schedule | Saved exercise targets |
| --- | --- | --- | --- |
| Save workout / Complete scheduled visit | Once | Consume current turn | Apply valid proposals |
| Save and keep targets / Keep targets & complete visit | Once | Consume current turn | Unchanged |
| Save as extra workout / Count as extra workout | Once | Repeat position | Unchanged |
| Confirm a missed session or visit | Miss only | Consume one turn | Unchanged |
| Return from miss review | None | Unchanged | Unchanged |

- **DF23.** `athlete.js` and `rotations.js` show the current role, next
  position or cycle end, and targets. The normal save also works without a
  proposal or after evaluation failure. Library finish logs sets before
  opening review. Resolving it updates that entry. Guided review holds the
  completion pending until save. Reload resumes either decision.
  The former “Save without advancing” is extra work in `history.js`. It
  counts toward workout totals, trends and eligible volume, including
  original prescribed credit for guided build work. It does not count
  toward scheduled adherence or advanced plateau samples. No fatigue or
  recovery counter is directly mutated. Actuals can influence later
  composition, readiness, recovery and adaptive volume review. Reviewed
  prescribed lifts are excluded from repeat load evaluation. Unreviewed
  and independent work can still inform recommendations.
- **DF30.** A confirmed skip affects adherence without a completed
  workout, fatigue exposure, volume or load credit. Cancel discards the
  proposal. For library and authored visits use only the schedule
  successor shared by completion and explicit skip. Store a separate miss
  with no completed workout or evaluation. An unlogged workout that actually happened belongs
  to **Add previous session** in W09, with explicit attribution before any
  progression effect. No backfill or retrospective replay in W05.
- **DF20.** Personal summaries previously asked for Performance and
  Conditions even without comparable evidence. `training.js` now offers
  optional chest effort and interruption context only on comparable guided
  chest work. The former describes perceived stimulus. The latter excludes
  the bench comparison from volume advice. Neither changes the recorded
  sets or replaces evaluation. `volume-coach.js` passes one original bench
  outcome to adaptive prepare. Increases and regressions can provide
  positive and negative evidence. Holds, failed evaluations, substitutions,
  interruptions and superseded results supply no inferred performance.
  Legacy explicit reports remain readable. The developer sandbox retains
  deliberate simulation inputs.

#### Regression and handoff

Packaged `training` covers the former time reset, edit/revert, dismissal,
restart preview, kit and program switching, held visits, independent targets,
no matching prescription, interrupted feedback and extra work after reload.
`athlete` covers settings, missed-session cancel, confirmation, reload and
stale-tab retry. `athlete-storage` checks concurrent completion. `journal`
covers the deload boundary. `adaptive-journey` covers correction and replay.
`tests/npm_examples_test.mjs` checks one exposure with contradictory,
interrupted, substituted, unknown, failed and superseded evidence.

**Verification on 2026-12-29.** `node tests/e2e/run.mjs pr` passed 175
desktop and mobile Chromium tests with one expected mobile skip for the
desktop profile test. `zig build check -j2 --summary failures` passed after
freeing disk space for the clean consumer build. Physical devices and
deployment remain W15 checks.

W09–W13 must keep athlete identity, schedule position, prescription,
performed history and accepted targets distinct. Changing equipment
availability or showing an upcoming workout cannot consume a turn. New
program definitions need explicit restart or validated migration. W06
addresses time measurement separately from schedule position.

### W06 — Temporal modeling and workout duration

**DF36 · resolved · workout time.** Start and completion instants already gave wall
span, but the previous snapshot lost pauses. New manual, recommendation and
template starts initialize the [tracking checkpoint](../../contracts/tracking-v1.md#workout-time).
Elapsed time runs from start through finish, including review before the
finish command. Active time includes warm-ups, ordinary between-set rest
and time away from the page. Only explicit pauses stop it. Abandonment
freezes both totals without creating completed history.

The existing `tracking/timer.zig` stopwatch counts only running time
on a host timebase. Its elapsed value corresponds to active time here.
The workout needs both totals, so its checkpoint uses the workout start as
origin and the existing lifecycle status to determine which interval is open.
No second timer status or platform timebase travels with the athlete.

The engine subtracts explicit UTC instants at millisecond precision. Start,
pause, resume and end save cumulative elapsed and active milliseconds.
The PWA projects the open interval from start plus saved elapsed. Ticks,
visibility events, reload and offline recovery only redraw. A forward device
clock change counts like suspension. A time earlier than the checkpoint
displays a warning and cannot advance the lifecycle until corrected. A legacy
workout retains unknown active time even after another pause. History can
still show elapsed time when both endpoints exist.

**DF08 · resolved · timed effort.** A set's `recordedAt` is a single instant. Neither
effort segments nor selection of an exercise establish an interval. People
can alternate movements, browse or correct earlier sets. No exercise timer
or inferred exercise total is recorded. A continuous activity can be logged
as one timed set. Planned duration stays in target metrics, performed
duration in actual metrics. Prescribed rest, the browser rest deadline and
composition estimates never fill either timer.

`examples/browser/duration.js` shares hours, minutes and fractional seconds
across logging, corrections, templates and rest preferences. The earlier
scalar draft is read in its original unit. An explicit stopwatch stores its
start in the journal draft. Stop, pause, starting rest or switching sets or
exercises captures one editable reading. Starting again replaces it. A
nonpositive interval needs re-entry. Recording confirms the displayed value.
The journal retains measured or manual source by set ID through history and
backup. Manual changes replace measured provenance. Older actuals without
a source remain unattributed. An absent actual means unavailable.

**Persistence.** The journal atomically saves tracking state with athlete
edits. A running effort survives suspension and reload. Typing alone remains
an unsaved edit until a save action. Tracking and portable v1 gain optional
timing, including a sibling of the canonical workout on portable completed
records. Upgrade strict readers first. SQLite migration 015 leaves existing
totals null. IndexedDB preserves the optional pair. Evaluation inputs retain
their existing shape. Browser deadlines and drafts stay host-local.

**Regression coverage.** Zig lifecycle and protocol tests cover repeated
pauses, fractional timestamps, offsets, rollback, deterministic replay and
legacy absence. SQLite, portable and IndexedDB tests check migration,
validation and round trips. Browser `training`, `mobile-workout` and
`athlete-storage` exercise timed distance, invalid boundaries, manual edits,
offline reload, two pauses, ordinary rest, backup integrity and legacy
restoration. Switching from a timed exercise to bench work stops the
reading, and a later manual correction leaves workout totals intact.

**Verification on 2026-12-29.** `node tests/e2e/run.mjs pr` passed 181 tests
with one expected mobile skip for desktop profile recovery. The first run
exposed a narrow-screen regression. Optional duration controls now follow
the primary actions for untimed lifts. After clearing stale build artifacts,
`zig build check -j2 --summary failures --cache-dir .zig-cache/w06-verify`
passed. Physical devices remain a W15 check.

### W07 — Active workout interaction and ergonomics

**DF05 · resolved · target scope.** “Use as target” issued one `reviseSet`.
The new **Update this set’s target** action explains its scope beside the
button. Only this open set's target changes. The draft, original prescription
and W04 comparison remain available. Other sets, actuals, rest, future
prescriptions and progression receive no update from this action. W05
finish and acceptance rules still apply.

**DF07, DF13 · resolved · set identity.** Probe 2 exposed an empty Add set
and buried removal. In `training.js`, Add set creates a fresh open working
set. A separate draft carries displayed load or assistance, reps, RPE, RIR,
duration and distance with their source units. A running effort stops on the
source. The copy has no measured provenance, outcome history, target or
actual. With no editor, the last logged result supplies defaults. Duplicate
set still copies kind and plan. Remove set sits beside Add set. Open and
skipped sets disappear immediately. Recorded results require confirmation
showing the set number, saved numbers and irreversible loss. An empty
exercise remains usable.

**DF09, DF19 · resolved · repetitive input.** The click-only controls now
repeat after 400 ms at 100 ms intervals with configured steps, zero floor
and a 65,535 rep ceiling. Pointer capture, cancellation, focus and visibility
handling stop repetition. Keyboard activation steps immediately. The release
click cannot add another step. In `training.css`, Record set spans the row
and is at least as tall as Start rest.

**DF10, DF22, DF33 · resolved · editing.** Red outlined removal actions
distinguish deletion from red text-only Cancel edit, which discards the
correction draft. Exercise and set moves use named arrow buttons in the
workout. Template exercise moves use the same helper in `views.js`.
Focus returns to the moved editor summary.

**DF14 and DF18 resolved, DF15 revisited in W19 · navigation and feedback.** The exercise
heading is a selector keyed by membership and numbered in workout order.
Counts include singular or plural set labels. Per-set drafts survive
navigation. After persistence, a motion-free status names the recorded set
and announces the next exercise or no sets left. Corrections get a separate
acknowledgment. Finishing out of order keeps the final exercise selected
for Add set. Skips never announce a recording. The replacement record
button ignores repeat activation for 350 ms. W08 owns rest expiry signals,
notifications and wake lock. It should keep those separate from recording
and avoid a second transition cue.

**Regression coverage.** `mobile-workout` exercises 360 × 720 touch logging,
720 × 360 landscape at 125% text, reachability, hold and cancellation,
keyboard and mouse input, repeat activation and switching between bench
and timed work. `training` covers target versus actual, warm-up and failed
sets, assistance, correction cancellation, destructive confirmation and
reload. `templates` checks arrow boundaries, focus and persisted order.
The initial portable journey failed on the obsolete “1 logged” assertion.
It now checks the explicit set noun, as do storage and offline tests.

**Verification on 2026-12-29.** `zig build check -j2 --summary failures`
passed. After one extra Space adjustment, suppressing native key-up
activation passed 16 repeated stepper tests. The full local browser run
(`node tests/e2e/run.mjs local --reuse --project=chromium --project=mobile-chromium --workers=5`)
passed 190 tests with the expected desktop-only recovery skip and one
mobile offline repair timeout on reconnect. Two single-worker reruns of
the mobile offline spec passed all eight cases without changes. Physical
device checks remain with W15.

### W08 — Rest timers, notifications, and screen wake lock

Browser host only. W06 workout and effort time definitions are unchanged.

**DF16 · resolved.** `rest.js` uses W06 duration fields for a workout override
of 1–1,800 whole seconds. Previous numeric choices remain valid. Default
uses the recorded set’s dynamic or original applicable prescription, then
athlete settings, then 90 seconds. The source and next duration remain
visible during countdown. Off cancels rest and preserves manual start.

**DF18 · reinforced.** W07’s single recording status becomes a contrasting
banner only when recording moves to another open exercise. Added and removed
sets change which recording triggers the banner. Manual selection, corrections,
skips and the final workout set do not announce an automatic transition.
Recording starts rest only with work remaining. Pause freezes active time
while the rest deadline continues, including on the paused screen.

**DF17 · visual reset revisited in W18.** Refresh, visibility return and reload derive
remaining time from the stored deadline. Expiry gives a persistent status
and three slow border pulses unless reduced motion is enabled. A device-local
receipt and per-rest notification tag suppress repeats. A new interval gets
a new ID. Permission is requested only on opt-in. Without durable receipt
storage the visual cue still works. Alerts and vibration are suppressed
30 seconds after expiry to avoid stale reminders. The service worker displays
notifications on request. It cannot ensure a sleeping page runs on time.

**DF12 · resolved in the host.** `wake.js` separates the workout preference
from the live sentinel, reports denial, failure, release and unsupported
browsers, and retries on visibility return or resume. Opt-out, pause, leaving
the workout and finishing release the lock. A late grant is released when
its request has been superseded.

**Regression coverage.** `mobile-workout` covers custom bounds and reset,
pause, reload, overdue return, transition feedback, skip/restart, denial,
reduced motion and duplicate suppression. `training` checks prescribed
precedence, override, paused expiry and pulse replay. `wake` simulates denial,
revocation, hide/show, pause/resume, opt-out, abandonment and missing support.

**Verification on 2026-12-29.** `zig build check -j2 --summary failures`
passed. In the two-profile Chromium run, 70 cases passed and two failed
because the new precedence test assumed every generated set prescribed
rest. The corrected test uses an explicit timed prescription. All 20 focused
desktop and mobile cases passed on the rebuilt app, including the corrected
test, rotation lookup and pause/resume.

**W15 physical checks pending.** Compare browser tabs and installed PWAs on
iOS and Android. Record OS/browser versions, permission prompts, blocked
and revoked permission, lock-screen delivery, vibration and battery-saver
revocation. Background, lock and force-close across expiry. Check the
deadline on return, absence of repeated alerts, actual screen dimming,
and release after finish. Neither installation nor a held wake lock guarantees
delivery or prevents the OS from locking the device.

### W09 — Historical workout management and reconciliation

**DF30 · resolved.** History → **Add previous session** records actual work
without opening a live workout. The finish time and explicit UTC offset
determine the instant, independent of the journal write time. Optional elapsed
time determines the start. When unknown, the canonical endpoints coincide
and the journal displays elapsed and active as unavailable. Active excludes
only explicit pauses and cannot exceed elapsed. Exercise durations are
manual observations keyed by membership, independent of ordered set metrics.
No intervals are inferred from set timestamps. The shared picker, measurement
and duration fields support repeated lifts, reordering and individual outcomes.

- Independent work is the default. It can inform recommendations, with no
  scheduled credit. Work before the current program's UTC start day stays
  outside its adaptive window. No former program or library kit is inferred.
- Explicitly completing the current guided turn uses the installed
  resolve/propose/accept path once. It requires a finish on or after the
  program start day and after previous resolved turns. Replacing a specific
  miss between neighboring turns keeps its occurrence, original skip receipt,
  cycle and cursor. The corrected completion supplies adherence and training
  evidence. **Mark session as missed** still records no performance.
- Reject future times, duplicate completion instants and ambiguous ordering.
  No backfill synthesizes an old prescription, evaluation or target acceptance.
  A new library visit requires the live library workflow. Resolve active
  sessions and outstanding reviews before changing history.

**DF31 · resolved.** **Edit workout** retains identity and completion time.
Tracked changes increment revision and use `completeForEvaluation`. Direct
snapshots use canonical history validation. Both share reconciliation with
**Correct a set**. Red **Delete workout** confirms effects before saving.
Remove independent and extra records. For resolved guided turns and library
visits retain a hidden schedule receipt without a completion or tracking
snapshot. This preserves later roles, kit restarts and holds. A deleted turn
earns no adherence credit and is never offered as a missed session. This is
a journal removal, not secure erasure of diagnostic logs or previous backups.

**Reconciliation decision.** Follow the
[correction contract](../../tracking/history-and-corrections-cwe-133.md).
The PWA owns direct snapshots and acceptance decisions. It shares the engine's
projection, volume, analytics and scheduling operations. No new SQLite or
tracking command is necessary. Keep one chronological journal. From the
changed evidence onward, supersede dependent decisions, restore each affected
lane and current-cycle volume to its preceding acceptance or starter state,
ignore superseded rotation targets and clear the unstarted preview. Present
these effects before committing. Never rewrite later actuals, prescriptions,
target overrides or equipment snapshots. Preserve current settings and
program changes. Full historical replay would require unavailable context
and fresh user acceptance. Rebuild Last time, records, trends, plateau samples,
fatigue and recovery inputs from surviving facts on demand. New suggestions
use current equipment and policy, with the existing bounded history windows.
Unprescribed sessions provide no invented plateau comparison or planned volume.

**Recovery and regression.** Brought forward the W14 single recovery copy.
Validate and commit the athlete, integrity seal and previous journal together
under the existing revision and stamp checks. Settings → **Undo last history
change** replaces the entire journal including intervening edits. A restore or
another history mutation replaces the copy. Existing backups remain readable.
The packed browser suites `history`, `athlete-storage`, `training` and
`adaptive-journey` cover out-of-order insertion before accepted progression,
earlier corrections and deletion after later completions, miss replacement,
rotation continuation, preview invalidation, duplicate and chronology errors,
cancel, stale tabs, aborted writes, retry, undo, reload, backup and regeneration.

**Verification on 2026-12-29.** The four desktop Chromium suites passed
41 tests during development. The final focused run passed 20 checks across
desktop and mobile Chromium, including repeated corrections after a new
volume review. Earlier accepted and declined volume decisions remain visible.
`zig build check -j2 --summary failures` passed with package builds run
separately from browser packaging. Physical devices remain a W15 gate.

### W10 — Athlete onboarding, switching, and settings

**Locally checked on 2026-12-29. DF01 and DF40 revisited in W17.**
Scope is the personal browser journal.
The developer lab, catalog records, named chest recipe and W05 comparable
chest evidence retain their exercise-specific meaning. No engine contract
or released migration changed.

- **DF03, DF26.** The old Create athlete action obscured enrollment.
  `views.js` accepts a trimmed name on either path. Independent tracking
  starts no schedule. Selecting a guided program previews it. Creating
  the athlete with that program enrolls at session 1 without recording or
  consuming a turn. Programs owns selection. Settings preserves a selected built-in or
  authored program when athlete preferences change. Time and equipment shape the next
  prescription without advancing it. Replacing a customized inventory
  requires confirmation.
- **DF24, DF41.** The Settings gear retains its accessible link name,
  route, keyboard focus and current-page state. `athlete.js` replaces
  the settings-only picker with the name in the training header when
  multiple athletes exist. IDs drive selection and distinguish duplicate
  names. Reload the selected journal, catalog, equipment, schedule,
  tracking and history together. Save changed set drafts before switching
  or leaving Today. A failed write keeps the editor and identity intact.
  Switching neither ends nor pauses a workout. Pause to exclude time away.
- **DF43.** The red Delete athlete action names the profile and identifies
  the local data at risk. `store.js` removes its journal, tracking snapshot,
  seal and both recovery keys in one guarded transaction. Select a remaining
  journal or clear the selection. Exported files remain independent.
- **DF01, DF40.** `guided.js` now supplies roles, deload lifts and methods
  to configuration and prescription. The former universal bench seed is
  confined to the adaptive chest recipe. Each main lift can use double
  progression without an estimate or RPE with a lift-specific starting
  max until an accepted estimate is available. New full-body programs
  default to double progression. New deloads cover bench for chest, bench
  and squat for upper/lower, and the A lifts for full body. Existing plan
  snapshots, scalar pound seeds and legacy lane IDs remain readable.
  Adaptive composition uses the chosen method and original prescribed
  targets. Edited targets previously caused an invalid progression
  configuration during the next exposure. Recovery evidence remains
  available when mixed loads cannot seed a method.
- **DF28.** `rotations.js` previously interpreted all three entries as kg.
  Main load, assistance load and increment now follow the display unit.
  Stored library policy numbers remain kilograms to the nearest gram.
  Preserve unedited values and convert edited inputs at the boundary.
  `training.js` uses the rotation increment and evaluates a converted copy.
  Template edits also preserve the original quantity across unit changes.

**Regression coverage.** Packed browser suites `athlete`, `mobile-workout`
and `athlete-storage` cover names, blank input, direct routes, enrollment,
narrow layout, offline switching, draft write failure, canceled and failed
deletion, and neighboring journals. `adaptive-journey` and `athlete` cover
edited targets, accepted lanes across method switches, kg seeds, squat RPE
and deloads. `units` checks pound defaults, sub-gram rejection, policy
inputs, steppers, repeated unit changes, resume and template precision.

**Verification.** `zig build check` passed. The packed desktop Chromium
run passed 116 tests. After adding the in-place equipment, program, history
and progress isolation regression, all eight focused cases passed on both
desktop Chromium and Pixel 7 emulation. This run used Node 23.2.0 and
Zig 0.16.0. Physical-device qualification remains with W15.

**W11 handoff.** Use the wrapping training-context row for a sibling
equipment selector. Resolve collection identity within the selected
athlete by stable ID, independent of label and library kit. W10 retains
the current per-athlete inventory. W11 owns named collections, migration,
copy and archive behavior. Preserve recorded snapshots.

### W11 — Equipment collection management

**Ownership and migration.** The browser owns reusable environments.
`collections.js` keeps two immutable presets and up to 64 custom records
in each athlete journal. A stable ID selects the usual collection and an
optional second ID selects a temporary one. Names can change. Duplicate
another local athlete’s collection to get a new ID and independent inventory.
This keeps edits, deletion, rollback and exported backups within one journal’s
revision and integrity checks. There is no live link or external dependency.
Existing Full/Home preferences still work. An older inventory appears as
My equipment and migrates on the first collection change. Loading an old
backup alone does not rewrite it. `store.js` rejects malformed inventories,
duplicate identities and dangling selections.

- **DF39 resolved.** Previously the only editable inventory could be
  replaced by a preset. `collection-ui.js` exposes contents during setup
  and in Settings. Inspect, create, duplicate, edit or rename there. Editing
  a preset saves a new usual copy. Explicit duplication leaves the selection
  alone. Switch both references away before confirming deletion. A saved
  workout retains its own inventory, name, increments and bounds, together
  with any session removals. History reads this snapshot. Older entries
  without an environment stay unknown. No archive lookup is required.
- **DF42 resolved.** The header pairs the athlete picker with a wrapping
  Usual/Temporary selector. The [training context](../../athlete-profiles-and-training-context.md)
  projects the usual location and, when needed, an active location. Today
  can remove an additional item. A temporary choice survives reload and
  athlete switching until the workout is saved or abandoned, or the user
  returns to usual. Confirm before clearing a guided or library preview.
  Cancel keeps the proposal and edits. Active, paused and pending sessions
  lock switching and inventory edits. Equipment changes preserve the guided
  cursor, volume history, accepted lanes, recorded sets and library visits.
- **DF27 resolved within the library contract.** `rotations.js` checks
  each allowed recipe against the engine example and labels compatible
  kits and missing items. Barbell includes plates, squat rack maps to rack
  and either bench satisfies generic bench. Travel needs no external gear.
  The kit selects equipment within the program. A custom environment may
  support several recipes without changing their catalogs or fingerprints.

**Prescription boundary.** W03 complete setups govern eligibility, ranking,
swaps and independent targets. The first complete setup supplies the load
source. `equipment.js` applies increments to guided methods, independent
suggestions, library policies and set controls. The browser API exposes
minimum increments. The host maps newly generated loads onto the selected
range and step, starting at the minimum or zero. Library policies retain
gram precision. Enter effective machine resistance and per-hand dumbbell
loads. Arbitrary plate counts and cable ratios remain outside this browser
model. Manual entries, edited targets and prior results are preserved.

**Regression coverage.** `tests/browser_targets.mjs` checks collection
limits and a hotel setup with an offset load grid. Packed `equipment` cases
exercise long names at 320 px, cross-athlete copies, deletion, history,
preview cancellation and locks through review. `athlete-storage` covers
legacy migration, restore and invalid references. `training` covers a
missing home rack, full-gym aliases, travel, constrained dumbbell loads
and rotation previews. `manual-journey` checks offline restoration.

**Verification on 2026-12-29.** `zig build check` passed. The packed
desktop Chromium suite passed 123 tests. After tightening restore checks
for equipment outside the snapshot, all 25 desktop storage, equipment,
history and portability cases passed. Seven focused scenarios passed on
both desktop Chromium and Pixel 7 emulation, including a separate rerun
with saved preview edits before cancellation. Physical-device testing
remains with W15.

**W12 handoff.** Preserve original template targets and started workouts.
Use the active environment when offering compatible additions and keep
authored programs independent of a particular collection.

### W12 — Template editing and user-authored programs

**Resolved locally 2026-12-30.** See the [browser workflow](../../../examples/browser/README.md#build-your-own-program).

- **DF32 resolved.** Previously a populated template could gain an exercise
  only through library detail. `templates.js` now opens the shared workout
  picker in empty and populated templates, including swap, filters and the
  active collection. Cancel discards the draft. An applied edit increments
  the revision. Swapping carries the existing targets forward for review.
  Shared reorder buttons show arrows with accessible direction and object
  names. Individual set edits retain other sets and the existing all-sets
  replacement remains explicit.
- **DF37 resolved.** Previously the browser could start an independent
  template or follow an installed rotation. `program-editor.js` now pins an
  ordered collection of template revisions and per-exercise target choices.
  `authored.js` maps each position to a declarative role, required ordered
  slots and role-local lane IDs. The host bounds the editor to 16 roles,
  16 distinct exercises per role and 32 sets per exercise within template
  limits. One role can repeat for full body, or users can order push/pull,
  upper/lower, PPL or other splits and reuse templates across positions.

**Definition and run.** The browser stores authoring inputs in an optional
athlete journal field. The public compiler validates the definition on save
and restore. `instantiateProgram`, `prepareProgram` and `adaptVolume` compose
a visit in a 12-round rotation without calendar dates. The existing rotation
receipt supplies instance identity, definition fingerprint, before state and
proposed successor. Check occurrence and revision before starting. Preview
does not commit anything. Completion or a confirmed miss advances. Holding retains
the cursor and prior targets. The latest completed round can be followed by
a fresh run. Switching pauses the previous schedule. No engine API,
schema or migration change was needed.

**Prescription and performed facts.** A direct template start stays
independent. In a program, selection, order and set counts are required.
Fixed slots use a non-progressing rep-target policy to reserve work in the
composer. The host replaces those planning metrics with the exact pinned
sets before preview and tracking, including varied, timed, distance, effort
and blank targets. Fixed slots never enter lane evaluation. Identical working
sets with reps can opt into rep increments or load increments with a starting
weight. The engine evaluates only matching adaptive memberships. Accepted
state is scoped to the instance and position. Extra and substituted work
remains in the journal. W09 correction invalidates affected accepted targets
without rewriting original prescriptions or replaying schedule decisions.

**Constraints and evidence.** Each preview checks exclusions, archived IDs
and complete equipment setups using W11, independently of where a template
was created. Preserve custom modalities and primary/secondary contributions
in the captured workout. Generated loads use the active increment (default
2.5 kg) and inventory limits. Incompatible fixed loads block the visit.
The host supplies per-exercise time estimates using setup, target duration
or rep time and inter-set rest. The engine enforces the minute cap. Recent
history (up to 32 workouts) contributes to fatigue and recovery. Show
systemic recovery for a decision to train or postpone. Required work is
never silently dropped or reordered for readiness.

**Changes in flight.** Template duplication creates a new source. Renaming,
changing or deleting a source leaves pinned revisions usable. Program edits
can explicitly refresh a position, restoring its default choices (see W17). Saving
sequence, strategy or effective policy changes starts a fresh run. Name,
rest and time edits keep the current run. A
duplicate starts independently, preserving the old run. Deletion removes
future scheduling. Started workouts retain the captured catalog, targets
and revision. If the definition is gone at review, keep the workout in
history without offering obsolete advancement. Existing backups without
authored programs remain valid.

**Regression evidence.** `templates.spec.mjs` covers cancel, add, swap,
custom equipment and muscle facts, arrows, focus, revisions, archived
exercises, varied targets and started copies. `authored.spec.mjs` exercises
offline resume, hold and advance, load and rep progression, independent
lanes in a repeated mixed role, equipment and time conflicts, corrections,
revision refresh, duplication, deletion during training and deterministic
backup replay after deleting a source. A 16-visit rotation retains varied
and timed sets. Invalid revisions, modes, lane bindings and cursors fail
restore without replacing the journal. Desktop and mobile Chromium passed
these journeys and `programming.spec.mjs` against the packed browser build.
The storage restart test runs only on desktop and passed there. The full
desktop run passed 130 tests before the last restore checks and two added
regressions. The focused rerun covered both additions. `zig build check`
passed. These checks used Node v23.2.0 and Zig 0.16.0, without physical
device or WebKit qualification.

**W13 handoff.** Include authored rotations in projections. Use the saved
instance and copied state, distinguish held visits from assumed completion
and avoid promising future target changes before evaluation and acceptance.

### W13 — Upcoming workouts and progress visualization

**DF34 resolved · Training → History and Upcoming.** The bottom tab keeps
History one tap away at `#history`, preserving repeat, edit and deep links.
Today and Program link to `#upcoming`. Program retains a two-turn summary,
enrollment and program controls. Upcoming follows only the active program. Progress remains a separate destination.

- Guided plans show up to six roles, phase, cycle, main lifts, preferred
  reminders, time budget and confirmed misses for the current instance.
  A saved preview shows its customized starting structure. Projections use
  `resolveNextSession` and completion proposals on a local cursor and stop at
  cycle end. A hold keeps the turn. A confirmed skip consumes it. Rest days
  are flexible. None of these rolling plans assigns future calendar dates.
- Library kits and pinned authored rotations use the same prepare and compose
  paths as Program, including saved positions, constraints and accepted lanes.
  Inspect up to four projected visits, stopping on completion or an unmet
  constraint. A readiness-dependent role is one possibility without a new
  check-in. Show planned rest days between visits. Distinguish an open visit,
  pending decision and projected follow-up. First-set targets and minutes can change.
  Inspection records no diagnostic calls, decisions or journal revisions.

**DF35 revisited in W20 · Progress.** The host selects dates and renders labeled,
zero-based bars with text values. All history, four-week and twelve-week
filters rebuild from reconciled records. Plateau review retains its own
program window. No new engine, schema or persistence dependency was needed.

- Start with the most recently trained exercise. Plot the first completed
  non-warmup set carrying each measure per workout, up to 12 readings.
  Convert load and assistance separately to display units. Keep distance
  units separate and duration in time format. Missing readings are omitted.
  The heaviest loaded set is an observation. Estimated max, confidence,
  trend and contributing estimates come from adaptive capability over up
  to 32 exercise sessions and 4,096 sets within the range.
- Compare raw completed sets including warmups and extras against original
  prescribed set counts where available. The last 12 workouts also show
  `calculateVolume` muscle credits divided by one million, using captured
  definitions and fractional secondary credit. Incompatible workouts are
  disclosed and omitted. Elapsed time includes pauses. Compare it with
  saved original plan estimates. Legacy time limits remain labeled budgets.
  Missing elapsed time has no bar.
- Frequency counts actual completions in rolling seven-day windows. All
  history shows the latest four weeks alongside the full adherence count.
  [Adherence](../../contracts/analytics-occurrences.md) uses the same
  resolved turns as plateau review, pooled across programs. Completed
  advances earn credit. Confirmed misses and deleted advances stay in the
  denominator. Holds, independent work and pending turns create no obligation.
  Use acceptance time for rolling turns and finish time for performance.
  A replacement retains the original miss attribution. Older entries fall
  back to available miss, recording or journal dates.

**Regression coverage.** Packed desktop and mobile Chromium tests exercise
guided preview, hold, skip, cycle end, narrow navigation, offline authored
templates, kit resumption, readiness and unchanged stored journals. History,
training and equipment cases cover corrected and deleted evidence, backfill
across windows, sparse and untimed work, custom muscle credits, assistance,
timed sets, exercise and range selection, unit conversion, original plans
and plateau review. The final focused run passed 30 desktop and mobile
Chromium cases. Five mobile WebKit cases also passed for guided and authored
plans, corrected loads, date windows and navigation. `zig build check`
passed. Physical devices were outside this local pass.

**W14 handoff.** Exercise backup and restore with optional
`estimatedDurationMinutes` and `resolvedAt` on guided entries and rotation
receipts, including older journals without these fields. Preserve the
distinction between workout time, decision time and a planning budget.

### W14 — Developer tools, persistence, and backup integrity

**DF44 · resolved.** IndexedDB saves never requested persistence. The
old button called `persist()` and discarded the result on navigation.
[store.js](../../../examples/browser/store.js) now checks `persisted()`
after loading a valid personal journal, including creation, import and
existing installations. An unprotected origin can request once in the
background. A shared in-flight promise and localStorage attempt marker
suppress repeats. Without readable status or a writable marker the app
avoids an automatic prompt. Settings queries current status again and
offers a user gesture where supported. Saving does not wait for permission.

The browser decides. A grant reduces automatic eviction under storage
pressure. It provides neither extra capacity nor recovery from clearing
site data, profile or device loss. Keep private exports elsewhere.
`eviction.spec.mjs` mocks unsupported, already granted, grant, denial,
request failure and status failure, including reload, retry and journal
equality. These tests verify app behavior, not a particular browser policy.

**DF45 · resolved.** The [control-by-control audit](../../../examples/browser/coverage.md#developer-inspection-audit)
records the inputs, refresh triggers, outputs and limits of the sandbox,
inspector, public operations, diagnostics and examples. The broad engine
failure was not reproduced. We found retained responses after edits,
input-only differences that looked like changed decisions, first-lift
emphasis, partial constraint projection and independent examples that
appeared connected. The audit exercised 37 operations and ten adaptive
samples against the packaged browser engine.

- `app.js` and `index.html` clear edited results, show sets per exercise,
  expose the composition request using resolved equipment and label the
  fixed volume fixture, separate program cursor and host-only swap.
  The original prescription remains visible. No swap advances progression.
- `lab.js` disables pinning and clears stale output and traces after
  edits or imports. Rerun to compare the engine response before request differences.
  Recorded calls and personal backup inspection stay separate from writes.
  See the inspector for custom catalog facts, collection references,
  original and corrected history, timers, authored pins and program receipts.
  The sandbox uses its own scenarios and never edits that personal copy.
- `developer`, `lifecycle`, `journal`, `adversarial` and `programming` cover
  stale and invalid inputs, imported reruns, method state, consent,
  third-lift exclusion with unchanged primary work, three versus four
  exercises at 39/40 minutes, unchanged credit after renaming, and four
  versus three fly sets on acceptance, rejection or time pressure.

**DF46 · resolved.** The original restore already saved a same-ID
predecessor, but undo could toggle and history edits could take its slot.
The [recovery guide](../../../examples/browser/README.md#move-or-restore-an-athlete)
defines the current per-athlete contract under [roadmap §3](roadmap.md#3-harden-data-portability-and-recovery).
The unencrypted v2 JSON contains the entire committed athlete. v1 remains
readable. Neither format merges records or includes other athletes,
browser permissions, sandbox databases or recovery copies. A new ID adds
and selects a journal without undo. A matching ID previews both versions,
including active work and pending review, before replacement. Cancel to
export first. Damaged predecessors are retained for isolated download only.

A strict IndexedDB transaction checks exact contents, stamp, revision and
seal before committing the new journal, digest and recovery changes.
Undo validates the copy before display and again on use. It restores the
immediately preceding journal with fresh concurrency metadata and consumes
the copy, discarding subsequent edits. A later successful restore replaces
that slot. History edits have a separate slot cleared on restore or restore
undo. Recovery survives closing and reopening until consumed, superseded,
deleted with the athlete or lost with site data. Selection returns to the
prior athlete if available. Last selection remains a best-effort browser
preference written after commit. An interrupted selection update cannot
partially replace a workout.

`athlete-storage`, `backup-integrity`, `portable-journey`, `authored`,
`library`, `equipment` and `training` exercise split-database migration,
legacy inventory and exercise facts, complete journal comparisons except
fresh stamp and revision, paused and running work, draft and timer links,
program fingerprints, template pins, corrected evidence, accepted lanes
and volume, replay and subsequent progression. Recomputed checksums do
not excuse broken references. Cancellation, stale tabs, quota, transaction
abort and unusable recovery data are covered separately. Failures leave
both committed versions intact.

**Local verification, 2026-12-30.** `zig build check --summary failures`
passed. The final `node tests/e2e/run.mjs local --reuse --workers=4`
passed all 148 Chromium cases on the freshly verified package. The first
WebKit run exposed a test double that failed to override browser storage
methods. Substituting the storage object gave 28/28 on desktop Chromium
and mobile WebKit with the same assertions. The working tree at
`18b0de0` produced npm tarball SHA-256
`1e6c184733dc901c95750a006f248917b0c64731884f10044d5fb84f015ab784`.
This is local development evidence, not release qualification.

**W15 handoff.** Repeat on the candidate with physical browser permission
and eviction behavior, offline restart and the full cross-browser matrix.

### W15 — Integrated regression and release qualification

**Conditional go for a backed-up field trial. Hold sole-tracker sign-off.**
The [W15 matrix](qualification.md#traceability-matrix) includes DF52 and
the revised switching and recovery checks. The original run below covers only DF01–DF46. Product-level journeys check actual engine inputs, accepted proposals,
reconciled history and persisted journals in the packaged application.
The [field gate](qualification.md#field-gate-for-the-owner-and-volunteers)
requires multi-week Android and iPhone use, including independent recovery.

W15 fixed WebKit stepper cancellation after keyboard focus (DF09), a roughly
26 px native exercise selector on a compact screen (DF15), and the missing
route to backfill from the miss confirmation (DF30). See the matrix for
regressions. A wake request, a visual rest cue and a storage grant cannot
prove physical lock prevention, closed-app notification delivery or retention
under device pressure. Validate these separately from repeat logging and
real training-time estimates. No deployment or release version change was made.

#### Local build record

The checkout is based on `004262867f28ecebb8cf376ba9908bcddaaa0553` with
the W15 changes above. Zig 0.16.0, Node 24.22.3 and Playwright 1.66.1.
The engine still declares **0.1.0**. This is a local candidate rehearsal.
The eventual v0.2.0 archive and matching site need their own release run.
Use [the browser guide](../../development/browser-e2e.md) and retain
`zig-out/e2e/provenance.json` before replacing the build.

- Input SHA-256 `74dba339849502ce051b606f9198f857b87ead52f0c5d91d958a3558fb010844`
- Engine archive SHA-256 `d605dac65275c1bb67c694708f72447f577a4ea20c8be99c35a3466e40e4458a`
- WASM SHA-256 `42402322ae375509ab8123a8c00d490424035668d4804644b1575e095a480a8d`
- Verify build identity `d95745e1a76ea1205902103c07c27223f654de70fe4bb0875ec57ad364a4c0a5`
- Supplied archive build identity `6c93cfbc5da4a352dce743550ba1adb91c92559ae90720b4a570cc8600f31541`

All runtime file hashes in the two provenance manifests matched. The archive
origin changes the build metadata and the service worker that verifies it.
The bundled desktop app's Node 24 runtime could not load native Rollup.
A standalone temporary Node 24.22.3 installation ran both full profiles.
No repository dependency changed.

- `zig build check-fast` and `zig build check` passed. The first
  `zig build check-release -j2 --summary failures` passed 507 tests but
  flagged an extra blank line in this record. The same gate passed after
  correction, including compatibility, release artifacts, bounded fuzz and
  mutation smoke.
- `node tests/e2e/run.mjs verify` ran desktop Chromium and WebKit, Pixel 7
  and iPhone 13 emulation. 600 passed, three skipped, one failed. The new
  compact phone test checked the white foreground of a red destructive
  button. It now checks the fill and separately checks red Cancel edit text.
  The corrected compact phone and hold stepper cases passed 8/8 via
  `local --reuse` across all projects. The test edits during this run also
  added assertions on copied load, removed sets and corrected projections.
  Use the complete supplied-archive run below for the final test revision.
  The three skips are the desktop Chromium persistent-profile test on the
  other projects. It runs once on desktop Chromium.
- `node tests/e2e/run.mjs release --tarball /private/tmp/caudex-w15-0042628/engine.tgz`
  passed **601 cases, three expected skips, zero failures** in 10.7 minutes
  on the final test revision. To reproduce, copy the verified archive outside
  `zig-out/e2e/`, compare its digest above and supply that copy. All four
  projects passed tracker v1, shared phone v1, compact phone v1, former-program
  backfill, stepper hold and packaged WASM smoke. This evidence covers the
  local application and the stated engine archive only.

### W17 — Progression policy configuration and exercise-specific overrides

**DF47 · newly clarified requirement.** W10 removed the universal
bench assumption but left the “why there?” part of DF01 and DF40's
exercise-specific setup concern open. In W10, `views.js` looped
over `mainLifts` even during creation. The program/lift key lived in a draft
Map. Saving serialized the selected program's lift policies. In `guided.js`,
`validProgressions` required a complete map for that program, with no
inheritance flag. The `athlete` test “guided progression follows each main
lift” explicitly expected squat selection here. It proved independent
methods and seeds while reinforcing the interaction under review.

- Offer a program default without lift-specific controls on creation.
  Keep manual tracking free of policy prompts. In Exercises, show program,
  inherited method and effective method. Save or clear an override for
  one athlete, program and exercise. Changing the default affects only
  inheriting lifts. Explain unsupported methods and keep unrelated library
  and authored prescriptions intact.
- Resolve override before default for prescription and deload. For RPE,
  use an accepted estimate when available or request a valid lift-specific
  seed before it is needed. Never copy another lift's max. Explain any
  cycle restart before applying it. Preserve active snapshots and accepted
  lanes. Map legacy scalars and explicit maps without guessing that a
  saved choice equal to a default should follow future changes.
- Extend `athlete` to create, override, change default, switch between two
  programs sharing a lift, switch athletes, reload offline, export/restore
  and reset. Compare actual engine requests, units and lane continuity,
  including old journals. Retain W10 method and deload assertions.

**Implemented.** In `guided.js`, the athlete stores a default, explicit
overrides and starting estimates per guided program. The active map feeds
the existing planner. A legacy map is explicit even when a choice matches
the default. Scalar chest settings map only to the known recipe lift.
No cross-program preference is inferred. Compatible accepted targets
remain shared by lift and method. Adaptive chest retains its disclosed
135 lb example. New split and full-body plans start with double progression.
`views.js` removes lift and fly controls from setup. Exercise details
allow method, seed and inheritance changes. RPE needs estimates for the
inheriting lifts. Changes to active prescriptions require a cycle restart
after confirmation. An active workout or preview blocks these edits.

W12 programs use fixed or adaptive defaults. `program-editor.js` stores
inheritance alongside the effective mode for each pinned slot. Older slots
remain explicit. `authored-policy.js` changes eligible occurrences together
from Exercises while preserving independent targets. Only identical
working rep targets with optional positive load can adapt, and known
recording modes and capabilities must match. Legacy incompatible pins
remain readable but require review before another visit. An effective
change creates a fresh definition after confirmation, preserving history.
Built-in rotations retain the engine's prescribed methods. See `athlete`
“guided defaults”, `authored` “authored defaults”, damaged backup cases
and `adaptive-journey` for accepted-state continuity. Review found that
the accepted max could overwrite a seed on an unchanged save, and an
unreviewed visit could lose its definition. The saved seed now survives
method edits and an outstanding visit blocks replacement until review.
`authored` also covers mismatched timed targets and same-name revisions.

### W18 — Rest timer visual state lifecycle

**DF48 · incomplete DF17 remediation.** In W08, `watchRest` in `rest.js`
added `rest-over` and returned. Separately, `signal` added `rest-pulse` once.
The inset shadow ended after three 1.8-second cycles, but `training.css`
still applied the accent border and surface background. W08 required
persistent readable status without defining the settled appearance.
`training` checks the animation name before and after Resume replaces
the view. Neither that nor reduced-motion coverage in `mobile-workout`
checks the original panel after 5.4 seconds.

- Separate expired text and controls from temporary emphasis. Return to
  neutral timer colors, border and shadow while keeping “Rest over” and
  Start rest usable. Settle immediately with reduced motion or an already
  acknowledged expiry. Handle interrupted animation and view disposal
  without depending solely on an animation-end event.
- Capture computed styles before expiry, during the pulse and after it
  settles without interaction. Check running and paused views, reduced
  motion, background return, reload and restart mid-pulse. An old cleanup
  must never clear a new interval. Keep W08 receipt, stale-alert and
  permission behavior and verify no duplicate notification or vibration.

**Implemented.** `rest-over` now controls text and layout only. The keyframes
own the temporary border and shadow. `rest.js` clears the pulse on completion,
cancellation or refresh. Replacement panels start neutral. Hidden, stale,
reduced-motion and receipted intervals do not replay the effect. See
`mobile-workout` “rest emphasis” for the original panel after 5.4 seconds,
refresh and restart, plus reduced-motion notification and pause/resume cases.

### W19 — Active workout feedback and visual hierarchy

**DF49 · incomplete DF15 remediation with clarified timing.** W07
combined the title and selector. After save, `training.js` setEditor added
a live `.set-notice` to that heading. Its text appeared on the next frame
and had no dismissal. Both lines used the accent color. The form control
in `training.css` lacked the transparent, borderless treatment of
`styles.css`'s `.training-context select`. W15 measured hit area and
`mobile-workout` checked immediate copy. Both could pass indefinitely
with the same exercise named twice.

- Keep one persistent exercise picker with DF14 counts. Match the
  equipment selector while retaining a visible affordance, focus ring,
  accessible name, native operation and at least 44 px touch height.
- Announce successful recording once after persistence. Dismiss routine
  confirmation after three seconds without moving focus or controls. Preserve distinct DF18 transitions,
  final-set and correction acknowledgments. Never time out actionable
  errors or let an older timeout erase newer feedback.
- Test immediately and after dismissal on the same view, then log twice
  quickly, switch exercises and navigate away. Check drafts, long names,
  transition visibility, keyboard use and rest controls at 375 × 667
  in WebKit and Chromium. Compare the settled heading with the header.

**Implemented.** The success status is scoped to the new heading after
persistence. After three seconds it becomes invisible and leaves the
accessibility tree. Its space remains reserved until redraw to keep touch
targets still. A previous timer cannot hide a later status. Failed saves
retain their alert. The native picker uses the header treatment and a
visible focus outline. `mobile-workout` “recording feedback” compares
the next button's bounds across dismissal. “Touch logging” and
`active-journey` exercise transitions, drafts, hit areas and corrections.

### W20 — Comprehensive progress visualization

**DF50 · unresolved DF35, with broader scope.** W13's `progress.js`
rendered each datum as text in a div. `styles.css` encoded magnitude in
a tinted background and a 3 px stripe. A lone full-width row can read
as a label. Exercise plots depend on the selected lift and qualifying
sets. No history returns early, and a range without completions skips
workout trends. W13’s `history` checked visible `.bar` text and corrected values,
which would still pass without painted fills. The report establishes a
visibility problem. The reporter's build, data and range are unknown.

- First record build identity, range, selected exercise and eligible
  sample counts. Compare empty, one-session and varied multi-week
  journals offline. Distinguish missing data, missing styles and plots
  that users overlook before attributing a rendering failure.
- Put recognizable charts directly on Progress. With sufficient history,
  show weekly frequency and adherence, completed versus planned sets,
  elapsed versus estimated duration, muscle volume and selected-exercise
  performance across dates. Include applicable load, reps, timed work,
  distance and supported strength estimates. Show an overview chart in
  the first phone viewport and make the remaining plots easy to find.
- Give plots titles, dates, units, legible scales, distinct marks and
  legends with accessible exact values. Preserve W13 sample limits,
  engine credits, confidence and separate plateau window. Explain empty
  ranges, missing measures and single points without fabricating zeros.
- In `history` and `athlete`, check visible plot geometry against known
  varying values, plus exact labels after switching exercise, range and
  units, correcting, deleting and reloading. Review phone and desktop
  captures in both themes. Ask a tester to locate multiple graphs and
  describe a change unaided during the W15 field trial.

**Implemented.** `progress.js` opens with weekly workout columns, then
groups adherence and misses, exercise performance, workout comparisons
and muscle charts. `progress-series.js` groups dated observations and
uses portable analytics rows for eligible load, volume and matched-load
reps. The engine supplies strength evidence and muscle credits. Distinct
tracks show actual and prescribed sets and elapsed versus estimated time.
Weekly duration totals and averages omit untimed workouts. Non-warmup
set counts cover other modalities alongside their own measurements.
Filters select program, range, exercise, comparable load and muscle.
Same-named definitions are numbered in order of appearance in history.

Load highs are records within 12 exercise sessions. The muscle charts
omit weeks only partially represented by 12 workouts. All-history weekly
charts cover four weeks and anchor to the latest selected activity when
nothing is recent. `progress` reopens a four-workout history offline,
checks marks, sizes and dates in both themes and exercises the filters.
`history` checks corrections, units and adherence. Field testers still
need to establish whether the charts are understandable without help.

### W21 — One Programs destination

**Historical decision.** W22 supersedes the independent schedules below.

**DF51 · newly clarified navigation requirement, incomplete DF25 clarity.**
There was one `#program` route. W05 explained independent rotation cursors,
W10 put guided enrollment in Settings and W12 added a saved-program editor
above a collapsed Program library. Tests could open each control by name
without showing that someone could find them together.

**Implemented.** `athlete.js` shows the active schedule, overrides, upcoming
turns and history, and reuses guided enrollment inside Programs. The
`rotations.js` built-in section exposes kit-specific visits with preset
methods. My programs creates, edits and duplicates pinned template
sequences. Templates can still launch independently. Backup restore brings
back saved definitions and instances together. There is no separate
program-file importer. Prior participation stays in History. Pending
visit decisions take priority over changing schedules.

**Acceptance.** From Programs, inspect and switch a guided plan, find a
built-in rotation, reach Templates and create or duplicate an authored
program. Confirm that previewing does not advance a turn and returning
resumes the correct athlete, program and kit. Retain existing deep links.
See `training` “Programs brings”, “program discovery” and “switching
library programs”, `authored` revision and restore checks and
`mobile-workout` tab navigation.

### Round-three qualification

Local review on 2026-12-30, base `384aaf4` with working-tree changes.
The earlier W15 archive still matches the locally packed engine. This
run changes the browser app and exercises all five new observations. It
does not qualify a future v0.2.0 archive, deployed site or physical phone.

- `zig build check -j3 --summary failures` passed during development.
  `zig build check-release -j2 --summary failures` passed again after the
  review fixes. Node 24.22.3, Zig 0.16.0 and Playwright 1.66.1.
- The initial timer and feedback run passed 10 of 12. The test expected
  the first draft after adding two sets. Add set selects the newest draft.
  Both browsers reported set 3, then set 1 after recording it. The first
  full Chromium run passed 154 of 155. The exact text-label lookup missed
  a visible select. Querying the accessible combobox name fixed the test.
  A concurrent edit invalidated one package build, which was rebuilt.
- The focused four-project run passed 56 of 56. Review then caught
  incompatible target choices, unreviewed visits, shared estimate writes
  and indistinguishable program revisions. The earlier archive rehearsal
  was stopped after 124 passes to include those fixes. A fresh Chromium
  and mobile WebKit run passed 16 of 16, including all four regressions.
- The Progress scenario loads four June workouts with 100, 100, 125 and
  130 lb working sets. The offline charts show two comparable readings at
  100 lb and three new highs. The final two workouts contribute 80 minutes
  total and a 40-minute average to their week. Screenshots are in the
  `progress` spec's Playwright output alongside the weekly overview.
- Input SHA-256 `b2b44f5be91355fab0dce7c8df83cdad39d1a0d0262993d6143b2f823ac1ee07`
- Supplied archive build identity `22d757ebb2725af4f4efb144c6ea4984b57a423ab91ce69cdcfed5125b41e2ea`
- `node tests/e2e/run.mjs release --tarball /private/tmp/caudex-w15-0042628/engine.tgz`
  completed in 11.4 minutes with **633 passed, three expected skips and
  zero failures**. All four projects exercised DF47–DF51. The persistent
  browser-process recovery test runs only in desktop Chromium. Visual
  review confirmed the first-screen weekly chart on Pixel 7 and distinct
  load and record plots on desktop and iPhone 13 emulation. On narrow
  screens swipe inside a chart to read dates at the edge.


### W22 — One active program

**DF52 reopens DF25, DF29 and DF51.** W21 put the controls together but
Today still followed a guided plan while a second selector ran a library
schedule. Upcoming offered yet another program and kit picker. Changing
kits changed the cursor. An athlete could finish a visit and return to
an unrelated workout on Today.

**Definition and instance.** A program definition owns or references its
rotation, the strategy that prescribes work, progression defaults and
overrides, and its adaptation rules. A workout template describes one
reusable workout. A rotation orders template revisions or built-in roles
and intervening rest days. Neither owns athlete targets. The browser
resolves the three sources through Programs. Guided recipes compile to
fixed-session blocks, built-ins use versioned library recipes and authored
programs compile pinned slots to declarative policies. Readiness, adaptive
volume and fixed prescriptions keep their existing eligibility rules.
The deterministic engine still accepts complete inputs and returns proposals.

**W05 and W10.** `program-state.js` derives the current run from the
athlete's selection and latest decision. Following selects without advancing.
Starting a program workout also selects it. Today and Upcoming use that
selection. Switching or stopping leaves the run resumable. Resolve pending
visits before switching. A confirmed miss changes only the schedule and
adherence. A hold keeps prior targets. A rest day ends by explicit action,
without logging a miss, a workout or a target change. No timer or date
advances a program.

**W12 and W13.** Use New program to order pinned workout templates and set
zero to seven rest days after each. Choose linear or double progression
for adaptive weighted slots, a fixed or adaptive default, exercise overrides
and an optional time budget. Rest and budget edits preserve the instance.
A structural replacement starts fresh. Duplicate to keep both definitions.
Upcoming projects the selected run without writes. Progress groups all kits
for the same program and distinguishes same-named revisions.

**Compatibility.** Old journals keep their guided or independent Today
choice until explicit selection. No history is rewritten. Legacy authored
programs default to linear, no planned rest and their existing slot choices.
The latest visit for each library program determines position. Earlier
per-kit instances can supply compatible targets until an explicit new run.
An unavailable exercise never receives another lift's target. Restore checks
selection, equipment, paused cycles, rest, misses and pinned definitions.
Existing tracking receipts and template revisions remain readable.

**W15 acceptance.** Create two programs sharing a template, follow one,
complete a visit, finish a rest day, switch and return. Change time and kit,
confirm a miss with unavailable equipment, then check Today, Upcoming,
History and adherence after reload. Restore a legacy backup and reject
invalid selections or pins without replacing local data. See the
[qualification matrix](qualification.md#traceability-matrix). Repeat on
installed phones and the final archive before sole-tracker sign-off.

**Local verification · 31 December 2026.** Node 24.22.3 and Zig 0.16.0.
The first focused desktop run passed 25 of 26. Grouping kits had removed
the authored label from same-named revisions. Restoring that label kept
revisions distinguishable while kit changes stayed in one progress series.
The subsequent desktop run passed 164 tests. Review then found that a miss
could start a replacement run and that plateau advice could follow an
inactive program. Restart now hides the miss action and plateau review uses
the selected instance.

- `node tests/e2e/run.mjs local --workers=5` passed all 165 desktop Chromium
  cases in the revised run, including guided volume recovery after switching.
- A separate Chromium run on the same bundle passed the added legacy-kit
  restore case. Two older instances retained their original receipts. The
  most recent supplied the cursor and the earlier supplied a compatible
  target when switching back.
- Eight focused journeys each passed on mobile Chromium and mobile WebKit
  using `local --reuse`. These are emulated devices. Installed-device
  recovery, deployment and release qualification remain open.
- `zig build check -j3 --summary all` passed 133 of 133 steps and 506 of
  506 tests, including the lifecycle check for the shared skip successor.
