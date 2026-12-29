# Browser qualification

Use Node 24, Zig 0.16.0 and the repository's normal Zig dependencies. From the
repository root, install locked tools and the browsers once. On Linux add
`--with-deps` to the browser install if system libraries are missing.

```sh
npm ci --prefix packages/npm/workout-engine --ignore-scripts
npm ci --prefix tests/e2e --ignore-scripts
tests/e2e/node_modules/.bin/playwright install chromium webkit
node tests/e2e/run.mjs pr
```

After setup the local profiles need no publication, credentials or remote
artifact service. Run one build at a time in a checkout because package output
and test results are shared with other runs. Each invocation builds, starts a
loopback server on a free port, runs Playwright and closes the server.

## Choose a profile

Append the profile and options to `node tests/e2e/run.mjs`.

| Arguments | Coverage |
| --- | --- |
| `local` | Fresh desktop Chromium. Accepts Playwright file, title, project and debugging options. |
| `pr` | All categories on desktop Chromium and Pixel 7 emulation, as in Required CI. |
| `deploy` | Same matrix against the exact directory uploaded to Pages. Locally this only verifies. |
| `verify` | Fresh comprehensive local run on both Chromium configurations plus desktop WebKit and iPhone 13 emulation. |
| `extended` | Same full matrix, scheduled weekly and available by manual dispatch. |
| `release` | Full local candidate rehearsal. Pass `--tarball /path/to/candidate.tgz` to consume an existing pack unchanged. |
| `post --url https://caudex-workout.github.io/engine/` | Desktop Chromium smoke only. Waits for published build metadata. Add `--revision SHA` to require a specific rollout. |

```sh
node tests/e2e/run.mjs local lifecycle --headed
node tests/e2e/run.mjs local --reuse -g 'eligible substitutions' --debug
node tests/e2e/run.mjs local --reuse persistence --project=mobile-webkit
node tests/e2e/run.mjs local programming --project=webkit --project=mobile-chromium
node tests/e2e/run.mjs verify
```

Project names are `chromium`, `mobile-chromium`, `webkit` and `mobile-webkit`.
Mobile projects emulate devices. Only the local profile accepts filters and
reuse so qualification cannot silently select a subset.

## Athlete acceptance

Run the three journeys on the packaged app before training with a new build.

```sh
node tests/e2e/run.mjs local journey --project=chromium --project=mobile-chromium --project=webkit --project=mobile-webkit
```

Each scenario starts without an athlete. The tests use the training screens
for changes and read IndexedDB independently to verify what survived.

| Journey | What must hold |
| --- | --- |
| Manual | The gym increment changes the next load. A paused draft, exercise order and logged sets survive an offline restart. History becomes a template. Extra sets, an extra lift and changed loads belong only to the new workout. |
| Adaptive | Lowering a displayed target leaves the original prescription intact. Meeting the original goal increases the next bench targets. Correcting a miss invalidates the stale preview and reverses the increase without moving the schedule back. |
| Portable | The downloaded athlete backup restores into an empty offline profile. The athlete finishes the same paused workout, accepts progression once and records a set in a new workout. |

For personal trials, wait for **Offline ready** before leaving connectivity.
Record a finished set or pause to keep a draft before closing the app. Keep
private backups outside browser storage. Restoring replaces a journal for
the same athlete and cannot merge sessions recorded on two devices. The
temporary test server changes origin between runs, so use a stable origin
for daily training. Follow the physical-device checks below before relying
on a phone as the only training log.

## Artifact identity

The runner builds the working tree with `zig build package-npm`, then packs
the inspected package. A supplied release archive bypasses that build. The
runner compiles and packs the optional persistence, IndexedDB and exercise
catalog packages, installs all four archives offline in an isolated temporary
consumer, then uses the same Rollup helper as `zig build test-npm-examples`.
Only the static files, bundled entries, identity, generated worker and packaged WASM are served
under `/engine/`. No application code resolves from the checkout at runtime.

Inspect `zig-out/e2e/provenance.json` and the run log for HEAD, dirty status,
build time, tool versions, input SHA-256, engine version, archive origin and
SHA-256 digests of the archive and site files. HEAD identifies the base of a
dirty build. For supplied archives the checkout describes the browser sources,
and the archive digest identifies the engine. Keep candidates outside
`zig-out/e2e/`, which fresh runs replace. The public `site/build.json` omits
local time and tool versions. Smoke compares the fetched WASM to its digest.

`local --reuse` checks the last working-tree archive, build identity, generated worker, static
files, revision and input fingerprint. A supplied candidate cannot become a
local cache hit. The fingerprint covers tracked and nonignored new files
outside docs, workflow, release staging and test directories, plus the two
artifact builders. Changes to specs or test data alone can reuse the bundle.
Rebuild after changing installed tools. Run without `--reuse` on any mismatch.

## Offline and upgrade qualification

The Pages builder embeds SHA-256 digests for the entire runtime in `sw.js`.
That includes the catalog bundled with the app, the second IndexedDB example
module, both JSON fixtures, WASM, the shell, icons, manifest and `build.json`.
The worker's own digest lives in local provenance to avoid a circular reference.
Publish the directory as a unit. Never edit the deployed files after packaging.

The worker verifies each response before installing a new cache. A mismatched
file leaves the previous release in service. Close all tabs and standalone
windows after finishing training to let a waiting update activate. A reload in
an open tab can still use the previous release. The worker never reloads the
client or changes IndexedDB records.

Run `node tests/e2e/run.mjs local offline.spec.mjs` to exercise offline startup
and a simulated rollout. The rollout fixture serves the packed site on a
separate loopback origin, changes the HTML title and appends an inert custom
section to the actual WASM. It first withholds that updated binary, then makes
it available. This checks release integrity and persisted workout continuity
across compatible artifacts. It does not exercise a change in engine semantics.

Before relying on an installed phone for training, test on a physical Android
device and iPhone. Install from the browser, launch standalone, wait for
**Offline ready**, enable airplane mode, record a set, lock the screen through
a rest interval, then reopen and check the timer and recorded set. Force-close
and reopen offline, finish training and inspect history. Verify any supported
wake lock, vibration and persistent-storage request on the device. Check that
a backup exported in standalone mode restores in a fresh browser profile.
Desktop emulation cannot establish platform installation behavior, background
execution, browser eviction policy or whether standalone and browser storage
are shared.

## CI, deployment and reproduction

Required CI checks out the PR verification revision. Require **Browser
integration (Chromium and mobile)** in branch protection. On pushes to
`main`, **Required CI** uploads the exact directory tested by its `pr`
profile. Once quality, canonical, Windows native compatibility and browser checks
pass, it publishes that artifact to [the playground](https://caudex-workout.github.io/engine/).
macOS runs independently. Its failures remain visible in Required CI, but
publication does not wait for it. After deployment, Required CI calls the browser workflow for live smoke only, checking the deployed
SHA. The displayed version can match a release even when the source SHA
includes new features. Main runs serialize through live smoke. After any
environment approval the deploy job skips superseded revisions.

Maintainers must select **GitHub Actions** under **Settings → Pages → Build
and deployment → Source** and allow `main` in the **github-pages** environment.
Required reviewers will pause automatic deployment. Leave the custom domain
unset for the project URL above. To republish manually, run
**Required CI** on `main`. The same checks gate manual publication.
**Browser qualification** schedules the extended profile for Mondays at
08:23 UTC (03:23 EST or 04:23 EDT). GitHub may delay the start. A lightweight
job checks whether a push to `main` triggered **Required CI** in the preceding
7 days, regardless of its result. Without a matching run, browser setup
and tests are skipped. Manual profiles and deployment smoke tests always
bypass this check.
Choose `deploy` there to test and upload without publishing, or `post` to
check the public site independently.

The release workflow runs the full suite against
the same integrity-checked tarball staged for publication and retains the
tested site and provenance as a separate browser candidate for 14 days.
It does not deploy Pages or add files to the release asset manifest.

For a failure, download the job's browser diagnostics within 14 days. Find
the revision in provenance or the checkout log (a PR merge SHA may differ
from the branch tip). Use a clean worktree at that revision, install the
locked tools above, and rerun the job profile. For a focused replay use
`local --reuse --project=chromium -g 'title fragment'` after a fresh build.
Use the corresponding project and the recorded request in
`browser-diagnostics.json` to investigate edits. Compare archive and WASM
digests. A dirty local build also requires the original uncommitted changes.
Inspect a retained trace with
`tests/e2e/node_modules/.bin/playwright show-trace path/to/trace.zip`.
Failures retain screenshots, traces, browser errors and the editor contents
under `tests/e2e/test-results/` when a page was available. Copy evidence
before the next run. Reproduce deployed domain failures locally with
`local smoke` at the deployed revision. CDN and hosting faults require the live URL.

## Capability matrix

| Category or owner | Boundary and evidence |
| --- | --- |
| smoke | Pages-relative WASM response, MIME type, digest, methodology, selected exercise, working load and explanation |
| lifecycle | Methodology change, downloaded fixture replay, time and equipment constraints, omitted slots and accepted substitution |
| programming | Preview, acceptance, restart, weekday and deload planning, historical and projected credit, feedback acceptance, rejection and time limits |
| persistence | Bundled IndexedDB example, legacy journal upgrade, real page reload, completed history and accepted methodology state |
| adversarial | Malformed editor input, unsupported schema diagnostics and successful recovery |
| regression | Catalog-backed recommendation, closing open sets and converting a valid evaluation request |
| Athlete journal | Onboarding, logging, training history, backups and revision conflicts in the personal journal, isolated from laboratory scenarios |
| Offline and updates | Service-worker navigation, offline fixture replay, rejection of a mixed rollout, delayed activation and recovery of a logged set |
| Lower-level suites | Exhaustive programming arithmetic, optimizer permutations, protocol limits and fuzzing, ABI ownership, adapter transaction failures, migration permutations and cross-language conformance |

Add a scenario when a change crosses a browser boundary. Import the shared
test fixture, drive the actual controls or public example, and assert a public
result, diagnostic or durable state transition. Keep regression cases small
and describe the observed defect. Start with `tests/e2e/fixtures/athlete-v1.json`
for explicit time, history, equipment, catalog and methodology policy. Version
new scenarios when semantics change. The adaptation panel loads the shipped
`adaptive.json` with its two illustrative workouts. Use synthetic records,
fixed browser time for persistence and a fresh context per case. Keep
expectations independent of the implementation. Never import engine source
or inject a substitute runtime into the page.
