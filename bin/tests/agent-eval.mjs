import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, test } from 'node:test';
import { fileURLToPath } from 'node:url';

const root = mkdtempSync(join(tmpdir(), 'zen-agent-eval-'));
after(() => rmSync(root, { recursive: true, force: true }));
const script = fileURLToPath(new URL('../agent-eval', import.meta.url));
const until = '2026-12-24T12:00:00Z';
const at = seconds => new Date(Date.parse('2026-12-23T12:00:00Z') + seconds * 1000).toISOString();
let ids = 0;

const user = (seconds, content) => ({ type: 'user', timestamp: at(seconds), message: { content } });
const attached = (seconds, prompt) => ({ type: 'attachment', timestamp: at(seconds), attachment: { prompt } });
const reply = seconds => ({ type: 'assistant', timestamp: at(seconds), message: { content: [{ type: 'text', text: 'ok' }] } });
const says = (pane, text) => `<zen from="${pane} helper" reply="zen pane send --pane ${pane} --enter">${text}</zen>`;
const notice = (task, code) =>
  `<task-notification><task-id>${task}</task-id><status>failed</status><summary>failed with exit code ${code}</summary></task-notification>`;

function shell(seconds, command, output = '', took = 1) {
  const id = `call${ids++}`;
  return [
    { type: 'assistant', timestamp: at(seconds), message: { content: [{ type: 'tool_use', id, name: 'Bash', input: { command } }] } },
    user(seconds + took, [{ type: 'tool_result', tool_use_id: id, content: output }]),
  ];
}
const background = (seconds, command, task) => shell(seconds, command, `Command running in background with ID: ${task}. Output`);

function evaluate(sessions, ...options) {
  const folder = mkdtempSync(join(root, 'run-'));
  const runs = join(folder, 'runs');
  mkdirSync(join(folder, 'transcripts'));
  for (const [name, records] of Object.entries(sessions)) {
    const lines = records.flat().map(record => JSON.stringify({ sessionId: name, ...record }));
    writeFileSync(join(folder, 'transcripts', `${name}.jsonl`), lines.join('\n'));
  }
  const again = (...more) => {
    const args = ['--transcripts', join(folder, 'transcripts'), '--runs', runs, '--until', until, ...options, ...more];
    const { status, stdout, stderr } = spawnSync(script, args, { encoding: 'utf8' });
    assert.equal(status, 0, stderr);
    return stdout;
  };
  const stdout = again();
  const saved = join(runs, '2026-12-24.json');
  return { stdout, again, runs, saved, ...JSON.parse(readFileSync(saved, 'utf8')) };
}
const hits = (result, name) => [result.measures[name].hits, result.measures[name].of];

test('zen named in quotes, a heredoc or a comment is not a call', () => {
  const result = evaluate({
    a: [
      shell(0, 'echo "run; zen list"'),
      shell(5, "cat > x <<'EOF'\nzen list\nEOF\n# zen list\nls"),
      shell(10, 'cd /x && FOO=1 zen list --pretty | head; if zen pane get t1; then ls; fi'),
    ],
  });
  assert.equal(result.calls, 2);
});

test('failures count once per command, and page commands count apart', () => {
  const result = evaluate({
    a: [
      shell(0, 'zen list', 'zen: No pane is open. (not_found)'),
      shell(5, 'zen pane eval app "return 1"', 'zen: No page answers to that address. (not_found)\nzen: again'),
      shell(10, 'zen pane eval app "return 1"', '{"value": 1}'),
    ],
  });
  assert.deepEqual(hits(result, 'zen_failures'), [2, 3]);
  assert.deepEqual(hits(result, 'page_failures'), [1, 2]);
});

test('a wait hides its exit code behind a pipe or a later command, not behind pipefail or &&', () => {
  const waits = [
    ['zen wait a | tail -1', 1],
    ['zen wait a; ls', 1],
    ['cd /x; zen wait a', 0],
    ['zen wait a && ls', 0],
    ['set -o pipefail; zen wait a | tail -1', 0],
    ['zen pane run --name a --wait -- sh -c "x | y"', 0],
    ['zen pane run --name a -- prog --wait | tail -1', null],
  ];
  for (const [command, hidden] of waits) {
    const result = evaluate({ a: [shell(0, command)] });
    assert.deepEqual(hits(result, 'hidden_exits'), hidden === null ? [0, 0] : [hidden, 1], command);
  }
});

test('a timeout counts only from an exit code the shell passed on', () => {
  const result = evaluate({
    a: [
      background(0, 'zen wait a --timeout 600', 'one'), user(600, notice('one', 5)),
      shell(700, 'zen wait a'),
      background(800, 'zen wait a | tail -1', 'two'), user(900, notice('two', 0)),
      background(950, 'zen wait a', 'three'),
    ],
  });
  assert.deepEqual(hits(result, 'wait_timeouts'), [1, 2]);
});

test('a message wait costs a second turn only when both arrivals start one', () => {
  const wait = task => background(0, 'zen wait --children all', task);
  const second = evaluate({ a: [wait('one'), user(50, says('t1', 'done')), reply(52), user(55, notice('one', 6))] });
  const joined = evaluate({ a: [wait('one'), user(50, says('t1', 'done')), reply(52), attached(55, notice('one', 6)), reply(56)] });
  const together = evaluate({ a: [wait('one'), user(50, says('t1', 'done')), user(50, notice('one', 6)), reply(52)] });
  assert.deepEqual(hits(second, 'double_wakes'), [1, 1]);
  assert.deepEqual(hits(joined, 'double_wakes'), [0, 1]);
  assert.deepEqual(hits(together, 'double_wakes'), [0, 1]);
});

test('a wait on a pane an earlier command kept open counts, unless it waits for output', () => {
  const result = evaluate({
    a: [
      shell(0, 'zen pane run --name build --keep -- make'),
      shell(5, 'zen wait build --timeout 600'),
      shell(10, 'zen wait --pane build --output ready'),
      shell(15, 'zen wait other'),
    ],
  });
  assert.deepEqual(hits(result, 'keep_waits'), [1, 3]);
});

test('polling is a pane read in a sleeping loop or after a long sleep', () => {
  const commands = [
    ['for i in 1 2; do zen pane get a; sleep 2; done', 1],
    ['sleep 30; zen pane read a', 1],
    ['sleep 2; zen pane read a', 0],
    ['sleep 30; zen pane run --name ci --wait -- bin/wait-ci', 0],
    ['zen list; for i in 1 2; do ls; sleep 2; done', 0],
  ];
  for (const [command, polls] of commands) {
    assert.deepEqual(hits(evaluate({ a: [shell(0, command)] }), 'polling'), [polls, 1], command);
  }
});

test('a prompt ends when the helper is heard from, and an exit leaves it unanswered', () => {
  const blocked = 'helper is blocked on a permission prompt; that decision is the user\'s';
  const result = evaluate({
    a: [
      shell(0, 'zen list'),
      user(10, says('t1', blocked)), attached(12, says('t1', blocked)),
      user(130, says('t1', 'helper is working again; wait on it with zen wait t1')),
      user(200, says('t2', blocked)), user(9000, says('t2', 'helper exited with code 1')),
      shell(300, 'zen pane run --name c --task x claude', '{"address" : "t3", "first_task" : {"reason" : "blocked"}}'),
      user(361, says('t3', 'Report: done')),
      user(400, says('t4', blocked)), user(4000, says('t4', 'helper did not get its first task: blocked; read it with zen pane read t4')),
    ],
  });
  assert.deepEqual(result.blocked, { prompts: 4, answered: 2, median_minutes: 1.5, longest_minutes: 2 });
});

test('dev build commands, excluded sessions and records outside the window are left out', () => {
  const result = evaluate(
    {
      a: [shell(0, 'zen list'), shell(5, 'export ZEN_CONTROL_SOCK=x; zen list'), shell(-8 * 86400, 'zen list')],
      skipped: [shell(0, 'zen list')],
    },
    '--exclude-session', 'skip',
  );
  assert.equal(result.calls, 1);
  assert.equal(result.sessions, 1);
  assert.equal(result.dev_build_commands_excluded, 1);
});

test('the scorecard compares with the latest earlier run and prints no session id', () => {
  const run = evaluate({ secretsession: [shell(0, 'zen list', 'zen: No pane is open.')] });
  assert.match(run.stdout, /\| 100\.0 \(1 of 1\) \| none \|/);
  assert.equal(statSync(run.saved).mode & 0o777, 0o600);
  const earlier = JSON.parse(readFileSync(run.saved, 'utf8'));
  earlier.measures.zen_failures = { hits: 1, of: 4 };
  writeFileSync(join(run.runs, '2026-12-17.json'), JSON.stringify(earlier));
  const compared = run.again();
  assert.match(compared, /\| 100\.0 \(1 of 1\) \| 25\.0 \(1 of 4\) \|/);
  assert.doesNotMatch(compared, /secretsession/);
});
