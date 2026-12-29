// An empty upper role delegates exercise selection to the adaptive chest recipe.
export const chestMain = "bench";
const adaptiveDefaults = { [chestMain]: { method: "rpe", estimate: 135 } };
export const guided = {
  upper: { defaults: adaptiveDefaults, roles: { upper: [] }, deload: [chestMain] },
  split: { defaults: adaptiveDefaults, roles: { upper: [], lower: ["squat", "hinge"] }, deload: [chestMain, "squat"] },
  "full-body": { roles: { A: ["squat", "bench", "row"], B: ["hinge", "press", "row"] }, deload: ["squat", "bench", "row"] },
};

export function mainLifts(program) {
  if (program === "manual") return [];
  return [...new Set(Object.values(guided[program].roles).flatMap(ids => ids.length ? ids : [chestMain]))];
}

// Old journals used a scalar method and pound estimate for the chest lift.
// Keep their accepted state keys, even when switching between programs.
export function liftPolicy(config, id) {
  if (config.progressions?.[id]) return config.progressions[id];
  if (id === chestMain && config.estimate !== undefined && config.method !== "double") {
    return { method: "rpe", estimate: config.estimate };
  }
  return { method: "double" };
}

export function laneId(config, id, method = liftPolicy(config, id).method) {
  const original = id === chestMain ? "rpe" : "double";
  return method === original ? id : id + "-" + method;
}

export function validProgressions(config) {
  const policies = config.progressions;
  if (policies === undefined) return Number.isInteger(config.estimate) && config.estimate >= 10 &&
    config.estimate <= 1500 && ["rpe", "double"].includes(config.method ?? "rpe");
  if (config.method !== undefined || config.estimate !== undefined) return false;
  const ids = mainLifts(config.program);
  return policies && typeof policies === "object" && !Array.isArray(policies) &&
    Object.keys(policies).length === ids.length && ids.every(id => {
      const policy = policies[id];
      if (policy?.method === "double") return policy.estimate === undefined;
      return policy?.method === "rpe" && Number.isFinite(policy.estimate) &&
        policy.estimate >= 10 && policy.estimate <= 1500 && +policy.estimate.toFixed(4) === policy.estimate;
    });
}

export function liftMethod(config, id, methods, count) {
  const policy = liftPolicy(config, id);
  if (policy.method === "double") {
    const method = methods["double-progression"]();
    method.config.workingSets = count;
    method.config.advancementCriteria.minimumSuccessfulSets = count;
    return method;
  }
  const method = methods["rpe-top-set-backoff"]();
  method.config.initialEstimatedOneRepMax.amount = String(policy.estimate);
  method.config.backoff.setCount = count - 1;
  return method;
}
