import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, test } from 'node:test';
import { fileURLToPath } from 'node:url';

const root = mkdtempSync(join(tmpdir(), 'zen-appcast-'));
after(() => rmSync(root, { recursive: true, force: true }));
const script = fileURLToPath(new URL('../release-appcast', import.meta.url));
const fixture = name => fileURLToPath(new URL(`fixtures/${name}`, import.meta.url));
const release = [
  '--version', '2.1.0', '--build', '1452', '--dmg-name', 'ZenTerm-2.1.0-arm64.dmg',
  '--signature', 'sparkle:edSignature="Zml4dHVyZQ==" length="75296248"',
  '--published', 'Sat, 19 Dec 2026 20:05:11 +0000',
];

function run(command, notes, ...options) {
  const file = join(root, 'notes.md');
  writeFileSync(file, notes);
  const { status, stdout, stderr } = spawnSync(script, [command, file, ...options], { encoding: 'utf8' });
  return { status, stdout, stderr };
}
const card = (...lines) => `Prose.\n\n<!-- card\n${lines.join('\n')}\n-->\n\n## New\n\n- Not in the card\n`;

test('the fixture notes generate the appcast ReleaseAppcastTests reads', () => {
  const { status, stdout, stderr } = run('write', readFileSync(fixture('release-notes.md'), 'utf8'), ...release);
  assert.equal(status, 0, stderr);
  assert.equal(stdout, readFileSync(fixture('appcast.xml'), 'utf8'));
});

test('notes with no card block publish plain bullets and no metadata', () => {
  const { status, stdout } = run('write', '- Fixed: a crash\r\n* Second\n- \n\nProse\n', ...release);
  assert.equal(status, 0);
  assert.match(stdout, /<!\[CDATA\[\n- Fixed: a crash\n- Second\n\]\]>/);
  assert.doesNotMatch(stdout, /zenTermHighlights/);
});

test('check prints the published bullets', () => {
  const { status, stdout } = run('check', card('* [key-round] Ports: Click localhost:3000: it opens.', '', '- A:  B'));
  assert.equal(status, 0);
  assert.equal(stdout, '- Ports: Click localhost:3000: it opens.\n- A: B\n');
});

for (const [name, notes, reason] of [
  ['no bullets', '## New\n\nProse.\n', /no highlights/],
  ['blank bullets', '- \n*  \n', /no highlights/],
  ['an empty card, with bullets elsewhere', card(), /no highlights/],
  ['an unclosed card', '<!-- card\n- A: B\n', /line of its own/],
  ['a card closed on a bullet line', '<!-- card\n- A: B -->\n', /line of its own/],
  ['a comment end inside a bullet', card('- A: use --> now', '- C: D'), /closes the block early/],
  ['the other comment end inside a bullet', card('- A: use --!> now'), /closes the block early/],
  ['two cards', card('- A: B') + card('- C: D'), /one '<!-- card/],
  ['an unknown icon', card('- [rocket] A: B'), /icon must be one of/],
  ['an icon with no space after it', card('- [globe]A: B'), /icon must be one of/],
  ['two icons', card('- [globe] [server] A: B'), /one icon/],
  ['an icon outside the card', '- [globe] A: B\n', /only inside/],
  ['no sentence', card('- [globe] A:'), /title and a sentence/],
  ['an unstructured bullet', card('- A: B', '- Just a line'), /title and a sentence/],
  ['a wrapped bullet', card('- A: B', '  and more'), /one-line/],
  ['seven highlights', card(...Array(7).fill('- A: B')), /7 highlights/],
  ['a CDATA terminator', card('- A: B ]]> C'), /breaks the appcast/],
  ['a control character', card('- A: B \u0007 C'), /breaks the appcast/],
]) {
  test(`${name} cannot ship`, () => {
    for (const { status, stdout, stderr } of [run('check', notes), run('write', notes, ...release)]) {
      assert.equal(status, 1);
      assert.equal(stdout, '');
      assert.match(stderr, reason);
    }
  });
}
