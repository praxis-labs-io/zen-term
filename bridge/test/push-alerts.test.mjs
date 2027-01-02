import assert from "node:assert/strict";
import { test } from "node:test";
import { applyEvent, fromSnapshot, listView } from "../model.mjs";
import { AlertRule } from "../push/alerts.mjs";

const LAUNCH = 1_800_000_000_000;
const SECOND = 1000;
const MINUTE = 60 * SECOND;
const UNSEEN = { "zen.turn-unseen": "true" };

const shell = (address, more = {}) => ({
  address,
  name: `agent ${address.split("/").at(-1)}`,
  argv: ["/bin/zsh"],
  cwd: "/code",
  labels: {},
  state: "live",
  reported: false,
  created_ms: LAUNCH - 60 * MINUTE,
  status_ms: null,
  foreground: { name: "zsh", argv: ["zsh"], cwd: "/code", shell: true },
  ...more,
});
const agent = (address, state, since, more = {}) =>
  shell(address, {
    reported: true,
    status: { state },
    status_ms: since,
    foreground: { name: "claude", argv: ["claude"], cwd: "/code" },
    ...more,
  });
const desk = (state) => ({ id: "m1", name: "desk", state });

function launched(terminals, machines = []) {
  const rule = new AlertRule();
  let state;
  let seq;
  const alerts = (now, connected = true) =>
    rule.after(listView(state, new Map(), { connected, now }), now).map(({ title, state }) => `${title}: ${state}`);
  const snapshot = (now, terminals, machines = []) => {
    seq = 1;
    state = fromSnapshot({ seq, terminals, machines });
    return alerts(now);
  };
  const event = (now, type, terminal, data) => {
    state = applyEvent(state, { seq: ++seq, type, terminal, data }, now);
    return alerts(now);
  };
  const atLaunch = snapshot(LAUNCH, terminals, machines);
  return {
    atLaunch,
    snapshot,
    event,
    report: (now, terminal, word, more = {}) =>
      event(now, "status", terminal, { status: word && { state: word, ...more }, records: {}, reported: true }),
    label: (now, terminal, labels) => event(now, "labels", terminal, { labels }),
    machine: (now, state) => event(now, "machine", undefined, desk(state)),
    disconnected: (now) => alerts(now, false),
    followTurn: (address) => rule.followTurn(address),
    unwatched: (now, terminal, word) => {
      const data = { status: { state: word }, records: {}, reported: true };
      state = applyEvent(state, { seq: ++seq, type: "status", terminal, data }, now);
    },
  };
}

test("what was already waiting at launch sends nothing, then or later", () => {
  const waiting = [
    agent("t1", "blocked", LAUNCH - MINUTE),
    agent("t2", "error", LAUNCH - MINUTE),
    agent("t3", "done", LAUNCH - MINUTE, { labels: UNSEEN }),
    agent("t4", "working", LAUNCH - MINUTE),
    agent("desk/t5", "blocked", LAUNCH + MINUTE),
  ];
  const { atLaunch, report } = launched(waiting);
  assert.deepEqual(atLaunch, []);
  assert.deepEqual(report(LAUNCH + MINUTE, "t4", "working"), []);
});

test("the empty list before the server answers is not the launch", () => {
  const rule = new AlertRule();
  const view = (terminals, connected) =>
    listView(fromSnapshot({ seq: 1, terminals, machines: [] }), new Map(), { connected, now: LAUNCH });
  assert.deepEqual(rule.after(view([], false), LAUNCH - MINUTE), []);
  assert.deepEqual(rule.after(view([agent("t1", "blocked", LAUNCH - SECOND)], true), LAUNCH), []);
});

test("an agent that blocks, fails or finishes sends one alert each", () => {
  const { report, label } = launched(["t1", "t2", "t3"].map((address) => agent(address, "working", 1)));
  assert.deepEqual(report(LAUNCH + 1, "t1", "blocked"), ["agent t1: Needs You"]);
  assert.deepEqual(report(LAUNCH + 2, "t2", "error"), ["agent t2: Failed"]);
  assert.deepEqual(report(LAUNCH + 3, "t3", "done"), []);
  assert.deepEqual(label(LAUNCH + 4, "t3", UNSEEN), ["agent t3: Done"]);
  assert.deepEqual(report(LAUNCH + 5, "t1", "blocked"), []);
});

test("a repeated report of one block sends nothing, even in other words", () => {
  const { report } = launched([agent("t1", "working", 1)]);
  assert.equal(report(LAUNCH + 1, "t1", "blocked", { kind: "permission", msg: "Bash" }).length, 1);
  assert.deepEqual(report(LAUNCH + MINUTE, "t1", "blocked", { kind: "permission", msg: "Run swift test" }), []);
});

test("an agent that is answered and blocks again sends a second alert", () => {
  const { report } = launched([agent("t1", "blocked", LAUNCH - MINUTE)]);
  assert.deepEqual(report(LAUNCH + 1, "t1", "working"), []);
  assert.deepEqual(report(LAUNCH + 2, "t1", "blocked"), ["agent t1: Needs You"]);
  assert.deepEqual(report(LAUNCH + 3, "t1", "idle"), []);
  assert.deepEqual(report(LAUNCH + 4, "t1", "blocked"), ["agent t1: Needs You"]);
});

test("a second block sends an alert when the work between them was never shown", () => {
  const { report, unwatched } = launched([agent("t1", "working", 1)]);
  assert.equal(report(LAUNCH + 1, "t1", "blocked").length, 1);
  unwatched(LAUNCH + MINUTE, "t1", "working");
  assert.deepEqual(report(LAUNCH + 2 * MINUTE, "t1", "blocked"), ["agent t1: Needs You"]);
});

test("a second helper's block sends an alert, though the agent itself never reports", () => {
  const { event } = launched([shell("t1")]);
  const records = (now, records) => event(now, "status", "t1", { status: null, records, reported: true });
  assert.equal(records(LAUNCH + 1, { one: { state: "blocked" } }).length, 1);
  assert.deepEqual(records(LAUNCH + 2, {}), []);
  assert.equal(records(LAUNCH + 3, { two: { state: "blocked" } }).length, 1);
});

test("an agent whose first report is a block sends an alert, its own or a child record's", () => {
  const { report, event } = launched([shell("t1"), shell("t2")]);
  assert.deepEqual(report(LAUNCH + 1, "t1", "blocked"), ["agent t1: Needs You"]);
  const child = { status: null, records: { task: { state: "blocked" } }, reported: true };
  assert.deepEqual(event(LAUNCH + 2, "status", "t2", child), ["agent t2: Needs You"]);
});

test("a finish read on the Mac is still the same finish", () => {
  const { report, label } = launched([agent("t1", "working", 1)]);
  report(LAUNCH + 1, "t1", "done");
  assert.equal(label(LAUNCH + 2, "t1", UNSEEN).length, 1);
  assert.deepEqual(label(LAUNCH + 3, "t1", {}), []);
  assert.deepEqual(label(LAUNCH + 4, "t1", UNSEEN), []);
  report(LAUNCH + 5, "t1", "working");
  label(LAUNCH + 6, "t1", {});
  assert.deepEqual(report(LAUNCH + 7, "t1", "done"), []);
  assert.deepEqual(label(LAUNCH + 8, "t1", UNSEEN), ["agent t1: Done"]);
});

test("a turn a phone had a say in sends its end, though the agent is in front on the Mac, and only once", () => {
  const { report, label, followTurn } = launched([agent("t1", "working", 1), agent("t2", "done", LAUNCH - MINUTE), agent("t3", "idle", LAUNCH - MINUTE)]);
  followTurn("t1");
  assert.deepEqual(report(LAUNCH + 1, "t1", "done"), ["agent t1: Done"]);
  assert.deepEqual(label(LAUNCH + 2, "t1", UNSEEN), []);
  assert.deepEqual(label(LAUNCH + 3, "t1", {}), []);
  for (const address of ["t2", "t3"]) {
    followTurn(address);
    assert.deepEqual(label(LAUNCH + 4, address, {}), [], "the turn before it is no news");
    assert.deepEqual(report(LAUNCH + 5, address, "working"), []);
    assert.deepEqual(report(LAUNCH + 6, address, "done"), [`agent ${address}: Done`]);
  }
  report(LAUNCH + 7, "t1", "working");
  assert.deepEqual(report(LAUNCH + 8, "t1", "done"), [], "the next turn is the Mac's own");
});

test("a phone's turn that stops for an answer sends both, and one that is stopped sends nothing", () => {
  const { report, followTurn } = launched([agent("t1", "idle", 1)]);
  followTurn("t1");
  report(LAUNCH + 1, "t1", "working");
  assert.deepEqual(report(LAUNCH + 2, "t1", "blocked"), ["agent t1: Needs You"]);
  report(LAUNCH + 3, "t1", "working");
  assert.deepEqual(report(LAUNCH + 4, "t1", "done"), ["agent t1: Done"]);
  report(LAUNCH + 5, "t1", "working");
  followTurn("t1");
  assert.deepEqual(report(LAUNCH + 6, "t1", "idle"), []);
  report(LAUNCH + 7, "t1", "working");
  assert.deepEqual(report(LAUNCH + 8, "t1", "done"), []);
});

test("an agent that answers with a command still running sends its end, and the turn that reads the command sends another", () => {
  const left = { app: "claude-code", msg: "1 shell still running" };
  const helper = agent("t3", "working", 1, { parent: "t1" });
  const { report, label, followTurn } = launched([agent("t1", "working", 1), agent("t2", "working", 1), helper]);
  assert.deepEqual(report(LAUNCH + 1, "t1", "working", left), []);
  assert.deepEqual(label(LAUNCH + 2, "t1", UNSEEN), ["agent t1: Done"]);
  assert.deepEqual(label(LAUNCH + 3, "t1", {}), []);
  assert.deepEqual(report(LAUNCH + 4, "t1", "working"), []);
  assert.deepEqual(report(LAUNCH + 5, "t1", "done"), []);
  assert.deepEqual(label(LAUNCH + 6, "t1", UNSEEN), ["agent t1: Done"]);
  followTurn("t2");
  assert.deepEqual(report(LAUNCH + 7, "t2", "working", left), ["agent t2: Done"]);
  assert.deepEqual(report(LAUNCH + 8, "t2", "working"), []);
  assert.deepEqual(report(LAUNCH + 9, "t2", "done"), ["agent t2: Done"], "the phone asked for what the command found");
  assert.deepEqual(report(LAUNCH + 10, "t3", "working", left), [], "a helper that waits has not stopped");
});

test("a turn that ended before launch sends nothing when its label comes after", () => {
  const { label } = launched([agent("t1", "done", LAUNCH - 1)]);
  assert.deepEqual(label(LAUNCH + 1, "t1", UNSEEN), []);
});

test("a reconnect sends what changed while the bridge was away, and nothing it already sent", () => {
  const { report, disconnected, snapshot } = launched([
    agent("t1", "working", 1),
    agent("t2", "working", 1),
    agent("t3", "working", 1),
  ]);
  report(LAUNCH + 10, "t1", "blocked");
  report(LAUNCH + 10, "t2", "blocked");
  assert.deepEqual(disconnected(LAUNCH + MINUTE), []);
  assert.deepEqual(
    snapshot(LAUNCH + 5 * MINUTE, [
      agent("t1", "blocked", LAUNCH + 8),
      agent("t2", "blocked", LAUNCH + 2 * MINUTE),
      agent("t3", "done", LAUNCH + 2 * MINUTE, { labels: UNSEEN }),
      agent("t4", "blocked", LAUNCH + 3 * MINUTE, { created_ms: LAUNCH + 2 * MINUTE }),
    ]).sort(),
    ["agent t2: Needs You", "agent t3: Done", "agent t4: Needs You"],
  );
});

test("a machine that comes back sends only what changed while it was away", () => {
  const { report, machine, event } = launched(
    [agent("desk/t1", "working", 1), agent("desk/t2", "working", 1), agent("desk/t3", "working", 1)],
    [desk("connected")],
  );
  report(LAUNCH + 1, "desk/t1", "blocked");
  report(LAUNCH + 1, "desk/t2", "blocked");
  assert.deepEqual(machine(LAUNCH + MINUTE, "unreachable"), []);
  assert.deepEqual(machine(LAUNCH + 10 * MINUTE, "connected"), []);
  const back = (address, state, since, more) =>
    event(LAUNCH + 10 * MINUTE, "created", address, agent(address, state, since, more));
  const clockAhead = 3 * SECOND;
  assert.deepEqual(back("desk/t1", "blocked", LAUNCH + 1 + clockAhead), []);
  assert.deepEqual(back("desk/t2", "blocked", LAUNCH + 4 * MINUTE), ["agent t2: Needs You"]);
  assert.deepEqual(back("desk/t3", "error", LAUNCH + 4 * MINUTE), ["agent t3: Failed"]);
});

test("a machine first reached after launch sends only what began after launch", () => {
  const { machine, event } = launched([], [desk("connecting")]);
  machine(LAUNCH + MINUTE, "connected");
  const first = (address, state, since, more) =>
    event(LAUNCH + MINUTE, "created", address, agent(address, state, since, more));
  assert.deepEqual(first("desk/t1", "blocked", LAUNCH - MINUTE), []);
  assert.deepEqual(first("desk/t2", "done", LAUNCH - MINUTE, { labels: UNSEEN }), []);
  assert.deepEqual(first("desk/t3", "blocked", LAUNCH + 30 * SECOND), ["agent t3: Needs You"]);
});

test("a machine's late word on when a block began does not make it new", () => {
  const { event } = launched([agent("desk/t1", "blocked", LAUNCH - 60 * MINUTE)], [desk("connected")]);
  assert.deepEqual(event(LAUNCH + MINUTE, "created", "desk/t1", agent("desk/t1", "blocked", LAUNCH - MINUTE)), []);
});

test("renaming a machine sends nothing", () => {
  const { report, event } = launched([agent("desk/t1", "working", 1)], [desk("connected")]);
  report(LAUNCH + MINUTE, "desk/t1", "blocked");
  assert.deepEqual(event(LAUNCH + 2 * MINUTE, "removed", "desk/t1", {}), []);
  const renamed = agent("studio/t1", "blocked", LAUNCH + MINUTE);
  assert.deepEqual(event(LAUNCH + 2 * MINUTE, "created", "studio/t1", renamed), []);
});

test("a restarted server that lists a machine's agents late sends nothing twice", () => {
  const { report, snapshot, event } = launched([agent("desk/t1", "working", 1)], [desk("connected")]);
  report(LAUNCH + MINUTE, "desk/t1", "blocked");
  assert.deepEqual(snapshot(LAUNCH + 2 * MINUTE, [], [desk("connecting")]), []);
  const listed = agent("desk/t1", "blocked", LAUNCH + MINUTE);
  assert.deepEqual(event(LAUNCH + 3 * MINUTE, "created", "desk/t1", listed), []);
});

const ended = (exitCode, more = {}) => ({ reason: "exited", exit_code: exitCode, signal: null, finished_ms: LAUNCH + 2, ...more });

test("an agent that crashes sends one alert, whatever it was doing", () => {
  const { report, event } = launched([agent("t1", "working", 1), agent("t2", "blocked", 1), agent("t3", "idle", 1)]);
  for (const [address, end] of [["t1", ended(1)], ["t2", ended(137)], ["t3", ended(null, { signal: 11 })]]) {
    assert.deepEqual(report(LAUNCH + 1, address, null), []);
    assert.deepEqual(event(LAUNCH + 2, "finished", address, end), [`agent ${address}: Failed`]);
    assert.deepEqual(event(LAUNCH + 3, "labels", address, { labels: {} }), []);
    assert.deepEqual(event(LAUNCH + 4, "removed", address, {}), []);
  }
});

test("an agent that ends well, or that someone ended, sends nothing", () => {
  const ends = [ended(0), ended(130), ended(1, { ended_by_user: "close" }), ended(1, { reason: "killed" }), ended(null, { signal: 15 })];
  for (const end of ends) {
    const { report, event } = launched([agent("t1", "working", 1)]);
    report(LAUNCH + 1, "t1", null);
    assert.deepEqual(event(LAUNCH + 2, "finished", "t1", end), [], JSON.stringify(end));
  }
});

test("an agent that said it failed and then exits sends no second alert", () => {
  const { report, event } = launched([agent("t1", "working", 1)]);
  assert.deepEqual(report(LAUNCH + 1, "t1", "error"), ["agent t1: Failed"]);
  report(LAUNCH + 2, "t1", null);
  assert.deepEqual(event(LAUNCH + 3, "finished", "t1", ended(1)), []);
});

test("a process that fails sends nothing, and neither does a crash from before launch", () => {
  const crashed = agent("t2", null, null, { status: null, state: "finished", ...ended(1), finished_ms: LAUNCH - 1 });
  const { atLaunch, event } = launched([shell("t1", { foreground: { name: "make", argv: ["make"] } }), crashed]);
  assert.deepEqual(atLaunch, []);
  assert.deepEqual(event(LAUNCH + 2, "finished", "t1", ended(2)), []);
});

test("a crash while the bridge was away sends its alert when it comes back", () => {
  const { disconnected, snapshot } = launched([agent("t1", "working", 1)]);
  disconnected(LAUNCH + 1);
  const crashed = agent("t1", null, null, { status: null, state: "finished", foreground: null, ...ended(1) });
  assert.deepEqual(snapshot(LAUNCH + MINUTE, [crashed]), ["agent t1: Failed"]);
  assert.deepEqual(snapshot(LAUNCH + 2 * MINUTE, [crashed]), []);
});

test("an alert says what the agent asks, or why it failed", () => {
  const rule = new AlertRule();
  const viewOf = (terminal) => {
    const state = fromSnapshot({ seq: 1, terminals: [terminal], machines: [] });
    return listView(state, new Map(), { connected: true, now: LAUNCH });
  };
  rule.after(viewOf(agent("t1", "working", 1)), LAUNCH);
  const asked = { status: { state: "blocked", kind: "permission", msg: "Bash: swift test" }, name: "Settings redesign" };
  assert.deepEqual(rule.after(viewOf(agent("t1", "blocked", LAUNCH + 1, asked)), LAUNCH + 1), [
    { address: "t1", title: "Settings redesign", state: "Needs You", place: "", detail: "Permission: Bash: swift test" },
  ]);
  const why = (terminal) => rule.after(viewOf(terminal), LAUNCH + 9).map(({ detail }) => detail);
  assert.deepEqual(why(agent("t1", "error", LAUNCH + 2, { status: { state: "error", msg: "Overloaded" } })), ["Overloaded"]);
  rule.after(viewOf(agent("t1", "working", LAUNCH + 3)), LAUNCH + 3);
  assert.deepEqual(why(agent("t1", null, null, { status: null, state: "finished", foreground: null, ...ended(137) })), ["Exit 137"]);
});

test("a title that is a command or a path gives way to the program's name", () => {
  const titled = (title) => {
    const { snapshot } = launched([agent("t1", "working", 1, { name: null, title })]);
    return snapshot(LAUNCH + 1, [agent("t1", "blocked", LAUNCH + 1, { name: null, title })]);
  };
  for (const title of ["~/code/secret", "/code/secret", "claude fix the login", "env X=1 claude --resume", "someone@build-box", "someone@build-box: code", ""]) {
    assert.deepEqual(titled(title), ["claude: Needs You"], title);
  }
  for (const title of ["Fix the login", "Ask @docs for a review"]) assert.deepEqual(titled(title), [`${title}: Needs You`]);
});
