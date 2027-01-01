# `@caudex-workout/exercise-catalog`

Optional first-party textual exercise data for Caudex applications. The package
contains 873 deterministically ordered records generated from the pinned
free-exercise-db revision in `source-manifest.json`. It has no runtime
dependencies and the core engine does not depend on it.

```ts
import { search, project, version, fingerprint } from "@caudex-workout/exercise-catalog";

const [record] = search({ text: "incline dumbbell curl", limit: 1 });
const engineExercise = project(record);
```

Records retain source IDs, textual instructions, nullable taxonomy fields, and
per-record provenance. Images and upstream image paths/URLs are intentionally
excluded because their individual provenance was not sufficiently verified for
first-party redistribution. Exercise IDs do not depend on image choices, so a
separately licensed media package can be added later.

Representative records include a typed, versioned `knowledge` projection.
Use `projectKnowledge`, `projectCapabilities`,
`supportsProgressionCapability`, and `relationships` to consume it. Taxonomy
refs retain source values/IDs and expose Caudex-owned `normalizedId` values;
search and core projection use those normalized IDs.

## Search by setup and modality

```ts
const presses = search({
  modality: "strength",
  availableEquipmentIds: ["caudex.equipment:barbell", "caudex.equipment:flat-bench"],
}, records);
```

The optional second argument accepts a merged catalog. The `modality` filter
matches any declared modality and falls back to the source category. Use
`loadingMode` independently for the performance model. The `equipmentId` filter
alone finds references to an item. Combined with `availableEquipmentIds`,
it must belong to a complete available setup. Inventory searches exclude
unknown equipment. Each array in `knowledge.equipmentConfigurations` describes
one alternative and requires every item in that array.

Use `equipmentSatisfied(projection, availableSet, normalizeId?, requiredId?)`
to apply the same inventory test to validated projections. The optional
normalizer maps equipment IDs into the inventory namespace.
Supply `requiredId` in that namespace. Projection keeps primary credit once
when the source also lists the same muscle as secondary.

## Ranking a bounded candidate set

The browser picker keeps exact text matches first, then preferred exercises,
then other matches. Within each group it orders stable IDs by ascending UTF-8
bytes, without case folding or normalization. After filtering for available
equipment it sends the first 2,047 candidates to Zig and reserves one place
for the original exercise during substitution. Search and display can retain
their own order. A locale-sorted merge is unsuitable for choosing this prefix.

Inventory search needs evidence of a usable setup. Generic engine eligibility
allows exercises with no equipment constraints. A progression capability
matches only when its flag is explicitly true.

## Optional content

Keep a separate manifest for presentation. The host can use any stable exercise
ID, including its own variants. This example uses original MIT-licensed text.

```ts
import { resolveContent, validateContentManifest } from "@caudex-workout/exercise-catalog";

const text = new Map([["curl-cue@1", "Pause briefly at the top of the curl."]]);
const saved = JSON.stringify({
  schemaVersion: 1,
  resources: [{
    exerciseId: "host:seated-curl", kind: "cues", locale: "en",
    resourceId: "curl-cue", version: "1", source: "Caudex example",
    attribution: "Caudex contributors", license: "MIT",
  }],
});
const manifest: unknown = JSON.parse(saved);
validateContentManifest(manifest);
const cue = resolveContent(manifest, "host:seated-curl", "cues", "en-GB");
const copy = cue && text.get(`${cue.resourceId}@${cue.version}`);
```

Use `instructions`, `cues`, `video`, `image`, `muscle_diagram`, or `education`.
Resolution compares locale tags case-insensitively, drops one trailing subtag
at a time, then tries `und`. Missing content returns `undefined`. Fetching,
storage, caching, playback and rights checks belong to the host.

Both functions throw `TypeError` for an invalid manifest. Handle that error
separately from programming. Each exercise, kind and locale has at most one
mapping, and each resource ID has one version across the manifest. Version 1
accepts up to 256 references with exactly the fields shown above.
Exercise IDs retain all 1–200 UTF-8 bytes exactly, including whitespace.
Resource IDs and versions take 1–128 UTF-8 bytes and source, attribution and
license take 1–512 each. These five fields exclude ASCII controls, DEL and
surrounding ASCII spaces.
Locales take up to 35 ASCII bytes with 2–8 letters followed by zero or more
hyphen-separated subtags of 1–8 letters or digits.
