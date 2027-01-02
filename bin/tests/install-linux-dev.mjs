import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, readlinkSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { after, test } from 'node:test';
import { fileURLToPath } from 'node:url';

const root = mkdtempSync(join(tmpdir(), 'zen-install-linux-dev-'));
after(() => rmSync(root, { recursive: true, force: true }));
const script = fileURLToPath(new URL('../install-linux-dev', import.meta.url));
const standInApp = '#!/bin/sh\nprintf "%s\\n" "$@"\n';

function checkout() {
  const dir = join(root, 'checkout');
  const files = {
    'apps/linux/target/dev-install/release/zenterm-linux': standInApp,
    'apps/linux/target/dev-install/debug/zenterm-linux': '#!/bin/sh\necho debug\n',
    '.build/linux-ghostty/ghostty-prefix/lib/ghostty-internal.so': 'stand-in library\n',
    'apps/macos/Sources/ZenTerm/Resources/Showcase/app-icon.png': 'stand-in icon\n',
  };
  for (const [path, text] of Object.entries(files)) {
    mkdirSync(dirname(join(dir, path)), { recursive: true });
    writeFileSync(join(dir, path), text);
  }
  mkdirSync(join(dir, 'bin'), { recursive: true });
  copyFileSync(script, join(dir, 'bin/install-linux-dev'));
  const git = (...args) => spawnSync('git', ['-C', dir, ...args], { encoding: 'utf8' });
  git('init', '--quiet');
  git('add', 'bin');
  git('-c', 'user.name=t', '-c', 'user.email=t@example.com', 'commit', '--quiet', '-m', 'stand-in');
  return dir;
}

const dir = checkout();
const dest = join(root, 'home/share/zen-term-dev');
const binDir = join(root, 'home/bin');
const appsDir = join(root, 'home/apps');
const wrapper = join(binDir, 'zenterm-dev');

function install(...args) {
  return spawnSync(
    join(dir, 'bin/install-linux-dev'),
    ['--dest', dest, '--bin-dir', binDir, '--apps-dir', appsDir, '--no-build', ...args],
    { encoding: 'utf8' },
  );
}

function launch(...args) {
  const run = spawnSync(wrapper, args, { encoding: 'utf8' });
  assert.equal(run.status, 0, run.stderr);
  return run.stdout.trim().split('\n').filter(Boolean);
}

mkdirSync(binDir, { recursive: true });
writeFileSync(join(binDir, 'zen'), 'the installed zen\n');
const installed = install();
assert.equal(installed.status, 0, installed.stderr);

test('the app, its library and its icon are staged into the destination', () => {
  assert.equal(readFileSync(join(dest, 'zenterm-linux'), 'utf8'), standInApp);
  assert.equal(readFileSync(join(dest, 'lib/ghostty-internal.so'), 'utf8'), 'stand-in library\n');
  assert.equal(readlinkSync(join(dest, 'lib/libghostty.so')), 'ghostty-internal.so');
  assert.equal(readFileSync(join(dest, 'icon.png'), 'utf8'), 'stand-in icon\n');
});

test('the launcher starts session dev-app by default and passes the arguments on', () => {
  assert.deepEqual(launch(), ['--session', 'dev-app']);
  assert.deepEqual(launch('--socket', '/tmp/a b.sock'), ['--session', 'dev-app', '--socket', '/tmp/a b.sock']);
});

test('the launcher keeps an explicit session and adds none to a smoke mode', () => {
  assert.deepEqual(launch('--session', 'custom'), ['--session', 'custom']);
  assert.deepEqual(launch('--smoke', 'out.png'), ['--smoke', 'out.png']);
  assert.deepEqual(launch('--chrome-smoke', 'out.png'), ['--chrome-smoke', 'out.png']);
  assert.deepEqual(launch('--live-smoke', 'out.png'), ['--live-smoke', 'out.png']);
});

test('the desktop entry launches the wrapper with the staged icon', () => {
  const entry = readFileSync(join(appsDir, 'zenterm-dev.desktop'), 'utf8').split('\n');
  for (const line of [
    '[Desktop Entry]',
    'Type=Application',
    'Name=ZenTerm Dev',
    `Exec=${wrapper}`,
    `Icon=${dest}/icon.png`,
    'Terminal=false',
    'Categories=System;TerminalEmulator;Development;',
    'StartupWMClass=dev.zenterm.Linux',
  ]) {
    assert.ok(entry.includes(line), `missing ${line}`);
  }
});

test('the summary names the installed paths and the commit', () => {
  const commit = spawnSync('git', ['-C', dir, 'rev-parse', '--short', 'HEAD'], { encoding: 'utf8' }).stdout.trim();
  assert.match(installed.stdout, new RegExp(`existing release build, checkout at ${commit}\\)`));
  assert.ok(installed.stdout.includes(`${dest}/zenterm-linux`));
  assert.ok(installed.stdout.includes(wrapper));
});

test('the install ends with the installed app naming the media packages this machine lacks', () => {
  assert.equal(installed.stdout.trim().split('\n').at(-1), '--media-check');
});

test('a reinstall replaces the destination and leaves the rest of the bin folder alone', () => {
  writeFileSync(join(dest, 'stale'), 'left over\n');
  const again = install('--debug', '--session', 'other');
  assert.equal(again.status, 0, again.stderr);
  assert.ok(!existsSync(join(dest, 'stale')));
  assert.equal(readFileSync(join(dest, 'zenterm-linux'), 'utf8'), '#!/bin/sh\necho debug\n');
  assert.ok(readFileSync(wrapper, 'utf8').includes('--session other'));
  assert.equal(readFileSync(join(binDir, 'zen'), 'utf8'), 'the installed zen\n');
  const first = install();
  assert.equal(first.status, 0, first.stderr);
});

test('a missing build artifact fails and names it', () => {
  rmSync(join(dir, 'apps/linux/target/dev-install/debug'), { recursive: true });
  const failed = install('--debug');
  assert.equal(failed.status, 1);
  assert.match(failed.stderr, /missing .*debug\/zenterm-linux/);
  assert.equal(readFileSync(join(dest, 'zenterm-linux'), 'utf8'), standInApp);
});
