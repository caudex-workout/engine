# Zig package

Caudex has four publishable source-package boundaries:

- `caudex-core` contains programming, tracking, workflows, portable protocols,
  and persistence capability contracts. It excludes CLI/TUI code, Vaxis, and
  the SQLite implementation.
- `caudex-sqlite` is the optional SQLite adapter and depends on core.
- `caudex-exercise-catalog` is the optional generated catalog and depends on
  core for its deterministic projection.
- `caudex-cli` is the reference CLI/TUI application and owns its application
  dependencies, including lazy Vaxis support.

Maintainers generate clean source packages with `zig build package-zig`.
Downstream Zig projects compile those sources for their selected target. The
root development manifest intentionally remains a convenient monorepo build and
is not the publishable core archive.

Caudex supports direct source-package consumption with Zig 0.16.0. A future
tagged release will include `build.zig.zon`, the public `caudex` module, license and
changelog files, module documentation, and the checked-in Zig consumer.

For a third-party application that builds its own client, see the
[Zig integrator guide](zig-integrator-guide.md). It demonstrates public-module
imports only and keeps storage, protocol, and presentation code in the host.

## Build a staged consumer

No release tag is published. Use Zig 0.16.0 and the system SQLite development
library. From the checkout, stage the two packages as siblings so the adapter
can resolve its own `../core` dependency. Keep the consumer outside the checkout.

```sh
zig build package-zig
consumer=$(mktemp -d)
mkdir "$consumer/packages" "$consumer/host"
cp -R zig-out/zig-packages/core zig-out/zig-packages/sqlite "$consumer/packages/"
cd "$consumer/host"
zig init
```

Keep the generated name and fingerprint. Replace the `.dependencies` field
in `build.zig.zon` with this field.

```zig
.dependencies = .{
    .core = .{ .path = "../packages/core" },
    .sqlite = .{ .path = "../packages/sqlite" },
},
```

Replace `build.zig` with the following. The core package exports programming,
tracking and persistence contracts. Only the separate SQLite package provides
the adapter. For an engine-only build, omit the SQLite dependency and its
module import.

```zig
const std = @import("std");

pub fn build(b: *std.Build) void {
    const options = .{
        .target = b.standardTargetOptions(.{}),
        .optimize = b.standardOptimizeOption(.{}),
    };
    const core = b.dependency("core", options);
    const sqlite = b.dependency("sqlite", options);
    const host = b.addExecutable(.{
        .name = "workout-host",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = options.target,
            .optimize = options.optimize,
            .imports = &.{
                .{ .name = "caudex", .module = core.module("caudex") },
                .{ .name = "caudex_persistence", .module = core.module("caudex_persistence") },
                .{ .name = "caudex_tracking", .module = core.module("caudex_tracking") },
                .{ .name = "caudex_sqlite", .module = sqlite.module("caudex_sqlite") },
            },
        }),
    });
    b.installArtifact(host);
    b.step("run", "Run the host").dependOn(&b.addRunArtifact(host).step);
}
```

Replace `src/main.zig` with this adapter smoke test and run `zig build run`.
The process exits successfully if the opened database matches the adapter.

```zig
const sqlite = @import("caudex_sqlite");

pub fn main() !void {
    const database = try sqlite.openInMemory(.{});
    defer database.close();
    const metadata = try database.metadata();
    if (metadata.schema_version != sqlite.schema_version) return error.WrongSchema;
}
```

The [monorepo example](../examples/zig/consumer) also registers a host-defined
methodology. Its development dependency exposes additional modules from the
checkout. Use the separate package dependencies above for staged consumers.

## Tracking contract

`caudex_tracking` defines the public, database-independent command, query,
workout-state, and structured-issue values for host-owned workout tracking. It
depends only on `caudex`. Its minimal start and read calculations consume
explicit borrowed snapshots and caller-owned buffers; they perform no
allocation, persistence, clock access, or terminal behavior.

Import the core package's `caudex_workflows` module and use its `logger`
namespace for template selection, previous performance, loading, notes,
completion and records. Timers and set drafts are also available directly
as `caudex_tracking.timer` and `caudex_tracking.copy`. See the
[workout logger contract](contracts/workout-logger.md) for ownership,
restoration and unit conversion rules.

The accepted [CWE-103 architecture review](tracking/architecture-review-cwe-103.md)
documents package ownership, idempotency, revisions, short-workout completion,
active-workout ambiguity, correction prerequisites, deferred features, and
compatibility.

## Public module map

- `engine`: typed recommendation and performance-evaluation entry points
- `training`: borrowed exercise catalogs and completed-workout snapshots
- `primitives`: validated IDs, timestamps, exact decimals, and measurements
- `methodology`: implementation interface and deterministic registry
- `diagnostics`: caller-provided issue and explanation writers
- `double_progression` and `rpe_top_set_backoff`: first-party contracts
- `canonical` and `canonical_json`: canonical boundary models and JSON codec
- `filtering`, `ordering`, `history`, `duration`, and `load_math`: reusable
  deterministic calculations

Public declarations reachable from `@import("caudex")` are the supported Zig
surface. Files elsewhere in `src` must not be imported by path.

## Persistence contract

`caudex_persistence` is the public, database-independent contract for optional
Zig persistence adapters. It depends only on the public `caudex` module and
re-exports that module's canonical types as `caudex_persistence.canonical`.
Importing it does not link SQLite, expose migrations, or add persistence to the
engine.

The contract has these ownership and allocation rules:

- Inputs, contexts, and all slices nested in input values are borrowed for the
  duration of the capability call. An adapter that retains an input must copy
  it into adapter-owned storage.
- `CatalogSource.load`, `HistorySource.load`, `MethodologyStateStore.load`, and
  `MethodologyStateStore.compareAndSet` return values whose returned slices and
  nested values live in the allocator supplied to that call. The caller owns
  those allocations and must release them according to its allocator strategy.
- Write-only capabilities receive borrowed values and do not transfer
  ownership. Their implementations copy any data retained after the call.
- Capability implementations may allocate only through an explicit allocator
  parameter or their documented adapter-owned storage. The contract does not
  hide a process-global allocator.

Errors distinguish execution from concurrency:

- `AdapterError` reports adapter availability, invalid stored data, unsupported
  versions, or an operation failure.
- `CapabilityError` adds explicit allocator failure.
- `StateStoreError` adds `error.Conflict` for a compare-and-set revision
  mismatch. A conflict is an adapter/application outcome, not a core
  validation or methodology issue.

`contract_version` versions this Zig capability surface independently of the
engine, canonical schema, methodology state schema, and database schema.
Adapters must reject unsupported stored versions rather than reinterpret them.
Additive source-compatible changes may retain the contract version; a breaking
capability or semantic change increments it and requires adapter and host
migration guidance. Normal Zig semantic-version compatibility and the exact
Zig 0.16.x support policy also apply.

The reusable implementation in `adapters/persistence/testing.zig` is registered
only as the build-local `caudex_persistence_testing` module for repository
contract tests. It is not a public module and is excluded from the published
source-package paths. External adapters may implement the public capabilities
but must not depend on that test utility.

## SQLite adapter

Use the separate `caudex_sqlite` module in the
[staged consumer](#build-a-staged-consumer).

The package links the platform SQLite library. Its `Adapter` is opaque, and its
raw handle, prepared statements, SQL, tables, and migration bodies remain
private. File databases use `open(path, options)`; `create_if_missing` controls
creation and supported forward migrations run automatically.

Open lifecycle failures distinguish busy, corrupt, migration-failed,
unsupported-newer-schema, and general open errors. Metadata reports adapter
version, schema compatibility bounds, current schema, and memory/file kind.
The adapter also exposes typed `startWorkout` and `readWorkout` operations using
`caudex_tracking`; accepted workout state and its idempotency receipt are
committed atomically, and all returned owned values use the caller's allocator.
See the [SQLite adapter guide](../adapters/sqlite/README.md) for the complete
lifecycle and error contract.

## Zig version policy

Caudex v0.1 supports exactly Zig 0.16.x and declares 0.16.0 as its minimum.
Zig does not promise source compatibility across minor releases, so a future
Caudex release may move to a newer Zig minor version. Such a change is recorded
in the changelog and never made in a patch release.

CI builds isolated consumers from the staged packages. This verifies package completeness,
module import wiring, the supported compiler, and custom-methodology use without
workspace-relative source imports.
