import { setTimeout as pause } from "node:timers/promises";
import { applyEvent, fromSnapshot, listView, workspacesIn } from "./model.mjs";
import { ServerLink, serverError } from "./server-link.mjs";

const LAYOUT_DOCUMENT = "zenterm";

/** Follows one zen-server and reconnects when it goes. `onChange` runs after each change to what `view` answers. */
export class ServerFeed {
  #socketPath;
  #onChange;
  #reconnectMs;
  #state = fromSnapshot({ seq: 0, terminals: [], machines: [] });
  #workspaces = new Map();
  #layouts = new Map();
  #calls = null;
  #machineCalls = new Map();
  #here = { id: null, name: "Your Mac" };
  #stopped = new AbortController();

  constructor({ socketPath, onChange, reconnectMs = 2_000 }) {
    this.#socketPath = socketPath;
    this.#onChange = onChange;
    this.#reconnectMs = reconnectMs;
  }

  call = async (method, params = {}, timeout) => {
    if (!this.#calls) throw serverError("disconnected", "ZenTerm Server is not running");
    const machine = params.on ?? machineIn(params.terminal);
    const link = machine ? await this.#linkFor(machine) : this.#calls;
    return link.call(method, params, timeout);
  };

  // The server answers one connection's calls in order, so a slow machine on a shared one holds up every other.
  #linkFor(machine) {
    if (!this.#machineCalls.has(machine)) {
      const opening = ServerLink.open(this.#socketPath);
      this.#machineCalls.set(machine, opening);
      const forget = () => this.#machineCalls.get(machine) === opening && this.#machineCalls.delete(machine);
      opening.then((link) => link.closed).then(forget, forget);
    }
    return this.#machineCalls.get(machine);
  }

  view(now = Date.now()) {
    return listView(this.#state, this.#workspaces, { connected: this.#calls !== null, here: this.#here.name, hereID: this.#here.id, now });
  }

  /** Runs until `stop`. */
  async run() {
    while (!this.#stopped.signal.aborted) {
      await this.#follow().catch((error) => console.error(`ZenTerm Server at ${this.#socketPath}: ${error.message}`));
      await pause(this.#reconnectMs, null, { signal: this.#stopped.signal }).catch(() => {});
    }
  }

  stop() {
    this.#stopped.abort();
    this.#calls?.close();
  }

  async #follow() {
    let calls;
    let events;
    try {
      const early = [];
      let deliver = (message) => early.push(message);
      calls = await ServerLink.open(this.#socketPath);
      events = await ServerLink.open(this.#socketPath, (message) => deliver(message));
      this.#here = (await calls.call("hello")).core;
      this.#state = fromSnapshot(await events.call("events.subscribe"));
      this.#calls = calls;
      deliver = (message) => this.#receive(message);
      early.forEach(deliver);
      this.#onChange();
      this.#readLayouts();
      await Promise.race([calls.closed, events.closed]);
    } finally {
      calls?.close();
      events?.close();
      for (const opening of this.#machineCalls.values()) opening.then((link) => link.close(), () => {});
      this.#calls = null;
      this.#onChange();
    }
  }

  #receive({ method, params }) {
    if (method === "missed") {
      this.#state = fromSnapshot(params);
      this.#readLayouts();
    } else if (method === "event" && params.type === "doc") {
      if (params.data.name === LAYOUT_DOCUMENT) this.#readLayouts();
    } else if (method === "event") {
      this.#state = applyEvent(this.#state, params);
      if (params.type === "machine") this.#readLayouts();
    }
    this.#onChange();
  }

  // A machine that is away keeps the workspaces it last had, since its rows stay too.
  #readLayouts() {
    const machines = [...this.#state.machines.values()];
    this.#layouts = new Map([null, ...machines.map(({ id }) => id)].map((id) => [id, this.#layouts.get(id)]));
    const readOne = async (id, where) => {
      const { value } = await this.call("doc.get", { name: LAYOUT_DOCUMENT, ...where });
      if (!this.#layouts.has(id)) return;
      this.#layouts.set(id, value);
      this.#workspaces = workspacesIn(this.#layouts.values());
      this.#onChange();
    };
    readOne(null, {}).catch(() => {});
    for (const { id, name, state } of machines) if (state === "connected") readOne(id, { on: name }).catch(() => {});
  }
}

/** The machine an address names, or undefined for a terminal on this Mac. */
function machineIn(terminal) {
  return typeof terminal === "string" && terminal.includes("/") ? terminal.split("/")[0] : undefined;
}
