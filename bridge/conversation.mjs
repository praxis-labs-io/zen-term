import { createHash } from "node:crypto";
import { markdownBlocks } from "./markdown.mjs";
import { NOT_ANSWERED, withoutAdvice } from "./prompt.mjs";
import { PICTURE_MARK, queueIn, withoutPasteTags } from "./queue.mjs";
import { claudeIn, openTranscripts } from "./transcript.mjs";

const MAX_ITEMS = 60;
const MAX_TEXT = 12_000;
const FROM_A_PANE = /^\s*<zen from="([^"]*)"/;
const IS_TAGGED = /^\s*<[a-z-]+[\s>]/;
const COMMAND = /<command-name>([^<]*)<\/command-name>[\s\S]*?(?:<command-args>([^<]*)<\/command-args>|$)/;
const INTERRUPTED = /^\[Request interrupted/;
const ENOUGH_MESSAGES = 20;
// What a line of steps says it did, in the order it says it: the verb, then the word for several and for one without a name.
const DONE = {
  edit: ["edited", "files", "a file"],
  command: ["ran", "commands", "a command"],
  read: ["read", "files", "a file"],
  search: ["ran", "searches", "a search"],
  web: ["read", "pages", "a page"],
  agent: ["started", "helpers", "a helper"],
  other: ["used", "tools", "a tool"],
};

/**
 * `messages(terminal)`: the conversation of a Claude Code, as `{ version, items, context }`, or null for any other
 * terminal. `folder` is `~/.claude`.
 */
export function createMessages({ call, folder }) {
  const transcripts = openTranscripts({ call, folder }, {
    read: (entries, startedAt) => ({ items: conversation(entries, startedAt), context: contextIn(entries) }),
    isEnough: ({ items }) => items.filter(({ kind }) => kind === "said" || kind === "mine").length >= ENOUGH_MESSAGES,
  });
  return async function messages(terminal) {
    const end = await transcripts.end(await claudeIn(call, terminal));
    if (!end?.items.length) return null;
    return { version: createHash("sha256").update(JSON.stringify(end)).digest("hex").slice(0, 16), ...end };
  };
}

/**
 * What a phone shows of a Claude Code transcript: its last items, oldest first. `kind` is `mine` for what the person
 * wrote, `said` for the agent's words in `blocks`, `did` for steps it took in a row, and `note` for anything else worth a
 * line. Steps have an `icon`, and the `answers` the person gave. A `mine` the agent has not taken yet has a `status` that
 * says so and may have `canTakeBack`. Only what was queued since `startedAt` waits. `pictures` says what came with it, and `pictureCount` how many can be fetched.
 */
export function conversation(entries, startedAt) {
  const results = new Map(entries.flatMap(resultsIn));
  const items = onOneBranch(entries).flatMap((entry) => itemsIn(entry, results));
  const shown = [...withStepsCounted(items, results), ...stillQueued(entries, startedAt)];
  return shown.slice(-MAX_ITEMS).map(({ call, said, ...item }) => item);
}

/** How much of its context the agent filled with its last answer, in words, or null before the first one. */
export function contextIn(entries) {
  const { usage } = entries.findLast(({ type, isSidechain, message }) => type === "assistant" && !isSidechain && message?.usage)?.message ?? {};
  const tokens = usage && ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens", "output_tokens"].reduce((sum, name) => sum + (usage[name] ?? 0), 0);
  if (!tokens) return null;
  return `${tokens < 999_500 ? `${Math.max(1, Math.round(tokens / 1000))}K` : `${(tokens / 1_000_000).toFixed(1)}M`} context`;
}

// Going back to an earlier prompt starts a branch there, and the file keeps what it left behind.
function onOneBranch(entries) {
  const kept = [];
  const places = new Map();
  for (const entry of entries) {
    if (!entry.uuid || entry.isSidechain) continue;
    const parent = places.get(entry.parentUuid);
    if (isPrompt(entry) && parent !== undefined) kept.length = parent + 1;
    places.set(entry.uuid, kept.length);
    kept.push(entry);
  }
  return kept;
}

function isPrompt(entry) {
  return entry.type === "user" && entry.origin?.kind === "human";
}

function itemsIn(entry, results) {
  if (entry.isCompactSummary) return [note(entry, "Earlier messages were summarized")];
  if (entry.type === "attachment") return queued(entry);
  if (entry.type !== "user" && entry.type !== "assistant") return [];
  const blocks = blocksOf(entry.message?.content);
  if (entry.type === "user") return written(entry, blocks, entry.origin);
  return blocks.flatMap((block, index) => {
    const id = `${entry.uuid}-${index}`;
    if (block.type === "tool_use") return [{ id, kind: "did", call: block.id, ...step(block, results.get(block.id)) }];
    const text = (block.type === "text" ? block.text : isUpdate(entry, block) ? block.thinking : "").trim();
    if (!text) return [];
    return [entry.isApiErrorMessage ? note(entry, cut(text)) : { id, kind: "said", blocks: markdownBlocks(cut(text)) }];
  });
}

// Claude Code shows these between steps as it shows text. Any other thinking it keeps to itself.
function isUpdate({ thinkingDisplay }, { type, thinking }) {
  return type === "thinking" && thinkingDisplay === "updates" && typeof thinking === "string";
}

function stillQueued(entries, startedAt) {
  const { waiting, canTakeBack } = queueIn(entries, startedAt);
  return waiting
    .filter(({ content }) => typeof content === "string" && content.trim() && !IS_TAGGED.test(content))
    .map(({ id, content }) => ({ ...mine(id, content), status: "Queued", canTakeBack }));
}

/** What someone wrote while the agent was working. */
function queued(entry) {
  const { type, prompt, origin } = entry.attachment ?? {};
  return type === "queued_command" ? written(entry, blocksOf(prompt), origin) : [];
}

function written(entry, blocks, origin) {
  const text = blocks.map(({ type, text }) => (type === "text" ? text : "")).filter(Boolean).join("\n").trim();
  const images = blocks.filter(({ type }) => type === "image").length;
  if (INTERRUPTED.test(text)) return [note(entry, "Interrupted")];
  if ((!text && !images) || origin?.kind !== "human") return [];
  const sender = FROM_A_PANE.exec(text)?.[1];
  if (sender !== undefined) return [note(entry, `Message from ${sender || "another pane"}`)];
  const command = COMMAND.exec(text);
  return [mine(entry.uuid, command ? [command[1], command[2]].filter(Boolean).join(" ") : text, images)];
}

function mine(id, written, images = 0) {
  const text = withoutPasteTags(written).replace(PICTURE_MARK, "").trim();
  const pictures = Math.max(images, written.match(PICTURE_MARK)?.length ?? 0);
  return {
    id,
    kind: "mine",
    text: cut(text),
    ...(pictures > 0 && { pictures: pictures === 1 ? "Picture" : `${pictures} pictures` }),
    ...(images > 0 && { pictureCount: images }),
  };
}

/** A step: its `icon`, and the file it touched or the tool it used as `name`. `said` is the agent's own words for it. */
function step({ name, input = {} }, result) {
  const file = fileName(input.file_path ?? input.notebook_path);
  switch (name) {
    case "Bash": return { icon: "command", said: input.description };
    case "Edit":
    case "MultiEdit":
    case "Write":
    case "NotebookEdit": return { icon: "edit", name: file, ...linesChanged(input, result) };
    case "Read": return { icon: "read", name: file };
    case "Grep":
    case "Glob":
    case "WebSearch": return { icon: "search" };
    case "WebFetch": return { icon: "web" };
    case "Agent":
    case "Task": return { icon: "agent", said: input.description };
    case "AskUserQuestion": return { icon: "question", said: asked(input), ...answersTo(input, result) };
    case "Skill": return { icon: "other", name: input.skill && `the ${input.skill} skill` };
    default: return { icon: "other", name: name.startsWith("mcp__") ? name.split("__").at(-1).replaceAll("_", " ") : name };
  }
}

function asked({ questions }) {
  return questions?.length > 1 ? `Asked ${questions.length} questions` : "Asked a question";
}

function answersTo({ questions }, result) {
  const given = result?.toolUseResult?.answers;
  if (!given || !Array.isArray(questions)) return {};
  return {
    answers: questions.map(({ question, header }) => ({ question: header || question, answer: withoutAdvice(given[question]) || NOT_ANSWERED })),
  };
}

function linesChanged({ content }, result) {
  const patch = result?.toolUseResult?.structuredPatch ?? [];
  const lines = patch.flatMap((hunk) => hunk.lines ?? []);
  if (lines.length === 0) return result && typeof content === "string" ? { added: content.trimEnd().split("\n").length, removed: 0 } : {};
  return { added: lines.filter((line) => line.startsWith("+")).length, removed: lines.filter((line) => line.startsWith("-")).length };
}

function resultsIn(entry) {
  if (entry.type !== "user") return [];
  return blocksOf(entry.message?.content)
    .filter(({ type }) => type === "tool_result")
    .map((block) => [block.tool_use_id, { block, toolUseResult: entry.toolUseResult }]);
}

/** Steps in a row are one line that counts them. One that is not over shows the agent's own words for it, or nothing. */
function withStepsCounted(items, results) {
  const shown = [];
  let run = [];
  const close = (isLast = false) => {
    const isOver = ({ call }) => !isLast || results.has(call);
    const over = run.filter(isOver);
    if (over.length) shown.push({ id: over[0].id, kind: "did", icon: first(over), text: counted(over) });
    const now = run.findLast((each) => !isOver(each) && each.said);
    if (now) shown.push({ id: now.id, kind: "did", icon: now.icon, text: firstLine(now.said) });
    run = [];
  };
  for (const item of items) {
    if (item.kind === "did" && item.icon !== "question") run.push(item);
    else {
      close();
      shown.push(item.kind === "did" ? { ...item, text: item.said } : item);
    }
  }
  close(true);
  return shown;
}

function first(steps) {
  return Object.keys(DONE).find((icon) => steps.some((each) => each.icon === icon));
}

function counted(steps) {
  const phrases = Object.entries(DONE).flatMap(([icon, [verb, many, one]]) => {
    const those = steps.filter((each) => each.icon === icon);
    if (!those.length) return [];
    const things = new Set(those.map((each) => each.name || each));
    const [only] = things;
    return `${verb} ${things.size > 1 ? `${things.size} ${many}` : typeof only === "string" ? only : one}${lineCount(those)}`;
  });
  const text = phrases.join(", ");
  return text[0].toUpperCase() + text.slice(1);
}

function lineCount(steps) {
  const total = (key) => steps.reduce((sum, each) => sum + (each[key] ?? 0), 0);
  const [added, removed] = [total("added"), total("removed")];
  return `${added ? ` +${added}` : ""}${removed ? ` −${removed}` : ""}`;
}

function note(entry, text) {
  return { id: `${entry.uuid}-note`, kind: "note", text };
}

function blocksOf(content) {
  if (typeof content === "string") return [{ type: "text", text: content }];
  return Array.isArray(content) ? content.filter((block) => block && typeof block === "object") : [];
}

function fileName(file) {
  return String(file ?? "").split("/").at(-1);
}

function firstLine(text) {
  return cut(String(text ?? "").trim().split("\n")[0], 200);
}

function cut(text, most = MAX_TEXT) {
  return text.length > most ? `${text.slice(0, most)}…` : text;
}
