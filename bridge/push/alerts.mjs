import { rowText } from "../row-text.mjs";

const WORDS = { blocked: "Needs You", error: "Failed", done: "Done" };
const CLOCK_SLACK_MS = 5_000;
const AT_WORK = new Set(["working", "blocked"]);

/**
 * Decides which alerts to send as the list changes. Give `after` every view in order, not a throttled few. The first
 * one from a connected server sets what was already waiting, and sends nothing.
 */
export class AlertRule {
  #startedAt = null;
  // Never emptied: after the server restarts, a machine's agents are missing until it reconnects.
  #known = new Map();
  #states = new Map();
  // The agents a phone sent something to, and whether the turn that takes it has begun.
  #phoneTurns = new Map();

  /** The end of this agent's turn is news even when the Mac shows the agent, because a phone had a say in it. */
  followTurn(address) {
    this.#phoneTurns.set(address, { hasBegun: AT_WORK.has(this.#states.get(address)) });
  }

  /** The alerts this view adds, each `{ address, title, state, place, detail }`. `detail` is what it asks or why it failed. */
  after({ serverConnected, agents, processes, shells }, now = Date.now()) {
    if (!serverConnected) return [];
    const isFirst = this.#startedAt === null;
    this.#startedAt ??= now;
    const rows = [...agents, ...processes, ...shells];
    this.#states = new Map(rows.map(({ address, state }) => [address, state]));
    const changed = rows.map((row) => this.#asToldToPhone(row)).filter((row) => this.#changed(row, now));
    if (isFirst) return [];
    return changed
      .filter((row) => WORDS[stateOf(row)])
      .map((row) => ({ address: row.address, title: safeName(row), state: WORDS[stateOf(row)], place: row.workspace ?? "", detail: detailOf(row) }));
  }

  // The Mac calls a turn that ended in front of someone idle. The phone that had a say in it was not there. It still waits for
  // what the agent says once the commands it left have ended.
  #asToldToPhone(row) {
    const turn = this.#phoneTurns.get(row.address);
    if (!turn) return row;
    const isAtWork = AT_WORK.has(row.state);
    turn.hasBegun ||= isAtWork;
    if (isAtWork || !turn.hasBegun) return row;
    if (!row.hasCommandsLeft) this.#phoneTurns.delete(row.address);
    return row.isTurnOver ? { ...row, state: "done" } : row;
  }

  #changed(row, now) {
    const key = terminalKey(row);
    const before = this.#known.get(key);
    if (row.failed) return this.#crashed(key, before);
    const began = row.stateSince ?? row.startedAt;
    const seenAt = Math.max(now, began);
    if (row.state === "idle" && (!before || before.state === "done")) {
      this.#known.set(key, before ?? { state: "done", lastReport: row.state, seenAt });
      return false;
    }
    const isAnotherState = before !== undefined && before.state !== row.state;
    const clockSlack = row.machine ? CLOCK_SLACK_MS : 0;
    const changed = isAnotherState || began > (before?.seenAt ?? this.#startedAt) + clockSlack;
    const lastReport = row.state ?? before?.lastReport ?? null;
    if (changed || !before) this.#known.set(key, { state: row.state, lastReport, seenAt });
    return changed;
  }

  // An agent's report is cleared just before it ends, so what it last said tells it from any other process.
  #crashed(key, before) {
    const isNews = Boolean(before?.lastReport) && before.lastReport !== "error";
    if (isNews) this.#known.set(key, { ...before, lastReport: "error" });
    return isNews;
  }
}

function detailOf(row) {
  const { note, word } = rowText(row);
  return row.failed ? word : note;
}

function stateOf({ state, failed }) {
  return failed ? "error" : state;
}

// Renaming a machine changes its terminals' addresses, but not their numbers or when they started.
function terminalKey({ address, startedAt }) {
  return `${address.split("/").at(-1)} ${startedAt}`;
}

// The view's name can be a terminal title, and a shell puts the command, the folder or `user@machine` there.
function safeName({ name, program }) {
  const isCommand = name.split(/\s+/).slice(0, -1).includes(program);
  return isCommand || /[/\\~]|\S@\S/.test(name) ? program : name;
}
