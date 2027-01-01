import net from "node:net";
import { serverError } from "./server-link.mjs";

const HEADER_BYTES = 9;
const CREDIT = 1;
/** What a frame of a stream holds: terminal output, or as JSON whose viewer sets the terminal's size. */
export const FRAMES = { data: 0, sizedBy: 8 };

/**
 * Attaches to a terminal with `params`, and answers how to `close` the stream. `onFrame` gets each frame's `kind` and `payload`, and `onEnd` the error
 * that ended it, once. The reply to the attach itself is not a frame, and goes to `onReply`.
 */
export function openStream(socketPath, params, { onFrame, onEnd, onReply = () => {} }) {
  const socket = net.connect(socketPath);
  let left = Buffer.alloc(0);
  let isFramed = false;
  let isOver = false;
  const end = (error) => {
    if (isOver) return;
    isOver = true;
    socket.destroy();
    onEnd(error);
  };
  socket.on("error", end);
  socket.on("close", () => end(serverError("disconnected", "ZenTerm Server disconnected")));
  socket.write(`${request(0, "hello", { framed: true })}\n`);
  socket.on("data", (bytes) => {
    left = Buffer.concat([left, bytes]);
    if (!isFramed) {
      const line = left.indexOf("\n");
      if (line === -1) return;
      left = left.subarray(line + 1);
      isFramed = true;
      socket.write(frame(0, FRAMES.data, Buffer.from(request(1, "terminal.attach", params))));
    }
    for (let next = firstFrame(left); next && !isOver; next = firstFrame(left)) {
      left = left.subarray(next.size);
      if (next.channel === 0) {
        const { error, result } = JSON.parse(next.payload);
        if (error) end(serverError(error.data?.kind ?? "server", error.message));
        else onReply(result);
        continue;
      }
      if (next.kind === FRAMES.data) socket.write(frame(next.channel, CREDIT, count(next.payload.length)));
      onFrame(next);
    }
  });
  return {
    close() {
      isOver = true;
      socket.destroy();
    },
  };
}

function request(id, method, params) {
  return JSON.stringify({ jsonrpc: "2.0", id, method, params });
}

function count(bytes) {
  const payload = Buffer.alloc(4);
  payload.writeUInt32LE(bytes);
  return payload;
}

function frame(channel, kind, payload) {
  const header = Buffer.alloc(HEADER_BYTES);
  header.writeUInt32LE(channel, 0);
  header[4] = kind;
  header.writeUInt32LE(payload.length, 5);
  return Buffer.concat([header, payload]);
}

function firstFrame(bytes) {
  if (bytes.length < HEADER_BYTES) return null;
  const size = HEADER_BYTES + bytes.readUInt32LE(5);
  if (bytes.length < size) return null;
  return { channel: bytes.readUInt32LE(0), kind: bytes[4], payload: bytes.subarray(HEADER_BYTES, size), size };
}
