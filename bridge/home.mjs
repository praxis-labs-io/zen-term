import { rowActions } from "./row-actions.mjs";
import { rowText } from "./row-text.mjs";

const ALL = "*";
// What holds the rows outside every workspace.
const NO_WORKSPACE = "No Workspace";
// What ZenTerm calls the Mac it runs on, which names no machine on a phone.
const UNNAMED = "This Mac";
const AWAY = {
  connecting: { title: "Connecting", message: "" },
  needs_login: { title: "Needs Login", message: "Log in to it from ZenTerm on your Mac." },
  needs_update: { title: "Needs Update", message: "Update it from ZenTerm on your Mac." },
  unreachable: { title: "Not Connected", message: "It may be asleep. ZenTerm keeps trying to reach it." },
};
const MOST_ICONS = 3;
const MARK_WORDS = { blocked: "Needs You", done: "Done" };
const PRIORITIES = [
  { key: "needs", title: "Needs You", mark: "blocked", counted: (count) => `${count} ${count === 1 ? "needs" : "need"} you`, sort: longestWait },
  { key: "done", title: "Done", mark: "done", counted: (count) => `${count} done`, sort: latestFirst },
  { key: "working", title: "Working", mark: "working", counted: (count) => `${count} working`, sort: oldestFirst },
  { key: "idle", title: "Idle", mark: "idle", sort: latestFirst },
  { key: "away", title: "Not Connected", mark: "offline", sort: latestFirst },
];

/**
 * The view as the app draws it, without idle shells and tools. `rows` holds each row once, and every other list names rows by address. `places` are the
 * machines, after one for all of them when there is more than one. Each has its sections twice: by `priority`, where what
 * needs a person comes first, and by `workspaces`, where an agent's helpers and programs are with it wherever they run. `looks` holds the name and icon a
 * person gave a machine, by its key. A section's `mark` is the state of all in it, so by priority a row has its own only where
 * it works for another and its state differs. Its `rest` is what runs beside the agents: a `label` for what matters most in it,
 * the `icons` of up to 3 programs, and all the `rows` to show once it is opened, where a program is under the agent that started it. `latest` has what an agent last did, by address.
 */
export function home({ serverConnected, here, machines, workspaces, ...listed }, looks = new Map(), latest = new Map()) {
  const ownName = withoutSharedStart([here, ...machines.map(({ name }) => name)]);
  const known = [{ key: "", name: here, state: "connected" }, ...machines.map(({ name, state }) => ({ key: name, name, state }))].map(
    ({ key, name, state }) => ({ key, name: givenName(looks.get(key)) || ownName(name), icon: looks.get(key)?.icon || (key ? "desktopcomputer" : "laptopcomputer"), state }),
  );
  const names = new Map(known.map(({ key, name }) => [key, name]));
  const named = [...listed.agents, ...listed.processes, ...listed.shells].map((row) => ({ ...row, machineName: names.get(row.machine ?? "") ?? row.machineName }));
  const rows = named.filter(isShown).map((row) => ({ ...row, ...rowActions(row, named), ...rowText(row), latest: latest.get(row.address) ?? "" }));
  const on = ({ key }) => place(rows.filter((row) => (row.machine ?? "") === key), { workspaces, machines: known.filter((machine) => machine.key === key), isAll: false });
  const all = place(rows, { workspaces, machines: known, isAll: true });
  return {
    serverConnected,
    rows: rows.map(shown),
    waiting: rows.filter(needsPerson).sort(longestWait).map(({ address }) => address),
    places: [
      { key: ALL, name: "All", icon: "square.grid.2x2", away: null, ...all },
      ...(known.length > 1 ? known : []).map((machine) => ({ key: machine.key, name: machine.name, icon: machine.icon, away: awayOf(machine), ...on(machine) })),
    ],
  };
}

function needsPerson({ state, offline }) {
  return !offline && (state === "blocked" || state === "error");
}

/** Whether a row is something at work: an agent, or a program that is neither an idle shell nor a tool in its float. */
function isShown({ kind, tool }) {
  return kind === "agent" || (kind === "process" && !tool);
}

function givenName(look) {
  return look?.name === UNNAMED ? "" : look?.name;
}

/** Shortens machine names that all start alike, as in `home-air` and `home-desk`, to what tells them apart. */
function withoutSharedStart(names) {
  const start = names[0].slice(0, names[0].lastIndexOf("-") + 1);
  const isShared = start && names.length > 1 && names.every((name) => name.startsWith(start) && name !== start);
  return (name) => (isShared ? name[start.length].toUpperCase() + name.slice(start.length + 1) : name);
}

function shown({ address, kind, name, icon, machineName, workspace, mark, word, note, latest, since, offline, actions, endWarning, refusal }) {
  return { address, kind, name, icon, machineName, workspace, mark, word, note, latest, since, offline, actions, endWarning, refusal };
}

function awayOf({ state }) {
  return state === "connected" ? null : (AWAY[state] ?? AWAY.unreachable);
}

function place(rows, { workspaces, machines, isAll }) {
  const isNamed = isAll && machines.length > 1;
  const priority = byPriority(rows, isNamed);
  const mark = Object.keys(MARK_WORDS).find((name) => priority.some((section) => section.mark === name)) ?? null;
  return { mark, word: MARK_WORDS[mark] ?? "", counts: countsOf(rows), priority, workspaces: byWorkspace(rows, { workspaces, machines, isNamed }) };
}

/** How many agents are in each state a person would look for, in words. */
function countsOf(rows) {
  const agents = rows.filter(({ kind, offline }) => kind === "agent" && !offline);
  const counts = { needs: agents.filter(needsPerson).length, done: agents.filter(({ state }) => state === "done").length, working: agents.filter(({ state }) => state === "working").length };
  return PRIORITIES.filter(({ key }) => counts[key]).map(({ key, counted }) => counted(counts[key])).join(", ");
}

function byPriority(rows, isNamed) {
  const home = ({ machineName, workspace }) => [workspace, isNamed && machineName].filter(Boolean).join(" · ");
  const families = Map.groupBy(familiesIn(rows, { lifts: needsPerson }), priorityOf);
  const sections = PRIORITIES.filter(({ key }) => families.has(key)).map(({ key, title, mark, sort }) => ({
    ...section(key, title),
    mark,
    rows: families.get(key).toSorted(([one], [other]) => sort(one.row, other.row)).flatMap((family) =>
      family.map(({ row, depth, above }) => entry(row, { depth, mark: depth && row.mark !== mark ? row.mark : null, place: above ? apart(row, above) : home(row) })),
    ),
  }));
  const rest = restOf(rows);
  return rest ? [...sections, { ...section("rest", "Processes"), rest }] : sections;
}

/** An agent that works for another keeps it out of Idle. One that waits for a person is lifted out of its family. */
function priorityOf(family) {
  const [{ row }] = family;
  if (needsPerson(row)) return "needs";
  if (row.offline) return "away";
  if (row.state === "done") return "done";
  return family.some(({ row: { state } }) => state === "working") ? "working" : "idle";
}

/** Where a row runs, as far as that is not where the agent `above` it runs. */
function apart(row, above) {
  return [row.workspace !== above.workspace && row.workspace, row.machineName !== above.machineName && row.machineName].filter(Boolean).join(" · ");
}

function byWorkspace(rows, { workspaces, machines, isNamed }) {
  const families = familiesIn(rows, { holds: () => true });
  return machines.flatMap(({ key: machine, name, icon }) => {
    const here = Map.groupBy(families.filter(([{ row }]) => (row.machine ?? "") === machine), ([{ row }]) => row.workspaceKey);
    return [...workspaces, { key: null, name: NO_WORKSPACE, isWorktree: false }].filter(({ key }) => here.has(key)).map((workspace) => {
      const opened = here.get(workspace.key);
      const inside = opened.flat().map(({ row }) => row);
      return {
        ...section(`${machine} ${workspace.key ?? ""}`, workspace.name),
        ...(isNamed ? { symbol: icon, place: name } : { icon: workspace.isWorktree ? "git-branch" : "folder" }),
        rows: entriesIn(familiesIn(inside)),
        rest: restOf(inside, { among: entriesIn(opened) }),
      };
    });
  });
}

function entriesIn(families) {
  return families.flat().map(({ row, depth, above }) => entry(row, { depth, mark: row.mark, place: above ? apart(row, above) : "" }));
}

function section(key, title) {
  return { key, title, mark: null, icon: null, symbol: null, place: "", rows: [], rest: null };
}

function entry({ address }, { depth = 0, place = "", mark = null } = {}) {
  return { address, depth, place, mark };
}

// An agent is followed by what works for it, on any machine and also through a program it started. `lifts` picks who starts a
// family of its own, as does a row that can be reached under one that cannot.
function familiesIn(rows, { holds = ({ kind }) => kind === "agent", lifts = () => false } = {}) {
  const byAddress = new Map(rows.map((row) => [row.address, row]));
  const agentAbove = ({ parent }) => {
    const above = byAddress.get(parent);
    return !above || above.kind === "agent" ? above : agentAbove(above);
  };
  const starter = (row) => {
    const above = agentAbove(row);
    return lifts(row) || (above?.offline && !row.offline) ? undefined : above;
  };
  const under = Map.groupBy(rows.filter(holds), starter);
  const family = (row, depth, above) => [{ row, depth, above }, ...(under.get(row) ?? []).toSorted(agentsFirst).flatMap((child) => family(child, depth + 1, row))];
  return (under.get(undefined) ?? []).toSorted(agentsFirst).map((row) => family(row, 0));
}

function restOf(rows, { among } = {}) {
  const processes = rows.filter(({ kind }) => kind === "process").sort(agentsFirst);
  if (!processes.length) return null;
  const failed = processes.filter((row) => row.failed).length;
  const icons = [...new Map(processes.map(({ icon }) => [icon?.mark, icon])).values()].slice(0, MOST_ICONS);
  return {
    label: failed ? `${failed} failed` : `${processes.length} running`,
    hasFailed: failed > 0,
    icons,
    rows: among ?? processes.map((row) => entry(row, { mark: row.mark })),
  };
}

function agentsFirst(one, other) {
  const order = ({ kind, failed }) => (kind === "agent" ? 0 : failed ? 1 : 2);
  return order(one) - order(other) || oldestFirst(one, other);
}

function longestWait(one, other) {
  return (one.stateSince ?? one.startedAt) - (other.stateSince ?? other.startedAt);
}

function oldestFirst(one, other) {
  return one.startedAt - other.startedAt || one.address.localeCompare(other.address);
}

function latestFirst(one, other) {
  return (other.stateSince ?? other.startedAt) - (one.stateSince ?? one.startedAt);
}
