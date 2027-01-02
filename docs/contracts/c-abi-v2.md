# Caudex C ABI v2

C ABI v2 replaces v1's caller-visible allocation metadata with caller-owned
output.

The intentionally small C surface is asymmetric with the TypeScript package.
TypeScript can offer context objects and typed measurement helpers without ABI
cost; C remains a stable FFI/protocol boundary. Hosts exchange complete,
versioned canonical documents rather than depending on a growing family of
methodology- or workout-specific C structs and functions.

## Lifetime and synchronization

`caudex_runtime_create` creates an independent opaque runtime and
`caudex_runtime_destroy` destroys it. A runtime must outlive calls made with it.
Runtimes share no mutable state, but one runtime is not internally synchronized;
hosts must externally serialize calls using the same runtime. Different
runtimes may be used concurrently.

There is no result-disposal API. The host owns output memory before, during, and
after execution, so runtime destruction cannot invalidate a result. Destroying
the same runtime twice or using it after destruction is invalid host behavior.

## Execution and ownership

```c
caudex_status caudex_runtime_execute(
    caudex_runtime *runtime,
    const uint8_t *request_data,
    size_t request_len,
    uint8_t *output_data,
    size_t output_capacity,
    size_t *out_required);
```

The request is a canonical execution envelope:

```json
{"schemaVersion":1,"operation":"listCapabilities","payload":{"schemaVersion":1}}
```

For `recommend`, `evaluate`, `recommendProgram` and `evaluateProgram`, opt into
[structured diagnostics](operation-index.md#diagnose-a-rejected-request)
with the optional envelope field `diagnostics`. This additive v1 extension
preserves the default status contract. With diagnostics enabled, size and
read a domain rejection like any other result. Check `ok` and inspect
`issues` before using the payload. Malformed envelopes and resource failures
still return status codes. Omit the field when targeting an older runtime
that rejects unknown envelope fields.

The [offline index](operation-index.md), `schemas/` and `fixtures/operations/`
ship together in native archives. Use the index for the complete operation
list, including ranking, substitutions and both volume queries.

The operation discriminator is explicit. The current dispatcher routes
`recommend`, `evaluate`, `applyTrackingCommand`, and `applyTrackingBatch`
through this single entry point. `instantiateRecommendation`,
`instantiateTemplate`, and `completeForEvaluation` expose the pure workflow
bridge through the same executor. Further operation families extend this
registry rather than add methodology-specific C functions.
`listMethodologies`, `describeMethodology`, `validateMethodologyConfig`,
`validateMethodologyState`, and `listCapabilities` are now registry-backed
discovery operations. `exportPortable` and `validatePortableImport` execute the
[portable protocol](../persistence/portable-data.md#transfer-capacity).
`validateProgramDefinition`, `instantiateProgram`, `resolvePlannedSession`,
and `proposeProgramAdvancement` expose deterministic program planning. The
resolved intent contains the existing `ProgramPlan`, so it can be passed to
`recommendProgram` without another planning-specific recommendation entry
point.

For [declarative definitions](declarative-programs.md), validation returns
a normalized document and instantiation returns its pinned snapshot.
`prepareProgram` resolves that snapshot to an adaptive composition request
and a proposed completion transition.

The additive v1 [executor routes](operation-index.md) keep ABI v2 and the
existing sizing and ownership rules. For classic runs, validate the stored
definition, instance and state with `validateProgramSnapshot`. Pass the
current advancement request and pending proposal to `acceptProgramAdvancement`.
Use `resolveTrainingContext` to query the same resolver used by recommendations.
The v1 payload requires `schemaVersion: 1` and `profile`. Optional `program`,
`session` and `request` layers apply in that order. Supply `clearReadiness: true`
for an explicit clear. Empty readiness arrays inherit. The result has either a
resolved snapshot with source attribution or the first domain issue in
`issues`. Both use normal sizing and success statuses. See the
[operation index](operation-index.md) for the schemas and fixture.

For declarative and recipe runs use `programVisit` with `validate`, `propose`
or `accept`. A skip needs its own proposal. Commit the returned state only
against the revision used for acceptance. A malformed or mismatched snapshot
fails with an invalid request. No call writes host state.

`reviewPreferences` takes a [scoped history payload](preferences.md) and returns
evidence and optional proposal and rejection records. Selection and substitution
accept host-approved records in `context.preferenceReview`.

The [program library](program-library.md) uses the `program_library` operation inside `adaptVolume` v1.

The same adaptive v1 envelope supports [plateau review](plateaus.md).
Use `plateau_rows` for eligible set evidence and `plateau_review` for
read-only findings and ranked options. No additional ABI symbol is required.

Use [session scenarios](session-scenarios.md) through `adaptVolume` to compare up to eight independent changes.

Request [decision traces](decision-traces.md) with optional `detail` in the `adaptVolume` payload.

Use `check_bounds` inside `adaptVolume` v1 to inspect [programming bounds](programming-bounds.md).
With `compose.bounds`, a hard violation returns `result.bounds` without a
session. Inspect `result.session.bounds` for warnings on a valid prescription.

Adaptive `compose` supports [multiple goals](goals.md) with optional
`goal_intent` on success and a structured `goal_conflict` result.

`adaptVolume` takes an [adaptive-volume payload](../../schemas/adaptation/v1/adaptation.schema.json).
Use payload version 1 and select one operation per call. The `observe` operation
derives accounting and recovery, `prepare` joins exposure references to raw work,
`evaluate` returns a proposal, `resolve`
returns host-selected state, and `compose` realizes accepted intent. Supply
the complete input again on each call. The runtime keeps no acceptance history.
Domain failures appear in the result. Malformed payloads use the ABI status.

Call with null output and zero capacity. A request with an encodable result returns
`CAUDEX_STATUS_INSUFFICIENT_OUTPUT` and the exact required byte count. Allocate
that many bytes and call again. Exact capacity succeeds. Insufficient capacity
reports the size and writes no partial output.

`out_required` and `runtime` must be non-null. A null request is allowed only
with zero length; a null output is allowed only with zero capacity. Buffers are
length-delimited and need no NUL terminator. Malformed UTF-8/JSON returns
`CAUDEX_STATUS_INVALID_REQUEST`. The header defines three inclusive byte limits.

| Constant | UTF-8 bytes | Scope |
| --- | ---: | --- |
| `CAUDEX_MAX_EXECUTION_REQUEST_BYTES` | 4,195,328 | Entire incoming envelope, including whitespace |
| `CAUDEX_MAX_PAYLOAD_BYTES` | 4,194,304 | Re-encoded compact payload |
| `CAUDEX_MAX_RESULT_BYTES` | 1,048,576 | Entire encoded result |

Update status switches for `CAUDEX_STATUS_INPUT_LIMIT_REACHED` (8), formerly
`CAUDEX_STATUS_INVALID_REQUEST` for oversized envelopes or compact payloads.
Operation-specific validation and smaller decoder bounds still apply.
This additive ABI v2 change preserves signatures and earlier status numbers.
Both 8 and `CAUDEX_STATUS_OUTPUT_LIMIT_REACHED` (6) leave `out_required`
zero and output untouched. Only `CAUDEX_STATUS_INSUFFICIENT_OUTPUT` (7)
calls for a larger buffer.

## Migration from v1

- Change ABI checks from 1 to 2.
- Remove `caudex_buffer` and `caudex_buffer_free` usage.
- Query size, allocate host-owned bytes, execute again, then use the host
  allocator to release the result.
- Results no longer depend on runtime lifetime.
