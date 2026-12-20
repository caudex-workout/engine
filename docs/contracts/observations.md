# Optional body and readiness observations

Zig hosts call `history.observations.project` for one athlete and one as-of
instant. Pass the profile ID, the recovery policy, up to 256 reports including
revisions, one caller-owned decision slot per report and enough observation
slots for winning readiness signals. Results borrow the reports, strings and
output buffers. Reproject at every cutoff and before reusing storage. Empty
input yields no observations and null mass. Existing programs need no changes.

## Identity and time

Use a stable athlete-wide report ID across corrections and a distinct ID for
each independent report. Revision numbers are positive and unique per ID.
A correction must preserve the kind, readiness dimension and subject. The
highest revision both observed and applicable by the cutoff replaces all
earlier eligible revisions, even after it expires. Keep earlier revisions for
replay. Supply only records known at the historical cutoff if ingestion lag
matters. Timestamps use whole UTC seconds.

Applicability starts at `applies_from` (defaulting to observation time) and
includes its endpoint after `valid_for_seconds` positive seconds. Backdating
applicability cannot make a future measurement visible. Recovery also limits
age from observation time using its evidence window.

## Selection and effects

- Use `Report.fromContext` on resolved athlete context readiness, or
  `Report.fromCanonical` on canonical readiness, once per report. Supply a
  lifetime and set confidence if known. A subject ID denotes a host muscle
  ID. Omit it for systemic evidence. Preserve explicit profile, program and
  session restrictions through normal context resolution, regardless of score.
- Among active reports of one dimension and subject, or among bodyweights,
  prefer higher confidence, then newer observation, then athlete, host,
  device, imported and unknown provenance, then ascending ID bytes. Decisions
  and projected observations follow that order, with higher revisions first
  on ties. Equal normalized grams or equal fractions of the declared scale
  count once. Disagreement marks the winner as conflicting with low effective
  confidence and links each losing decision to the selected report.
- Bodyweight uses the capability conversion for g, kg or lb, rounded once
  to nearest gram, halves up. `totalGrams` returns nominal unloaded, added
  or assisted mass. Positive adjustments use the same conversion. Excess
  assistance is invalid. Missing mass stays null. This calculation leaves
  progression loads and exercise mechanics unchanged.
- Overall readiness, fatigue, sleep quality and soreness map to the existing
  recovery kinds. Multiply the reported fraction by four and round to nearest
  level, halves up. Zero is very low. Pass the projected observations once
  to `recovery.evaluate` at the same instant and policy. Unknown or low
  confidence sets `Observation.uncertain`, capping that subject's confidence
  at low. Existing direct observations default to false. Recovery factors
  link to the selected IDs. Use `adaptation.fromRecovery` for readiness gates
  without also entering these signals as training feedback.
- Body fat in basis points (0–10000) with a required method ID, sleep
  duration in seconds and pain remain inspectable without numerical effects.
  Hosts own ingestion and measurement methods. No observation creates or
  removes a restriction, diagnoses a condition or recommends treatment.
