// Older catalog projections included some primary muscles again as secondary.
// Repair the engine input only, retaining the journal's original snapshot.
export function capturedExercise(item) {
  if (!item.id.startsWith("free-exercise-db:") || !item.muscleContributions) return item;
  const seen = new Set();
  const muscleContributions = item.muscleContributions.filter(({ muscleId }) => {
    if (seen.has(muscleId)) return false;
    seen.add(muscleId);
    return true;
  });
  return muscleContributions.length === item.muscleContributions.length ? item : { ...item, muscleContributions };
}

// A fixed program can evaluate only the exercises it prescribed. A new
// membership (even for the same lift) is independent work. Keep it in the
// workout and in future history, without crediting another exercise's lane.
export function prescribedCompletion(completion, tracked) {
  const prescribed = new Map(tracked.prescription.map(e => [e.membershipId, e.exerciseId]));
  return {
    ...completion,
    exercises: completion.exercises.filter((exercise, index) => {
      const member = tracked.exercises[index];
      return member?.exerciseId === exercise.exerciseId && prescribed.get(member.id) === exercise.exerciseId;
    }),
  };
}

function incompatible(result) {
  return !result.ok && result.issues.some(issue => issue.code === "protocol.invalid_request");
}

// A valid workout may be incompatible with one progression method (e.g.
// several working loads). Ask the engine which lifts it can use, preserving
// every set of each lift together. Never change the journal or accepted state.
export function recommendWithHistory(call, request, names) {
  const initial = call("recommendProgram", request);
  const workouts = request.history?.workouts;
  if (!workouts?.length || !incompatible(initial)) return { result: initial };

  const included = new Set();
  const excluded = [];
  let usable = [];
  const recorded = new Set(workouts.flatMap(w => w.exercises.map(e => e.exerciseId)));
  for (const { exerciseId } of request.program.exercises) {
    if (!recorded.has(exerciseId) || included.has(exerciseId)) continue;
    included.add(exerciseId);
    const matching = workouts.map(workout => ({
      ...workout, exercises: workout.exercises.filter(e => included.has(e.exerciseId)),
    })).filter(workout => workout.exercises.length);
    const attempt = call("recommendProgram", { ...request, history: { workouts: matching } });
    if (incompatible(attempt)) {
      excluded.push(names[exerciseId] ?? exerciseId);
      included.delete(exerciseId);
    } else if (!attempt.ok) return { result: attempt };
    else usable = matching;
  }
  // Keep the final logged request aligned with the preview for laboratory replay.
  const result = call("recommendProgram", { ...request, history: { workouts: usable } });
  if (!result.ok) return { result: initial };
  const historyWarning = excluded.length
    ? excluded.join(", ") + " · Recent sets did not fit the progression method. Using accepted or starting targets for these lifts."
    : "Some unrelated history could not be included. Your saved workouts are unchanged.";
  return { result, historyWarning };
}
