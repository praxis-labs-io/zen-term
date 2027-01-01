import { execFile } from "node:child_process";

const THIS_MAC = "this-mac";

/**
 * The name and icon a person gave each machine in ZenTerm, by the machine's key, read from the app's settings in `domain`.
 * `machines` have the server's `id` and `name`. One without either is left out.
 */
export async function machineLooks(domain, machines, run = runWith) {
  const settings = await run("defaults", ["export", domain, "-"], "").catch(() => "");
  if (!settings) return new Map();
  const read = async ([key, id]) => {
    const look = await run("plutil", ["-extract", `machineAppearance\\.${id}`, "json", "-o", "-", "-"], settings).then(JSON.parse).catch(() => null);
    return look && [key, { name: look.name ?? "", icon: look.icon ?? "" }];
  };
  const looks = await Promise.all([["", THIS_MAC], ...machines.map(({ id, name }) => [name, id])].map(read));
  return new Map(looks.filter(Boolean));
}

function runWith(program, args, input) {
  return new Promise((resolve, reject) => {
    execFile(program, args, { maxBuffer: 16 * 1024 * 1024 }, (error, text) => (error ? reject(error) : resolve(text))).stdin.end(input);
  });
}
