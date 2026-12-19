# Programming, Tracking, and Template Workflows

The public `caudex_workflows` Zig module bridges programming results and the
pure tracking lifecycle. It performs no I/O, persistence, clock reads, ID
generation, or hidden allocation in domain decisions.

## Recommendation workflow

`instantiateRecommendation` requires an accepted recommendation result plus
host-supplied workout, membership, set, acceptance, scope, and timestamp values.
It creates an active tracked workout and preserves:

- input and result fingerprints;
- methodology identity, version, and configuration version;
- optional methodology-state revision and fingerprint;
- accepted-recommendation ID;
- original exercise ordering, set ordering, kinds, and exact targets.

The live workout and immutable prescription are separate. Tracking edits change
the live structure while preserving the prescription. `collectModifications`
compares stable membership and set IDs. Alongside additions, removals and
reordering, it reports `exercise_swapped` for a changed movement and
`set_revised` for a changed kind, group or ordered target metrics. Comparison
includes the exact decimal scale and unit. A duplicate has its own set ID and
appears as added. A reordered and revised set produces both differences.
Logging actuals alone produces no prescription change.

After completion, `completeForEvaluation` validates status, catalog references,
IDs, actual values, provenance, and output capacity before producing the
canonical `CompletedWorkout` consumed by evaluation. `proposeStateAcceptance`
turns an evaluation's optional next state into an explicit compare-and-set
proposal; it never persists or accepts state automatically.

## Completion, history and credit

Keep the accepted tracking snapshot to retain all three layers. For example,
a prescribed squat at 185 lb may become a lunge at 150 lb and be performed
at 140 lb. The original squat remains in `prescription`, while the live
membership identifies the lunge and holds both revised targets and actuals.
Evaluation uses the lunge and the 150/140 lb pair. The exercise note comes
from the live annotation when supplied, otherwise from the prescription.
An empty note suppresses the inherited note. Workout notes, extension data,
lineage, group IDs, sides and segment detail remain on the tracking snapshot.

The Zig helper `completeForHistory` accepts the same completed workout, a
training catalog, and caller-owned exercise, set and issue buffers. Its
accepted `training.CompletedWorkout` borrows IDs, metrics, tags and notes.
Use it once per scoped workout in a `training.HistorySnapshot` for
`volume.calculate` and `recovery.evaluate`. When replaying or correcting a
workout, replace the prior revision by stable workout ID. Appending both
revisions would double count the workout.

Each tracked set contributes a single history event, including a unilateral
effort or a drop set with several segments. The host records the parent
actuals to use for evaluation and effort calculations. Segment measurements
do not add events. Grouping changes neither membership nor credit. The
volume policy selects qualifying kinds and whether partial or failed sets
count. Its first-party defaults count completed working, top and backoff sets.
Local recovery follows credited contributions. Systemic recovery considers
each non-skipped effort, including partial and failed attempts, subject to
its evidence window.

Only completed workouts with resolved sets can be projected. Abandonment
retains the recorded work in a terminal tracking snapshot. It yields no
completed history entry, evaluation, methodology advancement, recovery
evidence or volume credit. The same export restriction applies to cancelled,
paused and active workouts.

## Templates

A `WorkoutTemplate` is reusable planned structure with a stable ID, display
metadata, ordered exercises and sets, exact optional targets, notes/tags, and a
revision. It is distinct from a recommendation, active workout, completed
workout, and methodology state.

`instantiateTemplate` requires host-supplied IDs and time and records template
ID/revision provenance. Canonical template documents use schema version 1;
their schema and deterministic fixture live under `schemas/templates/v1/` and
`fixtures/templates/`. Optional persistence exposes `WorkoutTemplateStore` with
optimistic revision checks. First-party adapter storage is implemented in the
adapter expansion phase.

