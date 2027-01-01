import { randomBytes } from "node:crypto";
import { homedir } from "node:os";
import path from "node:path";
import { parseArgs } from "node:util";
import { createBridge } from "./bridge.mjs";
import { createMessages } from "./conversation.mjs";
import { createFitting } from "./fitting.mjs";
import { screenGrid } from "./grid.mjs";
import { home } from "./home.mjs";
import { keptText } from "./kept-file.mjs";
import { createLastWords, createLatest } from "./latest.mjs";
import { machineLooks } from "./machine-looks.mjs";
import { createPictures } from "./pictures.mjs";
import { startAlerts } from "./push/start-alerts.mjs";
import { createQueue } from "./queue.mjs";
import { createSeen } from "./seen.mjs";
import { createSentPictures } from "./sent-pictures.mjs";
import { ServerFeed } from "./server-feed.mjs";
import { readPaint } from "./server-paint.mjs";
import { withoutSuggestions } from "./suggestion.mjs";
import { readTailnet } from "./tailnet.mjs";
import { followTheme } from "./theme.mjs";
import { createUsageLog } from "./usage-log.mjs";

const APPS = { app: "com.drucial.ZenTerm", "dev-app": "com.drucial.ZenTerm.dev" };
const LATEST_MS = 2_500;
const LOOKS_MS = 60_000;

const { values: options } = parseArgs({
  options: {
    session: { type: "string", default: "dev-app" },
    socket: { type: "string" },
    port: { type: "string", default: "4180" },
    tailnet: { type: "boolean", default: false },
    "apple-team": { type: "string" },
    state: { type: "string", default: path.join(homedir(), ".local/state/zenterm-companion") },
  },
});

async function appToken(file) {
  const token = (await keptText(file, () => randomBytes(24).toString("base64url"))).trim();
  if (token.length < 32) throw new Error(`${file} holds no usable token. Delete it and start again.`);
  return token;
}

const { session, port } = options;
const tokenFile = path.join(options.state, "token");
const access = {
  token: await appToken(tokenFile),
  hosts: new Set([`127.0.0.1:${port}`, `localhost:${port}`]),
  tailnet: options.tailnet ? await readTailnet() : null,
};
const usage = createUsageLog({ file: path.join(options.state, "usage.ndjson") });
const alerts = options["apple-team"] === undefined
  ? null
  : await startAlerts({
      folder: options.state,
      team: options["apple-team"],
      token: access.token,
      log: usage.alerted,
      lastWords: (address) => lastWords(address),
    });
const socketPath = options.socket ?? path.join(homedir(), ".local/state/zenterm-server", session, `${session}.sock`);
const feed = new ServerFeed({
  socketPath,
  onChange() {
    alerts?.follow(feed.view());
    bridge.publish();
  },
});
const theme = followTheme({
  file: path.join(homedir(), "Library/Application Support/ZenTerm/theme.json"),
  onChange: () => bridge.publish(),
});
let looks = new Map();
const readLooks = async () => {
  looks = await machineLooks(APPS[session], feed.view().machines);
  bridge.publish();
};
const claude = { call: feed.call, folder: path.join(homedir(), ".claude") };
const lastWords = createLastWords(claude);
const latest = createLatest(claude, { onChange: () => bridge.publish() });
const appHome = () => {
  const now = feed.view();
  latest.look(now.agents);
  return { ...home(now, looks, latest.lines), theme: theme.id() };
};
const messages = createMessages(claude);
const call = withoutSuggestions(feed.call, (terminal) => readPaint(socketPath, terminal));
const isAgent = (terminal) => feed.view().agents.some(({ address }) => address === terminal);
const fitting = createFitting({ socketPath, colors: theme.terminal });
const fit = (terminal, size) => fitting.hold(terminal, isAgent(terminal) ? null : size);
const grid = async (terminal) => {
  return isAgent(terminal) ? null : screenGrid(await readPaint(socketPath, terminal), theme.terminal());
};
const pictures = createPictures({ folder: path.join(options.state, "pictures") });
const bridge = createBridge({
  access, home: appHome, call, pictures, theme, usage, alerts, messages, grid, fit,
  sentPicture: createSentPictures(claude),
  queue: createQueue(claude),
  opened: createSeen({ call: feed.call, agents: () => feed.view().agents }),
});
bridge.server.listen(Number(port), "127.0.0.1", () => {
  console.log(`ZenTerm's bridge is ready on http://127.0.0.1:${port}`);
  if (access.tailnet) console.log(`On your phone, once \`tailscale serve ${port}\` runs: https://${access.tailnet.host}`);
  console.log(`Its token is in ${tokenFile}`);
  console.log(alerts ? "Alerts are on" : "Alerts are off. --apple-team turns them on");
});
feed.run();
setInterval(() => bridge.isWatched() && latest.look(feed.view().agents), LATEST_MS);
if (APPS[session]) {
  setTimeout(readLooks, 1_000);
  setInterval(readLooks, LOOKS_MS);
}
