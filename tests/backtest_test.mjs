import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { compare } from "../tools/dev/backtest.mjs";

const fixture = name => JSON.parse(readFileSync(`fixtures/backtest/${name}.json`));
const simulation = fixture("simulation");
const result = await compare(simulation);
assert.deepEqual(result, await compare(fixture("simulation")));
assert.equal(result.firstDivergence.id, "d");
assert.ok(result.firstDivergence.differences.includes("plan"));
assert.deepEqual(result.steps[3].decisions.map(d => d.plan.kg), [20, 18]);
assert.deepEqual(result.steps[3].decisions[1].interventions, ["scheduled_deload"]);
assert.deepEqual(result.steps[4].decisions[1].interventions, ["low_readiness"]);
assert.equal(result.steps[5].decisions[0].advanced, false);
assert.equal(result.steps[1].decisions[0].evidence, "missed");
assert.equal(result.steps[2].decisions[0].plan.exercise, "db-fly");
assert.deepEqual(result.totals[1], {
  attempted: 5, feasible: 5, incompatible: 0, realizedCredit: 11000000, outcomes: 5,
  targetAttained: 3, substitutions: 2, workloadVolatility: 4, interventions: 2,
});
const same = fixture("simulation");
same.policies[1] = same.policies[0];
const control = await compare(same);
assert.equal(control.firstDivergence, null);
assert.ok(control.steps.every(s => !s.differences.length));
same.seed++;
assert.notDeepEqual((await compare(same)).steps, control.steps);

const replay = fixture("replay");
const recorded = await compare(replay);
assert.equal(recorded.steps[0].decisions[0].credit, 2000000);
assert.equal(recorded.steps[3].decisions[0].evidence, "observed");
assert.equal(recorded.steps[3].decisions[1].evidence, "incompatible");
assert.equal(recorded.steps[3].decisions[1].actual, undefined);
assert.equal(recorded.totals[1].outcomes, 2);
assert.equal(recorded.totals[1].incompatible, 1);
assert.equal(recorded.checkpoint.data.arms[1].context.state.revision, 2);

for (const [scenario, full, stopAfter] of [[simulation, result, 4], [replay, recorded, 2]]) {
  const prefix = await compare(scenario, { stopAfter });
  const checkpoint = JSON.parse(JSON.stringify(prefix.checkpoint));
  const resumed = await compare(scenario, { checkpoint });
  assert.deepEqual(resumed, { ...full, steps: full.steps.slice(stopAfter) });
  await assert.rejects(compare(same, { checkpoint }), /Checkpoint/);
  checkpoint.data.next++;
  await assert.rejects(compare(scenario, { checkpoint }), /Checkpoint/);
}
const unavailable = fixture("simulation");
unavailable.occurrences[0].equipment = [];
const failed = await compare(unavailable, { stopAfter: 1 });
assert.equal(failed.steps[0].decisions[0].evidence, "unperformed");
assert.equal(failed.totals[0].feasible, 0);
assert.equal(failed.totals[0].realizedCredit, 0);

for (const [change, message] of [
  [s => s.occurrences[0].at = "2026-02-30T00:00:00Z", /UTC/],
  [s => s.occurrences[0].id = "prior", /unique/],
  [s => s.occurrences[1].actual = {}, /missed/],
  [s => s.occurrences[0].actual = {}, /synthetic/],
  [s => s.snapshot.history[0].reps = [], /completed sets/],
  [s => s.policies[0].sets = 7, /policies/],
  [s => s.seed = -1, /seed/],
  [s => s.occurrences = [], /Horizon/],
  [s => s.padding = "a".repeat(65536), /bytes/],
]) {
  const invalid = fixture("simulation");
  change(invalid);
  await assert.rejects(compare(invalid), message);
}
await assert.rejects(compare(simulation, { budget: 11 }), /need 12/);
assert.deepEqual(await compare(simulation, { budget: 12 }), result);
const long = fixture("simulation");
long.occurrences = Array.from({ length: 33 }, (_, i) => ({
  ...simulation.occurrences[0], id: "day-" + i,
  at: new Date(Date.UTC(2026, 1, i + 1)).toISOString().replace(".000", ""),
}));
await assert.rejects(compare(long), /Horizon/);
long.occurrences.pop();
assert.equal((await compare(long)).totals[1].outcomes, 32);

const selection = fixture("simulation");
selection.occurrences[0].equipment.push("dumbbell");
selection.policies[1].preferred = "db-fly";
selection.policies[1].sets = 2;
const split = await compare(selection, { stopAfter: 1 });
assert.deepEqual(split.steps[0].decisions.map(d => d.plan.exercise), ["fly", "db-fly"]);
assert.deepEqual(split.steps[0].decisions.map(d => d.credit), [3000000, 2000000]);

const rejected = fixture("simulation");
rejected.occurrences[0].accept = false;
const held = await compare(rejected);
assert.equal(held.steps[3].decisions[1].phase, "accumulation");
assert.equal(held.steps[4].decisions[1].phase, "deload");
assert.equal(held.checkpoint.data.arms[1].history[1].id, "a");

const mismatched = fixture("replay");
mismatched.occurrences[0].plan.reps[0]++;
assert.equal((await compare(mismatched)).steps[0].decisions[0].evidence, "incompatible");
mismatched.occurrences[0].response = "stall";
await assert.rejects(compare(mismatched), /forbids synthetic/);

const mutable = fixture("simulation");
const pending = compare(mutable);
mutable.occurrences[0].equipment = [];
assert.deepEqual(await pending, result);
assert.equal(result.steps[0].decisions[0].creditPolicy.version, 1);
assert.equal(result.steps[0].decisions[0].recoveryPolicy.version, 1);
await assert.rejects(compare(simulation, { budget: 65 }), /0–64/);

const ranked = fixture("replay");
const builtin = { id: "caudex.session-preference", version: 1, config: 1 };
ranked.policies[0].ranker = builtin;
const rankedPrefix = await compare(ranked, { stopAfter: 1 });
assert.deepEqual(rankedPrefix.steps[0].decisions[0].ranker, builtin);
assert.deepEqual((await compare(ranked, { checkpoint: rankedPrefix.checkpoint })).policies[0].ranker, builtin);
ranked.policies[0].ranker = { ...builtin, version: 2 };
await assert.rejects(compare(ranked, { checkpoint: rankedPrefix.checkpoint }), /Checkpoint/);
await assert.rejects(compare(ranked), /Unavailable replay ranker/);
ranked.policies[0].ranker = { ...builtin, id: "host.prefer-rows" };
await assert.rejects(compare(ranked), /Unavailable replay ranker/);
