import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { test } from "node:test";
import { drawnCode, qrCode } from "../qr-code.mjs";

// macOS's own detector read each of these codes back, so a change here is a code to read back again.
const SHORT = `
#######..#.##.#######
#.....#..###..#.....#
#.###.#.##.##.#.###.#
#.###.#..#.#..#.###.#
#.###.#...#.#.#.###.#
#.....#.....#.#.....#
#######.#.#.#.#######
........##.##........
###.########.##...#..
.###...##.....##...##
.##...#.###.#...#####
#...#.....#...#....##
##.##.#.#.#.#.##.....
........##.#.#.##.#..
#######.####.####..##
#.....#.##.###.##...#
#.###.#.##.#.##.#####
#.###.#..#....#.#..#.
#.###.#.#...#..##.#.#
#.....#.#.....#....#.
#######.#.#.#.###..##
`.trim();
const LONGER = { 120: [41, "44cf50741458820f"], 250: [57, "5cf824970e51ebd1"], 400: [69, "d53b31d83397b2b1"] };

const shown = (rows) => rows.map((row) => row.map((dark) => (dark ? "#" : ".")).join("")).join("\n");

test("a short text is one block", () => {
  assert.equal(shown(qrCode("ZenTerm")), SHORT);
});

for (const [length, [side, digest]] of Object.entries(LONGER)) {
  test(`${length} bytes take ${side} modules a side`, () => {
    const rows = qrCode("a phone reads this. ".repeat(20).slice(0, length));
    assert.equal(rows.length, side);
    assert.equal(createHash("sha256").update(shown(rows)).digest("hex").slice(0, 16), digest);
  });
}

test("a text no code holds is refused", () => {
  assert.equal(qrCode("x".repeat(858)).length, 97);
  assert.throws(() => qrCode("x".repeat(859)), /too long/);
});

test("the drawing names its own black and white, with a white edge on every side", () => {
  const lines = drawnCode(qrCode("ZenTerm")).split("\n");
  assert.equal(lines.length, 14);
  assert.ok(lines.every((line) => line.split("▀").length === 28 && line.endsWith("\x1b[0m")));
  assert.ok(lines[0].startsWith("\x1b[38;2;255;255;255;48;2;255;255;255m▀"));
  assert.ok(lines[1].includes("\x1b[38;2;255;255;255;48;2;0;0;0m▀"));
});
