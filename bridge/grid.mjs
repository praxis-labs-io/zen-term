import { isFullScreen, paintedRows } from "./painted.mjs";
import { mixed } from "./theme.mjs";

const DIM = 0.6;
const SIZE = /^\x1b\[8;\d+;(\d+)t/;
const STEPS = [0, 95, 135, 175, 215, 255];
const WIDE = /^(?:[\u1100-\u115f\u2e80-\u303e\u3041-\ua4cf\uac00-\ud7a3\uf900-\ufaff\ufe30-\ufe6f\uff00-\uff60\uffe0-\uffe6\u{20000}-\u{3fffd}]|\p{Emoji_Presentation}|.\ufe0f)/u;
const graphemes = new Intl.Segmenter("en", { granularity: "grapheme" });

/**
 * A full-screen program's screen for a phone to draw as it is, or null for any other. It is `columns` wide, as its terminal
 * is when `paint` begins with the size, as `readPaint` has it, and else as wide as its widest row. Each of its `rows`
 * holds runs of text that start at a `column` and are `width` columns wide, with the color of their `ink`, and of their `fill` where it is not the terminal's
 * own. Only the last character of a run can be two columns wide.
 */
export function screenGrid(paint, colors) {
  if (!isFullScreen(paint)) return null;
  const rows = paintedRows(paint).map((pieces) => runsIn(pieces, colors));
  const end = rows.findLastIndex((row) => row.length > 0);
  const columns = Math.max(Number(SIZE.exec(paint)?.[1] ?? 1), ...rows.flat().map(({ column, width }) => column + width));
  return { columns, rows: rows.slice(0, end + 1) };
}

function runsIn(pieces, colors) {
  const runs = [];
  let column = 0;
  for (const { text, style } of pieces) {
    const drawn = drawnStyle(style, colors);
    let run = null;
    for (const { segment } of graphemes.segment(text)) {
      const width = WIDE.test(segment) ? 2 : 1;
      if (!run) runs.push((run = { column, text: "", width: 0, ...drawn }));
      run.text += segment;
      run.width += width;
      column += width;
      if (width === 2) run = null;
    }
  }
  return runs.filter((run) => run.text.trim() || run.fill || run.isUnderlined);
}

function drawnStyle({ ink, fill, isBold, isDim, isUnderlined, isInverse, isHidden }, colors) {
  const own = { ink: colorOf(ink, colors) ?? colors.foreground, fill: colorOf(fill, colors) };
  const turned = isInverse ? { ink: own.fill ?? colors.background, fill: own.ink } : own;
  const under = turned.fill ?? colors.background;
  return {
    ink: isHidden ? under : isDim ? mixed(turned.ink, under, DIM) : turned.ink,
    ...(turned.fill && { fill: turned.fill }),
    ...(isBold && { isBold }),
    ...(isUnderlined && { isUnderlined }),
  };
}

function colorOf(color, { palette }) {
  if (typeof color !== "number") return color;
  if (color < 16) return palette[color];
  const channels = color < 232 ? [36, 6, 1].map((size) => STEPS[Math.floor((color - 16) / size) % 6]) : Array(3).fill(8 + (color - 232) * 10);
  return `#${channels.map((channel) => channel.toString(16).padStart(2, "0")).join("")}`;
}
