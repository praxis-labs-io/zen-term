import { createHash } from "node:crypto";
import { serverError } from "./server-link.mjs";

// Claude Code blinks this beside a tool call for as long as its prompt waits.
const BLINKING = /^(\s*)⏺/gm;
/** The time Claude Code has left before it turns its own prompt down, which ticks on screen for as long as it waits. */
export const TIME_LEFT = /(?<=\bblock\s+this\s+request\s+)in\s+\d+:\d\d(?!\d)/g;
/** The line above and below Claude Code's input box, and above its prompts. */
export const BOX_EDGE = /^─{3}.*─$/;
// Shown in an empty box, so it is not text a message would join.
const BOX_HINT = "Press up to edit queued messages";

/**
 * A terminal's screen as `text`, with the `mark` an answer to it carries. `suggestion` is the prompt the agent suggests, or
 * null.
 */
export async function readScreen(call, terminal) {
  if (typeof terminal !== "string" || !terminal) throw serverError("invalid", "Name a terminal");
  const { text, suggestion = null } = await call("terminal.read", { terminal, lines: 0 });
  const mark = createHash("sha256").update(text.replace(BLINKING, "$1 ").replace(TIME_LEFT, "")).digest("hex");
  return { text, suggestion, mark };
}

/** The text in Claude Code's input box, without its indent, or null while its screen shows no box to type a message in. */
export function claudeInput(text) {
  const box = inputBox(text);
  if (!box) return null;
  const [first, ...others] = box.lines;
  const typed = [first.slice(1).trimStart(), ...others.map((line) => line.replace(/^ {2}/, ""))].join("\n").trim();
  return typed === BOX_HINT ? "" : typed;
}

/** Where Claude Code's input box is: the lines of its `top` and `bottom` edge and those between, or null without one. */
export function inputBox(text) {
  const lines = text.split("\n").map((line) => line.trimEnd());
  const bottom = lines.findLastIndex((line) => BOX_EDGE.test(line));
  const top = lines.findLastIndex((line, index) => index < bottom && BOX_EDGE.test(line));
  const inside = top === -1 ? [] : lines.slice(top + 1, bottom);
  return inside[0]?.startsWith("❯") ? { top, bottom, lines: inside } : null;
}
