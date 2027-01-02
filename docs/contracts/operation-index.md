# Caudex offline operation index

Use the [execution envelope](../../schemas/operations/v1/execution-request.schema.json)
with C ABI 2 or raw WASM for every row. Send the example file as UTF-8 JSON.
In npm, initialize once with `await createCaudex()` from the package root,
then pass the payload to the named method. Discovery list calls take no argument,
description takes an ID, and validation methods supply the schema version.
`describeMethodology` unwraps the returned descriptor. A raw-only operation
has no matching initialized npm method. Discovery describes compiled support.
Hosts still authorize every action and decide which results to persist.

Each operation name links to an executable request. Schema links identify
payload and result definitions. Sample links show concrete JSON where no
standalone schema exists. They illustrate one outcome, not every alternative.
Resolve schema IDs by mapping `https://caudex.dev/schemas/` to the installed
`schemas/` tree and retain JSON Pointer fragments. No download is needed.

## Diagnose a rejected request

On the four recommendation and evaluation routes, set `"diagnostics": true`
beside `operation` in the execution envelope to receive structured programming
issues. Omit the flag for legacy ABI status handling. The initialized npm
methods request diagnostics automatically. Try the [mixed working loads
example](../../fixtures/operations/incompatible-history-v1.json). Check
`ok` before using the recommendation. The first issue identifies the rejected
workout and exercise in `parameters`. An ABI failure has no result body.

Use exact decimal strings for canonical measurements. Adaptive decimals carry
a signed integer mantissa and scale 0–18. Keep every npm input and output
number within −9007199254740991 through 9007199254740991 and respect narrower
field limits.

## Choose a route

Use `listCapabilities` for the registry. `listMethodologies` is its alias.
Use top-level npm methods for complete snapshots, `createProgram` for repeated
calls with stable host context and `workflows` for host-assisted workout
start and reload. The initialized `runtime` offers direct aliases on the same
instance. The package subpath `/runtime` only exports types.

Use `recommend` and `evaluate` for standalone methodology calls. A fixed
session with multiple progression lanes uses `recommendProgram` and
`evaluateProgram`. For classic planning, pass the instance and state from
`instantiateProgram` to `resolvePlannedSession`, then pass the intent and
disposition to `proposeProgramAdvancement`. Use `validateProgramSnapshot` for a
read-only restore check, including a finished run. For `acceptProgramAdvancement`,
supply the original advancement inputs with the current stored state and the
pending proposal. Persist the returned state only if that revision is still
current. An invalid cursor, stale revision or altered successor fails the
request. The synchronous structural npm
helpers are separate local contracts. For declarative programs pass the saved
snapshot to `prepareProgram` and its compose request to `adaptVolume`.
The instantiation result depends on the strategy. See the
[classic result schema](../../schemas/adaptation/v1/adaptation.schema.json#/$defs/AdaptiveCanonicalProgramInstantiationResult)
and the declarative result linked below. For either a recipe or a declarative
snapshot, use `programVisit`
to validate, propose a skip or verify a saved successor.

## Versions, limits and errors

Use envelope `schemaVersion: 1`. Payloads use `schemaVersion: 1` (some default
to 1), except `adaptVolume` and `reviewPreferences`, which use `version: 1`.
The canonical v0 directory also uses wire version 1. Templates, tracking
snapshots, portable documents and program definitions have their own v1
contracts. Preserve opaque definition versions and fingerprints. Read
configuration and state versions separately from the selected descriptor.
A result can be an unwrapped value or tagged outcome without a version field.

Allow at most 4,195,328 bytes per envelope, 4 MiB per compact portable payload,
1 MiB per ordinary payload and 1 MiB per result. Include wrappers. Individual
limits in linked schemas still apply. Workflows allow 128 exercises and 256
sets. Selection accepts up to 2,048 catalog entries. Keep portable originals
until verified. Never split replace. ABI status 7 reports required capacity.
Retry only that status with a larger buffer. Status 8 rejects excess executor
input, 6 rejects excess output, 3 covers malformed data and narrower decoder
limits, 4 unsupported versions and 5 unsupported methodologies. Check domain
issues and outcome tags even on status 0. npm may return an invalid programming
result or throw a runtime error. No transport success implies host acceptance.

## Executor

| Operation and example | Payload | Result | Initialized npm method |
| --- | --- | --- | --- |
| [`recommend`](../../fixtures/operations/recommendation-v1.json) | [schema](../../schemas/v0/recommendation-request.schema.json) | [schema](../../schemas/v0/recommendation-result.schema.json) | recommendSession |
| [`evaluate`](../../fixtures/operations/evaluate-v1.json) | [schema](../../schemas/v0/evaluation-request.schema.json) | [schema](../../schemas/v0/evaluation-result.schema.json) | evaluatePerformance |
| [`recommendProgram`](../../fixtures/operations/recommend-program-v1.json) | [schema](../../schemas/programming/v1/program-recommendation-request.schema.json) | [schema](../../schemas/programming/v1/program-recommendation-result.schema.json) | recommendProgram |
| [`evaluateProgram`](../../fixtures/operations/evaluate-program-v1.json) | [schema](../../schemas/programming/v1/program-evaluation-request.schema.json) | [schema](../../schemas/programming/v1/program-evaluation-result.schema.json) | evaluateProgram |
| [`rankExercises`](../../fixtures/operations/rank-exercises-v1.json) | [schema](../../schemas/selection/v1/exercise-selection-request.schema.json) | [schema](../../schemas/selection/v1/exercise-selection-result.schema.json) | rankExercises |
| [`findSubstitutes`](../../fixtures/operations/find-substitutes-v1.json) | [schema](../../schemas/selection/v1/exercise-substitution-request.schema.json) | [schema](../../schemas/selection/v1/exercise-selection-result.schema.json) | findSubstitutes |
| [`validateProgramDefinition`](../../fixtures/operations/validate-program-definition-v1.json) | [schema](../../schemas/adaptation/v1/adaptation.schema.json#/$defs/AdaptiveCanonicalProgramDefinitionValidationRequest) | [schema](../../schemas/adaptation/v1/adaptation.schema.json#/$defs/AdaptiveCanonicalProgramDefinitionValidationResult) | validateProgramDefinition |
| [`instantiateProgram`](../../fixtures/operations/instantiate-program-v1.json) | [schema](../../schemas/adaptation/v1/adaptation.schema.json#/$defs/AdaptiveCanonicalProgramInstantiationRequest) | [schema](../../schemas/adaptation/v1/adaptation.schema.json#/$defs/AdaptiveProgramsCompilerSaved) | instantiateProgram (declarative), instantiateClassicProgram (classic) |
| [`prepareProgram`](../../fixtures/operations/prepare-program-v1.json) | [schema](../../schemas/adaptation/v1/adaptation.schema.json#/$defs/AdaptiveProgramsCompilerPrepare) | [schema](../../schemas/adaptation/v1/adaptation.schema.json#/$defs/AdaptiveProgramsCompilerPrepared) | prepareProgram |
| [`resolvePlannedSession`](../../fixtures/operations/resolve-planned-session-v1.json) | [sample](../../fixtures/operations/resolve-planned-session-v1.json) | [sample](../../fixtures/operations/resolve-planned-session-result-v1.json) | resolvePlannedSession |
| [`proposeProgramAdvancement`](../../fixtures/operations/propose-program-advancement-v1.json) | [sample](../../fixtures/operations/propose-program-advancement-v1.json) | [sample](../../fixtures/operations/propose-program-advancement-result-v1.json) | proposeProgramAdvancement |
| [`resolveTrainingContext`](../../fixtures/operations/resolve-training-context-v1.json) | [schema](../../schemas/adaptation/v1/adaptation.schema.json#/$defs/AdaptiveCanonicalContextResolutionRequest) | [schema](../../schemas/adaptation/v1/adaptation.schema.json#/$defs/AdaptiveCanonicalContextResolutionResult) | resolveTrainingContext |
| [`validateProgramSnapshot`](../../fixtures/operations/validate-program-snapshot-v1.json) | [schema](../../schemas/adaptation/v1/adaptation.schema.json#/$defs/AdaptiveCanonicalProgramSnapshotRequest) | [schema](../../schemas/adaptation/v1/adaptation.schema.json#/$defs/AdaptiveCanonicalProgramSnapshotResult) | validateProgramSnapshot |
| [`acceptProgramAdvancement`](../../fixtures/operations/accept-program-advancement-v1.json) | [schema](../../schemas/adaptation/v1/adaptation.schema.json#/$defs/AdaptiveCanonicalProgramAcceptanceRequest) | [schema](../../schemas/adaptation/v1/adaptation.schema.json#/$defs/AdaptiveCanonicalProgramPlanningState) | acceptProgramAdvancement |
| [`programVisit`](../../fixtures/operations/program-visit-v1.json) | [schema](../../schemas/adaptation/v1/adaptation.schema.json#/$defs/AdaptiveProgramsVisitRequest) | [schema](../../schemas/adaptation/v1/adaptation.schema.json#/$defs/AdaptiveProgramsVisitResponse) | programVisit |
| [`composeSession`](../../fixtures/operations/compose-session-v1.json) | [sample](../../fixtures/operations/compose-session-v1.json) | [sample](../../fixtures/operations/compose-session-result-v1.json) | composeSession |
| [`calculateVolume`](../../fixtures/operations/calculate-volume-v1.json) | [sample](../../fixtures/operations/calculate-volume-v1.json) | [sample](../../fixtures/operations/calculate-volume-result-v1.json) | calculateVolume |
| [`estimateVolume`](../../fixtures/operations/estimate-volume-v1.json) | [sample](../../fixtures/operations/estimate-volume-v1.json) | [sample](../../fixtures/operations/estimate-volume-result-v1.json) | estimateVolume |
| [`adaptVolume`](../../fixtures/operations/adapt-compose-v1.json) | [schema](../../schemas/adaptation/v1/adaptation.schema.json#/$defs/AdaptiveRequest) | [schema](../../schemas/adaptation/v1/adaptation.schema.json#/$defs/AdaptiveResponse) | adaptVolume |
| [`reviewPreferences`](../../fixtures/operations/review-preferences-v1.json) | [schema](../../schemas/preferences/v1/preferences.schema.json#/$defs/PreferenceReviewRequest) | [schema](../../schemas/preferences/v1/preferences.schema.json#/$defs/PreferenceReviewResult) | reviewPreferences |
| [`applyTrackingCommand`](../../fixtures/operations/tracking-command-v1.json) | [schema](../../schemas/tracking/v1/command-request.schema.json) | [schema](../../schemas/tracking/v1/command-result.schema.json) | applyTrackingCommand |
| [`applyTrackingBatch`](../../fixtures/operations/tracking-batch-v1.json) | [schema](../../schemas/tracking/v1/atomic-batch-request.schema.json) | [schema](../../schemas/tracking/v1/atomic-batch-result.schema.json) | applyTrackingBatch |
| [`instantiateRecommendation`](../../fixtures/operations/instantiate-recommendation-v1.json) | [schema](../../schemas/workflows/v1/workflow.schema.json#/$defs/recommendationInstantiation) | [sample](../../fixtures/operations/instantiate-recommendation-result-v1.json) | instantiateRecommendation |
| [`instantiateTemplate`](../../fixtures/operations/template-instantiation-v1.json) | [schema](../../schemas/workflows/v1/workflow.schema.json#/$defs/templateInstantiation) | [sample](../../fixtures/operations/template-instantiation-result-v1.json) | instantiateTemplate |
| [`completeForEvaluation`](../../fixtures/operations/complete-for-evaluation-v1.json) | [schema](../../schemas/workflows/v1/workflow.schema.json#/$defs/completion) | [sample](../../fixtures/operations/complete-for-evaluation-result-v1.json) | completeForEvaluation |
| [`listMethodologies`](../../fixtures/operations/discovery-list-v1.json) | [sample](../../fixtures/operations/discovery-list-v1.json) | [schema](../../schemas/discovery/v1/discovery.schema.json#/$defs/registry) | listMethodologies |
| [`describeMethodology`](../../fixtures/operations/describe-methodology-v1.json) | [sample](../../fixtures/operations/describe-methodology-v1.json) | [schema](../../schemas/discovery/v1/discovery.schema.json#/$defs/description) | describeMethodology |
| [`validateMethodologyConfig`](../../fixtures/operations/discovery-validate-invalid-v1.json) | [sample](../../fixtures/operations/discovery-validate-invalid-v1.json) | [schema](../../schemas/discovery/v1/discovery.schema.json#/$defs/validationResult) | validateMethodologyConfiguration |
| [`validateMethodologyState`](../../fixtures/operations/validate-methodology-state-v1.json) | [sample](../../fixtures/operations/validate-methodology-state-v1.json) | [schema](../../schemas/discovery/v1/discovery.schema.json#/$defs/validationResult) | validateMethodologyState |
| [`listCapabilities`](../../fixtures/operations/list-capabilities-v1.json) | [sample](../../fixtures/operations/list-capabilities-v1.json) | [schema](../../schemas/discovery/v1/discovery.schema.json#/$defs/registry) | listCapabilities |
| [`exportPortable`](../../fixtures/operations/portable-export-v1.json) | [schema](../../schemas/portable/v1/portable.schema.json#/$defs/document) | [schema](../../schemas/portable/v1/portable.schema.json#/$defs/exportResult) | exportPortable |
| [`validatePortableImport`](../../fixtures/operations/portable-import-v1.json) | [schema](../../schemas/portable/v1/portable.schema.json#/$defs/importRequest) | [schema](../../schemas/portable/v1/portable.schema.json#/$defs/importPlan) | validatePortableImport |

## Adaptive operations

Inside `adaptVolume`, set exactly one key in `payload.operation`. The
[request union](../../schemas/adaptation/v1/adaptation.schema.json#/$defs/AdaptiveRequestOperation)
and [response](../../schemas/adaptation/v1/adaptation.schema.json#/$defs/AdaptiveResponse)
use version 1. Comparison also requires inner version 1 and allows eight
scenarios. Library commands nest under `program_library`. Use the pinned
library version from the selected entry. These tags are separate from
`supportedOperations`.

- [`check_bounds`](../../fixtures/operations/adapt-check-bounds-v1.json)
- [`compare`](../../fixtures/operations/adapt-compare-v1.json)
- [`compose`](../../fixtures/operations/adapt-compose-v1.json)
- [`estimate`](../../fixtures/operations/adapt-estimate-v1.json)
- [`evaluate`](../../fixtures/operations/adapt-evaluate-v1.json)
- [`observe`](../../fixtures/operations/adapt-observe-v1.json)
- [`plan_loads`](../../fixtures/operations/adapt-plan-loads-v1.json) · [sample](../../fixtures/operations/adapt-plan-loads-result-v1.json)
- [`plateau_review`](../../fixtures/operations/adapt-plateau-review-v1.json)
- [`plateau_rows`](../../fixtures/operations/adapt-plateau-rows-v1.json)
- [`prepare`](../../fixtures/operations/adapt-prepare-v1.json)
- [`program_library`](../../fixtures/operations/adapt-program-library-v1.json)
- [`resolve`](../../fixtures/operations/adapt-resolve-v1.json)
