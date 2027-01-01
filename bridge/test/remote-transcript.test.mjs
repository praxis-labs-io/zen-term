import assert from "node:assert/strict";
import { test } from "node:test";
import { gzipSync } from "node:zlib";
import { createRemoteLook } from "../remote-transcript.mjs";

const SESSION = "00000000-0000-0000-0000-000000000001";
const MB = 1024 * 1024;

test("an answer that unpacks to more than is ever held is dropped, and the next look starts over", async () => {
  const asked = [];
  let bytes = Buffer.from("made up\n");
  const look = createRemoteLook(async (method, { argv }) => {
    asked.push(argv.slice(5, 7));
    return { code: 0, stdout: gzipSync(Buffer.concat([Buffer.from(`${SESSION} ${bytes.length} 0\n`), bytes])).toString("base64") };
  });
  const claude = { machine: "desk", pid: 7 };
  assert.equal((await look(claude, MB)).bytes.toString(), "made up\n");
  bytes = Buffer.alloc(17 * MB);
  assert.equal((await look(claude, MB)).isAway, true);
  bytes = Buffer.from("made up\n");
  assert.equal((await look(claude, MB)).bytes.toString(), "made up\n");
  assert.deepEqual(asked, [["", "0"], [SESSION, "8"], ["", "0"]]);
});

test("an answer that is not packed is no answer", async () => {
  const look = createRemoteLook(async () => ({ code: 0, stdout: "bm90IGd6aXA=" }));
  assert.equal((await look({ machine: "desk", pid: 7 }, MB)).isAway, true);
});
