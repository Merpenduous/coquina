// The family box index in stable buckets (db review DM-1, DM-2): lib/boxIndex.js with an in-memory transaction.
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const B = require('../lib/boxIndex');
const R = require('../familyRecipes');

const ONE_MIB = 1024 * 1024;

/** An in-memory index collection with a transaction that records what it read and wrote. */
function fakeIndex(initial = {}) {
  const docs = new Map(Object.entries(initial));
  const snap = (id) => ({
    id, exists: docs.has(id), ref: { id }, data: () => docs.get(id), get: (k) => (docs.has(id) ? docs.get(id)[k] : undefined),
  });
  const col = { doc: (id) => ({ id }), isCol: true };
  const log = { reads: [], sets: [], deletes: [] };
  const tx = {
    async getAll(...refs) { log.reads.push(...refs.map((r) => r.id)); return refs.map((r) => snap(r.id)); },
    async get(ref) {
      if (ref.isCol) { log.reads.push('*'); return { docs: [...docs.keys()].map(snap) }; }
      log.reads.push(ref.id); return snap(ref.id);
    },
    set(ref, d) { log.sets.push(ref.id); docs.set(ref.id, JSON.parse(JSON.stringify(d))); },
    delete(ref) { log.deletes.push(ref.id); docs.delete(ref.id); },
  };
  const reset = () => { log.reads = []; log.sets = []; log.deletes = []; };
  return { docs, col, tx, log, reset };
}

const idOf = (k) => crypto.createHash('sha256').update(`r${k}`).digest('hex').slice(0, 24);
const typical = (k) => R.entryOf(idOf(k), { title: `Recipe number ${k}`, tags: ['dinner', 'easy'], servings: 4, totalMinutes: 30,
  ingredients: Array.from({ length: 10 }, (_, j) => ({ name: `ingredient ${j}` })) }, 'uid_abc', false, 1_700_000_000_000 + k);

/** The biggest entry entryOf can make: every field at its cap, in 3-byte characters where the text is kept as is. */
function worst(k) {
  const wide = (n) => '語'.repeat(n);
  return R.entryOf(idOf(k), {
    title: wide(200), tags: Array.from({ length: 40 }, (_, j) => wide(39) + j), servings: 12, totalMinutes: 240,
    courses: ['BREAKFAST', 'LUNCH', 'DINNER', 'SNACKS'], protein: wide(40), easeRating: 5, photo: 'https://x.test/a.jpg',
    ingredients: Array.from({ length: 80 }, (_, j) => ({ name: `${'abcdefghij'.repeat(4)}${j}`.slice(0, 50) + j })),
  }, 'u'.repeat(128), true, 1_700_000_000_000);
}

const build = (n, make) => {
  const entries = Array.from({ length: n }, (_, k) => make(k));
  return Object.fromEntries([...B.buildTree('', entries, 1, R.INDEX_VERSION)]);
};

test('sizeOf follows Firestore storage sizes', () => {
  assert.equal(B.sizeOf('abc'), 4);
  assert.equal(B.sizeOf('語'), 4);
  assert.equal(B.sizeOf(5), 8);
  assert.equal(B.sizeOf(true), 1);
  assert.equal(B.sizeOf({ a: 'x', bb: [1, 2] }), 2 + 2 + 3 + 16);
});

test('worst case: no bucket can reach 1 MiB (or the bucket budget), however big the box', () => {
  const e = worst(0);
  assert.ok(B.sizeOf(e) > 3000, `a worst entry is several KB (${B.sizeOf(e)})`);
  // The old layout: 300 of these in one part passes 1 MiB, which failed every write for that family.
  assert.ok(B.bucketBytes({ entries: Array(300).fill(e) }) > ONE_MIB);
  for (const n of [1, 50, 300, 2000]) {
    const docs = build(n, worst);
    let count = 0;
    for (const d of Object.values(docs)) {
      assert.ok(B.bucketBytes(d) <= B.BUCKET_BYTES, `bucket ${d.bucket} is ${B.bucketBytes(d)} bytes`);
      assert.ok(B.bucketBytes(d) < ONE_MIB);
      count += d.entries.length;
    }
    assert.equal(count, n);
  }
});

test('a small box is one doc; a big one is split by id prefix', () => {
  assert.deepEqual(Object.keys(build(40, typical)), ['b']);
  const big = build(3000, typical);
  assert.equal(big.b.split, true);
  assert.deepEqual(big.b.entries, []);
  for (const [id, d] of Object.entries(big)) {
    if (d.split) continue;
    assert.ok(d.entries.length <= B.BUCKET_MAX);
    for (const e of d.entries) assert.ok(e.i.startsWith(d.bucket), `${e.i} in ${id}`);
  }
  assert.equal(B.entriesOfDocs(Object.values(big)).size, 3000);
});

test('an edit in a 3,000-recipe box reads one path and rewrites one bucket', async () => {
  const f = fakeIndex(build(3000, typical));
  const before = new Map(f.docs);
  const id = idOf(1234);
  const edited = { ...typical(1234), t: 'Renamed' };
  const r = await B.rewriteBuckets(f.tx, f.col, new Map([[id, edited]]), { version: R.INDEX_VERSION });
  assert.equal(r.converted, false);
  assert.equal(f.log.sets.length, 1, `wrote ${f.log.sets}`);
  assert.equal(f.log.deletes.length, 0);
  assert.ok(f.log.reads.length <= 4, `read ${f.log.reads}`);
  const bucket = f.log.sets[0];
  assert.ok(id.startsWith(f.docs.get(bucket).bucket));
  for (const [k, d] of before) if (k !== bucket) assert.strictEqual(f.docs.get(k), d, `${k} untouched`);
  const all = B.entriesOfDocs([...f.docs.values()]);
  assert.equal(all.size, 3000);
  assert.equal(all.get(id).t, 'Renamed');
});

test('adds and removes: a new box starts at the root, a full bucket splits, an emptied one goes', async () => {
  const f = fakeIndex();
  await B.rewriteBuckets(f.tx, f.col, new Map([[idOf(1), typical(1)]]), { version: 4 });
  assert.deepEqual([...f.docs.keys()], ['b']);
  // fill past the bucket cap 40 at a time (the add callable's batch)
  let added = 1;
  for (let k = 2; added <= B.BUCKET_MAX; k += 40) {
    added += 40;
    const change = new Map(Array.from({ length: 40 }, (_, j) => [idOf(k + j), typical(k + j)]));
    await B.rewriteBuckets(f.tx, f.col, change, { version: 4 });
  }
  assert.equal(f.docs.get('b').split, true);
  const n = B.entriesOfDocs([...f.docs.values()]).size;
  assert.equal(n, added);
  // remove one: only its bucket is rewritten
  f.reset();
  await B.rewriteBuckets(f.tx, f.col, new Map([[idOf(1), null]]), { version: 4 });
  assert.equal(f.log.sets.length + f.log.deletes.length, 1);
  assert.equal(B.entriesOfDocs([...f.docs.values()]).has(idOf(1)), false);
  // remove the last one in a small box: nothing left
  const g = fakeIndex();
  await B.rewriteBuckets(g.tx, g.col, new Map([[idOf(1), typical(1)]]), { version: 4 });
  await B.rewriteBuckets(g.tx, g.col, new Map([[idOf(1), null]]), { version: 4 });
  assert.equal(g.docs.size, 0);
  // removing an id that is not there writes nothing
  g.reset();
  await B.rewriteBuckets(g.tx, g.col, new Map([[idOf(9), null]]), { version: 4 });
  assert.equal(g.log.sets.length + g.log.deletes.length, 0);
});

test('the old numbered parts (v 3) are converted on the first write, in one go', async () => {
  const entries = Array.from({ length: 700 }, (_, k) => typical(k)).sort((a, b) => (a.i < b.i ? -1 : 1));
  const legacy = {};
  for (let p = 0; p * 300 < entries.length; p++) legacy[String(p)] = { part: p, entries: entries.slice(p * 300, p * 300 + 300), at: 1, v: 3 };
  // a stray v 4 bucket from an earlier race is dropped: the numbered parts are complete
  legacy.b7 = { bucket: '7', entries: [{ i: '7'.repeat(24), t: 'Ghost', by: 'x' }], at: 1, v: 4 };
  const f = fakeIndex(legacy);
  let rebuilt = false;
  const r = await B.rewriteBuckets(f.tx, f.col, new Map([[idOf(5), null], [idOf(9000), typical(9000)]]), { version: 4, rebuild: async () => { rebuilt = true; return new Map(); } });
  assert.equal(r.converted, true);
  assert.equal(rebuilt, false);
  assert.ok([...f.docs.keys()].every(B.isBucketId), [...f.docs.keys()].join());
  const all = B.entriesOfDocs([...f.docs.values()]);
  assert.equal(all.size, 700);
  assert.equal(all.has(idOf(5)), false);
  assert.equal(all.has(idOf(9000)), true);
  assert.equal(all.has('7'.repeat(24)), false);
});

test('an index older than v 3 is rebuilt from the box on conversion', async () => {
  const f = fakeIndex({ 0: { part: 0, entries: [{ i: idOf(1), t: 'Old', by: 'a' }], at: 1 } });
  const r = await B.rewriteBuckets(f.tx, f.col, new Map([[idOf(2), typical(2)]]), {
    version: 4, rebuild: async () => new Map([[idOf(1), typical(1)]]),
  });
  assert.equal(r.converted, true);
  const all = B.entriesOfDocs([...f.docs.values()]);
  assert.deepEqual([...all.keys()].sort(), [idOf(1), idOf(2)].sort());
  assert.equal(all.get(idOf(1)).s, 4);
});

test('readers: entries from either layout, one per id, markers add nothing', () => {
  const docs = [{ part: 0, entries: [{ i: 'a', t: 'A' }] }, { bucket: '', split: true, entries: [] }, { bucket: 'a', entries: [{ i: 'a', t: 'A' }, { i: 'b', t: 'B' }] }];
  assert.deepEqual([...B.entriesOfDocs(docs).keys()], ['a', 'b']);
});
