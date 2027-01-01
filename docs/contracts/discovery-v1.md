# Methodology discovery protocol v1

Discovery v1 is generated from `caudex.discovery` and is shared by direct Zig,
the canonical C/WASM executor, and `@caudex-workout/engine`. It provides:

- `listMethodologies` and `describeMethodology`;
- `validateMethodologyConfig` and `validateMethodologyState`;
- `listCapabilities` for the operations compiled into the runtime.

Start with `listCapabilities`. The compatibility alias `listMethodologies`
returns the same full registry. Its top-level `supportedOperations` lists
executor tags, distinct from each descriptor's supported methodology actions.
The [offline index](operation-index.md) maps tags to schemas, runnable examples
and initialized npm methods. Nested adaptive tags belong under `adaptVolume`.
Use discovery to describe this build. Apply host authorization independently,
including when exposing operations to automation.

Descriptors contain stable IDs, display text, methodology/config/state
versions, UI-neutral field types, required flags, exact-decimal markers,
numeric bounds, unit dimensions, enum choices, deprecation flags, and schema
references. They intentionally contain no HTML, CSS, framework components, or
layout instructions.

Schema version 1 rejects unknown versions and unsupported methodology IDs
through distinct boundary statuses. A well-formed validation request returns a
`MethodologyValidationResult`; invalid configuration or state is structured
public issue data rather than a transport failure.

The JSON schema is
[`schemas/discovery/v1/discovery.schema.json`](../../schemas/discovery/v1/discovery.schema.json).
The npm declarations describe the wire values but do not duplicate descriptor
content; runtime metadata always comes from the Zig/WASM registry.

Use `progressionMethods` for the complete set of program-lane choices.
It includes [exercise policy](exercise-policy.md), which supports prescription
and evaluation through program operations. The `methodologies` list retains
the two standalone implementations. Description and validation accept IDs
from either list.

## Session ranking

`listCapabilities` and `listMethodologies` expose the same `rankingPolicies`
array. Each entry is a complete, serializable selection for the current
runtime. For example, the built-in preference ranker accepts
`{"id":"caudex.session-preference","version":1,"config":0}`. The positive
version must match exactly. The signed 32-bit configuration defaults to zero
in discovery, preserving local preference scores. Set it to one to neutralize
those scores for adaptive candidates. All other values are invalid. Only
compiled implementations are available.

Pass the entry as `composeSession` payload field `ranker`. Successful and
constrained responses echo an explicit selection in `metadata.ranker`.
Omission keeps the original preference scoring and response shape. A malformed
identity, unknown ID, unavailable version or unsupported configuration returns
`invalid.code` of `InvalidIdentity`, `UnknownRanker`, `UnavailableVersion` or
`InvalidConfiguration`, respectively. Malformed JSON or field types remain
boundary errors.

For `adaptVolume`, the equivalent field is `operation.compose.options.ranker`.
Use the adaptive protocol's ID representation, for example
`{"id":{"bytes":"caudex.session-preference"},"version":1,"config":0}`.
The resolved reference appears in `result.session.plan.planner.ranker`.
Neither protocol loads host code or falls back from an unavailable native ID.
