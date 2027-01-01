import assert from "node:assert/strict";
import { appendFile, mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import { test } from "node:test";
import { createUsageLog, hasPhoneOpened } from "../usage-log.mjs";

function log() {
  const lines = [];
  const clock = { now: Date.UTC(2026, 0, 1) };
  const usage = createUsageLog({ file: "f", now: () => clock.now, append: async (_, line) => lines.push(JSON.parse(line)) });
  return { usage, lines, wait: (ms) => { clock.now += ms; } };
}

test("an app that reconnects is one visit, and one that comes back later is another", () => {
  const { usage, lines, wait } = log();
  let left = usage.opened("phone");
  wait(300_000);
  left();
  wait(5_000);
  left = usage.opened("phone");
  left();
  wait(60_000);
  usage.opened("phone");
  assert.deepEqual(lines.map(({ at, kind, from }) => [at, kind, from]), [
    ["2026-01-01T00:00:00.000Z", "open", "phone"], ["2026-01-01T00:06:05.000Z", "open", "phone"],
  ]);
});

test("a second app open at once is the same visit, and the Mac's is its own", () => {
  const { usage, lines, wait } = log();
  usage.opened("phone")();
  usage.opened("phone");
  wait(120_000);
  usage.opened("phone");
  usage.opened("mac");
  assert.deepEqual(lines.map(({ from }) => from), ["phone", "mac"]);
});

test("an alert's line says how it ended and how long it took, and nothing about the terminal", () => {
  const { usage, lines } = log();
  usage.alerted({ outcome: "accepted", why: undefined, ms: 310 });
  usage.alerted({ outcome: "failed", why: "BadJwtToken", ms: 90 });
  assert.deepEqual(lines.map(({ at, ...line }) => line), [
    { kind: "alert", result: "accepted", ms: 310 },
    { kind: "alert", result: "failed", why: "BadJwtToken", ms: 90 },
  ]);
});

test("a log tells whether a phone ever opened the app, by the lines this writes", async (t) => {
  const folder = await mkdtemp(path.join(tmpdir(), "usage-log-"));
  t.after(() => rm(folder, { recursive: true }));
  const file = path.join(folder, "usage.ndjson");
  let kept;
  const usage = createUsageLog({ file, append: (...line) => (kept = appendFile(...line)) });
  assert.equal(await hasPhoneOpened(file), false);
  usage.opened("mac");
  await kept;
  assert.equal(await hasPhoneOpened(file), false);
  usage.opened("phone");
  await kept;
  assert.equal(await hasPhoneOpened(file), true);
});
