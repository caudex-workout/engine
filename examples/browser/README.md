# Browser playground

[Try the live playground](https://caudex-workout.github.io/engine/) to test
unreleased changes from `main`. Include the engine version and full source
commit shown above the request editor when reporting a bug.

See the [capability audit and coverage matrix](coverage.md) for public
operations, roadmap coverage and exclusions. Build the packed playground
with `node tests/e2e/run.mjs local` and serve `zig-out/e2e/site` over HTTP
on localhost. Keep the same origin, including port, to reopen the journal.
The test runner itself uses a temporary port and fresh browser profiles.

## Training journal

Create a fresh athlete, select Mira for a short upper/lower rotation, or
select Sam for two seeded low-stimulus sessions. With Sam, leave readiness
and recovery as supplied, generate a session and accept the proposed change
to see four fly sets. Use 32 minutes instead of 45 to exercise the time cap.
The seed dates are relative to creation. A scenario file contains the profile
settings, name and seed choice. **Reset as fresh copy** and importing a
scenario always create a new ID, even when the names match. Neither action
imports real workout history or changes an existing journal.

- Choose a goal, equipment, estimated bench max and number of build sessions
  per role. Adaptive chest uses bench and optional fly work. Upper/lower
  alternates it with a squat and hinge session. Both definitions end with
  a scheduled bench deload. These are small test programs with illustrative
  starting loads. Check the prescription and edit actuals before recording.
- Set today's time, unavailable equipment and readiness. Simulated days add
  to this athlete's clock, including subsequent sessions. Leave at zero for
  real time. A fly swap excludes the first choice and reruns composition.
  An unavailable replacement leaves the original prescription intact.
- Accept a prescription, record each set, then finish and review. Advance
  with the proposed progression or retain existing state. Missed occurrences
  advance only after confirmation. At the next upper build session, report
  recovery and accept or reject volume changes before composing. The engine
  selects the work and evaluates performance. The host passes realized set
  counts into the progression methodologies and keeps separate exercise lanes.
- Inspect the training history for actuals, feedback and decisions. Starting
  another cycle keeps history and accepted progression, and starts a new
  program instance and volume window.

The IndexedDB adapter stores workout revisions, recommendations and
completions. A separate revision-checked IndexedDB journal stores profiles,
program cursors, decisions and the current workout ID. Local storage remembers
which athlete to open. Use one tab per athlete. The two databases do not
share a transaction. Browser data eviction or clearing site data can erase
this device's records. There is no account, server backup or synchronization.

## Programming laboratory

Select a public operation to load and run its example. Pin a baseline, edit
the JSON and run again to see the first 100 differences. For counterfactuals,
select `adaptVolume` and `compare`. Expand the athlete inspector to load a
recent call into the editor. Running a replay does not commit its result.
Importing a replay fixture or diagnostic uses the saved response as a baseline.

**Export diagnostics** uses the packed site build manifest, including the
source revision, package and WASM digests. Unchanged examples include the
request, response or error, policy versions and replay instructions. Edited,
imported and athlete runs default to a redacted report. Opt in to include
exact data, which may itself contain history. A separate checkbox attaches
the selected journal, including all entries and recent commands. Inspect
the file before sharing it. Replay fixtures require exact data and never
attach the separate journal. No export uploads files.

## Guided examples

The recommendation editor uses `@caudex-workout/engine`. It provides an
editable canonical request, switches between the double-progression and RPE
top-set/backoff methodology factories, and also composes a four-exercise
session using fixed and mixed-progression slots. It renders the recommendation,
structured explanation trace, duration estimate, and selected alternatives, and copies or downloads the current fixture. It
requires no application backend or runtime network service.

**Run recommendation** becomes available when WebAssembly is ready. If
startup fails, use **Reload playground** beneath the button to retry.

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
