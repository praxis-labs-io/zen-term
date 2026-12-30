import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import {
  chmodSync,
  copyFileSync,
  existsSync,
  lstatSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { delimiter, dirname, join } from 'node:path';
import { after, test } from 'node:test';
import { fileURLToPath } from 'node:url';

const repo = fileURLToPath(new URL('../..', import.meta.url));
const root = mkdtempSync(join(tmpdir(), 'zen-linux-zen-'));
after(() => rmSync(root, { recursive: true, force: true }));

const tools = [
  'bash', 'cat', 'chmod', 'cmp', 'cp', 'cut', 'dirname', 'find', 'git', 'grep',
  'mkdir', 'mktemp', 'mv', 'rm', 'shasum', 'sort', 'touch',
];

function hostTools() {
  const dir = join(root, 'host-tools');
  if (existsSync(dir)) return dir;
  mkdirSync(dir);
  const path = process.env.PATH.split(delimiter);
  for (const tool of tools) {
    const found = path.map((d) => join(d, tool)).find((p) => existsSync(p));
    assert.ok(found, `${tool} is not on PATH`);
    symlinkSync(found, join(dir, tool));
  }
  return dir;
}

function stub(dir, name, body) {
  writeFileSync(join(dir, name), `#!/usr/bin/env bash\n${body}`);
  chmodSync(join(dir, name), 0o755);
}

function checkout(name, { mise }) {
  const dir = join(root, name);
  for (const path of ['bin/linux-zen', 'bin/lib/app-build.sh', 'bin/lib/linux-swift.sh', 'bin/lib/zenterm-core.sh']) {
    mkdirSync(dirname(join(dir, path)), { recursive: true });
    copyFileSync(join(repo, path), join(dir, path));
  }
  for (const [path, text] of Object.entries({
    'mise.toml': '[tools]\n',
    'core/Cargo.toml': '[workspace]\n',
    'core/Cargo.lock': 'version = 4\n',
    'core/crates/zenterm-core-bindgen/Cargo.toml': '[package]\n',
  })) {
    mkdirSync(dirname(join(dir, path)), { recursive: true });
    writeFileSync(join(dir, path), text);
  }
  const stubs = join(dir, 'stubs');
  const products = join(dir, 'products');
  mkdirSync(stubs);
  const sdk = spawnSync('bash', ['-c', 'source bin/lib/linux-swift.sh; printf %s "$SDK_BUNDLE"'], {
    cwd: repo,
    encoding: 'utf8',
  }).stdout;
  stub(stubs, 'swiftly', `
case "$*" in
  *"--version"*) exit 0 ;;
  *"sdk list"*) echo '${sdk}' ;;
  *"--show-bin-path"*) echo '${products}' ;;
  *"swift build"*)
    if [[ -e '${products}/zen' ]]; then echo present >> '${dir}/links'; else echo absent >> '${dir}/links'; fi
    mkdir -p '${products}/ZenTerm_AgentSetup.bundle'
    touch '${products}/zen' && chmod +x '${products}/zen' ;;
esac
`);
  stub(stubs, 'file', 'echo "ELF 64-bit LSB executable, statically linked"\n');
  stub(stubs, 'docker', 'exit 0\n');
  stub(stubs, 'uniffi-bindgen', `
while [[ "$1" != --out-dir ]]; do shift; done
printf '// header\\n' > "$2/zenterm_coreFFI.h"
printf '// bindings\\n' > "$2/zenterm_core.swift"
`);
  if (mise) {
    stub(stubs, 'mise', `
[[ "$1" == exec ]] || exit 0
while [[ "$1" != -- ]]; do shift; done
shift
if [[ "$1" == cargo ]]; then
  if [[ "$*" == *zenterm-core-bindgen* ]]; then
    mkdir -p "$CARGO_TARGET_DIR/debug" && cp '${stubs}/uniffi-bindgen' "$CARGO_TARGET_DIR/debug/uniffi-bindgen"
  fi
  exit 0
fi
exec "$@"
`);
  }
  return { dir, products, path: [stubs, hostTools()].join(delimiter) };
}

function linuxZen({ dir, path }, ...args) {
  return spawnSync(join(dir, 'bin/linux-zen'), args, {
    encoding: 'utf8',
    env: { PATH: path, HOME: dir, TMPDIR: dir },
  });
}

test('compile deletes a zen built before, so a changed libzenterm_core.a is linked again', () => {
  const co = checkout('relink', { mise: true });
  const first = linuxZen(co, 'compile');
  assert.equal(first.status, 0, first.stderr);
  const second = linuxZen(co, 'compile');
  assert.equal(second.status, 0, second.stderr);
  assert.deepEqual(readFileSync(join(co.dir, 'links'), 'utf8').trim().split('\n'), [
    'absent', 'absent', 'absent', 'absent',
  ]);
});

test('preflight fails when mise is missing', () => {
  const co = checkout('no-mise', { mise: false });
  const { status, stderr } = linuxZen(co, 'preflight');
  assert.equal(status, 1);
  assert.match(stderr, /mise not found/);
});

test('installing bindings over a symlink leaves the linked file alone', () => {
  const dir = join(root, 'symlink');
  mkdirSync(dir);
  writeFileSync(join(dir, 'main.swift'), 'main\n');
  symlinkSync(join(dir, 'main.swift'), join(dir, 'linked.swift'));
  writeFileSync(join(dir, 'generated.swift'), 'branch\n');
  const { status, stderr } = spawnSync(
    'bash',
    ['-c', `source "${join(repo, 'bin/lib/zenterm-core.sh')}"; core_install generated.swift linked.swift`],
    { cwd: dir, encoding: 'utf8', env: { ...process.env, ROOT: repo } },
  );
  assert.equal(status, 0, stderr);
  assert.equal(readFileSync(join(dir, 'main.swift'), 'utf8'), 'main\n');
  assert.equal(lstatSync(join(dir, 'linked.swift')).isSymbolicLink(), false);
  assert.equal(readFileSync(join(dir, 'linked.swift'), 'utf8'), 'branch\n');
});

test('every build-stamp input is a path the build-caches workflow warms on', () => {
  const stamp = readFileSync(join(repo, 'bin/build-stamp'), 'utf8');
  const workflow = readFileSync(join(repo, '.github/workflows/build-caches.yml'), 'utf8');
  const warmed = workflow.match(/git diff --name-only HEAD\^1 HEAD -- ([^\n]*?) 2>/)[1].replaceAll("'", '').split(' ');
  const inputs = [...stamp.matchAll(/local inputs=\(([^)]*)\)/g)]
    .flatMap((m) => m[1].split(/\s+/))
    .filter(Boolean)
    .map((p) => p.replaceAll('"', ''));
  assert.ok(inputs.length > 5);
  for (const input of inputs) {
    assert.ok(
      warmed.some((w) => input === w || input.startsWith(`${w}/`)),
      `${input} is a build-stamp input that build-caches.yml does not warm on`,
    );
  }
});
