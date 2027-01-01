import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import { generateKeyPairSync } from 'node:crypto';
import { once } from 'node:events';
import { chmodSync, cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import net from 'node:net';
import { tmpdir } from 'node:os';
import { delimiter, dirname, join } from 'node:path';
import { after, test } from 'node:test';
import { setTimeout as pause } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';

const repo = fileURLToPath(new URL('../..', import.meta.url));
const root = mkdtempSync(join(tmpdir(), 'zen-phone-'));
after(() => rmSync(root, { recursive: true, force: true }));

const LIMIT = { timeout: 30_000 };
const CONNECTED = {
  BackendState: 'Running',
  CertDomains: ['desk.example.ts.net'],
  Self: { UserID: 1, DNSName: 'desk.example.ts.net.' },
  User: { 1: { LoginName: 'me@example.com' } },
};
const TEAM = 'ABCDE12345';
const PUSH_KEY = generateKeyPairSync('ec', { namedCurve: 'P-256' }).privateKey.export({ type: 'pkcs8', format: 'pem' });

// With HOLD_BRIDGE it listens only after a SIGUSR2, so a test decides when.
const BRIDGE = `
import http from 'node:http';
const port = process.argv.find((word) => word.startsWith('--port=')).split('=')[1];
const server = http.createServer((_, response) => response.end());
const listen = () => server.listen(Number(port), '127.0.0.1', () => { console.log('bridge listens'); process.send('listening'); });
process.on('SIGINT', () => { console.log('bridge stopped'); process.exit(); });
process.once('SIGUSR2', listen);
console.log('bridge', process.pid, 'starts with', process.argv.slice(2).join(' '));
if (!process.env.HOLD_BRIDGE) listen();
setInterval(() => {}, 1000);
`;
const FORWARD = `
process.on('SIGINT', () => { console.log('forward stopped'); process.exit(); });
console.log('forward', process.pid, 'to', process.argv[2]);
setInterval(() => {}, 1000);
`;

// It stays between the script and the program it starts, as the command of some installs of the Tailscale app does.
const tailscaleIn = (dir) => `#!/bin/sh
case "$*" in
'status --json') [ -z "$DOWN" ] || { echo 'failed to connect to local Tailscale service' >&2; exit 1; }
  cat '${dir}/status.json' ;;
'serve status --json') cat '${dir}/forwards.json'; [ -z "$VANISH" ] || rm "$0" ;;
'serve '*) [ -z "$REFUSE" ] || { echo 'error: Access denied: serve config denied' >&2; exit 1; }
  echo 'serve asked'; node '${dir}/forward.mjs' "$2"; exit $? ;;
*) echo "unexpected: $*" >&2; exit 1 ;;
esac
`;

function write(file, text, mode = 0o600) {
  mkdirSync(dirname(file), { recursive: true });
  writeFileSync(file, text);
  chmodSync(file, mode);
}

function tools(dir, names) {
  const path = process.env.PATH.split(delimiter);
  mkdirSync(dir, { recursive: true });
  for (const name of names) {
    const found = name === 'node' ? process.execPath : path.map((folder) => join(folder, name)).find(existsSync);
    assert.ok(found, `${name} is not on PATH`);
    symlinkSync(found, join(dir, name));
  }
}

async function listening(where, onConnection) {
  const server = net.createServer(onConnection);
  server.listen(where);
  await once(server, 'listening');
  return server;
}

// Answers any call as ZenTerm's server does a subscription: with its terminals.
const serverWith = (terminals) => (socket) => {
  socket.on('error', () => {});
  socket.on('data', (line) => socket.write(`${JSON.stringify({ id: JSON.parse(line).id, result: { terminals } })}\n`));
};

// A clone with stand-ins for both programs, a home of its own and a server that answers on ZenTerm's socket.
let clones = 0;
async function clone(t, { node = true, tailscale = true, status = CONNECTED, forwards = {}, zenterm = ['app'], empty = [], real = false } = {}) {
  const dir = join(root, String(clones++));
  const home = join(dir, 'home');
  const stubs = join(dir, 'stubs');
  for (const path of ['bin/phone-bridge', 'bin/lib/phone-bridge.mjs', 'bridge']) cpSync(join(repo, path), join(dir, path), { recursive: true });
  if (!real) writeFileSync(join(dir, 'bridge/start.mjs'), BRIDGE);
  write(join(dir, 'forward.mjs'), FORWARD);
  write(join(dir, 'status.json'), JSON.stringify(status));
  write(join(dir, 'forwards.json'), JSON.stringify(forwards));
  tools(stubs, ['bash', 'cat', 'dirname', 'rm', ...(node ? ['node'] : [])]);
  if (tailscale) write(join(stubs, 'tailscale'), tailscaleIn(dir), 0o755);
  for (const session of zenterm) {
    const socket = join(dir, 'run/zenterm-server', `${session === 'app' ? 'default' : session}.sock`);
    mkdirSync(dirname(socket), { recursive: true });
    const server = await listening(socket, real ? undefined : serverWith(empty.includes(session) ? [] : [{ address: 't1' }]));
    t.after(() => server.close());
  }
  const free = await listening({ port: 0, host: '127.0.0.1' });
  const { port } = free.address();
  await new Promise((resolve) => free.close(resolve));
  const env = { HOME: home, PATH: stubs, XDG_RUNTIME_DIR: join(dir, 'run') };
  const state = join(home, '.local/state/zenterm-companion');
  return { dir, port, env, state, socket: (name) => join(dir, 'run/zenterm-server', `${name}.sock`) };
}

// Its `ended` waits for the output to close, which takes the end of every program that holds it, not only the script's.
function start(t, { dir, port, env }, { args = [], more = {} } = {}) {
  const script = spawn(join(dir, 'bin/phone-bridge'), ['--port', String(port), ...args], {
    env: { ...env, ...more }, detached: true, stdio: ['ignore', 'pipe', 'pipe'],
  });
  let text = '';
  const waiting = new Set();
  for (const stream of [script.stdout, script.stderr]) {
    stream.setEncoding('utf8').on('data', (more) => {
      text += more;
      for (const look of waiting) look();
    });
  }
  const pids = () => [...text.matchAll(/^(?:bridge|forward) (\d+)/gm)].map(([, pid]) => Number(pid));
  t.after(() => {
    script.kill('SIGKILL');
    pids().filter(isAlive).forEach((pid) => process.kill(pid, 'SIGKILL'));
  });
  const ended = once(script, 'close').then(([code, signal]) => ({ code, signal, text }));
  return {
    script, ended, pids,
    text: () => text,
    says: (pattern) => new Promise((resolve, reject) => {
      const look = () => {
        const found = pattern.exec(text);
        if (!found) return;
        waiting.delete(look);
        resolve(found);
      };
      waiting.add(look);
      ended.then(() => reject(new Error(`It never said ${pattern}:\n${text}`)));
      look();
    }),
  };
}

function isAlive(pid) {
  try {
    return process.kill(pid, 0);
  } catch {
    return false;
  }
}

// A program whose parent is gone stays listed for a moment after it ends, until the system collects it.
async function allGone(pids) {
  while (pids.some(isAlive)) await pause(10);
}

const inOrder = (text, ...lines) => assert.deepEqual(text.split('\n').filter((line) => lines.includes(line)), lines);
const bothRun = async (run) => {
  await run.says(/^forward \d+/m);
  return run.pids();
};

test('it forwards once the bridge listens, and never before', LIMIT, async (t) => {
  const co = await clone(t);
  const run = start(t, co, { more: { HOLD_BRIDGE: '1' } });
  const [, bridge] = await run.says(/^bridge (\d+) starts/m);
  process.kill(Number(bridge), 'SIGUSR2');
  const [, port] = await run.says(/^forward \d+ to (\d+)$/m);
  assert.equal(Number(port), co.port);
  inOrder(run.text(), 'bridge listens', 'serve asked');
  process.kill(-run.script.pid, 'SIGINT');
  await run.ended;
});

for (const [signal, code] of [['SIGINT', 130], ['SIGTERM', 143], ['SIGHUP', 129]]) {
  test(`${signal} to its group stops the forward, then the bridge, and leaves neither`, LIMIT, async (t) => {
    const run = start(t, await clone(t));
    const pids = await bothRun(run);
    process.kill(-run.script.pid, signal);
    const ended = await run.ended;
    assert.equal(ended.code, code, ended.text);
    inOrder(ended.text, 'forward stopped', 'bridge stopped');
    await allGone(pids);
  });
}

test('killed outright, it still leaves neither', LIMIT, async (t) => {
  const run = start(t, await clone(t));
  const pids = await bothRun(run);
  process.kill(-run.script.pid, 'SIGKILL');
  assert.equal((await run.ended).signal, 'SIGKILL');
  await allGone(pids);
});

for (const [at, name, other] of [[0, 'The bridge', 'forward stopped'], [1, '`tailscale serve`', 'bridge stopped']]) {
  test(`when ${name} ends, the other is stopped and it says which ended`, LIMIT, async (t) => {
    const run = start(t, await clone(t));
    const pids = await bothRun(run);
    process.kill(pids[at], 'SIGKILL');
    const { code, text } = await run.ended;
    assert.equal(code, 1);
    assert.ok(text.includes(`✗ ${name} ended with `), text);
    inOrder(text, other);
    await allGone(pids);
  });
}

async function refused(t, co, options) {
  const run = start(t, co, options);
  const { code, text } = await run.ended;
  assert.equal(code, 1, text);
  assert.deepEqual(run.pids(), [], text);
  assert.match(text, /^✗ .*[\s\S]*run this again/);
  return text;
}

test('a taken port is refused with nothing started', LIMIT, async (t) => {
  const co = await clone(t);
  const other = await listening({ port: co.port, host: '127.0.0.1' });
  t.after(() => other.close());
  assert.match(await refused(t, co), new RegExp(`Port ${co.port} is taken`));
});

const forwardTo = (target) => ({
  TCP: { 443: { HTTPS: true } },
  Web: { 'desk.example.ts.net:443': { Handlers: { '/': { Proxy: target } } } },
});
for (const [name, forwards, step] of [
  ['in another pane', { Foreground: { a1: forwardTo('http://127.0.0.1:3000') } }, /127\.0\.0\.1:3000\. Press Ctrl-C/],
  ['in the background', forwardTo('http://127.0.0.1:3000'), /127\.0\.0\.1:3000\. Turn it off: tailscale serve --https=443 off/],
  ['of plain TCP', { TCP: { 443: { TCPForward: '127.0.0.1:22' } } }, /127\.0\.0\.1:22\. Turn it off: tailscale serve --tcp=443 off/],
]) {
  test(`a forward that runs ${name} is refused with nothing started`, LIMIT, async (t) => {
    assert.match(await refused(t, await clone(t, { forwards })), step);
  });
}

test('a forward of another port is left alone', LIMIT, async (t) => {
  const forwards = { TCP: { 8443: { HTTPS: true } }, Web: { 'desk.example.ts.net:8443': { Handlers: { '/': { Proxy: 'http://127.0.0.1:1' } } } } };
  const run = start(t, await clone(t, { forwards }));
  await bothRun(run);
  process.kill(run.script.pid, 'SIGINT');
  await run.ended;
});

for (const [name, missing, step] of [
  ['Node.js', { node: false }, /Node\.js 22 or newer.*https:\/\/nodejs\.org/],
  ['ZenTerm', { zenterm: [] }, /ZenTerm is not running\. Open it/],
  ['one ZenTerm of two', { zenterm: ['app', 'dev-app'] }, /--session app, or --session dev-app/],
  ['Tailscale', { tailscale: false }, /no `tailscale` command.*https:\/\/tailscale\.com\/download/],
  ['a Tailscale login', { status: { ...CONNECTED, BackendState: 'NeedsLogin' } }, /not connected.*tailscale up/],
  ['HTTPS', { status: { ...CONNECTED, CertDomains: null } }, /HTTPS is off.*admin\/dns/],
]) {
  test(`without ${name} it gives the step to take and starts nothing`, LIMIT, async (t) => {
    assert.match(await refused(t, await clone(t, missing)), step);
  });
}

test('--help needs nothing and lists what the script does', async (t) => {
  const { dir, env } = await clone(t, { node: false, tailscale: false, zenterm: [] });
  const { status, stdout } = spawnSync(join(dir, 'bin/phone-bridge'), ['--port', '1', '--help'], { encoding: 'utf8', env });
  assert.equal(status, 0);
  for (const need of ['Node.js 22', 'ZenTerm', 'Tailscale', 'HTTPS', '--session']) assert.ok(stdout.includes(need), need);
});

async function startedWith(t, co, options) {
  const run = start(t, co, options);
  await bothRun(run);
  process.kill(run.script.pid, 'SIGINT');
  const { text } = await run.ended;
  return { text, args: / starts with (.*)/.exec(text)[1].split(' ') };
}

test('of two ZenTerms it takes the one whose pane it runs in, and the one that is named before that', LIMIT, async (t) => {
  const co = await clone(t, { zenterm: ['app', 'dev-app'] });
  const more = { ZEN_PANE: '7', HC_SESSION: 'dev-app', HC_TERMINAL_SOCKET: co.socket('dev-app') };
  assert.ok((await startedWith(t, co, { more })).args.includes('--session=dev-app'));
  const { args } = await startedWith(t, co, { more, args: ['--session', 'app'] });
  assert.ok(args.includes('--session=app') && args.includes(`--socket=${co.socket('default')}`), args.join(' '));
});

test('of two ZenTerms, a server with no terminals gives way to one that has some', LIMIT, async (t) => {
  for (const [empty, taken] of [['app', 'dev-app'], ['dev-app', 'app']]) {
    const { args } = await startedWith(t, await clone(t, { zenterm: ['app', 'dev-app'], empty: [empty] }));
    assert.ok(args.includes(`--session=${taken}`), args.join(' '));
  }
  assert.match(await refused(t, await clone(t, { zenterm: ['app', 'dev-app'], empty: ['app', 'dev-app'] })), /--session app, or/);
});

test('of two ZenTerms, one that goes away between the two questions gives way to the other', LIMIT, async (t) => {
  const co = await clone(t, { zenterm: ['dev-app'] });
  const leaving = await listening(co.socket('default'), () => leaving.close());
  t.after(() => leaving.close());
  const { args } = await startedWith(t, co);
  assert.equal(leaving.listening, false);
  assert.ok(args.includes('--session=dev-app'), args.join(' '));
});

test('a server at a path of its own is taken from its pane, and from --socket, as the installed ZenTerm', LIMIT, async (t) => {
  const co = await clone(t, { zenterm: ['mine'] });
  const taken = [`--session=app`, `--socket=${co.socket('mine')}`];
  const inPane = await startedWith(t, co, { more: { ZEN_PANE: '7', HC_TERMINAL_SOCKET: co.socket('mine') } });
  const named = await startedWith(t, co, { args: ['--socket', co.socket('mine')] });
  for (const { args } of [inPane, named]) assert.deepEqual(args.filter((word) => /^--(session|socket)=/.test(word)).sort(), taken);
  assert.match(await refused(t, co, { args: ['--socket', co.socket('none')] }), /No ZenTerm answers at .*none\.sock/);
});

test('a pane whose server moved falls back to the one that answers', LIMIT, async (t) => {
  const co = await clone(t);
  const { args } = await startedWith(t, co, { more: { ZEN_PANE: '7', HC_SESSION: 'dev-app', HC_TERMINAL_SOCKET: co.socket('gone') } });
  assert.ok(args.includes('--session=app'), args.join(' '));
});

test('the one ZenTerm that answers is taken, and the phone may always reach the bridge', LIMIT, async (t) => {
  const { args } = await startedWith(t, await clone(t, { zenterm: ['dev-app'] }));
  assert.ok(args.includes('--session=dev-app') && args.includes('--tailnet'), args.join(' '));
});

test('when Tailscale does not answer, its own words are shown with the way to start it', LIMIT, async (t) => {
  const text = await refused(t, await clone(t), { more: { DOWN: '1' } });
  assert.match(text, /did not answer: failed to connect to local Tailscale service\n.*start it: /);
});

test('the team comes from Xcode, and alerts need a push key too', LIMIT, async (t) => {
  const co = await clone(t);
  const team = ({ args }) => args.filter((word) => word.startsWith('--apple-team'));
  const xcode = join(co.dir, 'apps/ios/Config/Local.xcconfig');
  write(xcode, `// Mine\nDEVELOPMENT_TEAM = ${TEAM} // for a phone\n`);
  assert.deepEqual(team(await startedWith(t, co)), []);
  assert.match(await refused(t, co, { args: ['--apple-team', 'OTHER12345'] }), /holds no push key\. Move the AuthKey_<id>\.p8/);
  write(join(co.state, 'AuthKey_ABCDE12345.p8'), PUSH_KEY);
  assert.deepEqual(team(await startedWith(t, co)), [`--apple-team=${TEAM}`]);
  assert.deepEqual(team(await startedWith(t, co, { args: ['--apple-team', 'OTHER12345'] })), ['--apple-team=OTHER12345']);
  write(xcode, 'DEVELOPMENT_TEAM =\nCODE_SIGN_STYLE = Automatic\n');
  assert.deepEqual(team(await startedWith(t, co)), []);
});

test('it offers the pairing code until a phone has opened the app', LIMIT, async (t) => {
  const co = await clone(t);
  const own = join(co.dir, 'its own');
  const offer = /run this in another pane:\n {2}node \S+bridge\/connect-code\.mjs(.*)/;
  const log = (state, from) => write(join(state, 'usage.ndjson'), `{"at":"2026-01-01T00:00:00.000Z","kind":"open","from":"${from}"}\n`);
  log(co.state, 'mac');
  assert.equal(offer.exec((await startedWith(t, co)).text)[1], '');
  assert.equal(offer.exec((await startedWith(t, co, { args: ['--state', own] })).text)[1], ` --state '${own}'`);
  log(co.state, 'phone');
  assert.doesNotMatch((await startedWith(t, co)).text, offer);
});

test('a forward Tailscale refuses says how to become its operator', LIMIT, async (t) => {
  const run = start(t, await clone(t), { more: { REFUSE: '1' } });
  const { code, text } = await run.ended;
  assert.equal(code, 1);
  assert.match(text, /sudo tailscale set --operator=\$USER/);
  assert.match(text, /✗ `tailscale serve` ended with exit code 1/);
  await allGone(run.pids());
});

test('a Tailscale that goes missing after the checks stops the bridge', LIMIT, async (t) => {
  const run = start(t, await clone(t), { more: { VANISH: '1' } });
  const { code, text } = await run.ended;
  assert.equal(code, 1);
  assert.match(text, /✗ `tailscale serve` did not start: .*ENOENT/);
  inOrder(text, 'bridge stopped');
  await allGone(run.pids());
});

test('a port no forward can reach is refused', LIMIT, async (t) => {
  for (const port of ['0', '65536', 'x']) assert.match(await refused(t, { ...(await clone(t)), port }), /--port takes a number/);
});

test('the real bridge starts under it, keeps its token to itself and ends with it', LIMIT, async (t) => {
  const co = await clone(t, { real: true });
  const run = start(t, co);
  await run.says(/^forward \d+/m);
  const { status } = await fetch(`http://127.0.0.1:${co.port}/api/home`);
  assert.equal(status, 401);
  process.kill(-run.script.pid, 'SIGINT');
  const { text } = await run.ended;
  const token = readFileSync(join(co.state, 'token'), 'utf8').trim();
  assert.ok(token.length >= 32 && !text.includes(token), text);
  assert.match(text, /Alerts are off\. bridge\/README\.md/);
  await assert.rejects(fetch(`http://127.0.0.1:${co.port}/`));
});
