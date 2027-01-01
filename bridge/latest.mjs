import { conversation } from "./conversation.mjs";
import { claudeIn, openTranscripts } from "./transcript.mjs";

const LOOK_MS = { here: 5_000, away: 15_000 };
// Claude Code writes its transcript a moment after it says that its turn is over.
const LATE_MS = 3_000;
const LOOK_AGAIN_MS = 300;
const LONGEST = 160;
const MOST_WORDS = 300;
const MARKDOWN = /\*\*|__|`|\[([^\]]*)\]\([^)]*\)/g;

/**
 * What each Claude Code last said or did. `lines` has it in a line by address. `look(agents)` reads it again for those of
 * the view's agents that may have done more, and calls `onChange` for each line that changed. `folder` is `~/.claude`.
 */
export function createLatest({ call, folder }, { onChange, now = Date.now }) {
  const transcripts = openTranscripts({ call, folder }, { read: (entries) => latestIn(conversation(entries)), isEnough: Boolean });
  const lines = new Map();
  const looks = new Map();

  function isDue({ address, machine, state, stateSince }) {
    const before = looks.get(address);
    const turn = `${state} ${stateSince}`;
    if (before?.turn !== turn) {
      looks.set(address, { turn, since: now(), at: now() });
      return true;
    }
    const mayHaveMore = state === "working" || before.at - before.since < LATE_MS;
    if (!mayHaveMore || now() - before.at < (machine ? LOOK_MS.away : LOOK_MS.here)) return false;
    before.at = now();
    return true;
  }

  async function read({ address }) {
    const line = await claudeIn(call, address).then(transcripts.end).catch(() => null);
    if (!line || line === lines.get(address) || !looks.has(address)) return;
    lines.set(address, line);
    onChange();
  }

  return {
    lines,
    async look(agents) {
      const here = new Set(agents.map(({ address }) => address));
      for (const address of looks.keys()) if (!here.has(address)) looks.delete(address) && lines.delete(address);
      await Promise.all(agents.filter((agent) => !agent.offline && isDue(agent)).map(read));
    },
  };
}

/**
 * `lastWords(address)`: what a Claude Code said as it ended its turn, or null for an agent that left no words. It waits a
 * moment for them.
 */
export function createLastWords({ call, folder }, { now = Date.now, pause = (ms) => new Promise((resolve) => setTimeout(resolve, ms)) } = {}) {
  const transcripts = openTranscripts({ call, folder }, { read: (entries) => ({ words: lastWordsIn(conversation(entries)) }), isEnough: () => true });
  return async function lastWords(address) {
    const until = now() + LATE_MS;
    const claude = await claudeIn(call, address).catch(() => null);
    while (claude) {
      const words = (await transcripts.end(claude).catch(() => null))?.words;
      if (words || now() >= until) return words ?? null;
      await pause(LOOK_AGAIN_MS);
    }
    return null;
  };
}

/** The first paragraph of what an agent said last, or null when the last thing in the conversation is no words of its own. */
export function lastWordsIn(items) {
  const { kind, blocks } = items.findLast(({ status }) => !status) ?? {};
  return kind === "said" ? cut(plain(blocks), MOST_WORDS) : null;
}

function plain(blocks) {
  return (blocks.find(({ kind }) => kind !== "code") ?? blocks[0]).text.replace(MARKDOWN, "$1").trim();
}

function cut(text, most) {
  return text.length > most ? `${text.slice(0, most)}…` : text;
}

/** The last thing in a conversation in one line, or null for an empty one. What waits in the queue has not happened yet. */
export function latestIn(items) {
  const { kind, text, blocks } = items.findLast(({ status }) => !status) ?? {};
  const words = kind === "said" ? plain(blocks) : text;
  const line = words?.trim().split("\n")[0];
  if (!line) return null;
  return cut(kind === "mine" ? `You: ${line}` : line, LONGEST);
}
