// Shows the code the iPhone app connects with: this Mac's tailnet address and the token. `--state` is the bridge's own.
import { readFile } from "node:fs/promises";
import { homedir } from "node:os";
import path from "node:path";
import { parseArgs } from "node:util";
import { checkPrivate } from "./kept-file.mjs";
import { drawnCode, qrCode } from "./qr-code.mjs";
import { readTailnet } from "./tailnet.mjs";

const { values: options } = parseArgs({
  options: { state: { type: "string", default: path.join(homedir(), ".local/state/zenterm-companion") } },
});
const tokenFile = path.join(options.state, "token");
await checkPrivate(options.state);
await checkPrivate(tokenFile);
const token = (await readFile(tokenFile, "utf8")).trim();
const { host } = await readTailnet();
console.log(drawnCode(qrCode(JSON.stringify({ address: `https://${host}`, token }))));
console.log("\nScan it in ZenTerm on your phone. It gives your shell to whoever scans it, so close it after.");
