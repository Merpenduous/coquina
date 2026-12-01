// lib/aiReplies.js: a repeated requestId is answered once and never charged twice (Todd 2026-12-01).
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const r = require('../lib/aiReplies');

/** A tiny in-memory Firestore: collection().doc() refs with get/set/delete, and runTransaction. */
function fakeDb() {
  const docs = new Map();
  const ref = (id) => ({
    id,
    get: async () => ({ exists: docs.has(id), data: () => docs.get(id) }),
    set: async (v) => { docs.set(id, v); },
    delete: async () => { docs.delete(id); },
  });
  return {
    docs,
    collection: (c) => ({ doc: (id) => ref(`${c}/${id}`) }),
    runTransaction: async (fn) => fn({ get: (x) => x.get(), set: (x, v) => { docs.set(x.id, v); } }),
  };
}
// serverTimestamp stand-in: the fake stores a number the module reads as millis
const FV = (now) => ({ serverTimestamp: () => now });

test('requestIdOf accepts uuid-like ids only', () => {
  assert.equal(r.requestIdOf('2f1c6a0e-9d1b-4c4e-8f8e-3b0a1d2c3e4f'), '2f1c6a0e-9d1b-4c4e-8f8e-3b0a1d2c3e4f');
  for (const bad of [undefined, null, '', 'short', 'x'.repeat(65), 'has space here', 'a/b/c/d/e/f/g', 42]) {
    assert.equal(r.requestIdOf(bad), null);
  }
});

test('decide: replay a fresh answer, busy while running, run again when stale or failed', () => {
  const now = 10_000_000;
  assert.equal(r.decide(null, now), 'run');
  assert.equal(r.decide({ state: 'done', reply: { ok: true }, at: now - 60000 }, now), 'replay');
  assert.equal(r.decide({ state: 'done', reply: { ok: true }, at: now - (r.REPLY_MINUTES * 60000 + 1) }, now), 'run');
  assert.equal(r.decide({ state: 'running', at: now - 5000 }, now), 'busy');
  assert.equal(r.decide({ state: 'running', at: now - r.RUNNING_STALE_MS }, now), 'run');
});

test('the same id runs once and replays the first answer; no id always runs', async () => {
  const db = fakeDb();
  const now = new Date(5_000_000);
  let runs = 0;
  const run = async () => { runs += 1; return { ok: true, text: '{"kind":"tidy"}', remaining: 9 }; };
  const id = 'abcdef12-3456-7890-abcd-ef1234567890';
  const first = await r.withReplyCache(db, FV(now.getTime()), 'u1', id, run, now);
  const again = await r.withReplyCache(db, FV(now.getTime()), 'u1', id, run, new Date(now.getTime() + 30000));
  assert.equal(runs, 1);
  assert.deepEqual(first, { ok: true, text: '{"kind":"tidy"}', remaining: 9 });
  assert.deepEqual(again, { ...first, replayed: true });
  // another person's same id is theirs alone
  await r.withReplyCache(db, FV(now.getTime()), 'u2', id, run, now);
  assert.equal(runs, 2);
  await r.withReplyCache(db, FV(now.getTime()), 'u1', undefined, run, now);
  await r.withReplyCache(db, FV(now.getTime()), 'u1', undefined, run, now);
  assert.equal(runs, 4);
});

test('a second call while the first runs is told to wait; a failed call clears its claim', async () => {
  const db = fakeDb();
  const now = new Date(7_000_000);
  const id = 'ffffffff-0000-1111-2222-333333333333';
  let release;
  const slow = () => new Promise((res) => { release = () => res({ ok: true, text: 'x' }); });
  const p = r.withReplyCache(db, FV(now.getTime()), 'u1', id, slow, now);
  await new Promise((res) => setImmediate(res));
  const busy = await r.withReplyCache(db, FV(now.getTime()), 'u1', id, slow, new Date(now.getTime() + 1000));
  assert.equal(busy.reason, 'busy');
  assert.equal(busy.counted, false);
  release();
  await p;
  const id2 = 'eeeeeeee-0000-1111-2222-333333333333';
  await assert.rejects(r.withReplyCache(db, FV(now.getTime()), 'u1', id2, async () => { throw new Error('model down'); }, now));
  assert.equal(db.docs.has(`aiReplies/u1_${id2}`), false, 'claim cleared so the retry runs');
});
