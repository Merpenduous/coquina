// Tidy in the background (Todd 2026-12-02): lib/tidyJobs.js (pure) and tidyBatch.js (the callable's steps and the
// poller) against a small in-memory Firestore and a FAKE Anthropic batch client. Nothing here calls the real API.
'use strict';

const { describe, it, beforeEach } = require('node:test');
const assert = require('node:assert/strict');

const { TIDY_BATCH, AI_LIMITS } = require('../config');
const tj = require('../lib/tidyJobs');
const model = require('../lib/model');
const aiConfig = require('../lib/aiConfig');
const starterLib = require('../lib/starter');
const { makeTidyBatch } = require('../tidyBatch');

// ------------------------------------------------------------------------------------------------ fake Firestore

const OP = Symbol('op');
const FieldValue = {
  increment: (n) => ({ [OP]: 'inc', n }),
  delete: () => ({ [OP]: 'del' }),
  serverTimestamp: () => ({ [OP]: 'ts' }),
};

function resolve(v, prev) {
  if (v && v[OP] === 'inc') return (Number(prev) || 0) + v.n;
  if (v && v[OP] === 'ts') return new Date();
  if (v instanceof Date) return v;
  if (Array.isArray(v)) return v.map((x) => resolve(x));
  if (v && typeof v === 'object') {
    const o = {};
    for (const [k, x] of Object.entries(v)) if (!(x && x[OP] === 'del')) o[k] = resolve(x, prev && prev[k]);
    return o;
  }
  return v;
}
function merge(target, src) {
  const out = { ...(target || {}) };
  for (const [k, v] of Object.entries(src)) {
    if (v && v[OP] === 'del') delete out[k];
    else if (v && typeof v === 'object' && !v[OP] && !(v instanceof Date) && !Array.isArray(v)) out[k] = merge(out[k], v);
    else out[k] = resolve(v, out[k]);
  }
  return out;
}
function setPath(obj, path, v) {
  const parts = path.split('.');
  const out = { ...obj };
  let cur = out;
  for (let i = 0; i < parts.length - 1; i++) {
    cur[parts[i]] = { ...(cur[parts[i]] || {}) };
    cur = cur[parts[i]];
  }
  const last = parts[parts.length - 1];
  if (v && v[OP] === 'del') delete cur[last];
  else cur[last] = resolve(v, cur[last]);
  return out;
}

class FakeDb {
  constructor() { this.docs = new Map(); }
  collection(name) { return new Coll(this, name); }
  doc(path) { return new Doc(this, path); }
  batch() {
    const ops = [];
    return { set: (r, d, o) => ops.push(() => r.set(d, o)), update: (r, d) => ops.push(() => r.update(d)),
      delete: (r) => ops.push(() => r.delete()), commit: async () => { for (const f of ops) await f(); } };
  }
  async runTransaction(fn) {
    const tx = { get: (r) => r.get(), set: (r, d, o) => r.set(d, o), update: (r, d) => r.update(d) };
    // One at a time, as Firestore makes transactions on the same document behave.
    const run = (this.txQueue || Promise.resolve()).then(() => fn(tx));
    this.txQueue = run.catch(() => {});
    return run;
  }
  async recursiveDelete(ref) {
    const p = ref.path;
    for (const k of [...this.docs.keys()]) if (k === p || k.startsWith(`${p}/`)) this.docs.delete(k);
  }
}
class Doc {
  constructor(db, path) { this.db = db; this.path = path; this.id = path.split('/').pop(); }
  collection(name) { return new Coll(this.db, `${this.path}/${name}`); }
  async get() {
    const d = this.db.docs.get(this.path);
    return { exists: d !== undefined, id: this.id, ref: this, data: () => (d === undefined ? undefined : structuredClone(d)),
      get: (f) => (d === undefined ? undefined : f.split('.').reduce((o, k) => (o == null ? undefined : o[k]), d)) };
  }
  async set(data, opts) {
    const prev = this.db.docs.get(this.path);
    this.db.docs.set(this.path, opts && opts.merge ? merge(prev, data) : merge({}, data));
  }
  async update(data) {
    let d = this.db.docs.get(this.path);
    if (d === undefined) throw Object.assign(new Error('NOT_FOUND'), { code: 5 });
    for (const [k, v] of Object.entries(data)) d = setPath(d, k, v);
    this.db.docs.set(this.path, d);
  }
  async delete() { this.db.docs.delete(this.path); }
}
class Coll {
  constructor(db, path, q = {}) { this.db = db; this.path = path; this.q = q; this.id = path.split('/').pop(); }
  doc(id) { return new Doc(this.db, `${this.path}/${id}`); }
  where(f, op, v) { return new Coll(this.db, this.path, { ...this.q, where: [...(this.q.where || []), [f, op, v]] }); }
  orderBy(f) { return new Coll(this.db, this.path, { ...this.q, order: f }); }
  limit(n) { return new Coll(this.db, this.path, { ...this.q, limit: n }); }
  startAfter(id) { return new Coll(this.db, this.path, { ...this.q, after: id }); }
  async get() {
    const depth = this.path.split('/').length + 1;
    let rows = [...this.db.docs.entries()].filter(([k]) => k.startsWith(`${this.path}/`) && k.split('/').length === depth)
      .map(([k, d]) => ({ id: k.split('/').pop(), path: k, d }));
    for (const [f, op, v] of this.q.where || []) {
      const val = (r) => (typeof f === 'string' ? r.d[f] : r.id);
      const cmp = (a) => (a instanceof Date ? a.getTime() : a);
      rows = rows.filter((r) => (op === '<=' ? val(r) != null && cmp(val(r)) <= cmp(v) : op === '>=' ? val(r) >= v : op === '<' ? val(r) < v : val(r) === v));
    }
    rows.sort((a, b) => (a.id < b.id ? -1 : 1));
    if (this.q.after) rows = rows.filter((r) => r.id > this.q.after);
    if (this.q.limit) rows = rows.slice(0, this.q.limit);
    const docs = rows.map((r) => ({ id: r.id, ref: new Doc(this.db, r.path), data: () => structuredClone(r.d), get: (f) => r.d[f] }));
    return { docs, size: docs.length, empty: docs.length === 0 };
  }
  async listDocuments() { return []; }
}

// ------------------------------------------------------------------------------------------------ fake Anthropic

function fakeAnthropic() {
  const state = { batches: new Map(), creates: [], cancels: [], answer: null, status: 'ended' };
  const client = {
    messages: {
      batches: {
        create: async ({ requests }) => {
          const id = `msgbatch_${state.creates.length + 1}`;
          state.creates.push({ id, requests });
          state.batches.set(id, requests);
          return { id, processing_status: 'in_progress' };
        },
        retrieve: async () => ({ processing_status: state.status }),
        cancel: async (id) => { state.cancels.push(id); return { id, processing_status: 'canceling' }; },
        results: async (id) => {
          const reqs = state.batches.get(id) || [];
          const lines = reqs.map((r) => ({ custom_id: r.custom_id, result: state.answer(r) }));
          return (async function* gen() { for (const l of lines) yield l; }());
        },
      },
    },
  };
  return { state, client };
}

const usage = { input_tokens: 1000, output_tokens: 200, cache_read_input_tokens: 500, cache_creation_input_tokens: 0 };
const st = (xs) => xs.map((text) => ({ text, section: '' }));
const ok = (text, m = 'claude-haiku-5-5') => ({ type: 'succeeded', message: { model: m, stop_reason: 'end_turn', usage,
  content: [{ type: 'text', text }] } });

// ------------------------------------------------------------------------------------------------ the requests

const recipe = (i) => ({ title: `Soup ${i}`, ingredients: [`${i} cups water`, '1 tsp salt'], steps: ['Boil the water.', 'Add the salt.', 'Stir it for 5 minutes.', 'Serve hot.'] });
const ids = (from, n) => Array.from({ length: n }, (_, k) => ({ id: `rec${from + k}`, fp: `fp${from + k}` }));
function cleanItem(from, n = 6) {
  return { kind: 'tidybatch', recipes: ids(from, n),
    payload: JSON.stringify({ recipes: Array.from({ length: n }, (_, k) => ({ id: `r${k}`, ...recipe(from + k) })) }) };
}
function organizeItem(from, n = 20) {
  return { kind: 'organize', recipes: ids(from, n),
    payload: JSON.stringify({ courses: ['Main', 'Side'], recipes: Array.from({ length: n }, (_, k) => ({ id: `${k + 1}`, title: `Soup ${from + k}`,
      tags: [], ingredients: ['water'] })) }) };
}
function simplifyItem(i, extra = {}) {
  return { kind: 'simplify', recipes: [{ id: `rec${i}`, fp: `fp${i}` }], payload: JSON.stringify({ ...recipe(i), ...extra }) };
}
/** The Clean up answer for one batch request: every recipe's first step clearer (unchangedFirst: the first recipe of
 *  the batch left as it is). */
function cleanAnswer(req, { unchangedFirst = false } = {}) {
  const p = payloadOf(req);
  return JSON.stringify({ recipes: p.recipes.map((r, k) => ({ id: r.id, title: r.title, ingredientEdits: [],
    stepEdits: unchangedFirst && k === 0 ? [] : [{ index: 0, text: 'Boil the water well.' }],
    changes: unchangedFirst && k === 0 ? [] : ['Clearer first step.'] })) });
}
function payloadOf(req) {
  return JSON.parse(req.params.messages[0].content.replace(/^<payload>\n/, '').replace(/\n<\/payload>[\s\S]*$/, ''));
}

// ------------------------------------------------------------------------------------------------ the harness

function harness({ plus = false, source = 'NONE', balance = 1000, starter = 0, real = true, offFor = false, refuseAt = 0 } = {}) {
  const db = new FakeDb();
  const fake = fakeAnthropic();
  const holds = [];
  const gaveBack = [];
  const spend = [];
  let clock = new Date('2026-12-02T12:00:00Z');
  db.docs.set('users/u1/entitlements/actions', { balance, starterBalance: starter, starterAt: new Date() });
  const takeUses = async (auth, kind, payload, now, p, s, bulk, opts) => {
    holds.push({ kind, bulk, opts });
    if (refuseAt && holds.length === refuseAt) return { refused: { ok: false, reason: 'balance', message: 'not enough' } };
    const a = db.docs.get('users/u1/entitlements/actions');
    if (!p) {
      const fromStarter = opts.starterCovered ? Math.min(a.starterBalance || 0, opts.cost) : 0;
      const fromPack = opts.cost - fromStarter;
      if ((a.balance || 0) < fromPack) return { refused: { ok: false, reason: 'balance', message: 'not enough' } };
      db.docs.set('users/u1/entitlements/actions', { ...a, balance: a.balance - fromPack, starterBalance: (a.starterBalance || 0) - fromStarter });
      return { held: { branch: 'paid', cost: opts.cost, paid: { fromStarter, fromPack }, spendTo: fromPack ? 'paid' : 'starter' } };
    }
    return { held: { branch: bulk ? 'bulk' : 'plus', uses: opts.uses, spendTo: 'global' } };
  };
  const giveBackHeld = async (uid, held, n) => {
    const k = n ?? (held.branch === 'paid' ? held.cost : held.uses);
    gaveBack.push({ branch: held.branch, n: k });
    if (held.branch === 'paid') {
      const a = db.docs.get('users/u1/entitlements/actions');
      const back = starterLib.giveBackSplit(k, held.paid);
      db.docs.set('users/u1/entitlements/actions', { ...a, balance: a.balance + back.toPack, starterBalance: (a.starterBalance || 0) + back.toStarter });
    }
  };
  const lib = makeTidyBatch({
    db, FieldValue, HttpsError: class extends Error { constructor(code, m) { super(m); this.code = code; } },
    requireUser: (r) => r.auth, takeUses, giveBackHeld,
    recordHeldSpend: async (uid, held, s) => { spend.push(s); },
    recordOrphanSpend: async (s) => { spend.push({ orphan: true, ...s }); },
    resolvePlus: async () => ({ plus, source }),
    advancedOff: async () => offFor,
    clientFactory: () => fake.client,
    realModel: () => real,
    inEmulator: false,
    now: () => clock,
  });
  const call = (data) => lib.handle({ auth: { uid: 'u1', token: {} }, data });
  const balanceNow = () => db.docs.get('users/u1/entitlements/actions').balance;
  return { db, fake, lib, call, holds, gaveBack, spend, balanceNow, tick: (ms) => { clock = new Date(clock.getTime() + ms); } };
}

/** begin + add (chunked) + start for these items. */
async function submit(h, items, { box = 'mine', tool = 'everything', meta = { level: 'simplify' } } = {}) {
  const b = await h.call({ step: 'begin', box, tool, meta });
  assert.equal(b.ok, true, JSON.stringify(b));
  for (let i = 0; i < items.length; i += TIDY_BATCH.maxPerAdd) {
    const a = await h.call({ step: 'add', box, jobId: b.jobId, items: items.slice(i, i + TIDY_BATCH.maxPerAdd) });
    assert.equal(a.ok, true, JSON.stringify(a));
  }
  return { jobId: b.jobId, start: await h.call({ step: 'start', box, jobId: b.jobId }) };
}

/** 9 Clean up batches (54 recipes), 3 Organize groups, 54 Simplify: 54 recipes. */
function everythingItems(n = 54) {
  const out = [];
  for (let i = 0; i < n; i += 6) out.push(cleanItem(i, Math.min(6, n - i)));
  for (let i = 0; i < n; i += 20) out.push(organizeItem(i, Math.min(20, n - i)));
  for (let i = 0; i < n; i++) out.push(simplifyItem(i));
  return out;
}

const answerAll = (h, opts = {}) => {
  h.fake.state.answer = (req) => {
    const kind = req.custom_id[0];
    if (kind === 'c') return ok(cleanAnswer(req, opts));
    if (kind === 'o') {
      const p = payloadOf(req);
      return ok(JSON.stringify({ recipes: p.recipes.map((r) => ({ id: r.id, courses: ['Main'], tags: ['soup'], cuisine: '' })) }));
    }
    const p = payloadOf(req);
    if (opts.simplifyFail && opts.simplifyFail(req)) return opts.simplifyFail(req);
    return ok(JSON.stringify({ steps: st([p.steps.slice(0, 2).join(' '), ...p.steps.slice(2)]) }), 'claude-sonnet-5-5');
  };
};

async function allResults(h, jobId, box = 'mine') {
  const out = [];
  let after;
  for (;;) {
    const r = await h.call({ step: 'results', box, jobId, after });
    assert.equal(r.ok, true, JSON.stringify(r));
    out.push(...r.items);
    if (!r.next) return out;
    after = r.next;
  }
}

beforeEach(() => aiConfig.resetCache());

// ------------------------------------------------------------------------------------------------ pure

describe('tidyJobs (pure)', () => {
  it('the threshold is one constant, 50', () => {
    assert.equal(TIDY_BATCH.minRecipes, 50);
    assert.match(tj.MESSAGES.tooFew, /50 or more recipes/);
  });

  it('cleanItem takes the three kinds aiRequest batches, with their payload checks', () => {
    assert.equal(tj.cleanItem(cleanItem(0)).kind, 'tidybatch');
    assert.equal(tj.cleanItem(organizeItem(0)).units, 20);
    assert.equal(tj.cleanItem(simplifyItem(1)).units, 1);
    assert.equal(tj.cleanItem({ ...simplifyItem(1), kind: 'adapt' }).problem, 'kind');
    assert.equal(tj.cleanItem({ ...simplifyItem(1), payload: 'x'.repeat(AI_LIMITS.maxPayloadChars + 1) }).problem, 'payload');
    assert.equal(tj.cleanItem({ ...cleanItem(0, 3), recipes: ids(0, 2) }).problem, 'recipes', 'recipes listed = recipes sent');
    assert.equal(tj.cleanItem({ ...simplifyItem(1), recipes: [] }).problem, 'recipes');
    assert.equal(tj.cleanItem({ kind: 'organize', recipes: ids(0, 21), payload: JSON.stringify({ courses: [], recipes: Array.from({ length: 21 }, (_, k) => ({ id: `${k + 1}`, title: 'x' })) }) }).problem, 'payload');
  });

  it('item ids are valid custom_ids', () => {
    for (const k of TIDY_BATCH.kinds) assert.match(tj.itemId(k, 2999), tj.ID_RX);
    assert.equal(tj.jobId('u1', 'family_abc'), 'u1__family_abc');
    assert.equal(tj.jobId('u1', 'bad/box'), null);
  });

  it('planHolds prices each kind as aiRequest does and asks the starter per kind', () => {
    const items = everythingItems(54).map((it) => tj.cleanItem(it));
    const holds = tj.planHolds(items, { modelFor: (k) => aiConfig.modelFor(k), covers: starterLib.coversModel });
    const by = Object.fromEntries(holds.map((h) => [h.kind, h]));
    assert.deepEqual(holds.map((h) => h.kind), ['tidybatch', 'organize', 'simplify']);
    assert.equal(by.tidybatch.cost, 54, 'one action a recipe');
    assert.equal(by.organize.cost, 9, '3 actions per 20 recipes (3 groups)');
    assert.equal(by.simplify.cost, 54);
    assert.equal(by.tidybatch.uses, 54);
    assert.equal(by.organize.uses, 3, 'a family use per request');
    assert.ok(holds.every((h) => h.covered), 'Haiku and Sonnet kinds are starter-covered');
    // config/ai moving Simplify to Opus: the starter stops covering Simplify only.
    const opus = tj.planHolds(items, { modelFor: (k) => (k === 'simplify' ? 'claude-opus-5-5' : aiConfig.modelFor(k)), covers: starterLib.coversModel });
    assert.deepEqual(opus.map((h) => h.covered), [true, true, false]);
  });

  it('affordable: starter actions count only towards the kinds they cover', () => {
    const holds = [{ kind: 'tidybatch', cost: 54, covered: true }, { kind: 'simplify', cost: 54, covered: false }];
    assert.deepEqual(tj.affordable(holds, 60, 10), { enough: false, have: 70, need: 108 });
    assert.equal(tj.affordable(holds, 100, 10).enough, true);
    assert.deepEqual(tj.affordable([{ kind: 'simplify', cost: 54, covered: false }], 50, 100), { enough: false, have: 50, need: 54 });
  });

  it('batch requests: aiRequest\'s own body, no fallback beta, 1-hour prompt cache', () => {
    const items = [{ id: 's1', ...tj.cleanItem(simplifyItem(1)) }];
    const [r] = tj.batchRequests(model.buildRequest, items, { simplify: 'claude-sonnet-5-5' });
    assert.equal(r.custom_id, 's1');
    assert.equal(r.params.model, 'claude-sonnet-5-5');
    assert.equal(r.params.fallbacks, undefined);
    assert.equal(r.params.betas, undefined);
    assert.deepEqual(r.params.system[0].cache_control, { type: 'ephemeral', ttl: '1h' });
    assert.equal(r.params.output_config.format.type, 'json_schema');
    assert.match(r.params.messages[0].content, /The payload has 4 steps/);
    const retry = tj.batchRequests(model.buildRequest, [{ ...items[0], retryNote: 'Keep to the range above.' }], { simplify: 'claude-sonnet-5-5' });
    assert.match(retry[0].params.messages[0].content, /Keep to the range above\.$/);
    assert.throws(() => tj.batchRequests(model.buildRequest, [{ ...items[0], id: 'bad id!' }], { simplify: 'x' }));
  });

  it('batchMicros: half the price, with 1-hour cache writes at 2x input', () => {
    const u = { input_tokens: 1e6, output_tokens: 0 };
    assert.equal(tj.batchMicros(u, 'claude-sonnet-5-5').micros, 1e6, '$2/MTok -> $1');
    assert.equal(tj.batchMicros(u, 'claude-sonnet-5-5').full, 2e6);
    const w = { cache_creation_input_tokens: 1e6, cache_creation: { ephemeral_1h_input_tokens: 1e6 } };
    assert.equal(tj.batchMicros(w, 'claude-sonnet-5-5').full, 4e6, '1h write = 2x input ($4/MTok)');
    assert.equal(tj.batchMicros(w, 'claude-sonnet-5-5').micros, 2e6);
  });

  const judgeOpts = (share, round = 1) => ({ checkAnswer: model.checkAnswer, retryNoteOf: model.retryNoteFor,
    ModelAnswerError: model.ModelAnswerError, share, round });

  it('judge: an answer passes the same checks as aiRequest; refused ones are given back', () => {
    const it0 = { kind: 'simplify', ...tj.cleanItem(simplifyItem(1)) };
    const good = tj.judge(it0, ok(JSON.stringify({ steps: st(['Boil the water and add the salt.', 'Stir it for 5 minutes.', 'Serve hot.']) })), judgeOpts(1));
    assert.equal(good.status, 'ok');
    assert.equal(good.back, 0);
    assert.equal(JSON.parse(good.answer).kind, 'simplify');
    // Lost the "5 minutes": refused, and round 1 asks again.
    const lost = tj.judge(it0, ok(JSON.stringify({ steps: st(['Boil the water and add the salt.', 'Stir it.', 'Serve hot.']) })), judgeOpts(1));
    assert.equal(lost.status, 'retry');
    assert.match(lost.retryNote, /5/);
    assert.equal(lost.back, 0);
    // Round 2 does not ask again: refused, given back.
    assert.deepEqual([tj.judge(it0, ok(JSON.stringify({ steps: st(['x', 'y']) })), judgeOpts(1, 2)).status, tj.judge(it0, ok(JSON.stringify({ steps: st(['x', 'y']) })), judgeOpts(1, 2)).back], ['refused', 1]);
    assert.equal(tj.judge(it0, ok('not json'), judgeOpts(1)).status, 'refused');
    const cut = ok('{}');
    cut.message.stop_reason = 'max_tokens';
    assert.equal(tj.judge(it0, cut, judgeOpts(1)).back, 1);
  });

  it('judge: errored, canceled and expired are given back (and not billed by Anthropic)', () => {
    const it0 = { kind: 'organize', ...tj.cleanItem(organizeItem(0)) };
    for (const type of ['errored', 'canceled', 'expired']) {
      const j = tj.judge(it0, { type }, judgeOpts(3));
      assert.equal(j.back, 3, type);
      assert.equal(j.usage, undefined, 'no spend');
    }
  });

  it('judge: a Clean up batch gives back its unchanged recipes; a "Go further" Simplify that changed nothing is free', () => {
    const it0 = { kind: 'tidybatch', ...tj.cleanItem(cleanItem(0, 3)) };
    const req = { params: model.buildRequest('tidybatch', it0.payload, '', 'claude-haiku-5-5') };
    const j = tj.judge(it0, ok(cleanAnswer(req, { unchangedFirst: true })), judgeOpts(3));
    assert.equal(j.status, 'ok');
    assert.equal(j.back, 1);
    const further = { kind: 'simplify', ...tj.cleanItem(simplifyItem(2, { pass: 2 })) };
    const same = tj.judge(further, ok(JSON.stringify({ steps: st(recipe(2).steps) })), judgeOpts(1));
    assert.equal(same.status, 'ok');
    assert.equal(same.back, 1);
  });

  it('room never gives back more than was held', () => {
    assert.equal(tj.room({ branch: 'paid', cost: 10 }, 7), 3);
    assert.equal(tj.room({ branch: 'bulk', uses: 4 }, 9), 0);
  });

  it('summary never shows a payload, an answer or a held record', () => {
    const s = tj.summary({ state: 'ready', holds: { simplify: { held: { branch: 'paid' } } }, payload: 'x', counts: { done: 3, ok: 2, notDone: 1 } });
    assert.equal(s.holds, undefined);
    assert.equal(s.payload, undefined);
    assert.equal(s.done, 3);
  });
});

// ------------------------------------------------------------------------------------------------ the flow

describe('tidyBatch flow (fake Firestore, fake Anthropic client)', () => {
  it('fewer than 50 recipes is refused on the server, and nothing is held', async () => {
    const h = harness();
    const { start } = await submit(h, everythingItems(49));
    assert.equal(start.ok, false);
    assert.equal(start.reason, 'tooFew');
    assert.equal(h.holds.length, 0);
    assert.equal(h.fake.state.creates.length, 0);
    assert.equal((await h.call({ step: 'status', box: 'mine' })).state, 'none');
  });

  it('not enough actions: today\'s balance message, nothing held or sent', async () => {
    const h = harness({ balance: 40 });
    const { start } = await submit(h, everythingItems(54));
    assert.equal(start.reason, 'balance');
    assert.equal(start.message, 'This needs 117 actions and you have 40. Get a pack in Settings > Advanced features.');
    assert.equal(h.holds.length, 0);
    assert.equal(h.balanceNow(), 40);
    assert.equal(h.fake.state.creates.length, 0);
  });

  it('submit holds the full price per kind and sends one batch', async () => {
    const h = harness({ balance: 500 });
    const { start } = await submit(h, everythingItems(54));
    assert.equal(start.ok, true, JSON.stringify(start));
    assert.equal(start.state, 'submitted');
    assert.equal(start.recipes, 54);
    assert.equal(start.charged, 117);
    assert.deepEqual(h.holds.map((x) => [x.kind, x.opts.cost]), [['tidybatch', 54], ['organize', 9], ['simplify', 54]]);
    assert.equal(h.balanceNow(), 500 - 117);
    assert.equal(h.fake.state.creates.length, 1);
    assert.equal(h.fake.state.creates[0].requests.length, 9 + 3 + 54);
    assert.ok(h.fake.state.creates[0].requests.every((r) => tj.ID_RX.test(r.custom_id) && !r.params.fallbacks));
  });

  it('a second job for the same box is "busy"; another box is fine', async () => {
    const h = harness({ balance: 1000 });
    await submit(h, everythingItems(54));
    const again = await h.call({ step: 'begin', box: 'mine', tool: 'cleanup' });
    assert.equal(again.reason, 'busy');
    assert.equal(again.state, 'submitted');
    assert.equal((await h.call({ step: 'begin', box: 'family_f1', tool: 'cleanup' })).ok, true);
  });

  it('a held starter pays only the kinds it covers (per-kind holds)', async () => {
    const h = harness({ balance: 200, starter: 10 });
    await submit(h, everythingItems(54));
    assert.deepEqual(h.holds.map((x) => x.opts.starterCovered), [true, true, true]);
    const fam = harness({ plus: true, source: 'FAMILY' });
    await submit(fam, everythingItems(54));
    assert.deepEqual(fam.holds.map((x) => [x.bulk, x.opts.uses]), [[true, 54], [true, 3], [true, 54]], 'family Tidy everything = bulk, aiRequest uses');
    const famClean = harness({ plus: true, source: 'FAMILY' });
    await submit(famClean, [cleanItem(0), cleanItem(6), cleanItem(12), cleanItem(18), cleanItem(24), cleanItem(30), cleanItem(36), cleanItem(42), cleanItem(48)], { tool: 'cleanup' });
    assert.deepEqual(famClean.holds.map((x) => x.bulk), [false], 'single tools are not bulk, as today');
  });

  it('still running: status says so and nothing is charged or given back yet', async () => {
    const h = harness();
    await submit(h, everythingItems(54));
    h.fake.state.status = 'in_progress';
    const s = await h.call({ step: 'status', box: 'mine' });
    assert.equal(s.state, 'submitted');
    assert.equal(h.gaveBack.length, 0);
    assert.equal(h.spend.length, 0);
  });

  it('ended: every answer checked; unchanged and refused given back; spend booked at half price', async () => {
    const h = harness({ balance: 500 });
    const { jobId } = await submit(h, everythingItems(54));
    // Clean up: the first recipe of each batch unchanged (9 back). Simplify: rec3 loses a number twice, rec4 errors.
    answerAll(h, { unchangedFirst: true, simplifyFail: (req) => {
      const p = payloadOf(req);
      if (p.title === 'Soup 3') return ok(JSON.stringify({ steps: st(['Boil the water and add the salt.', 'Stir it.', 'Serve hot.']) }), 'claude-sonnet-5-5');
      if (p.title === 'Soup 4') return { type: 'errored', error: { type: 'api_error' } };
      return null;
    } });
    h.tick(TIDY_BATCH.statusPollMs);
    let s = await h.call({ step: 'status', box: 'mine' });
    // Soup 3 is asked once more in a follow-up batch (as aiRequest's one retry).
    assert.equal(s.state, 'submitted');
    assert.equal(h.fake.state.creates.length, 2);
    assert.deepEqual(h.fake.state.creates[1].requests.map((r) => r.custom_id), ['s15']);
    assert.match(h.fake.state.creates[1].requests[0].params.messages[0].content, /left out these numbers/);
    h.tick(TIDY_BATCH.statusPollMs);
    s = await h.call({ step: 'status', box: 'mine' });
    assert.equal(s.state, 'ready');
    assert.equal(s.done, 66);
    assert.equal(s.tidied, 64, '9 + 3 + 52');
    assert.equal(s.notDone, 2);
    // Given back: 9 unchanged Clean up recipes, Soup 3 (refused twice) and Soup 4 (errored).
    assert.equal(s.givenBack, 11);
    assert.equal(s.charged, 117 - 11);
    assert.equal(h.balanceNow(), 500 - 117 + 11);
    // Spend: per kind, at half price, with what it saved.
    const sum = (kind, f) => h.spend.filter((x) => x.kind === kind).reduce((a, x) => a + (f(x) || 0), 0);
    const quota = require('../lib/quota');
    const one = quota.costMicros(usage, 'claude-haiku-5-5');
    assert.equal(sum('tidybatch', (x) => x.micros), 9 * Math.ceil(one / 2), 'half price, call by call');
    assert.equal(sum('tidybatch', (x) => x.savedMicros), 9 * one - 9 * Math.ceil(one / 2));
    assert.equal(sum('simplify', (x) => x.usages.length), 53 + 1, '53 answered in round 1 (one errored, not billed) + 1 retry');
    assert.equal(sum('organize', (x) => x.units), 54, 'units = recipes');
    // Results: the checked answers, with each request's recipes and fingerprints.
    const items = await allResults(h, jobId);
    assert.equal(items.length, 66);
    const soup3 = items.find((x) => x.recipes[0].id === 'rec3' && x.kind === 'simplify');
    assert.equal(soup3.status, 'refused');
    assert.equal(soup3.answer, null);
    const c0 = items.find((x) => x.id === 'c0');
    assert.deepEqual(c0.recipes.map((r) => r.fp), ['fp0', 'fp1', 'fp2', 'fp3', 'fp4', 'fp5']);
    assert.equal(JSON.parse(c0.answer).recipes[0].unchanged, true);
    // Payloads are deleted once checked.
    for (const [k, d] of h.db.docs) if (k.includes('/items/')) assert.equal(d.payload, undefined, k);
    // Done: deleted.
    assert.equal((await h.call({ step: 'done', box: 'mine', jobId })).ok, true);
    assert.equal([...h.db.docs.keys()].filter((k) => k.startsWith('tidyJobs/')).length, 0);
  });

  it('a settle cut short is finished on the next poll, never twice', async () => {
    const h = harness({ balance: 500 });
    await submit(h, everythingItems(54));
    h.fake.state.answer = (req) => ({ type: 'expired' });
    h.tick(TIDY_BATCH.statusPollMs);
    const s = await h.call({ step: 'status', box: 'mine' });
    assert.equal(s.state, 'ready');
    assert.equal(s.tidied, 0);
    assert.equal(s.givenBack, 117, 'every expired request given back');
    assert.equal(h.balanceNow(), 500);
    // Another poll finds nothing more to give back.
    const job = h.db.docs.get('tidyJobs/u1__mine');
    await h.lib.settle(h.db.doc('tidyJobs/u1__mine'), job, new Date());
    assert.equal(h.balanceNow(), 500);
  });

  it('cancel: the batch is canceled; what finished stays, the rest is given back', async () => {
    const h = harness({ balance: 500 });
    const { jobId } = await submit(h, everythingItems(54));
    h.fake.state.status = 'in_progress';
    const c = await h.call({ step: 'cancel', box: 'mine', jobId });
    assert.equal(c.state, 'canceling');
    assert.deepEqual(h.fake.state.cancels, ['msgbatch_1']);
    // Anthropic ends it: Clean up had finished, the rest was canceled.
    h.fake.state.status = 'ended';
    answerAll(h);
    const base = h.fake.state.answer;
    h.fake.state.answer = (req) => (req.custom_id[0] === 'c' ? base(req) : { type: 'canceled' });
    h.tick(TIDY_BATCH.statusPollMs);
    const s = await h.call({ step: 'status', box: 'mine' });
    assert.equal(s.state, 'ready');
    assert.equal(s.canceled, true);
    assert.equal(s.tidied, 9);
    assert.equal(s.givenBack, 9 + 54, 'organize + simplify given back');
    assert.equal(h.balanceNow(), 500 - 54);
  });

  it('cancel while building: nothing was held, the job is gone', async () => {
    const h = harness();
    const b = await h.call({ step: 'begin', box: 'mine', tool: 'organize' });
    const c = await h.call({ step: 'cancel', box: 'mine', jobId: b.jobId });
    assert.equal(c.state, 'none');
    assert.equal(h.holds.length, 0);
  });

  it('two starts at once: held and sent once, and nothing can be added once a start is under way', async () => {
    const h = harness({ balance: 500 });
    const b = await h.call({ step: 'begin', box: 'mine', tool: 'everything', meta: { level: 'simplify' } });
    const items = everythingItems(54);
    for (let i = 0; i < items.length; i += TIDY_BATCH.maxPerAdd) {
      await h.call({ step: 'add', box: 'mine', jobId: b.jobId, items: items.slice(i, i + TIDY_BATCH.maxPerAdd) });
    }
    let created = 0;
    const batches = h.fake.client.messages.batches;
    const create = batches.create;
    h.fake.client.messages.batches.create = async (...a) => { created += 1; return create.apply(batches, a); };
    const [one, two, late] = await Promise.all([
      h.call({ step: 'start', box: 'mine', jobId: b.jobId }),
      h.call({ step: 'start', box: 'mine', jobId: b.jobId }),
      h.call({ step: 'add', box: 'mine', jobId: b.jobId, items: [cleanItem(60, 6)] }),
    ]);
    assert.equal(one.ok, true, JSON.stringify(one));
    assert.equal(two.ok, true, JSON.stringify(two));
    assert.equal(late.ok, false, 'a request added after start began was never going to be sent');
    assert.ok(created <= 1, 'one batch');
    const charged = 500 - h.balanceNow();
    const sent = [one, two].find((x) => x.state === 'submitted');
    assert.ok(sent, 'one of the two starts sent it');
    assert.equal(sent.charged, charged, 'what the job says it holds is all that was taken');
    assert.equal(sent.requests, items.length);
  });

  it('a batch that cannot be sent gives everything back', async () => {
    const h = harness({ balance: 500 });
    h.fake.client.messages.batches.create = async () => { throw Object.assign(new Error('x'), { status: 529 }); };
    const { start } = await submit(h, everythingItems(54));
    assert.equal(start.reason, 'unavailable');
    assert.equal(h.balanceNow(), 500);
    assert.equal((await h.call({ step: 'status', box: 'mine' })).state, 'none');
  });

  it('a refused hold gives back the kinds already held', async () => {
    const h = harness({ balance: 500, refuseAt: 3 });
    const { start } = await submit(h, everythingItems(54));
    assert.equal(start.ok, false);
    assert.equal(start.reason, 'balance');
    assert.equal(h.balanceNow(), 500, 'Clean up and Organize, already held, were given back');
    assert.equal(h.fake.state.creates.length, 0);
  });

  it('results expire after 7 days: never collected = given back in full; collected = kept', async () => {
    const h = harness({ balance: 500 });
    await submit(h, everythingItems(54));
    answerAll(h);
    h.tick(TIDY_BATCH.statusPollMs);
    assert.equal((await h.call({ step: 'status', box: 'mine' })).state, 'ready');
    const charged = 500 - h.balanceNow();
    assert.ok(charged > 0);
    h.tick(TIDY_BATCH.resultDays * tj.DAY_MS + 1000);
    await h.lib.poll();
    const s = await h.call({ step: 'status', box: 'mine' });
    assert.equal(s.state, 'expired');
    assert.equal(s.refundedAll, true);
    assert.equal(h.balanceNow(), 500, 'nothing reached the person, so nothing is charged');
    assert.equal([...h.db.docs.keys()].filter((k) => k.includes('/items/')).length, 0, 'answers deleted');

    const k = harness({ balance: 500 });
    const { jobId } = await submit(k, everythingItems(54));
    answerAll(k);
    k.tick(TIDY_BATCH.statusPollMs);
    await k.call({ step: 'status', box: 'mine' });
    await allResults(k, jobId);
    const kept = k.balanceNow();
    k.tick(TIDY_BATCH.resultDays * tj.DAY_MS + 1000);
    await k.lib.poll();
    assert.equal(k.balanceNow(), kept);
    assert.equal((await k.call({ step: 'status', box: 'mine' })).refundedAll, false);
  });

  it('an unfinished build is deleted by the poller', async () => {
    const h = harness();
    await h.call({ step: 'begin', box: 'mine', tool: 'cleanup' });
    h.tick(TIDY_BATCH.buildingMinutes * 60 * 1000 + 1);
    await h.lib.poll();
    assert.equal(h.db.docs.has('tidyJobs/u1__mine'), false);
  });

  it('wrong jobId or box: gone / refused', async () => {
    const h = harness();
    await h.call({ step: 'begin', box: 'mine', tool: 'cleanup' });
    assert.equal((await h.call({ step: 'add', box: 'mine', jobId: 'nope', items: [cleanItem(0)] })).reason, 'gone');
    await assert.rejects(h.call({ step: 'status', box: '../x' }));
    await assert.rejects(h.call({ step: 'begin', box: 'mine', tool: 'adapt' }));
    assert.equal((await h.call({ step: 'add', box: 'mine', jobId: (await h.call({ step: 'begin', box: 'mine', tool: 'cleanup' })).jobId, items: [{ kind: 'scan', payload: '{}', recipes: ids(0, 1) }] })).reason, 'bad');
  });

  it('advanced features off for this person (family owner) or paused: nothing starts', async () => {
    const h = harness({ offFor: true });
    assert.equal((await h.call({ step: 'begin', box: 'mine', tool: 'cleanup' })).reason, 'familyOff');
  });

  it('stub batches (emulator / no real API) answer with the stub, as aiRequest does there', async () => {
    const h = harness({ real: false });
    const { jobId } = await submit(h, everythingItems(54));
    assert.equal(h.fake.state.creates.length, 0, 'never the API');
    const s = await h.call({ step: 'status', box: 'mine' });
    assert.equal(s.state, 'ready');
    const items = await allResults(h, jobId);
    assert.ok(items.every((x) => JSON.parse(x.answer).stub === true));
    assert.equal(h.spend.length, 0);
  });
});
