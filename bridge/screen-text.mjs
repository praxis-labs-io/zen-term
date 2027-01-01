const PRIVATE_GLYPHS = /\p{Co}\p{M}*/gu;
const EMOJI_BY_CHOICE = /(?=\p{Extended_Pictographic})\P{Emoji_Presentation}(?!\uFE0F)/gu;
const RULE = /^\s*[─━═╌┄┈╭╮╰╯┌┐└┘-]{8,}\s*$/;
const LONG_DASH = /([─━═╌┄┈])\1{7,}/g;
const TABLE = /[┬┼┴├┤╦╬╩╠╣┳╋┻┣┫]|[│┃║].*[│┃║].*[│┃║]/;
const BOX_SIDES = /^(\s*)[│┃║](.*)[│┃║]\s*$/;
const PADDING = /(\S)\s{6,}(?=\S)/g;
const DEEPEST_INDENT = 8;

/**
 * A terminal's screen as lines a phone can show. A `text` line wraps, starting `indent` columns in. A `rule` is cut at the
 * edge. A `table` keeps its columns, so it scrolls sideways.
 */
export function screenLines(text) {
  const lines = [];
  for (const raw of text.split("\n")) {
    const line = readable(raw);
    const last = lines.at(-1);
    if (!line.trim()) {
      if (last && last.kind !== "blank") lines.push({ kind: "blank", text: "" });
    } else if (TABLE.test(line)) {
      if (last?.kind === "table") last.text += `\n${line}`;
      else lines.push({ kind: "table", text: line });
    } else if (RULE.test(line)) {
      lines.push({ kind: "rule", text: line.trim() });
    } else {
      lines.push(wrapping(line));
    }
  }
  if (lines.at(-1)?.kind === "blank") lines.pop();
  return lines;
}

function readable(line) {
  return withoutReordering(line.replace(PRIVATE_GLYPHS, " ")).replace(EMOJI_BY_CHOICE, "$&\uFE0E");
}

/** Text with each character that reorders what is around it made visible, so a command reads as it runs. */
export function withoutReordering(text) {
  return text.replace(/\p{Bidi_Control}/gu, "\uFFFD");
}

function wrapping(line) {
  const unboxed = line.replace(BOX_SIDES, "$1 $2").replace(LONG_DASH, "$1$1$1").replace(PADDING, "$1  ").trimEnd();
  const text = unboxed.trimStart();
  return { kind: "text", text, indent: Math.min(unboxed.length - text.length, DEEPEST_INDENT) };
}
