import assert from "node:assert/strict";
import { test } from "node:test";
import { createFitting } from "../fitting.mjs";

const PHONE = { columns: 80, rows: 50 };
const SIZED_BY = 8;

function server() {
  const streams = [];
  const open = (_, params, { onFrame, onEnd }) => {
    const stream = { params, isOpen: true, sizedBy: (owner) => onFrame({ kind: SIZED_BY, payload: Buffer.from(JSON.stringify(owner)) }), drop: () => onEnd(new Error("gone")) };
    streams.push(stream);
    return { close: () => void (stream.isOpen = false) };
  };
  return { streams, fitting: createFitting({ socketPath: "s", colors: () => ({ foreground: "#ffffff", background: "#000000", palette: ["#111111"] }), open }) };
}

test("a phone's size is held by one viewer until the phone asks without one", async () => {
  const { streams, fitting } = server();
  const first = fitting.hold("t1", PHONE);
  streams[0].sizedBy({});
  assert.deepEqual([await first, await fitting.hold("t1", PHONE), streams.length], [true, true, 1]);
  const { terminal, cols, rows, resumed, typed_ms_ago: typed, observe, display } = streams[0].params;
  assert.deepEqual([terminal, cols, rows, resumed, typed, observe], ["t1", 80, 50, true, 0, undefined]);
  assert.deepEqual(display, { fg: "#ffffff", bg: "#000000", palette: ["#111111"] });
  assert.equal(await fitting.hold("t1", null), false);
  assert.equal(streams[0].isOpen, false);
});

test("another size replaces the one before, and each terminal has its own", async () => {
  const { streams, fitting } = server();
  await Promise.all([fitting.hold("t1", PHONE), fitting.hold("t2", PHONE)]);
  await fitting.hold("t1", { columns: 80, rows: 40 });
  await fitting.hold("t1", { columns: 100, rows: 40 });
  assert.deepEqual(streams.map(({ params, isOpen }) => [params.terminal, params.cols, params.rows, isOpen]), [["t1", 80, 50, false], ["t2", 80, 50, true], ["t1", 80, 40, false], ["t1", 100, 40, true]]);
  await Promise.all([fitting.hold("t1", null), fitting.hold("t2", null)]);
});

test("the Mac takes its size back, and a stream that ends holds nothing", async () => {
  for (const lose of [(stream) => stream.sizedBy({ machine: "mac" }), (stream) => stream.sizedBy({ machine: null }), (stream) => stream.sizedBy({ nobody: true }), (stream) => stream.drop()]) {
    const { streams, fitting } = server();
    assert.equal(await fitting.hold("t1", PHONE), true);
    lose(streams[0]);
    assert.equal(await fitting.hold("t1", PHONE), false);
    assert.equal(streams[0].isOpen, false);
    assert.equal(await fitting.hold("t1", PHONE), true);
    assert.equal(streams.length, 2);
    await fitting.hold("t1", null);
  }
});

test("a phone that stops asking gives the size back after 6 seconds", async (t) => {
  const { streams, fitting } = server();
  await fitting.hold("t1", PHONE);
  t.mock.timers.enable({ apis: ["setTimeout"] });
  await fitting.hold("t1", PHONE);
  t.mock.timers.tick(5_999);
  assert.equal(streams[0].isOpen, true);
  await fitting.hold("t1", PHONE);
  t.mock.timers.tick(5_999);
  assert.equal(streams[0].isOpen, true);
  t.mock.timers.tick(1);
  assert.equal(streams[0].isOpen, false);
});

test("only a size a terminal can have is taken", async () => {
  const { streams, fitting } = server();
  for (const size of [{}, { columns: 80 }, { columns: 8, rows: 50 }, { columns: 80, rows: 5_000 }, { columns: 80.5, rows: 50 }, { columns: "80", rows: 50 }]) {
    await assert.rejects(fitting.hold("t1", size), { kind: "invalid" });
  }
  assert.equal(streams.length, 0);
});
