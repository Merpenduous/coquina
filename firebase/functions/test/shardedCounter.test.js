// App-wide counters in shards (db review DM-4): lib/shardedCounter.js.
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const S = require('../lib/shardedCounter');

/** A tiny in-memory Firestore: doc refs with collection/doc/get/set(merge with increments), getAll, and a tx. */
function fakeDb() {
  const docs = new Map();
  const inc = (n) => ({ __inc: n });
  const apply = (into, body) => {
    const out = { ...(into || {}) };
    for (const [k, v] of Object.entries(body)) {
      if (v && typeof v === 'object' && '__inc' in v) out[k] = (Number(out[k]) || 0) + v.__inc;
      else if (v && typeof v === 'object' && Object.getPrototypeOf(v) === Object.prototype) out[k] = apply(out[k], v);
      else out[k] = v;
    }
    return out;
  };
  const snap = (p) => ({ exists: docs.has(p), data: () => (docs.has(p) ? JSON.parse(JSON.stringify(docs.get(p))) : undefined) });
  const ref = (p) => ({
    path: p,
    collection: (c) => ({ doc: (id) => ref(`${p}/${c}/${id}`) }),
    get: async () => snap(p),
    set: async (body) => { docs.set(p, apply(docs.get(p), body)); },
  });
  const log = { txReads: [] };
  const tx = {
    getAll: async (...refs) => { log.txReads.push(...refs.map((r) => r.path)); return refs.map((r) => snap(r.path)); },
    set: (r, body) => { docs.set(r.path, apply(docs.get(r.path), body)); },
  };
  return { docs, inc, ref, tx, log, db: { getAll: async (...refs) => refs.map((r) => snap(r.path)) } };
}

test('sum: numbers add up, nested maps too; other values come from the doc itself first', () => {
  const ts = new Date(5);
  assert.deepEqual(S.sum([
    { count: 2, month: '2026-12', packActions: 10, byDay: { '01': { micros: 1 } }, updatedAt: ts },
    null,
    { count: 3, month: 'x', byDay: { '01': { micros: 2 }, '02': { micros: 5 } } },
  ]), { count: 5, month: '2026-12', packActions: 10, byDay: { '01': { micros: 3 }, '02': { micros: 5 } }, updatedAt: ts });
  assert.deepEqual(S.sum([null, null]), {});
});

test('add puts every increment on some shard; total and totalTx sum the doc and every shard (nothing lost)', async () => {
  const f = fakeDb();
  const g = f.ref('usage/_global_2026-12');
  await g.set({ count: 100, packActions: 7 }); // counted before the change, and the webhook's own fields
  for (let i = 0; i < 500; i++) await S.add(g, { count: f.inc(1) });
  for (let i = 0; i < 20; i++) S.add(g, { count: f.inc(2) }, f.tx);
  const shardsUsed = [...f.docs.keys()].filter((k) => k.startsWith('usage/_global_2026-12/shards/'));
  assert.ok(shardsUsed.length > 1 && shardsUsed.length <= S.SHARDS);
  assert.deepEqual(await S.total(f.db, g), { count: 640, packActions: 7 });
  assert.deepEqual(await S.totalTx(f.tx, g), { count: 640, packActions: 7 });
  assert.equal(f.log.txReads.length, S.SHARDS + 1, 'in a transaction every shard is read, so it serializes like one doc');
  assert.equal(f.docs.get('usage/_global_2026-12').count, 100, 'the doc itself only keeps what it had');
});

test('pick spreads over every shard', () => {
  const f = fakeDb();
  const r = f.ref('x/y');
  const seen = new Set();
  for (let k = 0; k < S.SHARDS; k++) seen.add(S.pick(r, () => k / S.SHARDS).path);
  assert.equal(seen.size, S.SHARDS);
  assert.equal(S.pick(r, () => 0.9999999).path, `x/y/shards/${S.SHARDS - 1}`);
});

test('nearCap: the last HEADROOM requests before a cap are checked exactly; no cap never is', () => {
  assert.equal(S.nearCap(null, 1), false);
  assert.equal(S.nearCap(1000, 1), false);
  assert.equal(S.nearCap(S.HEADROOM + 1, 1), false);
  assert.equal(S.nearCap(S.HEADROOM, 1), true);
  assert.equal(S.nearCap(0, 1), true);
  assert.equal(S.nearCap(-5, 1), true);
  // a request that counts as several needs room for HEADROOM of its own size
  assert.equal(S.nearCap(800 * (S.HEADROOM + 1), 800), false);
  assert.equal(S.nearCap(800 * (S.HEADROOM + 1) - 1, 800), true);
});

/**
 * The cap check as takeUses / speak make it, against a count cap: a fresh read outside the transaction while far from
 * the cap, every shard read inside it once near. Requests race in waves (all read, then all write) to model the worst
 * case of concurrency; with waves smaller than HEADROOM the cap is never passed.
 */
test('cap boundary: racing requests never pass a count cap; the last one fits exactly', async () => {
  for (const [cap, wave, need] of [[500, 20, 1], [900000, 30, 800], [137, 49, 3]]) {
    const f = fakeDb();
    const ref = f.ref('usage/_tts_2026-12');
    let allowed = 0;
    let refusedAll = false;
    while (!refusedAll) {
      // a wave: every request reads before any writes (the race)
      const decisions = [];
      for (let i = 0; i < wave; i++) {
        const pre = await S.total(f.db, ref);
        const exact = S.nearCap(cap - (Number(pre.chars) || 0), need);
        decisions.push({ pre, exact });
      }
      let any = false;
      for (const d of decisions) {
        // near the cap the transaction re-reads every shard (it serializes, so it sees the earlier writes)
        const g = d.exact ? await S.totalTx(f.tx, ref) : d.pre;
        if ((Number(g.chars) || 0) + need > cap) continue;
        S.add(ref, { chars: f.inc(need) }, f.tx);
        allowed++;
        any = true;
      }
      refusedAll = !any;
    }
    const used = (await S.total(f.db, ref)).chars;
    assert.ok(used <= cap, `${used} <= ${cap}`);
    assert.ok(cap - used < need, `filled to the edge (${used} of ${cap})`);
    assert.equal(used, allowed * need);
  }
});
