# SQLite persistence adapter

The Zig module [`../sqlite.zig`](../sqlite.zig) implements the optional Caudex
persistence capabilities over a host-supplied SQLite database path. It links
the platform SQLite library; neither the Caudex core nor the core npm package
links SQLite.

The module is published from the Zig source package as `caudex_sqlite`.
Consumers obtain it with `dependency.module("caudex_sqlite")` and import it as
`@import("caudex_sqlite")`. Its `Adapter` is opaque: raw SQLite handles,
statements, SQL, tables, and migration bodies are not public API.

Use `open(path, options)` for file databases or `openInMemory(options)` for an
isolated in-memory database. Opening creates a missing file by default and runs
supported forward migrations. Set `create_if_missing = false` to require an
existing file. `metadata()` reports adapter version, current/minimum/latest
schema versions, compatibility, and whether the database is in memory or
file-backed. `close()` ends the connection.

Lifecycle errors are intentionally distinct:

- `error.Busy`: lock contention exceeded `busy_timeout_ms`
- `error.Corrupt`: corrupt content or a non-SQLite file
- `error.MigrationFailed`: a supported migration could not complete
- `error.UnsupportedSchema`: the database uses a newer schema
- `error.OpenFailed`: another open/create failure

## Schema and migrations

Migration files are packaged so the public module can embed them, but remain
adapter-private resources rather than importable modules or schema contracts.
The adapter records applied versions in
`schema_migrations`. Released migrations are immutable and future changes add a
higher-numbered file; migrations run forward inside an immediate transaction.
The physical tables are not canonical Caudex schemas.
Clients must not read or mutate them directly; supported integration occurs
through the adapter's eventual public host-facing API.

Canonical exercises, workouts, and methodology state are stored as JSON
payloads alongside narrow relational keys used for deterministic retrieval.

Schema version 2 adds the minimal public tracking vertical slice. The opaque
adapter exposes:

```zig
const result = try database.startWorkout(allocator, command);
const loaded = try database.readWorkout(allocator, query);
```

The allocator owns strings and issue slices returned by these operations.
Starting a workout loads any prior receipt or conflicting workout, invokes the
deterministic `caudex_tracking` decision, and stores the accepted workout plus
its command receipt in one `BEGIN IMMEDIATE` transaction. An identical command
ID and payload returns the stored result as `replayed`. Reusing the ID with a
different payload returns `tracking.command_payload_conflict`. Rejected
commands store neither a workout nor a receipt.

Schema version 3 adds atomic exercise membership ordering. `addExercise`,
`removeExercise`, and `reorderExercise` accept semantic anchors (`beginning`,
`end`, `before`, or `after`); the physical ordinal is private. Catalog entries
omitted by a later `replaceCatalog` call remain archived so adding an archived
exercise can be distinguished from adding an ID that never existed. Catalog
loads return active entries only.

Schema version 4 adds atomic set lifecycle persistence. `addSet`, `completeSet`,
`skipSet`, `reopenSet`, `removeSet`, and `reorderSet` share the deterministic
tracking rules. Targets and actuals retain exact decimal measurements and
explicit units. Accepted set commands store idempotency receipts in the same
transaction; payload reuse conflicts and rejected transitions do not mutate
the workout.

For a single user action that may need a new working set, call
`replayQuickLog(allocator, intent)` before selecting the workout or generating
defaults. Keep the scoped command ID, optional selectors, optional timestamp
and ordered metrics in `QuickLogIntent`. On a miss, supply the selected workout
and membership, expected revision, set ID, fresh internal add command ID and
timestamp in `QuickLogResolution` to `quickLog(allocator, intent, resolution)`.
Use a request arena for results and temporary storage.

The adapter checks again under the writer lock, applies tracking decisions
and commits the final workout and receipts together. Each success stores a
versioned snapshot in the existing set receipt table. Storage grows with the
sum of logged workout snapshots. Receipts over 64 MiB fail with
`error.InvalidData` and roll back. Replay returns the first snapshot without
restoring it. Ordinary set receipts cannot establish original quick-log intent
and conflict on reuse. No schema migration is required. Portable v1 does not
transfer quick-log receipts.

`completeWorkout` and `cancelWorkout` persist terminal decisions. Only completed
workouts are returned by `listHistory` and `lastPerformance`. A `correctSet`
command replaces the recorded performance, including any side or segment
details, while keeping the set's group and duplication lineage.

Schema version 11 adds the compositional programming portable records. Accepted
program recommendations retain their complete canonical provenance, while
program state and per-lane progression state are stored in distinct tables and
keep their opaque revisions. Portable merge conflict, keep-existing, overwrite,
replace, export, and re-import behavior applies to all three record kinds.

Schema version 12 adds host-scoped athlete profiles. `athleteProfileStore()`
loads or atomically compare-and-sets a canonical `AthleteProfile` by the
opaque `(host_scope_key, athlete_profile_id)` pair. This is deliberately not
an account or authentication facility. The adapter assigns an increasing
programming revision on each accepted write; `expected_revision = null`
creates only an absent record. It stores canonical profile JSON with its
revision, a SHA-256 integrity fingerprint, and adapter write timestamp.
Profile state remains optional: hosts may always pass a direct profile snapshot
to the deterministic engine instead of using this store.

Schema version 13 adds first-class program planning persistence.
`programDefinitionStore()` creates immutable, versioned definitions;
`programInstanceStore()` atomically compare-and-sets each instance together
with its planning-state revision; and `programOccurrenceStore()` appends
immutable occurrence transitions. Their scoped identity keys, complete
canonical JSON, definition fingerprints, and revision columns are verified
when rows are loaded. Portable export and import preserve all three record
kinds in definition-instance-occurrence dependency order, including custom
definitions and active planning state.

Schema version 14 adds optional workout, membership, and set metadata. Existing
rows have no annotations, substitution or duplication lineage, group, or effort
details until written. `pauseWorkout`, `resumeWorkout`, `abandonWorkout`,
`swapExercise`, `duplicateSet`, `reviseSet`, and `annotate` use the same revision
checks and atomic receipt writes as other tracking operations. The original
prescription and provenance remain available alongside current targets and
actuals after each edit and after reopening the database.

Paused workouts remain selectable and travel with active workouts through
portable export and import. Abandoned workouts remain readable by ID and are
excluded from active selection and completed history. A retry of a start
command returns its original receipt without restoring that earlier state.
Other workout mutations replay the current persisted workout without applying
the edit again. A command ID belongs to one operation within its host and
athlete scope. Portable v1 transfers start receipts only. After a transfer,
the expected revision still protects the imported state against stale edits.

Schema version 15 preserves the optional elapsed and active millisecond totals
with every tracking revision. Existing rows and start receipts retain unknown
timing. Replaying a timed start returns its original zero checkpoint even after
a pause or completion. Active and paused portable snapshots carry the checkpoint
unchanged. Completed tracking records expose both totals through `readWorkout`
and `listHistory`.

## SQL and concurrency

All production SQL is prepared with `sqlite3_prepare_v2`. Host values are bound
with `sqlite3_bind_*`; no host value is interpolated into SQL. Bound text stays
alive through the synchronous `sqlite3_step` call and uses SQLite's static
lifetime mode.

`busy_timeout_ms` defaults to 250 milliseconds. Open-time `SQLITE_BUSY` and
`SQLITE_LOCKED` become `error.Busy`. Persistence capability calls preserve the
database-independent contract and return `error.Unavailable`, allowing hosts
to retry explicitly.
Methodology-state compare-and-set uses `BEGIN IMMEDIATE`, verifies the expected
opaque revision, writes the next revision, and commits atomically. A mismatch
rolls back and returns `error.Conflict`.

Use `:memory:` for isolated tests or a filesystem path for durable storage.
The host owns backup, file permissions, encryption, WAL policy, and connection
lifecycle.
