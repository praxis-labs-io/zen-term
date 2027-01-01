import assert from "node:assert/strict";
import { test } from "node:test";
import { refusal } from "../access.mjs";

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
