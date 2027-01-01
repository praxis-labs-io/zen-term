import { serverError } from "./server-link.mjs";
import { FRAMES, openStream } from "./server-stream.mjs";

const FORGOTTEN_MS = 6_000;
const QUIET_MS = 150;
const REDRAWN_MS = 1_200;
/** The viewer typed in last sets a terminal's size, and the tap that asks for it counts as typing. */
const TYPED_JUST_NOW = { resumed: true, typed_ms_ago: 0, size_owner: true };
const LIMITS = { columns: [20, 300], rows: [5, 200] };

/**
 * Lends a phone's size to the terminals it shows, so their programs draw for it. `hold(terminal, size)` takes `columns` and
 * `rows`, and answers once the program has drawn, whether the phone's size holds. It holds for 6 seconds, so the phone asks
 * again while it looks. Without a size it ends at once. It ends too when someone types at the Mac, which has its own size
 * back then. `colors` are what the terminal says its colors are meanwhile.
 */
export function createFitting({ socketPath, colors, open = openStream }) {
  const held = new Map();

  function release(terminal) {
    const viewer = held.get(terminal);
    held.delete(terminal);
    clearTimeout(viewer?.forgetting);
    viewer?.stream.close();
  }

  function take(terminal, { columns, rows }) {
    const viewer = { columns, rows, isLost: false, lastOutput: Date.now() };
    const { foreground, background, palette } = colors();
    viewer.drawn = new Promise((resolve) => {
      const lose = () => {
        viewer.isLost = true;
        resolve();
      };
      const display = { fg: foreground, bg: background, palette };
      viewer.stream = open(socketPath, { terminal, ...TYPED_JUST_NOW, cols: columns, rows, display }, {
        onFrame({ kind, payload }) {
          viewer.lastOutput = Date.now();
          if (kind === FRAMES.sizedBy && !isOwn(JSON.parse(payload))) lose();
        },
        onEnd: lose,
      });
      whenQuiet(viewer).then(resolve);
    });
    held.set(terminal, viewer);
    return viewer;
  }

  return {
    async hold(terminal, size) {
      if (!size) {
        release(terminal);
        return false;
      }
      check(size);
      const before = held.get(terminal);
      if (before && (before.columns !== size.columns || before.rows !== size.rows)) release(terminal);
      const viewer = held.get(terminal) ?? take(terminal, size);
      clearTimeout(viewer.forgetting);
      viewer.forgetting = setTimeout(() => release(terminal), FORGOTTEN_MS);
      viewer.forgetting.unref();
      await viewer.drawn;
      if (viewer.isLost && held.get(terminal) === viewer) release(terminal);
      return !viewer.isLost;
    },
  };
}

function isOwn(owner) {
  return !("machine" in owner) && !owner.nobody;
}

function check(size) {
  for (const [name, [least, most]] of Object.entries(LIMITS)) {
    if (!Number.isInteger(size[name]) || size[name] < least || size[name] > most) throw serverError("invalid", "That size is not one a terminal can have");
  }
}

async function whenQuiet(viewer) {
  const until = Date.now() + REDRAWN_MS;
  const pause = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
  await pause(QUIET_MS);
  while (!viewer.isLost && Date.now() < until && Date.now() - viewer.lastOutput < QUIET_MS) await pause(QUIET_MS / 3);
}
