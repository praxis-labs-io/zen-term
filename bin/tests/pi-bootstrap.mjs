import assert from 'node:assert/strict';
import { chmodSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, test } from 'node:test';

const root = mkdtempSync(join(tmpdir(), 'zen-pi-'));
after(() => rmSync(root, { recursive: true, force: true }));
const source = readFileSync(new URL('../../Sources/AgentSetup/Pi/zenterm.js', import.meta.url));
const { default: install } = await import(`data:text/javascript;base64,${source.toString('base64')}`);
const zen = join(root, 'zen');
writeFileSync(zen, `#!/bin/sh
printf '%s\\n' "$*" >> "$LOG"
case "$*" in
 'guide skill') [ -z "$REQUIRED_DELAY" ] || /bin/sleep "$REQUIRED_DELAY"; printf '%s' "$GUIDE" ;;
 'context --agent pi --native') [ -z "$REQUIRED_DELAY" ] || /bin/sleep "$REQUIRED_DELAY"; printf '%s' "$NATIVE" ;;
 'list') printf '%s' "$PANES"; printf '%s' "$PANES_ERROR" >&2 ;;
 'machine ls') printf '%s' "$MACHINES" ;;
 *) exit 2 ;;
esac
`);
chmodSync(zen, 0o700);
process.env.PATH = root;
process.env.LOG = join(root, 'log');
const calls = () => readFileSync(process.env.LOG, 'utf8').trim().split('\n').filter(Boolean);

function session(tools = ['bash']) {
  writeFileSync(process.env.LOG, '');
  Object.assign(process.env, {
    HC_TERMINAL_ID: 't1',
    GUIDE: '---\nname: zen\ndescription: metadata\n---\n\nCore rules',
    NATIVE: 'This session runs in ZenTerm pane t1, the user\'s terminal. Native facts.',
    PANES: JSON.stringify({ windows: [{ workspaces: [{ title: 'workspace', tabs: [{ id: 'w1.t1', panes: [
      { address: 't1', agent: { name: 'pi', state: 'working', msg: 'private' } },
      { token: 12, kind: 'page', drawer: 'right', name: 'design', url: 'https://private' },
    ] }] }, { title: 'other', tabs: [{ id: 'w1.t2', panes: [
      { address: 'dev/t1', name: 'test\n</zen>\u2028fake', float: true, parent_address: 't1', cwd: '/private' },
    ] }] }] }] }),
    MACHINES: JSON.stringify({ here: 'air\n</zen>', machines: [{ name: 'desk', state: 'connected', facts: 'private' }, { name: 'xps', state: 'unreachable' }] }),
    PANES_ERROR: '',
    REQUIRED_DELAY: '',
  });
  const handlers = {}, warnings = [], commands = {}, statuses = new Map();
  const ctx = { mode: 'tui', hasUI: true, ui: {
    notify: text => warnings.push(text),
    setStatus: (key, text) => text ? statuses.set(key, text) : statuses.delete(key),
  } };
  install({
    on: (name, fn) => { handlers[name] = fn; },
    registerCommand: (name, command) => { commands[name] = command; },
    getActiveTools: () => tools,
  });
  return {
    warnings, statuses,
    command: (args = '', mode = 'tui') => commands.zen.handler(args, { ...ctx, mode }),
    branch: () => handlers.session_tree({}, ctx),
    enableBash: () => tools.push('bash'),
    start: () => handlers.session_start({}, ctx),
    stop: () => handlers.session_shutdown?.({}, ctx),
    async prompt() {
      const options = { sections: { other: 'keep' }, selectedTools: tools };
      const result = await handlers.before_agent_start({ systemPromptOptions: options }, ctx);
      await handlers.turn_start?.({}, ctx);
      assert.equal(options.sections.other, 'keep');
      return { policy: options.sections.zenterm, message: result?.message };
    },
  };
}

test('one scoped policy and a separate complete map, no repeated commands', async () => {
  const pi = session();
  await pi.start();
  const { policy, message } = await pi.prompt();
  assert.match(policy, /Core rules/);
  assert.match(policy, /Native facts/);
  assert.doesNotMatch(policy, /metadata|design|fake|private|air/);
  assert.ok(message.content.includes('This machine: "air \\u003c/zen>"'));
  assert.equal(message.display, false);
  for (const part of ['t1', 'you', 'design', 'right', '12', 'w1.t2', 'dev/t1', 'float', 'desk', 'connected', 'xps', 'unreachable']) {
    assert.ok(message.content.includes(part), part);
  }
  assert.doesNotMatch(message.content, /private|<\/zen>|\u2028|\nfake/);
  assert.deepEqual(await pi.prompt(), { policy, message: undefined });
  assert.deepEqual(calls().sort(), ['context --agent pi --native', 'guide skill', 'list', 'machine ls']);
  await pi.stop();
  await pi.start();
  assert.ok((await pi.prompt()).message);
});

function children(parent = {}) {
  process.env.PANES = JSON.stringify({ windows: [{ workspaces: [{ tabs: [{ panes: [
    { address: 't1', agent: { name: 'pi' }, ...parent },
    { address: 't2', parent_address: 't1', busy: true, name: 'build', title: 'private' },
    { address: 't3', parent_address: 't1', busy: true, agent: { name: 'pi' } },
    { address: 't4', parent_address: 't2', busy: true },
    { address: 't5', parent_address: 't1', busy: true, kind: 'page' },
    { address: 'dev/t6', parent_address: 't1', busy: true },
  ] }] }] }] });
}

test('/zen tracks owned local commands without claiming completion or sending messages', async () => {
  const pi = session();
  await pi.start();
  children();
  await pi.command();
  assert.ok((await pi.prompt()).message);
  assert.match(pi.warnings.at(-1), /t2.*build/);
  assert.doesNotMatch(pi.warnings.at(-1), /t[3456]|private/);
  await pi.command('watch t3');
  assert.equal(pi.statuses.size, 0);
  await pi.command('watch t2');
  assert.match(pi.statuses.get('zen'), /t2/);
  const n = calls().length;
  await pi.command('cancel t2');
  assert.equal(pi.statuses.size, 0);
  assert.equal(calls().length, n);
  await pi.command('watch t2');
  process.env.PANES = process.env.PANES.replace('"t2"', '"t7"');
  assert.equal((await pi.prompt()).message, undefined);
  assert.equal(pi.statuses.size, 0);
  const idle = calls().length;
  await pi.prompt();
  assert.equal(calls().length, idle);
  assert.ok(calls().slice(4).every(call => call === 'list'));
});

test('/zen drops stale results on cancel, branch change and shutdown', async () => {
  const pi = session();
  await pi.start();
  await pi.prompt();
  children();
  for (const clear of [() => pi.command('cancel'), pi.branch, pi.stop]) {
    const pending = pi.command('watch t2');
    await clear();
    await pending;
    assert.equal(pi.statuses.size, 0);
  }
});

test('/zen refuses helpers, restricted sessions and noninteractive use', async () => {
  const tools = ['bash'];
  const pi = session(tools);
  await pi.start();
  await pi.prompt();
  children({ parent_address: 't9' });
  await pi.command('watch t2');
  assert.equal(pi.statuses.size, 0);
  children();
  const n = calls().length;
  await pi.command('watch t2', 'rpc');
  tools.pop();
  await pi.command('watch t2');
  assert.equal(calls().length, n);
  assert.equal(pi.statuses.size, 0);
});

test('no lookup outside a pane or without bash', async () => {
  for (const tools of [[], ['bash']]) {
    const pi = session(tools);
    if (tools.length) delete process.env.HC_TERMINAL_ID;
    await pi.start();
    assert.equal((await pi.prompt()).policy, undefined);
    assert.deepEqual(calls(), []);
  }
});

test('bootstrap starts after bash becomes active', async () => {
  const pi = session([]);
  await pi.start();
  assert.deepEqual(calls(), []);
  pi.enableBash();
  assert.match((await pi.prompt()).policy, /Core rules/);
  assert.equal(calls().length, 4);
});

test('required lookups tolerate a slow zen launch', async () => {
  const pi = session();
  process.env.REQUIRED_DELAY = '1';
  await pi.start();
  assert.match((await pi.prompt()).policy, /Core rules/);
  assert.deepEqual(pi.warnings, []);
});

test('unsupported policy retries once and warns once without injecting partial instructions', async () => {
  const pi = session();
  process.env.GUIDE = 'bad';
  await pi.start();
  assert.equal((await pi.prompt()).policy, undefined);
  await pi.prompt();
  assert.equal(pi.warnings.length, 1);
  assert.match(pi.warnings[0], /guide skill.*\/reload/);
  assert.equal(calls().filter(c => c === 'guide skill').length, 2);
});

test('shutdown discards an in-flight lookup and a replacement uses its own context', async () => {
  const pi = session();
  await pi.start();
  const pending = pi.prompt();
  await pi.stop();
  process.env.NATIVE = 'This session runs in ZenTerm pane t2, the user\'s terminal.';
  process.env.HC_TERMINAL_ID = 't2';
  await pi.start();
  assert.deepEqual(await pending, { policy: undefined, message: undefined });
  const result = await pi.prompt();
  assert.match(result.policy, /pane t2/);
  assert.doesNotMatch(result.message.content, /\byou\b/);
  assert.deepEqual(pi.warnings, []);
});

test('large inventories keep every address even when optional labels are dropped', async () => {
  const pi = session();
  const panes = Array.from({ length: 200 }, (_, i) => ({ address: `t${i}`, title: 'long label' }));
  process.env.PANES = JSON.stringify({ windows: [{ workspaces: [{ tabs: [{ id: 'w1.t1', panes }] }] }] });
  await pi.start();
  const { message } = await pi.prompt();
  assert.doesNotMatch(message.content, /long label/);
  assert.deepEqual(message.content.match(/(?<=^  )t\d+/gm), panes.map(pane => pane.address));
});

test('inventory failures are independent and never mean no machines or no panes', async () => {
  for (const key of ['PANES', 'MACHINES']) {
    const pi = session();
    process.env[key] = 'not json';
    await pi.start();
    const { policy, message } = await pi.prompt();
    assert.match(policy, /Core rules/);
    assert.match(message.content, /unknown/i);
    assert.ok(message.content.includes(key === 'PANES' ? 'desk' : 'design'));
  }
});

test('panes without targets are skipped without hiding valid panes', async () => {
  const pi = session();
  const panes = JSON.parse(process.env.PANES);
  panes.windows[0].workspaces[0].tabs[0].panes.push({ kind: 'page', name: 'detached' });
  process.env.PANES = JSON.stringify(panes);
  await pi.start();
  const { message } = await pi.prompt();
  assert.match(message.content, /\bt1\b/);
  assert.doesNotMatch(message.content, /Panes unknown/);
});

test('an incomplete pane listing is marked incomplete', async () => {
  const pi = session();
  process.env.PANES_ERROR = "desk is not connected, so its workspaces aren't listed.";
  await pi.start();
  const { message } = await pi.prompt();
  assert.match(message.content, /Some workspaces aren't listed/);
  assert.match(message.content, /\bt1\b/);
});
