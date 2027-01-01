import { createHmac, randomBytes, timingSafeEqual } from "node:crypto";

const SECRET_BYTES = 32;
const CHALLENGE = /^[A-Za-z0-9+/]{43}=$/;
// Never kept, so a pass ends with the bridge that took it, and another program that got one on its port cannot use it.
const THIS_RUN = randomBytes(SECRET_BYTES).toString("base64");

/**
 * Why a request is refused, as an HTTP status, or null when it may go on. Every request needs the token or the pass made
 * from it for this run, and none may come from a web page. One that came through Tailscale also needs `tailnet`'s host
 * name and login.
 */
export function refusal(headers, access) {
  const refused = misplaced(headers, access);
  if (refused) return refused;
  const { token, run = THIS_RUN } = access;
  const keys = [token, keyed(token, "pass", run, headers.host)];
  return keys.filter((key) => isBearer(headers.authorization, key)).length ? null : 401;
}

/**
 * The headers that show an app this is its bridge, for the `zenterm-challenge` it sent: the run, and a proof that only the
 * token makes. Empty without a challenge, and for a request refused for more than its token.
 */
export function proof(headers, access) {
  const challenge = headers["zenterm-challenge"];
  if (!CHALLENGE.test(challenge ?? "") || misplaced(headers, access)) return {};
  const { token, run = THIS_RUN } = access;
  return { "zenterm-run": run, "zenterm-proof": keyed(token, "proof", run, headers.host, challenge) };
}

function misplaced(headers, { hosts, tailnet }) {
  if (isFromTailnet(headers, tailnet)) {
    if (headers.host !== tailnet?.host) return 421;
    if (headers["tailscale-user-login"] !== tailnet.login) return 403;
  } else if (!hosts.has(headers.host)) return 421;
  return headers.origin === undefined ? null : 403;
}

/** Tailscale Serve adds `x-forwarded-for` to every request it carries, so one without it came from this Mac. */
export function isFromTailnet(headers, tailnet) {
  return headers["x-forwarded-for"] !== undefined || (tailnet && headers.host === tailnet.host);
}

// No part can hold a line break, so no two lists of parts read the same.
function keyed(token, ...parts) {
  return createHmac("sha256", token).update(parts.join("\n")).digest("base64");
}

function isBearer(authorization, key) {
  const given = Buffer.from(authorization ?? "");
  const wanted = Buffer.from(`Bearer ${key}`);
  return given.length === wanted.length && timingSafeEqual(given, wanted);
}
