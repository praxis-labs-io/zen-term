import assert from "node:assert/strict";
import { test } from "node:test";
import { withoutPasteTags } from "../queue.mjs";

test("the tags around a paste go, and one that never ends is read no further than the next", () => {
  assert.equal(withoutPasteTags('Look:\n<pasted_content id="a1">\none\n</pasted_content id="a1">\nDone'), "Look:\none\nDone");
  assert.equal(withoutPasteTags("<pasted_content <pasted_content>x"), "<pasted_content x");
});
