import { paintedRows } from "./painted.mjs";
import { claudeInput, inputBox } from "./screen.mjs";

/**
 * `call`, with the prompt Claude Code suggests moved out of the text of `terminal.read`, to `suggestion`. It stands in the
 * input box as text does, and only its dim style says that nobody typed it. `paint(terminal)` reads a screen with its styles.
 */
export function withoutSuggestions(call, paint) {
  return async (method, params, ...rest) => {
    const answer = await call(method, params, ...rest);
    if (method !== "terminal.read" || !claudeInput(answer.text)) return answer;
    const styled = await paint(params.terminal).catch(() => "");
    const input = claudeInput(answer.text);
    return isSuggestion(styled, input) ? { ...answer, text: withEmptyBox(answer.text), suggestion: input.split(/\s*\n\s*/).join(" ") } : answer;
  };
}

/** Whether the input box in `styled` holds `text` and all of it is dim, apart from the one cell the cursor covers. */
function isSuggestion(styled, text) {
  const rows = paintedRows(styled);
  const plain = rows.map((row) => row.map((piece) => piece.text).join("")).join("\n");
  const box = inputBox(plain);
  if (!box || claudeInput(plain) !== text) return false;
  const cells = cellsOf(rows).slice(plain.split("\n").slice(0, box.top + 1).join("\n").length + 1);
  const typed = cells.slice(0, plain.split("\n").slice(box.top + 1, box.bottom).join("\n").length).slice(1);
  const seen = typed.filter(({ character }) => character.trim());
  const uncovered = seen[0]?.isInverse ? seen.slice(1) : seen;
  return uncovered.length > 0 && uncovered.every(({ isDim }) => isDim);
}

function withEmptyBox(text) {
  const { top, bottom } = inputBox(text);
  const lines = text.split("\n");
  return [...lines.slice(0, top + 1), "❯", ...lines.slice(bottom)].join("\n");
}

function cellsOf(rows) {
  const end = { character: "\n" };
  return rows.flatMap((row, index) => [...(index ? [end] : []), ...row.flatMap(({ text, style }) => Array.from({ length: text.length }, (_, at) => ({ character: text[at], ...style })))]);
}
