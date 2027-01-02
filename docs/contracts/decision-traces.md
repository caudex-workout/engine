# Programming decision traces

Pass `detail: "concise"` or `detail: "detailed"` alongside `version` and
`operation` in an [adaptive workflow request](../../schemas/adaptation/v1/adaptation.schema.json).
The C, WASM and npm `adaptVolume` envelopes use the same payload. Omit
`detail` to keep the existing response shape. The optional sibling `trace`
leaves `result` unchanged. Only the host accepts a proposal, persists a
decision or supplies localized labels.

In Zig, call `caudex.adaptive_workflow.explain(&arena, request)` for the
response. The existing `execute` returns only the result. Keep the request
and arena alive while traversing either output. The trace module also
accepts an existing Zig selector result via `trace.substitutes(&builder,
original_id, result)`. Call it before reusing the candidate buffers.
Use `try trace.Builder.init(arena.allocator(), true)` for detail and
`try builder.finish()` to obtain the graph. Substitute progression remains
independent. The input selector limits still apply.

## Follow a prescription

This example takes a valid compose payload and returns the first load for
a slot with its supporting decisions, nearest first. Use the concise view
for the first set. Detail includes every retained set, eligible competitors,
hard exclusions and readiness factors.

```js
function explainLoad(caudex, compose, slot, detail = "concise") {
  const { result, trace } = caudex.adaptVolume({
    version: 1, detail, operation: { compose },
  });
  if (!trace) return { result };
  const path = [];
  let i = trace.nodes.findIndex(n => n.slot_id === slot &&
    n.code === "prescription.metric" && n.reason === "load");
  while (i >= 0) {
    const node = trace.nodes[i];
    path.push({ node, evidence: trace.sources[node.source ?? -1] });
    i = node.parent ?? -1;
  }
  const alternatives = trace.nodes.filter(n => n.slot_id === slot &&
    ["planning.alternative", "planning.excluded"].includes(n.code));
  return { result, path, alternatives, truncated: trace.truncated };
}
```

## Version 1 semantics

- Each node's index is local to one response. A non-null `parent` points
  to an earlier node. Follow it for context or find children by matching
  that index. A parent expresses context, including evidence groups, and
  does not assert that one observation alone caused a decision. Join
  branches by muscle, slot, exercise and zero-based set index. A fixed
  bench can contribute to a chest target even when the planner had no
  discretion to replace it. Additional muscle links use `volume.contribution`.
- `source` indexes the deduplicated `(kind, id)` table. Resolve
  `explanation` against session explanations, including their rule IDs
  and evidence paths. Resolve `program` against the origin, `target`
  against the muscle target's source, and exercise, observation, workout
  and feedback IDs against the supplied snapshot or exposures. Feedback
  nodes carry the active revision. Missing evidence sets `unavailable`.
  A null link alone means no link applies.
- Stages distinguish observation, inference, proposal, host override and
  realized output. Realized session work is what fit the prescription.
  Completed work comes from observations. A host override appears only
  after resolution or as supplied effective state or athlete intent.
- Policy ID and version scope the codes. Progression uses config version
  plus method version. Amounts are exact decimal strings. One set equals
  1,000,000 set credits under full credit. Readiness uses millionths and
  carries qualitative confidence. Metric units come from the prescription.
- With [dose scoring](adaptive-volume.md#experimental-dose-scoring),
  `volume.dose_net` links the target to the realized credit. Its signed
  `before` and `after` values compare closest-credit and selected utility
  under `caudex.session.dose` v1. A `search_limit` reason indicates an
  incomplete comparison. Read `session.dose` for the inputs and costs.
- `volume.target` compares completed credit with the preferred minimum,
  then preferred maximum, then minimum if available. A hard cap alone
  supplies no goal. `volume.realized` compares requested and achieved
  session credit. `volume.realized_sets` compares original and retained
  slot sets. Both preserve the binding constraint, including `time_limit`.
  A scheduled or requested deload preserves the phase source.
- `planning.selection.fixed` and `planning.selection.optimized` link to
  `prescription.sets` and `prescription.metric`. Compare local score
  components in program, training, preference order. A lower score, tie
  break or global assignment trade-off is a soft loss. `planning.excluded`
  gives the first failed hard check inside the candidate universe.
  Optional omissions, infeasibility and search exhaustion remain separate.
- `observe` records readiness. `evaluate` and `resolve` retain the
  controller decision and reason, recovery confidence and evidence trend.
  Detail adds new exposures and active feedback. `volume.override`
  compares the proposal with the host's resolved choice. `compose` uses
  only effective accepted overlays. Operations without traced decisions
  can return an empty graph. Invalid requests may omit the graph.
- The graph retains at most 512 nodes and 128 sources, eight hard
  exclusions per slot and 16 factors per readiness subject. The planner's
  candidate limit bounds eligible alternatives. `truncated` signals lost
  detail, including a graph dropped to fit the existing 1 MiB response
  budget. Intentional concise filtering alone does not set this flag.
  An envelope that still cannot fit returns the usual output-limit error.
  Never reuse indices across requests or treat missing detail as evidence
  that an alternative was eligible.
