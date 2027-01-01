import assert from "node:assert/strict";
import { test } from "node:test";
import { withoutSuggestions } from "../suggestion.mjs";

const EDGE = "─".repeat(20);
const screen = (input) => `⏺ Done.\n${EDGE}\n❯ ${input}\n${EDGE}\n  auto mode on`;
const plain = (styled) => styled.replace(/\x1b\[[\d;:]*m/g, "");
/** As the server paints it: the hidden screen, then the one in view, each row ended by a carriage return. */
const painted = (input) =>
  `\x1b[!p\x1b[H\x1b[J$ claude\x1b[?1049h\x1b[!p${screen(input).replaceAll("\n", "\r\n")}\x1b[3;3H\x1b[2 q\x1b]2;Docs\x1b\\`;

async function read(input, { paint = async () => painted(input), method = "terminal.read" } = {}) {
  const asked = [];
  const call = withoutSuggestions(
    async () => ({ text: screen(plain(input)), complete: true }),
    (terminal) => (asked.push(terminal), paint()),
  );
  const { text, complete, suggestion } = await call(method, { terminal: "desk/t7", lines: 0 });
  assert.equal(complete, true);
  return { asked, suggestion, input: text.split("\n").slice(2, -2).join("\n"), around: text.split("\n").toSpliced(2, text.split("\n").length - 4) };
}

test("a prompt Claude suggests is left out, and the rest of the screen stays", async () => {
  for (const suggested of ["\x1b[2mrun the tests\x1b[0m", "\x1b[7mr\x1b[0;2mun the tests\x1b[0m", "\x1b[0;2;38;5;8mrun the\n  tests\x1b[22m"]) {
    const { asked, input, around, suggestion } = await read(suggested);
    assert.deepEqual([asked, input, suggestion], [["desk/t7"], "❯", "run the tests"]);
    assert.deepEqual(around, ["⏺ Done.", EDGE, EDGE, "  auto mode on"]);
  }
});

test("a pane so short that the box is on its first row is read too", async () => {
  const short = (input) => screen(input).slice(screen(input).indexOf(EDGE));
  const paint = async () => `\x1b[!p$ claude\x1b[?1049h\x1b[!p${short("\x1b[2mrun the tests\x1b[0m").replaceAll("\n", "\r\n")}`;
  const call = withoutSuggestions(async () => ({ text: short("run the tests") }), paint);
  assert.equal((await call("terminal.read", { terminal: "t7" })).text, short("").replace("❯ ", "❯"));
});

test("text a person typed stays, whatever its color and with the cursor anywhere in it", async () => {
  const typed = ["run the tests", "\x1b[7mr\x1b[0mun the tests", "\x1b[7mr\x1b[0m", "\x1b[38;2;2;2;2mrun\x1b[0m", "\x1b[38;5;2mrun\x1b[0m", "/com\x1b[2mpact\x1b[0m", "\x1b[2mrun\x1b[22m the tests"];
  for (const text of typed) {
    const { input, suggestion } = await read(text);
    assert.deepEqual([input, suggestion], [`❯ ${plain(text)}`, undefined], JSON.stringify(text));
  }
});

test("text stays when its style is unknown or belongs to an older screen", async () => {
  const failing = async () => { throw new Error("gone"); };
  assert.equal((await read("run the tests", { paint: failing })).input, "❯ run the tests");
  assert.equal((await read("ship it", { paint: async () => painted("\x1b[2mrun the tests\x1b[0m") })).input, "❯ ship it");
});

test("styles are read for a box with text in it alone", async () => {
  assert.deepEqual((await read("")).asked, []);
  assert.deepEqual((await read("run the tests", { method: "terminal.get" })).asked, []);
});
