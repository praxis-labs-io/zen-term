import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import net from "node:net";
import { tmpdir } from "node:os";
import path from "node:path";
import { test } from "node:test";
import { readPaint } from "../server-paint.mjs";

function frame(channel, kind, payload) {
  const header = Buffer.alloc(9);
  header.writeUInt32LE(channel, 0);
  header[4] = kind;
  header.writeUInt32LE(payload.length, 5);
  return Buffer.concat([header, payload]);
}
const attached = (size) => reply({ result: { channel: 4, terminal: { cols: 80, rows: 24, ...size } } });
const reply = (body) => frame(0, 0, Buffer.from(JSON.stringify({ jsonrpc: "2.0", id: 1, ...body })));

async function serving(t, frames) {
  const folder = await mkdtemp(path.join(tmpdir(), "paint-"));
  const heard = [];
  const server = net.createServer((socket) => {
    socket.on("error", () => {});
    socket.once("data", (hello) => {
      heard.push(JSON.parse(hello));
      socket.write('{"jsonrpc":"2.0","id":0,"result":{"framed":true}}\n');
      socket.once("data", (bytes) => {
        heard.push(JSON.parse(bytes.subarray(9)));
        frames ? socket.write(Buffer.concat(frames)) : socket.destroy();
      });
    });
    socket.once("close", () => heard.push("closed"));
  });
  const file = path.join(folder, "s");
  await new Promise((resolve) => server.listen(file, resolve));
  t.after(async () => (server.close(), rm(folder, { recursive: true })));
  return { file, heard };
}

test("it watches the terminal, reads one paint, and leaves", async (t) => {
  const { file, heard } = await serving(t, [attached({ cols: 120, rows: 40 }), frame(4, 3, Buffer.alloc(4)), frame(4, 0, Buffer.from("❯ hi"))]);
  assert.equal(await readPaint(file, "desk/t7"), "\x1b[8;40;120t❯ hi");
  await new Promise((resolve) => setImmediate(resolve));
  const [hello, attach] = heard;
  assert.deepEqual([hello.method, hello.params], ["hello", { framed: true }]);
  assert.deepEqual([attach.method, attach.params.terminal, attach.params.observe], ["terminal.attach", "desk/t7", true]);
  assert.equal(attach.params.cols, 1, "the server joins wrapped rows for a viewer as wide as the terminal");
});

test("a paint that came in chunks is whole, and no character is cut in two", async (t) => {
  const long = `${"a".repeat(64 * 1024 - 1)}❯ end`;
  const bytes = Buffer.from(long);
  const { file } = await serving(t, [attached(), frame(4, 0, bytes.subarray(0, 64 * 1024)), frame(4, 0, bytes.subarray(64 * 1024))]);
  assert.equal(await readPaint(file, "t7"), `\x1b[8;24;80t${long}`);
});

test("a refusal and a lost server both reject", async (t) => {
  const refused = await serving(t, [reply({ error: { message: "t7 has finished", data: { kind: "finished" } } })]);
  await assert.rejects(readPaint(refused.file, "t7"), { kind: "finished" });
  const lost = await serving(t, null);
  await assert.rejects(readPaint(lost.file, "t7"), { kind: "disconnected" });
  await assert.rejects(readPaint(`${lost.file}-none`, "t7"));
});
