import assert from "node:assert/strict";
import { test } from "node:test";
import { createMacDraft } from "../mac-draft.mjs";

test("text in the box is a draft once it has been still, and not while it is typed or sent", () => {
  let time = 0;
  const draft = createMacDraft(() => time);
  const at = (ms, text, terminal = "t1") => {
    time = ms;
    return draft(terminal, text);
  };
  assert.deepEqual([at(0, "Go on"), at(200, "Go on"), at(300, "")], [null, null, null], "a message on its way");
  assert.deepEqual([at(2_000, "Go on"), at(2_100, "Go on")], [null, null], "the same message again");
  assert.deepEqual([at(3_000, "Go on and"), at(4_000, "Go on and on")], [null, null], "one being typed");
  assert.equal(at(5_500, "Go on and on"), "Go on and on");
  assert.equal(at(5_500, "Go on and on", "t2"), null, "another agent's");
  assert.equal(at(5_600, undefined), null);
});
