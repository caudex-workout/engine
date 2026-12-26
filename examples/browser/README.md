# Browser playground

[Try the live playground](https://caudex-workout.github.io/engine/) to test
unreleased changes from `main`. Include the engine version and full source
commit shown above the request editor when reporting a bug.

The main playground imports only `@caudex-workout/engine`. It provides an
editable canonical request, switches between the double-progression and RPE
top-set/backoff methodology factories, and also composes a four-exercise
session using fixed and mixed-progression slots. It renders the recommendation,
structured explanation trace, duration estimate, and selected alternatives, and copies or downloads the current fixture. It
requires no application backend or runtime network service.

The editor runs once on load. **Run recommendation** recalculates the request
and shows a run number beneath the button, even when the result is unchanged.
The request recommendation appears first. The separate session demo below
uses its own exercise slots and applies the edited training context.

Both selectors execute their first-party methodology in the packaged runtime.
The session composer uses the same public `caudex.composeSession` operation as
other consumers: changing its temporary equipment or time constraints changes
the composed plan while leaving the intent snapshot untouched. Its output can
be passed to the existing recommendation/active-workout lifecycle after the
host accepts it.

The result panel also calls the public `caudex.findSubstitutes()` operation for
the composed primary exercise. Ranked swaps and their reason codes come from
the engine, while today's temporary equipment and exclusions change the viable
choices without embedding equivalence rules in the browser.

The Muscle-volume state panel is another thin public-API consumer. It calls
`caudex.calculateVolume()` for an explicit interval and renders prescribed,
completed, credited, direct/indirect, target, remaining, status, and exposure
observations. Its next-work line calls `caudex.estimateVolume()` for a proposed
three-set bench press, so prospective credit uses the same policy as historical
accounting. The demo records are illustrative and can be replaced by a host's
canonical catalog, history, targets, and scope.

The program-planning lab below the recommendation workspace uses the package's
actual `programs` presets, `instantiateProgram`, `resolveNextSession`,
`proposeProgramAdvancement`, and `acceptProgramAdvancement` exports. It contrasts
an asynchronous upper/lower rotation, fixed weekdays supplied as explicit host
facts, and a structured accumulation/deload block. Restarting creates a fresh
versioned instance and state; previewing is pure; clicking **Accept completion**
is the separate host decision that advances the accepted state.

The default request also demonstrates the separation between a persistent
athlete profile and today's training context. The profile holds durable intent
such as hypertrophy, experience, usual duration, preferences, priorities, and
reusable home/gym equipment profiles. Today's context selects the gym, limits
the session to 35 minutes, removes the cable stack, and adds a temporary overhead
restriction. The resulting recommendation carries an inspectable resolved
context snapshot, so editing the profile for a later workout does not rewrite
the earlier request. See
[athlete profiles and training context](../../docs/athlete-profiles-and-training-context.md)
for the resolution rules and non-goals.

See [browser qualification](../../docs/development/browser-e2e.md) for local builds,
Playwright profiles and the production Pages artifact.

The repository test installs the packed npm artifact, bundles `app.js` with
Rollup and its official node-resolution plugin, and places `caudex.wasm` beside
the static output. Serve the resulting directory over HTTP; WebAssembly loading
generally does not work from a `file:` URL.

For an IndexedDB-backed active-workout flow, see
[`indexeddb-workout.js`](indexeddb-workout.js). It loads the optional
first-party catalog projection, starts a recommendation, persists tracking
revisions, reloads the active workout after a page-style restart, converts
completion for evaluation, and accepts proposed methodology state only through
an explicit compare-and-set call. The engine package remains database-free. The
adapter is an optional browser dependency.

The production bundle exposes this example at `./dist/indexeddb-workout.js`.
With a fresh browser profile, pass the editor request to
`startPersistedWorkout(request)` and save the returned workout ID. After a
reload, call `finishPersistedWorkout(request, id)` with the same request. The
example records the prescribed metrics for the first set before reload and
the remaining sets afterward. `runPersistedWorkout(request)` runs both steps.
The example uses one fixed profile and accepted recommendation ID. Clear
the example database before replaying a new scenario. Hosts can supply
`request.catalog` or omit it to use the first-party incline press projection
with `caudex.equipment:dumbbell` available in the training context.

## Adaptive chest volume

Select low or moderate chest stimulus, or omit feedback. Choose acceptance
or rejection and click **Compose next session**. Compare 45 minutes with
32 minutes to see a time-limited increase. The panel reads the local
`adaptive.json` fixture and calls the packaged `adaptVolume` operation.
Expand the result to compare the two workouts, feedback, proposed state,
accepted target, bench and fly prescriptions and projected credits.
