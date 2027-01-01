import { mkdir, readFile, rename, writeFile } from "node:fs/promises";
import path from "node:path";

const PRIVATE = { mode: 0o600 };

/** The text in `file`, which only you can read. When there is none, it is made with `make` and kept. */
export async function keptText(file, make) {
  try {
    return await readFile(file, "utf8");
  } catch (error) {
    if (error.code !== "ENOENT") throw error;
  }
  const text = make();
  await makeFolder(file);
  await writeFile(file, text, { ...PRIVATE, flag: "wx" });
  return text;
}

/** Replaces the text in `file` in one step, so a crash leaves the old text or the new. */
export async function replaceText(file, text) {
  await makeFolder(file);
  await writeFile(`${file}.new`, text, PRIVATE);
  await rename(`${file}.new`, file);
}

function makeFolder(file) {
  return mkdir(path.dirname(file), { recursive: true, mode: 0o700 });
}
