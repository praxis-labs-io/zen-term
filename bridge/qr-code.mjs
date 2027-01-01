// The two tables of the QR standard for its lowest error correction, by version. Version 20 holds 858 bytes.
const CHECK_BYTES = [0, 7, 10, 15, 20, 26, 18, 20, 24, 30, 18, 20, 24, 26, 30, 22, 24, 28, 30, 28, 28];
const BLOCKS = [0, 1, 1, 1, 1, 1, 2, 2, 2, 2, 4, 4, 4, 4, 4, 6, 6, 6, 6, 7, 8];
const LOWEST_CORRECTION = 1;
// Every mask reads back. The standard picks one by how even it looks, and a random token is even under any.
const MASK = 0;
const isMasked = (x, y) => (x + y) % 2 === 0;
const QUIET = 3;

/** `text` as a QR code's rows of modules, true for a dark one. Throws when it is too long for one. */
export function qrCode(text) {
  const bytes = Buffer.from(text, "utf8");
  const version = CHECK_BYTES.findIndex((_, at) => at > 0 && headerBits(at) + bytes.length * 8 <= dataBytes(at) * 8);
  if (version < 0) throw new Error("That is too long for a QR code.");
  const rows = fixedModules(version);
  const bits = codewords(bytes, version).flatMap((byte) => bitsOf(byte, 8));
  for (const [x, y] of dataOrder(rows.length)) {
    if (rows[y][x] === null) rows[y][x] = (bits.shift() === 1) !== isMasked(x, y);
  }
  return rows;
}

/** A QR code for a terminal, two modules to a character, black on white in any theme. */
export function drawnCode(rows) {
  const side = rows.length + QUIET * 2;
  const shade = (x, y) => (rows[y - QUIET]?.[x - QUIET] ? "0;0;0" : "255;255;255");
  const lines = [];
  for (let y = 0; y < side; y += 2) {
    const cells = Array.from({ length: side }, (_, x) => `\x1b[38;2;${shade(x, y)};48;2;${shade(x, y + 1)}m▀`);
    lines.push(`${cells.join("")}\x1b[0m`);
  }
  return lines.join("\n");
}

const headerBits = (version) => 4 + countBits(version);
const countBits = (version) => (version < 10 ? 8 : 16);
const dataBytes = (version) => allBytes(version) - CHECK_BYTES[version] * BLOCKS[version];
const bitsOf = (value, length) => Array.from({ length }, (_, at) => (value >> (length - 1 - at)) & 1);

function allBytes(version) {
  const marks = markPlaces(version).length;
  const markModules = marks ? (25 * marks - 10) * marks - 55 : 0;
  return Math.floor(((16 * version + 128) * version + 64 - markModules - (version >= 7 ? 36 : 0)) / 8);
}

function markPlaces(version) {
  if (version === 1) return [];
  const count = Math.floor(version / 7) + 2;
  const step = Math.ceil((version * 4 + 4) / (count * 2 - 2)) * 2;
  const last = version * 4 + 10;
  return [6, ...Array.from({ length: count - 1 }, (_, at) => last - step * (count - 2 - at))];
}

function codewords(bytes, version) {
  const room = dataBytes(version);
  const bits = [...bitsOf(0b0100, 4), ...bitsOf(bytes.length, countBits(version)), ...[...bytes].flatMap((byte) => bitsOf(byte, 8))];
  bits.push(...Array(Math.min(4, room * 8 - bits.length)).fill(0));
  const data = [];
  for (let at = 0; at < bits.length; at += 8) data.push(Number.parseInt(bits.slice(at, at + 8).join("").padEnd(8, "0"), 2));
  for (let pad = 0xec; data.length < room; pad ^= 0xec ^ 0x11) data.push(pad);

  const count = BLOCKS[version];
  const short = Math.floor(room / count);
  const shortBlocks = count - (room % count);
  const blocks = Array.from({ length: count }, (_, at) => {
    const from = at * short + Math.max(0, at - shortBlocks);
    return data.slice(from, from + short + (at < shortBlocks ? 0 : 1));
  });
  return [...interleaved(blocks), ...interleaved(blocks.map((block) => checkBytes(block, CHECK_BYTES[version])))];
}

function interleaved(blocks) {
  const longest = Math.max(...blocks.map(({ length }) => length));
  return Array.from({ length: longest }, (_, at) => blocks.flatMap((block) => block.slice(at, at + 1))).flat();
}

// Reed-Solomon: the remainder of the block over a divisor of `length` terms, in the field the standard names.
function checkBytes(block, length) {
  let divisor = [...Array(length - 1).fill(0), 1];
  for (let term = 0, root = 1; term < length; term++, root = product(root, 2)) {
    divisor = divisor.map((value, at) => product(value, root) ^ (divisor[at + 1] ?? 0));
  }
  return block.reduce((rest, byte) => {
    const factor = byte ^ rest[0];
    return divisor.map((value, at) => (rest[at + 1] ?? 0) ^ product(value, factor));
  }, Array(length).fill(0));
}

function product(one, other) {
  let result = 0;
  for (let bit = 7; bit >= 0; bit--) result = (result << 1) ^ ((result >> 7) * 0x11d) ^ (((other >> bit) & 1) * one);
  return result;
}

function fixedModules(version) {
  const side = version * 4 + 17;
  const rows = Array.from({ length: side }, () => Array(side).fill(null));
  const place = (x, y, dark) => {
    if (rows[y]?.[x] !== undefined) rows[y][x] = Boolean(dark);
  };
  const square = (centerX, centerY, reach, isDark) => {
    for (let y = -reach; y <= reach; y++) {
      for (let x = -reach; x <= reach; x++) place(centerX + x, centerY + y, isDark(Math.max(Math.abs(x), Math.abs(y))));
    }
  };
  for (let at = 0; at < side; at++) {
    place(6, at, at % 2 === 0);
    place(at, 6, at % 2 === 0);
  }
  const places = markPlaces(version);
  const isCorner = (x, y) => (x === 6 && y === 6) || (x === 6 && y === side - 7) || (x === side - 7 && y === 6);
  for (const x of places) for (const y of places) if (!isCorner(x, y)) square(x, y, 2, (ring) => ring !== 1);
  for (const [x, y] of [[3, 3], [side - 4, 3], [3, side - 4]]) square(x, y, 4, (ring) => ring !== 2 && ring !== 4);

  const format = withRemainder((LOWEST_CORRECTION << 3) | MASK, 10, 0x537) ^ 0x5412;
  const besideTopLeft = [0, 1, 2, 3, 4, 5, 7, 8];
  for (let bit = 0; bit < 15; bit++) {
    const dark = (format >> bit) & 1;
    if (bit < 8) place(8, besideTopLeft[bit], dark);
    else place(bit === 8 ? 7 : 14 - bit, 8, dark);
    if (bit < 8) place(side - 1 - bit, 8, dark);
    else place(8, side - 15 + bit, dark);
  }
  place(8, side - 8, true);
  if (version >= 7) {
    const named = withRemainder(version, 12, 0x1f25);
    for (let bit = 0; bit < 18; bit++) {
      const [along, across] = [side - 11 + (bit % 3), Math.floor(bit / 3)];
      place(along, across, (named >> bit) & 1);
      place(across, along, (named >> bit) & 1);
    }
  }
  return rows;
}

function withRemainder(value, length, divisor) {
  let rest = value;
  for (let step = 0; step < length; step++) rest = (rest << 1) ^ ((rest >> (length - 1)) * divisor);
  return (value << length) | rest;
}

// Up and down in columns of two from the right, past the column the timing marks fill.
function* dataOrder(side) {
  for (let right = side - 1, isUp = true; right > 0; right -= 2, isUp = !isUp) {
    if (right === 6) right = 5;
    for (let step = 0; step < side; step++) {
      const y = isUp ? side - 1 - step : step;
      yield [right, y];
      yield [right - 1, y];
    }
  }
}
