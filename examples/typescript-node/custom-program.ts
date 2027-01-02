import { createCaudex, type AdaptiveCanonicalProgramDefinitionDocument } from "@caudex-workout/engine";
import document from "./upper-lower.json" with { type: "json" };

const engine = await createCaudex();
try {
  // Treat imported JSON as untrusted until the compiler accepts it.
  const validation = engine.validateProgramDefinition({
    definition: document as AdaptiveCanonicalProgramDefinitionDocument,
  });
  if (!validation.valid || !validation.normalizedDefinition) {
    throw new Error(JSON.stringify(validation.issues));
  }
  let saved = engine.instantiateProgram({
    definition: validation.normalizedDefinition,
    instanceId: "four-day-run", athleteId: "demo", lifecycle: "active", configuration: {},
  });

  // Reuse the library's barbell exercise facts. Only the custom document
  // supplies this run's schedule, lifts, targets and progression lanes.
  const equipment = ["barbell", "plates", "rack", "bench"].map(bytes => ({ bytes }));
  const { result } = engine.adaptVolume({ version: 1, operation: { program_library: { instantiate: {
    selection: { id: "full_body_2", version: 1, equipment: "barbell" },
    instance_id: { bytes: "catalog-sample" }, athlete_id: { bytes: "demo" },
    available_equipment_ids: equipment,
  } } } });
  if (!("program_library" in result) || !("saved" in result.program_library)) {
    throw new Error(JSON.stringify(result));
  }
  const { catalog } = result.program_library.saved;
  const rotation = [];
  for (const date of ["2026-01-05", "2026-01-06", "2026-01-08", "2026-01-09"]) {
    const { compose, on_completion } = engine.prepareProgram({
      saved, catalogId: "caudex.barbell", catalogVersion: 1,
      snapshot: { catalog, as_of: { bytes: date + "T12:00:00Z" } },
      constraints: { available_equipment_ids: equipment },
    });
    const planned = engine.adaptVolume({ version: 1, operation: { compose } }).result;
    if (!("session" in planned)) throw new Error(JSON.stringify(planned));
    rotation.push({
      role: planned.session.plan.origin.role_id.bytes,
      exercises: planned.session.prescription.exercises.map(ex => ex.exerciseId),
    });

    // Simulate completion. A real host checks the occurrence and revision
    // when atomically saving the recorded workout and accepted cursor.
    if (on_completion.occurrence_id.bytes !== planned.session.plan.origin.occurrence_id.bytes) {
      throw new Error("Stale completion");
    }
    const { state } = engine.programVisit({ schemaVersion: 1, source: { authored: saved },
      action: "accept", disposition: "completed", proposal: on_completion });
    saved = { ...saved, state };
  }
  console.log(JSON.stringify(rotation));
} finally {
  engine.dispose();
}
