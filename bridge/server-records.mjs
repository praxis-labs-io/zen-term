const isText = (value) => typeof value === "string";
const isNumber = (value) => typeof value === "number";
const isObject = (value) => typeof value === "object" && value !== null && !Array.isArray(value);
const maybe = (isRight) => (value) => value === undefined || value === null || isRight(value);
const listOf = (isRight) => (value) => Array.isArray(value) && value.every(isRight);
const mapOf = (isRight) => (value) => isObject(value) && Object.values(value).every(isRight);
const shaped = (fields) => (value) => isObject(value) && Object.entries(fields).every(([name, isRight]) => isRight(value[name]));

const isStatus = shaped({ state: maybe(isText), app: maybe(isText), kind: maybe(isText), msg: maybe(isText) });

/**
 * Whether what the server sent for a terminal has the types its schema gives, in the fields the bridge reads. The server
 * passes on what another machine says of its terminals without checking it.
 */
export const isTerminal = shaped({
  address: isText,
  state: isText,
  name: maybe(isText),
  title: maybe(isText),
  parent: maybe(isText),
  reason: maybe(isText),
  argv: maybe(listOf(isText)),
  labels: maybe(mapOf(isText)),
  foreground: maybe(shaped({ name: maybe(isText), argv: maybe(listOf(isText)) })),
  status: maybe(isStatus),
  records: maybe(mapOf(isStatus)),
  created_ms: maybe(isNumber),
  status_ms: maybe(isNumber),
  finished_ms: maybe(isNumber),
  exit_code: maybe(isNumber),
  signal: maybe(isNumber),
});

/** The same for a workspace in a machine's layout document. */
export const isWorkspace = shaped({
  key: isText,
  folder: isText,
  name: maybe(isText),
  pinnedName: maybe(isText),
  worktree: maybe(shaped({ parentTitle: isText, name: isText })),
});
