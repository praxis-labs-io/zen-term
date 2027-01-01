import assert from "node:assert/strict";
import { test } from "node:test";
import { rowText } from "../row-text.mjs";

const NOW = 100 * 24 * 60 * 60_000;
const ago = (minutes) => NOW - minutes * 60_000;
const agent = (more) => ({
  kind: "agent", name: "Docs", machineName: "air", offline: false, workspace: "App", program: "claude", command: "claude",
  state: "working", asks: null, message: "", stateSince: ago(9), startedAt: ago(500), failed: null, ...more,
});
const process = (more) => agent({ kind: "process", state: null, stateSince: null, ...more });
const text = (row) => rowText(row);

test("a blocked agent says what it asks", () => {
  const ask = (asks) => text(agent({ state: "blocked", asks })).note;
  assert.equal(ask({ kind: "permission", message: "run swift test" }), "Permission: run swift test");
  assert.equal(ask({ kind: "auth", message: "" }), "Login");
  assert.equal(ask({ kind: null, message: "Continue?" }), "Continue?");
  assert.equal(ask({ kind: "newer-than-this-bridge", message: "Continue?" }), "Continue?");
});

test("a working agent's message is not shown as something it asks", () => {
  assert.equal(text(agent({ message: "Reading files" })).note, "");
  assert.equal(text(agent({ state: "error", message: "Overloaded" })).note, "Overloaded");
});

test("Codex says No Status, and gives no age for a state it never reported", () => {
  const { word, since } = text(agent({ state: "unknown", stateSince: null }));
  assert.deepEqual([word, since], ["No Status", null]);
});

test("an offline row says Offline in place of the state it last had, and keeps its exit code", () => {
  const { word, mark } = text(agent({ machineName: "desk", offline: true }));
  assert.deepEqual([word, mark], ["Offline", "offline"]);
  assert.equal(text(process({ offline: true, failed: { exitCode: 2, at: ago(3) } })).word, "Offline · Exit 2");
});

test("a failed process shows its exit code and when it ended", () => {
  const { word, mark, since } = text(process({ failed: { exitCode: 1, at: ago(6) } }));
  assert.deepEqual([word, mark, since], ["Exit 1", "failed", ago(6)]);
  assert.equal(text(process({ failed: { exitCode: null, signal: 11, at: ago(6) } })).word, "Signal 11");
});
