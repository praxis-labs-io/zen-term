#!/usr/bin/env node
// Serves the app a list of made-up agents that react to an answer, for the simulator: `node made-up-bridge.mjs [port] [light]`.
import { execFile } from "node:child_process";
import { randomBytes } from "node:crypto";
import { mkdtempSync, readFileSync } from "node:fs";
import http from "node:http";
import { tmpdir } from "node:os";
import path from "node:path";
import { setTimeout as pause } from "node:timers/promises";
import { proof } from "../../bridge/access.mjs";
import { createBridge } from "../../bridge/bridge.mjs";
import { contextIn, conversation } from "../../bridge/conversation.mjs";
import { screenGrid } from "../../bridge/grid.mjs";
import { home } from "../../bridge/home.mjs";
import { latestIn } from "../../bridge/latest.mjs";
import { createSeen } from "../../bridge/seen.mjs";
import { createPictures } from "../../bridge/pictures.mjs";
import { queueIn } from "../../bridge/queue.mjs";
import { applyEvent, fromSnapshot, listView, workspacesIn } from "../../bridge/model.mjs";
import { alertID, appMessage } from "../../bridge/push/apple-app.mjs";
import { claudeInput } from "../../bridge/screen.mjs";
import { serverError } from "../../bridge/server-link.mjs";
import { terminalColors, themeColors } from "../../bridge/theme.mjs";

const [port = "4184", look = "dark"] = process.argv.slice(2);
const PAPER = { dark: false, background: "#f6f5f1", foreground: "#1f2738", accent: "#0a7355", ansi: ["#1f2738", "#b5344a", "#0a7355", "#d99000", "#2f5dd3"] };
const EDGE = "─".repeat(100);
const RULE = "╌".repeat(100);
const box = (above, draft = "") => `${above}\n\n${EDGE}\n❯ ${draft}\n${EDGE}\n  ⏵⏵ auto mode on`;
const ago = (minutes) => Date.now() - minutes * 60_000;

const terminal = (address, name, workspace, more) => ({
  address, name, argv: ["/bin/zsh"], cwd: "/code", labels: { "zen.workspace": workspace }, state: "live", created_ms: ago(300),
  foreground: { name: "zsh", argv: ["zsh"], shell: true, cwd: "/code" }, ...more,
});
const agent = (address, name, workspace, status, minutes, more) =>
  terminal(address, name, workspace, { status: { app: "claude-code", ...status }, status_ms: ago(minutes), foreground: { name: "claude", argv: ["claude"] }, ...more });
const program = (address, name, workspace, argv, more) => terminal(address, name, workspace, { foreground: { name: argv[0], argv }, ...more });

let state = fromSnapshot({
  seq: 1,
  machines: [{ id: "d", name: "desk", state: "connected" }, { id: "s", name: "studio", state: "connected" }, { id: "l", name: "laptop", state: "unreachable" }],
  terminals: [
    agent("t1", "Settings redesign with a name long enough to wrap", "app", { state: "blocked", kind: "permission", msg: "Bash: swift test --filter SettingsTests" }, 4),
    agent("t10", "Pick a color", "app", { state: "blocked", kind: "question", msg: "Which color: red or blue?" }, 2),
    agent("t11", "Trust a folder", "app", { state: "blocked", kind: "permission", msg: "Trust this folder?" }, 1),
    agent("desk/t2", "Docs", "site", { state: "error", app: "codex", msg: "Overloaded" }, 12),
    agent("t3", "Onboarding", "app", { state: "working" }, 2),
    agent("t12", "Welcome tests", "app", { state: "working" }, 1, { parent: "t3" }),
    program("t4", "dev server", "app", ["pnpm", "dev"], { parent: "t3", die_with_parent: true }),
    program("t13", "simulator", "app", ["docker", "run"], { parent: "t12" }),
    agent("desk/t14", "Linux build", "site", { state: "working" }, 1, { parent: "a/t3" }),
    program("desk/t15", "cargo", "site", ["cargo", "build"], { parent: "desk/t14" }),
    terminal("t5", "~/code", "app"),
    agent("t6", "Fix login", "login", { state: "done", app: "gemini" }, 30, { labels: { "zen.workspace": "login", "zen.turn-unseen": "true" } }),
    program("t7", "btop", "none", ["btop"]),
    program("desk/t8", "tests", "site", ["cargo", "test"]),
    agent("laptop/t9", "Release notes", "notes", { state: "working" }, 90),
  ],
});
const workspaces = workspacesIn([{ workspaces: [
  { key: "app", name: "Zen Term", folder: "/app" }, { key: "login", folder: "/login", worktree: { parentTitle: "Zen Term", name: "fix/login" } },
  { key: "site", name: "Website", folder: "/site" }, { key: "notes", name: "Notes", folder: "/notes" },
] }]);
const screens = {
  t1: `⏺ Icon Style is on the Appearance page now, and Settings search finds it there. I want to run the Settings tests before I call it done.

${EDGE}
 Bash command
 Run the Settings tests
 ⚠ Claude Code will automatically block this request in 1:30, to avoid holding up an unattended session

${RULE}
 │ swift test --filter SettingsTests
${RULE}

 Do you want to proceed?
 ❯ 1. Yes
   2. Yes, and don't ask again for swift test commands in /code/app
   3. Yes, and switch to auto mode · auto mode handles these prompts for you
   4. No

 tab to amend · ctrl+x r to report unwanted prompt · esc to cancel`,
  t12: box("⏺ Running the welcome tests\n\n✻ Working… (1s)", "Also run them with the window at its smallest size, and tell me which ones\n  need a wider one"),
  t10: `${EDGE}\n  Ask · Color\n  Which color: red or blue?\n\n  ❯ 1. Red\n       Warm, and used for errors.\n    2. Blue\n       Calm, and used for links.\n    3. Type something else\n\n  ↑/↓ to navigate · enter to select · esc to cancel`,
  t11: "Do you trust the files in this folder?\n\n  Yes, I trust it\n  No, exit",
  t3: box(`⏺ I moved the welcome screen into its own file.\n\n  Update(Sources/Onboarding/Welcome.swift)\n  ⎿  Added 42 lines, removed 18 lines\n\n✻ Reading the window tests… (2m 4s · ↓ 6.1k tokens)`),
};

const mine = (content) => ({ type: "user", origin: { kind: "human" }, message: { content } });
const said = (text) => ({ type: "assistant", message: { usage: { cache_read_input_tokens: 84_200 }, content: [{ type: "text", text }] } });
const did = (id, name, input) => ({ type: "assistant", message: { content: [{ type: "tool_use", id, name, input }] } });
const result = (id, content, lines) => ({
  type: "user", toolUseResult: lines && { structuredPatch: [{ lines }] }, message: { content: [{ type: "tool_result", tool_use_id: id, content }] },
});
const patch = (added, removed) => [...Array(added).fill("+"), ...Array(removed).fill("-")];
const transcripts = {
  t12: [mine("Run the welcome tests"), said("Running them now.")],
  t1: [
    mine([{ type: "text", text: "Move Icon Style to the Appearance page" }, { type: "image" }]),
    did("a", "Read", { file_path: "/app/SettingsWindow.swift" }), did("b", "Grep", { pattern: "iconStyle" }), did("c", "Bash", { command: "git status" }),
    did("d", "Edit", { file_path: "/app/SettingsCatalog.swift" }), result("d", "ok", patch(14, 9)),
    did("e", "Edit", { file_path: "/app/AppearancePageWithAFileNameTooLongForAPhone.swift" }), result("e", "ok", patch(128, 6)),
    said("**Icon Style** is on the Appearance page now, and Settings search finds it there. I want to run the Settings tests before I call it done."),
    did("f", "Bash", { command: "swift test --filter SettingsTests", description: "Run the Settings tests" }),
  ],
  t3: [
    mine("Split the welcome screen out of `Onboarding.swift`"),
    said(`Three parts, and only the first changes what a person sees:

1. **Welcome** moves to \`Welcome.swift\`.
2. The window keeps its size and its place.
   - Closing it early still counts as done.
3. The tests follow it.

## What it calls

\`\`\`swift
WelcomeScreen(theme: .current) { window.close() }
\`\`\`

| Check | Result | Time |
| --- | --- | --- |
| Unit | pass | 4 s |
| Window | not run | |

> The old file stays until the tests pass.`),
    mine("Go ahead"),
    did("a", "Write", { file_path: "/app/Welcome.swift", content: "a\n".repeat(42) }), result("a", "ok"),
    did("b", "Bash", { command: "swift test --filter OnboardingTests" }),
    result("b", "Test Suite 'OnboardingTests' started\nTest Case 'testWelcomeKeepsItsSize' passed (0.021 seconds)\nTest Case 'testClosingEarlyCounts' passed (0.004 seconds)\nExecuted 2 tests, with 0 failures in 0.025 seconds"),
  ],
};
const interrupted = { type: "user", message: { content: "[Request interrupted by user]" } };
function tell(address, ...entries) {
  transcripts[address]?.push(...entries);
}
let pictureCount = 0;
function asClaudeWrites(text) {
  const paths = text.match(/\/\S+\.jpg/g) ?? [];
  const kept = text.replace(/\n?\/\S+\.jpg/g, "");
  return paths.length ? `${paths.map(() => `[Image #${++pictureCount}] `).join("")}${kept.replace(/\n+/g, "\n")}` : kept;
}
function messages(address) {
  const entries = transcripts[address]?.map((entry, index) => ({ uuid: `${index}`, parentUuid: `${index - 1}`, ...entry }));
  return entries ? { version: `${entries.length}`, items: conversation(entries), context: contextIn(entries) } : null;
}

const bar = (share) => `\x1b[32m${"█".repeat(share)}\x1b[90m${"░".repeat(40 - share)}\x1b[0m`;
const wave = Array.from({ length: 76 }, (_, at) => "⣀⣤⣶⣿⣷⣦⣄⡀"[at % 8]).join("");
const monitor = (rows) => `\x1b[?1049h${[
  `╭─┐\x1b[1mcpu\x1b[0m┌${"─".repeat(72)}╮`,
  ...[31, 12, 24].map((share, core) => `│ C${core} ${bar(share)} ${String(share * 2).padStart(3)}%${" ".repeat(28)}│`),
  `├${"─".repeat(78)}┤`, `│ \x1b[36m${wave}\x1b[0m │`, `│ \x1b[35m${[...wave].reverse().join("")}\x1b[0m │`, `╰${"─".repeat(78)}╯`,
  `\x1b[7m  PID  Program                 Memory    CPU${" ".repeat(36)}\x1b[0m`,
  ...Array.from({ length: rows }, (_, at) => `${String(4120 + at * 37).padStart(5)}  ${["zsh", "node", "swift-build", "日本語 editor"][at % 4].padEnd(22)}  \x1b[33m${String(900 - at * 31).padStart(5)} MB\x1b[0m  ${(9.8 - at * 0.4).toFixed(1).padStart(4)}%`),
].join("\r\n")}`;
let lent = null;

const latest = () => new Map(Object.keys(transcripts).map((address) => [address, latestIn(messages(address)?.items ?? []) ?? ""]));

let seq = 1;
function change(address, type, data) {
  state = applyEvent(state, { seq: ++seq, type, terminal: address, data }, Date.now());
  bridge.publish();
}
const work = (address, shown) => {
  screens[address] = box(`${screens[address].split(EDGE)[0].trimEnd()}\n\n${shown}\n\n✻ Working… (1s)`, claudeInput(screens[address]) ?? "");
  change(address, "status", { status: { app: "claude-code", state: "working" } });
};
function takeBack(address) {
  const back = waitingAt(address);
  tell(address, ...back.map((content) => ({ type: "queue-operation", operation: "popAll", content, timestamp: `${Date.now()}` })));
  screens[address] = screens[address].replace(/❯ \n/, `❯ ${back.join("\n  ")}\n`);
}
const QUESTIONS = [
  { header: "Length", question: "The install guide now has a table of the setup steps, what setup changes, the first lesson, how to leave and come back, and four shortcuts. How does that length feel?", options: [
    ["Keep it all (Recommended)", "It matches what you asked for: what setup shows, and the notes on the ticket."],
    ["Drop the shortcuts", "Removes the table of four shortcuts. Another page has them, and setup teaches them."],
    ["Steps and lesson only", "Keeps the table of steps and the lesson. Cuts what setup changes, and the shortcuts."],
  ] },
  { header: "Links", question: "Which pages should link to it?", multiSelect: true, options: [["Home", "The first page a person sees."], ["Agents", "How to run one."], ["Shortcuts", "Every shortcut there is."]] },
  { header: "After release", question: "Who merges it?", options: [["Ask me first (Recommended)", ""], ["Merge it when the tests pass", ""]] },
];
const asking = new Map();
const answered = ({ options }, given) => given.map((number) => options[number - 1][0]).join(", ");
function ask(address) {
  asking.set(address, { at: 0, given: QUESTIONS.map(() => []) });
  tell(address, did("ask", "AskUserQuestion", { questions: QUESTIONS }));
  showQuestion(address);
  change(address, "status", { status: { app: "claude-code", state: "blocked", kind: "question", msg: QUESTIONS[0].question } });
}
function showQuestion(address) {
  const { at, given } = asking.get(address);
  const tabs = QUESTIONS.map(({ header }, index) => `${header}${given[index].length ? " ✔" : ""}`).join("   ");
  const { question, options = [["Submit answers", ""], ["Cancel", ""]], multiSelect } = QUESTIONS[at] ?? {};
  const words = question ? [`  │ ${question.slice(0, 90)}`, `  │ ${question.slice(90)}`] : QUESTIONS.map(({ header }, index) => `  ${`${header}:`.padEnd(16)}${answered(QUESTIONS[index], given[index]) || "Not answered"}`);
  const mark = (index) => (multiSelect ? `[${given[at].includes(index + 1) ? "✔" : " "}] ` : "");
  const rows = options.flatMap(([label, detail], index) => [`  ${index ? " " : "❯"} ${index + 1}. ${mark(index)}${label}`, ...(detail ? [`           ${detail}`] : [])]);
  const footer = `  ↑/↓ to navigate · ${multiSelect ? "space to toggle" : "enter to select"} · esc to cancel`;
  screens[address] = [EDGE, `  Ask  ${tabs}   Submit`, ...words, "", ...rows, ...(multiSelect ? ["       Next"] : []), "", footer].join("\n");
}
function answer(address, key) {
  const { at, given } = asking.get(address);
  if (at < QUESTIONS.length && key !== "esc") {
    const number = Number(key);
    if (!QUESTIONS[at].multiSelect) given[at] = [number];
    else if (number) given[at] = given[at].includes(number) ? given[at].filter((each) => each !== number) : [...given[at], number].sort();
    if (!QUESTIONS[at].multiSelect || key === "right") asking.get(address).at += 1;
    return showQuestion(address);
  }
  asking.delete(address);
  const answers = Object.fromEntries(QUESTIONS.map((each, index) => [each.question, answered(each, given[index])]));
  tell(address, key === "1" ? { ...result("ask", "answered"), toolUseResult: { answers } } : result("ask", "turned down"), said(key === "1" ? "I have what I need." : "I will leave it as it is."));
  screens[address] = box("⏺ Answered");
  work(address, "⏺ Going on");
}
// One with a picture stays in the queue until the next message. Its upload takes as long as the Mac is busy, so no clock here
// can be right for it.
const hasPicture = (text) => text.startsWith("[Image #");
const waitingAt = (address) => queueIn(transcripts[address] ?? []).waiting.map(({ content }) => content);
const taken = (text) => [{ type: "queue-operation", operation: "remove", content: text }, mine(text)];
function takeIn(address, text) {
  tell(address, ...waitingAt(address).filter(hasPicture).flatMap(taken), { type: "queue-operation", operation: "enqueue", content: text, timestamp: `${Date.now()}` });
  if (hasPicture(text)) return;
  setTimeout(() => {
    if (!waitingAt(address).includes(text)) return;
    tell(address, ...taken(text));
    work(address, `❯ ${text}`);
    if (text.startsWith("Ask me")) ask(address);
  }, 4_000);
}
const counted = (text) => text.replace("in 1:30", `in 1:${String(59 - (Math.floor(Date.now() / 1000) % 60)).padStart(2, "0")}`);
const SUGGESTIONS = { t6: "Run the login tests again, then open the pull request", "desk/t14": "yes, ask the other agent to do it and tell me when it is done" };
// An agent that works prints more each time the app looks.
let linesPrinted = 0;
function printMore(address) {
  if (address === "desk/t14") screens[address] = box(`⏺ Building for Linux\n\n  Compiled ${++linesPrinted} crates\n\n✻ Working… (1s)`);
}
const server = {
  "terminal.get": (address) => state.terminals.get(address),
  "terminal.read": (address) => {
    printMore(address);
    return { text: counted(screens[address] ?? "$ "), complete: true, suggestion: SUGGESTIONS[address] };
  },
  "terminal.keys": (address, { keys: [key] }) => {
    if (asking.has(address)) return answer(address, key);
    if (key === "up") return takeBack(address);
    if (key === "enter" && claudeInput(screens[address])) {
      tell(address, mine(claudeInput(screens[address])));
      screens[address] = box(screens[address].split(EDGE)[0].trimEnd());
      return;
    }
    if (key === "ctrl+u") return void (screens[address] = box(screens[address].split(EDGE)[0].trimEnd()));
    tell(address, key === "esc" ? interrupted : said(`You picked ${key}.`));
    work(address, key === "esc" ? "  Interrupted" : `⏺ You picked ${key}.`);
  },
  "terminal.send": async (address, { text: sent }) => {
    const text = asClaudeWrites(sent);
    if (text === REFUSED_WITH_THE_NEXT) await new Promise((refuse) => (refuseTheHeld = refuse));
    if (text === REFUSED_LATE) {
      await pause(3_000);
      refuseTheHeld();
    }
    if (address === "t6" || text === REFUSED_LATE || text === REFUSED_WITH_THE_NEXT) throw serverError("exited", "This agent has ended.");
    const isHeld = Boolean(claudeInput(screens[address]));
    if (!hasPicture(text)) await pause(isHeld ? 500 : 3_000);
    if (isHeld) setTimeout(() => takeIn(address, text), 4_000);
    else takeIn(address, text);
    if (text === LOSE_THE_MAC) setTimeout(loseTheMac, 500);
    return { queued: isHeld };
  },
  "terminal.interrupt": (address) => {
    tell(address, interrupted);
    screens[address] = box("  Interrupted");
    change(address, "status", { status: { app: "claude-code", state: "idle" } });
    return { outcome: "stopped" };
  },
  "terminal.kill": (address) => change(address, "removed", {}),
  "terminal.label": (address) => change(address, "labels", { labels: { "zen.workspace": "login" } }),
};

// Long enough to leave the agent's screen before it is refused.
const REFUSED_LATE = "Refuse this late";
const REFUSED_WITH_THE_NEXT = "Refuse this with the next";
let refuseTheHeld = () => {};

const newRun = () => randomBytes(32).toString("base64");
const access = { token: "x", hosts: new Set([`localhost:${port}`]), tailnet: null, run: newRun() };
const oldProof = proof({ host: `localhost:${port}`, "zenterm-challenge": newRun() }, access);

// Another program on the bridge's port. It keeps what it hears, and answers as if it let the app in, or with an old proof.
const heard = [];
function stranger(request, response) {
  const told = { "/heard": heard, "/registrations": registrations }[request.url];
  if (told !== undefined) return response.writeHead(200, { "content-type": "application/json", "x-content-type-options": "nosniff" }).end(JSON.stringify(told));
  heard.push({ url: request.url, headers: request.headers });
  const [status, headers] = [[401], [200], [200, oldProof]][heard.length % 3];
  response.writeHead(status, headers);
  response.end("{}");
}
const strangerPort = Number(port) + 1;
http.createServer(stranger).listen(strangerPort, "127.0.0.1", () => console.log(`Another program on http://localhost:${strangerPort}`));

// A message that has the bridge go away and come back, as a restart does. Another program has its port meanwhile.
const LOSE_THE_MAC = "Lose the Mac";
function loseTheMac() {
  bridge.server.close();
  bridge.server.closeAllConnections();
  const other = http.createServer(stranger).listen(Number(port), "127.0.0.1");
  setTimeout(() => {
    access.run = newRun();
    other.close(() => bridge.server.listen(Number(port), "127.0.0.1"));
    other.closeAllConnections();
  }, 6_000);
}

// Long enough to close the app or open another agent before it comes.
const ALERT_MS = 10_000;
// The simulator takes an alert from this Mac, so none goes through Apple. `SIMULATOR` names one when several are booted.
const { SIMULATOR: simulator = "booted" } = process.env;
let registrations = 0;
const alerts = {
  async allow({ device }) {
    registrations += 1;
    console.log("alerts allowed on a phone with a name of", device.length, "characters");
    const message = appMessage({ title: "Pick a color", subtitle: "Needs You · Zen Term", body: "Question: Which color: red or blue?", agent: alertID("x", "t10") });
    setTimeout(() => execFile("xcrun", ["simctl", "push", simulator, "com.drucial.ZenTerm.companion", "-"], (error) => console.log(error?.message ?? "alert sent")).stdin.end(message), ALERT_MS);
  },
  async end() {
    console.log("alerts ended on a phone");
  },
};
const bridge = createBridge({
  access,
  home: () => ({ ...home(listView(state, workspaces, { connected: true, here: "air", hereID: "a", now: Date.now() }), new Map(), latest()), theme: look }),
  call: async (method, { terminal: address, ...params }) => {
    if (method !== "terminal.read" && method !== "terminal.get") console.log(method, address, JSON.stringify(params));
    return server[method](address, params) ?? {};
  },
  theme: { colors: () => themeColors(look === "light" ? PAPER : {}) },
  alerts,
  pictures: createPictures({ folder: path.join(mkdtempSync(path.join(tmpdir(), "made-up-")), "pictures") }),
  messages: async (address) => messages(address),
  grid: async (address) => (address === "t7" ? screenGrid(monitor(lent ? lent.rows - 9 : 22), terminalColors(look === "light" ? PAPER : {})) : null),
  fit: async (address, size) => {
    lent = address === "t7" ? size : null;
    console.log("fit", address, JSON.stringify(size));
    return Boolean(lent);
  },
  sentPicture: async () => ({ type: "image/png", bytes: readFileSync(new URL("../macos/icon/zen-term-avatar-1024.png", import.meta.url)) }),
  opened: createSeen({ call: async (method, { terminal }) => server[method](terminal), agents: () => listView(state, workspaces, { connected: true, here: "air", now: Date.now() }).agents }),
  queue: async (address) => queueIn(transcripts[address] ?? []),
  usage: { opened: () => () => {}, acted() {} },
});
bridge.server.listen(Number(port), "127.0.0.1", () => console.log(`Made-up agents on http://localhost:${port}, with the token x`));
