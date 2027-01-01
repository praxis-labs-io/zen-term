// Shows the code the iPhone app connects with: this Mac's tailnet address and the token. `--state` is the bridge's own.
import { spawnSync } from "node:child_process";
import { readFile } from "node:fs/promises";
import { homedir } from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { parseArgs } from "node:util";
import { checkPrivate } from "./kept-file.mjs";
import { readTailnet } from "./tailnet.mjs";

const { values: options } = parseArgs({
  options: { state: { type: "string", default: path.join(homedir(), ".local/state/zenterm-companion") } },
});
const tokenFile = path.join(options.state, "token");
await checkPrivate(options.state);
await checkPrivate(tokenFile);
const token = (await readFile(tokenFile, "utf8")).trim();
const { host } = await readTailnet();
const { status } = spawnSync("swift", [fileURLToPath(new URL("qr-code.swift", import.meta.url))], {
  input: JSON.stringify({ address: `https://${host}`, token }),
  stdio: ["pipe", "inherit", "inherit"],
});
if (status === 0) console.log("\nScan it in ZenTerm on your phone. It gives your shell to whoever scans it, so close it after.");
process.exitCode = status ?? 1;
