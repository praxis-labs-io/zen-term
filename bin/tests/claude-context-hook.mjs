import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { chmodSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, test } from 'node:test';
import { fileURLToPath } from 'node:url';

const root = mkdtempSync(join(tmpdir(), 'zen-claude-hook-'));
after(() => rmSync(root, { recursive: true, force: true }));
const hook = fileURLToPath(new URL('../../Sources/AgentSetup/Claude/zenterm-context.sh', import.meta.url));

function stubZen(context) {
  const dir = mkdtempSync(join(root, 'stub-'));
  const bin = join(dir, 'bin');
  mkdirSync(bin);
  const reply = join(dir, 'context.txt');
  writeFileSync(reply, context ?? '');
  const answer = context == null ? 'exit 1' : `cat '${reply}'`;
  const zen = join(bin, 'zen');
  writeFileSync(
    zen,
    `#!/bin/bash\ncase "$*" in\n  "context --agent claude") ${answer} ;;\n  *) exit 1 ;;\nesac\n`,
  );
  chmodSync(zen, 0o755);
  return { PATH: `${bin}:/usr/bin:/bin` };
}

function runHook(env, start = 'startup') {
  const result = spawnSync('/bin/bash', [hook], {
    env,
    input: JSON.stringify({ session_id: 's1', source: start }),
    encoding: 'utf8',
  });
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
