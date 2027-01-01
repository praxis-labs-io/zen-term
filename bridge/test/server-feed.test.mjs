import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import net from "node:net";
import { tmpdir } from "node:os";
import path from "node:path";
import { test } from "node:test";
import { ServerFeed } from "../server-feed.mjs";

const agent = (address, state) => ({
  address, argv: ["claude"], cwd: "/", labels: { "zen.workspace": "w" }, state: "live", reported: true, created_ms: 1, status: { state },
});

function fakeServer(socketPath, snapshot, { folder = "/code/app", early = [], stuck = null } = {}) {
  const sockets = new Set();
  const subscribers = new Set();
  const releases = [];
  const results = {
    hello: () => ({ core: { id: "a", name: "air" } }),
    "events.subscribe": () => snapshot,
    "terminal.get": ({ terminal }) => ({ address: terminal }),
    "doc.get": ({ on }) => ({ value: { workspaces: [on ? { key: on, folder: `/srv/${on}` } : { key: "w", folder }] } }),
  };
  const line = (message) => `${JSON.stringify({ jsonrpc: "2.0", ...message })}\n`;
  const server = net.createServer((socket) => {
    sockets.add(socket);
    const held = [];
    const answer = (requests) => {
      for (const request of requests) {
        const { id, method, params } = JSON.parse(request);
        if (held.length > 0 || (stuck !== null && (params.on ?? params.terminal?.split("/")[0]) === stuck)) {
          held.push(request);
          continue;
        }
        const following = method === "events.subscribe" ? early : [];
        if (method === "events.subscribe") subscribers.add(socket);
        const [, result] = Object.entries(results).find(([name]) => name === method);
        socket.write([{ id, result: result(params) }, ...following].map(line).join(""));
      }
    };
    socket.on("data", (chunk) => answer(chunk.toString().trim().split("\n")));
    releases.push(() => answer(held.splice(0)));
  });
  return {
    listen: () => new Promise((resolve) => server.listen(socketPath, resolve)),
    notify: (method, params) => subscribers.forEach((each) => each.write(line({ method, params }))),
    release: () => { stuck = null; releases.forEach((each) => each()); },
    everyoneLeft: () => Promise.all([...sockets].map((socket) => socket.closed || new Promise((resolve) => socket.once("close", resolve)))),
    renameWorkspace: (name) => { folder = name; },
    close: () => new Promise((resolve) => {
      server.close(resolve);
      sockets.forEach((socket) => socket.destroy());
    }),
  };
}

async function follow(t, snapshot, options) {
  const folder = await mkdtemp(path.join(tmpdir(), "feed-"));
  const socketPath = path.join(folder, "s");
  const waiting = new Set();
  const feed = new ServerFeed({ socketPath, reconnectMs: 5, onChange: () => waiting.forEach((check) => check()) });
  const until = (holds) => new Promise((resolve) => {
    const check = () => {
      if (!holds(feed.view())) return;
      waiting.delete(check);
      resolve();
    };
    waiting.add(check);
    check();
  });
  const started = { feed, until, server: null };
  started.serve = async (snapshot, options) => {
    started.server = fakeServer(socketPath, snapshot, options);
    await started.server.listen();
  };
  t.after(async () => {
    feed.stop();
    await started.server.close();
    await rm(folder, { recursive: true });
  });
  await started.serve(snapshot, options);
  feed.run();
  return started;
}

test("the feed follows events and comes back with a fresh list after the server restarts", { timeout: 2_000 }, async (t) => {
  const inTheSamePacket = { method: "event", params: { seq: 51, type: "created", terminal: "t3", data: agent("t3", "idle") } };
  const snapshot = { seq: 50, terminals: [agent("t1", "working")], machines: [] };
  const followed = await follow(t, snapshot, { early: [inTheSamePacket] });
  const { feed, until, server } = followed;

  await until(({ agents }) => agents.length === 2 && agents[0].workspace === "app");
  assert.equal(feed.view().here, "air");
  server.renameWorkspace("/code/site");
  server.notify("event", { seq: 52, type: "doc", data: { name: "zenterm", version: 2 } });
  await until(({ agents }) => agents[0].workspace === "site");
  server.notify("event", { seq: 53, type: "status", terminal: "t1", data: { status: { state: "blocked" } } });
  await until(({ agents }) => agents[0]?.state === "blocked");

  await server.close();
  await until(({ serverConnected }) => !serverConnected);
  await assert.rejects(feed.call("terminal.read", {}), { kind: "disconnected" });

  await followed.serve({ seq: 1, terminals: [agent("t2", "idle")], machines: [] });
  await until(({ serverConnected, agents }) => serverConnected && agents[0]?.address === "t2");
});

test("a machine that goes away keeps its workspaces until it is removed", { timeout: 2_000 }, async (t) => {
  const desk = (state) => ({ id: "m", name: "desk", state });
  const away = { ...agent("desk/t1", "idle"), labels: { "zen.workspace": "desk" } };
  const { until, server } = await follow(t, { seq: 1, terminals: [agent("t1", "idle"), away], machines: [desk("connected")] });
  const names = ({ workspaces }) => workspaces.map(({ name }) => name).join();
  await until((view) => names(view) === "app,desk");

  server.renameWorkspace("/code/site");
  server.notify("event", { seq: 2, type: "machine", machine: "desk", data: desk("unreachable") });
  await until((view) => names(view) === "site,desk" && view.agents[1].offline && view.agents[1].workspace === "desk");

  server.notify("event", { seq: 3, type: "machine", machine: "desk", data: desk("removed") });
  await until((view) => names(view) === "site");
});

test("a machine that does not answer holds up nothing on another", { timeout: 2_000 }, async (t) => {
  const machines = ["desk", "studio"].map((name) => ({ id: name, name, state: "connected" }));
  const { feed, until } = await follow(t, { seq: 1, terminals: [agent("t1", "idle")], machines }, { stuck: "desk" });
  await until(({ workspaces }) => workspaces.map(({ name }) => name).join() === "app,studio");
  const stuck = feed.call("terminal.get", { terminal: "desk/t2" }, 100);
  assert.deepEqual(await feed.call("terminal.get", { terminal: "t1" }), { address: "t1" });
  assert.deepEqual(await feed.call("terminal.get", { terminal: "studio/t3" }), { address: "studio/t3" });
  await assert.rejects(stuck, { kind: "timed_out" });
});

test("a machine removed before it answers brings no workspaces", { timeout: 2_000 }, async (t) => {
  const desk = { id: "m", name: "desk", state: "connected" };
  const { feed, until, server } = await follow(t, { seq: 1, terminals: [agent("t1", "idle")], machines: [desk] }, { stuck: "desk" });
  const names = ({ workspaces }) => workspaces.map(({ name }) => name).join();
  await until((view) => names(view) === "app");
  server.renameWorkspace("/code/site");
  server.notify("event", { seq: 2, type: "machine", machine: "desk", data: { ...desk, state: "removed" } });
  await until((view) => names(view) === "site");
  server.release();
  await feed.call("terminal.get", { terminal: "desk/t2" });
  assert.equal(names(feed.view()), "site");
});

test("a machine's calls go on after the server restarts", { timeout: 2_000 }, async (t) => {
  const followed = await follow(t, { seq: 1, terminals: [agent("t1", "idle")], machines: [] });
  const ask = () => followed.feed.call("terminal.get", { terminal: "desk/t2" });
  await followed.until(({ serverConnected }) => serverConnected);
  assert.deepEqual(await ask(), { address: "desk/t2" });
  await followed.server.close();
  await followed.until(({ serverConnected }) => !serverConnected);
  await followed.serve({ seq: 1, terminals: [agent("t2", "idle")], machines: [] });
  await followed.until(({ serverConnected }) => serverConnected);
  assert.deepEqual(await ask(), { address: "desk/t2" });
  const everyoneLeft = followed.server.everyoneLeft();
  followed.feed.stop();
  await everyoneLeft;
});

test("a parent named by this server's own ID is one of its rows", async (t) => {
  const { until, feed } = await follow(t, { seq: 1, terminals: [agent("t1", "idle"), { ...agent("desk/t2", "idle"), parent: "a/t1" }], machines: [] });
  await until(({ agents }) => agents.length === 2);
  assert.deepEqual(feed.view().agents.map(({ parent }) => parent), [null, "t1"]);
});
