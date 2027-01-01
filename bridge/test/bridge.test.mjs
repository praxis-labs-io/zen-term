import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import http from "node:http";
import { after, before, test } from "node:test";
import { gunzipSync } from "node:zlib";
import { createBridge } from "../bridge.mjs";

const access = { token: "secret", hosts: new Set(), tailnet: { host: "mac.example.ts.net", login: "me@example.com" } };
const used = [];
let left = () => {};
const calls = [];
let shown = { rows: [] };
const allowed = [];
const ended = [];
const turns = [];
const alerts = { allow: async (phone) => void allowed.push(phone), end: async (phone) => void ended.push(phone), followTurn: (terminal) => turns.push(terminal) };
let onScreen = "$ ls";
let record = {};
const opened = [];
let clock = 0;
const kept = [];
const pictures = {
  keep: async (bytes) => `picture-${kept.push(bytes.length)}`,
  inText: ({ pictures: names = [], ...request }) => ({ ...request, text: [request.text, ...names].join("+") }),
};
let talk = async () => null;
const sentPicture = async ({ id }) => ({ type: "image/png", bytes: Buffer.from(`png of ${id}`) });
const bridge = createBridge({
  now: () => (clock += 5),
  access,
  pictures,
  sentPicture,
  home: () => shown,
  usage: { opened: (from) => (used.push(from), () => left(from)), acted: (...sent) => used.push(sent) },
  alerts,
  messages: (terminal) => talk(terminal),
  opened: async (terminal) => void opened.push(terminal),
  grid: async (terminal) => (terminal === "t7" ? { columns: 2, rows: [] } : null),
  theme: { colors: () => ({ dark: true, colors: { ink: "#ffffff" } }) },
  call: async (method, params) => {
    calls.push({ method, params });
    return method === "terminal.get" ? record : { text: onScreen, complete: true };
  },
});

before(async () => {
  await new Promise((resolve) => bridge.server.listen(0, "127.0.0.1", resolve));
  access.hosts.add(`127.0.0.1:${bridge.server.address().port}`);
});
after(() => bridge.server.close());

function send(method, path, { headers = {}, body } = {}) {
  return new Promise((resolve, reject) => {
    const request = http.request({
      host: "127.0.0.1", port: bridge.server.address().port, method, path,
      headers: { authorization: "Bearer secret", ...headers },
    }, resolve);
    request.once("error", reject);
    request.end(body);
  });
}

async function text(response) {
  let text = "";
  for await (const chunk of response) text += chunk;
  return text;
}

const json = async (response) => JSON.parse(await text(response));

test("a request with a wrong token, host or origin reaches no terminal", async () => {
  const read = (headers) => send("POST", "/api/read", { headers, body: `{"terminal":"t1"}` });
  assert.equal((await read({ authorization: "Bearer wrong!" })).statusCode, 401);
  assert.equal((await read({ host: "evil.example" })).statusCode, 421);
  assert.equal((await read({ origin: "https://evil.example" })).statusCode, 403);
  assert.deepEqual(calls, []);
});

test("the theme's colors come as JSON, with the token alone", async () => {
  assert.deepEqual(await json(await send("GET", "/theme.json")), { dark: true, colors: { ink: "#ffffff" } });
  assert.equal((await send("GET", "/theme.json", { headers: { authorization: "" } })).statusCode, 401);
});

test("nothing but the routes is answered, and no path is read from the disk", async () => {
  for (const path of ["/", "/bridge.mjs", "/../bridge.mjs", "/%2e%2e/bridge.mjs", "/icons/claude.svg", "/api/view", "//x/api/home", "/api/home/", "//", "*"]) {
    assert.equal((await send("GET", path)).statusCode, 404, path);
    assert.equal((await send("GET", path, { headers: { authorization: "" } })).statusCode, 401, path);
  }
  assert.equal((await send("POST", "/api/exec", { body: "{}" })).statusCode, 404);
});

test("a read asks for the screen alone, whatever else it is told", async () => {
  const { lines } = await json(await send("POST", "/api/read", { body: `{"terminal":"t1","history":true}` }));
  assert.deepEqual(lines.map(({ text }) => text), ["$ ls"]);
  assert.deepEqual(calls.map(({ params }) => params), [{ terminal: "t1", lines: 0 }]);
});

test("a read says what a prompt asks", async () => {
  onScreen = `⏺ Bash(ls)\n${"─".repeat(20)}\n Bash command\n Allow?\n ❯ 1. Yes\n   2. No\n\n esc to cancel`;
  const read = async () => (await json(await send("POST", "/api/read", { body: `{"terminal":"t1"}` }))).prompt;
  assert.deepEqual((await read()).choices.map(({ label }) => label), ["Yes", "No"]);
  const { lines, prompt } = await json(await send("POST", "/api/read", { body: `{"terminal":"t1"}` }));
  assert.deepEqual([lines.map(({ text }) => text), prompt.above], [["⏺\uFE0E Bash(ls)"], undefined]);
  onScreen = "$ ls";
  assert.equal(await read(), null);
});

test("a read brings an agent's messages once for each version", async () => {
  const read = async (seen = "") => (await json(await send("POST", "/api/read", { body: JSON.stringify({ terminal: "t1", seen }) }))).conversation;
  assert.equal(await read(), null);
  talk = async (terminal) => ({ version: "v2", items: [{ text: `from ${terminal}` }] });
  for (const seen of ["", "v1"]) assert.deepEqual(await read(seen), { version: "v2", items: [{ text: "from t1" }] });
  assert.deepEqual(await read("v2"), { version: "v2" });
  assert.equal(await read(null), null);
  talk = async () => { throw new Error("unreadable"); };
  assert.equal(await read(), null);
  talk = async () => null;
});

test("an agent needs its terminal shown while its screen asks for something its messages leave out", async () => {
  const needs = async () => (await json(await send("POST", "/api/read", { body: `{"terminal":"t1","seen":"v2"}` }))).needsTerminal;
  const edge = "─".repeat(20);
  const prompt = " Allow?\n ❯ 1. Yes\n   2. No\n\n esc to cancel";
  onScreen = `Done.\n${edge}\n❯ \n${edge}\n  auto mode on`;
  assert.equal(await needs(), true);
  talk = async () => ({ version: "v2", items: [] });
  assert.equal(await needs(), false);
  onScreen = `Done.\n${edge}\n Bash command\n${prompt}`;
  assert.equal(await needs(), false);
  onScreen = prompt;
  assert.equal(await needs(), true);
  onScreen = "Pick a model\n  Opus\n  Haiku";
  assert.equal(await needs(), true);
  onScreen = "$ ls";
  talk = async () => null;
});

test("an unreadable request is refused", async () => {
  for (const body of ["", "null", "{", `{"terminal":""}`]) {
    assert.equal((await send("POST", "/api/read", { body })).statusCode, 400);
  }
});

test("an open app gets the list, then each change once", { timeout: 2_000 }, async (t) => {
  t.mock.timers.enable({ apis: ["setTimeout"] });
  const publish = () => {
    bridge.publish();
    t.mock.timers.tick(1_000);
  };
  const response = await send("GET", "/api/home");
  const lines = response.setEncoding("utf8")[Symbol.asyncIterator]();
  assert.deepEqual(JSON.parse((await lines.next()).value), { rows: [] });
  publish();
  shown = { rows: ["t1"] };
  publish();
  assert.deepEqual(JSON.parse((await lines.next()).value), { rows: ["t1"] });
  response.destroy();
});

test("an agent whose screen was read has been opened", async () => {
  opened.length = 0;
  await send("POST", "/api/read", { body: `{"terminal":"t7"}` });
  await send("POST", "/api/act", { body: `{"action":"end","terminal":"t1"}` });
  assert.deepEqual(opened, ["t7"]);
});

test("an agent whose screen did not reach the phone has not been opened", { timeout: 2_000 }, async () => {
  opened.length = 0;
  let asked;
  const isAsked = new Promise((resolve) => { asked = resolve; });
  let heard;
  bridge.server.once("request", (_, response) => { heard = response; });
  let finish;
  talk = () => new Promise((resolve) => { finish = resolve; asked(); });
  const request = http.request({ host: "127.0.0.1", port: bridge.server.address().port, method: "POST", path: "/api/read", headers: { authorization: "Bearer secret" } });
  request.on("error", () => {});
  request.end(`{"terminal":"t7","seen":""}`);
  await isAsked;
  const isGone = new Promise((resolve) => heard.once("close", resolve));
  request.destroy();
  await isGone;
  finish(null);
  await new Promise((resolve) => setImmediate(resolve));
  assert.deepEqual(opened, []);
  talk = async () => null;
});

test("the usage log hears where the app was opened and how each action ended", { timeout: 2_000 }, async () => {
  used.length = 0;
  const phone = { host: "mac.example.ts.net", "x-forwarded-for": "100.64.0.1", "tailscale-user-login": "me@example.com" };
  const open = await send("GET", "/api/home", { headers: phone });
  const gone = new Promise((resolve) => { left = resolve; });
  open.destroy();
  assert.equal(await gone, "phone");
  const refused = await send("POST", "/api/act", { headers: phone, body: `{"action":"rm -rf /","terminal":"t1"}` });
  assert.equal(refused.statusCode, 400);
  await send("POST", "/api/act", { body: `{"action":"end","terminal":"t1"}` });
  assert.deepEqual(used, ["phone", ["phone", "unknown", "invalid", 5], ["mac", "end", "ok", 5]]);
});

test("a picture is taken with the token, up to its size, and goes in with a message", async () => {
  assert.equal((await send("POST", "/api/pictures", { headers: { authorization: "Bearer no" }, body: "a" })).statusCode, 401);
  assert.equal((await send("POST", "/api/pictures", { body: "a".repeat(8 * 1024 * 1024 + 1) })).statusCode, 400);
  assert.deepEqual(kept, []);
  assert.deepEqual(await json(await send("POST", "/api/pictures", { body: "a".repeat(100_000) })), { name: "picture-1" });
  assert.deepEqual(kept, [100_000]);
});

test("a phone hears whether it can get alerts, allows them and ends them, with the token", async () => {
  assert.deepEqual(await json(await send("GET", "/api/alerts")), { app: true });
  assert.equal((await send("POST", "/api/alerts", { body: `{"device":"d"}` })).statusCode, 200);
  assert.deepEqual(allowed, [{ device: "d" }]);
  assert.equal((await send("DELETE", "/api/alerts", { headers: { "content-length": "14" }, body: `{"device":"d"}` })).statusCode, 200);
  assert.deepEqual(ended, [{ device: "d" }]);
  for (const method of ["GET", "POST", "DELETE"]) assert.equal((await send(method, "/api/alerts", { headers: { authorization: "" }, body: "{}" })).statusCode, 401, method);
});

test("a picture of a message comes as the picture itself, and only with the token", async () => {
  const body = JSON.stringify({ terminal: "t7", id: "m", index: 0 });
  const response = await send("POST", "/api/picture", { body });
  assert.deepEqual([response.statusCode, response.headers["content-type"]], [200, "image/png"]);
  assert.equal(response.body ?? (await text(response)), "png of m");
  assert.equal((await send("POST", "/api/picture", { headers: { authorization: "Bearer no" }, body })).statusCode, 401);
});

test("a full-screen program comes as a grid in place of lines, compressed for a phone that takes it", async () => {
  const read = async (terminal, headers) => {
    const response = await send("POST", "/api/read", { headers: { "content-type": "application/json", ...headers }, body: JSON.stringify({ terminal }) });
    return { encoding: response.headers["content-encoding"], bytes: Buffer.concat(await response.toArray()) };
  };
  const [plain, other, small] = await Promise.all([read("t7"), read("t8"), read("t7", { "accept-encoding": "gzip, deflate" })]);
  const [{ grid, lines }, { grid: none, lines: shown }] = [plain, other].map(({ bytes }) => JSON.parse(bytes));
  assert.deepEqual([grid, lines, none, shown.length > 0], [{ columns: 2, rows: [] }, [], null, true]);
  assert.equal(small.encoding, "gzip");
  assert.deepEqual(gunzipSync(small.bytes), plain.bytes);
});

test("what a phone sends to an agent is a turn to follow, and an app on the Mac or another action is not", async () => {
  const phone = { host: "mac.example.ts.net", "x-forwarded-for": "100.64.0.1", "tailscale-user-login": "me@example.com" };
  const acted = (action, more, headers) => send("POST", "/api/act", { headers, body: JSON.stringify({ action, terminal: "t7", ...more }) });
  record = { status: { state: "idle" } };
  assert.equal((await acted("message", { text: "Go on" }, phone)).statusCode, 200);
  assert.deepEqual(turns, ["t7"]);
  await acted("message", { text: "Go on" });
  await acted("end", {}, phone);
  await acted("message", { text: "" }, phone);
  assert.deepEqual(turns, ["t7"]);
});

test("every route shows that it is the bridge, whether it lets the request in or not", async () => {
  const challenge = Buffer.alloc(32, 7).toString("base64");
  const readme = await readFile(new URL("../README.md", import.meta.url), "utf8");
  const routes = [...readme.matchAll(/^\| `([A-Z]+) (\/\S+)` \|/gm)].map(([, ...route]) => route);
  assert.equal(routes.length, 9);
  const proofs = [];
  for (const [method, path] of [...routes, ["GET", "/nowhere"]]) {
    const body = method === "GET" ? "" : "{}";
    for (const authorization of ["Bearer secret", "", "Bearer wrong!"]) {
      const response = await send(method, path, { headers: { authorization, "zenterm-challenge": challenge, "content-length": body.length }, body });
      response.destroy();
      if (authorization !== "Bearer secret") assert.equal(response.statusCode, 401, path);
      proofs.push(response.headers["zenterm-proof"]);
    }
  }
  assert.match(proofs[0], /^[A-Za-z0-9+/]{43}=$/);
  assert.deepEqual(new Set(proofs).size, 1);
  assert.equal((await send("GET", "/theme.json")).headers["zenterm-proof"], undefined);
});

test("neither the token, a pass nor a challenge is logged", async (t) => {
  const challenge = Buffer.alloc(32, 7).toString("base64");
  const logged = [];
  for (const way of ["log", "error", "warn"]) t.mock.method(console, way, (...words) => logged.push(...words));
  const before = used.length;
  talk = async () => { throw new Error("no transcript"); };
  await send("POST", "/api/act", { headers: { "zenterm-challenge": challenge }, body: "{}" });
  await send("POST", "/api/read", { headers: { authorization: "Bearer a-pass", "zenterm-challenge": challenge }, body: "{}" });
  await send("POST", "/api/read", { headers: { "zenterm-challenge": challenge }, body: `{"terminal":"t1","seen":""}` });
  talk = async () => null;
  const text = JSON.stringify([...logged.map(String), ...used.slice(before)]);
  for (const secret of ["secret", "a-pass", challenge]) assert.ok(!text.includes(secret), secret);
});

test("a message taken back for a phone that went away is queued again", { timeout: 5_000 }, async (t) => {
  const edge = "─".repeat(20);
  const wrote = [];
  let box = "";
  let leave = () => {};
  let waiting = [{ id: "q1", content: "Look at the tests" }];
  const sentAgain = new Promise((resolve) => {
    const call = async (method, { text: sent, keys }) => {
      if (method === "terminal.get") return { status: { state: "working" } };
      if (method === "terminal.read") return { text: `${edge}\n❯ ${box}\n${edge}` };
      wrote.push(sent ?? keys[0]);
      if (sent) resolve();
      if (keys?.[0] === "up") {
        const closed = new Promise((gone) => heard.once("close", gone));
        leave();
        await closed;
        [box, waiting] = ["Look at the tests", []];
      } else box = "";
      return {};
    };
    const queue = async () => ({ waiting, takenBack: waiting.length ? [] : [{ content: "Look at the tests", timestamp: "2" }], canTakeBack: true });
    const other = createBridge({ access: { token: "secret", hosts: new Set(["test"]), tailnet: null }, home: () => ({}), call, queue, pictures, theme: {}, usage: { acted() {} } });
    let heard;
    other.server.on("request", (_, response) => { heard = response; });
    t.after(() => other.server.close());
    other.server.listen(0, "127.0.0.1", () => {
      const request = http.request({ host: "127.0.0.1", port: other.server.address().port, method: "POST", path: "/api/act", headers: { host: "test", authorization: "Bearer secret" } });
      request.on("error", () => {});
      leave = () => request.destroy();
      request.end(`{"action":"take_back","terminal":"t1","id":"q1"}`);
    });
  });
  await sentAgain;
  assert.deepEqual(wrote, ["up", "ctrl+u", "Look at the tests"]);
});
