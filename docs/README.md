# Caudex developer guide

Start with the [released npm example](npm-v0.1.md), [Zig package](zig-package.md)
or [C libraries](release/c.md). The guides below follow `main` and include
unreleased work. Check the [changelog](../CHANGELOG.md) before targeting a release.

## Integrate an application

- [Quickstart and concepts](quickstart-and-concepts.md)
- [Map your catalog, workout history and state](data-mapping.md)
- [Offline integration and state handoff](host-handoff.md)
- [Exercise knowledge](catalog/exercise-knowledge.md) and [content manifests](contracts/exercise-content.md)
- [Zig application guide](zig-integrator-guide.md)
- [Browser app and playground](../examples/browser/README.md) and [terminal client](../apps/caudex-cli/README.md)

Optional npm packages use the same namespace:
`@caudex-workout/persistence`, `@caudex-workout/persistence-indexeddb`, and
`@caudex-workout/exercise-catalog`. Earlier unpublished `@caudex/persistence*`
names are not retained as aliases.

## Plan and adapt training

- [Methodologies](methodologies/README.md)
- [Program planning](programs.md)
- [Declarative custom programs](contracts/declarative-programs.md)
- [First-party program library](contracts/program-library.md)
- [Multiple training goals](contracts/goals.md)
- [Exercise preference review](contracts/preferences.md)
- [Plateau detection and intervention review](contracts/plateaus.md)
- [Training history and progress analytics](contracts/analytics.md)
- [External activity and overlapping training](contracts/external-activity.md)
- [Compare session scenarios](contracts/session-scenarios.md)
- [Programming policy extensions and capability matrix](contracts/programming-extensions.md)
- [Replay and compare programming policies](development/backtesting.md) (development tool)
- [Structured programming decision traces](contracts/decision-traces.md)
- [Programming bounds and suspect completed sets](contracts/programming-bounds.md)
- [Optional body and readiness observations](contracts/observations.md)
- [Exercise capability estimates and calibration](contracts/capability.md)
- [Mixed exercise progression and techniques](contracts/exercise-policy.md)
- [Feedback-driven volume and session budgets](contracts/adaptive-volume.md)

## Tracking and interoperability

- [Canonical tracking protocol v1](contracts/tracking-v1.md)
- [Workout logger and session timers](contracts/workout-logger.md)
- [Canonical workflow protocol v1](contracts/workflows-v1.md)
- [Programming, tracking, and template workflows](tracking/workflows-and-templates.md)
- [Offline executor operation index](contracts/operation-index.md)
- [C ABI v2](contracts/c-abi-v2.md)
- [WebAssembly runtime v2](contracts/wasm-v2.md)

## Architecture and development

ADR-0002 supersedes ADR-0001's tracking-first and SQLite-first product
decisions. ADR-0003 makes persistence permanently optional and outside the core.
ADR-0001 remains authoritative for the functional-programming discipline and
explicit Zig boundary design.

- [ADR-0001: Functional Core, Explicit Zig Shell, and Adapter Architecture](adr/ADR-0001-workout-engine-core-architecture.md)
- [ADR-0002: Library-First Product, Stateless Core, and Multi-Ecosystem Distribution](adr/ADR-0002-library-first-product-and-distribution.md)
- [ADR-0003: Persistence Is an Optional Adapter Outside the Core](adr/ADR-0003-persistence-as-optional-adapter.md)
- [ADR-0004: First-Party Zig Reference Client in the Workout Engine Monorepo](adr/ADR-0004-first-party-zig-reference-client.md)
- [ADR-0006: Programming and Active-Workout Tracking SDK](adr/ADR-0006-programming-and-active-tracking-sdk.md)
- [ADR-0007: Separate Program Strategies from Exercise Progression](adr/ADR-0007-program-strategies-and-exercise-progression.md)
- [ADR-0008: Layer Exercise Knowledge Over a Compact Engine Projection](adr/ADR-0008-exercise-knowledge-architecture.md)
- [ADR-0009: Separate Athlete Profiles From Training Context](adr/ADR-0009-athlete-profiles-and-training-context.md)
- [ADR-0010: Deterministic Program Planning](adr/ADR-0010-deterministic-program-planning.md)

See [all architecture decisions](adr/) for the full record.

- [Architectural remediation plan](implementation-plans/architectural-remediation.md)
- [v0.2.0 browser stabilization audit and roadmap](implementation-plans/v0.2.0-stabilization/README.md)
- [Active reference-client implementation plan](implementation-plan.md)
- [Programming and active-tracking SDK implementation plan](implementation-plans/programming-tracking-sdk.md)
- [Completed v0.1 implementation plan](implementation-plans/completed/v0.1-library-first-implementation-plan.md)
- [Release process](releasing.md) and [v0.1 readiness record](release/v0.1.0.md)
- [Visual identity and logo files](../brand/README.md)
