import assert from "node:assert/strict";
import { test } from "node:test";
import { createTeller } from "../push/tell.mjs";

const alert = { address: "t1", title: "Docs", state: "Needs You", place: "Website", detail: "Permission: Bash: ls" };

function teller(lastWords = async () => null) {
  const told = [];
  return { told, tell: createTeller({ lastWords, notify: async (message) => void told.push(message) }) };
}

test("an alert has the state and workspace under the name, and then what the agent asks", async () => {
  const { told, tell } = teller();
  await tell(alert);
  await tell({ ...alert, place: "", detail: "x".repeat(400) });
  await tell({ ...alert, detail: "" });
  assert.deepEqual(told[0], { address: "t1", title: "Docs", subtitle: "Needs You · Website", body: "Permission: Bash: ls" });
  assert.deepEqual([told[1].subtitle, told[1].body.length], ["Needs You", 301]);
  assert.deepEqual(told[2], { address: "t1", title: "Docs", body: "Needs You · Website" });
});

test("a finished turn has the agent's last words, or its state alone without any", async () => {
  const { told, tell } = teller(async (address) => (address === "t1" ? "The docs are ready." : null));
  const done = { ...alert, state: "Done", detail: "" };
  await tell(done);
  await tell({ ...done, address: "t2" });
  assert.deepEqual(told.map(({ subtitle, body }) => [subtitle, body]), [["Done · Website", "The docs are ready."], [undefined, "Done · Website"]]);
});

test("a finished turn is not told over newer news of the same agent", async () => {
  let arrive;
  const { told, tell } = teller(() => new Promise((resolve) => (arrive = resolve)));
  const late = tell({ ...alert, state: "Done" });
  await tell(alert);
  await tell({ ...alert, address: "t2" });
  arrive("The docs are ready.");
  await late;
  assert.deepEqual(told.map(({ address, subtitle }) => [address, subtitle]), [["t1", "Needs You · Website"], ["t2", "Needs You · Website"]]);
});
