// Backticks after a fence of backticks make it code within a line.
const FENCE = /^\s*(```+(?!.*`)|~~~+)/;
const HEADING = /^#{1,6}\s+(.*)$/;
const RULE = /^\s*([-*_])(?:\s*\1){2,}\s*$/;
const ITEM = /^(\s*)([-*+]|\d+[.)])\s+(.*)$/;
const QUOTE = /^>\s?(.*)$/;
const TABLE_ROW = /^\s*\|.*\|\s*$/;
const TABLE_EDGE = /^\s*\|(?:\s*:?-+:?\s*\|)+\s*$/;
const DEEPEST = 3;

/**
 * An agent's Markdown as blocks for a narrow screen, in order. `kind` is `text`, `heading`, `item`, `quote` or `code`. An
 * item has a `marker` and a `depth`. All but code can hold inline Markdown. A table's row becomes a text block that names
 * its columns.
 */
export function markdownBlocks(markdown) {
  const blocks = [];
  const lines = markdown.replaceAll("\r\n", "\n").split("\n");
  let open = null;
  const add = (block) => blocks.push((open = block));
  for (let index = 0; index < lines.length; index += 1) {
    const line = lines[index];
    const fence = FENCE.exec(line)?.[1];
    if (fence) {
      const end = lines.findIndex((other, at) => at > index && closes(other.trim(), fence));
      const last = end === -1 ? lines.length : end;
      blocks.push({ kind: "code", text: outdented(lines.slice(index + 1, last)) });
      open = null;
      index = last;
    } else if (!line.trim() || RULE.test(line)) {
      open = null;
    } else if (TABLE_ROW.test(line) && TABLE_EDGE.test(lines[index + 1] ?? "")) {
      const length = lines.slice(index + 2).findIndex((other) => !TABLE_ROW.test(other));
      const last = length === -1 ? lines.length : index + 2 + length;
      blocks.push(...rows(cells(line), lines.slice(index + 2, last).map(cells)));
      open = null;
      index = last - 1;
    } else if (HEADING.test(line)) {
      blocks.push({ kind: "heading", text: HEADING.exec(line)[1] });
      open = null;
    } else if (ITEM.test(line)) {
      const [, indent, marker, text] = ITEM.exec(line);
      const depth = Math.min(Math.floor(indent.length / 2), DEEPEST);
      add({ kind: "item", marker: /\d/.test(marker) ? marker : "•", depth, text });
    } else if (QUOTE.test(line)) {
      const [, text] = QUOTE.exec(line);
      if (open?.kind === "quote") open.text += `\n${text}`;
      else add({ kind: "quote", text });
    } else if (open) {
      open.text += open.kind === "text" ? `\n${line.trim()}` : ` ${line.trim()}`;
    } else {
      add({ kind: "text", text: line.trim() });
    }
  }
  return blocks;
}

function closes(line, fence) {
  return line.startsWith(fence) && !line.replaceAll(fence[0], "");
}

function rows(names, body) {
  return body.map(([first = "", ...others]) => {
    const facts = others.map((value, index) => (value && names.length > 2 && names[index + 1] ? `${names[index + 1]}: ${value}` : value));
    return { kind: "text", text: [first && `**${first.replaceAll("**", "")}**`, ...facts].filter(Boolean).join("\n") };
  });
}

function cells(line) {
  return line.trim().slice(1, -1).split(/(?<!\\)\|/).map((cell) => cell.trim().replaceAll("\\|", "|"));
}

function outdented(lines) {
  const indent = Math.min(...lines.filter((line) => line.trim()).map((line) => line.search(/\S/)));
  return lines.map((line) => line.slice(Number.isFinite(indent) ? indent : 0)).join("\n");
}
