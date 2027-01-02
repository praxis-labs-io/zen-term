import { addressHere, machineOf } from "./addresses.mjs";
import { programIcon } from "./program-icons.mjs";
import { withoutReordering } from "./screen-text.mjs";
import { isTerminal, isWorkspace } from "./server-records.mjs";

const REPLACES_RECORD = new Set(["created", "restarted"]);

export function fromSnapshot({ seq, terminals, machines }) {
  return {
    seq,
    terminals: new Map(terminals.filter(isTerminal).map((terminal) => [terminal.address, aged(terminal)])),
    machines: new Map(machines.map((machine) => [machine.id, machine])),
  };
}

/** The state after one zen-server event, as schema/README.md in zen-server says to apply it. A terminal it makes unreadable is left out. */
export function applyEvent(state, { seq, type, terminal: address, data }, now = Date.now()) {
  if (seq <= state.seq) return state;
  const terminals = new Map(state.terminals);
  const machines = new Map(state.machines);
  const keep = (terminal) => (isTerminal(terminal) ? terminals.set(address, terminal) : terminals.delete(address));
  if (type === "machine") {
    if (data.state === "removed") machines.delete(data.id);
    else machines.set(data.id, data);
  } else if (type === "removed") {
    terminals.delete(address);
  } else if (REPLACES_RECORD.has(type)) {
    keep(data);
  } else if (type === "labels" && data?.record) {
    keep(data.record);
  } else if (terminals.has(address)) {
    const before = terminals.get(address);
    keep({ ...before, ...changes(type, data, before, now) });
  }
  return { seq, terminals, machines };
}

// A server keeps the first `status_ms` it heard for a terminal on another machine until that machine reconnects. For an agent
// with only commands left, it is when the turn began.
function aged(terminal) {
  return machineOf(terminal.address) || isTurnOver(terminal) ? { ...terminal, status_ms: null } : terminal;
}

function changes(type, data, before, now) {
  switch (type) {
    case "foreground":
      return { foreground: data };
    case "status":
      return { ...data, status_ms: wordOf({ ...before, ...data }) === wordOf(before) ? before.status_ms : now };
    case "lost":
      return { ...data, pid: null, foreground: null };
    case "finished":
      return { ...data, state: "finished", foreground: null };
    case "last_typed":
      return { last_typed: data };
    case "turn":
      return { turn: data?.turn };
    default:
      return data;
  }
}

/** Workspaces by key, in the order ZenTerm lists them, from each machine's `zenterm` layout document. */
export function workspacesIn(documents) {
  const workspaces = new Map();
  for (const document of documents) {
    const listed = document?.workspaces;
    for (const workspace of Array.isArray(listed) ? listed.filter(isWorkspace) : []) {
      const worktree = workspace.worktree && `${workspace.worktree.parentTitle}: ${workspace.worktree.name}`;
      const name = workspace.pinnedName ?? worktree ?? workspace.name ?? lastPathPart(workspace.folder);
      workspaces.set(workspace.key, { key: workspace.key, name, isWorktree: Boolean(worktree) });
    }
  }
  return workspaces;
}

const FAILURE_SHOWN_MS = 60 * 60 * 1000;
// The codes the Mac app's CommandResultMessage takes as someone stopping a program.
const STOPPED_EXITS = new Set([130, 143]);
// Far more than people nest. A machine can name parents that go round in a circle or go on for thousands.
const MOST_ABOVE = 32;
const ASKED_TO_STOP = new Set([1, 2, 15]);
const STATES = new Set(["blocked", "error", "done", "working", "unknown", "idle"]);
// What Claude Code says once it has answered and only commands it left are running.
const COMMANDS_LEFT = /^\d+ (?:shell|monitor)s?(?:, \d+ (?:shell|monitor)s?)* still running$/;
// Where Escape was seen to turn a prompt down and leave the agent ready for a message.
const REPLIES = { app: "claude-code", kinds: ["permission", "question"] };

/** What there is to list, in no order of its own. `here` is the name of the machine the server runs on, and `hereID` its ID. */
export function listView(state, workspaces, { connected, here, hereID, now }) {
  const names = new Map([[hereID, null], ...[...state.machines.values()].map(({ id, name }) => [id, name])]);
  const offline = new Set(
    [...state.machines.values()].filter((machine) => machine.state !== "connected").map((machine) => machine.name),
  );
  const isLive = (address) => state.terminals.get(address)?.state === "live";
  const hasRunAgain = reruns([...state.terminals.values()]);
  const isFailure = (terminal) =>
    failedLately(terminal, now) && !hasRunAgain(terminal) && (terminal.reported || !terminal.parent || isLive(addressHere(terminal.parent, names)));
  const rows = withParentsThatEnd([...state.terminals.values()]
    .filter((terminal) => terminal.state === "live" || isFailure(terminal))
    .map((terminal) => row(terminal, { workspaces, offline, here, names })));
  return {
    serverConnected: connected,
    here,
    machines: [...state.machines.values()].map(({ id, name, state }) => ({ id, name, state })),
    workspaces: [...workspaces.values()],
    agents: rows.filter((each) => each.kind === "agent"),
    processes: rows.filter((each) => each.kind === "process"),
    shells: rows.filter((each) => each.kind === "shell"),
  };
}

function withParentsThatEnd(rows) {
  const byAddress = new Map(rows.map((each) => [each.address, each]));
  const ends = (each) => {
    let above = each;
    for (let count = 0; above && count <= MOST_ABOVE; count += 1) above = byAddress.get(above.parent);
    return !above;
  };
  return rows.map((each) => (ends(each) ? each : { ...each, parent: null }));
}

function failedLately({ reason, exit_code: code, signal, ended_by_user: endedByUser, finished_ms: finished }, now) {
  const failed = code ? !STOPPED_EXITS.has(code) : Boolean(signal) && !ASKED_TO_STOP.has(signal);
  return failed && reason === "exited" && !endedByUser && now - finished < FAILURE_SHOWN_MS;
}

// A name is one program's only under one parent, or in one workspace when nothing started it.
function reruns(terminals) {
  const run = ({ address, parent, name, labels }) => {
    const called = labels?.["zen.name"] || name;
    return called ? JSON.stringify([called, machineOf(address), parent ?? labels?.["zen.workspace"]]) : null;
  };
  const latest = new Map();
  for (const terminal of terminals) latest.set(run(terminal), Math.max(terminal.created_ms, latest.get(run(terminal)) ?? 0));
  return (terminal) => run(terminal) !== null && terminal.created_ms < latest.get(run(terminal));
}

function row(terminal, { workspaces, offline, here, names }) {
  const { address, foreground, status } = terminal;
  const labels = terminal.labels ?? {};
  const program = programOf(terminal);
  const kind = kindOf(terminal);
  const blocked = blockedStatus(terminal);
  const machine = machineOf(address);
  const workspace = workspaces.get(labels["zen.workspace"]);
  return {
    address,
    kind,
    machine,
    machineName: machine ?? here,
    offline: offline.has(machine),
    name: labels["zen.name"] || terminal.name || terminal.title || program,
    workspace: workspace?.name ?? null,
    workspaceKey: workspace?.key ?? null,
    program,
    icon: programIcon({ app: kind === "agent" ? (status?.app ?? program) : null, argv: foreground?.argv, name: program }),
    parent: addressHere(terminal.parent ?? null, names),
    tool: labels["zen.tool"] ?? null,
    endsWithParent: terminal.die_with_parent ?? false,
    state: seenState(terminal),
    isTurnOver: reportedState(terminal) === "done",
    hasCommandsLeft: isTurnOver(terminal),
    asks: blocked ? { kind: blocked.kind ?? null, message: withoutReordering(blocked.msg ?? "") } : null,
    takesReply: takesReply(terminal),
    message: withoutReordering(status?.msg ?? ""),
    stateSince: terminal.status_ms ?? null,
    startedAt: terminal.created_ms,
    readsPassword: foreground?.password_input ?? false,
    failed: terminal.state === "finished" ? { exitCode: terminal.exit_code ?? null, signal: terminal.signal ?? null, at: terminal.finished_ms } : null,
  };
}

function kindOf(terminal) {
  if (terminal.state === "finished") return "process";
  if (terminal.status || blockedStatus(terminal) || programOf(terminal) === "codex") return "agent";
  return terminal.foreground?.shell ? "shell" : "process";
}

function programOf({ foreground, argv }) {
  return foreground?.name ?? lastPathPart(argv?.[0] ?? "");
}

function seenState(terminal) {
  const state = reportedState(terminal);
  return state === "done" && terminal.labels?.[UNSEEN] !== "true" ? "idle" : state;
}

/** ZenTerm's label for a turn that ended while nobody was looking. */
export const UNSEEN = "zen.turn-unseen";

/** What an agent last said it is doing: `unknown` when it never says, and null for a terminal that runs no agent. */
export function reportedState(terminal) {
  if (kindOf(terminal) !== "agent") return null;
  if (blockedStatus(terminal)) return "blocked";
  return STATES.has(wordOf(terminal)) ? wordOf(terminal) : "unknown";
}

// The report's word, but `done` for an agent that has answered the person.
function wordOf(terminal) {
  return isTurnOver(terminal) ? "done" : terminal.status?.state;
}

/** The core's `agents::is_turn_over`. An agent with a parent answers that agent, so it is at work until it stops. */
export function isTurnOver({ status, parent }) {
  return status?.state === "working" && status.app === "claude-code" && !parent && COMMANDS_LEFT.test(status.msg);
}

/** The report an answer would go to: the terminal's own, else a blocked child record's, a question last. */
export function blockedStatus({ status, records = {} }) {
  if (status) return status.state === "blocked" ? status : null;
  const blocked = Object.values(records).filter((record) => record.state === "blocked");
  return blocked.find((record) => record.kind !== "question") ?? blocked[0] ?? null;
}

/** Whether a blocked agent can be answered with text: Escape first, then a message. */
export function takesReply({ status }) {
  return status?.state === "blocked" && status.app === REPLIES.app && REPLIES.kinds.includes(status.kind);
}

function lastPathPart(path) {
  return path.split("/").filter(Boolean).pop() ?? path;
}
