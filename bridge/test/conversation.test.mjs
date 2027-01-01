import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { appendFile, mkdir, mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import { test } from "node:test";
import { gunzipSync } from "node:zlib";
import { contextIn, conversation, createMessages } from "../conversation.mjs";
import { createQueue, queueIn } from "../queue.mjs";

const HUMAN = { kind: "human" };
/** Entries in a row, each the child of the one before unless it says otherwise. */
const thread = (...entries) => entries.map((entry, index) => ({ uuid: `u${index}`, parentUuid: index ? `u${index - 1}` : null, ...entry }));
const mine = (content, more) => ({ type: "user", origin: HUMAN, message: { content }, ...more });
const agent = (...content) => ({ type: "assistant", message: { content } });
const text = (words) => ({ type: "text", text: words });
const use = (name, input, id = name) => ({ type: "tool_use", id, name, input });
const result = (id, content = "", toolUseResult = {}) => ({ type: "user", toolUseResult, message: { content: [{ type: "tool_result", tool_use_id: id, content }] } });
const shown = (...entries) => conversation(thread(...entries)).map((item) => `${item.kind}: ${words(item)}`);
const words = ({ text, blocks }) => text ?? blocks.map((block) => block.text).join("\n");

test("it shows what the person wrote and what the agent said, and none of the rest", () => {
  const items = shown(
    mine("Move Icon Style"),
    { type: "user", isMeta: true, message: { content: "<system-reminder>private</system-reminder>" } },
    { type: "user", origin: { kind: "task-notification" }, message: { content: "<task-notification>x" } },
    { type: "system", subtype: "turn_duration" },
    agent({ type: "thinking", thinking: "private" }),
    { ...agent({ type: "thinking", thinking: "Looking at Settings." }), thinkingDisplay: "updates" },
    { ...agent({ type: "thinking", thinking: "" }), thinkingDisplay: "updates" },
    { ...agent(text("a helper's words")), isSidechain: true },
    { type: "api-request", uuid: undefined },
    agent(text("It is on the **Appearance** page.\n")),
  );
  assert.deepEqual(items, ["mine: Move Icon Style", "said: Looking at Settings.", "said: It is on the **Appearance** page."]);
});

test("a message sent while the agent works is the person's, and one from another pane is not", () => {
  const sent = (prompt, origin = HUMAN) => ({ type: "attachment", attachment: { type: "queued_command", prompt, origin } });
  const items = shown(
    mine('<zen from="tests" reply="t9">\nAll pass\n</zen>'),
    sent("And the tests"),
    sent([text("See this"), { type: "image" }]),
    sent("done", { kind: "task-notification" }),
    { type: "attachment", attachment: { type: "date", prompt: "today" } },
  );
  assert.deepEqual(items, ["note: Message from tests", "mine: And the tests", "mine: See this"]);
});

test("a picture is counted, and the mark Claude Code puts in the text for it is not shown", () => {
  const image = { type: "image" };
  const queued = { type: "queue-operation", operation: "enqueue", content: "[Image #4] Later", timestamp: "t" };
  const shown = conversation(thread(mine([{ type: "text", text: "[Image #1] [Image #2] Look" }, image, image]), mine([{ type: "text", text: "[Image #3]" }, image]), mine([image]), queued));
  assert.deepEqual(shown.map(({ text, pictures }) => [text, pictures]), [["Look", "2 pictures"], ["", "Picture"], ["", "Picture"], ["Later", "Picture"]]);
  assert.deepEqual(shown.map(({ pictureCount }) => pictureCount), [2, 1, 1, undefined], "a queued one is not in the transcript to fetch");
});

test("queued messages can be taken back until one waits with a picture, and are gone once they are", () => {
  const queue = (operation, content) => ({ type: "queue-operation", operation, content, timestamp: content, uuid: undefined });
  const offers = (...entries) => conversation(thread(...entries)).map(({ text, canTakeBack }) => [text, canTakeBack]);
  assert.deepEqual(offers(queue("enqueue", "One"), queue("enqueue", "Two")), [["One", true], ["Two", true]]);
  assert.deepEqual(offers(queue("enqueue", "One"), queue("enqueue", "[Image #1] Two")), [["One", false], ["Two", false]]);
  assert.deepEqual(offers(queue("enqueue", "One"), queue("enqueue", undefined)), [["One", false]]);
  assert.deepEqual(offers(queue("enqueue", "One"), queue("enqueue", "Two"), queue("popAll", "Two"), queue("popAll", "One")), []);
});

test("a message waits as queued until the agent takes it", () => {
  const queue = (operation, content, more) => ({ type: "queue-operation", operation, content, timestamp: "t", uuid: undefined, ...more });
  const taken = (prompt) => ({ type: "attachment", attachment: { type: "queued_command", prompt, origin: HUMAN } });
  const states = (...entries) => conversation(thread(...entries)).map(({ text, status }) => (status ? `${text} (${status})` : text));
  const waiting = [queue("enqueue", "<task-notification>x</task-notification>"), queue("enqueue", "One"), queue("enqueue", "Two"), queue("enqueue", undefined)];
  assert.deepEqual(states(mine("Hi"), ...waiting), ["Hi", "One (Queued)", "Two (Queued)"]);
  assert.deepEqual(states(mine("Hi"), ...waiting, queue("remove", "Two"), taken("Two")), ["Hi", "Two", "One (Queued)"]);
  assert.deepEqual(states(mine("Hi"), ...waiting, queue("dequeue"), queue("dequeue"), mine("One")), ["Hi", "One", "Two (Queued)"]);
  assert.deepEqual(states(queue("enqueue", "Two"), queue("remove", "One")), ["Two (Queued)"], "One was queued before these entries");
  assert.deepEqual(states(queue("enqueue", "One"), queue("enqueue", undefined), queue("remove", "[Image #1] Two")), ["One (Queued)"]);
  assert.deepEqual(states(queue("enqueue", "One"), queue("enqueue", "Two"), queue("remove", undefined)), ["Two (Queued)"]);
  const left = queueIn([queue("enqueue", "One"), queue("enqueue", "<zen from=\"tests\">Done: 3</zen>"), queue("remove", "<zen from=\"tests\">Done</zen>")]);
  assert.deepEqual(left.waiting.map(({ content }) => content), ["One"], "Claude Code can reword a tagged message before it takes it");
  assert.deepEqual(states(queue("enqueue", '<pasted_content id="a">\nlog\n</pasted_content>')), ["log (Queued)"]);
});

test("commands, pastes, interruptions, errors and summaries read as a person would say them", () => {
  const items = shown(
    { type: "user", isCompactSummary: true, message: { content: "This session is being continued" } },
    mine("<command-message>rip</command-message>\n<command-name>/rip</command-name>\n<command-args>the icon</command-args>"),
    mine("<command-name>/clear</command-name>"),
    mine('Fix this\n<pasted_content id="a1">\nError 7\n</pasted_content>'),
    { type: "user", message: { content: [text("[Request interrupted by user]")] } },
    { ...agent(text("Overloaded")), isApiErrorMessage: true },
  );
  assert.deepEqual(items, ["note: Earlier messages were summarized", "mine: /rip the icon", "mine: /clear", "mine: Fix this\nError 7", "note: Interrupted", "note: Overloaded"]);
});

test("a prompt written again takes the place of the first and of what came after it", () => {
  const items = shown(
    mine("One"), agent(text("First.")), mine("Tow"), agent(text("Tow what?")),
    mine("Two", { parentUuid: "u1" }), agent(text("Second.")),
  );
  assert.deepEqual(items, ["mine: One", "said: First.", "mine: Two", "said: Second."]);
});

test("a turn's end that hangs off an earlier step drops nothing", () => {
  const items = shown(
    mine("One"), agent(use("Read", { file_path: "/a/b.swift" })), result("Read"), agent(text("Read it.")),
    { type: "system" }, { type: "attachment", attachment: { type: "date" } }, mine("Two", { parentUuid: "u3" }),
  );
  assert.deepEqual(items, ["mine: One", "did: Read b.swift", "said: Read it.", "mine: Two"]);
});

test("steps taken at once are all shown, whichever ends first", () => {
  const items = shown(
    mine("One"), agent(use("Read", { file_path: "a" })), agent(use("Grep", { pattern: "b" })),
    { ...result("Read"), parentUuid: "u1" }, { ...result("Grep"), parentUuid: "u2" }, agent(text("Both.")),
  );
  assert.deepEqual(items, ["mine: One", "did: Read a, ran a search", "said: Both."]);
});

test("steps in a row are one line that counts them by what they did", () => {
  const line = (...steps) => {
    const [{ kind, icon, text: said }, ...more] = conversation(thread(...steps.map(([name, input], index) => agent(use(name, input, `c${index}`))), agent(text("."))));
    assert.deepEqual([kind, more.length], ["did", 1]);
    return [icon, said];
  };
  const edit = (file) => ["Edit", { file_path: `/a/${file}` }];
  assert.deepEqual(line(["Bash", { command: "rm -rf build", description: "Clean" }]), ["command", "Ran a command"]);
  assert.deepEqual(line(["Read", { file_path: "/a/b.swift" }], ["Bash", {}], ["Bash", {}], edit("c.swift")), ["edit", "Edited c.swift, ran 2 commands, read b.swift"]);
  assert.deepEqual(line(edit("a"), edit("a"), edit("b")), ["edit", "Edited 2 files"]);
  assert.deepEqual(line(["Grep", {}], ["WebSearch", {}], ["WebFetch", {}]), ["search", "Ran 2 searches, read a page"]);
  assert.deepEqual(line(["Agent", { description: "Review it" }]), ["agent", "Started a helper"]);
  assert.deepEqual(line(["Skill", { skill: "zen" }]), ["other", "Used the zen skill"]);
  assert.deepEqual(line(["mcp__linear__save_issue", {}]), ["other", "Used save issue"]);
  assert.deepEqual(line(["Skill", { skill: "zen" }], ["Skill", { skill: "zen" }], ["ToolSearch", {}]), ["other", "Used 2 tools"]);
  assert.deepEqual(line(["Edit", {}]), ["edit", "Edited a file"]);
});

test("a step that is not over shows the agent's own words for it, and no command", () => {
  const run = (id, description) => agent(use("Bash", { command: `secret ${id}`, description }, id));
  assert.deepEqual(shown(run("a"), result("a"), run("b", "Run the tests")), ["did: Ran a command", "did: Run the tests"]);
  assert.deepEqual(shown(run("a"), result("a"), run("b")), ["did: Ran a command"]);
  assert.deepEqual(shown(run("b")), []);
  assert.deepEqual(shown(run("a", "First"), run("b", "Second"), result("a")), ["did: Ran a command", "did: Second"]);
  assert.deepEqual(shown(run("a", "First"), mine("Stop")), ["did: Ran a command", "mine: Stop"]);
});

test("questions show what the person answered, and are not counted among other steps", () => {
  const questions = [{ question: "How long?", header: "Length" }, { question: "Which pages?", header: "Links" }, { question: "Anything else?", header: "Extra" }];
  const given = { answers: { "How long?": "Keep it all (Recommended)", "Which pages?": "Home (Recommended), Agents" } };
  const items = conversation(thread(agent(use("AskUserQuestion", { questions })), result("AskUserQuestion", "", given), agent(use("Read", { file_path: "e" })), result("Read")));
  assert.deepEqual([items[0].text, items[0].icon, items[0].answers], ["Asked 3 questions", "question", [
    { question: "Length", answer: "Keep it all" }, { question: "Links", answer: "Home, Agents" }, { question: "Extra", answer: "Not answered" },
  ]]);
  assert.equal(items[1].text, "Read e");
  const [turnedDown] = conversation(thread(agent(use("AskUserQuestion", { questions: questions.slice(0, 1) })), result("AskUserQuestion", "", "Error: turned down")));
  assert.deepEqual([turnedDown.text, turnedDown.answers], ["Asked a question", undefined]);
});

test("edits count the lines they changed once they are made", () => {
  const structuredPatch = [{ lines: [" same", "-old", "+new", "+more"] }, { lines: ["+end"] }];
  const edited = [agent(use("Edit", { file_path: "/a.swift" })), result("Edit", "ok", { structuredPatch })];
  const written = [agent(use("Write", { file_path: "/b.swift", content: "1\n2\n" })), result("Write", "ok", { structuredPatch: [] })];
  assert.deepEqual(shown(...edited), ["did: Edited a.swift +3 −1"]);
  assert.deepEqual(shown(...edited, ...written), ["did: Edited 2 files +5 −1"]);
  assert.deepEqual(shown(written[0], mine("Stop")), ["did: Edited b.swift", "mine: Stop"]);
});

test("a very long message is cut, and only the last items are sent", () => {
  assert.equal(conversation(thread(mine("a".repeat(20_000))))[0].text.length, 12_001);
  const many = thread(...Array.from({ length: 200 }, (_, index) => mine(`${index}`)));
  assert.deepEqual([conversation(many).length, conversation(many).at(-1).text], [60, "199"]);
});

test("the context is all the agent's last answer read and wrote, in words", () => {
  const used = (usage, more) => ({ type: "assistant", message: { usage, content: [] }, ...more });
  const last = { input_tokens: 4, cache_creation_input_tokens: 1_196, cache_read_input_tokens: 321_933, output_tokens: 2_688 };
  assert.equal(contextIn([used({ input_tokens: 9_000 }), used(last), used({ input_tokens: 5 }, { isSidechain: true }), agent(text("Hi"))]), "326K context");
  assert.deepEqual([40, 999_499, 999_500, 1_240_000].map((tokens) => contextIn([used({ input_tokens: tokens })])), ["1K context", "999K context", "1.0M context", "1.2M context"]);
  assert.equal(contextIn([mine("Hi"), agent(text("Hello."))]), null);
});

const SESSION = "0a1b2c3d-0000-4000-8000-000000000001";
async function claude(t, { pid = 71, sessionId = SESSION, startedAt, entries = thread(mine("Hi"), agent(text("Hello."))), record = {} } = {}) {
  const home = await mkdtemp(path.join(tmpdir(), "claude-"));
  t.after(() => rm(home, { recursive: true }));
  const folder = path.join(home, ".claude");
  const file = path.join(folder, "projects/-code-app", `${SESSION}.jsonl`);
  await mkdir(path.join(folder, "projects/-code-other"), { recursive: true });
  await mkdir(path.dirname(file));
  await mkdir(path.join(folder, "sessions"));
  await writeFile(path.join(folder, "sessions/71.json"), JSON.stringify({ pid, sessionId, startedAt }));
  await writeFile(file, entries.map((entry) => `${JSON.stringify(entry)}\n`).join(""));
  const asked = [];
  const looks = [];
  let isUp = true;
  // As a machine does: the program runs in the home folder, and the first 8 MB of what it writes are kept.
  const exec = ({ on, argv: [program, ...rest] }) => {
    if (!isUp || on !== "desk") throw new Error("offline");
    const { status, stdout } = spawnSync(program, rest, { cwd: home, maxBuffer: 32 * 1024 * 1024 });
    const kept = stdout.subarray(0, 8 * 1024 * 1024);
    looks.push({ on, bytes: kept.length && gunzipSync(kept).length });
    return { code: status, stdout: kept.toString("base64") };
  };
  const call = async (method, params) => {
    if (method === "machine.exec") return exec(params);
    asked.push([method, params.terminal]);
    return { status: { app: "claude-code" }, foreground: { pid: 71 }, ...record };
  };
  const messages = createMessages({ call, folder });
  return { queue: createQueue({ call, folder }), file, asked, looks, breakDown: () => (isUp = false), messages, texts: async (terminal = "t7") => (await messages(terminal))?.items.map(words) ?? null };
}

test("an agent's messages come from the transcript its process writes, and again when it grows", async (t) => {
  const { file, asked, messages, texts } = await claude(t);
  assert.deepEqual(await texts(), ["Hi", "Hello."]);
  assert.deepEqual(asked, [["terminal.get", "t7"]]);
  const { version } = await messages("t7");
  await appendFile(file, `${JSON.stringify({ type: "api-request" })}\n`);
  assert.equal((await messages("t7")).version, version);
  await appendFile(file, `${JSON.stringify({ ...mine("More"), uuid: "x", parentUuid: "u1" })}\n{"type":"user","mess`);
  assert.deepEqual(await texts(), ["Hi", "Hello.", "More"]);
  assert.notEqual((await messages("t7")).version, version);
});

test("an agent on another machine has the messages that machine keeps, and sends them again only when they grow", async (t) => {
  const { file, looks, texts } = await claude(t);
  assert.deepEqual(await texts("desk/t7"), ["Hi", "Hello."]);
  assert.deepEqual(await texts("desk/t7"), ["Hi", "Hello."]);
  const more = `${JSON.stringify({ ...mine("Möre"), uuid: "x", parentUuid: "u1" })}\n`;
  const inside = Buffer.from(more).indexOf("ö") + 1;
  await appendFile(file, Buffer.from(more).subarray(0, inside));
  assert.deepEqual(await texts("desk/t7"), ["Hi", "Hello."]);
  await appendFile(file, Buffer.from(more).subarray(inside));
  assert.deepEqual(await texts("desk/t7"), ["Hi", "Hello.", "Möre"]);
  const line = looks[1].bytes;
  assert.deepEqual(looks.map(({ on }) => on), Array(4).fill("desk"));
  assert.ok(looks[0].bytes > line + 100 && line < 70, "the first look gives the transcript, and the next one nothing");
  assert.equal(looks[2].bytes + looks[3].bytes, 2 * line + Buffer.byteLength(more), "only what came since is sent");
  for (const other of [{ pid: 70 }, { sessionId: `../../projects/-code-app/${SESSION}` }, { sessionId: SESSION.replace("1", "2") }])
    assert.equal(await (await claude(t, other)).texts("desk/t7"), null, JSON.stringify(other));
});

test("a machine that stops answering leaves the messages it gave, and one that cannot look has none", async (t) => {
  const { texts, breakDown } = await claude(t);
  assert.deepEqual(await texts("desk/t7"), ["Hi", "Hello."]);
  breakDown();
  assert.deepEqual(await texts("desk/t7"), ["Hi", "Hello."]);
  assert.equal(await texts("studio/t7"), null);
});

test("a terminal without a transcript has no messages", async (t) => {
  const { asked, texts } = await claude(t);
  assert.equal(await texts(null), null);
  assert.deepEqual(asked, []);
  for (const other of [
    { record: { status: { app: "codex" } } }, { record: { status: null } }, { record: { foreground: null } }, { record: { foreground: { pid: 72 } } },
    { pid: 70 }, { sessionId: `../../projects/-code-app/${SESSION}` }, { sessionId: SESSION.replace("1", "2") }, { entries: [{ type: "system" }] },
  ]) assert.equal(await (await claude(t, other)).texts(), null, JSON.stringify(other));
});

test("a message that waits is found however much came after it, here and on another machine", async (t) => {
  const queue = (operation, content, timestamp) => ({ type: "queue-operation", operation, content, timestamp });
  const long = Array.from({ length: 3 }, () => ({ type: "api-request", padding: "x".repeat(1024 * 1024) }));
  const agent = await claude(t, { entries: [queue("enqueue", "One", "1"), queue("enqueue", "Two", "2"), ...long, queue("dequeue"), queue("enqueue", "Three", "3")] });
  for (const terminal of ["t7", "desk/t7"]) assert.deepEqual((await agent.queue(terminal)).waiting.map(({ content }) => content), ["Two", "Three"], terminal);
  agent.breakDown();
  assert.equal(await agent.queue("studio/t7"), null);
});

test("a message left in the queue of a Claude Code that ended does not wait in the one that resumed it", async (t) => {
  const queue = (operation, content, timestamp) => ({ type: "queue-operation", operation, content, timestamp });
  const entries = [...thread(mine("Hi")), queue("enqueue", "Left", "2027-01-01T10:00:00.000Z"), queue("enqueue", "Now", "2027-01-01T12:00:00.000Z")];
  const agent = await claude(t, { startedAt: Date.parse("2027-01-01T11:00:00.000Z"), entries });
  for (const terminal of ["t7", "desk/t7"]) {
    assert.deepEqual((await agent.queue(terminal)).waiting.map(({ content }) => content), ["Now"], terminal);
    assert.deepEqual(await agent.texts(terminal), ["Hi", "Now"], terminal);
  }
});

test("a huge transcript is read from its end, back to enough messages", async (t) => {
  const padding = "x".repeat(1024 * 1024);
  const old = Array.from({ length: 12 }, () => ({ type: "api-request", padding }));
  const near = Array.from({ length: 3 }, () => ({ type: "api-request", padding }));
  const chat = Array.from({ length: 25 }, (_, index) => ({ ...mine(`m${index}`), uuid: `m${index}`, parentUuid: `m${index - 1}` }));
  const far = await claude(t, { entries: [{ ...mine("first"), uuid: "m-1" }, ...old, ...chat, ...near] });
  assert.deepEqual([(await far.texts()).length, (await far.texts())[0]], [25, "m0"]);
  const close = await claude(t, { entries: [{ ...mine("first"), uuid: "m-1" }, ...near, ...chat] });
  assert.equal((await close.texts())[0], "m0");
  const few = await claude(t, { entries: [{ ...mine("first"), uuid: "f" }, ...old, ...chat.slice(0, 3)] });
  assert.deepEqual(await few.texts(), ["m0", "m1", "m2"]);
  assert.deepEqual(await few.texts("desk/t7"), ["m0", "m1", "m2"]);
  const apart = await claude(t, { entries: [...chat.slice(0, 12), ...near, ...chat.slice(12)] });
  assert.deepEqual(await apart.texts("desk/t7"), chat.map(({ message }) => message.content));
  const sent = few.looks.reduce((sum, { bytes }) => sum + bytes, 0);
  assert.ok(sent < 8.1 * 1024 * 1024, `no part is sent twice: ${sent}`);
  assert.equal((await close.texts("desk/t7"))[0], "m0");
});
