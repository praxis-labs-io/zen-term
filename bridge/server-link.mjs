import net from "node:net";

/** One plain-mode JSON-RPC connection to a zen-server socket. It never starts a server. */
export class ServerLink {
  #socket;
  #pending = new Map();
  #nextID = 1;
  #buffer = "";
  #onNotification;

  constructor(socket, onNotification) {
    this.#socket = socket;
    this.#onNotification = onNotification;
    this.closed = new Promise((resolve) => socket.once("close", resolve));
    socket.setEncoding("utf8");
    socket.on("error", () => {});
    socket.on("data", (chunk) => this.#receive(chunk));
    this.closed.then(() => this.#failPending());
  }

  static open(path, onNotification = () => {}) {
    return new Promise((resolve, reject) => {
      const socket = net.connect(path);
      socket.once("error", reject);
      socket.once("connect", () => {
        socket.off("error", reject);
        resolve(new ServerLink(socket, onNotification));
      });
    });
  }

  /** Rejects with the server's message and `kind`, or `timed_out` or `disconnected`. */
  call(method, params = {}, timeout = 30_000) {
    if (this.#socket.destroyed) return Promise.reject(serverError("disconnected", "ZenTerm Server is not connected"));
    const id = this.#nextID++;
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        this.#pending.delete(id);
        reject(serverError("timed_out", `${method} did not answer`));
      }, timeout);
      this.#pending.set(id, { resolve, reject, timer });
      this.#socket.write(`${JSON.stringify({ jsonrpc: "2.0", id, method, params })}\n`);
    });
  }

  close() {
    this.#socket.destroy();
  }

  #receive(chunk) {
    this.#buffer += chunk;
    const lines = this.#buffer.split("\n");
    this.#buffer = lines.pop();
    for (const line of lines) if (line) this.#handle(JSON.parse(line));
  }

  #handle(message) {
    if (message.id === undefined || message.id === null) return this.#onNotification(message);
    const waiting = this.#pending.get(message.id);
    if (!waiting) return;
    this.#pending.delete(message.id);
    clearTimeout(waiting.timer);
    if (message.error) waiting.reject(serverError(message.error.data?.kind ?? "server", message.error.message));
    else waiting.resolve(message.result);
  }

  #failPending() {
    for (const { reject, timer } of this.#pending.values()) {
      clearTimeout(timer);
      reject(serverError("disconnected", "ZenTerm Server disconnected"));
    }
    this.#pending.clear();
  }
}

export function serverError(kind, message) {
  return Object.assign(new Error(message), { kind });
}
