import assert from "node:assert/strict";
import { test } from "node:test";
import { machineLooks } from "../machine-looks.mjs";

test("a machine's name and icon come from ZenTerm's settings by its id, and one without them is left out", async () => {
  const kept = { "this-mac": { name: "", icon: "laptopcomputer" }, d1: { name: "Studio", icon: "macmini" } };
  const run = async (program, args, input) => {
    if (program === "defaults") return `settings of ${args[1]}`;
    assert.equal(input, "settings of com.example.app");
    const look = kept[args[1].replace("machineAppearance\\.", "")];
    if (!look) throw new Error("No value at that key path");
    return JSON.stringify(look);
  };
  const looks = await machineLooks("com.example.app", [{ id: "d1", name: "desk" }, { id: "x1", name: "xps" }], run);
  assert.deepEqual([...looks], [["", kept["this-mac"]], ["desk", kept.d1]]);
});

test("without ZenTerm's settings no machine has a look", async () => {
  assert.equal((await machineLooks("com.example.app", [], async () => { throw new Error("none"); })).size, 0);
});
