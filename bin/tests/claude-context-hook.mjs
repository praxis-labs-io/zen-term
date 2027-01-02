import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { chmodSync, closeSync, mkdirSync, mkdtempSync, openSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, test } from 'node:test';
import { fileURLToPath } from 'node:url';

const root = mkdtempSync(join(tmpdir(), 'zen-claude-hook-'));
after(() => rmSync(root, { recursive: true, force: true }));
const hook = fileURLToPath(new URL('../../cli/Sources/AgentSetup/Claude/zenterm-context.sh', import.meta.url));
const promptHook = fileURLToPath(new URL('../../cli/Sources/AgentSetup/Claude/zenterm-prompt.sh', import.meta.url));

function stubZen(context, args = 'context --agent claude --hook-input') {
  const dir = mkdtempSync(join(root, 'stub-'));
  const bin = join(dir, 'bin');
  mkdirSync(bin);
  const reply = join(dir, 'context.txt');
  writeFileSync(reply, context ?? '');
  const answer = context == null ? 'exit 1' : `cat '${reply}'`;
  const zen = join(bin, 'zen');
  writeFileSync(
    zen,
    `#!/bin/bash\ncase "$*" in\n  "${args}") cat >"${dir}/stdin"; ${answer} ;;\n  *) exit 1 ;;\nesac\n`,
  );
  chmodSync(zen, 0o755);
  return { PATH: `${bin}:/usr/bin:/bin`, stdinFile: join(dir, 'stdin') };
}

// The input is a file, not a pipe: a hook that exits without reading a pipe can fail its writer with EPIPE.
function runHook(env, start = 'startup', script = hook) {
  const { stdinFile, ...environment } = env;
  const inputFile = join(root, 'input.json');
  writeFileSync(inputFile, JSON.stringify({ session_id: 's1', source: start }));
  const input = openSync(inputFile, 'r');
  const result = spawnSync('/bin/bash', [script], {
    env: environment,
    stdio: [input, 'pipe', 'pipe'],
    encoding: 'utf8',
  });
  closeSync(input);
  assert.equal(result.error, undefined);
  return { status: result.status, stdout: result.stdout };
}

test('hook says nothing outside a ZenTerm pane', () => {
  const { status, stdout } = runHook(stubZen('context'));
  assert.equal(status, 0);
  assert.equal(stdout, '');
});

test('hook prints zen context for every SessionStart source in a pane without an app socket', () => {
  const env = { ...stubZen('This session runs in ZenTerm pane t7.'), HC_TERMINAL_ID: 't7' };
  for (const start of ['startup', 'clear', 'resume', 'compact']) {
    const { status, stdout } = runHook(env, start);
    assert.equal(status, 0, start);
    assert.equal(stdout, 'This session runs in ZenTerm pane t7.\n', start);
  }
});

test('hook says nothing when zen has no context', () => {
  const env = { ...stubZen(null), HC_TERMINAL_ID: 't7' };
  const { status, stdout } = runHook(env);
  assert.equal(status, 0);
  assert.equal(stdout, '');
});

test('hook passes zen the hook input, which names the session', () => {
  const env = { ...stubZen('This session runs in ZenTerm pane t7.'), HC_TERMINAL_ID: 't7' };
  runHook(env);
  assert.equal(JSON.parse(readFileSync(env.stdinFile, 'utf8')).session_id, 's1');
});

test('hook falls back to a zen older than --hook-input, still passing it the hook input', () => {
  const env = { ...stubZen('This session runs in ZenTerm pane t7.', 'context --agent claude'), HC_TERMINAL_ID: 't7' };
  const { status, stdout } = runHook(env);
  assert.equal(status, 0);
  assert.equal(stdout, 'This session runs in ZenTerm pane t7.\n');
  assert.equal(JSON.parse(readFileSync(env.stdinFile, 'utf8')).session_id, 's1');
});

const promptArgs = 'context --agent claude --prompt-hook';

test('prompt hook prints the line zen gives', () => {
  const env = { ...stubZen('The person now types from the machine `air`.', promptArgs), HC_TERMINAL_ID: 't7' };
  const { status, stdout } = runHook(env, 'startup', promptHook);
  assert.equal(status, 0);
  assert.equal(stdout, 'The person now types from the machine `air`.\n');
  assert.equal(JSON.parse(readFileSync(env.stdinFile, 'utf8')).session_id, 's1');
});

test('prompt hook prints nothing when zen prints nothing, fails or is missing, or outside a pane', () => {
  for (const env of [
    { ...stubZen('', promptArgs), HC_TERMINAL_ID: 't7' },
    { ...stubZen(null, promptArgs), HC_TERMINAL_ID: 't7' },
    { PATH: '/usr/bin:/bin', HC_TERMINAL_ID: 't7' },
    stubZen('The person now types from the machine `air`.', promptArgs),
  ]) {
    const { status, stdout } = runHook(env, 'startup', promptHook);
    assert.equal(status, 0);
    assert.equal(stdout, '');
  }
});
