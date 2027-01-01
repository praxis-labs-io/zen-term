import assert from "node:assert/strict";
import { test } from "node:test";
import { readTailnet } from "../tailnet.mjs";

const status = (more = {}) => async () => ({
  stdout: JSON.stringify({
    BackendState: "Running",
    CertDomains: ["mac.example.ts.net"],
    Self: { UserID: 7, DNSName: "mac.example.ts.net." },
    User: { 7: { LoginName: "me@example.com" }, 8: { LoginName: "guest@example.com" } },
    ...more,
  }),
});

test("the login is this Mac's own, and the host is as a phone sends it", async () => {
  assert.deepEqual(await readTailnet(status()), { host: "mac.example.ts.net", login: "me@example.com" });
});

test("a tailnet that cannot carry the bridge is refused at the start", async () => {
  await assert.rejects(readTailnet(status({ BackendState: "Stopped" })), /not connected/);
  await assert.rejects(readTailnet(status({ CertDomains: null })), /HTTPS is off/);
  await assert.rejects(readTailnet(status({ User: {} })), /not signed in/);
  const tagged = { Self: { UserID: 7, DNSName: "mac.example.ts.net.", Tags: ["tag:server"] } };
  await assert.rejects(readTailnet(status(tagged)), /not signed in/);
});
