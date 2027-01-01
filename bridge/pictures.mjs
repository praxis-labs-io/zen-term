import { randomBytes } from "node:crypto";
import { mkdir, readdir, stat, unlink, writeFile } from "node:fs/promises";
import path from "node:path";
import { serverError } from "./server-link.mjs";

const NAME = /^picture-[0-9a-f]{16}\.jpg$/;
const JPEG = Buffer.from([0xff, 0xd8, 0xff]);
const KEPT_MS = 30 * 24 * 60 * 60 * 1000;

/** How many bytes one picture may have. */
export const MAX_PICTURE_BYTES = 8 * 1024 * 1024;

/** Whether all of `text` is the path of a picture `createPictures` kept. */
export function isPicturePath(text) {
  return path.isAbsolute(text) && !text.includes("\n") && NAME.test(path.basename(text));
}

/**
 * The pictures a phone sent, as files in `folder` that an agent on this Mac can open. `keep(bytes)` answers a JPEG's name,
 * and lets go of those older than 30 days. `inText(request)` is an action's request with its `pictures` as paths at the end
 * of its text, and refuses a name it never gave.
 */
export function createPictures({ folder, now = Date.now }) {
  return {
    async keep(bytes) {
      if (!bytes.subarray(0, JPEG.length).equals(JPEG)) throw serverError("invalid", "Send a JPEG picture");
      await mkdir(folder, { recursive: true, mode: 0o700 });
      await letGoOfOld();
      const name = `picture-${randomBytes(8).toString("hex")}.jpg`;
      await writeFile(path.join(folder, name), bytes, { mode: 0o600, flag: "wx" });
      return name;
    },
    inText({ pictures, ...request }) {
      if (pictures === undefined) return request;
      const { action, terminal, text = "" } = request;
      const isKnown = Array.isArray(pictures) && pictures.every((name) => typeof name === "string" && NAME.test(name));
      if (!isKnown || typeof text !== "string") throw serverError("invalid", "Unknown picture");
      if (action !== "message" || String(terminal).includes("/")) throw serverError("invalid", "A picture goes with a message to an agent on this Mac");
      return { ...request, text: [text.trim(), ...pictures.map((name) => path.join(folder, name))].filter(Boolean).join("\n") };
    },
  };

  async function letGoOfOld() {
    for (const name of (await readdir(folder)).filter((each) => NAME.test(each))) {
      await letGoIfOld(path.join(folder, name)).catch((error) => {
        if (error.code !== "ENOENT") throw error;
      });
    }
  }

  async function letGoIfOld(file) {
    const { mtimeMs } = await stat(file);
    if (now() - mtimeMs > KEPT_MS) await unlink(file);
  }
}
