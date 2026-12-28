# v0.2.0 browser stabilization

For the everyday tracker initiative, start with the
[dogfooding audit and remediation sequence](dogfooding.md#re-entry).
It tracks both workout feedback rounds and updates the sequencing of the
earlier stabilization handoff below.

**Status** — Manual tracking and exercise management implemented and tested locally.
Historical correction is the recommended next milestone. This is a working plan,
not a release or deployment record.

Caudex should let an athlete train offline without enrolling in a program, then
use the same performed work for review and optional programming. The PWA is a
reference consumer. Keep training decisions deterministic and reusable, expose
missing domain operations through supported interfaces, and leave storage,
identity generation, navigation and consent with the host.

1. Read the [capability matrix](capabilities.md) for the original findings,
   current behavior, sufficiency and ownership of each gap.
2. Read the [implementation notes](implementation.md) before touching history,
   catalog identities, progression, storage or backup compatibility.
3. Start with [roadmap item 1](roadmap.md#1-correct-a-completed-set). It gives
   a reproducible gap, source locations, prerequisites and acceptance tests.
   The [verification record](implementation.md#verification-record) identifies
   what was tested and what still needs qualification.

The comparison point is `9d0c403243b0762813e451b16025bfb9b1a50c3b`.
“Current” includes the subsequent working-tree changes described here. Check
`git status --short` and the actual checkout before planning. The new library,
equipment, templates and corresponding specs were untracked at handoff.
A checkout of the comparison commit alone lacks them. Verify deployment
separately using the build commit and engine version in the developer playground.

For athlete instructions see the [browser guide](../../../examples/browser/README.md).
For the distinction between a guided workflow and a callable lab operation see
[browser coverage](../../../examples/browser/coverage.md). This plan complements
the [npm ergonomics plan](../v0.2-library-ergonomics.md) and the
[tracking SDK plan](../programming-tracking-sdk.md).
