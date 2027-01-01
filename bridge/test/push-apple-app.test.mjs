import assert from "node:assert/strict";
import { createPublicKey, generateKeyPairSync, verify } from "node:crypto";
import { chmod, mkdtemp, rm, writeFile } from "node:fs/promises";
import http2 from "node:http2";
import { tmpdir } from "node:os";
import path from "node:path";
import { test } from "node:test";
import { alertID, appleKey, createAppSender } from "../push/apple-app.mjs";
import { startAlerts } from "../push/start-alerts.mjs";

const { privateKey } = generateKeyPairSync("ec", { namedCurve: "prime256v1" });
const PEM = privateKey.export({ type: "pkcs8", format: "pem" });
const AGENT = alertID("token", "desk/t7");
const HOUR = 3_600_000;

async function apple(t, answer = () => [200, ""]) {
  const requests = [];
  const server = http2.createServer((request, response) => {
    let body = "";
    request.on("data", (chunk) => { body += chunk; });
    request.on("end", () => {
      requests.push({ headers: request.headers, body });
      const [status, reply] = answer();
      response.writeHead(status).end(reply);
    });
  });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  t.after(() => server.close());
  const clock = { now: 1_000 * HOUR };
  const origin = `http://127.0.0.1:${server.address().port}`;
  const send = createAppSender({ id: "ABCDE12345", key: privateKey, team: "TEAM123456", origin, now: () => clock.now });
  return { origin, requests, clock, push: () => send("0a1b", "{}", { ttl: 60, agent: AGENT }) };
}

test("a message goes to one phone, for this app, signed by the team's key", async (t) => {
  const { requests, push } = await apple(t);
  assert.deepEqual(await push(), { outcome: "accepted" });
  const [{ headers, body }] = requests;
  assert.equal(body, "{}");
  assert.equal(`${headers[":method"]} ${headers[":path"]}`, "POST /3/device/0a1b");
  assert.deepEqual(
    ["apns-topic", "apns-push-type", "apns-priority", "apns-expiration", "apns-collapse-id"].map((name) => headers[name]),
    ["com.drucial.ZenTerm.companion", "alert", "10", String(3_600_000 + 60), AGENT],
  );
  const [head, claims, signature] = headers.authorization.replace(/^bearer /, "").split(".");
  const read = (part) => JSON.parse(Buffer.from(part, "base64url"));
  assert.deepEqual([read(head), read(claims)], [{ alg: "ES256", kid: "ABCDE12345" }, { iss: "TEAM123456", iat: 3_600_000 }]);
  const key = { key: createPublicKey(privateKey), dsaEncoding: "ieee-p1363" };
  assert.ok(verify("sha256", Buffer.from(`${head}.${claims}`), key, Buffer.from(signature, "base64url")));
});

test("one signature lasts past 20 minutes and never an hour", async (t) => {
  const { requests, clock, push } = await apple(t);
  await push();
  clock.now += 21 * 60_000;
  await push();
  clock.now += 38 * 60_000;
  await push();
  const [first, second, third] = requests.map(({ headers }) => headers.authorization);
  assert.equal(first, second);
  assert.notEqual(second, third);
});

test("a phone Apple no longer knows is gone, and any other refusal says why", async (t) => {
  const answers = [[410, '{"reason":"Unregistered"}'], [400, '{"reason":"BadDeviceToken"}'], [403, '{"reason":"InvalidProviderToken"}'], [503, "<html>"]];
  const { push } = await apple(t, () => answers.shift());
  assert.deepEqual([await push(), await push()], [{ outcome: "gone" }, { outcome: "gone" }]);
  assert.deepEqual([await push(), await push()], [{ outcome: "failed", why: "InvalidProviderToken" }, { outcome: "failed", why: "HTTP 503" }]);
  const nobody = createAppSender({ id: "ABCDE12345", key: privateKey, team: "TEAM123456", origin: "http://127.0.0.1:1" });
  assert.deepEqual(await nobody("0a1b", "{}", { ttl: 60 }), { outcome: "failed", why: "ECONNREFUSED" });
});

test("what stands for a terminal fits Apple's limit, holds for a restart, and does not name it", () => {
  assert.equal(AGENT, alertID("token", "desk/t7"));
  assert.match(AGENT, /^[0-9a-f]{64}$/);
  assert.notEqual(AGENT, alertID("token", "t7"));
  assert.notEqual(AGENT, alertID("another", "desk/t7"));
});

async function folder(t) {
  const made = await mkdtemp(path.join(tmpdir(), "apple-"));
  t.after(() => rm(made, { recursive: true }));
  return made;
}

test("alerts start once the folder holds one push key and the team is known", async (t) => {
  const made = await folder(t);
  const start = (team) => startAlerts({ folder: made, team, token: "x", log() {} });
  assert.equal(await appleKey(path.join(made, "none")), null);
  await assert.rejects(start("TEAM123456"), /holds no push key/);
  await writeFile(path.join(made, "AuthKey_ABCDE12345.p8"), PEM, { mode: 0o600 });
  assert.equal((await appleKey(made)).id, "ABCDE12345");
  await start("TEAM123456");
  await assert.rejects(start(""), /--apple-team/);
  await chmod(path.join(made, "AuthKey_ABCDE12345.p8"), 0o644);
  await assert.rejects(start("TEAM123456"), /Other users can open .*AuthKey_ABCDE12345\.p8/);
  await writeFile(path.join(made, "AuthKey_ABCDE67890.p8"), PEM, { mode: 0o600 });
  await assert.rejects(appleKey(made), /more than one/);
});

test("a new phone gets its first alert once, and each change after that goes to every phone until it ends them", { timeout: 5_000 }, async (t) => {
  const { origin, requests } = await apple(t);
  const made = await folder(t);
  await writeFile(path.join(made, "AuthKey_ABCDE12345.p8"), PEM, { mode: 0o600 });
  const logged = [];
  const sent = async (count) => {
    while (logged.length < count) await new Promise(setImmediate);
    return requests.splice(0).map(({ headers }) => headers[":path"].split("/").at(-1).slice(0, 2)).sort();
  };
  const alerts = await startAlerts({ folder: made, team: "TEAM123456", token: "x", origin, log: (entry) => logged.push(entry) });
  const phone = (digits) => ({ device: digits.repeat(32) });
  for (const each of ["0a", "0b", "0a"]) await alerts.allow(phone(each));
  assert.deepEqual(await sent(2), ["0a", "0b"]);
  await assert.rejects(alerts.allow({ endpoint: "https://web.push.apple.com/made-up" }), { kind: "invalid" });

  const agent = { address: "t7", name: "Docs", program: "claude", machine: null, startedAt: 1, stateSince: 1, state: "working" };
  const view = (state) => ({ serverConnected: true, agents: [{ ...agent, state }], processes: [], shells: [] });
  for (const state of ["working", "blocked", "blocked"]) alerts.follow(view(state));
  assert.deepEqual(await sent(4), ["0a", "0b"]);
  await alerts.end(phone("0a"));
  for (const state of ["working", "blocked"]) alerts.follow(view(state));
  assert.deepEqual(await sent(5), ["0b"]);
  await alerts.allow(phone("0a"));
  assert.deepEqual(await sent(6), ["0a"]);
  assert.ok(logged.every(({ outcome }) => outcome === "accepted"));
});
