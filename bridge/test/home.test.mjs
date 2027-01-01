import assert from "node:assert/strict";
import { test } from "node:test";
import { home } from "../home.mjs";

const row = (address, more = {}) => ({
  address, kind: "agent", machine: null, machineName: "air", offline: false, workspaceKey: "a", parent: null, state: "working", startedAt: 1, name: address,
  program: "claude", command: "claude", asks: null, message: "", workspace: "A", stateSince: null, failed: null, ...more,
});
const process = (address, more) => row(address, { kind: "process", state: null, ...more });
const shell = (address, more) => row(address, { kind: "shell", state: null, ...more });
const onDesk = { machine: "desk", machineName: "desk" };
const desk = { name: "desk", state: "connected" };
const view = (more) => ({
  serverConnected: true, here: "air", machines: [], workspaces: [{ key: "b", name: "B" }, { key: "a", name: "A" }], agents: [], processes: [], shells: [], ...more,
});
const entries = (rows) => rows.map(({ address, depth, place }) => `${"  ".repeat(depth)}${address}${place && ` @ ${place}`}`);
const sections = (all) => all.map(({ title, place, rows, rest }) => [place ? `${title} @ ${place}` : title, entries(rows), rest && [rest.label, entries(rest.rows)]]);

test("by priority, what needs a person comes first, then what is done, at work and idle", () => {
  const [all] = home(view({
    agents: [
      row("t1", { state: "idle", stateSince: 5 }), row("t2"), row("t3", { state: "done", stateSince: 3 }), row("t4", { state: "done", stateSince: 9 }),
      row("t5", { state: "error", stateSince: 30 }), row("t6", { state: "blocked", stateSince: 20 }), row("t7", { state: "unknown", stateSince: 8 }),
    ],
  })).places;
  assert.deepEqual(sections(all.priority), [
    ["Needs You", ["t6 @ A", "t5 @ A"], null], ["Done", ["t4 @ A", "t3 @ A"], null], ["Working", ["t2 @ A"], null], ["Idle", ["t7 @ A", "t1 @ A"], null],
  ]);
});

test("an agent keeps those that work for it under it, and is at work while one of them is", () => {
  const [all] = home(view({
    agents: [
      row("t1", { state: "idle" }), row("t3", { parent: "t2", state: "working" }), row("t4", { parent: "t3", state: "done", workspaceKey: "b", workspace: "B" }),
      row("t5", { parent: "t1", state: "blocked" }), row("t6", { parent: "t5", state: "idle" }),
    ],
    processes: [process("t2", { parent: "t1" })],
  })).places;
  assert.deepEqual(sections(all.priority), [
    ["Needs You", ["t5 @ A", "  t6"], null], ["Working", ["t1 @ A", "  t3", "    t4 @ B"], null], ["Processes", [], ["1 running", ["t2"]]],
  ]);
});

test("by priority the heading has the mark, and only a helper in another state has its own", () => {
  const marks = (all) => all.map(({ mark, rows }) => [mark, rows.map((each) => each.mark)]);
  const [all] = home(view({ agents: [row("t1"), row("t2", { parent: "t1" }), row("t3", { parent: "t1", state: "idle" }), row("t4", { state: "error" })] })).places;
  assert.deepEqual(marks(all.priority), [["blocked", [null]], ["working", [null, null, "idle"]]]);
  assert.deepEqual(marks(all.workspaces), [[null, ["working", "working", "idle", "error"]]]);
});

test("the counts name the agents a person would look for, on machines that answer", () => {
  const states = ["blocked", "error", "done", "working", "working", "idle", "unknown"];
  const counted = (agents) => home(view({ agents })).places[0].counts;
  assert.equal(counted(states.map((state, index) => row(`t${index}`, { state }))), "2 need you, 1 done, 2 working");
  assert.equal(counted([row("t1", { state: "blocked" }), row("desk/t1", { ...onDesk, offline: true })]), "1 needs you");
  assert.equal(counted([row("t1", { state: "idle" })]), "");
});

test("by workspace, every agent is where it runs, with its programs behind a count", () => {
  const [all] = home(view({
    agents: [row("t2", { parent: "t1", state: "blocked" }), row("t1", { startedAt: 2 }), row("t0", { startedAt: 1 })],
    processes: [process("t3", { parent: "t1" }), process("t4", { workspaceKey: null, workspace: null, failed: { exitCode: 1, at: 1 } }), process("t5", { workspaceKey: null, workspace: null })],
  })).places;
  assert.deepEqual(sections(all.workspaces), [["A", ["t0", "t1", "  t2"], ["1 running", ["t0", "t1", "  t2", "  t3"]]], ["No Workspace", [], ["1 failed", ["t4", "t5"]]]]);
});

test("a helper on another machine or in another workspace is under the agent it works for, and says where it runs", () => {
  const onAir = { parent: "desk/t1" };
  const { places } = home(view({
    machines: [desk], agents: [row("desk/t1", onDesk), row("t1", onAir), row("t2", { ...onAir, workspace: "B", workspaceKey: "b", state: "done" })],
    processes: [process("t3", { parent: "t1" }), process("t4", { ...onAir, startedAt: 2 })],
  }));
  const [all, air, onlyDesk] = places.map(({ workspaces }) => sections(workspaces));
  assert.deepEqual(all, [["A @ desk", ["desk/t1", "  t1 @ air", "  t2 @ B · air"], ["2 running", ["desk/t1", "  t1 @ air", "    t3", "  t2 @ B · air", "  t4 @ air"]]]]);
  assert.deepEqual(air, [["B", ["t2"], null], ["A", ["t1"], ["2 running", ["t1", "  t3", "t4"]]]]);
  assert.deepEqual(onlyDesk, [["A", ["desk/t1"], null]]);
  assert.deepEqual(sections(places[0].priority)[0], ["Working", ["desk/t1 @ A · desk", "  t1 @ air", "  t2 @ B · air"], null]);
});

test("a helper that can be reached stands alone while the agent it works for cannot", () => {
  const [all] = home(view({
    machines: [{ name: "desk", state: "unreachable" }],
    agents: [row("desk/t1", { ...onDesk, offline: true }), row("t1", { parent: "desk/t1" }), row("desk/t2", { ...onDesk, offline: true, parent: "t1" })],
  })).places;
  assert.deepEqual(sections(all.workspaces), [["A @ air", ["t1", "  desk/t2 @ desk"], null], ["A @ desk", ["desk/t1"], null]]);
  assert.deepEqual(sections(all.priority).map(([title, rows]) => [title, rows.length]), [["Working", 2], ["Not Connected", 1]]);
});

test("each machine has its own place, and only the one for all of them names machines", () => {
  const { places } = home(view({ machines: [desk], agents: [row("t1"), row("desk/t1", { ...onDesk, state: "done" })] }));
  assert.deepEqual(places.map(({ name, mark, word }) => [name, mark, word]), [["All", "done", "Done"], ["air", null, ""], ["desk", "done", "Done"]]);
  assert.deepEqual(places.map(({ priority }) => sections(priority).flatMap(([, rows]) => rows)), [["desk/t1 @ A · desk", "t1 @ A · air"], ["t1 @ A"], ["desk/t1 @ A"]]);
  assert.deepEqual(places.map(({ workspaces }) => sections(workspaces).map(([title]) => title)), [["A @ air", "A @ desk"], ["A"], ["A"]]);
});

test("one machine alone has no place beside the one for all", () => {
  assert.deepEqual(home(view({ agents: [row("t1", { state: "blocked" }), row("t2", { state: "done" })] })).places.map(({ name, mark }) => [name, mark]), [["All", "blocked"]]);
});

test("a machine that is away says why, and what it ran waits for nobody", () => {
  const states = ["connecting", "needs_login", "needs_update", "unreachable", "new"];
  const { places, waiting } = home(view({
    machines: states.map((state) => ({ name: state, state })), agents: [row("new/t1", { machine: "new", machineName: "new", offline: true, state: "blocked" })],
  }));
  assert.deepEqual(places.slice(1).map(({ away }) => away?.title ?? null), [null, "Connecting", "Needs Login", "Needs Update", "Not Connected", "Not Connected"]);
  assert.deepEqual([waiting, places.at(-1).mark, sections(places.at(-1).priority)], [[], null, [["Not Connected", ["new/t1 @ A"], null]]]);
});

test("a machine goes by the name and icon a person gave it, in warnings too", () => {
  const looks = new Map([["", { name: "", icon: "macmini" }], ["desk", { name: "Studio", icon: "" }]]);
  const { places, rows } = home(view({ machines: [desk], agents: [row("desk/t1", onDesk)] }), looks);
  assert.deepEqual(places.map(({ name, icon }) => [name, icon]), [["All", "square.grid.2x2"], ["air", "macmini"], ["Studio", "desktopcomputer"]]);
  assert.deepEqual([rows[0].machineName, rows[0].endWarning], ["Studio", "This stops desk/t1 on Studio."]);
});

test("the Mac is never called This Mac, and names that start alike lose what they share", () => {
  const names = (here, others, looks = []) => home(view({ here, machines: others.map((name) => ({ name, state: "connected" })) }), new Map(looks)).places.slice(1).map(({ name }) => name);
  const unnamed = ["", { name: "This Mac", icon: "" }];
  assert.deepEqual(names("home-air", ["home-desk", "home-studio"], [unnamed, ["home-desk", { name: "Big One", icon: "" }]]), ["Air", "Big One", "Studio"]);
  assert.deepEqual(names("air", ["desk"], [unnamed]), ["air", "desk"]);
  assert.deepEqual(names("home-air", ["desk"]), ["home-air", "desk"]);
  assert.deepEqual(names("home-air", ["home-"]), ["home-air", "home-"]);
});

test("an idle shell and a tool's float are left out, and an agent in a float is not", () => {
  const { places, rows } = home(view({
    machines: [desk], agents: [row("t1", { tool: "claude", state: "blocked" })], processes: [process("t2"), process("t3", { tool: "btop" }), process("t4", { tool: "lazygit", failed: { exitCode: 1, at: 1 } })],
    shells: [shell("t5", { parent: "t2", endsWithParent: true }), shell("desk/t6", onDesk)],
  }));
  assert.deepEqual(rows.map(({ address }) => address), ["t1", "t2"]);
  assert.deepEqual(sections(places[0].workspaces), [["A @ air", ["t1"], ["1 running", ["t1", "t2"]]]]);
  assert.deepEqual(places.at(-1).workspaces, []);
  assert.equal(rows[1].endWarning, "This stops t2 on air. It also stops what it started: t5.");
});

test("an agent's row has what it last did", () => {
  const { rows } = home(view({ agents: [row("t1"), row("t2")] }), new Map(), new Map([["t1", "Edited ListScreen.swift"]]));
  assert.deepEqual(rows.map(({ latest }) => latest), ["Edited ListScreen.swift", ""]);
});

test("an opened workspace has each program under the agent that started it, after those that work for that agent", () => {
  const { places } = home(view({
    agents: [row("t1"), row("t2", { parent: "t1", startedAt: 5 }), row("t3", { parent: "t1", startedAt: 9, state: "done" })],
    processes: [process("t4", { parent: "t2" }), process("t5", { parent: "t1" }), process("t6", { parent: "t1", startedAt: 7, failed: { exitCode: 1, at: 8 } }), process("t7", { parent: "gone" })],
  }));
  assert.deepEqual(sections(places[0].workspaces), [["A", ["t1", "  t2", "  t3"], ["1 failed", ["t1", "  t2", "    t4", "  t3", "  t6", "  t5", "t7"]]]]);
});

test("a workspace shows its machine's symbol among all of them, and its own icon on one", () => {
  const { places } = home(view({ machines: [desk], workspaces: [{ key: "a", name: "A", isWorktree: true }], agents: [row("desk/t1", onDesk)] }));
  const heads = places.map(({ workspaces }) => workspaces.map(({ icon, symbol, place }) => [icon, symbol, place]));
  assert.deepEqual(heads, [[[null, "desktopcomputer", "desk"]], [], [["git-branch", null, ""]]]);
});

test("the icons of what runs are up to 3 programs, each once", () => {
  const icons = (...names) => home(view({ processes: names.map((mark, index) => process(`t${index}`, { icon: { mark } })) })).places[0].workspaces[0].rest.icons.map(({ mark }) => mark);
  assert.deepEqual(icons("node", "docker", "node"), ["node", "docker"]);
  assert.deepEqual(icons("node", "docker", "go", "rust"), ["node", "docker", "go"]);
});
