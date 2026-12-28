# Caudex WebAssembly runtime v2

WebAssembly uses C ABI v2 semantics in linear memory. The single
`caudex_runtime_execute` function receives request pointer/length, output
pointer/capacity, and a pointer to a
32-bit required-size value. Callers make a sizing call followed by an
exact-capacity call.

It consumes the same versioned execution envelope and operation discriminators
as the native C boundary. There is no separate evaluation export.
This includes program-definition validation, instantiation, planned-session
resolution, proposal-only advancement, and `adaptVolume` operations.
The [preference review](preferences.md) operation is available as
`caudex.reviewPreferences` and `caudex.runtime.reviewPreferences`.
Pass accepted records to selection in `context.preferenceReview`.

The [declarative compiler](declarative-programs.md) uses
`validateProgramDefinition`, `instantiateProgram` and `prepareProgram`.
Pass the returned `compose` request to `adaptVolume`.

Use [program_library](program-library.md) through `adaptVolume` v1 for preset discovery and instantiation.

The same adaptive v1 envelope supports [plateau review](plateaus.md).
Use `plateau_rows` for eligible set evidence and `plateau_review` for
read-only findings and ranked options. No additional ABI symbol is required.

Use [session scenarios](session-scenarios.md) through `adaptVolume` to compare up to eight independent changes.

Request [decision traces](decision-traces.md) with optional `detail` in the `adaptVolume` payload.

The same operation envelope accepts `check_bounds` for [programming bounds](programming-bounds.md).
Pass the policy in `compose.bounds` to check the realized prescription.
Inspect `result.bounds` for a blocked plan and `result.session.bounds` for warnings.

Adaptive `compose` supports [multiple goals](goals.md) with optional
`goal_intent` on success and a structured `goal_conflict` result.

The npm methods `caudex.adaptVolume` and `caudex.runtime.adaptVolume` take an
`AdaptiveRequest` and return an `AdaptiveResponse` synchronously. Both use the
same [versioned payload](../../schemas/adaptation/v1/adaptation.schema.json)
as the C dispatcher. Host acceptance is explicit and the caller stores the state.

Request and result bytes are allocated with `caudex_wasm_alloc` and released
with `caudex_wasm_free`. There is no runtime-owned result or disposal export.
The npm facade handles this ownership automatically. A single allocation is
bounded to 4 MiB plus 1 KiB, matching the largest portable payload and its
execution envelope. Zero-length or larger requests return zero without
allocating.

One runtime requires external serialization. Independent runtimes share no
mutable state. Runtime destruction does not invalidate caller-owned results.
