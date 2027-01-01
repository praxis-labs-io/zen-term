import { appendFile, readFile } from "node:fs/promises";

const SAME_VISIT_MS = 60_000;

/** Keeps when the app was opened and what it was used for, one JSON line each. It holds no names and no text. */
export function createUsageLog({ file, append = appendFile, now = Date.now }) {
  const visits = new Map();
  const write = (entry) =>
    append(file, `${JSON.stringify({ at: new Date(now()).toISOString(), ...entry })}\n`, { mode: 0o600 }).catch((error) =>
      console.error(`Usage log: ${error.message}`),
    );

  return {
    /** Answers what to run when the app goes. One that comes back within a minute is the same visit. */
    opened(from) {
      const visit = visits.get(from) ?? { open: 0, left: -Infinity };
      if (visit.open === 0 && now() - visit.left >= SAME_VISIT_MS) write({ kind: "open", from });
      visit.open += 1;
      visits.set(from, visit);
      return () => {
        visit.open -= 1;
        visit.left = now();
      };
    },
    /** `ms` is how long the action took to end. */
    acted: (from, action, result, ms) => write({ kind: "act", from, action, result, ms }),
    /** `ms` is how long Apple took to answer, from the change the alert is about. */
    alerted: ({ outcome, why, ms }) => write({ kind: "alert", result: outcome, ...(why && { why }), ms }),
  };
}

/** Whether a phone has ever opened the app, by the log kept in `file`. */
export async function hasPhoneOpened(file) {
  const text = await readFile(file, "utf8").catch(() => "");
  return text.includes('"kind":"open","from":"phone"');
}
