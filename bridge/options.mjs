import { statSync } from "node:fs";
import { homedir } from "node:os";
import path from "node:path";
import { parseArgs } from "node:util";

// The installed ZenTerm takes the server's unnamed session, which zen-server calls `default`.
const SERVER_NAMES = { app: "default" };

/** The bridge's options in `args`, with the defaults `README.md` lists. Throws on one it does not take. */
export function readOptions(args) {
  const { values } = parseArgs({
    args,
    options: {
      session: { type: "string", default: "dev-app" },
      socket: { type: "string" },
      port: { type: "string", default: "4180" },
      tailnet: { type: "boolean", default: false },
      "apple-team": { type: "string" },
      state: { type: "string", default: path.join(homedir(), ".local/state/zenterm-companion") },
    },
  });
  return { ...values, socket: values.socket ?? serverSocket(values.session) };
}

/** Where the server of a `session` listens, by the rule in zen-server's `paths.rs`: the runtime folder, or its state folder. */
export function serverSocket(session, { env = process.env, home = homedir(), uid = process.getuid(), isFolder = isFolderHere } = {}) {
  const name = SERVER_NAMES[session] ?? session;
  const runtime = env.XDG_RUNTIME_DIR || [`/run/user/${uid}`].find(isFolder);
  if (runtime) return path.join(runtime, "zenterm-server", `${name}.sock`);
  return path.join(env.XDG_STATE_HOME || path.join(home, ".local/state"), "zenterm-server", name, `${name}.sock`);
}

function isFolderHere(folder) {
  return statSync(folder, { throwIfNoEntry: false })?.isDirectory() ?? false;
}
