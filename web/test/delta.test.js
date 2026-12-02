import { test } from 'node:test';
import assert from 'node:assert/strict';
import { decodeCursor, encodeCursor, planFor, laterOf, newestStamp, readCursor, writeCursor, DELTA_SYNCED, FULL_EVERY_MS } from '../src/delta.js';

const memory = () => {
  const m = new Map();
  return { getItem: (k) => (m.has(k) ? m.get(k) : null), setItem: (k, v) => m.set(k, String(v)), removeItem: (k) => m.delete(k) };
};

test('a cursor survives the round trip and junk reads as none', () => {
  const c = { s: 1764547200, ns: 123456000, n: 1211, full: 1764547200000 };
  assert.deepEqual(decodeCursor(encodeCursor(c)), c);
  for (const bad of [null, '', 'x', '{}', '{"s":1,"ns":2e9,"n":1,"full":1}', '{"s":-1,"ns":0,"n":1,"full":1}', '[]']) {
    assert.equal(decodeCursor(bad), null, bad);
  }
});

test('first visit and every 30 days read whole; in between, a delta', () => {
  const now = 1_800_000_000_000;
  assert.equal(planFor(null, now).mode, 'full');
  const c = { s: 1, ns: 0, n: 5, full: now - 1000 };
  assert.equal(planFor(c, now).mode, 'delta');
  assert.equal(planFor({ ...c, full: now - FULL_EVERY_MS }, now).mode, 'full');
  assert.equal(planFor({ ...c, full: now + 60_000 }, now).mode, 'full'); // a clock that went back
});

test('the newest stamp wins, by seconds then nanoseconds; documents without _m are skipped', () => {
  const ts = (seconds, nanoseconds) => ({ _m: { seconds, nanoseconds } });
  assert.deepEqual(newestStamp([ts(10, 5), {}, ts(10, 9), ts(9, 999), { _m: null }]), { s: 10, ns: 9 });
  assert.equal(newestStamp([{}, { title: 'old' }]), null);
  assert.deepEqual(laterOf({ s: 3, ns: 0 }, { s: 2, ns: 999 }), { s: 3, ns: 0 });
  assert.deepEqual(laterOf(null, { s: 2, ns: 1 }), { s: 2, ns: 1 });
});

test('only the stamped collections take delta reads', () => {
  for (const p of ['users/u/recipes', 'users/u/plan', 'users/u/grocery', 'users/u/pantry', 'families/f/plan', 'families/f/grocery', 'families/f/pantry',
    'families/f/recipes', 'families/f/mealWishes']) assert.ok(DELTA_SYNCED.test(p), p); // the last two: db review CP-4
  for (const p of ['groups/g/recipes', 'users/u/cooks', 'users/u/recipes/x']) assert.ok(!DELTA_SYNCED.test(p), p);
});

test('cursors are kept per path in storage', () => {
  const s = memory();
  writeCursor(s, 'users/u/recipes', { s: 1, ns: 2, n: 3, full: 4 });
  assert.deepEqual(readCursor(s, 'users/u/recipes'), { s: 1, ns: 2, n: 3, full: 4 });
  assert.equal(readCursor(s, 'users/u/plan'), null);
  writeCursor(s, 'users/u/recipes', null);
  assert.equal(readCursor(s, 'users/u/recipes'), null);
});
