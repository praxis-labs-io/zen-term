// A message sent to Claude Code is in its box for a quarter of a second, and longer on a busy Mac.
const STILL_MS = 1_500;

/**
 * `draft(terminal, text)`: the `text` of an agent's message box once it has been the same for a moment, and null until then.
 * One that is being typed changes, and one that is being sent is soon gone.
 */
export function createMacDraft(now = Date.now) {
  const seen = new Map();
  return function draft(terminal, text) {
    if (!text) {
      seen.delete(terminal);
      return null;
    }
    if (seen.get(terminal)?.text !== text) seen.set(terminal, { text, since: now() });
    return now() - seen.get(terminal).since >= STILL_MS ? text : null;
  };
}
