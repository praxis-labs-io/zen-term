const MOST = 300;

/**
 * `tell(alert)` words an alert of the rule's and gives it to `notify`. One for a finished turn waits for `lastWords(address)`,
 * and is dropped when the agent has news of its own by then.
 */
export function createTeller({ lastWords, notify }) {
  const newest = new Map();
  return async function tell(alert) {
    const { address, title, state, place } = alert;
    newest.set(address, alert);
    const detail = state === "Done" ? await lastWords(address) : alert.detail;
    if (newest.get(address) !== alert) return;
    const head = [state, place].filter(Boolean).join(" · ");
    const body = detail?.length > MOST ? `${detail.slice(0, MOST)}…` : detail;
    await notify(body ? { address, title, subtitle: head, body } : { address, title, body: head });
  };
}
