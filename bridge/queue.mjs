import { claudeIn, openTranscripts } from "./transcript.mjs";

const PASTE_TAGS = /<\/?pasted_content[^<>]*>\n?/g;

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
 * takes them all, and a picture does not survive it, so `canTakeBack` is false while one waits with a picture.
 */
export function queueIn(entries) {
  const waiting = [];
  const takenBack = [];
  for (const { type, operation, content = null, timestamp } of entries) {
    if (type !== "queue-operation") continue;
    if (operation === "enqueue") waiting.push({ id: `queued-${timestamp}`, content });
    if (operation === "dequeue") waiting.shift();
    if (operation === "remove" || operation === "popAll") waiting.splice(Math.max(0, waiting.findIndex((each) => each.content === content)), 1);
    if (operation === "popAll") takenBack.push({ content, timestamp });
  }
  return { waiting, takenBack, canTakeBack: waiting.every(({ content }) => content !== null && content.search(PICTURE_MARK) === -1) };
}

/** Whether a message that waits goes to the message box when the queue is taken back. A notice of background work stays queued. */
export function comesBack({ content }) {
  return !content?.startsWith("<task-notification>");
}

/** What was pasted, without the tags Claude Code puts around it. */
export function withoutPasteTags(text) {
  return text.replace(PASTE_TAGS, "");
}
