import { mkdir, readFile, rename, stat, writeFile } from "node:fs/promises";
import path from "node:path";

const PRIVATE = { mode: 0o600 };

/**
 * The text in `file`, which only you can read. When there is none, it is made with `make` and kept. Throws when someone
 * else owns or can open the file or its folder.
 */
export async function keptText(file, make) {
  await makeFolder(file);
  try {
    await checkPrivate(file);
    return await readFile(file, "utf8");
  } catch (error) {
    if (error.code !== "ENOENT") throw error;
  }
  const text = make();
  await writeFile(file, text, { ...PRIVATE, flag: "wx" });
  return text;
}

/** Replaces the text in `file` in one step, so a crash leaves the old text or the new. */
export async function replaceText(file, text) {
  await makeFolder(file);
  await writeFile(`${file}.new`, text, PRIVATE);
  await rename(`${file}.new`, file);
}

/** Throws unless you own `file`, or the folder it names, and nobody else on this Mac can open it. */
export async function checkPrivate(file) {
  const { uid, mode } = await stat(file);
  if (uid !== process.getuid()) throw new Error(`${file} belongs to another user. Delete it, or name another folder with --state.`);
  if (mode & 0o077) throw new Error(`Other users can open ${file}. Check that what it holds is yours, then run: chmod go= "${file}"`);
}

async function makeFolder(file) {
  const folder = path.dirname(file);
  await mkdir(folder, { recursive: true, mode: 0o700 });
  await checkPrivate(folder);
}
