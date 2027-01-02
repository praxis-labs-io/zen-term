import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { chmodSync, copyFileSync, mkdirSync, mkdtempSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { delimiter, dirname, join } from 'node:path';
import { after, test } from 'node:test';
import { fileURLToPath } from 'node:url';

const scratch = mkdtempSync(join(tmpdir(), 'zen-path-lists-'));
after(() => rmSync(scratch, { recursive: true, force: true }));
const repo = fileURLToPath(new URL('../..', import.meta.url));

const resources = 'apps/macos/Sources/ZenTerm/Resources';
const processIcon = 'apps/macos/Sources/ZenTerm/UI/ProcessIcon.swift';
const linux = 'apps/linux/crates/zenterm-linux/src';
const core = 'core/crates/zenterm-core/src';

const scripts = [
  'bin/check-path-lists', 'bin/check-type-sizes', 'bin/check-warnings', 'bin/ci-linux-zen-paths', 'bin/lint',
  'bin/lib/lint_baseline.py', 'bin/lib/repo_files.py', 'bin/lib/rule_ownership.py', 'bin/lib/serverkit_chrome_rule.py',
];

const tree = {
  'README.md': 'ZenTerm\n',
  'docs/architecture.md': 'How it fits together\n',
  'docs/config/config': 'theme = zen\n',
  'planning/specs/plan.md': 'A plan\n',
  '.githooks/pre-commit': "git diff --cached --name-only -- 'apps/linux/*' 'cli/Sources/*.swift'\n",
  '.swiftlint.yml': [
    'custom_rules:',
    '  leaf_imports:',
    '    included: "Sources/(ServerKit|zen)/.*\\\\.swift"',
    '  chrome_colors:',
    '    included: "apps/macos/Sources/ZenTerm/.*\\\\.swift"',
    '',
  ].join('\n'),
  'bin/ci-changes': `JOB_PATHS = {"linux_app": ["apps/linux", "core", "${processIcon}"]}\nTESTED_DOCS = ["docs/config"]\n`,
  'bin/oversized-types.txt': 'threshold 1\napps/macos/Sources/ZenTerm/Big.swift\n',
  'bin/check-integration-test-counts': '#!/bin/sh\n',
  'bin/check-rule-ownership': '#!/bin/sh\n',
  'bin/check-docs': '#!/bin/sh\n',
  'apps/macos/Sources/ZenTerm/Big.swift': 'final class Big {\n}\n',
  'apps/macos/Tests/ZenTermTests/BigTests.swift': 'struct BigTests {}\n',
  [processIcon]: 'enum ProcessIcon {}\n',
  [`${resources}/claude.svg`]: '<svg/>\n',
  [`${resources}/page/base.css`]: 'body {}\n',
  'cli/Sources/ServerKit/TerminalWatch.swift': 'public struct TerminalWatch {\n}\n',
  'cli/Sources/zen/main.swift': 'extension Big {\n}\n',
  'cli/Tests/zenTests/MainTests.swift': 'struct MainTests {}\n',
  'apps/linux/crates/zenterm-linux/Cargo.toml': 'zenterm-core = { path = "../../../../core/crates/zenterm-core" }\n',
  [`${linux}/brand.rs`]: 'fs::read_to_string(root.join("../../../macos/Sources/ZenTerm/UI/ProcessIcon.swift"))\n',
  [`${core}/lib.rs`]: 'pub mod theme;\n',
  [`${core}/theme_tests.rs`]: 'include_str!("../../../../docs/architecture.md")\n',
};

function write(root, files) {
  for (const [path, text] of Object.entries(files)) {
    mkdirSync(dirname(join(root, path)), { recursive: true });
    writeFileSync(join(root, path), text);
    if (text.startsWith('#!')) chmodSync(join(root, path), 0o755);
  }
}

function git(root, ...args) {
  const result = spawnSync('git', ['-C', root, ...args], { encoding: 'utf8' });
  assert.equal(result.status, 0, result.stderr);
}

const stubs = join(scratch, 'stubs');
write(stubs, {
  swift: '#!/bin/sh\n[ "$1" != package ] || echo \'{"targets": [{"name": "zen", "path": "cli/Sources/zen", "dependencies": []}]}\'\n',
  mise: '#!/bin/sh\nwhile [ $# -gt 0 ]; do [ "$1" != --write-baseline ] || echo "[]" > "$2"; shift; done\n',
});

function fixture(changes = {}) {
  const root = mkdtempSync(join(scratch, 'repo-'));
  write(root, tree);
  for (const path of scripts) {
    mkdirSync(dirname(join(root, path)), { recursive: true });
    copyFileSync(join(repo, path), join(root, path));
  }
  write(root, changes);
  git(root, 'init', '-q', '-b', 'main');
  git(root, 'config', 'user.email', 'test@example.invalid');
  git(root, 'config', 'user.name', 'Test');
  git(root, 'add', '-A');
  git(root, 'commit', '-q', '-m', 'base');
  git(root, 'update-ref', 'refs/remotes/origin/main', 'HEAD');
  return root;
}

function run(root, command, ...args) {
  const env = { ...process.env, PATH: [stubs, process.env.PATH].join(delimiter) };
  return spawnSync(command, args, { cwd: root, encoding: 'utf8', env });
}

function assertFails({ status, stderr }, ...names) {
  assert.equal(status, 1, stderr);
  for (const name of names) assert.ok(stderr.includes(name), `${name} is not in: ${stderr}`);
}

function assertPasses({ status, stderr }) {
  assert.equal(status, 0, stderr);
}

const chromeRule = ['python3', 'bin/lib/serverkit_chrome_rule.py', '.', 'rule.yml'];
const reads = [
  [chromeRule, 'cli/Sources/ServerKit'],
  [chromeRule, 'apps/macos/Sources/ZenTerm'],
  [['bin/check-type-sizes'], 'cli/Sources'],
  [['bin/check-warnings'], 'apps/macos/Sources'],
  [['bin/check-warnings'], 'apps/macos/Tests'],
  [['bin/check-warnings'], 'cli/Sources'],
  [['bin/check-warnings'], 'cli/Tests'],
  [['bin/lint'], 'cli/Tests'],
  [['bin/lint'], 'docs'],
  [['bin/lint'], 'planning'],
  [['bin/lint'], 'README.md'],
  [['bin/check-path-lists'], 'docs/config', 'bin/ci-changes reads docs/config,'],
  [['bin/check-path-lists'], 'apps/linux', '.githooks/pre-commit reads apps/linux/*,'],
  [['bin/check-path-lists'], 'cli/Sources/zen', '.swiftlint.yml has a rule for Sources/zen/'],
];

for (const [command, path, named = path] of reads) {
  test(`${command.slice(0, 2).join(' ')} fails and names ${path} once it is renamed`, () => {
    const root = fixture();
    renameSync(join(root, path), join(root, `${path}-renamed`));
    assertFails(run(root, ...command), named, 'matches no file');
  });
}

test('the same checks pass with every folder in place', () => {
  const root = fixture();
  for (const command of [chromeRule, ['bin/check-type-sizes'], ['bin/lint'], ['bin/check-path-lists']]) {
    assertPasses(run(root, ...command));
  }
  assert.doesNotMatch(run(root, 'bin/check-warnings').stderr, /matches no file/);
});

test('a folder left with no Swift file fails like a missing one', () => {
  const root = fixture({ 'cli/Sources/ServerKit/README.md': 'moved\n' });
  rmSync(join(root, 'cli/Sources/ServerKit/TerminalWatch.swift'));
  assertFails(run(root, ...chromeRule), 'cli/Sources/ServerKit/*.swift');
});

test('a hook or a lint config whose paths cannot be read fails', () => {
  for (const path of ['.githooks/pre-commit', '.swiftlint.yml']) {
    assertFails(run(fixture({ [path]: 'rewritten\n' }), 'bin/check-path-lists'), `found no path in ${path}`);
  }
});

test('linting a named file does not need the folders of a whole-tree run', () => {
  const root = fixture();
  for (const path of ['docs', 'planning', 'cli/Tests', 'apps/macos/Tests']) rmSync(join(root, path), { recursive: true });
  assertPasses(run(root, 'bin/lint', 'cli/Sources/zen/main.swift'));
});

test('a Linux zen input that no longer exists fails, so a change to its new place is not skipped', () => {
  assertFails(run(fixture(), 'bin/ci-linux-zen-paths', 'HEAD'), 'vendor/ghostty');
  const { status, stdout, stderr } = run(repo, 'bin/ci-linux-zen-paths', 'HEAD');
  assert.equal(status, 0, stderr);
  assert.equal(stdout, 'false\n');
});

const outside = [
  ['a file compiled in', `${linux}/page.rs`, `include_str!("../../../../macos/Sources/ZenTerm/Resources/page/base.css")`, `${resources}/page/base.css`],
  ['a folder a test reads', `${linux}/brand_tests.rs`, `root.join("../../../macos/Sources/ZenTerm/Resources")`, resources],
  ['a name filled in later', `${linux}/marks.rs`, `format!("../../../macos/Sources/ZenTerm/Resources/{name}.svg")`, resources],
  ['a path from the repo root', `${linux}/root.rs`, `root.ancestors().nth(4).unwrap().join("docs/architecture.md")`, 'docs/architecture.md'],
  ['a file the core compiles in', `${core}/theme.rs`, `include_str!("../../../../docs/architecture.md")`, 'docs/architecture.md'],
  ['a crate', 'apps/linux/Cargo.toml', `kit = { path = "../../cli/Sources/zen" }`, 'cli/Sources/zen'],
];

for (const [what, path, code, named] of outside) {
  test(`the Linux app cannot read ${what} that its CI filter does not name`, () => {
    assertFails(run(fixture({ [path]: code }), 'bin/check-path-lists'), `${path} names ${named},`);
  });
}

function needed(...files) {
  const { status, stdout, stderr } = spawnSync(join(repo, 'bin/ci-changes'), { encoding: 'utf8', input: `${files.join('\n')}\n` });
  assert.equal(status, 0, stderr);
  return Object.fromEntries(stdout.trim().split('\n').map((line) => line.split('=')));
}

const none = { linux_app: 'false', bridge: 'false', ios_app: 'false', code: 'false' };

test('a change to one file the Linux app uses runs the Linux app', () => {
  for (const path of ['core/assets/page/base.css', 'core/assets/icons/claude.svg', processIcon, 'cli/Sources/AgentSetup/Pages/markdown/markdown.js']) {
    assert.equal(needed(path).linux_app, 'true', path);
    assert.equal(needed('planning/specs/plan.md', path).linux_app, 'true', path);
  }
});

test('an unrelated Mac file runs the macOS tests and no other app', () => {
  assert.deepEqual(needed('apps/macos/Sources/ZenTerm/App/WindowController.swift'), { ...none, code: 'true' });
});

test('docs run nothing, except the ones a macOS test reads', () => {
  assert.deepEqual(needed('planning/specs/plan.md', 'docs/architecture.md', 'AGENTS.md'), none);
  assert.deepEqual(needed('planning/specs/plan.md', 'docs/config/config'), { ...none, code: 'true' });
});

test('an empty list leaves the other outputs out, so every job runs', () => {
  assert.deepEqual(needed(), { code: 'true' });
});
