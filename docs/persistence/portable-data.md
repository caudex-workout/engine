# Portable data protocol v1

Caudex portable data is a versioned public document, independent of SQLite
tables and IndexedDB object stores. It can carry scoped catalog references or
embedded custom exercises, templates, active tracking snapshots, completed
canonical workouts, accepted session and program recommendations, methodology,
progression and program states, and workflow
recovery records. It deliberately excludes accounts, credentials, encryption
keys, and other host secrets.

Active snapshots carry the [tracking checkpoint](../contracts/tracking-v1.md#workout-time).
A completed record can carry the same `timing` object beside `workout`.
Its elapsed milliseconds must match the endpoints and active milliseconds
must lie between zero and elapsed time. Omit the object for unknown pause
history. This additive v1 field requires upgrading strict readers before
transfer. SQLite migration 015 and IndexedDB preserve the pair together.
The npm completion sink receives timing as its optional third argument.
Canonical evaluation inputs and their fingerprints remain unchanged.

Every document supplies `schemaVersion` and `exportedAt`. Records are sorted by
their stable scoped key, exact decimals remain strings, and each record kind is
limited to 10,000 entries. Canonical decoding additionally limits a document to
4 MiB, 32 nesting levels, 100,000 structural items, and 64 KiB strings.

Imports support `merge` and `replace`. Merge conflict policies are `reject`,
`keepExisting`, and `overwrite`; conflicts are structured `portable.conflict`
issues. `dryRun` defaults to true and performs validation and conflict discovery
without writes. Replace affects only scopes named by the document. Validation
checks versions, bounds, timestamps, exact decimals, units, stable ordering,
duplicate keys, active-workout consistency, and catalog references before an
adapter mutates durable state.

SQLite applies an import in one `BEGIN IMMEDIATE` transaction. IndexedDB uses
one readwrite transaction containing all reads, conflict checks, deletes, and
writes; it performs no unrelated awaits inside that transaction. Arbitrary
custom adapters cannot be assumed to share a transaction with either adapter.

The low-level npm API exposes `exportPortable(document)` for deterministic
canonical validation/encoding and `validatePortableImport(request)` for a
structured dry-run plan. Adapter APIs expose `exportPortable(query)` and
`importPortable(request)`. Zig uses `caudex_portable` and the optional
`PortableDataStore` persistence capability. C and WASM use the same
`exportPortable` and `validatePortableImport` message operations.

The deterministic fixture at `fixtures/portable/export-v1.json` is exercised by
direct Zig, C/WASM/npm, SQLite, and IndexedDB tests. The external catalog
reference is retained across adapter transfers rather than being converted into
an unverified embedded exercise.

## Transfer capacity

Count UTF-8 bytes, including JSON escaping. The 4 MiB decoder limit applies to
the full import request, including mode, conflict policy, dry run and document.
For export the document itself is the payload. The C, WASM and npm executor
allows 4 MiB of compact payload and 4 MiB plus 1 KiB for the entire incoming
envelope. Its 1 MiB result limit includes the outcome wrapper and any fields
added by canonical encoding. A small import plan can succeed even when
exporting the same records exceeds that limit.

Before replacing data, retain the original until a complete re-export is
verified or preflight the intended export and check the accepted outcome.
Use the [C sizing call](../contracts/c-abi-v2.md) or npm `exportPortable`.
npm publishes `portableTransferLimits` and throws `CaudexRuntimeError` for
hard input (8) and output (6) limits. Only status 7 permits a buffer retry.
Direct adapter transfers bypass the executor result buffer and retain their
own validation and transaction rules. Never split replace into multiple
imports. Each replace can delete the records written by the previous one.

## Recover an incomplete IndexedDB import

IndexedDB adapters through schema 6 could report success while dropping
`acceptedProgramRecommendations`, `progressionStates` and `programStates`.
Schema 7 stores these by host scope and respectively `id`, `stateId` and
`programId`. State revisions remain opaque strings. The portable v1 wire
format is unchanged.

Keep the original file or source database. Back up the current destination,
upgrade the adapter and preview the retained document with `mode: "merge"`,
`conflictPolicy: "reject"` and `dryRun: true`. Compare existing records with
the source before resolving conflicts. Use `keepExisting` to fill only missing
keys after verifying the existing values. Replace clears every represented
scope, including collections omitted from the file.

Apply with explicit `dryRun: false` and check the returned plan again. Another
writer may have committed since preview. Reopen and export each affected scope.
Compare counts, scoped keys and complete values with the expected merged data
before retiring either backup. A failed export is not verification. Without
a retained copy, previously dropped records cannot be reconstructed.
