import { gunzipSync } from "node:zlib";

const EXEC_SECONDS = 5;
const MOST_HELD_BYTES = 16 * 1024 * 1024;
const MOST_HELD = 4;
const MOST_ANSWERED_BYTES = MOST_HELD_BYTES + 1024;
// Runs in the home folder. It answers nothing without a transcript, or a line with the session, the file's size, where the
// bytes after it start and when the process did. Given a session and how much of it is held, it gives what came since, else the last bytes.
const SCRIPT = `
pid=$1 held=$2 end=$3 length=$4 stop=$5
session=".claude/sessions/$pid.json"
grep -q "\\"pid\\":$pid[,}]" "$session" 2>/dev/null || exit 0
id=$(sed -n 's/.*"sessionId":"\\([0-9a-f-]\\{36\\}\\)".*/\\1/p' "$session")
[ -n "$id" ] || exit 0
started=$(sed -n 's/.*"startedAt":\\([0-9]*\\).*/\\1/p' "$session")
for file in .claude/projects/*/"$id.jsonl"; do [ -f "$file" ] && break; done
[ -f "$file" ] || exit 0
size=$(($(wc -c < "$file")))
start=$((size > length ? size - length : 0))
[ "$id" = "$held" ] && [ "$size" -ge "$end" ] && start=$end
{ echo "$id $size $start $started"; tail -c "+$((start + 1))" "$file" | head -c "$((\${stop:-$size} - start))"; } | gzip -1
`;

/**
 * `look({ machine, pid }, length, known)`: at least the last `length` bytes of the transcript that process writes on that
 * machine, as `{ version, size, startedAt, bytes }`. It answers `{ isKnown }` for the version that is `known`, null without a
 * transcript, and `{ isAway }` when the machine does not say. It keeps what it got, and asks only for the rest.
 */
export function createRemoteLook(call) {
  const held = new Map();

  return async function look({ machine, pid }, length, known) {
    const key = `${machine} ${pid}`;
    const before = held.get(key);
    const end = before && before.from + before.bytes.length;
    const late = await run(machine, [pid, before?.id ?? "", end ?? 0, length, ""]);
    if (late?.isUnreadable) held.delete(key);
    if (!late?.id) return late;
    const isMore = late.id === before?.id && late.start === end;
    let now = isMore ? { ...before, bytes: Buffer.concat([before.bytes, late.bytes]) } : { id: late.id, from: late.start, bytes: late.bytes };
    if (now.from > 0 && now.bytes.length < length) {
      const early = await run(machine, [pid, "", 0, length, now.from]);
      if (early?.id === now.id && early.start + early.bytes.length === now.from) now = { ...now, from: early.start, bytes: Buffer.concat([early.bytes, now.bytes]) };
    }
    const extra = Math.max(0, now.bytes.length - MOST_HELD_BYTES);
    held.delete(key);
    if (held.size === MOST_HELD) held.delete(held.keys().next().value);
    held.set(key, { ...now, from: now.from + extra, bytes: now.bytes.subarray(extra) });
    const version = `${late.id} ${late.size}`;
    return version === known ? { isKnown: true } : { version, size: late.size, startedAt: late.startedAt, bytes: now.bytes };
  };

  async function run(machine, values) {
    const argv = ["sh", "-c", SCRIPT, "sh", ...values.map(String)];
    const answer = await call("machine.exec", { on: machine, argv, timeout: EXEC_SECONDS }, (EXEC_SECONDS + 2) * 1000).catch(() => null);
    if (answer?.code !== 0) return { isAway: true };
    if (!answer.stdout) return null;
    const output = unzipped(answer.stdout);
    if (!output) return { isAway: true, isUnreadable: true };
    const line = output.indexOf("\n");
    const [id, size, start, started] = output.toString("utf8", 0, line).split(" ");
    return { id, size: Number(size), start: Number(start), startedAt: Number(started), bytes: output.subarray(line + 1) };
  }
}

function unzipped(text) {
  try {
    return gunzipSync(Buffer.from(text, "base64"), { maxOutputLength: MOST_ANSWERED_BYTES });
  } catch {
    return null;
  }
}
