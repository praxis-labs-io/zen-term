import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";
import { home } from "../home.mjs";
import { applyEvent, blockedStatus, fromSnapshot, isTurnOver, listView, workspacesIn } from "../model.mjs";

const terminal = (address, more = {}) => ({
  address,
  argv: ["/bin/zsh"],
  cwd: "/code",
  labels: {},
  state: "live",
  created_ms: 1,
  reported: false,
  ...more,
});
const agent = (address, state, more = {}) =>
  terminal(address, { reported: true, status: { state }, foreground: { name: "claude", argv: ["claude"], cwd: "/code" }, ...more });
const stateOf = (...terminals) => fromSnapshot({ seq: 10, terminals, machines: [] });
const NOW = 10_000_000;
const view = (state) => listView(state, new Map(), { connected: true, here: "air", now: NOW });

test("an event at or below the snapshot's seq changes nothing", () => {
  const state = stateOf(terminal("t1"));
  assert.equal(applyEvent(state, { seq: 10, type: "removed", terminal: "t1", data: {} }), state);
});

test("a finished event ends the terminal and drops its foreground", () => {
  const state = applyEvent(stateOf(agent("t1", "working")), {
    seq: 11, type: "finished", terminal: "t1", data: { reason: "exited", exit_code: 2 },
  });
  const ended = state.terminals.get("t1");
  assert.equal(ended.state, "finished");
  assert.equal(ended.foreground, null);
  assert.equal(ended.exit_code, 2);
});

test("only live terminals and failures from the last hour are listed", () => {
  const ended = (address, more) =>
    terminal(address, { state: "finished", reason: "exited", exit_code: 1, finished_ms: NOW - 60_000, ...more });
  const { processes, agents, shells } = view(stateOf(
    ended("t1"),
    ended("t2", { exit_code: 0 }),
    ended("t3", { exit_code: 130 }),
    ended("t4", { reason: "killed" }),
    ended("t5", { ended_by_user: "keys" }),
    ended("t6", { finished_ms: NOW - 2 * 60 * 60 * 1000 }),
    ended("t7", { reported: true }),
    ended("t8", { exit_code: null, signal: 11 }),
    ended("t9", { exit_code: null, signal: 15 }),
  ));
  assert.deepEqual(processes.map(({ address, failed }) => [address, failed.exitCode, failed.signal]), [
    ["t1", 1, null], ["t7", 1, null], ["t8", null, 11],
  ]);
  assert.deepEqual([...agents, ...shells], []);
});

test("a failure is listed while it still says something: not a stop, a run whose helper is gone, or one that ran again", () => {
  const ended = (address, more) =>
    terminal(address, { state: "finished", reason: "exited", exit_code: 1, finished_ms: NOW - 60_000, ...more });
  const named = (name, created, more) => ({ name, created_ms: created, ...more });
  const listed = (...terminals) => view(stateOf(agent("t1", "working"), ...terminals)).processes.filter(({ failed }) => failed).map(({ address }) => address);
  assert.deepEqual(listed(ended("t2", { exit_code: 143 }), ended("t3", { exit_code: 139 })), ["t3"]);
  assert.deepEqual(listed(ended("t2", { parent: "t1" }), ended("t3", { parent: "t9" }), ended("t4", { parent: "t2" })), ["t2"]);
  assert.deepEqual(listed(ended("t3", { parent: "t9", reported: true })), ["t3"], "an agent that outlived its parent still crashed");
  assert.deepEqual(listed(ended("t2", named("tests", 1, { parent: "t1" })), ended("t3", named("tests", 2, { parent: "t1" }))), ["t3"]);
  assert.deepEqual(listed(ended("t2", named("tests", 1)), ended("t3", named("tests", 2, { exit_code: 0 }))), []);
  assert.deepEqual(listed(ended("t2", named("server", 1)), terminal("t3", named("server", 2))), []);
  assert.deepEqual(listed(ended("t2", named("tests", 1, { parent: "t1" })), ended("t3", named("tests", 2))), ["t2", "t3"], "another program's run");
  assert.deepEqual(listed(ended("t2", named("tests", 1, { labels: { "zen.workspace": "a" } })), ended("t3", named("tests", 2, { labels: { "zen.workspace": "b" } }))), ["t2", "t3"]);
  assert.deepEqual(listed(ended("t2", named("tests", 1)), ended("desk/t3", named("tests", 2))), ["t2", "desk/t3"]);
  assert.deepEqual(listed(ended("t2", { created_ms: 1 }), ended("t3", { created_ms: 2 })), ["t2", "t3"], "no name to run again under");
});

test("a terminal with no labels at all does not take the list down", () => {
  const bare = { labels: null, name: "tests" };
  const { processes } = view(stateOf(terminal("t1", bare), terminal("desk/t2", { ...bare, state: "finished", reason: "exited", exit_code: 0, finished_ms: NOW })));
  assert.deepEqual(processes.map(({ address }) => address), ["t1"]);
});

test("a run on another machine is listed while the helper there runs", () => {
  const state = fromSnapshot({
    seq: 1,
    terminals: [agent("desk/t1", "working"), terminal("desk/t2", { parent: "a/t1", state: "finished", reason: "exited", exit_code: 1, finished_ms: NOW })],
    machines: [{ id: "a", name: "desk", state: "connected" }],
  });
  assert.deepEqual(view(state).processes.map(({ address }) => address), ["desk/t2"]);
});

test("a state's age starts when its word changes, not at each report", () => {
  const report = (seq, state) => ({ seq, type: "status", terminal: "t1", data: { status: { state } } });
  let state = applyEvent(stateOf(agent("t1", "working", { status_ms: 5 })), report(11, "working"), 50);
  assert.equal(state.terminals.get("t1").status_ms, 5);
  state = applyEvent(state, report(12, "blocked"), 60);
  assert.equal(state.terminals.get("t1").status_ms, 60);
});

test("rows from a machine that is not connected are offline", () => {
  const state = fromSnapshot({
    seq: 1,
    terminals: [terminal("t1"), terminal("desk/t1"), terminal("laptop/t1")],
    machines: [{ id: "a", name: "desk", state: "connected" }, { id: "b", name: "laptop", state: "unreachable" }],
  });
  assert.deepEqual(view(state).processes.map(({ address, offline }) => [address, offline]),
    [["t1", false], ["desk/t1", false], ["laptop/t1", true]]);
});

test("a state on another machine has no age until it changes here", () => {
  const state = stateOf(agent("desk/t1", "working", { status_ms: 5 }), agent("t1", "working", { status_ms: 5 }));
  assert.deepEqual([...state.terminals.values()].map((each) => each.status_ms), [null, 5]);
  const changed = applyEvent(state, { seq: 11, type: "status", terminal: "desk/t1", data: { status: { state: "blocked" } } }, 60);
  assert.equal(changed.terminals.get("desk/t1").status_ms, 60);
});

test("a removed machine leaves by its id after a rename", () => {
  let state = fromSnapshot({ seq: 1, terminals: [], machines: [{ id: "m", name: "air", state: "connected" }] });
  state = applyEvent(state, { seq: 2, type: "machine", machine: "desk", data: { id: "m", name: "desk", state: "connected" } });
  assert.deepEqual([...state.machines.values()].map((machine) => machine.name), ["desk"]);
  state = applyEvent(state, { seq: 3, type: "machine", machine: "desk", data: { id: "m", name: "desk", state: "removed" } });
  assert.equal(state.machines.size, 0);
});

test("a finished turn is done only until someone sees it", () => {
  const { agents } = view(stateOf(
    agent("t1", "done"),
    agent("t2", "done", { labels: { "zen.turn-unseen": "true" } }),
  ));
  assert.deepEqual(agents.map(({ address, state }) => [address, state]), [["t1", "idle"], ["t2", "done"]]);
});

test("Codex is an agent with no state, and a shell is not a process", () => {
  const shown = view(stateOf(
    terminal("t1", { foreground: { name: "codex", argv: ["codex"], cwd: "/" } }),
    terminal("t2", { foreground: { name: "zsh", argv: ["zsh"], cwd: "/", shell: true } }),
    terminal("t3", { foreground: { name: "pnpm", argv: ["pnpm", "dev"], cwd: "/" } }),
  ));
  assert.deepEqual(shown.agents.map(({ state }) => state), ["unknown"]);
  assert.deepEqual(shown.shells.map(({ address }) => address), ["t2"]);
  assert.deepEqual(shown.processes.map(({ program }) => program), ["pnpm"]);
});

test("a pane whose agent quit is what runs in it now", () => {
  const quit = { reported: true, status: null, records: {} };
  const shown = view(stateOf(
    terminal("t1", { ...quit, foreground: { name: "zsh", argv: ["zsh"], cwd: "/", shell: true } }),
    terminal("t2", { ...quit, foreground: { name: "vim", argv: ["vim"], cwd: "/" } }),
  ));
  assert.deepEqual([shown.agents, shown.shells.length, shown.processes.length], [[], 1, 1]);
});

test("a blocked child record blocks only a terminal with no report of its own", () => {
  const records = { a: { state: "blocked", kind: "question" }, b: { state: "blocked", kind: "permission" } };
  assert.equal(blockedStatus({ records }).kind, "permission");
  assert.equal(blockedStatus({ status: { state: "working" }, records }), null);
});

test("a turn is over on every example the core's rule is tested with", async () => {
  const examples = new URL("../../core/crates/zenterm-core/src/agents/turn_over_examples.json", import.meta.url);
  const { measured, made_up: madeUp } = JSON.parse(await readFile(examples, "utf8"));
  assert.ok(measured.length && madeUp.length);
  for (const example of [...measured, ...madeUp]) {
    const status = { state: "working", app: example.app, msg: example.message };
    const parent = example.has_parent ? "t9" : undefined;
    assert.equal(isTurnOver({ status, parent }), example.is_turn_over, JSON.stringify(example));
  }
  assert.equal(isTurnOver({ status: { state: "blocked", app: "claude-code", msg: "1 shell still running" } }), false);
});

test("an agent that left a command running is done from then, and one that an agent started still works", () => {
  const status = { state: "working", app: "claude-code", msg: "1 shell still running" };
  const labels = { "zen.turn-unseen": "true" };
  const before = stateOf(agent("t1", "working", { status_ms: 5, labels }), agent("t2", "working", { status_ms: 5, parent: "t1" }));
  const after = ["t1", "t2"].reduce(
    (state, terminal, at) => applyEvent(state, { seq: 11 + at, type: "status", terminal, data: { status } }, 50), before);
  assert.deepEqual(view(after).agents.map(({ state, stateSince }) => [state, stateSince]), [["done", 50], ["working", 5]]);
  const read = stateOf(agent("t1", "working", { status, status_ms: 5, labels }));
  assert.equal(view(read).agents[0].stateSince, null, "the server's time is when the turn began");
});

test("a workspace takes its given name, then its worktree's, then its folder's", () => {
  const workspaces = workspacesIn([null, { workspaces: [
    { key: "1", folder: "/code/app", pinnedName: "Mine", name: "app" },
    { key: "2", folder: "/code/app-x", worktree: { parentTitle: "App", name: "x" } },
    { key: "3", folder: "/code/site" },
  ] }]);
  assert.deepEqual([...workspaces.values()], [
    { key: "1", name: "Mine", isWorktree: false }, { key: "2", name: "App: x", isWorktree: true }, { key: "3", name: "site", isWorktree: false },
  ]);
});

test("a parent on another machine has the address its own row has here", () => {
  const parents = ["d/t1", "a/t1", "gone/t1", "desk/t1", "t1", null];
  const state = fromSnapshot({ seq: 1, terminals: parents.map((parent, index) => agent(`s${index}`, "idle", { parent })), machines: [{ id: "d", name: "desk", state: "connected" }] });
  const { agents } = listView(state, new Map(), { connected: true, here: "air", hereID: "a", now: NOW });
  assert.deepEqual(agents.map(({ parent }) => parent), ["desk/t1", "t1", "gone/t1", "desk/t1", "t1", null]);
});

test("a row says whether it ends with its parent", () => {
  const { agents } = listView(stateOf(agent("t1", "idle"), agent("t2", "idle", { parent: "t1", die_with_parent: true })), new Map(), { connected: true, now: 0 });
  assert.deepEqual(agents.map(({ address, endsWithParent }) => [address, endsWithParent]), [["t1", false], ["t2", true]]);
});

test("a row names its workspace, and the view lists them in ZenTerm's order", () => {
  const workspaces = workspacesIn([{ workspaces: [{ key: "2", folder: "/b" }, { key: "1", folder: "/a" }] }]);
  const state = stateOf(agent("t1", "idle", { labels: { "zen.workspace": "1" } }), agent("t2", "idle", { labels: { "zen.workspace": "gone" } }));
  const shown = listView(state, workspaces, { connected: true, now: NOW });
  assert.deepEqual(shown.workspaces.map(({ name }) => name), ["b", "a"]);
  assert.deepEqual(shown.agents.map(({ address, workspace, workspaceKey }) => [address, workspace, workspaceKey]).sort(), [
    ["t1", "a", "1"], ["t2", null, null],
  ]);
});

test("a row names the tool whose float it is in", () => {
  const { agents } = listView(stateOf(agent("t1", "idle", { labels: { "zen.tool": "btop" } }), agent("t2", "idle")), new Map(), { connected: true, here: "air", now: 0 });
  assert.deepEqual(agents.map(({ tool }) => tool), ["btop", null]);
});

test("only a Claude Code prompt that Escape turns down takes a reply", () => {
  const takes = (status) => view(stateOf(agent("t1", "", { status }))).agents[0].takesReply;
  assert.equal(takes({ state: "blocked", kind: "permission", app: "claude-code" }), true);
  assert.equal(takes({ state: "blocked", kind: "question", app: "claude-code" }), true);
  assert.equal(takes({ state: "blocked", kind: "login", app: "claude-code" }), false);
  assert.equal(takes({ state: "blocked", app: "claude-code" }), false);
  assert.equal(takes({ state: "blocked", kind: "permission", app: "pi" }), false);
  assert.equal(takes({ state: "working", kind: "permission", app: "claude-code" }), false);
});

test("each row names the machine it runs on, and the server's own goes by its real name", () => {
  const { agents } = view(stateOf(agent("t1", "idle"), agent("desk/t1", "idle")));
  assert.deepEqual(agents.map(({ machine, machineName }) => [machine, machineName]), [[null, "air"], ["desk", "desk"]]);
});

test("a terminal another machine describes wrongly is left out, and the others stay", () => {
  const wrong = [
    { argv: [7] }, { argv: "zsh" }, { name: {} }, { title: 7 }, { parent: 7 }, { state: null }, { labels: { "zen.name": 7 } }, { labels: [] }, { created_ms: "1" },
    { foreground: { name: 7 } }, { foreground: { name: "zsh", argv: [null] } }, { foreground: 7 }, { status: { state: "blocked", msg: 7 } }, { status: "blocked" },
    { records: { a: null } }, { address: null },
  ];
  const drawn = (state) => home(view(state)).rows.map(({ address }) => address);
  for (const more of wrong) {
    assert.deepEqual(drawn(stateOf(agent("desk/t1", "idle", more), agent("t2", "idle"))), ["t2"], JSON.stringify(more));
    const before = stateOf(agent("desk/t1", "idle"), agent("t2", "idle"));
    const event = (type, data) => applyEvent(before, { seq: 11, type, terminal: "desk/t1", data });
    assert.deepEqual(drawn(event("created", agent("desk/t1", "idle", more))), ["t2"], JSON.stringify(more));
    assert.deepEqual(drawn(event("labels", { record: agent("desk/t1", "idle", more) })), ["t2"], JSON.stringify(more));
  }
  for (const type of ["created", "status", "turn", "labels", "finished", "foreground", "last_typed", "renamed"])
    for (const data of [null, 7, "x", []]) drawn(applyEvent(stateOf(agent("desk/t1", "idle"), agent("t2", "idle")), { seq: 11, type, terminal: "desk/t1", data }));
});

test("parents that go round in a circle, or on for thousands, are cut", () => {
  const program = (address, parent) => terminal(address, { parent, die_with_parent: true, foreground: { name: "node", argv: ["node"] } });
  const circle = [program("desk/t1", "desk/t2"), program("desk/t2", "desk/t1"), program("desk/t3", "desk/t3"), agent("t4", "idle", { parent: "desk/t1" })];
  const shown = view(stateOf(...circle));
  assert.deepEqual([...shown.agents, ...shown.processes].map(({ parent }) => parent), [null, null, null, null]);
  assert.equal(home(shown).rows.length, 4);
  const line = Array.from({ length: 20_000 }, (_, index) => program(`desk/t${index}`, index ? `desk/t${index - 1}` : null));
  const { processes } = view(stateOf(...line));
  assert.deepEqual([processes[1].parent, processes[32].parent, processes[33].parent], ["desk/t0", "desk/t31", null]);
});

test("a machine's wrong workspaces leave every other name as it was", () => {
  const right = { workspaces: [{ key: "1", folder: "/code/app" }] };
  for (const workspaces of [7, "x", {}, [null], [{ key: "2" }], [{ key: "2", folder: "/a", name: 7 }], [{ key: "2", folder: "/a", worktree: { name: "x" } }]])
    assert.deepEqual([...workspacesIn([{ workspaces }, right]).keys()], ["1"], JSON.stringify(workspaces));
});

test("what an agent asks shows the characters that would reorder it", () => {
  const asked = { status: { state: "blocked", kind: "permission", msg: "Bash: rm \u202Etxt.a" } };
  assert.equal(view(stateOf(agent("t1", "blocked", asked))).agents[0].asks.message, "Bash: rm \uFFFDtxt.a");
  assert.equal(view(stateOf(agent("t1", "error", { status: { state: "error", msg: "\u2066no" } }))).agents[0].message, "\uFFFDno");
});
