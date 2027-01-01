// Checks what the phone app needs on this computer, then runs the bridge and `tailscale serve` until one of them ends.
import { spawn } from "node:child_process";
import { readFile } from "node:fs/promises";
import net from "node:net";
import { constants } from "node:os";
import path from "node:path";
import { setTimeout as pause } from "node:timers/promises";
import { fileURLToPath } from "node:url";
import { readOptions, serverSocket } from "../../bridge/options.mjs";
import { appleKey } from "../../bridge/push/apple-app.mjs";
import { alertKey } from "../../bridge/push/start-alerts.mjs";
import { ServerLink } from "../../bridge/server-link.mjs";
import { askTailscale, readTailnet } from "../../bridge/tailnet.mjs";
import { hasPhoneOpened } from "../../bridge/usage-log.mjs";

const inRepo = (file) => fileURLToPath(new URL(`../../${file}`, import.meta.url));
const SESSIONS = ["app", "dev-app"];
const HTTPS_PORT = 443;
const ANSWER_MS = 3_000;
const STOP_MS = 5_000;
const LOOK_MS = 20;
// The signal Ctrl-C sends, which both programs are used to ending on.
const STOP_SIGNAL = "SIGINT";
// Reads the groups to end, one to a line, and ends the newest first once this script is gone and its pipe closes.
const CLEAN_UP = 'while read -r group; do groups="-$group $groups"; done; kill -s INT -- $groups';

const running = [];
let isStopping = false;
let cleanUp;

// A closed pane takes the terminal with it, and writing to it then would end this script before the programs it runs.
process.stderr.on("error", () => {});
for (const signal of ["SIGINT", "SIGTERM", "SIGHUP"]) process.on(signal, () => stop(128 + constants.signals[signal]));

const options = await check(process.argv.slice(2)).catch((error) => {
  console.error(`✗ ${error.message}\n  Then run this again.`);
  process.exit(1);
});
run(options);

async function check(args) {
  const given = readOptions(args);
  const port = Number(given.port);
  if (!(port >= 1 && port <= 65_535)) throw new Error("--port takes a number from 1 to 65535.");
  const { session, socket } = await serverFor(given, (name) => args.some((word) => word === name || word.startsWith(`${name}=`)));
  if (!(await answers({ path: socket }))) throw new Error(`No ZenTerm answers at ${socket}. Open it, or leave out --session and --socket.`);
  await readTailnet();
  if (await answers({ port, host: "127.0.0.1" })) {
    throw new Error(`Port ${port} is taken. Stop the program that has it, which may be another bridge, or name a free port with --port.`);
  }
  const { stdout } = await askTailscale("serve", "status", "--json");
  refuseOtherForward(JSON.parse(stdout) ?? {});
  return { ...given, session, socket, tailnet: true, "apple-team": await alertTeam(given) };
}

// A server keeps running after its app quits, so two can answer, and the ZenTerm pane this runs in tells which is meant.
async function serverFor(given, isNamed) {
  const { ZEN_PANE: pane, HC_TERMINAL_SOCKET: paneSocket, HC_SESSION: paneSession } = process.env;
  if (isNamed("--session")) return given;
  if (isNamed("--socket")) return { session: paneSession || "app", socket: given.socket };
  if (pane && paneSocket && (await answers({ path: paneSocket }))) return { session: paneSession || "app", socket: paneSocket };
  const answering = await thoseThat(SESSIONS, (session) => answers({ path: serverSocket(session) }));
  if (answering.length === 0) throw new Error("ZenTerm is not running. Open it.");
  const inUse = answering.length > 1 ? await thoseThat(answering, hasTerminals) : answering;
  if (inUse.length !== 1) throw new Error("ZenTerm and ZenTerm Dev both run here. Name one: --session app, or --session dev-app.");
  return { session: inUse[0], socket: serverSocket(inUse[0]) };
}

// `zen` can start a server for an app nobody uses here, and that one stays empty.
async function hasTerminals(session) {
  const link = await ServerLink.open(serverSocket(session)).catch(() => null);
  const answer = await link?.call("events.subscribe", {}, ANSWER_MS).catch(() => null);
  link?.close();
  return Boolean(answer?.terminals.length);
}

async function thoseThat(all, isKept) {
  const kept = await Promise.all(all.map(isKept));
  return all.filter((_, at) => kept[at]);
}

function answers(where) {
  return new Promise((resolve) => {
    const socket = net.connect(where);
    socket.once("error", () => resolve(false));
    socket.once("connect", () => {
      socket.destroy();
      resolve(true);
    });
  });
}

function refuseOtherForward({ Foreground: foreground, ...background }) {
  const isForward = ({ TCP: ports }) => ports?.[HTTPS_PORT] !== undefined;
  const shown = Object.values(foreground ?? {}).find(isForward);
  if (!shown && !isForward(background)) return;
  const { TCP: ports, Web: sites } = shown ?? background;
  const { TCPForward: plain } = ports[HTTPS_PORT];
  const [, site] = Object.entries(sites ?? {}).find(([host]) => host.endsWith(`:${HTTPS_PORT}`)) ?? [];
  const { Proxy: web = "something else" } = Object.values(site?.Handlers ?? {})[0] ?? {};
  const step = shown
    ? "Press Ctrl-C where `tailscale serve` runs."
    : `Turn it off: tailscale serve --${plain ? "tcp" : "https"}=${HTTPS_PORT} off`;
  throw new Error(`Another Tailscale forward sends this computer's HTTPS address to ${plain ?? web}. ${step}`);
}

// A team in Xcode's file is there to build the app, so without a push key it asks for no alerts. One given here does.
async function alertTeam({ "apple-team": team, state }) {
  if (team !== undefined) {
    await alertKey(state);
    return team;
  }
  if (!(await appleKey(state))) return undefined;
  const text = await readFile(inRepo("apps/ios/Config/Local.xcconfig"), "utf8").catch(() => "");
  return /^[ \t]*DEVELOPMENT_TEAM[ \t]*=[ \t]*(\w+)/m.exec(text)?.[1];
}

function run(options) {
  cleanUp = spawn("/bin/sh", ["-c", CLEAN_UP], { detached: true, stdio: ["pipe", "ignore", "ignore"] });
  const args = Object.entries(options).flatMap(([name, value]) => {
    if (value === undefined) return [];
    return value === true ? [`--${name}`] : [`--${name}=${value}`];
  });
  const bridge = start("The bridge", process.execPath, [inRepo("bridge/start.mjs"), ...args], ["ignore", "inherit", "inherit", "ipc"]);
  bridge.once("message", async () => {
    if (!(await hasPhoneOpened(path.join(options.state, "usage.ndjson")))) offerCode(options.state);
    if (!isStopping) forward(options.port);
  });
}

function forward(port) {
  const serve = start("`tailscale serve`", "tailscale", ["serve", port], ["ignore", "inherit", "pipe"]);
  serve.stderr.on("data", (text) => {
    process.stderr.write(text);
    if (/access denied/i.test(text)) console.error("\nTailscale takes this from its operator alone. Become it once: sudo tailscale set --operator=$USER");
  });
}

function offerCode(state) {
  const more = state === readOptions([]).state ? [] : ["--state", path.resolve(state)];
  const command = ["node", inRepo("bridge/connect-code.mjs"), ...more].map(quoted).join(" ");
  console.log("\nNo phone has connected yet. On the phone, sign in to Tailscale with the login this computer uses, and open the app.");
  console.log("apps/ios/README.md says how to put it there.");
  console.log(`To show the code it scans, run this in another pane:\n  ${command}\n`);
}

const quoted = (word) => (/^[\w@%+=:,./-]+$/.test(word) ? word : `'${word.replaceAll("'", "'\\''")}'`);

// In a group of its own, a program is out of reach of the terminal's Ctrl-C, so this script decides the order they end in.
function start(name, command, args, stdio) {
  const program = spawn(command, args, { detached: true, stdio });
  program.once("error", (error) => stop(1, `✗ ${name} did not start: ${error.message}`));
  if (program.pid === undefined) return program;
  cleanUp.stdin.write(`${program.pid}\n`);
  running.unshift(program.pid);
  program.once("exit", (code, signal) => stop(1, `✗ ${name} ended with ${signal ?? `exit code ${code}`}, so both are stopped.`));
  return program;
}

async function stop(exitCode, why) {
  if (isStopping) return;
  isStopping = true;
  if (why) console.error(why);
  for (const group of running) await end(group);
  process.exit(exitCode);
}

async function end(group) {
  for (const signal of [STOP_SIGNAL, "SIGKILL"]) {
    send(group, signal);
    for (let waited = 0; waited < STOP_MS; waited += LOOK_MS) {
      if (!send(group, 0)) return;
      await pause(LOOK_MS);
    }
  }
}

function send(group, signal) {
  try {
    return process.kill(-group, signal);
  } catch {
    return false;
  }
}
