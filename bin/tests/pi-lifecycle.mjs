// node bin/tests/pi-lifecycle.mjs <installed @earendil-works/pi-coding-agent directory>
import assert from 'node:assert/strict';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { after, test } from 'node:test';

const root = resolve(process.argv[2]);
const cwd = await mkdtemp(join(tmpdir(), 'pi-lifecycle-'));
after(() => rm(cwd, { recursive: true, force: true }));
process.env.PI_CODING_AGENT_DIR = cwd;
const { createAgentSession, DefaultResourceLoader, SessionManager, SettingsManager, ModelRuntime } =
  await import(join(root, 'dist/index.js'));
const { fauxProvider, fauxAssistantMessage } = await import(join(root, '../pi-ai/dist/providers/faux.js'));

async function probe(boundary, act) {
  const fake = fauxProvider();
  const model = fake.getModel();
  const modelRuntime = await ModelRuntime.create({ authPath: join(cwd, 'auth.json'), modelsPath: join(cwd, 'models.json') });
  modelRuntime.registerNativeProvider(fake.provider);
  await modelRuntime.setRuntimeApiKey(model.provider, 'fixture');
  fake.setResponses(['ACK', 'SECOND', 'DONE'].map(t => fauxAssistantMessage(t)));

  const entered = Promise.withResolvers();
  const gate = Promise.withResolvers();
  const settled = [];
  const queues = { sdk: [], extension: [] };
  let api;
  let held = false;
  const resourceLoader = new DefaultResourceLoader({
    cwd, agentDir: cwd, noContextFiles: true, noExtensions: true, noSkills: true, noPromptTemplates: true, noThemes: true,
    extensionFactories: [pi => {
      api = pi;
      pi.on('queue_update', e => { queues.extension.push(e); });
      pi.on(boundary, async (_, ctx) => {
        if (held) return;
        held = true;
        const signal = ctx.signal;
        const abort = () => gate.resolve('abort');
        signal?.addEventListener('abort', abort, { once: true });
        entered.resolve(ctx);
        try {
          await gate.promise;
        } finally {
          signal?.removeEventListener('abort', abort);
        }
      });
      pi.on('input', () => { if (held) gate.resolve('input'); });
      pi.on('input', e => e.text === 'consumed' ? { action: 'handled' } : undefined);
      pi.on('agent_settled', e => { settled.push(e.aborted); });
    }],
  });
  await resourceLoader.reload();
  const { session } = await createAgentSession({ cwd, agentDir: cwd, resourceLoader, modelRuntime, model,
    tools: [], sessionManager: SessionManager.inMemory(cwd), settingsManager: SettingsManager.inMemory() });
  try {
    await session.bindExtensions({});
    session.subscribe(e => { if (e.type === 'queue_update') queues.sdk.push(e); });
    const run = session.prompt('start');
    const ctx = await Promise.race([entered.promise, run.then(() => assert.fail('Pi settled before the gate'))]);
    const enqueue = () => api.sendMessage({ customType: 'probe', display: false, content: 'result' },
      { deliverAs: 'followUp', triggerTurn: true });
    await act({ ctx, session, gate, enqueue, settled, run, fake, queues });
  } finally {
    gate.resolve('cleanup');
    session.dispose();
  }
}

test('settlement has no signal to wake a pending watch on abort', () =>
  probe('agent_before_settle', async ({ ctx, session, settled, gate, run }) => {
    assert.equal(ctx.signal, undefined);
    const abort = session.abort();
    assert.deepEqual(settled, []);
    gate.resolve('manual release');
    await Promise.all([abort, run]);
    assert.deepEqual(settled, [true]);
  }));

test('turn_end receives programmatic abort; reload refuses a busy session', () =>
  probe('turn_end', async ({ ctx, session, settled, gate, run }) => {
    await assert.rejects(session.reload(), /current response/);
    assert.ok(ctx.signal);
    const abort = session.abort();
    assert.equal(await gate.promise, 'abort');
    await Promise.all([abort, run]);
    assert.deepEqual(settled, [true]);
  }));

test('waking on raw input can settle early if another extension consumes the message', () =>
  probe('turn_end', async ({ session, gate, run, settled, fake }) => {
    await session.prompt('consumed', { streamingBehavior: 'steer' });
    assert.equal(await gate.promise, 'input');
    await run;
    assert.equal(fake.state.callCount, 1);
    assert.deepEqual(settled, [false]);
  }));

test('steering can wake turn_end without an intermediate settlement', () =>
  probe('turn_end', async ({ session, gate, run, settled, fake }) => {
    await session.prompt('second request', { streamingBehavior: 'steer' });
    assert.equal(await gate.promise, 'input');
    await run;
    assert.equal(fake.state.callCount, 2);
    assert.deepEqual(settled, [false]);
  }));

test('steering updates reach SDK subscribers, not extensions', () =>
  probe('turn_end', async ({ session, run, queues }) => {
    await session.prompt('steer', { streamingBehavior: 'steer' });
    await run;
    assert.ok(queues.sdk.some(e => e.steering.includes('steer')));
    assert.deepEqual(queues.extension, []);
  }));

test('custom follow-up skips queue notifications; explicit release delivers once', () =>
  probe('turn_end', async ({ ctx, gate, run, enqueue, session, settled, fake, queues }) => {
    enqueue();
    assert.equal(session.agent.hasQueuedMessages(), true);
    assert.deepEqual(queues, { sdk: [], extension: [] });
    assert.equal(ctx.hasPendingMessages(), false);
    gate.resolve('explicit release');
    assert.equal(await gate.promise, 'explicit release');
    await run;
    assert.equal(fake.state.callCount, 2);
    assert.equal(session.messages.filter(m => m.customType === 'probe').length, 1);
    assert.deepEqual(settled, [false]);
  }));
