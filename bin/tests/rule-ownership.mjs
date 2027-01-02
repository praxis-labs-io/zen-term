import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { after, test } from 'node:test';
import { fileURLToPath } from 'node:url';

const scratch = mkdtempSync(join(tmpdir(), 'zen-rule-ownership-'));
after(() => rmSync(scratch, { recursive: true, force: true }));
const repo = fileURLToPath(new URL('../..', import.meta.url));
const check = join(repo, 'bin/lib/rule_ownership.py');
const hook = join(repo, '.claude/hooks/refuse-rule-copy.py');
const linux = 'apps/linux/crates/zenterm-linux/src';
const ios = 'apps/ios/ZenTerm';

const view = `use gtk4::prelude::*;

pub fn header(title: &str) -> gtk4::Label {
    gtk4::Label::new(Some(title))
}
`;

const rules = `pub fn order(names: &mut [String]) {
    names.sort();
}

#[cfg(test)]
mod tests {
    #[test]
    fn sorts() {}
}
`;

const bridgeRules = `/** One color laid on another. */
export function mixed(over, under) {
  return over + under;
}

const SENDER = /from="([^"]*)"/;
`;

const phoneColors = `import SwiftUI

struct Theme {
    static let zenInk = Theme()
    var ink: Color { .white }
}
`;

const ownership = {
  rows: [
    { ticket: 'ZEN-1', rule: 'Naming', core: 'naming', state: 'moved', mac: {}, linux: {} },
    {
      ticket: 'ZEN-2',
      rule: 'Workspace order',
      core: 'workspaces',
      state: 'pending',
      mac: { 'apps/macos/Sources/ZenTerm/WorkspaceOrder.swift': ['WorkspaceOrder'] },
      linux: { [`${linux}/order.rs`]: ['order'] },
    },
    {
      ticket: null,
      rule: 'Chrome colors',
      core: 'naming',
      state: 'pending',
      mac: {},
      linux: {},
      bridge: { 'bridge/theme.mjs': ['mixed'] },
      ios: { [`${ios}/Theme.swift`]: ['zenInk'] },
    },
  ],
  platform: { [`${linux}/socket.rs`]: 'binds the control socket' },
  mixed: { [`${linux}/palette.rs`]: 'draws the palette and ranks its rows' },
};

const tree = {
  'core/ownership.json': JSON.stringify(ownership, null, 2),
  'core/Cargo.toml': '[workspace]\nmembers = ["crates/zenterm-core"]\n',
  'core/crates/zenterm-core/Cargo.toml': '[package]\nname = "zenterm-core"\n\n[dependencies]\nserde = "1"\n',
  'core/crates/zenterm-core/src/lib.rs': 'pub mod naming;\n\n#[cfg(test)]\nmod tests;\n',
  'core/crates/zenterm-core/src/naming.rs': 'pub fn name() {}\n',
  'apps/macos/Sources/ZenTerm/WorkspaceOrder.swift': 'struct WorkspaceOrder {\n    let names: [String]\n}\n',
  'apps/macos/Sources/ZenTerm/App.swift': 'struct App {}\n',
  'cli/Sources/zen/main.swift': 'struct Zen {}\n',
  [`${linux}/main.rs`]: `mod order;\nmod socket;\nmod view;\n\nfn main() {\n    let _ = gtk4::Application::builder();\n}\n`,
  [`${linux}/view.rs`]: view,
  [`${linux}/order.rs`]: rules,
  [`${linux}/socket.rs`]: 'pub fn bind() {}\n',
  [`${linux}/palette.rs`]: `${view}\npub fn rank(rows: &mut [i32]) {\n    rows.sort();\n}\n`,
  [`${linux}/order_tests.rs`]: 'fn plain_rule_test() {}\n',
  [`${ios}/Theme.swift`]: phoneColors,
  'bridge/theme.mjs': bridgeRules,
};

function git(root, ...args) {
  const result = spawnSync('git', ['-C', root, ...args], { encoding: 'utf8' });
  assert.equal(result.status, 0, result.stderr);
  return result.stdout;
}

function write(root, files) {
  for (const [path, text] of Object.entries(files)) {
    mkdirSync(dirname(join(root, path)), { recursive: true });
    writeFileSync(join(root, path), text);
  }
}

function fixture() {
  const root = mkdtempSync(join(scratch, 'repo-'));
  git(root, 'init', '-q', '-b', 'main');
  git(root, 'config', 'user.email', 'test@example.invalid');
  git(root, 'config', 'user.name', 'Test');
  write(root, tree);
  git(root, 'add', '-A');
  git(root, 'commit', '-q', '-m', 'base');
  git(root, 'update-ref', 'refs/remotes/origin/main', 'HEAD');
  return root;
}

function edited(path, change) {
  const root = fixture();
  const file = join(root, path);
  writeFileSync(file, change(readFileSync(file, 'utf8')));
  return root;
}

function setOwnership(root, change) {
  const path = join(root, 'core/ownership.json');
  const data = JSON.parse(readFileSync(path, 'utf8'));
  change(data);
  writeFileSync(path, JSON.stringify(data, null, 2));
}

function runCheck(root) {
  const result = spawnSync('python3', [check, '--root', root], { encoding: 'utf8' });
  assert.equal(result.error, undefined);
  return { status: result.status, stderr: result.stderr };
}

function assertFails(root, pattern) {
  const { status, stderr } = runCheck(root);
  assert.equal(status, 1, stderr);
  assert.match(stderr, pattern);
}

function assertPasses(root) {
  const { status, stderr } = runCheck(root);
  assert.equal(status, 0, stderr);
}

test('the fixture tree passes with no rule moved', () => {
  assertPasses(fixture());
});

test('a new Linux file with no UI code and no row fails and names zenterm-core', () => {
  const root = fixture();
  write(root, { [`${linux}/attention.rs`]: rules });
  assertFails(root, /attention\.rs holds no UI code and is not in core\/ownership\.json.*zenterm-core/);
});

test('an import alone does not make a rule file a view', () => {
  const root = fixture();
  write(root, {
    [`${linux}/attention.rs`]: `use gtk4::prelude::*;\nuse gtk4::{Label, glib};\n\n${rules}\npub fn id() -> String {\n    glib::uuid_string_random().to_string()\n}\n// gtk4::Label in a comment\npub const WORD: &str = "gtk4::Label";\n`,
  });
  assertFails(root, /attention\.rs holds no UI code/);
});

test('a new view file, a test file and a file a row lists pass', () => {
  const root = fixture();
  write(root, {
    [`${linux}/banner.rs`]: `use gtk4::{Label, prelude::*};\n\npub fn banner() -> Label {\n    Label::new(None)\n}\n`,
    [`${linux}/banner_tests.rs`]: rules,
    [`${linux}/chrome/tests.rs`]: rules,
  });
  assertPasses(root);
});

test('a file waiting on a ticket fails when its non-test code grows', () => {
  const root = edited(`${linux}/order.rs`, (text) => `pub fn reverse(names: &mut [String]) {\n    names.reverse();\n}\n\n${text}`);
  assertFails(root, /order\.rs grew from 3 lines of non-test code on its merge base to 6.*waits on ZEN-2.*Move code out of it first/s);
});

test('a frozen file may grow its tests and may shrink', () => {
  const grownTests = edited(`${linux}/order.rs`, (text) => text.replace('fn sorts() {}', 'fn sorts() {}\n\n    #[test]\n    fn keeps() {}'));
  assertPasses(grownTests);
  const shrunk = edited(`${linux}/order.rs`, (text) => text.replace('    names.sort();\n', ''));
  assertPasses(shrunk);
});

test('a file that mixes views and rules fails when it grows', () => {
  const root = edited(`${linux}/palette.rs`, (text) => `${text}\npub fn first(rows: &[i32]) -> Option<i32> {\n    rows.first().copied()\n}\n`);
  assertFails(root, /palette\.rs grew from .* mixes views and rules/);
});

test('a bridge file that copies a rule fails when its code grows, and its comments may grow', () => {
  const grown = edited('bridge/theme.mjs', (text) => `${text}const WHITE = "#ffffff";\n`);
  assertFails(grown, /bridge\/theme\.mjs grew from 4 lines of non-test code on its merge base to 5.*copies a rule of core module naming \(Chrome colors\)/);
  assertPasses(edited('bridge/theme.mjs', (text) => `// The color\n// on top.\n${text}`));
});

test('an iPhone file that copies a rule fails when it grows', () => {
  const root = edited(`${ios}/Theme.swift`, (text) => text.replace('    var ink', '    static let zenPaper = Theme()\n    var ink'));
  assertFails(root, /Theme\.swift grew from 5 lines of non-test code on its merge base to 6.*copies a rule of core module naming.*a rule into bridge\//);
});

test('a new iPhone file that draws nothing fails unless it is listed, and a view, a shape or a transition passes', () => {
  const root = fixture();
  write(root, {
    [`${ios}/Arrival.swift`]: 'import UIKit\n\n// A View asks this.\nfunc hasArrived(_ text: String) -> Bool { text == "View" }\n',
    [`${ios}/Dot.swift`]: 'import SwiftUI\n\nstruct Dot: View {\n    var body: some View { Circle() }\n}\n',
    [`${ios}/Tail.swift`]: 'import SwiftUI\n\nstruct Tail: Shape {\n    func path(in rect: CGRect) -> Path { Path(rect) }\n}\n',
    [`${ios}/Arrives.swift`]: 'import SwiftUI\n\nextension AnyTransition {\n    static var arrives: AnyTransition { .opacity }\n}\n',
  });
  const { status, stderr } = runCheck(root);
  assert.equal(status, 1);
  assert.match(stderr, /^✗ apps\/ios\/ZenTerm\/Arrival\.swift holds no UI code .* a rule belongs in bridge\/[^\n]*\n$/);
  setOwnership(root, (data) => {
    data.platform[`${ios}/Arrival.swift`] = 'reads the clipboard';
  });
  assertPasses(root);
});

test('a row holds the bridge and the iPhone app to the names it lists, pending or moved', () => {
  for (const [path, name] of [['bridge/theme.mjs', 'mixed'], [`${ios}/Theme.swift`, 'zenInk']]) {
    const renamed = edited(path, (text) => text.replace(name, 'another'));
    assertFails(renamed, new RegExp(`names ${name} in ${path}, which no longer declares it`));
    const moved = fixture();
    setOwnership(moved, (data) => {
      data.rows[2].state = 'moved';
    });
    assertFails(moved, new RegExp(`but ${path} still declares ${name}`));
  }
});

test("a moved row fails while the Mac's old type is still declared, and passes once only a caller stays", () => {
  const moved = (data) => {
    data.rows[1].state = 'moved';
    data.rows[1].core = 'naming';
  };
  const stale = fixture();
  setOwnership(stale, moved);
  assertFails(stale, /ZEN-2 is moved to zenterm-core module naming, but apps\/macos\/Sources\/ZenTerm\/WorkspaceOrder\.swift still declares WorkspaceOrder/);

  const done = fixture();
  setOwnership(done, moved);
  write(done, { 'apps/macos/Sources/ZenTerm/WorkspaceOrder.swift': 'extension WorkspaceOrder {\n    func shown() {}\n}\n' });
  rmSync(join(done, `${linux}/order.rs`));
  rmSync(join(done, `${linux}/order_tests.rs`));
  write(done, { [`${linux}/main.rs`]: tree[`${linux}/main.rs`].replace('mod order;\n', '') });
  assertPasses(done);
});

test("a moved row fails while Linux's old copy is declared in a file new since the merge base", () => {
  const root = fixture();
  setOwnership(root, (data) => {
    data.rows[1].state = 'moved';
    data.rows[1].core = 'naming';
    data.rows[1].mac = {};
  });
  rmSync(join(root, `${linux}/order.rs`));
  write(root, { [`${linux}/ordering.rs`]: rules });
  assertFails(root, /ZEN-2 is moved .* but apps\/linux\/crates\/zenterm-linux\/src\/ordering\.rs still declares order/);
});

test('a name that files older than the merge base also declare fails nothing, pending or moved', () => {
  const root = fixture();
  write(root, {
    [`${linux}/socket.rs`]: 'pub fn bind() {}\n\npub fn order() {}\n',
    'apps/macos/Sources/ZenTerm/Other.swift': 'func shown() {\n    let WorkspaceOrder = 1\n}\n',
  });
  git(root, 'add', '-A');
  git(root, 'commit', '-q', '-m', 'callers');
  git(root, 'update-ref', 'refs/remotes/origin/main', 'HEAD');
  assertPasses(root);
  setOwnership(root, (data) => {
    data.rows[1].state = 'moved';
    data.rows[1].core = 'naming';
  });
  write(root, { 'apps/macos/Sources/ZenTerm/WorkspaceOrder.swift': 'extension WorkspaceOrder {}\n', [`${linux}/order.rs`]: 'pub fn caller() {}\n' });
  setOwnership(root, (data) => {
    data.platform[`${linux}/order.rs`] = 'calls the core';
  });
  assertPasses(root);
});

test('a name fails nothing in a file that only moved folders, and fails in the listed file or a new one under either root', () => {
  const moved = (data) => {
    data.rows[1].state = 'moved';
    data.rows[1].core = 'naming';
    data.rows[1].linux = {};
  };
  const base = () => {
    const root = fixture();
    write(root, { 'apps/macos/Sources/ZenTerm/Other.swift': 'func shown() {\n    let WorkspaceOrder = 1\n}\n' });
    rmSync(join(root, `${linux}/order.rs`));
    git(root, 'add', '-A');
    git(root, 'commit', '-q', '-m', 'callers');
    git(root, 'update-ref', 'refs/remotes/origin/main', 'HEAD');
    setOwnership(root, moved);
    return root;
  };
  const folder = base();
  rmSync(join(folder, 'apps/macos/Sources/ZenTerm/WorkspaceOrder.swift'));
  mkdirSync(join(folder, 'cli/Sources/zen'), { recursive: true });
  git(folder, 'mv', 'apps/macos/Sources/ZenTerm/Other.swift', 'cli/Sources/zen/Other.swift');
  assertPasses(folder);

  write(folder, { 'cli/Sources/zen/Order.swift': 'struct WorkspaceOrder {}\n' });
  assertFails(folder, /but cli\/Sources\/zen\/Order\.swift still declares WorkspaceOrder/);

  const listed = base();
  git(listed, 'mv', 'apps/macos/Sources/ZenTerm/WorkspaceOrder.swift', 'apps/macos/Sources/ZenTerm/Sorting.swift');
  assertFails(listed, /but apps\/macos\/Sources\/ZenTerm\/Sorting\.swift still declares WorkspaceOrder/);
});

test("a moved row's Linux file that stays with no UI code needs another row", () => {
  const root = fixture();
  setOwnership(root, (data) => {
    data.rows[1].state = 'moved';
    data.rows[1].core = 'naming';
    data.rows[1].mac = {};
  });
  write(root, { [`${linux}/order.rs`]: 'pub fn caller() {}\n' });
  assertFails(root, /order\.rs holds no UI code and is not in core\/ownership\.json/);
});

test('a listed file that names no declaration fails', () => {
  const root = fixture();
  setOwnership(root, (data) => {
    data.rows[1].linux[`${linux}/order.rs`] = [];
  });
  assertFails(root, /ZEN-2 lists apps\/linux\/crates\/zenterm-linux\/src\/order\.rs with no declaration/);
});

test('a frozen file keeps its limit when it is renamed, and a new frozen file starts at none', () => {
  const renamed = fixture();
  git(renamed, 'mv', `${linux}/order.rs`, `${linux}/ordering.rs`);
  setOwnership(renamed, (data) => {
    data.rows[1].linux = { [`${linux}/ordering.rs`]: ['order'] };
  });
  assertPasses(renamed);
  write(renamed, { [`${linux}/ordering.rs`]: `pub fn reverse() {}\n\n${rules}` });
  assertFails(renamed, /ordering\.rs grew from 3 lines of non-test code on its merge base to 4/);

  const added = fixture();
  write(added, { [`${linux}/attention.rs`]: rules });
  setOwnership(added, (data) => {
    data.rows[1].linux[`${linux}/attention.rs`] = ['order'];
  });
  assertFails(added, /attention\.rs grew from 0 lines of non-test code on its merge base to 3/);
});

test('a frozen file moved on disk without git mv keeps its limit', () => {
  const root = fixture();
  renameSync(join(root, linux, 'order.rs'), join(root, linux, 'ordering.rs'));
  setOwnership(root, (data) => {
    data.rows[1].linux = { [`${linux}/ordering.rs`]: ['order'] };
  });
  assertPasses(root);
  write(root, { [`${linux}/ordering.rs`]: `pub fn reverse() {}\n\n${rules}` });
  assertFails(root, /ordering\.rs grew from 3 lines of non-test code on its merge base to 4/);
});

test('a #[test] function outside a test module, and the blank line before it, are not growth', () => {
  assertPasses(edited(`${linux}/order.rs`, (text) => `${text}\n#[test]\nfn standalone() {\n    assert!(true);\n}\n`));
});

test('a row with no state fails with its message, not a traceback', () => {
  const root = fixture();
  setOwnership(root, (data) => {
    delete data.rows[1].state;
  });
  const { status, stderr } = runCheck(root);
  assert.equal(status, 1);
  assert.match(stderr, /ZEN-2: state is None, and it must be pending or moved/);
  assert.doesNotMatch(stderr, /Traceback/);
});

test('a test item ends at its own body, field or arm, and no later', () => {
  const tests = edited(`${linux}/order.rs`, (text) => `${text}#[cfg(test)]\nfn bytes() -> [u8; 4] {\n    let b = [0; 4];\n    b\n}\n`);
  assertPasses(tests);
  const field = edited(`${linux}/order.rs`, (text) => text.replace('pub fn order', 'pub struct Probe {\n    #[cfg(test)]\n    probe: u8,\n    kept: u8,\n}\n\npub fn order'));
  assertFails(field, /order\.rs grew from 3 lines of non-test code on its merge base to 6/);
});

test('a listed path that no longer exists fails, so a rename updates the row', () => {
  const renamed = fixture();
  git(renamed, 'mv', `${linux}/order.rs`, `${linux}/ordering.rs`);
  assertFails(renamed, /ZEN-2 lists apps\/linux\/crates\/zenterm-linux\/src\/order\.rs, which does not exist/);

  const platform = fixture();
  git(platform, 'mv', `${linux}/socket.rs`, `${linux}/listener.rs`);
  assertFails(platform, /lists apps\/linux\/crates\/zenterm-linux\/src\/socket\.rs, which does not exist/);
});

test('a renamed source folder fails even once every row names its new place', () => {
  for (const [folder, renamed] of [[linux, `${linux}-renamed`], ['apps/macos/Sources', 'apps/macos/Code'], ['cli/Sources', 'cli/Code'], [ios, `${ios}-renamed`], ['bridge', 'phone-bridge']]) {
    const root = fixture();
    renameSync(join(root, folder), join(root, renamed));
    const path = join(root, 'core/ownership.json');
    writeFileSync(path, readFileSync(path, 'utf8').replaceAll(`${folder}/`, `${renamed}/`));
    const { status, stderr } = runCheck(root);
    assert.equal(status, 1, folder);
    assert.ok(stderr.includes(`rule_ownership.py reads ${folder}/*.`), stderr);
  }
});

test('a pending row whose name its file no longer declares fails', () => {
  const root = edited('apps/macos/Sources/ZenTerm/WorkspaceOrder.swift', (text) => text.replace('WorkspaceOrder', 'WorkspaceSort'));
  assertFails(root, /ZEN-2 names WorkspaceOrder in apps\/macos\/Sources\/ZenTerm\/WorkspaceOrder\.swift, which no longer declares it/);
});

test('a zenterm-core module with no row fails', () => {
  const root = fixture();
  write(root, {
    'core/crates/zenterm-core/src/lib.rs': 'pub mod naming;\nmod attention;\n',
    'core/crates/zenterm-core/src/attention.rs': 'pub fn seen() {}\n',
  });
  assertFails(root, /zenterm-core module attention has no row/);
});

test('a core crate that depends on a UI library fails', () => {
  const crate = edited('core/crates/zenterm-core/Cargo.toml', (text) => `${text}gtk = { package = "gtk4", version = "0.10" }\n`);
  assertFails(crate, /core\/crates\/zenterm-core\/Cargo\.toml depends on gtk4, a UI library/);
  const workspace = edited('core/Cargo.toml', (text) => `${text}\n[workspace.dependencies]\nglib = "0.21"\n`);
  assertFails(workspace, /core\/Cargo\.toml depends on glib, a UI library/);
  const locked = fixture();
  write(locked, { 'core/Cargo.lock': '[[package]]\nname = "gdk4"\nversion = "0.10.0"\n' });
  assertFails(locked, /core\/Cargo\.lock holds gdk4/);
});

function runHook(root, tool, input, env = {}) {
  const result = spawnSync('python3', [hook], {
    input: JSON.stringify({ tool_name: tool, tool_input: input, cwd: root }),
    encoding: 'utf8',
    env: { ...process.env, ...env },
  });
  assert.equal(result.error, undefined);
  return { status: result.status, stderr: result.stderr };
}

test('the hook refuses a new rule file under linux and allows a view file', () => {
  const root = fixture();
  const refused = runHook(root, 'Write', { file_path: join(root, linux, 'attention.rs'), content: rules });
  assert.equal(refused.status, 2);
  assert.match(refused.stderr, /^Refused: .*attention\.rs holds no UI code.*zenterm-core/);
  const allowed = runHook(root, 'Write', { file_path: join(root, linux, 'banner.rs'), content: view });
  assert.deepEqual(allowed, { status: 0, stderr: '' });
});

test('the hook refuses growth in a frozen file and allows a test, a shrink and another folder', () => {
  const root = fixture();
  const file = join(root, linux, 'order.rs');
  const grown = runHook(root, 'Edit', { file_path: file, old_string: '    names.sort();\n', new_string: '    names.sort();\n    names.dedup();\n' });
  assert.equal(grown.status, 2);
  assert.match(grown.stderr, /order\.rs grew from 3 lines of non-test code on its merge base to 4/);
  const tested = runHook(root, 'Edit', { file_path: file, old_string: 'fn sorts() {}', new_string: 'fn sorts() {}\n    #[test]\n    fn keeps() {}' });
  assert.equal(tested.status, 0, tested.stderr);
  const shrunk = runHook(root, 'MultiEdit', { file_path: file, edits: [{ old_string: '    names.sort();\n', new_string: '' }] });
  assert.equal(shrunk.status, 0, shrunk.stderr);
  const elsewhere = runHook(root, 'Write', { file_path: join(root, 'core/crates/zenterm-core/src/order.rs'), content: rules });
  assert.equal(elsewhere.status, 0, elsewhere.stderr);
});

test('the hook refuses growth in a bridge copy and a new iPhone rule file, and allows a new bridge file', () => {
  const root = fixture();
  const grown = runHook(root, 'Edit', { file_path: join(root, 'bridge/theme.mjs'), old_string: '  return over', new_string: '  over += 1;\n  return over' });
  assert.equal(grown.status, 2);
  assert.match(grown.stderr, /bridge\/theme\.mjs grew from 4 lines/);
  const added = runHook(root, 'Write', { file_path: join(root, ios, 'Arrival.swift'), content: 'func hasArrived() -> Bool { true }\n' });
  assert.equal(added.status, 2);
  assert.match(added.stderr, /Arrival\.swift holds no UI code/);
  const own = runHook(root, 'Write', { file_path: join(root, 'bridge/pictures.mjs'), content: bridgeRules });
  assert.deepEqual(own, { status: 0, stderr: '' });
});

test('the hook refuses a new file a pending row lists when it holds non-test code', () => {
  const root = fixture();
  setOwnership(root, (data) => {
    data.rows[1].linux[`${linux}/attention.rs`] = ['order'];
  });
  const refused = runHook(root, 'Write', { file_path: join(root, linux, 'attention.rs'), content: rules });
  assert.equal(refused.status, 2);
  assert.match(refused.stderr, /attention\.rs grew from 0 lines of non-test code on its merge base to 3/);
});

test('the hook allows every edit it cannot decide', () => {
  const root = fixture();
  const file = join(root, linux, 'order.rs');
  assert.equal(runHook(root, 'Edit', { file_path: file, old_string: 'not in the file', new_string: 'x\n'.repeat(9) }).status, 0);
  assert.equal(runHook(root, 'Edit', { file_path: file, old_string: '    names.sort();\n', new_string: '\n'.repeat(9) }, { RULE_OWNERSHIP_BASE_REF: 'no-such-ref' }).status, 0);
  writeFileSync(join(root, 'core/ownership.json'), '{');
  assert.equal(runHook(root, 'Write', { file_path: join(root, linux, 'attention.rs'), content: rules }).status, 0);
  const bad = spawnSync('python3', [hook], { input: 'not json', encoding: 'utf8' });
  assert.equal(bad.status, 0);
});

function withScripts(root) {
  for (const path of ['bin/check-rule-ownership', 'bin/lib/repo_files.py', 'bin/lib/rule_ownership.py', '.githooks/pre-commit']) {
    mkdirSync(dirname(join(root, path)), { recursive: true });
    copyFileSync(join(repo, path), join(root, path));
  }
  return root;
}

function preCommit(root) {
  const result = spawnSync('bash', ['.githooks/pre-commit'], { cwd: root, encoding: 'utf8' });
  assert.equal(result.error, undefined);
  return { status: result.status, stderr: result.stderr };
}

test('the pre-commit hook checks ownership when app, bridge, core or Swift files are staged', () => {
  const root = withScripts(fixture());
  write(root, { [`${linux}/attention.rs`]: rules });
  git(root, 'add', `${linux}/attention.rs`);
  const staged = preCommit(root);
  assert.equal(staged.status, 1);
  assert.match(staged.stderr, /attention\.rs holds no UI code/);

  for (const path of ['bridge/theme.mjs', `${ios}/Theme.swift`]) {
    git(root, 'reset', '-q');
    writeFileSync(join(root, path), `${tree[path]}let more = 1;\n`);
    git(root, 'add', path);
    assert.equal(preCommit(root).status, 1, path);
  }

  git(root, 'reset', '-q');
  write(root, { 'docs/notes.md': 'notes\n' });
  git(root, 'add', 'docs/notes.md');
  assert.deepEqual(preCommit(root), { status: 0, stderr: '' });
});
