import assert from "node:assert/strict";
import { mkdir, mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import { test } from "node:test";
import { createSentPictures } from "../sent-pictures.mjs";

const SESSION = "0a1b2c3d-0000-4000-8000-000000000001";
const image = (data, media_type = "image/png") => ({ type: "image", source: { type: "base64", media_type, data: Buffer.from(data).toString("base64") } });
const message = (uuid, content) => ({ uuid, type: "user", message: { content } });

async function sent(t, ...entries) {
  const folder = await mkdtemp(path.join(tmpdir(), "claude-"));
  t.after(() => rm(folder, { recursive: true }));
  await mkdir(path.join(folder, "projects/-code"), { recursive: true });
  await mkdir(path.join(folder, "sessions"));
  await writeFile(path.join(folder, "sessions/71.json"), JSON.stringify({ pid: 71, sessionId: SESSION }));
  await writeFile(path.join(folder, "projects/-code", `${SESSION}.jsonl`), entries.map((entry) => `${JSON.stringify(entry)}\n`).join(""));
  const call = async () => ({ status: { app: "claude-code" }, foreground: { pid: 71 } });
  const picture = createSentPictures({ call, folder });
  return async (id, index, terminal = "t7") => {
    const { type, bytes } = await picture({ terminal, id, index }).catch(({ kind }) => ({ type: kind }));
    return [type, bytes?.toString()];
  };
}

test("each picture of a message is found by its place, however far back the message is", async (t) => {
  const picture = await sent(
    t,
    message("a", [{ type: "text", text: "Look" }, image("one"), image("two", "image/jpeg")]),
    { uuid: "filler", type: "system", text: "x".repeat(700_000) },
    { uuid: "b", type: "attachment", attachment: { type: "queued_command", prompt: [image("three")] } },
  );
  assert.deepEqual(await picture("a", 0), ["image/png", "one"]);
  assert.deepEqual(await picture("a", 1), ["image/jpeg", "two"]);
  assert.deepEqual(await picture("b", 0), ["image/png", "three"]);
});

test("a picture that is not there, or is no picture, is refused", async (t) => {
  const picture = await sent(t, message("a", [image("one")]), message("b", "words"), message("c", [image("<svg>", "image/svg+xml")]));
  for (const [id, index] of [["a", 1], ["a", -1], ["b", 0], ["c", 0], ["nobody", 0]]) assert.deepEqual(await picture(id, index), ["gone", undefined], `${id} ${index}`);
  assert.deepEqual(await picture("a", 0, "desk/t7"), ["gone", undefined]);
  assert.deepEqual(await picture(undefined, 0), ["invalid", undefined]);
  assert.deepEqual(await picture("a", "0"), ["invalid", undefined]);
});
