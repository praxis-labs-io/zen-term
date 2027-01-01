import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { chmodSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { delimiter, dirname, join } from 'node:path';
import { after, test } from 'node:test';
import { fileURLToPath } from 'node:url';

const root = mkdtempSync(join(tmpdir(), 'zen-integration-times-'));
after(() => rmSync(root, { recursive: true, force: true }));
const script = (name) => fileURLToPath(new URL(`../${name}`, import.meta.url));
const tier = 'Integration Tests';
const stamp = '2027-01-01T19:31:16.3948390Z';

const gh = join(root, 'gh');
writeFileSync(gh, `#!/bin/sh
for path; do :; done
case "$path $*" in
  */logs*--allow-escape-sequences*) ;;
  */logs*) echo "the response contains terminal escape sequences" >&2; exit 1 ;;
esac
file="$GH_ANSWERS/\${path%%\\?*}"
[ -f "$file" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
exec cat "$file"
`);
chmodSync(gh, 0o755);

let checked = 0;
function runTimes(seconds, slowest = 0) {
  const log = join(root, `swift-test-${++checked}.log`);
  const tests = Array.from({ length: 20 }, (_, i) => `✔ Test case${i}() passed after ${(seconds / 20).toFixed(3)} seconds.`);
  tests.push(`✔ Test theSlowest() passed after ${slowest.toFixed(3)} seconds.`);
  writeFileSync(log, `${tests.join('\n')}\n`);
  return spawnSync(script('check-test-times'), ['--integration', log, '21'], { encoding: 'utf8' });
}

function jobLog(...times) {
  const { stdout, stderr } = runTimes(...times);
  const lines = [
    '\u001b[36;1mbin/ci-test --skip-build --integration\u001b[0m',
    '✔ Test aSlowTest() passed after 900.000 seconds.',
    ...`${stdout}${stderr}`.trimEnd().split('\n'),
    '✔ Test aServerBudget() passed after 12.400 seconds.',
    '  4 timed tests, none over 10 seconds outside bin/slow-tests.txt',
  ];
  return lines.map((line) => `${stamp} ${line}`).join('\n');
}

const passed = (seconds) => ({ conclusion: 'success', step: 'success', log: jobLog(seconds) });
const overLimit = (...times) => ({ conclusion: 'failure', step: 'failure', log: jobLog(...times) });
const failedTest = { conclusion: 'failure', step: 'failure', log: `${stamp} ✘ Test aTest() failed after 1.000 seconds.` };
const cancelled = { conclusion: 'cancelled', step: 'cancelled' };
const skipped = { conclusion: 'success', step: 'skipped' };

let windows = 0;
function median(newestFirst, ...args) {
  const answers = join(root, `answers-${++windows}`);
  const answer = (path, body) => {
    const file = join(answers, 'repos/o/r/actions', path);
    mkdirSync(dirname(file), { recursive: true });
    writeFileSync(file, body);
  };
  const listed = newestFirst.map((run, i) => ({ id: 1000 - i, status: 'completed', conclusion: run.conclusion }));
  answer('workflows/ci.yml/runs', JSON.stringify({ workflow_runs: listed }));
  newestFirst.forEach((run, i) => {
    const job = {
      id: 5000 + i,
      name: run.job ?? tier,
      status: run.jobStatus ?? 'completed',
      steps: [{ name: 'Build', conclusion: 'success' }, { name: tier, conclusion: run.step }],
    };
    answer(`runs/${1000 - i}/jobs`, JSON.stringify({ jobs: [{ id: 1, name: 'Lint', status: 'completed', steps: [] }, job] }));
    if (run.log) answer(`jobs/${5000 + i}/logs`, run.log);
  });
  return spawnSync(script('check-integration-test-median'), ['--repo', 'o/r', ...args], {
    encoding: 'utf8',
    env: { ...process.env, GH_ANSWERS: answers, PATH: `${root}${delimiter}${process.env.PATH}` },
  });
}

const runs = (count, run) => Array(count).fill(run);
const ten = (seconds) => runs(10, passed(seconds));

test('one slow run under the ceiling passes, and one over it fails and names the median', () => {
  const slow = runTimes(160.6);
  assert.equal(slow.status, 0, slow.stderr);
  assert.match(slow.stdout, /sum 160\.600 \/ 180 s/);
  const over = runTimes(181);
  assert.equal(over.status, 1);
  assert.match(over.stderr, /summed test durations: 181\.000 s exceeds the 180 s limit/);
  assert.match(over.stderr, /ceiling for one run.*median.*judges growth/);
});

test('one run of 160 s in 10 leaves the median under its limit', () => {
  const { status, stdout, stderr } = median([passed(160), ...ten(120)]);
  assert.equal(status, 0, stderr);
  assert.match(stdout, /median Integration Tests sum of 10 runs on main: 120\.0 \/ 135 s/);
});

test('a median over the limit fails', () => {
  const { status, stderr } = median([...runs(6, passed(140)), ...ten(120)]);
  assert.equal(status, 1);
  assert.match(stderr, /140\.0 s exceeds the 135 s limit/);
});

test('a run over the ceiling counts, and so does one with a test over its own limit', () => {
  const { status, stdout } = median([...runs(3, overLimit(190)), ...runs(3, overLimit(140, 11)), ...ten(120)]);
  assert.equal(status, 1);
  assert.equal(stdout.match(/190\.000 s/g)?.length, 3);
  assert.equal(stdout.match(/151\.000 s/g)?.length, 3);
});

test('runs with no sum are named and replaced by older runs', () => {
  const running = { conclusion: null, step: null, jobStatus: 'in_progress' };
  const { status, stdout, stderr } = median([running, failedTest, cancelled, skipped, ...ten(120)]);
  assert.equal(status, 0, stderr);
  assert.match(stdout, /1000 {2}left out, its tests have not finished/);
  assert.match(stdout, /999 {2}left out, its tests ended before a sum: failure/);
  assert.match(stdout, /998 {2}left out, its tests ended before a sum: cancelled/);
  assert.match(stdout, /997 {2}left out, its tests were skipped/);
  assert.match(stdout, /987 {2}120\.000 s/);
});

test('fewer than 10 sums fails and says how many it read', () => {
  const { status, stderr } = median([...ten(100).slice(1), cancelled]);
  assert.equal(status, 1);
  assert.match(stderr, /read 9 of the 10 sums the median needs, so it judged nothing/);
});

test('a passed run with no readable sum fails instead of falling back to older runs', () => {
  const reworded = { ...passed(100), log: jobLog(100).replace(', sum ', ', total ') };
  const renamed = { ...passed(100), job: 'Integration' };
  const unlogged = { ...passed(100), log: undefined };
  for (const run of [reworded, renamed, unlogged]) {
    const { status, stderr } = median([run, ...ten(100)]);
    assert.equal(status, 1);
    assert.match(stderr, /so the median judged nothing/);
  }
});

test('the window starts at the run named', () => {
  const { status, stdout, stderr } = median([...ten(150), ...ten(100)], '--through', '990');
  assert.equal(status, 0, stderr);
  assert.match(stdout, /100\.0 \/ 135 s/);
  assert.match(median(ten(100), '--through', '7').stderr, /run 7 is not in the newest 100 runs on main/);
});
