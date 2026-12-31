// An empty upper role delegates exercise selection to the adaptive chest recipe.
export const chestMain = "bench";
export const guidedNames = { upper: "Adaptive chest", split: "Upper / lower", "full-body": "Full body A / B" };
export const methodNames = { double: "Double progression", rpe: "RPE top set & backoffs" };
export const guided = {
  upper: { roles: { upper: [] }, deload: [chestMain] },
  split: { roles: { upper: [], lower: ["squat", "hinge"] }, deload: [chestMain, "squat"] },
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

// Materialize the active map for existing planning and replay consumers.
// Old maps have no inheritance markers, so retain even default-valued entries.
export function programPreference(config, key) {
  if (config.guidedPolicies?.[key]) return structuredClone(config.guidedPolicies[key]);
  const preference = { method: key === "upper" ? "rpe" : "double", overrides: {},
    estimates: key === "upper" ? { [chestMain]: 135 } : {} };
  if (config.program === key && !config.guidedPolicies) {
    for (const id of mainLifts(key)) {
      if (!config.progressions?.[id] && !(id === chestMain && config.estimate !== undefined)) continue;
      const policy = liftPolicy(config, id);
      preference.overrides[id] = policy.method;
      if (policy.method === "rpe") preference.estimates[id] = policy.estimate;
    }
  }
  return preference;
}

function resolvePreference(key, preference) {
  return Object.fromEntries(mainLifts(key).map(id => {
    const method = preference.overrides[id] ?? preference.method;
    return [id, method === "double" ? { method } : { method, estimate: preference.estimates[id] }];
  }));
}

export function policyConfig(config, key, preference, active = key) {
  const guidedPolicies = { ...config.guidedPolicies };
  if (guided[config.program]) guidedPolicies[config.program] = programPreference(config, config.program);
  if (key !== "manual") guidedPolicies[key] = preference;
  return { guidedPolicies, ...(active !== "manual" && { progressions: resolvePreference(active, guidedPolicies[active]) }) };
}

const validEstimate = n => Number.isFinite(n) && n >= 10 && n <= 1500 && +n.toFixed(4) === n;
const validMethod = value => value === "double" || value === "rpe";
const record = value => value && typeof value === "object" && !Array.isArray(value);
export function validGuidedPolicies(config) {
  const saved = config.guidedPolicies;
  if (saved === undefined) return true;
  if (!record(saved) || (config.program !== "manual" && !Object.hasOwn(saved, config.program))) return false;
  return Object.entries(saved).every(([key, preference]) => {
    if (!Object.hasOwn(guided, key) || !record(preference)) return false;
    const { method, overrides, estimates } = preference;
    const ids = mainLifts(key);
    if (!validMethod(method) || !record(overrides) || !record(estimates) ||
        !Object.entries(overrides).every(([id, mode]) => ids.includes(id) && validMethod(mode)) ||
        !Object.entries(estimates).every(([id, n]) => ids.includes(id) && validEstimate(n))) return false;
    const resolved = resolvePreference(key, preference);
    return ids.every(id => {
      const expected = resolved[id];
      const active = config.progressions?.[id];
      return (expected.method === "double" || validEstimate(expected.estimate)) &&
        (key !== config.program || (active?.method === expected.method && active.estimate === expected.estimate));
    });
  });
}

export function validProgressions(config) {
  if (!validGuidedPolicies(config)) return false;
  const policies = config.progressions;
  if (policies === undefined) return Number.isInteger(config.estimate) && config.estimate >= 10 &&
    config.estimate <= 1500 && ["rpe", "double"].includes(config.method ?? "rpe");
  if (config.method !== undefined || config.estimate !== undefined) return false;
  const ids = mainLifts(config.program);
  return policies && typeof policies === "object" && !Array.isArray(policies) &&
    Object.keys(policies).length === ids.length && ids.every(id => {
      const policy = policies[id];
      if (policy?.method === "double") return policy.estimate === undefined;
      return policy?.method === "rpe" && validEstimate(policy.estimate);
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
