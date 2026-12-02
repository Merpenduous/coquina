// Tidy in the background (functions/tidyBatch.js, lib/tidyJobs.js), over the real callable wire protocol against the
// emulators:  firebase emulators:exec --only firestore,functions,auth,storage --project demo-coquina "npm test"
// The emulator never calls Anthropic: a job's batch is a stand-in whose answers each Simplify payload's "emulatorTest"
// picks (lib/tidyJobs.js emulatorResult), so holds, refunds, the follow-up batch, results, cancel and done are checked
// end to end with the real ledger (takeUses / giveBackHeld).
'use strict';

const { describe, it, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { initializeTestEnvironment, assertFails } = require('@firebase/rules-unit-testing');
const { doc, setDoc, getDoc, setLogLevel } = require('firebase/firestore');

setLogLevel('silent');
const { PROJECT_ID, RULES, firestoreEmulator, callCallable, functionsReachable, authEmulator, createAuthUser } = require('./helpers');
const { TIDY_BATCH } = require('../functions/config');

const skip = firestoreEmulator() ? false : 'Firestore/Functions emulators not running (use firebase emulators:exec)';

let n = 0;
const stamp = () => `${Date.now().toString(36)}${n++}`;
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const recipe = (i) => ({ title: `Soup ${i}`, ingredients: [`${i} cups water`, '1 tsp salt'],
  steps: ['Boil the water.', 'Add the salt.', 'Stir it for 5 minutes.', 'Serve hot.'] });
const ids = (from, k) => Array.from({ length: k }, (_, j) => ({ id: `rec${from + j}`, fp: `fp${from + j}` }));
const clean = (from, k = 6) => ({ kind: 'tidybatch', recipes: ids(from, k),
  payload: JSON.stringify({ recipes: Array.from({ length: k }, (_, j) => ({ id: `r${j}`, ...recipe(from + j) })) }) });
const organize = (from, k = 20) => ({ kind: 'organize', recipes: ids(from, k),
  payload: JSON.stringify({ courses: ['Main'], recipes: Array.from({ length: k }, (_, j) => ({ id: `${j + 1}`, title: `Soup ${from + j}`, tags: [] })) }) });
const simplify = (i, test = 'echo', extra = {}) => ({ kind: 'simplify', recipes: [{ id: `rec${i}`, fp: `fp${i}` }],
  payload: JSON.stringify({ ...recipe(i), emulatorTest: test, ...extra }) });

/** 54 recipes: 9 Clean up batches (54 actions), 3 Organize groups (9), 54 Simplify (54) = 117 actions. Simplify:
 *  rec0 errors (given back), rec1 is refused once and asked again (charged), rec2 is a "pass" 2 that changes nothing
 *  (free). */
function everything(k = 54) {
  const out = [];
  for (let i = 0; i < k; i += 6) out.push(clean(i, Math.min(6, k - i)));
  for (let i = 0; i < k; i += 20) out.push(organize(i, Math.min(20, k - i)));
  for (let i = 0; i < k; i++) {
    out.push(i === 0 ? simplify(i, 'errored') : i === 1 ? simplify(i, 'badcount') : i === 2 ? simplify(i, 'unchanged', { pass: 2 }) : simplify(i));
  }
  return out;
}

describe('tidyBatch (Tidy in the background)', { skip }, () => {
  let env;

  before(async () => {
    const [host, port] = firestoreEmulator().split(':');
    env = await initializeTestEnvironment({ projectId: PROJECT_ID, firestore: { rules: RULES, host, port: Number(port) } });
    assert.ok(await functionsReachable(), 'functions emulator should answer on 5001');
  });

  after(async () => { if (env) await env.cleanup(); });

  const seed = (fn) => env.withSecurityRulesDisabled((ctx) => fn(ctx.firestore()));
  const read = async (path) => {
    let data = null;
    await seed(async (f) => { const s = await getDoc(doc(f, path)); data = s.exists() ? s.data() : null; });
    return data;
  };
  /** A pack buyer with [balance] actions (and no starter: unverified email, so none is granted). */
  const buyer = async (balance) => {
    const u = { uid: `tb${stamp()}`, email: `tb${stamp()}@example.com`, emailVerified: false };
    await seed((f) => setDoc(doc(f, `users/${u.uid}/entitlements/actions`), { balance, bought: balance, used: 0 }));
    return u;
  };
  /** tidyBatch; another suite's config/ai {off: true} can stay cached for a minute per instance, so wait it out. */
  const call = async (u, data) => {
    for (let i = 0; i < 15; i++) {
      const r = await callCallable('tidyBatch', data, u);
      const res = r.body.result;
      if (!(res && res.reason === 'paused')) return r.body.error ? { error: r.body.error } : res;
      await sleep(5000);
    }
    throw new Error('tidyBatch stayed paused');
  };
  const submit = async (u, items, box = 'mine', tool = 'everything') => {
    const b = await call(u, { step: 'begin', box, tool, meta: { level: 'simplify' } });
    assert.equal(b.ok, true, JSON.stringify(b));
    for (let i = 0; i < items.length; i += TIDY_BATCH.maxPerAdd) {
      const a = await call(u, { step: 'add', box, jobId: b.jobId, items: items.slice(i, i + TIDY_BATCH.maxPerAdd) });
      assert.equal(a.ok, true, JSON.stringify(a));
    }
    return { jobId: b.jobId, start: await call(u, { step: 'start', box, jobId: b.jobId }) };
  };
  const balance = async (u) => (await read(`users/${u.uid}/entitlements/actions`)).balance;

  it('fewer than 50 recipes: refused by the server, nothing held', async () => {
    const u = await buyer(500);
    const { start } = await submit(u, everything(49));
    assert.equal(start.ok, false);
    assert.equal(start.reason, 'tooFew');
    assert.equal(start.minRecipes, 50);
    assert.equal(await balance(u), 500);
    assert.equal((await call(u, { step: 'status', box: 'mine' })).state, 'none');
  });

  it('not enough actions: today\'s balance message, nothing held', async () => {
    const u = await buyer(30);
    const { start } = await submit(u, everything(54));
    assert.equal(start.reason, 'balance');
    assert.equal(start.message, 'This needs 117 actions and you have 30. Get a pack in Settings > Advanced features.');
    assert.equal(await balance(u), 30);
  });

  it('holds the full price, collects, gives back what did not finish or changed nothing, then done deletes it', async () => {
    const u = await buyer(500);
    const { jobId, start } = await submit(u, everything(54));
    assert.equal(start.ok, true, JSON.stringify(start));
    assert.equal(start.state, 'submitted');
    assert.equal(start.recipes, 54);
    assert.equal(start.charged, 117);
    assert.equal(start.unit, 'actions');
    assert.equal(await balance(u), 500 - 117);
    // The job is server-only: its owner cannot read it directly.
    await env.authenticatedContext(u.uid).firestore();
    await assertFails(getDoc(doc(env.authenticatedContext(u.uid).firestore(), `tidyJobs/${u.uid}__mine`)));
    // First status: round 1 judged, rec1 asked again; second: ready.
    let s = await call(u, { step: 'status', box: 'mine' });
    for (let i = 0; i < 5 && s.state !== 'ready'; i++) s = await call(u, { step: 'status', box: 'mine' });
    assert.equal(s.state, 'ready', JSON.stringify(s));
    assert.equal(s.done, 66);
    assert.equal(s.tidied, 65);
    assert.equal(s.notDone, 1);
    assert.equal(s.givenBack, 2, 'rec0 errored, rec2 changed nothing');
    assert.equal(s.charged, 115);
    assert.equal(await balance(u), 500 - 115);
    // Results, a page at a time: every request with its recipes and fingerprints.
    const items = [];
    let after;
    for (;;) {
      const r = await call(u, { step: 'results', box: 'mine', jobId, after });
      assert.equal(r.ok, true, JSON.stringify(r));
      items.push(...r.items);
      if (!r.next) break;
      after = r.next;
    }
    assert.equal(items.length, 66);
    const s1 = items.find((x) => x.kind === 'simplify' && x.recipes[0].id === 'rec1');
    assert.equal(s1.status, 'ok');
    assert.equal(JSON.parse(s1.answer).kind, 'simplify');
    assert.equal(items.find((x) => x.kind === 'simplify' && x.recipes[0].id === 'rec0').answer, null);
    assert.equal(JSON.parse(items.find((x) => x.kind === 'tidybatch').answer).stub, true, 'Clean up answers the stub, as aiRequest does here');
    // A second job for this box waits until this one is done.
    assert.equal((await call(u, { step: 'begin', box: 'mine', tool: 'cleanup' })).reason, 'busy');
    assert.equal((await call(u, { step: 'done', box: 'mine', jobId })).ok, true);
    assert.equal(await read(`tidyJobs/${u.uid}__mine`), null);
    assert.equal(await read(`tidyJobs/${u.uid}__mine/items/c0`), null);
    assert.equal((await call(u, { step: 'status', box: 'mine' })).state, 'none');
  });

  it('cancel: what had not finished is given back', async () => {
    const u = await buyer(500);
    const { jobId } = await submit(u, everything(54), 'family_f1');
    const c = await call(u, { step: 'cancel', box: 'family_f1', jobId });
    assert.equal(c.ok, true, JSON.stringify(c));
    assert.equal(c.state, 'ready');
    assert.equal(c.canceled, true);
    assert.equal(c.givenBack, 117);
    assert.equal(await balance(u), 500);
    assert.equal((await call(u, { step: 'done', box: 'family_f1', jobId })).ok, true);
  });

  it('cancel while building: nothing to give back, the job goes', async () => {
    const u = await buyer(500);
    const b = await call(u, { step: 'begin', box: 'mine', tool: 'organize' });
    await call(u, { step: 'add', box: 'mine', jobId: b.jobId, items: [organize(0)] });
    assert.equal((await call(u, { step: 'cancel', box: 'mine', jobId: b.jobId })).state, 'none');
    assert.equal(await read(`tidyJobs/${u.uid}__mine`), null);
  });

  it('bad requests are refused before anything is held', async () => {
    const u = await buyer(500);
    const b = await call(u, { step: 'begin', box: 'mine', tool: 'cleanup' });
    assert.equal((await call(u, { step: 'add', box: 'mine', jobId: b.jobId, items: [{ kind: 'adapt', payload: '{}', recipes: ids(0, 1) }] })).reason, 'bad');
    assert.equal((await call(u, { step: 'add', box: 'mine', jobId: 'nope', items: [clean(0)] })).reason, 'gone');
    assert.equal((await call(u, { step: 'begin', box: 'no/slash', tool: 'cleanup' })).error.status, 'INVALID_ARGUMENT');
    assert.equal((await call(null, { step: 'status', box: 'mine' })).error.status, 'UNAUTHENTICATED');
  });

  it('deleting the account deletes the person\'s jobs', { skip: authEmulator() ? false : 'Auth emulator not running' }, async () => {
    const me = await createAuthUser(`tb-del-${stamp()}@example.com`);
    await seed((f) => setDoc(doc(f, `users/${me.uid}/entitlements/actions`), { balance: 500, bought: 500, used: 0 }));
    const { start } = await submit(me, everything(54));
    assert.equal(start.ok, true, JSON.stringify(start));
    const r = await callCallable('deleteAccount', null, me);
    assert.equal(r.body.result.ok, true, JSON.stringify(r.body));
    assert.equal(r.body.result.deleted.tidyJobs, 1);
    assert.equal(await read(`tidyJobs/${me.uid}__mine`), null);
    assert.equal(await read(`tidyJobs/${me.uid}__mine/items/s20`), null);
  });
});
