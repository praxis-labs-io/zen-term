import { createHmac, createPrivateKey, sign } from "node:crypto";
import { readdir, readFile } from "node:fs/promises";
import http2 from "node:http2";
import path from "node:path";
import { checkPrivate } from "../kept-file.mjs";

/** Where Apple takes alerts for an app that Xcode put on the phone. One from the App Store has another address. */
const SANDBOX = "https://api.sandbox.push.apple.com";
const APP = "com.drucial.ZenTerm.companion";
const KEY_FILE = /^AuthKey_([A-Z0-9]{10})\.p8$/;
const TEAM = /^[A-Z0-9]{10}$/;
// Apple refuses a token older than an hour, and one made less than 20 minutes after the last.
const TOKEN_MS = 45 * 60 * 1000;
const GIVE_UP_MS = 15_000;
const GONE = new Set(["Unregistered", "BadDeviceToken", "DeviceTokenNotForTopic"]);

/** The push key in `folder`, under the name Apple gave its file, or null without one. Throws when someone else can open it. */
export async function appleKey(folder) {
  const files = await readdir(folder).catch(() => []);
  const found = files.filter((file) => KEY_FILE.test(file));
  if (found.length === 0) return null;
  if (found.length > 1) throw new Error(`${folder} holds more than one push key. Keep the one you use.`);
  const file = path.join(folder, found[0]);
  await checkPrivate(file);
  const pem = await readFile(file, "utf8");
  return { id: KEY_FILE.exec(found[0])[1], key: createPrivateKey(pem) };
}

/** What stands for a terminal in a message Apple can read. The app works it out from the token and the address too. */
export function alertID(token, address) {
  return createHmac("sha256", token).update(address).digest("hex");
}

/** The message for one alert. Without an `agent`, a tap opens the list. */
export function appMessage({ title, subtitle, body, agent }) {
  return JSON.stringify({ aps: { alert: { title, subtitle, body }, sound: "default" }, ...(agent && { agent }) });
}

/**
 * `send(device, message, { ttl, agent })` to the app on one phone. A newer alert for one `agent` replaces the older. It
 * never rejects. It answers the `outcome`: `accepted`, `gone` for a phone to forget, or `failed` with `why`.
 */
export function createAppSender({ id, key, team, origin = SANDBOX, now = Date.now }) {
  if (!TEAM.test(team ?? "")) throw new Error("--apple-team takes the 10 characters of your Apple team's ID");
  let token = null;
  const authorization = () => {
    if (!token || now() - token.madeAt >= TOKEN_MS) token = { madeAt: now(), text: signed({ id, key, team, now }) };
    return `bearer ${token.text}`;
  };
  return async function send(device, message, { ttl, agent }) {
    const headers = {
      ":method": "POST",
      ":path": `/3/device/${device}`,
      authorization: authorization(),
      "apns-topic": APP,
      "apns-push-type": "alert",
      "apns-priority": "10",
      "apns-expiration": String(Math.floor(now() / 1000) + ttl),
      ...(agent && { "apns-collapse-id": agent }),
    };
    try {
      const { status, reason } = await post(origin, headers, message);
      if (status === 200) return { outcome: "accepted" };
      return GONE.has(reason) ? { outcome: "gone" } : { outcome: "failed", why: reason ?? `HTTP ${status}` };
    } catch (error) {
      return { outcome: "failed", why: error.cause?.code ?? error.code ?? error.message };
    }
  };
}

function signed({ id, key, team, now }) {
  const unsigned = [{ alg: "ES256", kid: id }, { iss: team, iat: Math.floor(now() / 1000) }]
    .map((part) => Buffer.from(JSON.stringify(part)).toString("base64url"))
    .join(".");
  return `${unsigned}.${sign("sha256", Buffer.from(unsigned), { key, dsaEncoding: "ieee-p1363" }).toString("base64url")}`;
}

function post(origin, headers, body) {
  return new Promise((resolve, reject) => {
    const session = http2.connect(origin);
    const fail = (error) => {
      session.destroy();
      reject(error);
    };
    session.on("error", fail);
    const request = session.request(headers);
    request.setTimeout(GIVE_UP_MS, () => fail(new Error("Apple did not answer")));
    let status = 0;
    let answer = "";
    request.setEncoding("utf8");
    request.on("response", (response) => { status = response[":status"]; });
    request.on("data", (chunk) => { answer += chunk; });
    request.on("error", fail);
    request.on("end", () => {
      session.close();
      resolve({ status, reason: reasonIn(answer) });
    });
    request.end(body);
  });
}

function reasonIn(answer) {
  try {
    return JSON.parse(answer).reason ?? null;
  } catch {
    return null;
  }
}
