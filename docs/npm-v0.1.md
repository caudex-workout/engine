# Build a recommendation request with npm v0.1.0

For the v0.1.0 release, install the package into a Node.js 22 or newer
project:

```bash
npm install @caudex-workout/engine@0.1.0
```

TypeScript projects should opt into ESM and NodeNext resolution:

```json
// package.json
{ "type": "module" }
```

```json
// tsconfig.json
{
  "compilerOptions": {
    "target": "ES2022",
    "module": "NodeNext",
    "moduleResolution": "NodeNext",
    "strict": true,
    "outDir": "dist"
  }
}
```

Then create an engine, supply a complete request snapshot, and inspect the
result:

```ts
import {
  createCaudex,
  methodologies,
  type RecommendationRequest,
} from "@caudex-workout/engine";

// A minimal host-owned catalog is enough for the established engine contract.
// Add optional structured knowledge only when a feature needs an explicit fact.
const sampleCatalog = [{
  id: "incline-dumbbell-press",
  name: "Incline Dumbbell Press",
  equipmentIds: ["dumbbell", "adjustable-bench"],
  movementTags: ["horizontal-push"],
  muscleContributions: [
    { muscleId: "pectoralis-major", role: "primary" as const },
    { muscleId: "triceps", role: "secondary" as const },
  ],
}];

const caudex = await createCaudex();
const methodology = methodologies.doubleProgression({
  repRange: { min: 8, max: 12 },
  workingSets: 3,
  advancementCriteria: { minimumSuccessfulSets: 3, minimumRepetitions: 12 },
  initialLoad: { amount: "45", unit: "lb" },
  loadIncrement: { amount: "5", unit: "lb" },
  failurePolicy: { onPartial: "hold", onFailure: "regress", regressionAmount: { amount: "5", unit: "lb" } },
  rounding: { mode: "nearest", quantum: { amount: "2.5", unit: "lb" } },
});

const request: RecommendationRequest = {
  schemaVersion: 1,
  asOf: "2026-07-25T14:00:00Z",
  methodology,
  catalog: sampleCatalog,
  history: { workouts: [] },
  session: {
    availableMinutes: 35,
    availableEquipmentIds: ["dumbbell", "adjustable-bench"],
  },
};

const result = caudex.recommendSession(request);
if (!result.ok) {
  throw new Error(`Request rejected: ${JSON.stringify(result.issues)}`);
} else {
  const exercise = result.recommendation?.exercises[0];
  const explanation = result.explanations?.[0];
  console.log(exercise?.exerciseId);
  console.log(explanation?.code, explanation?.summary);
}

caudex.dispose();
```

This produces an `incline-dumbbell-press` recommendation and a structured
`exercise.selected.available_equipment` explanation.

Catalogs remain host-owned. The engine consumes a compact, replayable exercise
projection, while display content, source records, and other rich catalog data
remain in the host or optional catalog package. See the [exercise knowledge
guide](catalog/exercise-knowledge.md) before adding structured exercise
facts or curated relationships.

Use `@caudex-workout/engine/testing` for sample requests, canonical fixtures,
determinism checks and explanation assertions. For the newer application API
on `main`, see [quickstart and concepts](quickstart-and-concepts.md).
Run `zig build test-docs-quickstart` to check the
[development example](../examples/typescript-node/quickstart.ts) against
the package built from your checkout.
