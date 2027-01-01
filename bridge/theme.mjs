import { createHash } from "node:crypto";
import fs from "node:fs";
import path from "node:path";

const ZEN_INK = {
  background: "#0a0d14",
  foreground: "#dce3ee",
  accent: "#6ee6b8",
  ansi: [
    "#161b26", "#f2707a", "#6ee6b8", "#ebc17a", "#6e9bff", "#b58cff", "#5cc8e0", "#c3ccda",
    "#4a5468", "#ff8c94", "#97f0cf", "#f7d594", "#93b4ff", "#c9a8ff", "#82d9ec", "#f1f5fb",
  ],
};
const HEX = /^#[0-9a-f]{6}$/i;
const LIGHT_FILL = 0.7;
const INKS = {
  subtle: { strength: 0.725, lightContrast: 7 },
  muted: { strength: 0.53, lightContrast: 4.5 },
  faint: { strength: 0.41, lightContrast: 3 },
};

/**
 * ZenTerm's theme, read again when ZenTerm writes `file`. `onChange` runs when a color differs. Without the file's folder,
 * as on Linux, where ZenTerm writes none, it stays Zen Ink.
 */
export function followTheme({ file, onChange, read = fs.readFileSync, watch = fs.watch }) {
  const readNow = () => {
    const now = published(file, read);
    return { ...themeColors(now), terminal: terminalColors(now) };
  };
  let theme = readNow();
  const follow = () => {
    const now = readNow();
    if (JSON.stringify(now) === JSON.stringify(theme)) return;
    theme = now;
    onChange();
  };
  try {
    watch(path.dirname(file), follow);
  } catch (error) {
    if (error.code !== "ENOENT") throw error;
  }
  return {
    colors: () => ({ dark: theme.dark, colors: theme.colors }),
    terminal: () => theme.terminal,
    id: () => createHash("sha256").update(JSON.stringify(theme)).digest("hex").slice(0, 12),
  };
}

function published(file, read) {
  try {
    return JSON.parse(read(file, "utf8")) ?? {};
  } catch {
    return {};
  }
}

/** A published theme's colors by name, and whether it is `dark`. A color it lacks, or that is not `#rrggbb`, is Zen Ink's. */
export function themeColors(theme) {
  const { background, foreground, palette } = terminalColors(theme);
  const ansi = (slot) => palette[slot];
  const accent = color(theme.accent, ZEN_INK.accent);
  const light = theme.dark === false;
  const ink = (level) => mixed(foreground, background, inkStrength(level, { foreground, background, light }));
  const fill = (alpha) => mixed(foreground, background, light ? alpha * LIGHT_FILL : alpha);
  return {
    dark: !light,
    colors: {
      background,
      raised: light ? mixed("#ffffff", background, 0.7) : mixed(foreground, background, 0.08),
      ink: foreground,
      "ink-subtle": ink("subtle"),
      "ink-muted": ink("muted"),
      "ink-faint": ink("faint"),
      fill: fill(0.07),
      "fill-active": fill(0.14),
      hairline: mixed(foreground, background, 0.1),
      accent,
      "on-accent": contrast(background, accent) >= contrast(foreground, accent) ? background : foreground,
      blocked: ansi(1),
      working: ansi(3),
      done: ansi(4),
      failed: ansi(1),
      added: ansi(2),
      removed: ansi(1),
    },
  };
}

/** What a published theme draws a terminal with: its own two colors, and a `palette` of the first 16. */
export function terminalColors(theme) {
  return {
    background: color(theme.background, ZEN_INK.background),
    foreground: color(theme.foreground, ZEN_INK.foreground),
    palette: ZEN_INK.ansi.map((fallback, slot) => color(theme.ansi?.[slot], fallback)),
  };
}

function color(value, fallback) {
  return HEX.test(value) ? value : fallback;
}

function inkStrength(level, { foreground, background, light }) {
  const { strength, lightContrast } = INKS[level];
  if (!light) return strength;
  for (let percent = Math.ceil(strength * 100); percent < 100; percent++) {
    if (contrast(mixed(foreground, background, percent / 100), background) >= lightContrast) return percent / 100;
  }
  return 1;
}

/** `over` laid on `under`, as strong as `strength` says. */
export function mixed(over, under, strength) {
  const [top, bottom] = [channels(over), channels(under)];
  const mix = top.map((channel, index) => Math.round(channel * strength + bottom[index] * (1 - strength)));
  return `#${mix.map((channel) => channel.toString(16).padStart(2, "0")).join("")}`;
}

function contrast(one, other) {
  const [low, high] = [luminance(one), luminance(other)].sort((a, b) => a - b);
  return (high + 0.05) / (low + 0.05);
}

function luminance(color) {
  const [red, green, blue] = channels(color).map((channel) => {
    const value = channel / 255;
    return value <= 0.04045 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4;
  });
  return 0.2126 * red + 0.7152 * green + 0.0722 * blue;
}

function channels(color) {
  return [1, 3, 5].map((at) => Number.parseInt(color.slice(at, at + 2), 16));
}
