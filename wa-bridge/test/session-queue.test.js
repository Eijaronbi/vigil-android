import test from 'node:test';
import assert from 'node:assert/strict';
import { serializeBySession } from '../src/session-queue.js';

test('FR-CON-11: simultaneous starts share a session, other users progress', async () => {
  const schedule = serializeBySession();
  const sessions = new Map();
  let created = 0;
  const start = id => schedule(id, async () => {
    if (sessions.has(id)) return sessions.get(id);
    await Promise.resolve();
    const session = {id, index: ++created};
    sessions.set(id, session);
    return session;
  });
  const [one, two, other] = await Promise.all([start('a'), start('a'), start('b')]);
  assert.equal(one, two);
  assert.notEqual(one, other);
  assert.equal(created, 2);
});

test('FR-CON-11: failure releases the queue, disconnect waits for startup', async () => {
  const schedule = serializeBySession();
  const events = [];
  const first = schedule('a', async () => {
    await Promise.resolve();
    events.push('start');
    throw new Error('offline');
  });
  const next = schedule('a', () => events.push('disconnect'));
  await assert.rejects(first, /offline/);
  await next;
  assert.deepEqual(events, ['start', 'disconnect']);
});
