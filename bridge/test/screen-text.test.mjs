import assert from "node:assert/strict";
import { test } from "node:test";
import { screenLines } from "../screen-text.mjs";

const only = (text) => {
  const lines = screenLines(text);
  assert.equal(lines.length, 1);
  return lines[0];
};

test("a line that wraps keeps its words and its indent", () => {
  assert.deepEqual(only("  2. Yes, and don't ask again"), { kind: "text", text: "2. Yes, and don't ask again", indent: 2 });
  assert.deepEqual(only("❯ 1. Yes"), { kind: "text", text: "❯ 1. Yes", indent: 0 });
  assert.deepEqual(only("plain words"), { kind: "text", text: "plain words", indent: 0 });
});

test("a deep indent leaves room for the text", () => {
  const { indent, text } = only(`${" ".repeat(60)}right`);
  assert.deepEqual({ indent, text }, { indent: 8, text: "right" });
});

test("a line that is all rule is a rule, and dashes in a command are not", () => {
  assert.equal(only("─".repeat(200)).kind, "rule");
  assert.equal(only(`╭${"─".repeat(80)}╮`).kind, "rule");
  assert.equal(only("git log -- docs").text, "git log -- docs");
  assert.equal(only("rm -rf --no-preserve-root build").text, "rm -rf --no-preserve-root build");
});

test("a rule with a title is cut short so the title shows", () => {
  assert.equal(only(`${"─".repeat(90)} plan ${"─".repeat(90)}`).text, "─── plan ───");
});

test("a table keeps its columns in one block, and a box around text is dropped", () => {
  const table = ["┌────┬────┐", "│ a  │ b  │", "└────┴────┘"].join("\n");
  assert.deepEqual(screenLines(table), [{ kind: "table", text: table }]);
  assert.equal(only("│ Allow this command?          │").text, "Allow this command?");
});

test("padding that pushed text to the far side closes up", () => {
  assert.equal(only(`left${" ".repeat(120)}right`).text, "left  right");
  assert.equal(only("two  spaces").text, "two  spaces");
});

test("empty rows show as one, and none shows at either end", () => {
  assert.deepEqual(screenLines("\n\none\n\n  \n\ntwo\n\n").map(({ kind }) => kind), ["text", "blank", "text"]);
  assert.deepEqual(screenLines("\n   \n"), []);
});

test("characters that reorder a line show as unknown ones", () => {
  assert.equal(only("rm \u202Egpj.txt").text, "rm \uFFFDgpj.txt");
});

test("a symbol with an emoji form stays text, and the terminal font's own icons are left out", () => {
  assert.equal(only("✻ Working").text, "✻ Working".replace("✻", only("✻").text));
  assert.equal(only("⏺ Bash").text, "⏺\uFE0E Bash");
  assert.equal(only("\uE0B0 main").text, "main");
});
