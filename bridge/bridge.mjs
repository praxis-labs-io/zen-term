import http from "node:http";
import { gzipSync } from "node:zlib";
import { isFromTailnet, proof, refusal } from "./access.mjs";
import { act, ACTION_NAMES } from "./actions.mjs";
import { createMacDraft } from "./mac-draft.mjs";
import { MAX_PICTURE_BYTES } from "./pictures.mjs";
import { promptOn } from "./prompt.mjs";
import { screenLines } from "./screen-text.mjs";
import { claudeInput, inputBox, readScreen } from "./screen.mjs";
import { serverError } from "./server-link.mjs";

const MAX_BODY_BYTES = 64 * 1024;
const PUBLISH_MS = 150;
const BEAT_MS = 15_000;
const HEADERS = { "cache-control": "no-store", "x-content-type-options": "nosniff" };

const TURN_ACTIONS = new Set(["message", "reply", "key", "send_typed"]);

/**
 * The bridge's HTTP side: `server` to listen with, `publish` to send every open app the list as it is now, and `isWatched`
 * for whether one is open. `README.md` has the routes. `alerts` is null when they are off, and `opened(terminal)` runs
 * while a phone shows one.
 */
export function createBridge({
  access, home, call, pictures, theme, usage, alerts = null, messages = async () => null, sentPicture = async () => null,
  queue = async () => null, grid = async () => null, fit = async () => false, opened = async () => {}, now = Date.now,
}) {
  const viewers = new Set();
  const draft = createMacDraft(now);
  let publishing = null;
  const from = ({ headers }) => (isFromTailnet(headers, access.tailnet) ? "phone" : "mac");

  const routes = {
    "GET /theme.json": (_, response) => answer(response, 200, theme.colors()),
    "GET /api/home": (request, response) => {
      response.writeHead(200, { "content-type": "application/x-ndjson; charset=utf-8" });
      const viewer = follower(response, home);
      viewers.add(viewer);
      const beat = setInterval(viewer.beat, BEAT_MS);
      const left = usage.opened(from(request));
      response.once("close", () => {
        left();
        clearInterval(beat);
        viewers.delete(viewer);
      });
    },
    "POST /api/read": async (request, response) => {
      const { terminal, seen, fit: size = null } = await readBody(request);
      const isFitted = await fit(terminal, size);
      const [{ text, mark, suggestion }, conversation, drawn] = await Promise.all([
        readScreen(call, terminal),
        typeof seen === "string" ? newSince(seen, messages(terminal)) : null,
        grid(terminal).catch(() => null),
      ]);
      if (!response.destroyed) opened(terminal).catch((error) => console.error(`Seen: ${error.message}`));
      const { above = text, ...prompt } = promptOn(text) ?? {};
      answerSmall(request, response, {
        mark,
        suggestion,
        lines: drawn ? [] : screenLines(above),
        grid: drawn,
        isFitted,
        prompt: prompt.choices ? prompt : null,
        typed: draft(terminal, claudeInput(text)),
        conversation,
        needsTerminal: !conversation || !(inputBox(text) || prompt.isWhole),
      });
    },
    "POST /api/pictures": async (request, response) => {
      answer(response, 200, { name: await pictures.keep(await readBytes(request, MAX_PICTURE_BYTES)) });
    },
    "POST /api/picture": async (request, response) => {
      const { type, bytes } = await sentPicture(await readBody(request));
      response.writeHead(200, { "content-type": type });
      response.end(bytes);
    },
    "POST /api/act": async (request, response) => {
      const body = await readBody(request);
      const began = now();
      const log = (result) => usage.acted(from(request), ACTION_NAMES.has(body.action) ? body.action : "unknown", result, now() - began);
      const run = async () => act(call, pictures.inText(body), { queue, isHeard: () => !response.destroyed });
      const done = await run().catch((error) => {
        log(error.kind ?? "failed");
        throw error;
      });
      log("ok");
      if (from(request) === "phone" && TURN_ACTIONS.has(body.action)) alerts?.followTurn(body.terminal);
      answer(response, 200, done);
    },
    "GET /api/alerts": (_, response) => answer(response, 200, { app: alerts !== null }),
    "POST /api/alerts": async (request, response) => {
      const phone = await readBody(request);
      if (!alerts) throw serverError("off", "Alerts are off on this Mac");
      await alerts.allow(phone);
      answer(response, 200, {});
    },
    "DELETE /api/alerts": async (request, response) => {
      await alerts?.end(await readBody(request));
      answer(response, 200, {});
    },
  };

  const serve = async (request, response) => {
    for (const [name, value] of Object.entries({ ...HEADERS, ...proof(request.headers, access) })) response.setHeader(name, value);
    const refused = refusal(request.headers, access);
    if (refused) return answer(response, refused, { message: "Not allowed" });
    const [, route] = Object.entries(routes).find(([name]) => name === `${request.method} ${request.url}`) ?? [];
    return route ? route(request, response) : answer(response, 404, { message: "Not found" });
  };

  return {
    server: http.createServer((request, response) => {
      serve(request, response).catch((error) => {
        if (response.headersSent) return response.destroy();
        if (!error.kind) console.error(error);
        answer(response, statusOf(error), { kind: error.kind ?? "bridge", message: error.message });
      });
    }),
    publish() {
      publishing ??= setTimeout(() => {
        publishing = null;
        for (const viewer of viewers) viewer.send();
      }, PUBLISH_MS);
    },
    isWatched: () => viewers.size > 0,
  };
}

function follower(response, view) {
  let sent = null;
  const send = () => {
    if (response.writableNeedDrain) return;
    const line = JSON.stringify(view());
    if (line === sent) return;
    sent = line;
    response.write(`${line}\n`);
  };
  response.on("drain", send);
  send();
  return { send, beat: () => response.writableNeedDrain || response.write("\n") };
}

function statusOf({ kind }) {
  if (!kind) return 500;
  return kind === "invalid" ? 400 : 409;
}

function answer(response, status, body) {
  response.writeHead(status, { "content-type": "application/json; charset=utf-8" });
  response.end(JSON.stringify(body));
}

// A full screen is long and repeats itself.
function answerSmall({ headers }, response, body) {
  if (!/\bgzip\b/.test(headers["accept-encoding"] ?? "")) return answer(response, 200, body);
  response.writeHead(200, { "content-type": "application/json; charset=utf-8", "content-encoding": "gzip" });
  response.end(gzipSync(JSON.stringify(body)));
}

async function readBytes(request, most) {
  let size = 0;
  const chunks = [];
  for await (const chunk of request) {
    size += chunk.length;
    if (size > most) throw serverError("invalid", "That request is too long");
    chunks.push(chunk);
  }
  return Buffer.concat(chunks);
}

async function readBody(request) {
  const bytes = await readBytes(request, MAX_BODY_BYTES);
  let body = null;
  try {
    body = JSON.parse(bytes.toString("utf8"));
  } catch {}
  if (body === null || typeof body !== "object") throw serverError("invalid", "Unreadable request");
  return body;
}

// The phone keeps the items it has `seen`, so the same version of them comes without.
async function newSince(seen, reading) {
  const talk = await reading.catch(() => null);
  return talk?.version === seen ? { version: seen } : talk;
}
