import { appMessage } from "./apple-app.mjs";

const KEEP_FOR_S = 12 * 60 * 60;

/**
 * `notify(alert, to)` sends an alert to the phones in `to`, or to all, and never rejects. `agentID` stands for a terminal
 * in a message Apple can read. `log` gets how each send ended and how long it took.
 */
export function createNotifier({ send, agentID, phones, log, now = Date.now }) {
  return async function notify({ address, title, subtitle, body }, to = phones.all()) {
    const changedAt = now();
    const agent = address && agentID(address);
    const message = appMessage({ title, subtitle, body, agent });
    await Promise.all(
      to.map(async (phone) => {
        const { outcome, why } = await send(phone.device, message, { ttl: KEEP_FOR_S, agent });
        log({ outcome, why, ms: now() - changedAt });
        if (outcome !== "gone") return;
        await phones.remove(phone).catch((error) => console.error(`Phones: ${error.message}`));
      }),
    );
  };
}
