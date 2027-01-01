import { timingSafeEqual } from "node:crypto";

/**
 * Why a request is refused, as an HTTP status, or null when it may go on. Every request needs the token, and none may come
 * from a web page. One that came through Tailscale also needs `tailnet`'s host name and login.
 */
export function refusal(headers, { hosts, tailnet, token }) {
  if (isFromTailnet(headers, tailnet)) {
    if (headers.host !== tailnet?.host) return 421;
    if (headers["tailscale-user-login"] !== tailnet.login) return 403;
  } else if (!hosts.has(headers.host)) return 421;
  if (headers.origin !== undefined) return 403;
  if (!isToken(headers.authorization, token)) return 401;
  return null;
}

/** Tailscale Serve adds `x-forwarded-for` to every request it carries, so one without it came from this Mac. */
export function isFromTailnet(headers, tailnet) {
  return headers["x-forwarded-for"] !== undefined || (tailnet && headers.host === tailnet.host);
}

function isToken(authorization, token) {
  const given = Buffer.from(authorization ?? "");
  const wanted = Buffer.from(`Bearer ${token}`);
  return given.length === wanted.length && timingSafeEqual(given, wanted);
}
