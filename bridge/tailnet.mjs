import { execFile } from "node:child_process";
import { promisify } from "node:util";

const run = promisify(execFile);
// Its status lists every computer on the tailnet, which passes Node's own limit of 1 MB on a large one.
const ROOM = { maxBuffer: 64 * 1024 * 1024 };
const IS_LINUX = process.platform === "linux";
const START = IS_LINUX ? "sudo systemctl start tailscaled" : "open -a Tailscale";
const CHANGE = IS_LINUX ? "sudo tailscale" : "tailscale";

/** What the Tailscale CLI answers to `args`, as `stdout`. Throws the step to take when it is missing or cannot answer. */
export async function askTailscale(...args) {
  try {
    return await run("tailscale", args, ROOM);
  } catch (error) {
    if (error.code !== "ENOENT") {
      const why = error.stderr?.trim() || error.message;
      throw new Error(`Tailscale did not answer: ${why}\n  If it is not running, start it: ${START}`, { cause: error });
    }
    const onMac = IS_LINUX ? "" : ", and its command line tool from the app's settings";
    throw new Error(`There is no \`tailscale\` command here. Install Tailscale${onMac}: https://tailscale.com/download`, { cause: error });
  }
}

/** This computer's name on its tailnet and the login it is signed in with. Throws the step to take when it has none. */
export async function readTailnet(status = () => askTailscale("status", "--json")) {
  const { BackendState: state, CertDomains: domains, Self: self, User: users } = JSON.parse((await status()).stdout);
  if (state !== "Running") throw new Error(`Tailscale is not connected. Connect it, and sign in if it asks: ${CHANGE} up`);
  if (!domains?.length) throw new Error("HTTPS is off for your tailnet. Turn it on under HTTPS Certificates: https://login.tailscale.com/admin/dns");
  const login = users?.[self.UserID]?.LoginName;
  if (!login || self.Tags?.length) throw new Error(`This computer is not signed in to Tailscale as a person. Sign in with the login your phone uses: ${CHANGE} login`);
  return { host: self.DNSName.replace(/\.$/, ""), login };
}
