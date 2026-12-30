import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { appendFileSync, copyFileSync, cpSync, mkdirSync, mkdtempSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { after, test } from 'node:test';
import { fileURLToPath } from 'node:url';

const root = mkdtempSync(join(tmpdir(), 'zen-build-stamp-'));
after(() => rmSync(root, { recursive: true, force: true }));
const script = fileURLToPath(new URL('../build-stamp', import.meta.url));
const coreSwift = 'core/ZenTermCore/Sources/ZenTermCore/zenterm_core.swift';
const coreXCFramework = 'Frameworks/ZenTermCoreFFI.xcframework';

function checkout(name) {
  const dir = join(root, name);
  const files = {
    'bin/build-zenterm-core': '#!/bin/sh\n',
    'mise.toml': '[tools]\n',
    'core/Cargo.toml': '[workspace]\n',
    'core/Cargo.lock': 'version = 4\n',
    'core/ZenTermCore/Package.swift': '// swift-tools-version:6.0\n',
    'core/crates/zenterm-core/Cargo.toml': '[package]\n',
    'core/crates/zenterm-core/src/lib.rs': 'pub fn core() {}\n',
  };
  for (const [path, text] of Object.entries(files)) {
    mkdirSync(dirname(join(dir, path)), { recursive: true });
    writeFileSync(join(dir, path), text);
  }
  copyFileSync(script, join(dir, 'bin/build-stamp'));
  return dir;
}

function stamp(dir, ...args) {
  return spawnSync(join(dir, 'bin/build-stamp'), args, { encoding: 'utf8' });
}

const built = checkout('built');
mkdirSync(join(built, coreXCFramework), { recursive: true });
mkdirSync(dirname(join(built, coreSwift)), { recursive: true });
writeFileSync(join(built, coreSwift), 'public func zenTermCore() {}\n');
const written = stamp(built, 'write', 'zenterm-core');
assert.equal(written.status, 0, written.stderr);

test('a ZenTermCore copied into a checkout at another path verifies', () => {
  const copy = checkout('worktrees/copy');
  cpSync(join(built, coreXCFramework), join(copy, coreXCFramework), { recursive: true });
  mkdirSync(dirname(join(copy, coreSwift)), { recursive: true });
  copyFileSync(join(built, coreSwift), join(copy, coreSwift));
  const { status, stderr } = stamp(copy, 'verify', 'zenterm-core');
  assert.equal(status, 0, stderr);
});

test('a changed zenterm_core.swift fails verification', () => {
  const copy = checkout('worktrees/changed');
  cpSync(join(built, coreXCFramework), join(copy, coreXCFramework), { recursive: true });
  mkdirSync(dirname(join(copy, coreSwift)), { recursive: true });
  copyFileSync(join(built, coreSwift), join(copy, coreSwift));
  appendFileSync(join(copy, coreSwift), 'public func changed() {}\n');
  const { status, stderr } = stamp(copy, 'verify', 'zenterm-core');
  assert.equal(status, 1);
  assert.match(stderr, /ZenTermCore does not match its build stamp/);
});

test('a rebuilt ZenTermCore file keeps its time unless its content changed', () => {
  const dir = checkout('times');
  const library = join(dir, coreXCFramework, 'macos-arm64/zenterm_coreFFI.framework/zenterm_coreFFI');
  const header = join(dir, coreXCFramework, 'macos-arm64/zenterm_coreFFI.framework/Headers/zenterm_coreFFI.h');
  const swift = join(dir, coreSwift);
  const build = (libraryText) => {
    rmSync(join(dir, coreXCFramework), { recursive: true, force: true });
    for (const [path, text] of [[library, libraryText], [header, 'void core(void);\n'], [swift, 'public func core() {}\n']]) {
      mkdirSync(dirname(path), { recursive: true });
      writeFileSync(path, text);
    }
    const { status, stderr } = stamp(dir, 'write', 'zenterm-core');
    assert.equal(status, 0, stderr);
    return [library, header, swift].map((path) => statSync(path).mtimeMs);
  };
  const first = build('one');
  const second = build('two');
  assert.notEqual(second[0], first[0]);
  assert.deepEqual(second.slice(1), first.slice(1));
  const { status, stderr } = stamp(dir, 'verify', 'zenterm-core');
  assert.equal(status, 0, stderr);
});
