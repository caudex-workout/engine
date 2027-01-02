<img src="https://raw.githubusercontent.com/caudex-workout/engine/main/examples/browser/icon-192.png" width="80" alt="Caudex">

# Caudex Workout Engine

`@caudex-workout/engine` is an open-source TypeScript library for adaptive
workout generation in browsers and Node.js. Use it to build a Fitbod-style
workout planner, a hypertrophy tracker or strength training software for coaches.

Caudex selects exercises from your catalog and recommends sets, reps and loads
based on available equipment and training history. Use double progression to
increase reps before adding weight, or adjust training to reported effort
with ratings of perceived exertion (RPE) and reps in reserve (RIR).

The WebAssembly engine runs offline and returns deterministic recommendations
with explanations your app can display. Your app controls storage and sync.
For native C and Zig interfaces, see the
[engine repository](https://github.com/caudex-workout/engine#integrations).

Install the ESM package with Node.js 22 or newer:

```bash
npm install @caudex-workout/engine
```

For new integrations, bind stable host context once and let the application
facade construct complete canonical requests:

```ts
import { createCaudex, lb, methodologies } from "@caudex-workout/engine";

const caudex = await createCaudex();
const program = caudex.createProgram({
  hostScopeKey: "profile-1",
  catalog,
  methodology: methodologies.presets.hypertrophy({ initialLoad: lb(45) }),
});
const result = program.recommend();
if (!result.ok) throw new Error(result.issues[0].message);
console.log(result.recommendation.exercises);
```

Use the synchronous `meters("12.50")` export for distance measurements.
It returns `{ amount: "12.50", unit: "m" }` and checks nonnegative decimals
without initializing WASM. The hypertrophy preset expands to an inspectable
v1 double-progression configuration. Its default increment, regression amount
and rounding quantum each use five in the initial load unit (5 lb or 5 kg).

## Handling rejected inputs

Use matching package and WASM versions. Recommendation and evaluation calls
request structured diagnostics automatically. Check `ok`, then branch on
`issues[].code` and use the path and parameters to locate the affected input.
For `history.incompatible`, keep the recorded workout intact. Storage conflicts
require a fresh host read. Initialization and runtime failures throw.

For `composeSession`, inspect `invalid.code`, `unsatisfiable.violations` or
`searchExhausted.exploredStateCount` before accessing a plan. A malformed
composition now returns the declared `invalid` variant. For `adaptVolume`,
pass a single operation and narrow the returned `result` by tag. Keep the
response's optional trace alongside any conflict or decision.

All numeric input and output must be safe integers (±9007199254740991),
subject to narrower field limits. Canonical amounts use base-10 strings
with 0–18 fractional digits and a signed 64-bit unscaled value. Adaptive
decimal objects use a safe integer mantissa and scale 0–18. Preserve the
original text when parsing external records. An already rounded JS number
cannot recover the original digits.

## Choose an entry point

- Use the program handle above for recurring calls with stable host context.
  The facade retains accepted state for that handle. The engine has no session.
- Use top-level methods such as `caudex.recommendSession(request)` for complete
  snapshots. `caudex.runtime` exposes direct calls on the same instance,
  including the compatible `recommend` and `evaluate` spellings. The
  `@caudex-workout/engine/runtime` import provides types only.
- Use `caudex.workflows` for starting and reloading active workouts with host
  clocks, IDs and persistence. For pure tracking pass a complete snapshot and
  command to `caudex.applyTrackingCommand`.
- Call `caudex.listCapabilities()` for the compiled registry. The
  `listMethodologies()` alias returns the same data. Check host permissions
  separately. Dispose the initialized instance when finished.

Read the [offline index](docs/contracts/operation-index.md) via
`import.meta.resolve("@caudex-workout/engine/operation-index")`. It maps raw
operations to actual npm methods and links the installed schemas and examples.
Tracking and workflow schemas are exported under `/schema/tracking` and
`/schema/workflow`. For typed commands use `satisfies TrackingCommand`
where a record is built. Validate stored JSON against the command request
schema before narrowing it. Original targets use `PrescribedExercise[]` with
`setId` on each set.

## Exercise preference review

In builds that advertise `reviewPreferences`, call `caudex.reviewPreferences` with a `PreferenceReviewRequest`.
The schema is available at `@caudex-workout/engine/schema/preferences`.

```ts
const scope = { locationId: "gym", roleId: "press" };
const review = caudex.reviewPreferences({
  version: 1, ...scope, exerciseId: "incline-press", asOfDay, opportunities,
});
if (review.proposal && athleteAccepted(review.proposal, review.sources)) {
  const ranked = caudex.rankExercises({
    role, catalog,
    context: { preferenceReview: { ...scope, asOfDay, accepted: [review.proposal] } },
  });
  console.log(ranked.selected);
}
```

Join recommendations and actual exercises using stable opportunity IDs.
Preserve each ID and increase its revision for corrections. Mark voluntary
choices explicitly. Supply whole days on the same timeline throughout.
Review the sources and confidence before deciding. If the athlete declines,
save `review.rejection` and pass it as `rejection` on the next review.
To revoke an accepted preference, remove it from `accepted`. Explicit policy
and hard constraints remain authoritative.

## Adaptive muscle volume

Pass `detail: "concise"` or `detail: "detailed"` alongside `version` and
`operation` to request an optional `trace` from `adaptVolume`. Follow each
node’s `parent` index toward its target and use `source` to look up evidence
in `trace.sources`. Check `trace.truncated` before showing alternatives.
Omit `detail` to preserve the existing response shape.

Use `adaptVolume({ version: 1, operation: { compare: { version: 1, baseline, scenarios } } })`
to preview up to eight independent changes to a compose request. Choose a
scenario by ID and overlay its evidence on the referenced session before
instantiation. See the [comparison example](https://github.com/caudex-workout/engine/blob/main/docs/contracts/session-scenarios.md).

In builds with adaptive-volume support, `caudex.adaptVolume(request)` uses the synchronous
`AdaptiveRequest` and `AdaptiveResponse` types. The matching schema is exported
at `@caudex-workout/engine/schema/adaptation`. Use version 1 and a single
operation per request. Numeric values must be safe integers.

For a budgeted `compose`, optional `dose_policy` enables experimental
[diminishing returns](https://github.com/caudex-workout/engine/blob/main/docs/contracts/adaptive-volume.md#experimental-dose-scoring).
Compare `session.dose.net` with `session.dose.closest_net` to inspect the
trade-off. Omit the policy to preserve closest-credit selection.

Use `check_bounds` to review the proposed work before accepting it. For example,
this set exceeds the advisory threshold and meets the hard limit.

```ts
const policy = { warn_repetitions: 10, max_repetitions: 12 };
const { result } = caudex.adaptVolume({ version: 1, operation: { check_bounds: {
  policy,
  exercises: [{ exercise_id: "row", sets: [{
    kind: "working", targetMetrics: [{ code: "repetitions", value: { amount: "12", unit: "count" } }],
  }] }],
} } });
if ("bounds" in result) console.log(result.bounds.valid, result.bounds.diagnostics);
```

Pass the same policy as `compose.bounds` to check the final work after rounding
and adjustment. A hard violation returns `result.bounds` without a session.
Warnings remain available on `result.session.bounds`. A report with
`truncated: true` omits warnings after the first 32 and retains the first
hard violation if one occurred. Choose limits for your
program. Passing these checks does not guarantee safety.

For multi-goal sessions, spread `toAdaptiveGoals(resolvedContext)` into
`compose` and list fresh policy lanes in `goal_managed_slots` to delegate
sets, reps and progression. Supply the program's constraints and catalog.
Inspect `result.session.goal_intent` for trade-offs or `result.goal_conflict`
for incompatible practice or maintenance requirements.

Use `estimate` for a target exercise, reps and RIR. Inspect
`result.capability.evidence` and the target range in grams. After review,
repeat the same snapshot with `accept_reference: true` to obtain a reliable
`reference_load` in kg for percentage work. A low-confidence result can offer
a calibration set for host approval and never supplies a reference.

Use `observe` to derive accounting and recovery from training snapshots.
Use `prepare` to join feedback and exposure references to actual workouts.
Pass the prepared inputs to `evaluate` and inspect `result.proposal` before calling
`resolve` with a host decision. Store the returned state and send it with
`compose` to compare requested credit with actual prescriptions. No call
updates the host's program, tracking record, or progression state.

## Declarative programs

Use `caudex.validateProgramDefinition`, `caudex.instantiateProgram` and
`caudex.prepareProgram` to run an authored document through the WASM
compiler. The same methods are available on `caudex.runtime`. The separate
package-level `instantiateProgram` helper retains its existing TypeScript
program format.

Start with a versioned `AdaptiveCanonicalProgramDefinitionDocument`. Set
`strategy` to `{ id: "caudex.declarative", configVersion: 1, config: {} }`,
use `configurationFingerprint: "auto"` on first validation, and pin the
catalog ID and version in `authoring`. The canonical schema exposes
`$defs.programDefinitionDocument`. The adaptation schema also includes
`$defs.AdaptiveProgramsCompilerSaved` and `$defs.AdaptiveProgramsCompilerPrepare`.

```ts
const check = caudex.validateProgramDefinition({ definition });
if (!check.valid || !check.normalizedDefinition) {
  throw new Error(JSON.stringify(check.issues));
}
const saved = caudex.instantiateProgram({
  definition: check.normalizedDefinition,
  instanceId: "run-1", athleteId: "athlete-1", lifecycle: "active", configuration: {},
});
const { compose, on_completion } = caudex.prepareProgram({
  saved, catalogId, catalogVersion, snapshot, constraints,
});
const { result } = caudex.adaptVolume({ version: 1, operation: { compose } });
```

Persist `saved` intact. Supply today's catalog and timestamp in `snapshot`
and available equipment in `constraints`. Validation issues point to
document fields. A missing piece of equipment can instead produce an
`unsatisfiable` planning result. Apply `on_completion` only after matching the
completed occurrence and expected revision. These calls use safe integer
numbers, and protocol or stale-snapshot failures throw `CaudexRuntimeError`.

## Restore and accept program visits

For an authored run, check the saved snapshot without preparing exercises.
Pass the same source, date (when scheduled) and disposition on acceptance.
Use the accepted state for the next visit. Persist it atomically with the
occurrence against the original revision.

```ts
const source = { authored: saved };
caudex.programVisit({ source, action: "validate" });
const visit = { source, disposition: "skipped" as const };
const { proposal } = caudex.programVisit({ ...visit, action: "propose" });
const { state, occurrence } = caudex.programVisit({ ...visit, action: "accept", proposal });
```

Use `source: { recipe: savedRecipe }` for a frozen library snapshot.
For readiness-based selection supply the same `as_of` and `observations`
when proposing and accepting. When `future_observations_required` is true,
the next role can change with new evidence. A skip consumes a turn without
creating workout history. A finished run supports validation only.

For classic fixed-session documents use `caudex.instantiateClassicProgram`.
Pass the original `definition`, `instance` and `state` to
`caudex.validateProgramSnapshot`. Call `caudex.resolvePlannedSession` with
those snapshots and any catalog or local date. Supply the snapshots, returned
intent and status as `advancement` to `caudex.proposeProgramAdvancement`,
then call `caudex.acceptProgramAdvancement({ advancement, proposal })`.
These operations are also available through `caudex.runtime`. Invalid
requests or stale proposals throw `CaudexRuntimeError`.

For synchronous structural v1 runs use the package-level
`validateProgramSnapshot({ definition, instance, state })` and check `valid`.
Use `acceptCheckedProgramAdvancement({ ...advancement, proposal })` with the
original inputs to verify the exact successor. The older two-argument
`acceptProgramAdvancement` only checks local consistency and cannot establish
schedule legality without a definition. Keep each model's own snapshots.

## Plateau review

Use `caudex.reviewPlateaus` with one accepted program window. For example,
a new lift without qualifying evidence returns no suggested intervention.

```ts
const report = caudex.reviewPlateaus({
  instance_id: { bytes: "build" },
  revision: 0,
  lifts: [{ exercise_id: { bytes: "bench" }, observations: [], adherence: null }],
});
console.log(report.findings[0].reason, report.options);
```

For each lift, supply up to 32 representative sets ordered by accepted
revision. Use `adaptVolume` with `operation.plateau_rows` to project history
into analytics rows. Combine each row with its revision, technique and
equipment. The review returns ranked options without changing stored
targets. Invalid evidence throws `CaudexRuntimeError`. The lower-level
`adaptVolume` operation `plateau_review` returns domain errors in
`result.invalid`.

## First-party programs

Use the `program_library` operation with the same adaptive runtime. The
catalog describes applicability, equipment, prior workout requirements,
permitted overrides and trade-offs. Select a specific version and equipment
profile before instantiation. This example uses the built-in sample inputs.

```ts
import { createCaudex, type AdaptiveProgramsLibraryRequest } from "@caudex-workout/engine";

const caudex = await createCaudex();
function library(request: AdaptiveProgramsLibraryRequest) {
  const { result } = caudex.adaptVolume({
    version: 1, operation: { program_library: request },
  });
  if (!("program_library" in result)) throw new Error(JSON.stringify(result));
  return result.program_library;
}
try {
  const catalog = library({ list: {} });
  if ("entries" in catalog) console.log(catalog.entries.map(entry => entry.name));
  const selection = { id: "full_body_2", version: 1, equipment: "dumbbell" } as const;
  const sample = library({ example: selection });
  if (!("example" in sample)) throw new Error(JSON.stringify(sample));
  const run = library({ instantiate: { ...sample.example, minutes: 45 } });
  if (!("saved" in run)) throw new Error(JSON.stringify(run));
  const next = library({ prepare: {
    saved: run.saved, as_of: { bytes: "2026-01-04T12:00:00Z" },
  } });
  if (!("prepared" in next)) throw new Error(JSON.stringify(next));
  const { result } = caudex.adaptVolume({
    version: 1, operation: { compose: next.prepared.compose },
  });
  if ("session" in result) console.log(result.session.prescription);
} finally {
  caudex.dispose();
}
```

For real runs, use `select` with the same selection and supply your own
instance and athlete IDs, available equipment and history to `instantiate`.
Inspect `missing` for unmet prerequisites. Persist the complete `saved`
snapshot to replay its pinned definition. Pass current observations to
`prepare` for rolling selection. Treat `on_completion` as a proposal and
apply it only after completion and a matching revision.

## TypeScript setup

TypeScript projects should use ESM and NodeNext resolution:

```json
// package.json
{ "type": "module" }
```

```json
// tsconfig.json
{
  "compilerOptions": {
    "target": "ES2022",
    "module": "NodeNext",
    "moduleResolution": "NodeNext",
    "strict": true,
    "outDir": "dist"
  }
}
```

The [quickstart and concepts guide](https://github.com/caudex-workout/engine/blob/main/docs/quickstart-and-concepts.md)
shows the complete install-to-result flow, explanation inspection, and host
data ownership model. It requires no database, account, or runtime network
request.

## TypeScript loader and facade

The v0.1 facade is initialized once and accepts ordinary canonical request
objects:

```ts
import {
  createCaudex,
  type RecommendationRequest,
} from "@caudex-workout/engine";

const caudex = await createCaudex();
const result = caudex.recommendSession(request satisfies RecommendationRequest);

if (!result.ok) {
  console.error(result.issues);
}

caudex.dispose();
```

`createCaudex()` hides Node filesystem loading and browser fetch/streaming behind
one asynchronous API. Callers may explicitly supply a `WebAssembly.Module`,
WASM bytes, or a URL when embedding or testing. After initialization,
recommendation calls are synchronous and deterministic.

Canonical validation and unsupported methodology/version failures are returned
as `ok: false` results with structured issues. WASM loading, ABI mismatch,
missing exports, and runtime creation failures throw
`CaudexInitializationError` with a typed `code`. Failures after successful
initialization that prevent safe execution throw `CaudexRuntimeError`.

The deterministic low-level `Caudex` value exposes `recommendSession()`,
`composeSession()`,
`rankExercises()`, `findSubstitutes()`,
`evaluatePerformance()`, `applyTrackingCommand()`, `applyTrackingBatch()`,
`instantiateRecommendation()`, `instantiateTemplate()`,
`completeForEvaluation()`, `exportPortable()`, `validatePortableImport()`, and
`dispose()`. Portable export validates and canonicalizes a public document;
portable import validation returns structured dry-run issues and counts, while
an optional adapter performs durable merge or replace. Tracking and workflow calls require
the complete current snapshot or programming result plus explicit
command IDs, revisions, and timestamps. Accepted and rejected command results
both return the appropriate resulting snapshot, while transport failures throw
`CaudexRuntimeError`. Linear-memory addresses, allocation functions, result
descriptors, and runtime handles remain private to the loader.

### Effective training context

Use `caudex.resolveTrainingContext({ profile, program, session, request })` to preview
the effective inputs before planning. Only `profile` is required. Inspect `issues`
for field errors and use `resolved` on success. Recommendations already include
their resolved snapshot when a profile is supplied. Reuse that snapshot for
the same visit. The profile fingerprint identifies the ID and revision only.
Keep the complete input when comparing or replaying visits.

In the initialized method, omitted and empty readiness lists inherit the previous
layer. A nonempty list replaces it. Use `clearReadiness: true` to clear it,
without supplying observations. Equipment overrides replace the previous list,
including an empty override, and remove duplicates in first-seen order.
The standalone synchronous helper retains its legacy behavior for callers without
a runtime. An empty request readiness list clears the session observations there,
and duplicate equipment overrides survive. When migrating, make clears explicit
and leave planner limits on recommendation requests.

### Portable transfer limits

Import `portableTransferLimits` from `@caudex-workout/engine`. Limits count UTF-8
bytes of JSON, including punctuation and escaping.

| Field | Bytes | What counts |
| --- | ---: | --- |
| `maxDocumentBytes` | 4,194,304 | Compact payload, including the import options and document wrapper for validation |
| `maxRequestBytes` | 4,195,328 | Complete request including the executor envelope |
| `maxResultBytes` | 1,048,576 | Complete result including the export outcome wrapper |

A valid import can be too large to export through WASM. Before relying on a
round trip, run `exportPortable(document)` and check for an accepted outcome
or retain the original until you verify a complete backup through an adapter.
Never split a replace across writes. `CaudexRuntimeError.status` is `8` for
oversized input and `6` for oversized output. Neither can be fixed by retrying
with a larger buffer. The loader handles ordinary buffer sizing (status `7`).

### Session composition

`composeSession()` accepts a resolved multi-slot program intent, catalog,
history, and today's temporary equipment and duration constraints. Its tagged
result distinguishes `successful`, `constrained`, `unsatisfiable`, `invalid`,
and `searchExhausted` outcomes. Successful results retain per-slot alternatives,
omitted-work reasons, workload counts, planner provenance, and the complete
mixed-progression recommendation.
Pass either successful variant to `startComposedWorkout()` to instantiate the
complete recommendation through the ordinary active-workout lifecycle.

Exercise selection and swaps are available as deterministic, typed operations
over the same catalog snapshot. A role describes intent (movement, muscles,
family, structure, and progression requirements); context supplies today's
equipment, restrictions, preferences, continuity, and overlap signals.

```ts
const ranked = caudex.rankExercises({
  role: { targetMuscles: ["chest"], movementPatterns: ["horizontal-push"] },
  catalog,
  context: { availableEquipmentIds: ["barbell", "rack", "bench"] },
  alternativeLimit: 3,
});

const swaps = caudex.findSubstitutes({
  exerciseId: "barbell-bench-press",
  role: { movementPatterns: ["horizontal-push"] },
  catalog,
  context: { availableEquipmentIds: ["dumbbell", "bench"] },
});
```

Use `knowledge.equipmentConfigurations` for complete alternative setups.
For example, `[["barbell", "bench"], ["cable", "handle"]]` requires either
complete pair. Omit `equipmentRequirements` when using configurations. Without
structured rules, all `equipmentIds` are required. Keep descriptive
`knowledge.modalities` separate from the single `loadingMode`,
`trackingDimensions` and `progressionCapabilities` that define performance.
Specify each muscle once with its role in `muscleContributions`.

Hard eligibility (equipment, restrictions, exclusions, fixed conflicts, and
progression compatibility) is resolved before ranking. Results include the
selected candidate, bounded ranked alternatives, rejected candidates with
structured reasons, score components, and stable tie-breaking. Substitutes
preserve role intent but retain independent progression state.
Versioned JSON Schemas are exported as
`@caudex-workout/engine/schema/exercise-selection-request`,
`exercise-substitution-request`, and `exercise-selection-result`.

The standalone `evaluatePerformance()` operation supports double progression.
For mixed prescriptions, use `recommendProgram()` or `composeSession()` and
pass the returned recommendation to `evaluateProgram()`. Assign each slot
a stable `stateId`. Apply accepted proposals by that ID and omit the old
state when changing an exercise or policy family.

The [mixed progression example](https://github.com/caudex-workout/engine/blob/main/examples/typescript-node/mixed-progression.ts)
uses `ExercisePolicyConfig` with `caudex.exercise-policy` version 1 for bench
top sets and backoffs, flyes, assisted pull-ups and timed holds. Find available
families in `listCapabilities().progressionMethods`. The package exports
`schema/exercise-policy-config` and `schema/exercise-policy-state`.
Technique segments belong to their parent set. Pass one performance
observation per parent set to evaluation.

## Application tracker and workflows

`createCaudex()` also provides a convenience workflow layer. It uses secure
platform UUIDs and the platform clock by default; deterministic tests and hosts
can inject both. Persistence is optional and structural, so the engine package
does not depend on a database package.

```ts
const caudex = await createCaudex({ persistence, clock, ids });
const recommendation = caudex.recommendSession(request);
const workout = await caudex.workflows.startRecommendation(recommendation, {
  catalog: request.catalog,
  scope: { hostScopeKey: "profile-1" },
});

await workout.completeSet({
  membershipId: workout.workout.exercises![0].id,
  setId: workout.workout.exercises![0].sets![0].id,
  actual: [
    { code: "repetitions", value: { amount: "8", unit: "count" } },
    { code: "load", value: { amount: "185", unit: "lb" } },
  ],
});
```

Call `await workout.pause()` before leaving a session. After
`caudex.workflows.reloadActiveWorkout(...)`, call `await workout.resume()` on
the returned handle. Use `swapExercise` before logging work on a membership.
`duplicateSet`, `reorderSet` and `reviseSet` edit live targets while the original
remains in `workout.workout.prescription`. An explicit `annotate` call replaces
notes and namespaced extensions for the workout or a membership.

Read `workout.workout.timing` after `await workout.complete()` for the final
`elapsedMs` and `activeMs`. Keep this tracked snapshot alongside the returned
evaluation input. During tracking, totals cover the last start, pause or
resume. Add the interval since `Date.parse(startedAt) + timing.elapsedMs`
to elapsed time and, while active, to active time. Rest counts. Missing
timing means the pause history is unknown.

The object form of `completeSet` accepts `effort.side` and ordered
`effort.segments` with their own `actualMetrics`. Supply the aggregate
performance in `actual` so the set is credited once. `abandon()` preserves a
terminal snapshot without sending work to completed history. `cancel()`
terminates an active session. Only `complete()` exports a completed workout.

Await each mutation before starting another on the same handle. The handle
advances only after saving with the prior workout revision. Adapter conflicts are
allowed to propagate; they are never converted into success or silently
retried. `reloadActiveWorkout()` works within an in-memory instance and uses
the optional persistence capability across reloads. Methodology state is never
accepted automatically: `acceptProposedState()` must be called explicitly and
requires a compare-and-set capability.

Hosts can also call `recommendFromPersistence()` and
`evaluateCompletionFromPersistence()` to assemble canonical requests from
narrow catalog, history, and optional methodology-state loaders. When recovery
and journal/sink capabilities are supplied, recommendation starts and workout
completions write `pending` then `completed` recovery records. The accepted
recommendation ID and workout ID are the respective idempotency keys. This is a
recoverable multi-step protocol, not a claim that unrelated host services share
one transaction; see the repository's workflow-orchestration persistence guide.

## Methodology factories

The package exports typed factories for both first-party configurations:

```ts
import { methodologies } from "@caudex-workout/engine";

const methodology = methodologies.doubleProgression({
  repRange: { min: 8, max: 12 },
  workingSets: 3,
  advancementCriteria: {
    minimumSuccessfulSets: 3,
    minimumRepetitions: 12,
  },
  initialLoad: { amount: "45", unit: "lb" },
  loadIncrement: { amount: "5", unit: "lb" },
  failurePolicy: {
    onPartial: "hold",
    onFailure: "regress",
    regressionAmount: { amount: "5", unit: "lb" },
  },
  rounding: {
    mode: "nearest",
    quantum: { amount: "2.5", unit: "lb" },
  },
});
```

`methodologies.rpeTopSetBackoff()` provides autocomplete for the distinct RPE
configuration. Both factories validate exact decimals, ranges, units, policy
values, override resolution, duplicate IDs, and unknown fields. They return a
normalized canonical methodology reference. Invalid configuration throws
`MethodologyConfigError` with structured `methodology.config_invalid` issues.
Factories contain no recommendation or progression calculations.

Runtime discovery is available through `listMethodologies()`,
`describeMethodology()`, `listCapabilities()`,
`validateMethodologyConfiguration()`, and `validateMethodologyState()`.
Descriptors include UI-neutral field types, exact-decimal and unit requirements,
bounds, choices, versions, and schema references. The metadata originates in
the Zig/WASM registry; TypeScript declarations describe its shape without
maintaining a second copy of the values.

For session composition, select an exact entry from the loaded runtime. Keep
the returned reference with a saved request so replay can use the same policy.

```ts
const ranker = caudex.listCapabilities().rankingPolicies.find(
  policy => policy.id === "caudex.session-preference" && policy.version === 1,
);
if (!ranker) throw new Error("Required ranking policy is unavailable");
const result = caudex.composeSession({ ...compositionRequest, ranker });
if ("invalid" in result) throw new Error(result.invalid.code);
```

The built-in ranker preserves local preference scores with `config: 0` and
neutralizes them for adaptive candidates with `config: 1`.
Successful and constrained responses
include the explicit reference in `metadata.ranker`. An unavailable native ID
returns `UnknownRanker`, and an unavailable version returns `UnavailableVersion`.

The default WASM URL is `../wasm/caudex.wasm` relative to the distributed
JavaScript module. Packaging and final asset placement belong to CWE-063.

## Package artifact

The ESM-only package uses a controlled export map for the main facade,
methodology factories, and named schema files. Its allowlist contains compiled
JavaScript, declarations, the freestanding WASM runtime, schemas, README,
license, and notice. It has no production dependencies, native compilation,
preinstall, install, or postinstall script. CommonJS is not advertised.

Build and inspect the actual tarball with:

```bash
zig build package-npm
```

## Tested compatibility

The package's clean-project smoke test packs the publish artifact, installs that
tarball into a temporary project, and verifies:

- Node.js 22 or newer through the ESM export
- strict TypeScript 5.9 compilation against the published declarations
- browser ESM bundling with Rollup 4.62
- default WASM discovery in both Node.js and a browser
- the canonical request fixture and a structured unsupported-version error
- the controlled package-content allowlist

Run it with:

```bash
zig build test-npm-clean
```

CommonJS `require()` is not exported or supported; use an ESM entry point.
Rollup is the documented browser
bundler for v0.1; other bundlers are not part of the current compatibility
claim.

The package has no runtime dependencies. Its development-only dependencies are
TypeScript (Apache-2.0), used to compile the installed declarations; Rollup
(MIT), used to bundle browser entry points; and Rollup's node-resolution plugin
(MIT), used to resolve the package import in the checked-in browser example.

## Testing utilities

The dependency-free `@caudex-workout/engine/testing` subpath provides
framework-neutral builders, assertions, and bundled canonical fixtures:

```ts
import { createCaudex } from "@caudex-workout/engine";
import {
  assertDeterministic,
  assertExplanationCode,
  buildRecommendationRequest,
  loadCanonicalFixture,
} from "@caudex-workout/engine/testing";

const fixture = await loadCanonicalFixture("recommendation-request");
const caudex = await createCaudex();
try {
  const result = assertDeterministic(
    () => caudex.recommendSession(fixture),
  );
  assertExplanationCode(
    result,
    "exercise.selected.available_equipment",
  );
} finally {
  caudex.dispose();
}

const request = buildRecommendationRequest();
```

Assertions throw `CaudexTestAssertionError` and do not depend on Jest, Vitest,
or another test runner. Builders use fixed explicit timestamps and return
ordinary mutable objects that callers may customize.

The package is published under the `@caudex-workout` namespace. Registry
ownership and publication are maintained outside this repository.
