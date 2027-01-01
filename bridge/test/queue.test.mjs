import assert from "node:assert/strict";
import { test } from "node:test";
import { showsOnly, withoutPasteTags } from "../queue.mjs";

test("the tags around a paste go, and one that never ends is read no further than the next", () => {
  assert.equal(withoutPasteTags('Look:\n<pasted_content id="a1">\none\n</pasted_content id="a1">\nDone'), "Look:\none\nDone");
  assert.equal(withoutPasteTags("<pasted_content <pasted_content>x"), "<pasted_content x");
});

test("the message box shows only these messages, however it wraps and wherever it scrolled to", () => {
  const paste = (lines) => `<pasted_content id="a">\n${Array(lines + 1).fill("row").join("\n")}\n</pasted_content id="a">`;
  const messages = ["the first one", `look at this ${paste(40)}`, "the last one"];
  const shows = (box, more = messages) => showsOnly(box, more);
  assert.ok(shows("the first one\nlook at this [Pasted text #3 +40 lines]\nthe last one"));
  assert.ok(shows("one\nlook at this [Pasted text\n#3 +40 lines]\nthe last\none"));
  assert.ok(shows("[Pasted text #1 +1 line]", [paste(1)]) && shows("[Pasted text #1]", [paste(0)]));
  assert.ok(!shows("the first one\nlook at this [Pasted text #3 +40 lines]\nthe last one\none"));
  assert.ok(!shows("[Pasted text #4 +9 lines]", [paste(40)]), "a newer paste");
  assert.ok(!shows(null));
});
