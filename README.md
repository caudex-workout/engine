<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="brand/on-dark.svg">
    <img src="brand/on-light.svg" width="280" alt="Caudex">
  </picture>
</p>

<h1 align="center">Adaptive workout programming for your app</h1>

<p align="center">
  Caudex is an open-source workout programming engine for strength training and hypertrophy.<br>
  Turn training history into exercises, sets, reps and loads your app can explain.
</p>

<p align="center">
  <strong><a href="https://caudex-workout.github.io/engine/">Launch the workout app ↗</a></strong>
  &nbsp; · &nbsp; <a href="https://caudex-workout.github.io/engine/#developer">Open the developer playground</a>
</p>

<p align="center">
  <a href="https://github.com/caudex-workout/engine/actions/workflows/ci.yml"><img alt="Required CI" src="https://github.com/caudex-workout/engine/actions/workflows/ci.yml/badge.svg"></a>
  <a href="https://github.com/caudex-workout/engine/actions/workflows/browser.yml"><img alt="Browser qualification" src="https://github.com/caudex-workout/engine/actions/workflows/browser.yml/badge.svg"></a>
  <a href="https://github.com/caudex-workout/engine/actions/workflows/zig-package.yml"><img alt="Zig package" src="https://github.com/caudex-workout/engine/actions/workflows/zig-package.yml/badge.svg"></a>
  <a href="docs/npm-v0.1.md"><img alt="npm version" src="https://img.shields.io/npm/v/@caudex-workout/engine"></a>
  <a href="LICENSE"><img alt="License" src="https://img.shields.io/github/license/caudex-workout/engine"></a>
</p>

<p align="center">
  <a href="docs/README.md">Documentation</a> · <a href="#quickstart">Quickstart</a> ·
  <a href="#integrations">Integrations</a> · <a href="https://github.com/caudex-workout/engine/releases">Releases</a> ·
  <a href="#roadmap">Roadmap</a>
</p>

Build a Fitbod-style adaptive workout generator, a hypertrophy tracker,
a strength training planner or coaching software. Caudex uses your exercise
catalog, equipment and training history to plan sessions and guide progressive
overload as performance changes.

The engine is **deterministic and local-first**. The same inputs produce the
same recommendations offline, and your app decides what to save. Use
TypeScript with WebAssembly in browsers and Node.js, or embed the engine
in native apps through C or Zig.

## Try Caudex

**[Log a workout](https://caudex-workout.github.io/engine/)** in the reference app.
On **Today**, choose **Track without a program** to start an empty workout,
or follow a guided program. Record sets and review your progress. The app
keeps your journal on this device and works offline after setup.

**[Inspect a recommendation](https://caudex-workout.github.io/engine/#developer)** in
the playground. Change the available equipment, rerun the request and compare
the explanations. Export the request as a fixture to replay in your own tests.

Both browser views follow `main` and can include features beyond the
[v0.1.0 release](https://github.com/caudex-workout/engine/releases/tag/v0.1.0).
See the [app guide](examples/browser/README.md) for installation and backups.

## What the engine does

- **Plan a session.** Supply your exercise catalog, available equipment, time
  and training history. Caudex returns exercises, sets and targets.
- **Adapt the next workout.** With double progression, set a rep range and
  decide when to increase the load. For effort-based training, use a top set
  and lighter backoff sets guided by perceived exertion (RPE).
- **Track performance.** Apply commands to an active workout, evaluate completed
  sets against the plan and decide whether to accept the proposed next state.
- **Explain a decision.** Follow references from a set to structured reason
  codes and readable summaries your app can display or test.

## Quickstart

In a Node.js 22+ project, install the published package and run this example
in a POSIX shell. The testing helper supplies a complete sample workout request.

```sh
npm install @caudex-workout/engine@0.1.0
node --input-type=module <<'JS'
import { createCaudex } from "@caudex-workout/engine";
import { buildRecommendationRequest } from "@caudex-workout/engine/testing";

const engine = await createCaudex();
try {
  const result = engine.recommendSession(buildRecommendationRequest());
  if (!result.ok) throw new Error(JSON.stringify(result.issues));
  const exercise = result.recommendation.exercises[0];
  console.log(exercise.exerciseId, exercise.sets.length, result.explanations[0].summary);
} finally {
  engine.dispose();
}
JS
```

The sample recommends three working sets of eight reps at 45 lb and prints the reason for selecting the exercise.

```text
exercise-1 3 Available equipment supported the exercise selection.
```

[Build the request with your own data](docs/npm-v0.1.md) or
[map an existing workout history](docs/data-mapping.md).

## Integrations

| Environment | Start here |
| --- | --- |
| JavaScript and TypeScript | Use the [npm package](docs/npm-v0.1.md) with WebAssembly in Node.js 22+ or a [browser](examples/browser/README.md). |
| Zig 0.16.x | [Add the source package](docs/zig-package.md) and [build a host application](docs/zig-integrator-guide.md). |
| C and native bindings | [Choose a target bundle](docs/release/c.md) with the public header and static or shared library. |
| Terminal and scripts | Install the [CLI and interactive TUI](apps/caudex-cli/README.md) for local workouts and JSON automation. |

## Architecture

Arrows show dependencies. The browser and terminal apps use public interfaces
available to independent applications.

```mermaid
flowchart TD
  Browser[Browser app] --> Web[npm / WebAssembly]
  Host[Your application] --> Web
  Host --> C[C ABI]
  Host --> Zig[Zig API]
  CLI[CLI / TUI] --> Zig
  CLI --> Storage[Optional persistence adapters]
  Host --> Storage
  Storage --> Engine
  Web --> Engine
  C --> Engine
  Zig --> Engine
  subgraph Engine[Stateless engine]
    Portable[Portable data] --> Tracking
    Workflows[Workflows] --> Tracking[Active workout tracking]
    Workflows --> Core[Programming core]
    Tracking --> Core
  end
```

## Design guarantees

**Replay the same decision.** With the same engine version, policies and
complete inputs, you get the same result. Time is an input. The core performs
no I/O, reads no clock and uses no hidden randomness. It uses exact decimal
measurements and checked arithmetic.

**Keep control of your data.** Your application owns identity, history,
storage and synchronization. Caudex proposes changes. You decide what to
save. The engine can run locally without an account, database or network call.

## Roadmap

**v0.1.0 is the first public release.** It ships double progression and
RPE top-set/backoff programming through Zig, C and npm/WebAssembly, plus
active-workout tracking in Zig. Check the [versioning policy](docs/release/versioning.md)
when upgrading.

Development on `main` includes [simpler library integration](docs/implementation-plans/v0.2-library-ergonomics.md)
and [offline workout tracking improvements](docs/implementation-plans/v0.2.0-stabilization/dogfooding.md).
These plans describe priorities. Follow the [changelog](CHANGELOG.md) for
what has landed and [GitHub Releases](https://github.com/caudex-workout/engine/releases)
for published artifacts.

## Documentation

- [Developer guide](docs/README.md) — integration guides, contracts and architecture decisions
- [Methodologies](docs/methodologies/README.md) — progression rules, configuration and worked examples
- [Offline integration](docs/host-handoff.md) — transfer state between the engine and your application

## Contributing and support

See [Contributing](CONTRIBUTING.md) for setup and checks, [Support](SUPPORT.md)
for questions and bug reports, and [Security](SECURITY.md) for private disclosure.

Caudex is licensed under the [MIT License](LICENSE).
