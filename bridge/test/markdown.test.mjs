import assert from "node:assert/strict";
import { test } from "node:test";
import { markdownBlocks } from "../markdown.mjs";

const read = (...lines) => markdownBlocks(lines.join("\n"));
const words = (...lines) => read(...lines).map(({ kind, text }) => `${kind}: ${text}`);

test("paragraphs, headings and rules", () => {
  assert.deepEqual(words("# It **works**", "One", "two", "", "Three", "---", "Four"), ["heading: It **works**", "text: One\ntwo", "text: Three", "text: Four"]);
  assert.deepEqual(words("", "  "), []);
  assert.deepEqual(words("#1234 is fixed", "-5 degrees"), ["text: #1234 is fixed\n-5 degrees"]);
});

test("lists keep their numbers and depth, and a wrapped line stays with its item", () => {
  assert.deepEqual(read("Do:", "- one", "  more", "  - deep", "10. ten", "", "after"), [
    { kind: "text", text: "Do:" },
    { kind: "item", marker: "•", depth: 0, text: "one more" },
    { kind: "item", marker: "•", depth: 1, text: "deep" },
    { kind: "item", marker: "10.", depth: 0, text: "ten" },
    { kind: "text", text: "after" },
  ]);
  assert.equal(read(`${" ".repeat(20)}- far`)[0].depth, 3);
});

test("code is kept as written, without its own indent, and to the end when it never closes", () => {
  assert.deepEqual(words("Run:", "  ```sh", "  # not a heading", "    - x", "", "  ```", "Then"), ["text: Run:", "code: # not a heading\n  - x\n", "text: Then"]);
  assert.deepEqual(words("```", "a", "b"), ["code: a\nb"]);
  assert.deepEqual(words("````", "```", "````"), ["code: ```"]);
  assert.deepEqual(words("```", "```", "x"), ["code: ", "text: x"]);
  assert.deepEqual(words("Run ", "```ls -la```", "then wait"), ["text: Run\n```ls -la```\nthen wait"]);
  assert.deepEqual(words("```", "```js", "a", "```  ", "b"), ["code: ```js\na", "text: b"]);
  assert.deepEqual(words("~~~ `x`", "a", "~~~~"), ["code: a"]);
});

test("a table's rows read without their columns side by side", () => {
  assert.deepEqual(words("| Check | Result | Time |", "| --- | :-: | --- |", "| Unit | pass | 4 s |", "| **UI** | fail | |", "", "Next"), [
    "text: **Unit**\nResult: pass\nTime: 4 s", "text: **UI**\nResult: fail", "text: Next",
  ]);
  assert.deepEqual(words("| Key | Does |", "|---|---|", "| `a \\| b` | either |"), ["text: **`a | b`**\neither"]);
  assert.deepEqual(words("| not a table |", "text"), ["text: | not a table |\ntext"]);
});

test("a quote is one block", () => {
  assert.deepEqual(words("> one", "> two", "", "three"), ["quote: one\ntwo", "text: three"]);
});
