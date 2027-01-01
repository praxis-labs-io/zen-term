import assert from "node:assert/strict";
import { test } from "node:test";
import { rowActions } from "../row-actions.mjs";

const agent = { address: "t1", kind: "agent", machineName: "air", name: "Docs", state: "idle", takesReply: false, offline: false, failed: null, readsPassword: false };
const takes = (more) => {
  const { key, text, stop, end } = rowActions({ ...agent, ...more }, []).actions;
  return [key && "key", text, stop && "stop", end && "end"].filter(Boolean).join(" ");
};

test("each state takes what can reach it", () => {
  assert.equal(takes({ state: "blocked" }), "key stop end");
  assert.equal(takes({ state: "blocked", takesReply: true }), "key reply stop end");
  assert.equal(takes({ state: "unknown" }), "key message stop end");
  assert.equal(takes({ state: "working" }), "message stop end");
  for (const state of ["idle", "done", "error"]) assert.equal(takes({ state }), "message end", state);
  for (const kind of ["process", "shell"]) assert.equal(takes({ kind, state: null }), "stop end", kind);
});

test("a picture goes with a message to an agent on this Mac alone", () => {
  const picture = (more) => rowActions({ ...agent, machine: null, ...more }, []).actions.picture;
  assert.deepEqual([picture(), picture({ state: "working" }), picture({ state: "unknown" })], [true, true, true]);
  for (const more of [{ machine: "desk" }, { kind: "shell", state: null }, { state: "blocked", takesReply: true }, { offline: true }, { readsPassword: true }])
    assert.equal(picture(more), false, JSON.stringify(more));
});

test("a row that failed, is offline or asks for a password takes nothing, and only the password says why", () => {
  const closed = (more) => [takes(more), rowActions({ ...agent, ...more }, []).endWarning, rowActions({ ...agent, ...more }, []).refusal];
  assert.deepEqual(closed({ failed: { exitCode: 1 } }), ["", "", ""]);
  assert.deepEqual(closed({ offline: true, readsPassword: true }), ["", "", ""]);
  assert.deepEqual(closed({ readsPassword: true }), ["", "", "This program asks for a password. Enter it at air."]);
});

test("ending a row names every live one under it that was not told to stay", () => {
  const row = (address, parent, more) => ({ ...agent, address, name: `n${address}`, parent, endsWithParent: true, ...more });
  const rows = [
    row("1", null), row("2", "1"), row("3", "2"), row("4", "1", { endsWithParent: false }), row("5", "4"),
    row("6", "1", { failed: { exitCode: 1 } }), row("7", null),
  ];
  const warning = (address, all = rows) => rowActions(all.find((each) => each.address === address), all).endWarning;
  assert.equal(warning("1"), "This stops n1 on air. It also stops what it started: n2, n3.");
  assert.equal(warning("7"), "This stops n7 on air.");
  assert.match(warning("1", [...rows, row("8", "1"), row("9", "1")]), /: n2, n3, n8 and 1 more\.$/);
});
