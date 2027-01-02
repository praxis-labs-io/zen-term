import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { appendFileSync, copyFileSync, cpSync, mkdirSync, mkdtempSync, renameSync, rmSync, writeFileSync } from 'node:fs';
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
    'bin/build-ghosttykit': '#!/bin/sh\n',
    'bin/lib/ghostty-patches.sh': '# patches\n',
    'bin/lib/zenterm-core.sh': '# core\n',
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

test('a ZenTermCore whose Rust sources moved is neither verified nor stamped', () => {
  const copy = checkout('worktrees/moved-sources');
  cpSync(join(built, coreXCFramework), join(copy, coreXCFramework), { recursive: true });
  mkdirSync(dirname(join(copy, coreSwift)), { recursive: true });
  copyFileSync(join(built, coreSwift), join(copy, coreSwift));
  renameSync(join(copy, 'core/crates'), join(copy, 'core/modules'));
  for (const command of ['write', 'verify']) {
    const { status, stderr } = stamp(copy, command, 'zenterm-core');
    assert.equal(status, 1, command);
    assert.match(stderr, /core\/crates/);
  }
  assert.match(stamp(copy, 'verify', 'zenterm-core').stderr, /cannot read every input of ZenTermCore/);
});

test('a GhosttyKit built with no patches is not stamped', () => {
  const copy = checkout('worktrees/no-patches');
  mkdirSync(join(copy, 'Frameworks/GhosttyKit.xcframework'), { recursive: true });
  const { status, stderr } = stamp(copy, 'write', 'ghosttykit');
  assert.equal(status, 1);
  assert.match(stderr, /patches\/ghostty-\*\.patch/);
});
