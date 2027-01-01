import assert from "node:assert/strict";
import { test } from "node:test";
import { createNotifier } from "../push/notify.mjs";

const blocked = { address: "desk/t7", title: "Docs", body: "Needs You" };

function notifier({ phones = [{ device: "a" }], outcomes = {} } = {}) {
  const clock = { now: 5_000 };
  const sends = [];
  const logged = [];
  const removed = [];
  const notify = createNotifier({
    now: () => clock.now,
    log: (entry) => logged.push(entry),
    phones: { all: () => phones, remove: async ({ device }) => void removed.push(device) },
    agentID: (address) => `id of ${address}`,
    send: async (device, message, options) => {
      sends.push({ device, message: JSON.parse(message), options });
      clock.now += 200;
      return outcomes[device] ?? { outcome: "accepted" };
    },
  });
  return { notify, sends, logged, removed };
}

test("every phone gets it, one Apple forgot is dropped, and one that failed is kept", async () => {
  const phones = [{ device: "a" }, { device: "gone" }, { device: "down" }];
  const outcomes = { gone: { outcome: "gone" }, down: { outcome: "failed", why: "ENOTFOUND" } };
  const { notify, sends, logged, removed } = notifier({ phones, outcomes });
  await notify(blocked);
  assert.deepEqual(sends.map(({ device }) => device), ["a", "gone", "down"]);
  assert.deepEqual(removed, ["gone"]);
  assert.deepEqual(logged.map(({ outcome, why }) => [outcome, why]), [["accepted", undefined], ["gone", undefined], ["failed", "ENOTFOUND"]]);
  assert.ok(logged.every(({ ms }) => ms >= 200));
});

test("a message with more to say has the state under the name", async () => {
  const { notify, sends } = notifier();
  await notify({ ...blocked, subtitle: "Needs You · Website", body: "Permission: Bash: ls" });
  assert.deepEqual(sends[0].message.aps.alert, { title: "Docs", subtitle: "Needs You · Website", body: "Permission: Bash: ls" });
});

test("a message holds what stands for its terminal and not the address, and one about no terminal holds neither", async () => {
  const { notify, sends } = notifier();
  await notify(blocked);
  await notify({ address: null, title: "ZenTerm", body: "Alerts are on." }, [{ device: "b" }]);
  const [about, allowed] = sends;
  assert.deepEqual(about.message, { aps: { alert: { title: "Docs", body: "Needs You" }, sound: "default" }, agent: "id of desk/t7" });
  assert.deepEqual(about.options, { ttl: 43_200, agent: "id of desk/t7" });
  assert.deepEqual([allowed.device, allowed.message.agent, allowed.options.agent], ["b", undefined, null]);
});
