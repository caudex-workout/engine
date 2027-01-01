import assert from "node:assert/strict";
import { searchExercises } from "./browser/library.js";
import { picker } from "./browser/picker.js";

const ordinary = ["a", "_", "A", "-", "\u{10000}", "\ue000",
  ...Array.from({ length: 2042 }, (_, index) => "m" + index)];
const byId = (a, b) => Buffer.compare(Buffer.from(a), Buffer.from(b));

const display = ordinary.slice(0, 6).map(id => ({ id, name: "probe" }));
assert.deepEqual(searchExercises({}, display, { text: "probe" }), display);

function ranked(ids, omit) {
  const buttons = new Map();
  const node = () => ({ setAttribute() {}, replaceChildren() {}, dispatchEvent() {} });
  const query = { value: "probe" };
  const catalog = ids.map(id => ({ id, name: id === "exact" ? "probe" : "probe lift",
    equipmentIds: ["fixture"] }));
  let candidates;
  const rank = request => {
    candidates = request.catalog.map(item => item.id);
    return { alternatives: [] };
  };
  const choose = picker({ matches: () => false }, {
    catalog, athlete: { preferences: { zz: "preferred" } }, equipmentIds: ["fixture"],
    engine: { rankExercises: rank, findSubstitutes: rank },
    add: node, row: node, field: (_, label) => label.startsWith("Search") ? query : node(),
    button(_, label, action) {
      buttons.set(label, action);
      return node();
    },
  }, omit);
  buttons.get(omit ? "Suggested alternatives" : "Suggestions")();
  assert.equal(choose.choice.disabled, true);
  assert.deepEqual(catalog.map(item => item.id), ids);
  return candidates;
}

for (const count of [2044, 2045, 2046, ordinary.length]) {
  const subset = ordinary.slice(0, count);
  const ids = [...subset, "zz", "exact"];
  const expected = ["exact", "zz", ...subset.sort(byId).slice(0, 2045)];
  assert.deepEqual(ranked(ids), expected);
  assert.deepEqual(ranked(["original", ...ids.reverse()], "original"), [...expected, "original"]);
}
