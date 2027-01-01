import assert from "node:assert/strict";
import { test } from "node:test";
import { proof, refusal } from "../access.mjs";

const tailnet = { host: "mac.example.ts.net", login: "me@example.com" };
const access = { hosts: new Set(["127.0.0.1:4180"]), tailnet, token: "secret" };
const TOKEN = { authorization: "Bearer secret" };
const check = (headers) => refusal({ host: "127.0.0.1:4180", ...headers }, access);

test("a request from this Mac with the token goes on", () => {
  assert.equal(check(TOKEN), null);
});

test("a wrong token, no token and another host name are refused", () => {
  for (const authorization of ["Bearer wrong!", "Bearer secre", "Bearer secret ", "secret", "", undefined]) assert.equal(check({ authorization }), 401, authorization);
  assert.equal(check({ ...TOKEN, host: "evil.example:4180" }), 421);
  assert.equal(check({ ...TOKEN, host: undefined }), 421);
});

test("a web page is refused, whatever site it is from", () => {
  for (const origin of ["https://evil.example", "http://127.0.0.1:4180", "null", ""]) assert.equal(check({ ...TOKEN, origin }), 403, origin);
});

test("a request through Tailscale needs this person's login as well as the token", () => {
  const phone = { ...TOKEN, host: tailnet.host, "x-forwarded-for": "100.64.0.1" };
  const login = { "tailscale-user-login": "me@example.com" };
  assert.equal(check({ ...phone, ...login }), null);
  assert.equal(check({ ...phone, "tailscale-user-login": "guest@example.com" }), 403);
  assert.equal(check(phone), 403);
  assert.equal(check({ ...phone, ...login, origin: "https://mac.example.ts.net" }), 403);
  assert.equal(check({ ...phone, ...login, authorization: "Bearer wrong!" }), 401);
});

test("a request through Tailscale cannot pass for one from this Mac", () => {
  const forwarded = { ...TOKEN, "x-forwarded-for": "100.64.0.1" };
  assert.equal(check(forwarded), 421);
  assert.equal(refusal({ host: "127.0.0.1:4180", ...forwarded }, { ...access, tailnet: null }), 421);
  assert.equal(check({ ...TOKEN, host: tailnet.host }), 403);
});

const RUN = "cnVucnVucnVucnVucnVucnVucnVucnVucnVucnVucnU=";
const CHALLENGE = "Y2hhbGxlbmdlY2hhbGxlbmdlY2hhbGxlbmdlY2hhbGw=";
const PASS = "rpMpra1IaCAh7ItGoZ4iU5d82BnHs+SQECj0EnQ80y8=";
const PROOF = "h5/6yRxRoLqOc5HzMyHD5z91NQkEJf1ZO5u+xlWRLjc=";
const inRun = { ...access, run: RUN };
const fromPhone = { host: tailnet.host, "x-forwarded-for": "100.64.0.1", "tailscale-user-login": tailnet.login };

// `BridgeTests.swift` holds the same four values, so the app and the bridge cannot come to work them out differently.
test("the pass and the proof for a run are what the app works out", () => {
  assert.deepEqual(proof({ ...fromPhone, "zenterm-challenge": CHALLENGE }, inRun), { "zenterm-run": RUN, "zenterm-proof": PROOF });
  assert.equal(refusal({ ...fromPhone, authorization: `Bearer ${PASS}` }, inRun), null);
});

test("a pass is refused in another run, at another host name and without this person's login, and a proof is no pass", () => {
  const withPass = { ...fromPhone, authorization: `Bearer ${PASS}` };
  assert.equal(refusal(withPass, access), 401);
  assert.equal(refusal({ ...withPass, host: "127.0.0.1:4180", "x-forwarded-for": undefined }, inRun), 401);
  assert.equal(refusal({ ...withPass, "tailscale-user-login": "guest@example.com" }, inRun), 403);
  assert.equal(refusal({ ...withPass, origin: "https://mac.example.ts.net" }, inRun), 403);
  assert.equal(refusal({ ...fromPhone, authorization: `Bearer ${PROOF}` }, inRun), 401);
});

test("a proof is for one challenge, one run, one host name and one token", () => {
  const given = (headers, more) => proof({ ...fromPhone, "zenterm-challenge": CHALLENGE, ...headers }, { ...inRun, ...more })["zenterm-proof"];
  const others = [
    given({ "zenterm-challenge": CHALLENGE.replace("Y", "Z") }),
    given({}, { run: undefined }),
    given({ host: "127.0.0.1:4180", "x-forwarded-for": undefined }),
    given({}, { token: "another" }),
  ];
  assert.equal(new Set([PROOF, ...others]).size, 5);
});

test("a wrong host name, a wrong login and a web page get no proof, and a missing token still does", () => {
  const given = (headers) => proof({ ...fromPhone, "zenterm-challenge": CHALLENGE, ...headers }, inRun);
  assert.deepEqual(given({ host: "evil.example" }), {});
  assert.deepEqual(given({ host: undefined }), {});
  assert.deepEqual(given({ "tailscale-user-login": "guest@example.com" }), {});
  assert.deepEqual(given({ "tailscale-user-login": undefined }), {});
  assert.deepEqual(given({ origin: "https://mac.example.ts.net" }), {});
  assert.deepEqual(given({ authorization: "Bearer wrong!" }), given({}));
  assert.equal(given({})["zenterm-proof"], PROOF);
});

test("only 32 random bytes are a challenge", () => {
  for (const challenge of [undefined, "", "x", CHALLENGE.slice(1), `${CHALLENGE}=`, `${CHALLENGE}, ${CHALLENGE}`, `${CHALLENGE.slice(0, 20)}\n${CHALLENGE.slice(21)}`]) {
    assert.deepEqual(proof({ ...fromPhone, "zenterm-challenge": challenge }, inRun), {}, challenge);
  }
});
