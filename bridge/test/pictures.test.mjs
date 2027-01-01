import assert from "node:assert/strict";
import { mkdtemp, readFile, readdir, rm, stat, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import { test } from "node:test";
import { createPictures, isPicturePath } from "../pictures.mjs";

const JPEG = Buffer.from([0xff, 0xd8, 0xff, 0xe0, 1, 2, 3]);
const DAY_MS = 24 * 60 * 60 * 1000;

async function pictures(t, now) {
  const parent = await mkdtemp(path.join(tmpdir(), "pictures-"));
  t.after(() => rm(parent, { recursive: true }));
  const folder = path.join(parent, "pictures");
  return { folder, ...createPictures({ folder, now }) };
}

test("a picture is kept where only this user can read it, under a name nobody chose", async (t) => {
  const { folder, keep } = await pictures(t);
  const [one, two] = [await keep(JPEG), await keep(JPEG)];
  assert.notEqual(one, two);
  const file = path.join(folder, one);
  assert.deepEqual(await readFile(file), JPEG);
  assert.equal((await stat(file)).mode & 0o777, 0o600);
  assert.equal((await stat(folder)).mode & 0o777, 0o700);
});

test("anything but a JPEG, and a name it never gave, is refused", async (t) => {
  const { keep, inText } = await pictures(t);
  for (const bytes of ["", "<svg/>", "#!/bin/sh"]) await assert.rejects(keep(Buffer.from(bytes)), { kind: "invalid" });
  for (const names of ["picture-0123456789abcdef.jpg", ["../token"], ["/etc/passwd"], ["picture-0123456789abcdef.jpg\nrm"], [1], null])
    assert.throws(() => inText({ action: "message", terminal: "t1", pictures: names }), { kind: "invalid" }, JSON.stringify(names));
});

test("a picture older than 30 days goes, and nothing else does", async (t) => {
  let now = Date.now();
  const { folder, keep } = await pictures(t, () => now);
  const old = await keep(JPEG);
  await writeFile(path.join(folder, "notes.txt"), "mine");
  now += 29 * DAY_MS;
  await keep(JPEG);
  assert.ok((await readdir(folder)).includes(old));
  now += 2 * DAY_MS;
  await keep(JPEG);
  const left = await readdir(folder);
  assert.deepEqual([left.includes(old), left.includes("notes.txt")], [false, true]);
});

test("pictures that come at once do not trip over the same old one", async (t) => {
  let now = Date.now();
  const { folder, keep } = await pictures(t, () => now);
  for (let index = 0; index < 20; index += 1) await keep(JPEG);
  now += 31 * DAY_MS;
  await Promise.all(Array.from({ length: 8 }, () => keep(JPEG)));
  assert.equal((await readdir(folder)).length, 8);
});

test("only the path of a picture it kept is a picture's", async (t) => {
  const { keep, inText } = await pictures(t);
  const sent = (text, ...names) => inText({ action: "message", terminal: "t1", text, pictures: names }).text;
  assert.equal(isPicturePath(sent("", await keep(JPEG))), true);
  for (const text of [sent("/compact"), sent("/compact", await keep(JPEG)), "/apps/web:deploy", "/picture-1.jpg"]) assert.equal(isPicturePath(text), false, text);
});

test("a message carries its pictures as paths after its text", async (t) => {
  const { folder, keep, inText } = await pictures(t);
  const names = [await keep(JPEG), await keep(JPEG)];
  const sent = inText({ action: "message", terminal: "t1", text: " Look \n", pictures: names });
  assert.deepEqual(sent, { action: "message", terminal: "t1", text: `Look\n${folder}/${names[0]}\n${folder}/${names[1]}` });
  assert.equal(inText({ action: "message", terminal: "t1", pictures: [names[0]] }).text, `${folder}/${names[0]}`);
  assert.deepEqual(inText({ action: "stop", terminal: "desk/t1" }), { action: "stop", terminal: "desk/t1" });
});

test("a picture goes nowhere but a message on this Mac", async (t) => {
  const { keep, inText } = await pictures(t);
  const names = [await keep(JPEG)];
  for (const request of [{ action: "message", terminal: "desk/t1" }, { action: "reply", terminal: "t1" }, { action: "message", terminal: "t1", text: 7 }])
    assert.throws(() => inText({ ...request, pictures: names }), { kind: "invalid" }, JSON.stringify(request));
});
