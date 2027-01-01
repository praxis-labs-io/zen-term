const STATE_WORDS = {
  blocked: "Blocked",
  error: "Failed",
  done: "Done",
  working: "Working",
  unknown: "No Status",
  idle: "Idle",
};
const ASK_WORDS = { permission: "Permission", question: "Question", auth: "Login" };

/** The words a row shows. `mark` names its dot, or is null for a row without one, and its age counts from `since`. */
export function rowText(row) {
  const { kind, state, failed, offline } = row;
  const words = [offline ? "Offline" : STATE_WORDS[state], failed && (failed.exitCode ? `Exit ${failed.exitCode}` : `Signal ${failed.signal}`)].filter(Boolean);
  return {
    mark: offline ? "offline" : failed ? "failed" : state,
    word: words.join(" · "),
    note: row.asks ? asked(row.asks) : state === "error" ? row.message : "",
    since: failed?.at ?? row.stateSince ?? (kind === "agent" ? null : row.startedAt),
  };
}

function asked({ kind, message }) {
  return [ASK_WORDS[kind], message].filter(Boolean).join(": ");
}
