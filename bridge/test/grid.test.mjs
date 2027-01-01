import assert from "node:assert/strict";
import { test } from "node:test";
import { screenGrid } from "../grid.mjs";
import { terminalColors } from "../theme.mjs";

const colors = { ...terminalColors({}), background: "#000000", foreground: "#ffffff" };
const grid = (...rows) => screenGrid(`\x1b[H$ top\x1b[?1049h\x1b[!p${rows.join("\r\n")}\x1b[3;3H\x1b]2;top\x1b\\`, colors);
const run = (text, more = {}) => ({ column: 0, text, width: text.length, ink: "#ffffff", ...more });

test("only a full-screen program has a grid", () => {
  assert.equal(screenGrid("\x1b[H$ ls\r\nREADME.md", colors), null);
  assert.deepEqual(grid("CPU 4%", "", "  MEM", "", ""), { columns: 6, rows: [[run("CPU 4%")], [], [run("  MEM")]] });
});

test("a grid is as wide as its terminal, whatever its rows hold", () => {
  const wide = (...rows) => screenGrid(`\x1b[8;24;80t\x1b[H$ top\x1b[?1049h${rows.join("\r\n")}`, colors).columns;
  assert.deepEqual([wide("CPU 4%"), wide("CPU 4%", "x".repeat(50)), wide("x".repeat(90))], [80, 80, 90]);
});

test("each run starts at its column with its own colors, and plain space is left out", () => {
  const { rows: [row], columns } = grid("a\x1b[31mb\x1b[0m   \x1b[48;5;21mc\x1b[1;38;2;1;2;3md\x1b[4:3me\x1b[24;22;39;49mf\x1b[95mg\x1b[38:2::9:8:7mh\x1b[38:5:244mi\x1b[104mj");
  assert.equal(columns, 13);
  assert.deepEqual(row, [
    run("a"), run("b", { column: 1, ink: "#f2707a" }), run("c", { column: 5, fill: "#0000ff" }),
    run("d", { column: 6, ink: "#010203", fill: "#0000ff", isBold: true }), run("e", { column: 7, ink: "#010203", fill: "#0000ff", isBold: true, isUnderlined: true }),
    run("f", { column: 8 }), run("g", { column: 9, ink: "#c9a8ff" }), run("h", { column: 10, ink: "#090807" }), run("i", { column: 11, ink: "#808080" }),
    run("j", { column: 12, ink: "#808080", fill: "#93b4ff" }),
  ]);
});

test("inverse swaps the two colors, dim fades into what is behind, and hidden text has its color", () => {
  const [[...row]] = grid("\x1b[7ma\x1b[0;2mb\x1b[0;8mc\x1b[0;7;2;44md").rows;
  assert.deepEqual(row.map(({ ink, fill }) => [ink, fill]), [["#000000", "#ffffff"], ["#999999", undefined], ["#000000", undefined], ["#a8c3ff", "#ffffff"]]);
});

test("a wide character ends its run, so what follows keeps its column", () => {
  const { rows: [row], columns } = grid("a日本b👍c é\x1b[0m!");
  assert.deepEqual(row.map(({ column, text, width }) => [column, text, width]), [[0, "a日", 3], [3, "本", 2], [5, "b👍", 3], [8, "c é", 3], [11, "!", 1]]);
  assert.equal(columns, 12);
});
