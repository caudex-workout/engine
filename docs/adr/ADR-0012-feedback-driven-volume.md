# ADR-0012 — Adapt muscle-volume intent independently of session progression

- **Status** Accepted
- **Date** 2026-12-18
- **Extends** ADR-0007, ADR-0010 and ADR-0011

## Context

The released `program_planning` API resolves a scheduled occurrence to a
`ProgramPlan` that can be prescribed by `recommendProgram`. The newer
`programs.intent` and planning kernel can resolve adaptive exercise slots.
A muscle priority influences exercise choice, while a cap can disqualify a
choice. Neither declares which working sets the strategy permits changing.

## Decision

Keep the released lifecycle and its persisted cursor unchanged. Programs and
hosts retain the original targets and a separately accepted overlay per
instance and muscle. An occurrence supplies its origin, eligible slots and
lane state to the newer kernel. A host using a released fixed plan must
explicitly author flexible slots to opt in. No conversion guesses which
prescriptions are safe to edit.

`volume.calculate` owns fixed-point credits. `recovery.evaluate` owns
time-dependent readiness. `adaptation.project` interprets exposure-level facts
and corrected feedback independently of the strategy that later spends a
target. `adaptation.evaluate` applies a versioned, deterministic policy.
A consumer policy can reuse the projection, define its own versioned state and
acceptance rules, and pass its validated targets to the same composer.
Portable v1 dispatch is closed over the first-party policies. There is no
executable plugin or storage dependency.

Accept one muscle at a time. Decisions share no mutable global budget. A
rotation change requires separate host confirmation. Cross-muscle conflicts
are checked on **actual work**, including indirect contributions. The host
performs conditional writes against the current snapshot and state revision.
The engine recomputes the proposal on resolution. State carries source identity,
an exposure watermark, bounds, expiry, reversal history and the original target.
Approval changes neither workout completion nor exercise progression.

A strategy can explicitly budget one double-progression lane. Try at most
eight counts, rerunning selection, timing and exercise-local prescription for
each count. Reject invalid prospective impact and cap violations. Rank feasible
results by absolute distance from the requested session share, preferring the
smaller count on ties. A universal edit to generated sets would invalidate
top/backoff structure and the progression configuration used for evaluation.

## Consequences

Hosts can run controls and replay corrections without a database. They must
provide stable instance, workout, observation and sequence identities, declare
window membership and preserve the evidence behind an accepted decision.
A bounded search may leave a residual even when a different distribution
across several exercises could succeed. Fatigue can constrain today's work
without changing durable intent. Scheduling, phase transitions and longer-term
performance interpretation remain separate policy decisions.

See the [contract and examples](../contracts/adaptive-volume.md).
