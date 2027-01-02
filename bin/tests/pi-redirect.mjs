// node bin/tests/pi-redirect.mjs <installed @earendil-works/pi-coding-agent directory>
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { test } from 'node:test';

const root = resolve(process.argv[2]);
const cwd = await mkdtemp(join(tmpdir(), 'pi-redirect-'));
process.env.PI_CODING_AGENT_DIR = cwd;
process.env.HC_TERMINAL_ID = 't1';
process.env.PATH = cwd + ':' + process.env.PATH;
const { createAgentSession, DefaultResourceLoader, SessionManager, SettingsManager, ModelRuntime } =
  await import(join(root, 'dist/index.js'));
const { fauxProvider, fauxAssistantMessage, fauxToolCall } = await import(join(root, '../pi-ai/dist/providers/faux.js'));
const source = await readFile(new URL('../../cli/Sources/AgentSetup/Pi/zenterm.js', import.meta.url));
const { default: install } = await import(`data:text/javascript;base64,${source.toString('base64')}`);

test('Pi runs the shipped watcher, completes a second request, then resumes on a redirect', { timeout: 15000 }, async t => {
  t.after(() => rm(cwd, { recursive: true, force: true }));
  execFileSync('/usr/bin/mkfifo', [join(cwd, 'gate')]);
  await writeFile(join(cwd, 'zen'), `#!/bin/sh
case "$*" in
  "guide skill") printf '%s\\n' --- 'name: zen' 'description: fixture' --- 'Core rules' ;;
  "context --agent pi --native") echo 'This session runs in ZenTerm pane t1.' ;;
  "machine ls") echo '{"here":"test","machines":[]}' ;;
  list) echo '{"windows":[{"workspaces":[{"tabs":[{"panes":[{"address":"t1","agent":{"name":"pi"}},{"token":42,"kind":"page","parent_address":"t1"}]}]}]}]}' ;;
  "wait 42 --url /callback --exact-path --target-only --timeout 600") cat "$PI_CODING_AGENT_DIR/gate" ;;
  *) exit 1 ;;
esac
`, { mode: 0o700 });
  const fake = fauxProvider();
  const model = fake.getModel();
  const modelRuntime = await ModelRuntime.create({ authPath: join(cwd, 'auth.json'), modelsPath: join(cwd, 'models.json') });
  modelRuntime.registerNativeProvider(fake.provider);
  await modelRuntime.setRuntimeApiKey(model.provider, 'fixture');
  fake.setResponses([
    fauxAssistantMessage(fauxToolCall('zen_watch', { page: 42, url: '/callback' })),
    ...['PENDING', 'SECOND', 'RESUMED'].map(text => fauxAssistantMessage(text)),
  ]);
  const done = Promise.withResolvers();
  const resourceLoader = new DefaultResourceLoader({
    cwd, agentDir: cwd, noContextFiles: true, noExtensions: true, noSkills: true, noPromptTemplates: true, noThemes: true,
    extensionFactories: [install, pi => {
      pi.on('agent_settled', () => { if (fake.state.callCount === 4) done.resolve(); });
    }],
  });
  await resourceLoader.reload();
  const { session } = await createAgentSession({ cwd, agentDir: cwd, resourceLoader, modelRuntime, model,
    sessionManager: SessionManager.inMemory(cwd), settingsManager: SettingsManager.inMemory() });
  t.after(() => session.dispose());
  const status = new Map();
  await session.bindExtensions({ mode: 'tui', uiContext: {
    setStatus: (key, value) => status.set(key, value), notify: assert.fail, getEditorText: () => '',
  } });
  await session.prompt('wait for sign-in');
  const registration = session.messages.find(m => m.role === 'toolResult');
  assert.equal(registration?.details?.pending, true, JSON.stringify(registration?.content ?? session.getActiveToolNames()));
  await session.prompt('unrelated request');
  assert.equal(fake.state.callCount, 3);
  assert.match(status.get('zen'), /42/);
  execFileSync('/bin/sh', ['-c', 'echo \'{"reason":"url","pane":{"token":42},"url":"https://local.test/callback?code=secret"}\' > gate'], { cwd, timeout: 3000 });
  await done.promise;
  assert.equal(status.get('zen'), undefined);
  assert.equal(session.messages.filter(m => m.customType === 'zen-redirect').length, 1);
  assert.doesNotMatch(JSON.stringify(session.messages), /secret/);
});
