import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { copyFileSync, mkdirSync, mkdtempSync, rmSync, statSync, utimesSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { after, test } from 'node:test';
import { fileURLToPath } from 'node:url';

const root = mkdtempSync(join(tmpdir(), 'zen-core-times-'));
after(() => rmSync(root, { recursive: true, force: true }));
const framework = 'Frameworks/ZenTermCoreFFI.xcframework/macos-arm64/zenterm_coreFFI.framework';
const files = {
  library: `${framework}/zenterm_coreFFI`,
  header: `${framework}/Headers/zenterm_coreFFI.h`,
  bindings: 'core/ZenTermCore/Sources/ZenTermCore/zenterm_core.swift',
};
const lastBuild = 1_600_000_000;

function restore(dir, contents, seconds) {
  for (const [name, path] of Object.entries(files)) {
    mkdirSync(dirname(join(dir, path)), { recursive: true });
    writeFileSync(join(dir, path), contents[name]);
    utimesSync(join(dir, path), seconds, seconds);
  }
}

function setTimes(dir) {
  const { status, stderr } = spawnSync(join(dir, 'bin/set-core-times'), { encoding: 'utf8' });
  assert.equal(status, 0, stderr);
  return Object.fromEntries(Object.entries(files).map(([name, path]) => [name, statSync(join(dir, path)).mtimeMs / 1000]));
}

function recordLastBuild(dir, contents) {
  mkdirSync(join(dir, 'bin'), { recursive: true });
  copyFileSync(fileURLToPath(new URL('../set-core-times', import.meta.url)), join(dir, 'bin/set-core-times'));
  restore(dir, contents, lastBuild);
  setTimes(dir);
  const record = join(dir, '.build/zenterm-core-times.json');
  const script = 'import json,sys; p,t=sys.argv[1:]; r=json.load(open(p)); [v.update(time=int(t)) for v in r.values()]; json.dump(r,open(p,"w"))';
  assert.equal(spawnSync('python3', ['-c', script, record, String(lastBuild)]).status, 0);
}

const original = { library: 'one', header: 'int one(void);', bindings: 'one()' };

test('files with the content of the last build keep the time it saw', () => {
  const dir = join(root, 'same');
  recordLastBuild(dir, original);
  restore(dir, { ...original, library: 'two' }, lastBuild + 500);
  const start = Math.floor(Date.now() / 1000);
  const times = setTimes(dir);
  assert.equal(times.header, lastBuild);
  assert.equal(times.bindings, lastBuild);
  assert.ok(times.library >= start);
});

test('a changed header is newer than the last build even when an older cache held it', () => {
  const dir = join(root, 'older');
  recordLastBuild(dir, original);
  restore(dir, { ...original, header: 'int two(void);' }, lastBuild - 500);
  const start = Math.floor(Date.now() / 1000);
  assert.ok(setTimes(dir).header >= start);
});
