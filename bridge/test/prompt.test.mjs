import assert from "node:assert/strict";
import { test } from "node:test";
import { promptOn } from "../prompt.mjs";

const EDGE = "─".repeat(60);
const RULE = "╌".repeat(60);
const FOOTER = " tab to amend · ctrl+x r to report unwanted prompt · esc to cancel";
const COMMAND = `⏺ Bash(mkdir -p out)

${EDGE}
 Bash command
 Write recent commits to a file and count lines

${RULE}
 │ mkdir -p /tmp/demo/out && git log --since=2.weeks >
 │  /tmp/demo/out/commits.txt
${RULE}

 Do you want to proceed?
 ❯ 1. Yes
   2. Yes, and don't ask again for mkdir -p /tmp/demo/out and git log * commands in
      /code/app
   3. Yes, and switch to auto mode · auto mode handles these prompts for you
   4. No

${FOOTER}

`;
const QUESTION = `❯ Ask me one question
${EDGE}
  Ask · Color
  Which color: red or blue?

  ❯ 1. Red
       Choose red.
    2. Blue
       Choose blue.
    3. Type something else

  ↑/↓ to navigate · enter to select · esc to cancel`;

const TABS = `❯ Ask me three questions
${EDGE}
  Ask  Length ✔   After release   Links   Submit
  │ The guide has a table of the setup steps and four
  │
  │ shortcuts. How does that length feel?

  ❯ 1. Keep it all (Recommended)
       It matches what you
       asked for.
    2. Drop the shortcuts
       Another page has them.
    3. Type something else

  ↑/↓ to navigate · ←/→ to switch · enter to select · esc to cancel`;
const SEVERAL = `❯ Ask me one question
${EDGE}
  Ask · Links
  Which pages should link to it?

  ❯ 1. [ ] Home
           The home page.
    2. [✔] Agents (Recommended)
           The Agents page.
    3. [ ] Type something else
       Submit

  ↑/↓ to navigate · space to toggle · esc to cancel`;
const ANSWERS = `❯ Ask me three questions
${EDGE}
  Ask  Length ✔   After release   Links ✔   Submit
  Length:         Keep it all (Recommended)
  After release:  Not answered
  Links:          Home, Agents, Shortcuts, and a page whose name
                  goes on

  ❯ 1. Submit answers
    2. Cancel

  ↑/↓ to navigate · ←/→ to switch · enter to select · esc to cancel`;
const choice = (key, label, detail = "", more = {}) => ({ key, label, detail, isMain: false, isRecommended: false, ...more });

test("a permission prompt gives the command it would run and the key for each choice", () => {
  assert.deepEqual(promptOn(COMMAND), {
    title: "Run this command?",
    about: "Write recent commits to a file and count lines",
    body: "mkdir -p /tmp/demo/out && git log --since=2.weeks >\n /tmp/demo/out/commits.txt",
    isWhole: true,
    isQuestion: false,
    choices: [
      choice("1", "Yes", "", { isMain: true }),
      choice("2", "Yes, and don't ask again for mkdir -p /tmp/demo/out and git log * commands in /code/app"),
      choice("3", "Yes, and switch to auto mode", "auto mode handles these prompts for you"),
      choice("4", "No"),
    ],
    onward: null,
    above: "⏺ Bash(mkdir -p out)\n",
  });
});

test("a question gives its options, and not the one that opens a text field", () => {
  assert.deepEqual(promptOn(QUESTION), {
    title: "Which color: red or blue?",
    about: "",
    body: "",
    progress: "",
    isWhole: true,
    isQuestion: true,
    choices: [choice("1", "Red", "Choose red."), choice("2", "Blue", "Choose blue.")],
    onward: null,
    above: "❯ Ask me one question",
  });
  assert.equal(promptOn(QUESTION.replace("red or blue?", "red,\n  or blue?")).title, "Which color: red, or blue?");
});

test("one of several questions counts the answers, and its words have no bar from the screen in them", () => {
  const { title, progress, choices } = promptOn(TABS);
  assert.equal(title, "The guide has a table of the setup steps and four shortcuts. How does that length feel?");
  assert.equal(progress, "1 of 3 answered");
  assert.deepEqual(choices, [
    choice("1", "Keep it all", "It matches what you asked for.", { isRecommended: true }),
    choice("2", "Drop the shortcuts", "Another page has them."),
  ]);
  assert.equal(promptOn(TABS.replace("Length ✔", "Length")).progress, "3 questions");
});

test("a question that takes several choices says which are on, and what moves it on", () => {
  const { title, choices, onward } = promptOn(SEVERAL);
  assert.equal(title, "Which pages should link to it?");
  assert.deepEqual(choices, [
    choice("1", "Home", "The home page.", { isOn: false }),
    choice("2", "Agents", "The Agents page.", { isOn: true, isRecommended: true }),
  ]);
  assert.deepEqual(onward, { key: "right enter", label: "Submit" });
  assert.deepEqual(promptOn(SEVERAL.replace("       Submit", "       Next")).onward, { key: "right", label: "Next" });
  const atSubmit = SEVERAL.replace("❯ 1.", "  1.").replace("       Submit", "  ❯    Submit").replace("space to toggle", "enter to confirm");
  assert.deepEqual(promptOn(atSubmit).onward, { key: "enter", label: "Submit" });
});

test("a list to pick several from that does not read as one gives nothing", () => {
  assert.equal(promptOn(SEVERAL.replace(/^.*\bSubmit$/m, "")), null, "nothing moves it on");
  assert.equal(promptOn(SEVERAL.replace(/^(\s*2\. )\[.?\] /m, "$1")), null, "one choice has no box");
  assert.equal(promptOn(SEVERAL.replace(/^(.*\bSubmit)$/m, "$1\n    4. [ ] Late")), null, "a choice under the row that moves it on");
});

test("the answers to several questions are listed before they are sent", () => {
  const { title, answers, choices } = promptOn(ANSWERS);
  assert.equal(title, "Your Answers");
  assert.deepEqual(answers, [
    { question: "Length", answer: "Keep it all" },
    { question: "After release", answer: "Not answered" },
    { question: "Links", answer: "Home, Agents, Shortcuts, and a page whose name goes on" },
  ]);
  assert.deepEqual(choices, [choice("1", "Submit Answers", "", { isMain: true }), choice("2", "Cancel")]);
});

test("another kind of prompt keeps its own words, and nothing on it is dropped", () => {
  const { title, about, body } = promptOn(COMMAND
    .replace("Bash command", "Edit file").replace("Write recent commits to a file and count lines", "src/session.ts")
    .replace("Do you want to proceed?", "Do you want to make this edit?"));
  assert.deepEqual([title, about], ["Do you want to make this edit?", "Edit file · src/session.ts"]);
  assert.match(body, /^mkdir/);
  const warned = promptOn(COMMAND.replace(`${RULE}\n\n Do`, `${RULE}\n\n This command deletes files\n\n Do`));
  assert.equal(warned.about, "Write recent commits to a file and count lines · This command deletes files");
  const plain = promptOn(COMMAND.replaceAll(RULE, ""));
  assert.equal(plain.about, "");
  for (const text of ["Write recent commits", "mkdir -p", "commits.txt"]) assert.ok(plain.body.includes(text), text);
});

test("a prompt whose start scrolled away says so", () => {
  for (const [screen, asked] of [[COMMAND.slice(COMMAND.indexOf("│  /tmp")), "Do you want to proceed?"], [QUESTION.slice(QUESTION.indexOf("  Which")), "Which color: red or blue?"]]) {
    const { title, about, body, above } = promptOn(screen);
    assert.deepEqual([title, about, body, above], [asked, "The start of this prompt is off the screen.", "", screen]);
  }
});

test("a screen that is no prompt, or one a single key might not answer, gives nothing", () => {
  const box = `\n${EDGE}\n❯ fix the tests\n${EDGE}`;
  for (const [why, text] of Object.entries({
    "an empty screen": "",
    "a list an agent wrote": "Pick one:\n❯ 1. Yes\n  2. No\n\nTell me which.",
    "a prompt that was answered": `${COMMAND.trimEnd()}\n⏺ Done`,
    "a half-written message under it": COMMAND.replace(FOOTER, FOOTER + box),
    "a half-written message above it": box + COMMAND.slice(COMMAND.indexOf(EDGE) + EDGE.length),
    "a footer alone": FOOTER,
    "one choice": COMMAND.replace(/ {3}2\.[^]*4\. No\n/, ""),
    "a missing number": COMMAND.replace("   3. Yes, and switch to auto mode · auto mode handles these prompts for you\n", ""),
    "no choice picked out": COMMAND.replace("❯ 1", "  1"),
    "two picked out": COMMAND.replace("  4. No", "❯ 4. No"),
    "boxes to check": QUESTION.replace("1. Red", "1. [ ] Red"),
    "other text among the choices": COMMAND.replace("   4. No", " Wait\n   4. No"),
  })) assert.equal(promptOn(text), null, why);
});

test("a list in the command is not taken for the choices", () => {
  const list = COMMAND.replace("mkdir -p /tmp/demo/out && git log --since=2.weeks >", "1. first").replace(" /tmp/demo/out/commits.txt", "2. second");
  assert.deepEqual(promptOn(list).choices.map(({ key }) => key), ["1", "2", "3", "4"]);
  assert.equal(promptOn(list).body, "1. first\n2. second");
  const plan = promptOn(COMMAND.replace("Write recent commits to a file and count lines", "1. Write a file\n 2. Count lines"));
  assert.equal(plan.about, "1. Write a file · 2. Count lines");
  assert.equal(plan.choices.length, 4);
});

test("a prompt that turns itself down says soon, so its words stay while the time runs", () => {
  const shown = (left) => promptOn(`${"─".repeat(20)}\n Bash command\n Run the tests\n ⚠ Claude Code will automatically block this request in ${left}, to avoid holding up a session\n\n${"╌".repeat(20)}\n swift test\n${"╌".repeat(20)}\n\n Do you want to proceed?\n ❯ 1. Yes\n   2. No\n\n esc to cancel`);
  assert.equal(shown("0:55").about, "Run the tests · ⚠ Claude Code will automatically block this request soon, to avoid holding up a session");
  assert.deepEqual(shown("0:55"), shown("0:54"));
});

test("a command shows the characters that would reorder it, and so does a choice", () => {
  const { title, body, choices } = promptOn(COMMAND.replace("mkdir -p /tmp/demo/out &&", "rm \u202Etxt.a &&").replace("3. Yes, and", "3. Yes\u2067, and"));
  assert.equal(title, "Run this command?");
  assert.match(body, /^rm \uFFFDtxt\.a && git log/);
  assert.match(choices[2].label, /^Yes\uFFFD, and/);
});
