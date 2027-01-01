import { serverError } from "./server-link.mjs";
import { claudeIn, openTranscripts } from "./transcript.mjs";

const TYPES = new Set(["image/jpeg", "image/png", "image/gif", "image/webp"]);

/**
 * `picture({ terminal, id, index })`: one picture of a message in a conversation, as its `type` and `bytes`. It refuses one
 * the transcript does not have. `folder` is `~/.claude`.
 */
export function createSentPictures({ call, folder }) {
  const transcripts = openTranscripts({ call, folder }, {});
  return async function picture({ terminal, id, index }) {
    if (typeof id !== "string" || !Number.isSafeInteger(index)) throw serverError("invalid", "Name a picture");
    const source = imagesIn(await transcripts.entry(await claudeIn(call, terminal), id))[index]?.source;
    if (source?.type !== "base64" || !TYPES.has(source.media_type)) throw serverError("gone", "That picture is gone");
    return { type: source.media_type, bytes: Buffer.from(source.data, "base64") };
  };
}

function imagesIn(entry) {
  const content = entry?.message?.content ?? entry?.attachment?.prompt;
  return Array.isArray(content) ? content.filter((block) => block?.type === "image") : [];
}
