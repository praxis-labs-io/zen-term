import assert from "node:assert/strict";
import { chmod, mkdtemp, readFile, rm, stat, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import { test } from "node:test";
import { openPhones } from "../push/phones.mjs";

const phone = (digits) => ({ device: digits.repeat(32) });
const TOKEN = "made-up-token";
const PRIVATE = { mode: 0o600 };
const BROWSER = { endpoint: "https://web.push.apple.com/made-up", keys: { p256dh: "BMade-up", auth: "made-up" } };

async function folder(t) {
  const made = await mkdtemp(path.join(tmpdir(), "phones-"));
  t.after(() => rm(made, { recursive: true }));
  return made;
}

test("phones are kept across a restart, each once, in a file only the user can read", async (t) => {
  const file = path.join(await folder(t), "state/phones.json");
  const phones = await openPhones(file, TOKEN);
  assert.deepEqual(await Promise.all([phones.add({ ...phone("0a"), name: "x" }), phones.add(phone("0b"))]), [true, true]);
  assert.equal(await phones.add(phone("0a")), false);
  assert.deepEqual((await openPhones(file, TOKEN)).all(), [phone("0b"), phone("0a")]);
  await phones.remove(phone("0b"));
  assert.deepEqual((await openPhones(file, TOKEN)).all(), [phone("0a")]);
  assert.equal((await stat(file)).mode & 0o777, 0o600);
});

test("a name Apple did not give is refused and not kept", async (t) => {
  const phones = await openPhones(path.join(await folder(t), "phones.json"), TOKEN);
  const bad = [BROWSER, {}, null, { device: "../x" }, { device: "0A".repeat(32) }, { device: 7 }, { device: "" }, { device: ["0a".repeat(32)] }];
  for (const given of bad) await assert.rejects(phones.add(given), /not a name Apple gives/);
  assert.deepEqual(phones.all(), []);
});

test("a browser's registration beside the app's is left out, and the app's is kept", async (t) => {
  const file = path.join(await folder(t), "phones.json");
  await writeFile(file, JSON.stringify([BROWSER, phone("0a"), null]), PRIVATE);
  const phones = await openPhones(file, TOKEN);
  assert.deepEqual(phones.all(), [phone("0a")]);
  assert.equal(await phones.add(phone("0a")), false);
  assert.deepEqual(JSON.parse(await readFile(file, "utf8")).map(({ device, endpoint }) => [device, endpoint]), [[phone("0a").device, undefined]]);
});

test("a phone let in with another token is forgotten, also one an earlier bridge kept", async (t) => {
  const file = path.join(await folder(t), "phones.json");
  await writeFile(file, JSON.stringify([phone("0a")]), PRIVATE);
  await openPhones(file, TOKEN);
  assert.deepEqual((await openPhones(file, "a new token")).all(), []);
  assert.deepEqual((await openPhones(file, TOKEN)).all(), []);
  assert.doesNotMatch(await readFile(file, "utf8"), /made-up-token/);
});

test("a list or a folder that someone else can open is refused", async (t) => {
  const made = await folder(t);
  const file = path.join(made, "phones.json");
  await writeFile(file, "[]", PRIVATE);
  for (const [which, mode] of [[file, 0o644], [file, 0o660], [made, 0o755], [made, 0o777]]) {
    const { mode: before } = await stat(which);
    await chmod(which, mode);
    await assert.rejects(openPhones(file, TOKEN), { message: new RegExp(`^Other users can open ${which}\\.`) });
    await chmod(which, before);
  }
  assert.deepEqual((await openPhones(file, TOKEN)).all(), []);
});

test("an unreadable file is refused and left alone", async (t) => {
  const file = path.join(await folder(t), "phones.json");
  for (const text of ["{", "{}"]) {
    await writeFile(file, text, PRIVATE);
    await assert.rejects(openPhones(file, TOKEN), /open the app on the phone again/);
    assert.equal(await readFile(file, "utf8"), text);
  }
});
