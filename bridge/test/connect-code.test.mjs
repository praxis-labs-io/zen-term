import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { chmod, mkdir, mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { drawnCode, qrCode } from "../qr-code.mjs";

const SCRIPT = fileURLToPath(new URL("../connect-code.mjs", import.meta.url));
const STATUS = { BackendState: "Running", CertDomains: ["mac.example.ts.net"], Self: { UserID: 1, DNSName: "mac.example.ts.net." }, User: { 1: { LoginName: "me@example.com" } } };

async function showCode(t, { mode = 0o600, folderMode = 0o700 } = {}) {
  const home = await mkdtemp(path.join(tmpdir(), "connect-code-"));
  t.after(() => rm(home, { recursive: true }));
  const usual = path.join(home, ".local/state/zenterm-companion");
  const own = path.join(home, "own");
  for (const folder of [usual, own]) {
    await mkdir(folder, { recursive: true, mode: 0o700 });
    await writeFile(path.join(folder, "token"), `token-in-${path.basename(folder)}\n`, { mode: 0o600 });
  }
  await chmod(path.join(own, "token"), mode);
  await chmod(own, folderMode);
  await mkdir(path.join(home, "bin"));
  await writeFile(path.join(home, "bin/tailscale"), `#!/bin/sh\necho '${JSON.stringify(STATUS)}'\n`, { mode: 0o700 });
  const run = (...more) => spawnSync(process.execPath, [SCRIPT, ...more], { encoding: "utf8", env: { HOME: home, PATH: `${home}/bin:/usr/bin:/bin` } });
  return { run, own };
}

test("the code holds the token of the bridge's own state folder", async (t) => {
  const { run, own } = await showCode(t);
  const code = (token) => drawnCode(qrCode(JSON.stringify({ address: "https://mac.example.ts.net", token })));
  assert.ok(run("--state", own).stdout.startsWith(code("token-in-own")));
  assert.ok(run().stdout.startsWith(code("token-in-zenterm-companion")));
});

for (const [name, modes] of [["token", { mode: 0o644 }], ["state folder", { folderMode: 0o755 }]]) {
  test(`no code is shown when others can open the ${name}`, async (t) => {
    const { run, own } = await showCode(t, modes);
    const { status, stdout, stderr } = run("--state", own);
    assert.equal(status, 1);
    assert.equal(stdout, "");
    assert.match(stderr, /Other users can open/);
  });
}
