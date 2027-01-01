import assert from "node:assert/strict";
import { test } from "node:test";
import { applyEvent, fromSnapshot, listView } from "../model.mjs";
import { createSeen } from "../seen.mjs";

test("an agent that is done is idle once a person has its screen open, and no other changes", async () => {
  const agent = (address, state) => ({ address, labels: { "zen.turn-unseen": "true" }, state: "live", created_ms: 1, status: { state }, status_ms: 1, foreground: { name: "claude", argv: ["claude"] } });
  let state = fromSnapshot({ seq: 1, terminals: [agent("t1", "done"), agent("desk/t1", "done"), agent("t2", "blocked")], machines: [] });
  const agents = () => listView(state, new Map(), { connected: true, now: 2 }).agents;
  const calls = [];
  const seen = createSeen({
    agents,
    call: async (method, { terminal, labels }) => {
      calls.push([method, terminal, labels]);
      state = applyEvent(state, { seq: state.seq + 1, type: "labels", terminal, data: { labels: {} } }, 3);
    },
  });
  for (const address of ["desk/t1", "desk/t1", "t2", "gone"]) await seen(address);
  assert.deepEqual(calls, [["terminal.label", "desk/t1", { "zen.turn-unseen": "" }]]);
  assert.deepEqual(agents().map((row) => [row.address, row.state]).sort(), [["desk/t1", "idle"], ["t1", "done"], ["t2", "blocked"]]);
});
