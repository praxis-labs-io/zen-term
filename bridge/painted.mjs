const CODES = /\x1b(?:\[([\d;:]*)m|\[[\d;:<=>?!]*[ -/]*[@-~]|\][^\x07\x1b]*(?:\x07|\x1b\\)|_[^\x1b]*\x1b\\|[78cH])/g;
const ALTERNATE_SCREEN = "\x1b[?1049h";
const PLAIN = { ink: null, fill: null, isBold: false, isDim: false, isUnderlined: false, isInverse: false, isHidden: false };
const ON = { 1: "isBold", 2: "isDim", 4: "isUnderlined", 7: "isInverse", 8: "isHidden" };
const OFF = { 22: ["isBold", "isDim"], 24: ["isUnderlined"], 27: ["isInverse"], 28: ["isHidden"], 39: ["ink"], 49: ["fill"] };

/** Whether a painted screen is a full-screen program's, which scrolls nothing away. */
export function isFullScreen(paint) {
  return paint.includes(ALTERNATE_SCREEN);
}

/**
 * The rows of a painted screen, each as pieces of `text` with one `style`. A color is a palette number, `#rrggbb`, or null for
 * the terminal's own.
 */
export function paintedRows(paint) {
  let style = PLAIN;
  return paint.split(ALTERNATE_SCREEN).at(-1).split(/\r?\n/).map((line) => {
    const pieces = [];
    let from = 0;
    const add = (text) => text && pieces.push({ text, style });
    for (const code of line.matchAll(CODES)) {
      add(line.slice(from, code.index));
      if (code[1] !== undefined) style = restyled(style, code[1]);
      from = code.index + code[0].length;
    }
    add(line.slice(from));
    return pieces;
  });
}

function restyled(before, codes) {
  const style = { ...before };
  const parts = codes.split(";");
  for (let index = 0; index < parts.length; index += 1) {
    const [code, ...within] = parts[index].split(":").map(Number);
    if (code === 38 || code === 48 || code === 58) {
      const own = within.length > 0;
      const isTrue = Number(own ? within[0] : parts[index + 1]) === 2;
      const numbers = own ? within.slice(isTrue ? -3 : -1) : parts.slice(index + 2, index + (isTrue ? 5 : 3)).map(Number);
      if (code !== 58) style[code === 38 ? "ink" : "fill"] = isTrue ? hex(numbers) : numbers[0];
      if (!own) index += isTrue ? 4 : 2;
    } else if (code === 0) Object.assign(style, PLAIN);
    else if (ON[code]) style[ON[code]] = within[0] !== 0;
    else if (OFF[code]) for (const name of OFF[code]) style[name] = PLAIN[name];
    else if (code >= 30 && code <= 37) style.ink = code - 30;
    else if (code >= 40 && code <= 47) style.fill = code - 40;
    else if (code >= 90 && code <= 97) style.ink = code - 82;
    else if (code >= 100 && code <= 107) style.fill = code - 92;
  }
  return style;
}

function hex(channels) {
  return `#${channels.map((channel) => channel.toString(16).padStart(2, "0")).join("")}`;
}
