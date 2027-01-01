import assert from "node:assert/strict";
import { test } from "node:test";
import { claudeInput, readScreen } from "../screen.mjs";

function server(answer) {
  const asked = [];
  const call = async (method, params) => {
    asked.push([method, params]);
    return answer;
  };
  return { asked, read: () => readScreen(call, "t1") };
}

test("a screen is read without history and carries a mark", async () => {
  const { asked, read } = server({ text: "Allow?", complete: true });
  const screen = await read();
  assert.deepEqual(asked, [["terminal.read", { terminal: "t1", lines: 0 }]]);
  assert.match(screen.mark, /^[0-9a-f]{64}$/);
  assert.equal(screen.suggestion, null);
});

test("the mark ignores the dot Claude Code blinks, and nothing else", async () => {
  const markOf = async (text) => (await server({ text, complete: true }).read()).mark;
  const prompt = "⏺ Bash(ls)\n\nAllow?\n❯ 1. Yes";
  assert.equal(await markOf(prompt), await markOf(prompt.replace("⏺", " ")));
  for (const other of [
    prompt.replace("ls", "rm"), prompt.replace("❯", " "), prompt.replace("⏺", ""), prompt.replace("Allow?", "Allow ⏺?"), prompt.replace("Allow?", " Allow?"),
  ]) assert.notEqual(await markOf(prompt), await markOf(other), other);
  assert.notEqual(await markOf("Allow ⏺ this?"), await markOf("Allow   this?"));
});

test("the input box is found by its edges, and only an empty one is empty", () => {
  const edge = "─".repeat(30);
  const screen = (box, above = "❯ an old message") => `${above}\n${edge}\n${box}\n${edge}\n  manual mode on  `;
  assert.equal(claudeInput(screen("❯ ")), "");
  assert.equal(claudeInput(screen("❯ ").replaceAll(edge, `${edge}   `)), "");
  assert.equal(claudeInput(screen("❯ Press up to edit queued messages")), "");
  assert.equal(claudeInput(screen("❯ fix the\n  tests")), "fix the\ntests");
  assert.equal(claudeInput(screen("❯ ").replace(edge, `${"─".repeat(20)} reply ──`)), "");
  assert.equal(claudeInput(`❯ an old message\n${edge}\n Bash command\n ❯ 1. Yes`), null);
  assert.equal(claudeInput(screen(" ❯ 1. Yes")), null);
  assert.equal(claudeInput("❯ "), null);
});

test("the mark ignores the time a prompt has left, and no other time", async () => {
  const markOf = async (text) => (await readScreen(async () => ({ text, complete: true }), "t1")).mark;
  const prompt = (left, command = "at 9:30") => `Bash command\n ⚠ Claude Code will automatically block this request in ${left}, to avoid holding up a session\n ${command}`;
  assert.equal(await markOf(prompt("0:55")), await markOf(prompt("12:04")));
  assert.equal(await markOf(prompt("0:55").replace("in 0", "in\n   0")), await markOf(prompt("0:54").replace("in 0", "in\n   0")));
  assert.notEqual(await markOf(prompt("0:55")), await markOf(prompt("0:55", "at 9:31")));
  assert.notEqual(await markOf("wait in 0:55"), await markOf("wait in 0:54"));
});
