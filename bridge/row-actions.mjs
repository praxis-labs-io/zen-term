const NAMES_SHOWN = 3;

/**
 * What a person may do to a row from a phone, as its `actions`: press a `key`, send `text` as a `message` or as a `reply`
 * that turns a prompt down first, add a `picture` to a message, `stop` it, `end` it. `endWarning` says what ending it stops, among `rows`, and `refusal`
 * why it takes nothing.
 */
export function rowActions(row, rows) {
  const { kind, state, readsPassword, machineName } = row;
  const isLive = !row.failed && !row.offline;
  const open = isLive && !readsPassword;
  const isAgent = kind === "agent";
  const mayWait = state === "blocked" || state === "unknown";
  return {
    actions: {
      key: open && mayWait,
      text: open && isAgent ? textAction(row) : null,
      // A picture is a file on this Mac.
      picture: open && isAgent && !row.machine && textAction(row) === "message",
      stop: open && (!isAgent || mayWait || state === "working"),
      end: open,
    },
    endWarning: open ? endWarning(row, rows) : "",
    refusal: isLive && readsPassword ? `This program asks for a password. Enter it at ${machineName}.` : "",
  };
}

function textAction({ state, takesReply }) {
  if (state !== "blocked") return "message";
  return takesReply ? "reply" : null;
}

function endWarning({ address, name, machineName }, rows) {
  const names = endsWith(address, rows);
  const more = names.length - NAMES_SHOWN;
  const stops = `This stops ${name} on ${machineName}.`;
  return names.length
    ? `${stops} It also stops what it started: ${names.slice(0, NAMES_SHOWN).join(", ")}${more > 0 ? ` and ${more} more` : ""}.`
    : stops;
}

function endsWith(address, rows) {
  const children = rows.filter((row) => row.parent === address && row.endsWithParent && !row.failed);
  return children.flatMap((row) => [row.name, ...endsWith(row.address, rows)]);
}
