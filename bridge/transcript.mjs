import { open, readdir, readFile, stat } from "node:fs/promises";
import path from "node:path";
import { machineOf } from "./addresses.mjs";
import { createRemoteLook } from "./remote-transcript.mjs";

const SESSION_ID = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;
const FIRST_LOOK_BYTES = 512 * 1024;
const LONGEST_LOOK_BYTES = 8 * 1024 * 1024;

/**
 * The transcripts Claude Code writes, on this Mac under `folder`, which is `~/.claude`, and on other machines through
 * `call`. `end(claude)` answers what `read` makes of the last entries of one that `claudeIn` found, and of when its process
 * started, or null without any.
 * It looks further back until `isEnough` or 8 MB. `entry(claude, uuid)` looks as far for one entry, and answers null
 * without it.
 */
export function openTranscripts({ call, folder }, { read, isEnough }) {
  const here = createLocalLook(folder);
  const there = createRemoteLook(call);
  const ends = new Map();

  return {
    async end(claude) {
      if (!claude) return null;
      const key = `${claude.machine} ${claude.pid}`;
      const before = ends.get(key);
      const found = await readEnd(claude, { read, isEnough, known: before?.version });
      if (found?.isAway || found?.isKnown) return before?.end ?? null;
      if (found) ends.set(key, found);
      else ends.delete(key);
      return found?.end ?? null;
    },
    async entry(claude, uuid) {
      if (!claude) return null;
      const found = await readEnd(claude, { read: (entries) => entries.find((entry) => entry.uuid === uuid) ?? null, isEnough: Boolean });
      return found?.end ?? null;
    },
  };

  async function readEnd(claude, { read, isEnough, known }) {
    for (let length = FIRST_LOOK_BYTES; ; length *= 4) {
      const found = await (claude.machine ? there : here)(claude, length, known);
      if (!found?.bytes) return found;
      const end = read(entriesIn(found.bytes), found.startedAt);
      if (length >= found.size || length >= LONGEST_LOOK_BYTES || isEnough(end)) return { version: found.version, end };
    }
  }
}

function createLocalLook(folder) {
  const files = new Map();
  return async function look({ pid }, length, known) {
    const { session, startedAt } = (await sessionOf(folder, pid)) ?? {};
    const file = session ? await fileOf(session) : null;
    const { size, mtimeMs } = (file && (await stat(file).catch(() => null))) ?? {};
    if (size === undefined) return null;
    const version = `${file} ${size} ${mtimeMs}`;
    return version === known ? { isKnown: true } : { version, size, startedAt, bytes: await bytesFrom(file, Math.max(0, size - length), size) };
  };

  async function fileOf(session) {
    if (!files.has(session)) {
      const found = await find(path.join(folder, "projects"), `${session}.jsonl`);
      if (found) files.set(session, found);
    }
    return files.get(session) ?? null;
  }
}

async function find(projects, name) {
  const folders = await readdir(projects).catch(() => []);
  const files = folders.map((project) => path.join(projects, project, name));
  const found = await Promise.all(files.map((file) => stat(file).then(() => file, () => null)));
  return found.find(Boolean) ?? null;
}

async function bytesFrom(file, from, size) {
  const handle = await open(file);
  try {
    const bytes = Buffer.alloc(size - from);
    await handle.read(bytes, 0, bytes.length, from);
    return bytes;
  } finally {
    await handle.close();
  }
}

function entriesIn(bytes) {
  return bytes.toString("utf8").split("\n").map(parsedJSON).filter(Boolean);
}

// The look can begin inside the first line, and Claude Code may be writing the last.
function parsedJSON(line) {
  try {
    const entry = JSON.parse(line);
    return entry && typeof entry === "object" ? entry : null;
  } catch {
    return null;
  }
}

async function sessionOf(folder, pid) {
  const known = parsedJSON(await readFile(path.join(folder, "sessions", `${pid}.json`), "utf8").catch(() => ""));
  return known?.pid === pid && SESSION_ID.test(known.sessionId) ? { session: known.sessionId, startedAt: known.startedAt } : null;
}

/** The Claude Code in a terminal, as its `machine`, null for this Mac, and its `pid` there. Null for any other terminal. */
export async function claudeIn(call, terminal) {
  if (typeof terminal !== "string") return null;
  const { status, foreground } = await call("terminal.get", { terminal });
  const isClaude = status?.app === "claude-code" && Number.isSafeInteger(foreground?.pid);
  return isClaude ? { machine: machineOf(terminal), pid: foreground.pid } : null;
}
