// lib/answerCache.js: the answer cache and the barcode cache (Todd 2026-12-02, "build caches"), with a fake Firestore.
// The end-to-end path through aiRequest is in firebase/test/functions.test.js (emulator).
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const cache = require('../lib/answerCache');
const model = require('../lib/model');
const costLog = require('../lib/costLog');
const { CACHE } = require('../config');

const NOW = new Date(Date.UTC(2026, 11, 2, 12, 0, 0));
const FieldValue = { serverTimestamp: () => ({ __ts: true }), increment: (n) => ({ __inc: n }) };
const ON = { off: false, models: {}, cache: { off: false, kinds: {}, products: true } };

/** A fake Firestore: collection(c).doc(id) with get / set / update, and a switch to make every call fail. */
function fakeDb() {
  const docs = new Map();
  const calls = { get: 0, set: 0, update: 0 };
  let broken = false;
  const ref = (p) => ({
    path: p,
    get: async () => {
      calls.get += 1;
      if (broken) throw Object.assign(new Error('x'), { code: 'unavailable' });
      const d = docs.has(p) ? JSON.parse(JSON.stringify(docs.get(p))) : null;
      return { exists: d !== null, data: () => d };
    },
    set: async (body) => {
      calls.set += 1;
      if (broken) throw Object.assign(new Error('x'), { code: 'unavailable' });
      docs.set(p, { ...body, expiresAt: body.expiresAt instanceof Date ? body.expiresAt.getTime() : body.expiresAt });
    },
    update: async (body) => {
      calls.update += 1;
      const d = docs.get(p) || {};
      for (const [k, v] of Object.entries(body)) d[k] = v && v.__inc ? (Number(d[k]) || 0) + v.__inc : v;
      docs.set(p, d);
    },
  });
  return { docs, calls, break: () => { broken = true; }, db: { collection: (c) => ({ doc: (id) => ref(`${c}/${id}`) }) } };
}

const tidyPayload = JSON.stringify({ title: 'tomato soup', ingredients: ['2 cups tomatos', '1 tsp salt'],
  steps: ['boil the tomatos for 10 minutes', 'add salt'] });
const tidyAnswer = JSON.stringify({ kind: 'tidy', title: 'tomato soup', ingredients: ['2 cups tomatoes', '1 tsp salt'],
  steps: ['Boil the tomatoes for 10 minutes.', 'Add the salt.'], changes: ['Fixed spelling'] });
const MODEL = 'claude-haiku-5-5';

/** One aiRequest's worth of answerVia, counting model calls. */
function asker(f, { answer = tidyAnswer, kind = 'tidy', payload = tidyPayload, settings = ON, cost = 600 } = {}) {
  const r = { asks: 0 };
  r.run = () => cache.answerVia(f.db, FieldValue, { kind, model: MODEL, payload, settings, now: NOW, costOf: () => cost,
    ask: async () => { r.asks += 1; if (answer instanceof Error) throw answer; return answer; },
    recheck: (t) => model.recheckCached(kind, payload, t) });
  return r;
}

test('cacheKey: the same request gives the same key; payload, kind, model and version each change it', () => {
  const k = cache.cacheKey('tidy', MODEL, tidyPayload);
  assert.match(k, /^[0-9a-f]{64}$/);
  assert.equal(cache.cacheKey('tidy', MODEL, tidyPayload), k);
  assert.notEqual(cache.cacheKey('tidy', MODEL, `${tidyPayload} `), k, 'one character of payload');
  assert.notEqual(cache.cacheKey('simplify', MODEL, tidyPayload), k);
  assert.notEqual(cache.cacheKey('tidy', 'claude-sonnet-5-5', tidyPayload), k);
  assert.notEqual(cache.cacheKey('tidy', MODEL, tidyPayload, CACHE.version + 1), k);
  // Simplify's "Go further" pass and sections are part of the payload, so part of the key
  const s = (extra) => cache.cacheKey('simplify', MODEL, JSON.stringify({ title: 'x', steps: ['a'], ...extra }));
  assert.notEqual(s({ pass: 2 }), s({}));
  assert.match(cache.promptVersion('tidy'), /^[0-9a-f]{16}$/);
  assert.notEqual(cache.promptVersion('tidy'), cache.promptVersion('simplify'));
});

test('enabledFor: only the listed kinds, and config/ai can switch all or one kind off', () => {
  for (const k of ['simplify', 'tidy', 'standardize', 'compare']) assert.equal(cache.enabledFor(k, ON), true, k);
  for (const k of ['adapt', 'scan', 'label', 'tidybatch', 'organize', 'filecollections', 'learnformat']) {
    assert.equal(cache.enabledFor(k, ON), false, `${k} is never answer-cached`);
  }
  assert.equal(cache.enabledFor('tidy', { cache: { off: true } }), false);
  assert.equal(cache.enabledFor('tidy', { cache: { kinds: { tidy: false } } }), false);
  assert.equal(cache.enabledFor('simplify', { cache: { kinds: { tidy: false } } }), true);
  assert.equal(cache.enabledFor('tidy', null), true, 'no settings: config.js decides');
  assert.equal(cache.enabledFor('tidy', ON, { ...CACHE, enabled: false }), false);
});

test('answerVia: stored only on the second identical request, then answered with no model call and re-checked', async () => {
  const f = fakeDb();
  const id = `${CACHE.collection}/${cache.cacheKey('tidy', MODEL, tidyPayload)}`;
  const a = asker(f);
  const r1 = await a.run();
  assert.deepEqual({ hit: r1.hit, text: r1.text, asks: a.asks }, { hit: false, text: tidyAnswer, asks: 1 });
  assert.equal(f.docs.get(id).seen, 1);
  assert.equal(f.docs.get(id).answer, undefined, 'seen once: a marker, no answer');
  for (const field of ['uid', 'requestId', 'payload']) assert.equal(f.docs.get(id)[field], undefined, `no ${field}`);
  const r2 = await a.run();
  assert.equal(r2.hit, false);
  assert.equal(a.asks, 2);
  assert.deepEqual({ seen: f.docs.get(id).seen, answer: f.docs.get(id).answer, cost: f.docs.get(id).costMicros },
    { seen: 2, answer: tidyAnswer, cost: 600 });
  const r3 = await a.run();
  assert.equal(a.asks, 2, 'no model call');
  assert.equal(r3.hit, true);
  assert.equal(r3.savedMicros, 600);
  assert.equal(r3.text, model.recheckCached('tidy', tidyPayload, tidyAnswer), 'the re-checked answer');
  assert.equal(f.docs.get(id).hitCount, 1);
  // another payload is its own entry
  const other = asker(f, { payload: tidyPayload.replace('salt', 'pepper') });
  assert.equal((await other.run()).hit, false);
});

test('answerVia: a stored answer the checks now refuse is asked again and replaced', async () => {
  const f = fakeDb();
  const id = `${CACHE.collection}/${cache.cacheKey('tidy', MODEL, tidyPayload)}`;
  const bad = JSON.stringify({ kind: 'tidy', title: 'x', ingredients: ['3 cups tomatoes', '1 tsp salt'], steps: ['a'], changes: [] });
  await f.db.collection(CACHE.collection).doc(id.split('/')[1]).set({ kind: 'tidy', model: MODEL,
    promptVersion: cache.promptVersion('tidy'), version: CACHE.version, seen: 5, answer: bad, costMicros: 1,
    expiresAt: new Date(NOW.getTime() + 1000) });
  const a = asker(f);
  const r = await a.run();
  assert.deepEqual({ hit: r.hit, asks: a.asks, text: r.text }, { hit: false, asks: 1, text: tidyAnswer });
  assert.equal(f.docs.get(id).answer, tidyAnswer, 'replaced with the fresh, checked answer');
});

test('answerVia: expired, other prompt version or a failed read are misses; a read failure writes nothing', async () => {
  const f = fakeDb();
  const key = cache.cacheKey('tidy', MODEL, tidyPayload);
  const base = { kind: 'tidy', model: MODEL, promptVersion: cache.promptVersion('tidy'), version: CACHE.version, seen: 3,
    answer: tidyAnswer, costMicros: 1 };
  await f.db.collection(CACHE.collection).doc(key).set({ ...base, expiresAt: new Date(NOW.getTime() - 1) });
  assert.equal((await asker(f).run()).hit, false, 'expired');
  await f.db.collection(CACHE.collection).doc(key).set({ ...base, promptVersion: 'old', expiresAt: new Date(NOW.getTime() + 1e6) });
  assert.equal((await asker(f).run()).hit, false, 'another prompt version');
  const g = fakeDb();
  g.break();
  const a = asker(g);
  const r = await a.run();
  assert.deepEqual({ hit: r.hit, asks: a.asks, text: r.text }, { hit: false, asks: 1, text: tidyAnswer });
  assert.equal(g.calls.set, 0);
});

test('answerVia: a write failure, a model failure, the stub and the off switch never break or pollute anything', async () => {
  const f = fakeDb();
  const failing = asker(f, { answer: new model.ModelAnswerError('refused', 'test') });
  await assert.rejects(failing.run(), /refused/);
  assert.equal(f.calls.set, 0, 'a refused answer is never stored');
  const stub = asker(f, { answer: JSON.stringify({ stub: true, kind: 'tidy' }) });
  await stub.run();
  await stub.run();
  assert.equal(f.calls.set, 0, 'the stub is never stored');
  const off = fakeDb();
  const a = asker(off, { settings: { cache: { off: true } } });
  await a.run();
  await a.run();
  assert.deepEqual(off.calls, { get: 0, set: 0, update: 0 }, 'switched off: no reads or writes at all');
  const adapt = fakeDb();
  await asker(adapt, { kind: 'adapt', answer: '{"kind":"adapt"}' }).run();
  assert.deepEqual(adapt.calls, { get: 0, set: 0, update: 0 }, 'adapt is never looked up');
});

test('storeBody / cacheableAnswer: a marker until storeAfterSeen, TTL from ttlDays, no oversized or foreign answers', () => {
  const b1 = cache.storeBody({ kind: 'tidy', model: MODEL, answer: tidyAnswer, costMicros: 5.4, seen: 0, now: NOW, FieldValue });
  assert.equal(b1.answer, undefined);
  assert.equal(b1.expiresAt.getTime(), NOW.getTime() + CACHE.ttlDays * cache.DAY_MS);
  const b2 = cache.storeBody({ kind: 'tidy', model: MODEL, answer: tidyAnswer, costMicros: 5.4, seen: 1, now: NOW, FieldValue });
  assert.deepEqual({ answer: b2.answer, costMicros: b2.costMicros, seen: b2.seen, hitCount: b2.hitCount },
    { answer: tidyAnswer, costMicros: 5, seen: 2, hitCount: 0 });
  assert.equal(cache.cacheableAnswer('tidy', tidyAnswer), true);
  assert.equal(cache.cacheableAnswer('simplify', tidyAnswer), false, 'another kind');
  assert.equal(cache.cacheableAnswer('tidy', 'not json'), false);
  assert.equal(cache.cacheableAnswer('tidy', JSON.stringify({ kind: 'tidy', x: 'a'.repeat(CACHE.maxAnswerChars) })), false);
  assert.equal(cache.hitIsFree(), !CACHE.chargeOnHit);
  assert.equal(CACHE.chargeOnHit, true, 'Todd: a cached answer costs what a fresh one would');
});

test('recheckCached: the same checks as a fresh answer; never the stub or another kind', () => {
  assert.throws(() => model.recheckCached('tidy', tidyPayload, '{'), model.ModelAnswerError);
  assert.throws(() => model.recheckCached('tidy', tidyPayload, JSON.stringify({ stub: true, kind: 'tidy' })), model.ModelAnswerError);
  assert.throws(() => model.recheckCached('tidy', tidyPayload, tidyAnswer.replace('"tidy"', '"simplify"')), model.ModelAnswerError);
  const lostNumber = tidyAnswer.replace('2 cups', '3 cups');
  assert.ok(JSON.parse(model.recheckCached('tidy', tidyPayload, lostNumber)).ingredients[0].startsWith('2 cups'),
    'a changed number is repaired back exactly as for a fresh answer');
  assert.throws(() => model.recheckCached('tidy', tidyPayload, JSON.stringify({ kind: 'tidy', title: 'x' })), /schema/);
  // flags checkAnswer adds itself are recomputed, not trusted
  const same = JSON.stringify({ kind: 'tidy', title: 'tomato soup', ingredients: JSON.parse(tidyPayload).ingredients,
    steps: JSON.parse(tidyPayload).steps, changes: [] });
  assert.equal(JSON.parse(model.recheckCached('tidy', tidyPayload, same)).unchanged, true);
  assert.equal(JSON.parse(model.recheckCached('tidy', tidyPayload, tidyAnswer.replace('{', '{"unchanged":true,'))).unchanged, undefined);
});

test('gtinOf: UPC-A, EAN-13, EAN-8 and GTIN-14 by check digit; store-only codes and coupons never', () => {
  assert.equal(cache.gtinOf('036000291452'), '00036000291452', 'UPC-A');
  assert.equal(cache.gtinOf('0036000291452'), '00036000291452', 'the same product as EAN-13: one doc');
  assert.equal(cache.gtinOf('4006381333931'), '04006381333931', 'EAN-13');
  assert.equal(cache.gtinOf('96385074'), '00000096385074', 'EAN-8');
  assert.equal(cache.gtinOf(' 036000291452 '), '00036000291452');
  assert.equal(cache.gtinOf('036000291453'), null, 'wrong check digit');
  assert.equal(cache.gtinOf('2012345678903'), null, 'EAN-13 2x: in-store / variable weight');
  assert.equal(cache.gtinOf('212345678909'), null, 'UPC-A number system 2: variable weight');
  assert.equal(cache.gtinOf('501234567890'), null, 'UPC-A number system 5: coupon');
  assert.equal(cache.gtinOf('9900000000011'), null, 'EAN-13 99: coupon');
  assert.equal(cache.gtinOf('00012348'), null, 'EAN-8 starting 0: store-only');
  assert.equal(cache.gtinOf('000000000000'), null);
  for (const x of [null, '', 'abc', '12345', 36000291452, {}]) assert.equal(cache.gtinOf(x), null, String(x));
  assert.equal(cache.barcodeOf(JSON.stringify({ barcode: '036000291452', images: [] })), '00036000291452');
  assert.equal(cache.barcodeOf(JSON.stringify({ images: [] })), null);
  assert.equal(cache.barcodeOf('not json'), null);
});

const labelPayload = (barcode) => JSON.stringify({ barcode, images: [{ mediaType: 'image/jpeg', data: 'A'.repeat(300) }] });
const labelAnswer = (product, brand = 'Jif', category = 'PANTRY') => JSON.stringify({ kind: 'label', brand, product, category });

test('barcode cache: served once two reads agree; a read that disagrees starts again; the photo is never kept', async () => {
  const f = fakeDb();
  const payload = labelPayload('036000291452');
  const read = (product, extra = {}) => asker(f, { kind: 'label', payload, answer: labelAnswer(product), cost: 300, ...extra });
  const docOf = () => f.docs.get(`${CACHE.products.collection}/00036000291452`);
  assert.equal((await read('Creamy Peanut Butter').run()).hit, false);
  assert.deepEqual({ reads: docOf().reads, confirmed: docOf().confirmed }, { reads: 1, confirmed: false });
  assert.equal((await read('Crunchy Peanut Butter').run()).hit, false);
  assert.deepEqual({ product: docOf().product, reads: docOf().reads }, { product: 'Crunchy Peanut Butter', reads: 1 }, 'disagrees: starts again');
  assert.equal((await read('crunchy  peanut-butter').run()).hit, false);
  assert.deepEqual({ reads: docOf().reads, confirmed: docOf().confirmed }, { reads: 2, confirmed: true }, 'agrees apart from case and punctuation');
  const third = read('Something Else');
  const r = await third.run();
  assert.deepEqual({ hit: r.hit, asks: third.asks, savedMicros: r.savedMicros }, { hit: true, asks: 0, savedMicros: 300 });
  assert.deepEqual(JSON.parse(r.text), { kind: 'label', brand: 'Jif', product: 'crunchy peanut-butter', category: 'PANTRY' }, 're-checked: cleaned as a fresh read');
  assert.equal(docOf().hitCount, 1);
  assert.equal(JSON.stringify(docOf()).includes('AAAA'), false, 'no photo data');
  for (const field of ['uid', 'images', 'barcode']) assert.equal(docOf()[field], undefined);
});

test('barcode cache: no barcode, a store-only code, the stub or the switch: the model as before, nothing stored', async () => {
  const f = fakeDb();
  const run = (payload, extra = {}) => asker(f, { kind: 'label', payload, answer: labelAnswer('Peanut Butter'), ...extra }).run();
  await run(labelPayload(undefined));
  await run(labelPayload('2012345678903'));
  await run(labelPayload('036000291452'), { answer: JSON.stringify({ stub: true, kind: 'label' }) });
  await run(labelPayload('036000291452'), { answer: labelAnswer('') });
  assert.equal(f.calls.set, 0);
  const off = fakeDb();
  await asker(off, { kind: 'label', payload: labelPayload('036000291452'), settings: { cache: { products: false } } }).run();
  assert.deepEqual(off.calls, { get: 0, set: 0, update: 0 });
  assert.equal(cache.productsEnabled({ cache: { off: true } }), false);
  assert.equal(cache.productsEnabled(ON), true);
});

test('productBody: brand and category carried over from agreeing reads; confirmReads from config', () => {
  const prev = { product: 'Seasoned Salt', brand: "Lawry's", category: 'SPICES', reads: 1, hitCount: 4 };
  const b = cache.productBody({ prev, read: { product: 'Seasoned Salt', brand: '', category: '' }, costMicros: 10, now: NOW });
  assert.deepEqual({ brand: b.brand, category: b.category, reads: b.reads, confirmed: b.confirmed, hitCount: b.hitCount },
    { brand: "Lawry's", category: 'SPICES', reads: 2, confirmed: true, hitCount: 4 });
  const one = cache.productBody({ prev: null, read: { product: 'X', brand: '', category: '' }, now: NOW,
    cfg: { ...CACHE, products: { ...CACHE.products, confirmReads: 1 } } });
  assert.equal(one.confirmed, true, 'confirmReads 1 = served after the first read');
  assert.equal(cache.productBody({ prev, read: { product: '' }, now: NOW }), null);
  assert.equal(cache.productAnswer({ ...b, confirmed: false }, NOW), null);
  assert.equal(cache.productAnswer({ ...b, expiresAt: NOW.getTime() - 1 }, NOW), null);
});

test('costLog cacheIncrements: hits, misses and savings by kind and day', () => {
  const inc = (n) => n;
  assert.deepEqual(costLog.cacheIncrements(inc, { kind: 'simplify', day: '02', hits: 1, misses: 0, savedMicros: 11500.4 }), {
    hits: 1, misses: 0, savedMicros: 11500,
    byKind: { simplify: { hits: 1, misses: 0, savedMicros: 11500 } },
    byDay: { '02': { hits: 1, savedMicros: 11500 } },
  });
});
