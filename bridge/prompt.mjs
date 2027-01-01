import { BOX_EDGE, TIME_LEFT, claudeInput } from "./screen.mjs";
import { withoutReordering } from "./screen-text.mjs";

const FOOTER = /\besc to cancel\b/;
const QUESTION_FOOTER = /\b(enter to select|space to toggle|enter to confirm)\b/;
const CHOICE = /^(\s*(?:❯\s+)?)([1-9])\. (\S.*)$/;
const CHECKBOX = /^\[(.?)\] /;
// The row under a list to pick several from. It has no number, and Right goes to it.
const ONWARD = /^\s*(❯)?\s+(Next|Submit)$/;
const TABS = /^Ask {2,}(.+?) {2,}Submit$/;
const ANSWER = /^(\S.*?): {2,}(\S.*)$/;
const RECOMMENDED = / \(Recommended\)(?=, |$)/g;
const INNER_RULE = /^\s*╌{8,}$/;
const GUTTER = /^\s*│ ?/;
// It opens a text field, and a key pressed there would be typed into it. A reply says the same thing.
const OPENS_A_FIELD = /^Type something/;
const TITLES = { "Bash command": "Run this command?" };
const SUBMITS = "Submit answers";
/** What Claude Code says in place of an answer that was not given. */
export const NOT_ANSWERED = "Not answered";

/**
 * The Claude Code prompt on a screen: its `title`, what it is `about`, the command or edit in its `body`, whether it
 * `isQuestion` or asks for permission, and its `choices`, each with the `key` that picks it. `progress` counts the answers
 * when it asks several questions, and `answers` has them before they are sent. A question that takes several choices has
 * the one that moves `onward`, and says which are `isOn`. It `isWhole` unless it starts off the screen. `above` is the
 * screen without it, or all of it when the prompt is not whole. Null when the screen shows none it can read.
 */
export function promptOn(screen) {
  const text = withoutReordering(screen);
  if (claudeInput(text)) return null;
  const lines = text.trimEnd().split("\n").map((line) => line.trimEnd());
  if (!FOOTER.test(lines.at(-1))) return null;
  const first = lines.findLastIndex((line) => CHOICE.exec(line)?.[2] === "1");
  const isQuestion = QUESTION_FOOTER.test(lines.at(-1));
  const list = first === -1 ? null : choicesIn(lines.slice(first, -1), isQuestion);
  if (!list) return null;
  const edge = lines.findLastIndex((line, index) => index < first && BOX_EDGE.test(line));
  const words = wordsOf(lines.slice(edge + 1, first), { isQuestion, isWhole: edge !== -1, isReview: isQuestion && list.choices[0].isMain });
  return { ...words, isWhole: edge !== -1, isQuestion, ...list, above: edge === -1 ? text : lines.slice(0, edge).join("\n") };
}

function choicesIn(lines, isQuestion) {
  const column = CHOICE.exec(lines[0])[1].length;
  const takesSeveral = CHECKBOX.test(CHOICE.exec(lines[0])[3]);
  const choices = [];
  let onward = null;
  for (const line of lines) {
    const [, before, key, label] = CHOICE.exec(line) ?? [];
    if (onward && line) return null;
    if (key && before.length === column) {
      if (Number(key) !== choices.length + 1 || CHECKBOX.test(label) !== takesSeveral) return null;
      choices.push({ key, label, detail: "", isPicked: before.includes("❯") });
    } else if (takesSeveral && ONWARD.test(line)) {
      const [, isPicked, name] = ONWARD.exec(line);
      onward = { key: isPicked ? "enter" : name === "Next" ? "right" : "right enter", label: name, isPicked: Boolean(isPicked) };
    } else if (line) {
      if (line.search(/\S/) < column + 3) return null;
      const part = isQuestion ? "detail" : "label";
      choices.at(-1)[part] = `${choices.at(-1)[part]} ${line.trim()}`.trim();
    }
  }
  if (choices.length < 2 || takesSeveral !== Boolean(onward)) return null;
  if ([...choices, onward].filter((choice) => choice?.isPicked).length !== 1) return null;
  return {
    choices: choices
      .map(({ label, ...choice }) => ({ ...choice, label: label.replace(CHECKBOX, ""), isOn: CHECKBOX.exec(label)?.[1].trim() }))
      .filter(({ label }) => !OPENS_A_FIELD.test(label))
      .map((choice, index) => asShown(choice, { isQuestion, takesSeveral, isFirst: index === 0 })),
    onward: onward && { key: onward.key, label: onward.label },
  };
}

function asShown({ key, label, detail, isOn }, { isQuestion, takesSeveral, isFirst }) {
  const [short, ...rest] = isQuestion ? [withoutAdvice(label)] : label.split(" · ");
  return {
    key,
    label: short === SUBMITS ? "Submit Answers" : short,
    detail: rest.join(" · ") || detail,
    isMain: isQuestion ? short === SUBMITS : isFirst,
    isRecommended: isQuestion && withoutAdvice(label) !== label,
    ...(takesSeveral && { isOn: Boolean(isOn) }),
  };
}

function wordsOf(box, { isQuestion, isWhole, isReview }) {
  const said = box.map((line) => line.replace(GUTTER, "").trim()).filter(Boolean);
  const asked = said.at(-1) ?? "";
  if (isReview && isWhole) return { title: "Your Answers", about: "", body: "", answers: answersIn(said.slice(1)) };
  if (isQuestion && isWhole) return { title: said.slice(1).join(" ") || asked, about: "", body: "", progress: progressIn(said[0]) };
  if (!isWhole) return { title: asked, about: "The start of this prompt is off the screen.", body: "" };
  const above = box.slice(0, box.findLastIndex(Boolean));
  const top = above.findIndex((line) => INNER_RULE.test(line));
  const bottom = above.findLastIndex((line) => INNER_RULE.test(line));
  const outside = top === -1 ? above.slice(0, above.findIndex(Boolean) + 1) : [...above.slice(0, top), ...above.slice(bottom + 1)];
  const [kind = "", ...about] = outside.filter(Boolean).map((line) => line.trim());
  const body = top === -1 ? above.slice(above.findIndex(Boolean) + 1) : above.slice(top + 1, bottom);
  return {
    title: TITLES[kind] ?? asked,
    about: (TITLES[kind] ? about : [kind, ...about]).filter(Boolean).join(" · ").replace(TIME_LEFT, "soon"),
    body: body.map((line) => line.replace(GUTTER, "")).join("\n").replace(/^\n+|\n+$/g, ""),
  };
}

function progressIn(heading) {
  const tabs = TABS.exec(heading)?.[1].split(/ {3,}/) ?? [];
  const answered = tabs.filter((tab) => tab.endsWith("✔")).length;
  if (tabs.length < 2) return "";
  return answered === 0 ? `${tabs.length} questions` : `${answered} of ${tabs.length} answered`;
}

function answersIn(lines) {
  const answers = [];
  for (const line of lines) {
    const [, question, answer] = ANSWER.exec(line) ?? [];
    if (question) answers.push({ question, answer });
    else if (answers.length === 0) answers.push({ question: "", answer: line });
    else answers.at(-1).answer += ` ${line}`;
  }
  return answers.map(({ question, answer }) => ({ question, answer: withoutAdvice(answer) }));
}

/** An answer without the "(Recommended)" an agent puts after the choice it would make. */
export function withoutAdvice(answer = "") {
  return answer.replace(RECOMMENDED, "");
}
