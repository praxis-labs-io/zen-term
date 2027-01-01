import { claudeIn, openTranscripts } from "./transcript.mjs";

const PASTE_TAGS = /<\/?pasted_content[^<>]*>\n?/g;
const PASTE = /<pasted_content[^<>]*>\n?([^]*?)\n?<\/pasted_content[^<>]*>/g;
const PASTE_IN_BOX = /\[Pastedtext#\d+(?:\+(\d+)lines?)?\]/g;
const STAYS_QUEUED = new Set(["task-notification", "agent-message", "cross-session-message"]);

/** What Claude Code puts in a message for each picture in it, whether it was pasted or sent as a path. */
export const PICTURE_MARK = /\[Image #\d+\] ?/g;

/**
 * `queue(terminal)`: what waits for a Claude Code, as `queueIn` has it, or null for any other terminal and for a transcript
 * that cannot be read. `folder` is `~/.claude`. It looks back as far as it can, since nothing later says that a message waits.
 */
export function createQueue({ call, folder }) {
  const transcripts = openTranscripts({ call, folder }, { read: queueIn, isEnough: () => false });
  return async (terminal) => transcripts.end(await claudeIn(call, terminal));
}

/**
 * The messages a transcript has still `waiting`, oldest first, and those `takenBack` to the message box. Taking one back
 * takes them all, and a picture does not survive it, so `canTakeBack` is false while one waits with a picture. What an
 * earlier process left in its queue ended with it, so nothing from before `startedAt` counts.
 */
export function queueIn(entries, startedAt = 0) {
  const waiting = [];
  const takenBack = [];
  for (const { type, operation, content = null, timestamp } of entries) {
    if (type !== "queue-operation" || Date.parse(timestamp) < startedAt) continue;
    if (operation === "enqueue") waiting.push({ id: `queued-${timestamp}`, content });
    if (operation === "dequeue") waiting.shift();
    if (operation === "remove" || operation === "popAll") letGo(waiting, content);
    if (operation === "popAll") takenBack.push({ content, timestamp });
  }
  return { waiting, takenBack, canTakeBack: waiting.every(({ content }) => content !== null && content.search(PICTURE_MARK) === -1) };
}

// Claude Code can reword a tagged message before it takes it. Other words that match nothing were queued before the entries began.
function letGo(waiting, content) {
  const tag = tagOf(content);
  const rules = [(each) => each === content, (each) => tag && tagOf(each) === tag, (each) => each === null, () => content === null];
  const place = rules.map((isIt) => waiting.findIndex((each) => isIt(each.content))).find((at) => at !== -1);
  if (place !== undefined) waiting.splice(place, 1);
}

function tagOf(content) {
  return /^\s*<([a-z-]+)[\s>]/.exec(content ?? "")?.[1];
}

/** Whether a message that waits goes to the message box when the queue is taken back. What another agent or background work sent stays queued. */
export function comesBack({ content }) {
  return !STAYS_QUEUED.has(tagOf(content));
}

/** Whether the message box shows these messages and nothing after them. It can have scrolled past the first, and it shows a paste as a count of its lines. */
export function showsOnly(box, messages) {
  const bare = (text) => text.replace(/\s+/g, "");
  const paste = (lines) => `[paste:${lines}]`;
  const known = messages.join("\n").replace(PASTE, (_, pasted) => paste(pasted.split("\n").length - 1));
  return box !== null && bare(known).endsWith(bare(box).replace(PASTE_IN_BOX, (_, lines = 0) => paste(lines)));
}

/** What was pasted, without the tags Claude Code puts around it. */
export function withoutPasteTags(text) {
  return text.replace(PASTE_TAGS, "");
}
