import assert from "node:assert/strict";
import { mkdir, mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import { test } from "node:test";
import { createLastWords, createLatest, lastWordsIn, latestIn } from "../latest.mjs";

const said = (...texts) => ({ kind: "said", blocks: texts.map((text) => ({ kind: "text", text })) });
const did = (text) => ({ kind: "did", text });
const mine = (text, more) => ({ kind: "mine", text, ...more });

test("the latest is the last thing said or done, in one plain line", () => {
  assert.equal(latestIn([mine("Go"), said("**Done.** See [the notes](https://a.b) and `home.mjs`", "More")]), "Done. See the notes and home.mjs");
  assert.equal(latestIn([said("On it"), did("Edited ListScreen.swift +4")]), "Edited ListScreen.swift +4");
  assert.equal(latestIn([said("Ready.\nIt has two parts.")]), "Ready.");
  assert.equal(latestIn([{ kind: "said", blocks: [{ kind: "code", text: "npm test" }, { kind: "text", text: "Run that" }] }]), "Run that");
  assert.equal(latestIn([said("x".repeat(500))]).length, 161);
  assert.equal(latestIn([]), null);
});

test("what the person wrote says so, and what is queued has not happened", () => {
  assert.equal(latestIn([said("Ready"), mine("Ship it")]), "You: Ship it");
  assert.equal(latestIn([said("Ready"), mine("Ship it", { status: "Queued" })]), "Ready");
});

test("an agent's last words are its first paragraph, and none when it did something else last", () => {
  assert.equal(lastWordsIn([did("Ran a command"), said("**Done.** It has\ntwo lines", "More")]), "Done. It has\ntwo lines");
  assert.equal(lastWordsIn([said("On it"), did("Ran a command")]), null);
  assert.equal(lastWordsIn([said("Ready"), mine("Ship it", { status: "Queued" })]), "Ready");
  assert.equal(lastWordsIn([said("x".repeat(500))]).length, 301);
  assert.equal(lastWordsIn([]), null);
});

/** Agents whose transcripts say `words`, each in a process of its own. */
async function agents(t, words) {
  const folder = await mkdtemp(path.join(tmpdir(), "latest-"));
  t.after(() => rm(folder, { recursive: true }));
  await mkdir(path.join(folder, "sessions"));
  await mkdir(path.join(folder, "projects/-code"), { recursive: true });
  const say = async (address, text) => {
    const pid = Number(address.slice(1));
    const sessionId = `00000000-0000-4000-8000-${address.slice(1).padStart(12, "0")}`;
    await writeFile(path.join(folder, `sessions/${pid}.json`), JSON.stringify({ pid, sessionId }));
    await writeFile(path.join(folder, `projects/-code/${sessionId}.jsonl`), JSON.stringify({ uuid: "u", type: "assistant", message: { content: [{ type: "text", text }] } }));
  };
  for (const [address, text] of Object.entries(words)) await say(address, text);
  const asked = [];
  let time = 100_000;
  let changes = 0;
  const call = async (_, { terminal }) => {
    asked.push(terminal);
    return { status: { app: "claude-code" }, foreground: { pid: Number(terminal.slice(1)) } };
  };
  const latest = createLatest({ call, folder }, { onChange: () => (changes += 1), now: () => time });
  const look = async (after, ...rows) => {
    time += after;
    asked.length = 0;
    await latest.look(rows);
    return [...asked];
  };
  return { folder, call, look, say, lines: () => Object.fromEntries(latest.lines), changes: () => changes };
}
const row = (address, more) => ({ address, machine: null, offline: false, state: "working", stateSince: 1, ...more });

test("an agent at work is read every 5 seconds, and a change is told", async (t) => {
  const { look, say, lines, changes } = await agents(t, { t1: "One" });
  assert.deepEqual(await look(0, row("t1")), ["t1"]);
  assert.deepEqual([lines(), changes()], [{ t1: "One" }, 1]);
  assert.deepEqual(await look(4_000, row("t1")), []);
  await look(1_000, row("t1"));
  assert.equal(changes(), 1, "the same line is no news");
  await say("t1", "Two things");
  await look(5_000, row("t1"));
  assert.deepEqual([lines(), changes()], [{ t1: "Two things" }, 2]);
});

test("one that rests is read as it stops and once more, because its last words come late", async (t) => {
  const { look } = await agents(t, { t1: "One" });
  const rests = row("t1", { state: "done", stateSince: 2 });
  await look(0, row("t1"));
  assert.deepEqual(await look(1_000, rests), ["t1"]);
  assert.deepEqual(await look(5_000, rests), ["t1"]);
  assert.deepEqual(await look(60_000, rests), []);
});

test("another machine is asked less often, and one that is away not at all", async (t) => {
  const { look } = await agents(t, { t1: "One" });
  const away = row("t1", { machine: "desk" });
  await look(0, away);
  assert.deepEqual(await look(5_000, away), []);
  assert.deepEqual(await look(10_000, away), ["t1"]);
  assert.deepEqual(await look(60_000, { ...away, offline: true }), []);
});

test("an agent that is gone is forgotten", async (t) => {
  const { look, lines } = await agents(t, { t1: "One", t2: "Two" });
  await look(0, row("t1"), row("t2"));
  await look(5_000, row("t2"));
  assert.deepEqual(lines(), { t2: "Two" });
});

test("last words that come late are waited for, and an agent without any is not waited for long", async (t) => {
  const { folder, call, say } = await agents(t, { t1: "" });
  let time = 0;
  const lastWords = createLastWords({ call, folder }, {
    now: () => time,
    pause: async (ms) => {
      time += ms;
      if (time === 900) await say("t1", "The docs are ready.");
    },
  });
  assert.equal(await lastWords("t1"), "The docs are ready.");
  assert.equal(time, 900);
  await say("t2", "");
  assert.equal(await lastWords("t2"), null);
  assert.equal(time, 3_900);
  const other = createLastWords({ call: async () => ({ status: { app: "pi" }, foreground: { pid: 1 } }), folder });
  assert.equal(await other("t1"), null);
});
