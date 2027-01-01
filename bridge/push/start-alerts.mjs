import path from "node:path";
import { serverError } from "../server-link.mjs";
import { AlertRule } from "./alerts.mjs";
import { alertID, appleKey, createAppSender } from "./apple-app.mjs";
import { createNotifier } from "./notify.mjs";
import { openPhones } from "./phones.mjs";
import { createTeller } from "./tell.mjs";

const ALLOWED = { address: null, title: "ZenTerm", body: "Alerts are on." };

/** The push key in `folder`, which alerts need. Throws the step to take without one. */
export async function alertKey(folder) {
  const key = await appleKey(folder);
  if (!key) throw new Error(`${folder} holds no push key. Move the AuthKey_<id>.p8 file Apple gave you there, or start without --apple-team.`);
  return key;
}

/**
 * Alerts from this Mac's list to the phones that allow them, signed with the push key in `folder` from the Apple `team`.
 * `lastWords(address)` is what an agent said as it finished. Give `follow` every view, in order.
 */
export async function startAlerts({ folder, team, token, log, lastWords, origin }) {
  const key = await alertKey(folder);
  const send = createAppSender({ ...key, team, origin });
  const phones = await openPhones(path.join(folder, "phones.json"), token);
  const notify = createNotifier({ send, agentID: (address) => alertID(token, address), phones, log });
  const rule = new AlertRule();
  const tell = createTeller({ lastWords, notify });
  return {
    /** Keeps a phone, and sends a new one its first alert. */
    async allow(phone) {
      const isNew = await phones.add(phone).catch((error) => {
        throw serverError("invalid", error.message);
      });
      if (isNew) notify(ALLOWED, [phone]);
    },
    /** Forgets a phone, which is sent nothing more. */
    end: (phone) => phones.remove(phone),
    follow: (view) => rule.after(view).forEach(tell),
    /** Run once a phone has sent something to an agent, so that it hears of the end of that turn. */
    followTurn: (address) => rule.followTurn(address),
  };
}
