import assert from "node:assert/strict";
import { setImmediate as turn } from "node:timers/promises";
import { test } from "node:test";
import { act } from "../actions.mjs";
import { readScreen } from "../screen.mjs";

const NOW = 1_000_000;
const blocked = { status: { state: "blocked", kind: "permission" } };
const codex = { status: null, foreground: { name: "codex" } };
const EDGE = "─".repeat(40);
const PROMPT = `${EDGE}\n Bash command\n Do you want to proceed?\n ❯ 1. Yes`;
const EMPTY = `⏺ Interrupted\n${EDGE}\n❯ \n${EDGE}\n  manual mode on`;

function fakeServer(record = {}, { screens = ["Allow?"], answers = {}, queue } = {}) {
  const typed = [];
  let reads = 0;
  const call = async (method, params) => {
    if (method === "terminal.get") return { state: "live", argv: ["claude"], status: { state: "idle" }, ...record };
    if (method === "terminal.read") return { text: screens[Math.min(reads++, screens.length - 1)], complete: true };
    typed.push([method, params]);
    if (answers[method] instanceof Error) throw answers[method];
    return answers[method] ?? {};
  };
  return { typed, act: (request) => act(call, { terminal: "t1", ...request }, { now: NOW, queue }), read: () => readScreen(call, "t1") };
}

test("a key answers the prompt the person read", async () => {
  const server = fakeServer(blocked);
  const { mark } = await server.read();
  await server.act({ action: "key", key: "1", mark });
  assert.deepEqual(server.typed, [["terminal.keys", { terminal: "t1", keys: ["1"], force: true }]]);
});

test("a prompt that changed, or was never read, is not answered", async () => {
  const server = fakeServer(blocked, { screens: ["Allow ls?", "Allow rm?"] });
  const { mark } = await server.read();
  await assert.rejects(server.act({ action: "key", key: "1", mark }), { kind: "changed" });
  await assert.rejects(server.act({ action: "key", key: "1" }), { kind: "changed" });
  assert.deepEqual(server.typed, []);
});

test("no key is sent while someone types at the Mac, because the server would hold it past the check", async () => {
  const typing = fakeServer({ ...blocked, last_typed: { ms: NOW - 3_500 } });
  await assert.rejects(typing.act({ action: "key", key: "1", mark: (await typing.read()).mark }), { kind: "typing" });
  assert.deepEqual(typing.typed, []);
  const stopped = fakeServer({ ...blocked, last_typed: { ms: NOW - 4_500 } });
  await stopped.act({ action: "key", key: "1", mark: (await stopped.read()).mark });
  assert.equal(stopped.typed.length, 1);
});

test("a message never reaches a blocked agent, and never forces its way into another", async () => {
  const waiting = fakeServer(blocked);
  await assert.rejects(waiting.act({ action: "message", text: "go on", mark: (await waiting.read()).mark }), { kind: "blocked" });
  assert.deepEqual(waiting.typed, []);
  const idle = fakeServer({}, { answers: { "terminal.send": { queued: true } } });
  assert.deepEqual(await idle.act({ action: "message", text: "go on" }), { queued: true, said: "Queued. It goes in once the draft at the Mac is sent or cleared." });
  assert.deepEqual(idle.typed, [["terminal.send", { terminal: "t1", text: "go on", queue: true }]]);
});

test("an agent that never says it is blocked needs an unchanged screen for a message too", async () => {
  const server = fakeServer(codex);
  await assert.rejects(server.act({ action: "message", text: "go on" }), { kind: "changed" });
  const { mark } = await server.read();
  await server.act({ action: "message", text: "go on", mark });
  await server.act({ action: "key", key: "enter", mark });
  assert.deepEqual(server.typed.map(([method, { force }]) => [method, force]), [["terminal.send", undefined], ["terminal.keys", false]]);
});

test("the answer that takes two keys presses both at once, and no other pair is taken", async () => {
  const server = fakeServer(blocked);
  const { mark } = await server.read();
  await assert.rejects(server.act({ action: "key", key: "down enter", mark }), { kind: "invalid" });
  await server.act({ action: "key", key: "right enter", mark });
  assert.deepEqual(server.typed, [["terminal.keys", { terminal: "t1", keys: ["right", "enter"], force: true }]]);
});

test("an agent at work takes no key", async () => {
  const server = fakeServer({ status: { state: "working" } });
  await assert.rejects(server.act({ action: "key", key: "enter", mark: (await server.read()).mark }), { kind: "not_waiting" });
  assert.deepEqual(server.typed, []);
});

test("nothing is typed into a shell, a process or a password prompt", async () => {
  const shell = { status: null, reported: true, foreground: { name: "zsh", shell: true } };
  const password = { status: { state: "idle" }, foreground: { name: "sudo", password_input: true } };
  for (const [record, kind] of [[shell, "not_agent"], [{ status: null, foreground: { name: "psql" } }, "not_agent"], [password, "password"]]) {
    const server = fakeServer(record);
    const { mark } = await server.read();
    await assert.rejects(server.act({ action: "message", text: "rm -rf /", mark }), { kind });
    await assert.rejects(server.act({ action: "key", key: "enter", mark }), { kind });
    assert.deepEqual(server.typed, []);
  }
});

test("an answer that never came says it may have arrived", async () => {
  const lost = fakeServer({}, { answers: { "terminal.send": Object.assign(new Error("terminal.send did not answer"), { kind: "timed_out" }) } });
  await assert.rejects(lost.act({ action: "message", text: "go on" }), { kind: "timed_out", message: /may have arrived/ });
});

test("Stop and End say what happened", async () => {
  const server = fakeServer({}, { answers: { "terminal.interrupt": { outcome: "still_working", key: "esc" } } });
  assert.deepEqual(await server.act({ action: "stop" }), { outcome: "still_working", said: "It is still working. Stop it again, or end it.", isBrief: false });
  await server.act({ action: "end" });
  assert.deepEqual(server.typed.at(-1), ["terminal.kill", { terminal: "t1", by_user: true }]);
});

test("Stop on a prompt is an answer, so it needs the mark of the prompt the person read", async () => {
  const server = fakeServer(blocked, { screens: ["Allow ls?", "Allow rm?"], answers: { "terminal.interrupt": { outcome: "stopped" } } });
  const { mark } = await server.read();
  await assert.rejects(server.act({ action: "stop", mark }), { kind: "changed" });
  await assert.rejects(server.act({ action: "stop" }), { kind: "changed" });
  assert.deepEqual(server.typed, []);
  const { mark: now } = await server.read();
  assert.deepEqual(await server.act({ action: "stop", mark: now }), { outcome: "stopped", said: "Stopped.", isBrief: true });
});

test("anything outside the actions and keys it names is refused", async () => {
  const server = fakeServer(blocked);
  const { mark } = await server.read();
  const refused = [
    { action: "key", key: "ctrl+d", mark }, { action: "machine.exec" }, { action: "constructor" }, {},
    { action: "end", terminal: "" }, { action: "message", text: "  " },
  ];
  for (const request of refused) await assert.rejects(server.act(request), { kind: "invalid" });
  assert.deepEqual(server.typed, []);
});

function claude(t, after, { kind = "permission", prompt = PROMPT, send = {}, ...given } = {}) {
  t.mock.timers.enable({ apis: ["setTimeout", "Date"], now: NOW });
  const did = [];
  let looks = 0;
  const seen = () => after[Math.min(looks, after.length - 1)];
  const call = async (method, params) => {
    const escaped = did.length > 0;
    if (method === "terminal.get") {
      const state = escaped ? seen().state : "blocked";
      return { state: "live", argv: ["claude"], status: { state, kind, app: "claude-code" }, ...given };
    }
    if (method === "terminal.read") return { text: escaped ? seen().text : prompt, complete: true };
    did.push([method, params]);
    if (method === "terminal.send" && send instanceof Error) throw send;
    return method === "terminal.send" ? send : {};
  };
  return {
    did,
    methods: () => did.map(([method]) => method),
    looks: () => looks,
    async reply(request) {
      const { mark } = await readScreen(call, "t1");
      let ended = false;
      const done = act(call, { action: "reply", terminal: "t1", text: "use pnpm", mark, ...request }, { now: NOW }).finally(() => { ended = true; });
      done.catch(() => {});
      for (let waits = 0; waits < 200 && !ended; waits++) {
        for (let turns = 0; turns < 5; turns++) await turn();
        if (ended) break;
        if (did.length > 0) looks++;
        t.mock.timers.tick(50);
      }
      return done;
    },
  };
}

const failed = (kind) => Object.assign(new Error("It is waiting"), { kind });

for (const kind of ["permission", "question"]) {
  test(`a reply to a ${kind} turns the prompt down, then goes in once as an ordinary message`, async (t) => {
    const agent = claude(t, [{ state: "blocked", text: PROMPT }, { state: "blocked", text: PROMPT }, { state: "idle", text: EMPTY }], { kind });
    assert.deepEqual(await agent.reply(), { queued: false, said: "The prompt was turned down. Sent.", isBrief: true });
    assert.deepEqual(agent.did, [
      ["terminal.keys", { terminal: "t1", keys: ["esc"], force: true }],
      ["terminal.keys", { terminal: "t1", keys: ["ctrl+u"] }],
      ["terminal.send", { terminal: "t1", text: "use pnpm", queue: true, set_aside: "ctrl+s" }],
    ]);
  });
}

test("a reply waits for the empty input box, and does not join a message put back in it", async (t) => {
  const box = (typed) => ({ state: "idle", text: EMPTY.replace("❯ ", `❯ ${typed}`) });
  const cleared = claude(t, [{ state: "idle", text: PROMPT }, box("an earlier message"), { state: "idle", text: EMPTY }]);
  await cleared.reply();
  assert.deepEqual(cleared.methods(), ["terminal.keys", "terminal.keys", "terminal.send"]);
  assert.equal(cleared.looks(), 2);
  t.mock.timers.reset();
  const left = claude(t, [box("an earlier message")]);
  await assert.rejects(left.reply(), { kind: "turned_down", message: /turned down, but your message was not sent\. The agent's input box has other text in it/ });
  assert.deepEqual(left.methods(), ["terminal.keys"]);
});

test("text already in the input box under a prompt keeps the prompt, because a reply would join it", async (t) => {
  const under = (typed) => `${PROMPT}\n Send or clear your message to answer\n${EDGE}\n❯ ${typed}\n${EDGE}\n  manual mode on`;
  const agent = claude(t, [{ state: "idle", text: EMPTY }], { prompt: under("half a thought") });
  await assert.rejects(agent.reply(), { kind: "input", message: /would join/ });
  assert.deepEqual(agent.did, []);
  t.mock.timers.reset();
  const empty = claude(t, [{ state: "idle", text: EMPTY }], { prompt: under("") });
  await empty.reply();
  assert.deepEqual(empty.methods(), ["terminal.keys", "terminal.keys", "terminal.send"]);
});

test("over a half-written message only Escape is pressed, because any other key goes into it", async () => {
  const under = (typed) => `${PROMPT}\n Send or clear your message to answer\n${EDGE}\n❯ ${typed}\n${EDGE}\n  manual mode on`;
  const record = { state: "live", argv: ["claude"], status: { state: "blocked", kind: "permission", app: "claude-code" } };
  const pressed = async (typed, key) => {
    const did = [];
    const call = async (method, params) => {
      if (method === "terminal.get") return record;
      if (method === "terminal.read") return { text: under(typed), complete: true };
      did.push(params.keys[0]);
      return {};
    };
    const { mark } = await readScreen(call, "t1");
    await act(call, { action: "key", terminal: "t1", key, mark }, { now: NOW }).catch((error) => did.push(error.kind));
    return did;
  };
  assert.deepEqual(await pressed("half a thought", "1"), ["input"]);
  assert.deepEqual(await pressed("half a thought", "enter"), ["input"]);
  assert.deepEqual(await pressed("half a thought", "esc"), ["esc"]);
  assert.deepEqual(await pressed("", "1"), ["1"]);
});

test("a reply that never sees the prompt go sends nothing, and gives up in seconds", async (t) => {
  const agent = claude(t, [{ state: "blocked", text: PROMPT }]);
  await assert.rejects(agent.reply(), { kind: "still_waiting", message: /still waiting.*not sent/ });
  assert.deepEqual(agent.methods(), ["terminal.keys"]);
  assert.ok(Date.now() - NOW <= 5_000);
});

test("when Escape landed and the message did not, it says so", async (t) => {
  for (const [kind, message] of [
    ["blocked", /turned down, but your message was not sent.*waiting for another answer/],
    ["not_found", /turned down, but your message was not sent\. It is waiting/],
    ["timed_out", /turned down, but no answer came back for your message, so it may have arrived/],
    ["disconnected", /may have arrived/],
  ]) {
    const agent = claude(t, [{ state: "idle", text: EMPTY }], { send: failed(kind) });
    await assert.rejects(agent.reply(), { kind: "turned_down", message });
    assert.deepEqual(agent.methods(), ["terminal.keys", "terminal.keys", "terminal.send"]);
    t.mock.timers.reset();
  }
});

test("nothing is pressed for a reply to a prompt that was not read, or while someone types", async (t) => {
  const idle = [{ state: "idle", text: EMPTY }];
  const agent = claude(t, idle);
  await assert.rejects(agent.reply({ mark: "old" }), { kind: "changed" });
  await assert.rejects(agent.reply({ mark: undefined }), { kind: "changed" });
  await assert.rejects(agent.reply({ text: " " }), { kind: "invalid" });
  assert.deepEqual(agent.did, []);
  t.mock.timers.reset();
  const typing = claude(t, idle, { last_typed: { ms: NOW - 3_500 } });
  await assert.rejects(typing.reply(), { kind: "typing" });
  assert.deepEqual(typing.did, []);
});

test("a reply is only for a Claude Code agent at a prompt Escape was seen to turn down", async () => {
  for (const [status, kind] of [
    [{ state: "blocked", kind: "permission", app: "pi" }, "blocked"],
    [{ state: "blocked", kind: "login", app: "claude-code" }, "blocked"],
    [{ state: "idle", app: "claude-code" }, "not_waiting"],
    [null, "not_waiting"],
  ]) {
    const server = fakeServer({ status, foreground: { name: "codex" } });
    const { mark } = await server.read();
    await assert.rejects(server.act({ action: "reply", text: "use pnpm", mark }), { kind });
    assert.deepEqual(server.typed, []);
  }
});

/**
 * A Claude Code whose queue is `waiting`: Up fills its box with it, and Ctrl+U empties the box a line at a time. Its transcript
 * says so once it was read `transcriptLate` times, and never names those `unwritten`. The server goes away once it has pressed
 * the key `breaksAt`, and every other read finds no box while it `isRedrawing`.
 */
function queueing(waiting, { record, box = "", taken = false, unsent = [], stuck = false, typing = false, late = 0, transcriptLate = 0, unreadable = false, breaksAt = null, typesAfterUp = false, unwritten = [], isUpLost = false, isRedrawing = false } = {}) {
  let typed = box;
  let readsUntilDrawn = 0;
  let readsUntilWritten = 0;
  let isTyping = typing;
  let cutUnwritten = false;
  const queued = (list) => list.map((content, index) => ({ id: `q${index}`, content }));
  const before = { waiting: queued(waiting), takenBack: [{ content: "before", timestamp: "1" }], canTakeBack: !waiting.includes(null) };
  let after = before;
  const did = [];
  let isGone = false;
  let hasBox = true;
  const call = async (method, params) => {
    if (isGone) throw Object.assign(new Error("Gone"), { kind: "disconnected" });
    if (method === "terminal.read" && isRedrawing && did.length) hasBox = !hasBox;
    if (method === "terminal.read" && !hasBox) return { text: "⏺ Working", complete: true };
    if (method === "terminal.get") return { argv: ["claude"], status: { state: "working" }, last_typed: { ms: isTyping ? NOW - 1_000 : 0 }, ...record };
    if (method === "terminal.read") return { text: `⏺ Working\n${EDGE}\n❯ ${readsUntilDrawn-- > 0 ? "" : typed}\n${EDGE}\n  auto mode on`, complete: true };
    did.push(method === "terminal.send" ? `send ${params.text}` : [...new Set(params.keys)].join(" "));
    if (method === "terminal.send" && unsent.includes(params.text)) throw Object.assign(new Error("No"), { kind: "exited" });
    if (params.keys?.[0] === "up" && !isUpLost) {
      readsUntilDrawn = late;
      readsUntilWritten = transcriptLate;
      isTyping ||= typesAfterUp;
      const back = waiting.filter((content) => !/^<(task-notification|agent-message|cross-session-message)[ >]/.test(content));
      typed = taken ? "an old prompt" : [...back, ...unwritten].join("\n").replace(/<pasted_content[^]*?<\/pasted_content[^>]*>/g, "[Pasted text #1]");
      after = { ...before, waiting: before.waiting.filter(({ content }) => !taken && !back.includes(content)), takenBack: [...before.takenBack, ...(taken ? [] : back.map((content) => ({ content, timestamp: "2" })))] };
    }
    if (params.keys?.[0] === "ctrl+u") {
      cutUnwritten ||= readsUntilWritten > 0;
      if (!stuck) typed = "";
    }
    isGone = breaksAt !== null && params.keys?.[0] === breaksAt;
    if (isGone) throw Object.assign(new Error("Gone"), { kind: "disconnected" });
    return {};
  };
  const queue = async () => {
    if (isGone) throw Object.assign(new Error("Gone"), { kind: "disconnected" });
    if (unreadable) return null;
    return after !== before && readsUntilWritten-- > 0 ? before : after;
  };
  const take = (id, more = {}) => act(call, { action: "take_back", terminal: "t1", id }, { now: NOW, queue, ...more });
  return { did, take, cutUnwritten: () => cutUnwritten };
}

/** Runs `taking` to its end on a clock that moves only as it waits. */
async function sped(t, taking) {
  t.mock.timers.enable({ apis: ["setTimeout", "Date"], now: NOW });
  let isOver = false;
  const done = taking().finally(() => { isOver = true; });
  done.catch(() => {});
  for (let waits = 0; waits < 400 && !isOver; waits++) {
    for (let turns = 0; turns < 8; turns++) await turn();
    t.mock.timers.tick(50);
  }
  return done;
}

test("a queued message is taken back, and the others wait again in their order", async () => {
  const agent = queueing(["one", '<pasted_content id="a">\ntwo\n</pasted_content id="a">', "three"]);
  assert.deepEqual(await agent.take("q1"), { text: "two\n" });
  assert.deepEqual(agent.did, ["up", "ctrl+u", "send one", "send three"]);
});

test("a pasted message waits again without the tags Claude Code put around it", async () => {
  const agent = queueing(["one", '<pasted_content id="a">\ntwo\n</pasted_content id="a">']);
  await agent.take("q0");
  assert.deepEqual(agent.did, ["up", "ctrl+u", "send two\n"]);
});

test("the box is emptied however late it fills", async () => {
  const agent = queueing(["one", "two"], { late: 2 });
  assert.deepEqual(await agent.take("q0"), { text: "one" });
  assert.deepEqual(agent.did, ["up", "ctrl+u", "send two"]);
});

test("one of two messages with the same words is taken back once", async () => {
  const agent = queueing(["again", "again"]);
  assert.deepEqual(await agent.take("q1"), { text: "again" });
  assert.deepEqual(agent.did, ["up", "ctrl+u", "send again"]);
});

test("a message the agent took first is not taken back, and the earlier prompt Up shows instead is cleared", async () => {
  const late = queueing(["one"], { taken: true });
  assert.deepEqual(await late.take("q0"), { said: "The agent already has this message.", isBrief: true });
  assert.deepEqual(late.did, ["up", "ctrl+u"]);
  const gone = queueing([]);
  assert.deepEqual(await gone.take("q0"), { said: "The agent already has this message.", isBrief: true });
  assert.deepEqual(gone.did, []);
});

test("nothing is pressed when a message could be lost or a key could go elsewhere", async () => {
  const refused = [
    ["picture", ["one", null], {}], ["input", ["one"], { box: "a draft" }], ["typing", ["one"], { typing: true }],
    ["blocked", ["one"], { record: { status: { state: "blocked" } } }], ["password", ["one"], { record: { foreground: { password_input: true } } }],
  ];
  for (const [kind, waiting, more] of refused) {
    const agent = queueing(waiting, more);
    await assert.rejects(agent.take("q0"), { kind }, kind);
    assert.deepEqual(agent.did, [], kind);
  }
});

test("a message that cannot wait again comes back with the one taken back", async () => {
  const agent = queueing(["one", "two"], { unsent: ["two"] });
  assert.deepEqual(await agent.take("q0"), { text: "one\n\ntwo", said: "Another queued message could not be queued again, so it is here too." });
});

test("when the transcript is late, every queued message comes back to the phone and none is queued twice", async (t) => {
  const agent = queueing(["one", '<pasted_content id="a">\ntwo\n</pasted_content id="a">', "three"], { transcriptLate: Infinity });
  const { text, said } = await sped(t, () => agent.take("q1"));
  assert.equal(text, "one\n\ntwo\n\n\nthree");
  assert.match(said, /may already have/);
  assert.deepEqual(agent.did, ["up", "ctrl+u"]);
});

test("nothing is cut from the box before the transcript says what came back", async (t) => {
  const agent = queueing(["one", "two"], { transcriptLate: 20 });
  assert.deepEqual(await sped(t, () => agent.take("q0")), { text: "one" });
  assert.deepEqual(agent.did, ["up", "ctrl+u", "send two"]);
  assert.equal(agent.cutUnwritten(), false);
});

test("a background notice stays queued, so it neither holds a message back nor comes with it", async (t) => {
  const notice = "<task-notification>\n<task-id>b1</task-id>\n</task-notification>";
  assert.deepEqual(await queueing([notice, "one"]).take("q1"), { text: "one" });
  const late = queueing([notice, "one"], { transcriptLate: Infinity });
  assert.equal((await sped(t, () => late.take("q1"))).text, "one");
});

test("what other agents sent stays queued, so it neither holds a message back nor comes with it", async (t) => {
  const others = ['<agent-message from="a1">\nhelper\n</agent-message>', '<cross-session-message from="uds:/s" name="b">\nsession\n</cross-session-message>'];
  const zen = '<zen from="t2">pane</zen>';
  const agent = queueing([...others, "one", zen]);
  assert.deepEqual(await sped(t, () => agent.take("q2")), { text: "one" });
  assert.deepEqual(agent.did, ["up", "ctrl+u", `send ${zen}`]);
  t.mock.timers.reset();
  const late = queueing([...others, "one", zen], { transcriptLate: Infinity });
  assert.equal((await sped(t, () => late.take("q2"))).text, `one\n\n${zen}`);
});

test("when Up did nothing, every message stays queued and none comes to the phone", async (t) => {
  const agent = queueing(["one", "two"], { isUpLost: true });
  await assert.rejects(sped(t, () => agent.take("q0")), { kind: "input", message: "The agent did not give the message back." });
  assert.deepEqual(agent.did, ["up"]);
});

test("a message the transcript does not name yet stays in the box at the Mac", async (t) => {
  const agent = queueing(["one", '<pasted_content id="a">\ntwo\n</pasted_content id="a">'], { transcriptLate: Infinity, unwritten: ["on"] });
  const { text, said } = await sped(t, () => agent.take("q0"));
  assert.equal(text, "one\n\ntwo\n");
  assert.match(said, /so may a newer one/);
  assert.deepEqual(agent.did, ["up"]);
});

test("a box that is drawn again while it is read is still emptied", async (t) => {
  const agent = queueing(["one", "two"], { transcriptLate: Infinity, isRedrawing: true });
  assert.match((await sped(t, () => agent.take("q0"))).said, /may already have/);
  assert.deepEqual(agent.did, ["up", "ctrl+u"]);
});

test("messages that stay in the box at the Mac come to the phone too", async (t) => {
  for (const more of [{ stuck: true }, { breaksAt: "ctrl+u" }, { breaksAt: "up" }, { typesAfterUp: true }]) {
    const agent = queueing(["one", "two"], more);
    const { text, said } = await sped(t, () => agent.take("q0"));
    assert.equal(text, "one\n\ntwo", JSON.stringify(more));
    assert.match(said, /input box at the Mac/);
    assert.ok(!agent.did.some((each) => each.startsWith("send")), "a message sent now would join the text in the box");
    t.mock.timers.reset();
  }
});

test("what someone types at the Mac after Up is not cut", async (t) => {
  const agent = queueing(["one"], { typesAfterUp: true });
  await sped(t, () => agent.take("q0"));
  assert.deepEqual(agent.did, ["up"]);
});

test("a queue that cannot be read is not called empty, and nothing is pressed", async () => {
  const agent = queueing(["one"], { unreadable: true });
  await assert.rejects(agent.take("q0"), { kind: "unread" });
  assert.deepEqual(agent.did, []);
});

test("a message taken back for a phone that has gone waits again", async () => {
  const agent = queueing(["one", "two"]);
  await agent.take("q0", { isHeard: () => false });
  assert.deepEqual(agent.did, ["up", "ctrl+u", "send one", "send two"]);
  const leaves = queueing(["one", "two"]);
  await leaves.take("q0", { isHeard: () => !leaves.did.includes("send two") });
  assert.deepEqual(leaves.did, ["up", "ctrl+u", "send two", "send one"]);
});

test("a phone that goes while the box is emptied leaves every message queued", async (t) => {
  const agent = queueing(["one", "two"], { transcriptLate: Infinity });
  await sped(t, () => agent.take("q0", { isHeard: () => !agent.did.includes("ctrl+u") }));
  assert.deepEqual(agent.did, ["up", "ctrl+u", "send one", "send two"]);
});

test("when the phone has gone and the transcript is late, the messages stay in the box at the Mac", async (t) => {
  const agent = queueing(["one", "two"], { transcriptLate: Infinity });
  await sped(t, () => agent.take("q0", { isHeard: () => false }));
  assert.deepEqual(agent.did, ["up"]);
});

/** A Claude Code with `draft` in its box, the cursor at `cursor`, and the keys that send it or cut a line of it. */
function drafting(draft, { cursor = draft.length, record, queued = false, isStuck = false } = {}) {
  const did = [];
  const press = {
    enter: () => { draft = ""; cursor = 0; },
    "ctrl+u": () => {
      const start = Math.min(draft.lastIndexOf("\n", cursor - 1) + 1, Math.max(0, cursor - 1));
      draft = draft.slice(0, start) + draft.slice(cursor);
      cursor = start;
    },
    "ctrl+k": () => {
      const end = draft.indexOf("\n", cursor);
      draft = draft.slice(0, cursor) + draft.slice(end === -1 ? draft.length : Math.max(end, cursor + 1));
    },
  };
  const call = async (method, params) => {
    if (method === "terminal.get") return { foreground: { name: "claude" }, status: { state: "working", app: "claude-code" }, ...record };
    if (method === "terminal.read") return { text: `⏺ Working\n${EDGE}\n❯ ${draft.split("\n").join("\n  ")}\n${EDGE}\n  auto mode on`, complete: true };
    did.push(method === "terminal.send" ? params : [...new Set(params.keys)].join(" "));
    if (!isStuck) for (const key of params.keys ?? []) press[key]();
    return { queued };
  };
  return { did, left: () => draft, act: (request) => act(call, { terminal: "t1", ...request }, { now: NOW }) };
}

test("a draft cleared at the Mac holds no message back, because Ctrl+U has the server forget it", async () => {
  const cleared = drafting("");
  await cleared.act({ action: "message", text: "go on" });
  assert.deepEqual(cleared.did, ["ctrl+u", { terminal: "t1", text: "go on", queue: true, set_aside: "ctrl+s" }]);
  const typing = drafting("", { record: { last_typed: { ms: NOW - 3_500 } } });
  await typing.act({ action: "message", text: "go on" });
  assert.equal(typing.did.length, 1, "no key goes in under someone's fingers");
});

test("a draft at the Mac is set aside for a message, and a command waits for it", async () => {
  const agent = drafting("half a thought", { queued: true });
  assert.deepEqual(await agent.act({ action: "message", text: "go on" }), { queued: true, said: "Queued. It goes in once nobody has typed at the Mac for a minute." });
  for (const text of ["/compact", "/apps/web:deploy the site"]) assert.match((await agent.act({ action: "message", text })).said, /once the draft at the Mac is sent or cleared/);
  assert.match((await agent.act({ action: "message", text: "/state/pictures/picture-0123456789abcdef.jpg" })).said, /nobody has typed at the Mac for a minute/);
  await agent.act({ action: "message", text: "/code is where it lives\nlook there" });
  assert.deepEqual(agent.did.map(({ set_aside: key }) => key), ["ctrl+s", undefined, undefined, "ctrl+s", "ctrl+s"]);
  assert.equal(agent.left(), "half a thought");
});

test("the draft at the Mac is sent from the phone", async () => {
  const agent = drafting("fix the\ntests");
  assert.deepEqual(await agent.act({ action: "send_typed", typed: "fix the\ntests" }), { said: "Sent.", isBrief: true });
  assert.deepEqual(agent.did, ["enter"]);
});

test("the draft at the Mac is cleared from the phone, wherever its cursor is", async () => {
  const draft = "first line\nsecond line\nthird";
  for (const cursor of [draft.length, 15, 0]) {
    const agent = drafting(draft, { cursor });
    assert.deepEqual(await agent.act({ action: "clear_typed", typed: draft }), { said: "Cleared.", isBrief: true });
    assert.equal(agent.left(), "");
  }
});

test("only the draft the phone showed is sent or cleared, and not while someone types or a prompt waits", async () => {
  for (const action of ["send_typed", "clear_typed"]) {
    for (const [agent, typed, kind] of [
      [drafting("fix the tests now"), "fix the tests", "changed"], [drafting(""), "", "changed"], [drafting("fix"), undefined, "changed"],
      [drafting("fix", { record: { last_typed: { ms: NOW - 3_500 } } }), "fix", "typing"],
      [drafting("fix", { record: { status: { state: "blocked", kind: "permission", app: "claude-code" } } }), "fix", "blocked"],
    ]) {
      await assert.rejects(agent.act({ action, typed }), { kind });
      assert.deepEqual(agent.did, []);
    }
  }
});

test("a draft that stays says so", async (t) => {
  t.mock.timers.enable({ apis: ["setTimeout", "Date"], now: NOW });
  for (const [action, message] of [["send_typed", /still there/], ["clear_typed", /still there/]]) {
    let isOver = false;
    const done = drafting("fix", { isStuck: true }).act({ action, typed: "fix" }).finally(() => { isOver = true; });
    done.catch(() => {});
    for (let waits = 0; waits < 200 && !isOver; waits++) {
      for (let turns = 0; turns < 8; turns++) await turn();
      t.mock.timers.tick(50);
    }
    await assert.rejects(done, { kind: "input", message });
  }
});
