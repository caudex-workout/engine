# Exercise content manifests v1

Under [ADR-0008](../adr/ADR-0008-exercise-knowledge-architecture.md), a host
joins an optional [manifest](../../schemas/exercise-content/v1/manifest.schema.json)
to its rich catalog by exact `Exercise.id`. Keep it separate from the compact
projection, knowledge evidence, enrichment fingerprints and workout exports.
The host can replace or discard it without revising a planning snapshot.
Existing catalog instructions remain available. No catalog update is required.

A manifest has `schemaVersion` 1 and zero to 256 `resources`. Each entry
identifies one presentation resource. A resource can represent a collection,
such as several images. All fields are required and extra fields are rejected.

| Field | Meaning |
| --- | --- |
| `exerciseId` | First-party or host ID, 1–200 UTF-8 bytes, compared verbatim |
| `resourceId` | Stable host lookup key, independent of location |
| `version` | Exact opaque revision of the resource |
| `kind` | `instructions`, `cues`, `video`, `image`, `muscle_diagram` or `education` |
| `locale` | 2–8 ASCII letters, optionally followed by hyphen-separated groups of 1–8 ASCII letters or digits, at most 35 bytes |
| `source` | Provider or origin |
| `attribution` | Credit to retain on export |
| `license` | License or host rights reference |

Resource IDs and versions take 1–128 UTF-8 bytes each. Source, attribution
and license take 1–512 each. These five fields exclude ASCII controls, DEL
and leading or trailing ASCII spaces. Use the catalog validator in addition
to structural schema checks for byte lengths and cross-entry constraints.

Pin one version per resource ID across the manifest. Give distinct translations
distinct resource IDs. Each exercise, kind and case-insensitive locale tuple
may occur once. Reject conflicts even for unrelated queries. Never select by
array order or guess the latest version. Split large catalogs into manifests
by exercise and select one manifest before lookup.

Lookup tries the exact locale, removes one trailing subtag at a time, then
tries `und` for host-selected fallback text or media. For example, `fr-CA`
tries `fr-CA`, `fr`, then `und`. There is no implicit fallback to another
exercise, kind or language. Hide a missing video or unavailable asset and
continue with the exercise. Hosts own fetching, storage, caching, rendering,
playback and rights checks. Treat metadata as untrusted input.

## Host example

The following original cues are covered by the repository MIT license.
The host keeps the text in a local table and exports only the manifest.

```ts
import { resolveContent, validateContentManifest } from "@caudex-workout/exercise-catalog";

const text = new Map([
  ["squat", "Pause at the bottom."],
  ["squat-fr", "Marquez une pause en bas."],
]);
const ids = ["free-exercise-db:Bodyweight_Squat", "host:tempo-squat"];
const saved = JSON.stringify({
  schemaVersion: 1,
  resources: ids.flatMap(exerciseId =>
    [["und", "squat"], ["fr", "squat-fr"]].map(([locale, resourceId]) => ({
      exerciseId, locale, resourceId, kind: "cues", version: "1",
      source: "Caudex example", attribution: "Caudex contributors", license: "MIT",
    }))),
});
const restored: unknown = JSON.parse(saved);
validateContentManifest(restored);
for (const id of ids) {
  const cue = resolveContent(restored, id, "cues", "fr-CA");
  if (cue?.version === "1") console.log(text.get(cue.resourceId));
}
```

The npm API validates decoded objects and throws `TypeError` on malformed
input. Bound raw input before parsing and require unique JSON member names.
Catch content failures separately from programming. A miss returns
`undefined` in npm or `null` in Zig.

In Zig, decode at most 2 MiB and keep the parsed value alive while using
borrowed references. Export into caller-owned storage. Both resolution
and export validate the complete manifest.

```zig
const content = @import("caudex_exercise_catalog").content;
const parsed = try content.decode(allocator, bytes);
defer parsed.deinit();
const cue = try parsed.value.resolve("host:tempo-squat", .cues, "fr-CA");
if (cue) |ref| try host.display(ref.resourceId, ref.version, ref.attribution);
const exported = try parsed.value.encode(output_buffer);
try host.saveManifest(exported);
```
