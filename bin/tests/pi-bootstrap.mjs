import assert from 'node:assert/strict';
import { chmodSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, test } from 'node:test';

const root = mkdtempSync(join(tmpdir(), 'zen-pi-'));
after(() => rmSync(root, { recursive: true, force: true }));
const source = readFileSync(new URL('../../cli/Sources/AgentSetup/Pi/zenterm.js', import.meta.url));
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
  const registered = {}, waits = [], messages = [], prompts = [];
  const ctx = { mode: 'tui', hasUI: true, ui: {
    notify: text => warnings.push(text),
    setStatus: (key, text) => text ? statuses.set(key, text) : statuses.delete(key),
  } };
  install({
    on: (name, fn) => { handlers[name] = fn; },
    registerCommand: (name, command) => { commands[name] = command; },
    registerTool: tool => { registered[tool.name] = tool; },
    exec: (cmd, args, options) => {
      const pending = Promise.withResolvers();
      waits.push({ cmd, args, options, ...pending });
      return pending.promise;
    },
    sendMessage: (message, options) => messages.push({ message, options }),
    sendUserMessage: (text, options) => prompts.push({ text, options }),
    getActiveTools: () => tools,
  });
  return {
    warnings, statuses, waits, messages, prompts, ctx,
    startLesson: (args = '') => commands['zen-start'].handler(args, ctx),
    dialog: open => handlers[open ? 'ui_prompt_start' : 'ui_prompt_end']({}, ctx),
    watch: (page = 42, url = '/callback', signal) =>
      registered.zen_watch.execute('call', { page, url }, signal, undefined, ctx),
    command: (args = '', mode = 'tui') => commands.zen.handler(args, { ...ctx, mode }),
    branch: () => handlers.session_tree({}, ctx),
    enableBash: () => tools.push('bash'),
    start: () => handlers.session_start({}, ctx),
    stop: () => handlers.session_shutdown?.({}, ctx),
    async prompt() {
      const options = { sections: { other: 'keep' }, selectedTools: [...tools] };
      const result = await handlers.before_agent_start({ systemPromptOptions: options }, ctx);
      ctx.selected = options.selectedTools;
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

async function interactive(parent = {}, mode = 'tui', tools = ['bash', 'zen_watch'], warning = '') {
  const pi = session(tools);
  pi.ctx.mode = mode;
  children(parent);
  const list = JSON.parse(process.env.PANES);
  list.windows[0].workspaces[0].tabs[0].panes.push(
    { kind: 'page', token: 42, parent_address: 't1' },
    { kind: 'page', token: 43, parent_address: 't9' });
  process.env.PANES = JSON.stringify(list);
  process.env.PANES_ERROR = warning;
  await pi.start();
  await pi.prompt();
  return pi;
}

const drain = () => new Promise(resolve => setImmediate(resolve));
const match = { code: 0, stdout: JSON.stringify({ reason: 'url', url: 'https://site/callback?secret', pane: { token: 42 } }) };

test('only interactive roots with Bash can use the watch tool', async () => {
  for (const params of [[{ parent_address: 't3' }], [{ parent: 31 }], [{}, 'rpc'], [{}, 'tui', ['zen_watch']]]) {
    const pi = await interactive(...params);
    assert.ok(!pi.ctx.selected.includes('zen_watch'));
    await assert.rejects(pi.watch());
    assert.equal(pi.waits.length, 0);
  }
});

test('one owned redirect wait returns pending, accepts another prompt, then wakes once without the URL', async () => {
  const pi = await interactive();
  assert.ok(pi.ctx.selected.includes('zen_watch'));
  for (const args of [[43], [42, ''], [42, '--help'], [42, '/callback?secret']]) await assert.rejects(pi.watch(...args));
  assert.equal(pi.waits.length, 0);
  const result = await pi.watch();
  assert.match(result.content[0].text, /pending/i);
  assert.match(pi.statuses.get('zen'), /42/);
  await assert.rejects(pi.watch());
  await pi.prompt();
  assert.equal(pi.waits.length, 1);
  const [wait] = pi.waits;
  assert.equal(wait.cmd, 'zen');
  assert.deepEqual(wait.args, ['wait', '42', '--url', '/callback', '--exact-path', '--target-only', '--timeout', '600']);
  assert.equal(pi.messages.length, 0);
  wait.resolve(match);
  await drain();
  assert.equal(pi.statuses.size, 0);
  assert.equal(pi.messages.length, 1);
  assert.deepEqual(pi.messages[0].options, { deliverAs: 'followUp', triggerTurn: true });
  assert.match(pi.messages[0].message.content, /matched/);
  assert.doesNotMatch(JSON.stringify(pi.messages), /secret|https/);
});

test('an unreadable remote layout does not disqualify a listed local page', async () => {
  const pi = await interactive({}, 'tui', ['bash', 'zen_watch'], "desk's layout can't be read, so its workspaces aren't listed.");
  assert.ok(pi.ctx.selected.includes('zen_watch'));
  await assert.rejects(pi.watch(43));
  await pi.watch();
  assert.equal(pi.waits.length, 1);
  pi.stop();
});

test('only cancelling the registering page discards its ownership lookup', async () => {
  const pi = await interactive();
  const pending = pi.watch();
  await pi.command('cancel t2');
  await pending;
  assert.equal(pi.waits.length, 1);
  await pi.command('cancel 42');
  const retry = pi.watch();
  await pi.command('cancel 42');
  await assert.rejects(retry);
  assert.equal(pi.waits.length, 1);
});

test('cancel, tree navigation, shutdown and disabled Bash discard late redirects without stopping the page', async () => {
  for (const action of ['cancel', 'branch', 'stop', 'disable']) {
    const tools = ['bash', 'zen_watch'];
    const pi = await interactive({}, 'tui', tools);
    await pi.watch();
    if (action === 'cancel') await pi.command('cancel 42');
    else if (action === 'disable') { tools.shift(); await pi.prompt(); }
    else await pi[action]();
    assert.equal(pi.waits[0].options.signal.aborted, true);
    pi.waits[0].resolve(match);
    await drain();
    assert.equal(pi.messages.length, 0);
    assert.equal(pi.statuses.size, 0);
    assert.ok(!calls().some(call => call.includes('close')));
  }
});

test('a redirect never starts a turn over a dialog, and cancellation is scoped to its address', async () => {
  const pi = await interactive();
  await pi.command('watch t2');
  await pi.watch();
  await pi.command('cancel t2');
  assert.equal(pi.waits[0].options.signal.aborted, false);
  pi.dialog(true);
  pi.waits[0].resolve(match);
  await drain();
  assert.equal(pi.messages[0].options.triggerTurn, false);
  pi.dialog(false);
  const cancelled = new AbortController();
  const registration = pi.watch(42, '/callback', cancelled.signal);
  cancelled.abort();
  await assert.rejects(registration);
  assert.equal(pi.waits.length, 1);
});

test('redirect waits distinguish timeout, close and failure without leaking raw output or disturbing drafts', async () => {
  const pi = await interactive();
  pi.ctx.ui.getEditorText = () => 'unfinished draft';
  for (const [code, reason, expected] of [[5, 'timeout', /timed out/], [4, 'closed', /closed/], [1, 'url', /failed/]]) {
    await pi.watch();
    pi.waits.at(-1).resolve({ code, stdout: JSON.stringify({ reason, url: 'secret', pane: { token: 42 } }) });
    await drain();
    assert.match(pi.messages.at(-1).message.content, expected);
    assert.equal(pi.messages.at(-1).options.triggerTurn, false);
    assert.doesNotMatch(JSON.stringify(pi.messages), /secret|draft/);
  }
});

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

test('/zen-start asks Pi for the lesson zen ships, and needs Bash to give it', async () => {
  const pi = session();
  await pi.startLesson();
  assert.equal(pi.prompts.length, 1);
  assert.match(pi.prompts[0].text, /`zen guide start`/);
  assert.match(pi.prompts[0].text, /`\/zen-start`/);
  assert.deepEqual(pi.prompts[0].options, { deliverAs: 'followUp' });
  await pi.startLesson(' --pane t90 ');
  assert.match(pi.prompts[1].text, /`\/zen-start --pane t90`/);

  const restricted = session(['read']);
  await restricted.startLesson();
  assert.deepEqual(restricted.prompts, []);
  assert.deepEqual(restricted.warnings, ['Enable Bash to take the ZenTerm lesson.']);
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
