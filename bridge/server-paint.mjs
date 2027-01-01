import { serverError } from "./server-link.mjs";
import { FRAMES, openStream } from "./server-stream.mjs";

// The server cuts a long paint into chunks of 64 KB, or 16 KB on a shared link.
const CHUNK_BYTES = 16 * 1024;
const GIVE_UP_MS = 3_000;

// The server joins a wrapped line's rows for a viewer as wide as the terminal, and no terminal is this narrow.
const NO_TERMINALS_WIDTH = 1;

/**
 * A terminal's screen with its styles, as the escape codes that set its size and paint it. It only watches: nothing is typed,
 * resized or seen.
 */
export function readPaint(socketPath, terminal) {
  return new Promise((resolve, reject) => {
    const painted = [];
    let size = "";
    const settle = (finish, value) => {
      clearTimeout(timer);
      stream.close();
      finish(value);
    };
    const timer = setTimeout(() => settle(reject, serverError("timed_out", "The screen's styles did not arrive")), GIVE_UP_MS);
    const stream = openStream(socketPath, { terminal, observe: true, cols: NO_TERMINALS_WIDTH, rows: 24 }, {
      onReply({ terminal: { cols, rows } }) {
        size = `\x1b[8;${rows};${cols}t`;
      },
      onFrame({ kind, payload }) {
        if (kind !== FRAMES.data) return;
        painted.push(payload);
        if (payload.length % CHUNK_BYTES !== 0) settle(resolve, size + Buffer.concat(painted).toString("utf8"));
      },
      onEnd: (error) => settle(reject, error),
    });
  });
}
