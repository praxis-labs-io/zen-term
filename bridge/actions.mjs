import { reportedState, takesReply } from "./model.mjs";
import { isPicturePath } from "./pictures.mjs";
import { comesBack, showsOnly, withoutPasteTags } from "./queue.mjs";
import { claudeInput, readScreen } from "./screen.mjs";
import { serverError } from "./server-link.mjs";

const KEYS = new Set(["enter", "esc", "tab", "up", "down", "left", "right", "space", "y", "n", ..."0123456789", "right enter"]);
const TYPING_MS = 4_000;
const UNANSWERED = new Set(["timed_out", "disconnected", undefined]);
const LOOK_AGAIN_MS = 50;
const ESCAPE_MS = 4_000;
const BOX_MS = 3_000;
/** Cut one line of a message box up to the cursor, or from it on. The next press joins what is left to the line beside it. */
const CUTS = { before: "ctrl+u", after: "ctrl+k" };
const UNSURE = "No answer came back, so this may have arrived. Check the screen before you try again.";
const ALREADY_TAKEN = "The agent already has this message.";
const MAY_HAVE_TAKEN = "Your Mac did not say which queued messages came back, so here they all are. The agent may already have some of them.";
const STILL_IN_BOX = "Your queued messages are here. They may still be in the agent's input box at the Mac, and so may a newer one.";
const OUTCOMES = {
  stopped: "Stopped.",
  exited: "It ended.",
  still_working: "It is still working. Stop it again, or end it.",
  unknown: "The stop key was pressed. ZenTerm cannot tell whether it stopped.",
};
// What ZenTerm presses for the same: Claude Code sets its draft aside, and its next submit puts it back.
const CLAUDE_STASH = "ctrl+s";
const ACTIONS = { key, message, reply, take_back: takeBack, send_typed: sendTyped, clear_typed: clearTyped, stop, end };

/** The names of the actions `act` runs. */
export const ACTION_NAMES = new Set(Object.keys(ACTIONS));

/**
 * Runs one action on a terminal, and answers what it `said`, and whether that `isBrief`: news for a moment. Refuses
 * anything that could answer a prompt the person has not read. `queue(terminal)` is what waits for an agent, and `isHeard()`
 * whether the one who asked is still there for the answer.
 */
export async function act(call, { action, ...request }, { now = Date.now(), queue = async () => null, isHeard = () => true } = {}) {
  if (!ACTION_NAMES.has(action)) throw serverError("invalid", "Unknown action");
  if (typeof request.terminal !== "string" || !request.terminal) throw serverError("invalid", "Name a terminal");
  return ACTIONS[action](call, request, now, { queue, isHeard }).catch((error) => {
    throw error.kind && UNANSWERED.has(error.kind) ? serverError(error.kind, UNSURE) : error;
  });
}

async function key(call, { terminal, key: name, mark }, now) {
  if (!KEYS.has(name)) throw serverError("invalid", "That key is not available here");
  const { state, lastTyped } = await agent(call, terminal);
  if (state !== "blocked" && state !== "unknown") throw serverError("not_waiting", "This agent is not waiting for a key");
  const screen = await untouched(call, { terminal, mark, lastTyped }, now);
  const goesToBox = state === "blocked" && name !== "esc" && claudeInput(screen);
  if (goesToBox) throw serverError("input", "The agent's input box has other text in it, and that key would go there. Send or clear that text first.");
  await call("terminal.keys", { terminal, keys: name.split(" "), force: state === "blocked" });
  return {};
}

async function message(call, { terminal, text, mark }, now) {
  needText(text);
  const { state, ...to } = await agent(call, terminal);
  if (state === "blocked") throw serverError("blocked", "This agent is waiting for an answer. Use the keys.");
  if (state === "unknown") await sameScreen(call, terminal, mark);
  return send(call, { terminal, text, ...to }, now);
}

async function reply(call, { terminal, text, mark }, now) {
  needText(text);
  const { state, repliable, ...to } = await agent(call, terminal);
  if (state !== "blocked") throw serverError("not_waiting", "This agent is not waiting for an answer");
  if (!repliable) throw serverError("blocked", "This agent is waiting for an answer. Use the keys.");
  const screen = await untouched(call, { terminal, mark, lastTyped: to.lastTyped }, now);
  if (claudeInput(screen)) throw serverError("input", "The agent's input box has other text in it, which your message would join. Send or clear that text first.");
  await call("terminal.keys", { terminal, keys: ["esc"], force: true });
  await waitForEmptyInput(call, terminal).catch((error) => {
    if (error.kind === "still_waiting") throw error;
    throw turnedDown(`your message was not sent. ${error.message}`);
  });
  const { said, ...sent } = await send(call, { terminal, text, ...to }, now).catch((error) => {
    if (error.kind === "blocked") throw turnedDown("your message was not sent. The agent is waiting for another answer.");
    if (UNANSWERED.has(error.kind)) throw turnedDown("no answer came back for your message, so it may have arrived. Check the screen before you send it again.");
    throw turnedDown(`your message was not sent. ${error.message}`);
  });
  return { ...sent, said: `The prompt was turned down. ${said}` };
}

// Up puts every queued message in the box, so nothing is cut there until it is known what came back. The others are sent again.
async function takeBack(call, { terminal, id }, now, { queue, isHeard }) {
  const before = await queue(terminal);
  if (!before) throw serverError("unread", "Your Mac could not read what waits for this agent. Try again.");
  const wanted = before.waiting.find((each) => each.id === id);
  if (!wanted) return { said: ALREADY_TAKEN, isBrief: true };
  if (!before.canTakeBack) throw serverError("picture", "A picture is queued too, and it would be lost.");
  const { state, lastTyped } = await agent(call, terminal);
  if (state === "blocked") throw serverError("blocked", "This agent is waiting for an answer. Answer it first.");
  notTyping(lastTyped, now);
  if ((await boxed(call, terminal)) !== "") throw serverError("input", "The agent's input box has other text in it, which your message would join. Send or clear that text first.");
  await call("terminal.keys", { terminal, keys: ["up"] }).catch((error) => {
    if (!UNANSWERED.has(error.kind)) throw error;
  });
  const box = await filledBox(call, terminal);
  const { messages, isSure } = await takenBackSince(before, () => queue(terminal));
  if (!isSure && box === "") throw serverError("input", "The agent did not give the message back.");
  const mayEmpty = isSure || (isHeard() && showsOnly(await boxed(call, terminal).catch(() => null), messages));
  const isEmptied = mayEmpty && (await emptyBox(call, terminal, { now, stuck: STILL_IN_BOX }).then(() => true, () => false));
  if (messages.length === 0) return { said: ALREADY_TAKEN, isBrief: true };
  const texts = messages.map(withoutPasteTags);
  const isForNobody = isEmptied && !isHeard();
  if (!isForNobody && (!isSure || !isEmptied)) return { text: texts.join("\n\n"), said: isEmptied ? MAY_HAVE_TAKEN : STILL_IN_BOX };
  const queueAgain = (text) => call("terminal.send", { terminal, text, queue: true });
  const place = isForNobody ? -1 : messages.indexOf(wanted.content);
  const unsent = [];
  for (const other of texts.filter((_, index) => index !== place)) await queueAgain(other).catch(() => unsent.push(other));
  const text = [...(place === -1 ? [] : [texts[place]]), ...unsent].join("\n\n");
  if (text && !isHeard()) await queueAgain(text);
  if (unsent.length) return { text, said: "Another queued message could not be queued again, so it is here too." };
  return text ? { text } : { said: ALREADY_TAKEN, isBrief: true };
}

// Claude Code writes to its transcript a moment after its screen. When that takes too long, all that waited may have come back.
async function takenBackSince(before, queue) {
  const last = before.takenBack.at(-1)?.timestamp ?? "";
  const mayComeBack = new Set(before.waiting.filter(comesBack).map(({ id }) => id));
  const until = Date.now() + BOX_MS;
  let now = before;
  for (;;) {
    now = (await queue().catch(() => null)) ?? now;
    const back = now.takenBack.filter(({ timestamp }) => timestamp > last);
    const isSure = !now.waiting.some(({ id }) => mayComeBack.has(id));
    if (isSure || Date.now() > until) return { isSure, messages: [...back, ...(isSure ? [] : now.waiting.filter(comesBack))].map(({ content }) => content).filter(Boolean) };
    await new Promise((resolve) => setTimeout(resolve, LOOK_AGAIN_MS));
  }
}

async function filledBox(call, terminal) {
  const until = Date.now() + BOX_MS;
  let text = null;
  while (!text && Date.now() < until) {
    await new Promise((resolve) => setTimeout(resolve, LOOK_AGAIN_MS));
    text = await boxed(call, terminal).catch(() => null);
  }
  return text;
}

async function emptyBox(call, terminal, { now, stuck }) {
  const until = Date.now() + BOX_MS;
  let before;
  while (Date.now() < until) {
    await new Promise((resolve) => setTimeout(resolve, LOOK_AGAIN_MS));
    const text = await boxed(call, terminal);
    if (text === "") return;
    if (text === null) continue;
    notTyping((await agent(call, terminal)).lastTyped, now);
    await call("terminal.keys", { terminal, keys: Array(text.split("\n").length * 2).fill(text === before ? CUTS.after : CUTS.before) });
    before = text;
  }
  throw serverError("input", stuck);
}

async function boxed(call, terminal) {
  return claudeInput((await readScreen(call, terminal)).text);
}

async function waitForEmptyInput(call, terminal) {
  const until = Date.now() + ESCAPE_MS;
  let blocked = true;
  let input = null;
  while (Date.now() < until) {
    await new Promise((resolve) => setTimeout(resolve, LOOK_AGAIN_MS));
    blocked = (await agent(call, terminal)).state === "blocked";
    input = blocked ? null : await boxed(call, terminal);
    if (input === "") return;
  }
  if (blocked) throw serverError("still_waiting", "Escape was pressed, but the agent is still waiting for an answer. Your message was not sent.");
  throw serverError("input", input ? "The agent's input box has other text in it." : "The agent's input box did not come back.");
}

function turnedDown(rest) {
  return serverError("turned_down", `The prompt was turned down, but ${rest}`);
}

async function send(call, { terminal, text, lastTyped, isClaude }, now) {
  await forgetClearedDraft(call, { terminal, lastTyped }, now);
  const isCommand = /^\/.*$/.test(text) && !isPicturePath(text);
  const setsAside = isClaude && !isCommand;
  const { queued } = await call("terminal.send", { terminal, text, queue: true, ...(setsAside && { set_aside: CLAUDE_STASH }) });
  if (queued !== true) return { queued: false, said: "Sent.", isBrief: true };
  const when = setsAside ? "nobody has typed at the Mac for a minute" : "the draft at the Mac is sent or cleared";
  return { queued: true, said: `Queued. It goes in once ${when}.` };
}

// zen-server counts keys and never reads the box, so a draft cleared with Escape at the Mac would still hold every message.
async function forgetClearedDraft(call, { terminal, lastTyped }, now) {
  if (now - lastTyped >= TYPING_MS && (await boxed(call, terminal)) === "") await call("terminal.keys", { terminal, keys: [CUTS.before] });
}

async function sendTyped(call, { terminal, typed }, now) {
  await stillTyped(call, { terminal, typed }, now);
  await call("terminal.keys", { terminal, keys: ["enter"] });
  const until = Date.now() + BOX_MS;
  while (Date.now() < until) {
    if ((await boxed(call, terminal)) !== typed) return { said: "Sent.", isBrief: true };
    await new Promise((resolve) => setTimeout(resolve, LOOK_AGAIN_MS));
  }
  throw serverError("input", "Enter was pressed, and the draft is still there.");
}

async function clearTyped(call, { terminal, typed }, now) {
  await stillTyped(call, { terminal, typed }, now);
  await emptyBox(call, terminal, { now, stuck: "Some of the draft is still there." });
  return { said: "Cleared.", isBrief: true };
}

async function stillTyped(call, { terminal, typed }, now) {
  const { state, lastTyped } = await agent(call, terminal);
  if (state === "blocked") throw serverError("blocked", "This agent is waiting for an answer. Answer it first.");
  notTyping(lastTyped, now);
  if (typeof typed !== "string" || !typed || typed !== (await boxed(call, terminal))) throw serverError("changed", "The draft at the Mac changed. Read it again first.");
}

function needText(text) {
  if (typeof text !== "string" || !text.trim()) throw serverError("invalid", "Write a message");
}

async function untouched(call, { terminal, mark, lastTyped }, now) {
  notTyping(lastTyped, now);
  return sameScreen(call, terminal, mark);
}

function notTyping(lastTyped, now) {
  if (now - lastTyped < TYPING_MS) throw serverError("typing", "Someone is typing there. Try again when they stop.");
}

// The stop key is Escape in most agents, and Escape answers a prompt.
async function stop(call, { terminal, mark }) {
  if (reportedState(await call("terminal.get", { terminal })) === "blocked") await sameScreen(call, terminal, mark);
  const { outcome } = await call("terminal.interrupt", { terminal });
  return { outcome, said: OUTCOMES[outcome] ?? OUTCOMES.unknown, isBrief: outcome === "stopped" };
}

async function end(call, { terminal }) {
  await call("terminal.kill", { terminal, by_user: true });
  return {};
}

async function agent(call, terminal) {
  const record = await call("terminal.get", { terminal });
  const state = reportedState(record);
  if (!state) throw serverError("not_agent", "Only an agent takes keys and messages from here");
  if (record.foreground?.password_input) throw serverError("password", "Enter passwords at the Mac");
  return { state, lastTyped: record.last_typed?.ms ?? 0, repliable: takesReply(record), isClaude: record.foreground?.name === "claude" || record.status?.app === "claude-code" };
}

async function sameScreen(call, terminal, mark) {
  const now = await readScreen(call, terminal);
  if (mark !== now.mark) throw serverError("changed", "The screen changed. Read it again before you answer.");
  return now.text;
}
