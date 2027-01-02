import assert from "node:assert/strict";
import { access, readFile } from "node:fs/promises";
import { test } from "node:test";
import { ICON_MARKS, programIcon } from "../program-icons.mjs";

const processIcon = new URL("../../apps/macos/Sources/ZenTerm/UI/ProcessIcon.swift", import.meta.url);
const icons = new URL("../../core/assets/icons/", import.meta.url);
const markOf = (terminal) => programIcon(terminal).mark;

test("every program has the mark and colors ZenTerm gives it", async () => {
  const source = await readFile(processIcon, "utf8");
  const tables = source.slice(source.indexOf("private static let agents:"), source.indexOf("private static let byProgram"));
  const row = /\(\s*\[([^\]]+)\],\s*(?:(?:brand|artwork|kind)\("[^"]+", "([^"]+)"(?:, 0x([0-9A-F]{6}))?(?:, 0x([0-9A-F]{6}))?|(shell|unknownAgent))/g;
  const rows = [...tables.matchAll(row)];
  assert.equal(rows.length, tables.match(/\(\s*\["/g).length);
  for (const [, names, mark, fill, glyph, shared] of rows) {
    const wanted = { mark: mark ?? { shell: "terminal", unknownAgent: "bot" }[shared] };
    if (fill) wanted.fill = `#${fill.toLowerCase()}`;
    if (glyph) wanted.glyph = `#${glyph.toLowerCase()}`;
    for (const [, name] of names.matchAll(/"([^"]+)"/g)) assert.deepEqual(programIcon({ argv: [name] }), wanted, name);
  }
});

test("every mark has its file", async () => {
  for (const mark of ICON_MARKS) await access(new URL(`${mark}.svg`, icons));
});

test("an agent shows its own mark, whatever runs it", () => {
  assert.equal(markOf({ app: "claude-code", argv: ["/usr/lib/claude-code/claude"] }), "claude");
  assert.equal(markOf({ app: "pi", argv: ["pi", ""], name: "node" }), "pi-agent");
  assert.equal(markOf({ app: "codex" }), "openai");
  assert.equal(markOf({ app: "somebody-new", argv: ["node"] }), "bot");
});

test("a process shows the script it runs, else its program, else the terminal", () => {
  assert.equal(markOf({ argv: ["/usr/bin/node", "--no-warnings", "/opt/bin/pnpm", "dev"] }), "pnpm");
  assert.equal(markOf({ argv: ["/usr/bin/node", "start.mjs"] }), "nodedotjs");
  assert.equal(markOf({ argv: ["python3.12", "-I", "-u"] }), "python");
  assert.equal(markOf({ argv: ["npm start --port 1 https://example.com", "", ""], name: "node" }), "nodedotjs");
  assert.equal(markOf({ argv: ["-zsh"] }), "terminal");
  assert.equal(markOf({ argv: ["zen-octo"], name: "zen-octo" }), "terminal");
  assert.equal(markOf({ name: "zsh" }), "terminal");
});
