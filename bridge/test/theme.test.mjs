import assert from "node:assert/strict";
import { test } from "node:test";
import { followTheme, themeColors } from "../theme.mjs";

const PAPER = {
  dark: false, background: "#f6f5f1", foreground: "#1f2738", accent: "#0a7355",
  ansi: ["#1f2738", "#b5344a", "#0a7355", "#d99000", "#2f5dd3"],
};
const DIM_LIGHT = { ...PAPER, background: "#e8e8e8", foreground: "#707070" };
const variables = (theme) => themeColors(theme).colors;

function contrast(...colors) {
  const [low, high] = colors.map((color) => {
    const [red, green, blue] = [1, 3, 5].map((at) => {
      const value = Number.parseInt(color.slice(at, at + 2), 16) / 255;
      return value <= 0.04045 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4;
    });
    return 0.2126 * red + 0.7152 * green + 0.0722 * blue;
  }).sort((one, other) => one - other);
  return (high + 0.05) / (low + 0.05);
}

test("states take the theme's red, yellow and blue, and the app its light or dark", () => {
  const light = variables(PAPER);
  assert.deepEqual([light.blocked, light.working, light.done], ["#b5344a", "#d99000", "#2f5dd3"]);
  assert.equal(themeColors(PAPER).dark, false);
  assert.equal(themeColors({ ...PAPER, dark: true }).dark, true);
});

test("quieter ink stays readable on a light theme, up to the theme's own ink", () => {
  const paper = variables(PAPER);
  const read = (name) => contrast(paper[name], paper["background"]);
  assert.ok(read("ink-subtle") >= 7);
  assert.ok(read("ink-muted") >= 4.5);
  assert.ok(read("ink-faint") >= 3);
  assert.equal(variables(DIM_LIGHT)["ink-subtle"], DIM_LIGHT.foreground);
});

test("only a #rrggbb color is used", () => {
  const theme = themeColors({ background: "red; } body { display: none", foreground: 7, accent: "#fff", ansi: "x" });
  assert.deepEqual(theme, themeColors({}));
});

test("a written theme is read again, and says so only when a color changed", () => {
  let content = JSON.stringify(PAPER);
  let written;
  let changes = 0;
  const theme = followTheme({
    file: "/themes/theme.json",
    onChange: () => changes++,
    read: () => content,
    watch: (folder, listener) => {
      assert.equal(folder, "/themes");
      written = listener;
    },
  });
  const before = theme.id();
  written();
  assert.equal(changes, 0);
  content = JSON.stringify({ ...PAPER, accent: "#2f5dd3" });
  written();
  assert.equal(changes, 1);
  assert.notEqual(theme.id(), before);
  assert.deepEqual([theme.colors().dark, theme.colors().colors.accent], [false, "#2f5dd3"]);
  content = "{";
  written();
  assert.deepEqual(theme.colors(), themeColors({}));
});

test("without a folder to follow, the theme is Zen Ink", () => {
  const theme = followTheme({ file: "/no such folder/theme.json", onChange: () => {} });
  assert.deepEqual(theme.colors(), themeColors({}));
});
