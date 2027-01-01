import { execFile } from "node:child_process";
import { promisify } from "node:util";

const run = promisify(execFile);

/** This Mac's name on its tailnet and the login it is signed in with, from the Tailscale CLI. */
export async function readTailnet(status = () => run("tailscale", ["status", "--json"])) {
  const { BackendState: state, CertDomains: domains, Self: self, User: users } = JSON.parse((await status()).stdout);
  if (state !== "Running") throw new Error("Tailscale is not connected on this Mac");
  if (!domains?.length) throw new Error("HTTPS is off for this tailnet. Turn it on in the Tailscale admin console.");
  const login = users?.[self.UserID]?.LoginName;
  if (!login || self.Tags?.length) throw new Error("This Mac is not signed in to Tailscale as a person");
  return { host: self.DNSName.replace(/\.$/, ""), login };
}
