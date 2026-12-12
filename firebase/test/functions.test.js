// Cloud Functions tests against the Functions + Firestore emulators (skip without them):
//   firebase emulators:exec --only firestore,functions,auth --project demo-coquina "npm test"
// Calls go over the real callable wire protocol with an unsigned id token, exactly like the app.
//
// Phase 8 (app 1.0.13, Todd 2026-11-26: "No free actions"): nobody gets free advanced feature actions. Pack buyers
// spend from users/{uid}/entitlements/actions; the family allowlist keeps the monthly counters (Plus limits).
'use strict';

const { describe, it, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { initializeTestEnvironment } = require('@firebase/rules-unit-testing');
const { doc, setDoc, getDoc, deleteDoc, setLogLevel } = require('firebase/firestore');

// assertFails makes the SDK log every expected PERMISSION_DENIED; keep the output readable.
setLogLevel('silent');
const { PROJECT_ID, RULES, firestoreEmulator, callCallable, functionsReachable, authEmulator, createAuthUser } =
  require('./helpers');
const { AI_LIMITS, PAID_LIMITS } = require('../functions/config');
const quota = require('../functions/lib/quota');
const ledger = require('../functions/lib/ledger');
const counters = require('../functions/lib/shardedCounter');

const skip = firestoreEmulator() ? false : 'Firestore/Functions emulators not running (use firebase emulators:exec)';

let n = 0;
/** Fresh uid per test so counters never collide. */
const newUser = (extra = {}) => ({ uid: `u${Date.now().toString(36)}${n++}`, ...extra });

/** The webhook's test secret: functions/.secret.local (emulator only; never deployed, never the real value). */
const WEBHOOK_AUTH = 'test-webhook-secret-emulator-only';

async function postWebhook(event, auth = WEBHOOK_AUTH) {
  const host = process.env.FUNCTIONS_EMULATOR_HOST || '127.0.0.1:5001';
  const headers = { 'Content-Type': 'application/json' };
  if (auth != null) headers.Authorization = auth;
  const res = await fetch(`http://${host}/${PROJECT_ID}/us-central1/revenueCatWebhook`, {
    method: 'POST', headers, body: JSON.stringify({ api_version: '1.0', event }),
  });
  let body = null;
  try { body = await res.json(); } catch { body = null; }
  return { status: res.status, body };
}

describe('callables aiRequest / getQuota', { skip }, () => {
  let env;
  const month = () => quota.monthKey(new Date());

  before(async () => {
    const [host, port] = firestoreEmulator().split(':');
    env = await initializeTestEnvironment({ projectId: PROJECT_ID, firestore: { rules: RULES, host, port: Number(port) } });
    assert.ok(await functionsReachable(), 'functions emulator should answer on 5001');
    await env.clearFirestore();
  });

  after(async () => { if (env) await env.cleanup(); });

  const seed = (fn) => env.withSecurityRulesDisabled((ctx) => fn(ctx.firestore()));
  const read = async (path) => {
    let data = null;
    await seed(async (f) => { const s = await getDoc(doc(f, path)); data = s.exists() ? s.data() : null; });
    return data;
  };
  // An app-wide counter (db review DM-4): the doc and its shards summed, as the server reads it (null: none at all).
  const total = async (path) => {
    const parts = await Promise.all([path, ...Array.from({ length: counters.SHARDS }, (_, k) => `${path}/shards/${k}`)].map(read));
    return parts.some(Boolean) ? counters.sum(parts) : null;
  };
  // Sets an app-wide counter to exactly [data] (null: none): the doc, and no shards.
  const setCounter = (path, data) => seed(async (f) => {
    for (let k = 0; k < counters.SHARDS; k++) await deleteDoc(doc(f, `${path}/shards/${k}`));
    await (data ? setDoc(doc(f, path), data) : deleteDoc(doc(f, path)));
  });
  const giveActions = (u, balance) => seed((f) => setDoc(doc(f, `users/${u.uid}/entitlements/actions`), { balance }));

  it('requires sign-in', async () => {
    const r = await callCallable('aiRequest', { kind: 'simplify', payload: '{}' }, null);
    assert.equal(r.body.error?.status, 'UNAUTHENTICATED');
    const q = await callCallable('getQuota', null, null);
    assert.equal(q.body.error?.status, 'UNAUTHENTICATED');
  });

  it('rejects unknown kinds and oversized payloads', async () => {
    const u = newUser();
    assert.equal((await callCallable('aiRequest', { kind: 'poem', payload: '{}' }, u)).body.error?.status, 'INVALID_ARGUMENT');
    // 2026-12-01 (audit item 14): the removed kinds are unknown now too
    assert.equal((await callCallable('aiRequest', { kind: 'ask', payload: '{}' }, u)).body.error?.status, 'INVALID_ARGUMENT');
    const big = 'x'.repeat(AI_LIMITS.maxPayloadChars + 1);
    assert.equal((await callCallable('aiRequest', { kind: 'tidy', payload: big }, u)).body.error?.status, 'INVALID_ARGUMENT');
  });

  it('a new account has no actions: every advanced feature is refused with the buy-a-pack reason, nothing counted', async () => {
    const u = newUser();
    const globalBefore = (await total(`usage/${quota.globalUsageId()}`))?.count ?? 0;
    // Todd's change (1.0.22): adapt asks for the disclaimer record before anything else (adaptConsent.test.js).
    for (const kind of ['simplify', 'tidy', 'organize', 'scan', 'learnformat']) {
      const r = (await callCallable('aiRequest', { kind, payload: '{}' }, u)).body.result;
      assert.equal(r.ok, false, kind);
      assert.equal(r.reason, 'balance', kind);
      assert.equal(r.balance, 0, kind);
      assert.equal(r.message, ledger.balanceMessage(0, 1), kind);
    }
    assert.equal(await read(`users/${u.uid}/entitlements/actions`), null, 'no ledger made for a refusal');
    assert.equal(await read(`usage/${u.uid}_${month()}`), null, 'no monthly counter either');
    assert.equal((await total(`usage/${quota.globalUsageId()}`))?.count ?? 0, globalBefore);
    const q = (await callCallable('getQuota', null, u)).body.result;
    assert.deepEqual({ ledger: q.ledger, balance: q.balance, plus: q.plus, used: q.used, limit: q.limit, remaining: q.remaining },
      { ledger: true, balance: 0, plus: false, used: 0, limit: 0, remaining: 0 });
  });

  it('a pack buyer spends one action a help; organize 3 per 20 recipes; scan 2', async () => {
    const u = newUser();
    await giveActions(u, 20);
    const globalBefore = (await total(`usage/${quota.globalUsageId()}`))?.count ?? 0;
    const r1 = (await callCallable('aiRequest', { kind: 'simplify', payload: '{"title":"Soup"}' }, u)).body.result;
    assert.equal(r1.ok, true);
    assert.equal(JSON.parse(r1.text).stub, true);
    assert.deepEqual({ remaining: r1.remaining, balance: r1.balance }, { remaining: 19, balance: 19 });
    const recipes = Array.from({ length: 21 }, (_, i) => ({ id: `r${i}`, title: `R${i}`, ingredients: [] }));
    const r2 = (await callCallable('aiRequest', { kind: 'organize', payload: JSON.stringify({ courses: [], recipes }) }, u))
      .body.result;
    assert.equal(r2.balance, 19 - 6, '21 recipes = two batches of 20 = 6 actions');
    const r3 = (await callCallable('aiRequest', { kind: 'scan', payload: '{}' }, u)).body.result;
    assert.equal(r3.balance, 11);
    const acts = await read(`users/${u.uid}/entitlements/actions`);
    assert.deepEqual({ balance: acts.balance, used: acts.used }, { balance: 11, used: 9 });
    assert.equal((await total(`usage/${quota.globalUsageId()}`)).count, globalBefore + 9);
    const q = (await callCallable('getQuota', null, u)).body.result;
    assert.deepEqual({ balance: q.balance, remaining: q.remaining, plus: q.plus }, { balance: 11, remaining: 11, plus: false });
  });

  // Todd's change (1.0.38): batch Clean up costs one action per recipe sent (the stand-in changes nothing it can
  // report per recipe, so nothing is given back here; lib/aiGuards + index.js batchRefund handle real answers).
  it('tidybatch costs one action per recipe; not enough actions for the batch is refused whole', async () => {
    const u = newUser();
    await giveActions(u, 4);
    const r = (n) => JSON.stringify({ recipes: Array.from({ length: n }, (_, i) => ({ id: `r${i}`, title: 'T',
      ingredients: ['1 egg'], steps: ['Cook.'] })) });
    const a = (await callCallable('aiRequest', { kind: 'tidybatch', payload: r(3) }, u)).body.result;
    assert.equal(a.ok, true);
    assert.equal(JSON.parse(a.text).stub, true);
    assert.equal(a.balance, 1);
    const b = (await callCallable('aiRequest', { kind: 'tidybatch', payload: r(2) }, u)).body.result;
    assert.deepEqual({ ok: b.ok, reason: b.reason, balance: b.balance }, { ok: false, reason: 'balance', balance: 1 });
  });

  // Security review (1.0.38): the first person to share an import format keeps it; another account's save with the
  // same file signature does not overwrite it.
  it('saveImportFormat: another account cannot overwrite a shared format', async () => {
    const mapping = (title) => ({ formatName: 'Card file', container: 'json', extensions: ['crd'],
      mustContain: ['"cards"'], recordsPath: 'cards', fields: { title, ingredients: 'items' } });
    const a = newUser();
    const b = newUser();
    const first = (await callCallable('saveImportFormat', { mapping: mapping('name') }, a)).body.result;
    assert.equal(first.ok, true);
    const second = (await callCallable('saveImportFormat', { mapping: mapping('bogus') }, b)).body.result;
    assert.equal(second.id, first.id);
    const stored = await read(`importFormats/${first.id}`);
    assert.deepEqual({ title: stored.fields.title, by: stored.createdBy }, { title: 'name', by: a.uid });
    // its creator may still improve it
    await callCallable('saveImportFormat', { mapping: mapping('title') }, a);
    assert.equal((await read(`importFormats/${first.id}`)).fields.title, 'title');
  });

  // Todd's change (1.0.21): "Adapt to my preferences" is a server kind; the stand-in answers it. AI economics review
  // (Todd 2026-12-02): it runs on Opus until its side-by-side passes, and costs 2 actions there.
  it('adapt costs two actions on Opus and the stand-in model answers it (stub, nothing to save)', async () => {
    const u = newUser();
    await giveActions(u, 3);
    // Todd's change (1.0.22): the disclaimer record comes first.
    const { ADAPT_DISCLAIMER } = require('../functions/config');
    await seed((f) => setDoc(doc(f, `users/${u.uid}/consents/${ADAPT_DISCLAIMER.docId}`), { disclaimerVersion: 1 }));
    const payload = JSON.stringify({ title: 'Beef Chili', ingredients: ['1 lb ground beef'], steps: ['Brown the beef.'],
      preferences: ['Use chicken instead of beef'] });
    const r = (await callCallable('aiRequest', { kind: 'adapt', payload }, u)).body.result;
    assert.equal(r.ok, true);
    const body = JSON.parse(r.text);
    assert.deepEqual(body, { stub: true, kind: 'adapt', title: '', ingredients: [], steps: [], changes: [] });
    assert.equal(r.balance, 1);
    assert.equal((await read(`users/${u.uid}/entitlements/actions`)).used, 2);
  });

  // AI economics review (Todd 2026-12-02): getQuota tells the app and the website what each feature costs right now.
  it('getQuota carries costs: Adapt 2 on Opus, learnformat free, the rest as before (buyer, family and new account)', async () => {
    // Todd 2026-12-02: and Organize / File these for me, per request of up to 20 recipes (3 actions).
    const want = { simplify: 1, standardize: 1, compare: 1, tidy: 1, adapt: 2, scan: 2, learnformat: 0, organize: 3, filecollections: 3,
      scan3: 3 };
    const buyer = newUser();
    await giveActions(buyer, 4);
    const fam = newUser();
    await seed((f) => setDoc(doc(f, 'config/familyAllowlist'), { emails: [], uids: [fam.uid] }));
    for (const u of [newUser(), buyer, fam]) {
      const q = (await callCallable('getQuota', null, u)).body.result;
      assert.deepEqual(q.costs, want);
    }
    assert.equal((await callCallable('getQuota', { bulk: 'everything' }, fam)).body.result.costs.adapt, 2);
  });

  // AI economics review (Todd 2026-12-02): learning an import layout is free to a pack buyer (or family), and capped.
  it('learnformat is free for someone who bought a pack, refused for someone who never did, and capped per day', async () => {
    const buyer = newUser();
    await seed((f) => setDoc(doc(f, `users/${buyer.uid}/entitlements/actions`), { balance: 0, bought: 75 }));
    const r = (await callCallable('aiRequest', { kind: 'learnformat', payload: '{}' }, buyer)).body.result;
    assert.deepEqual({ ok: r.ok, counted: r.counted, balance: r.balance }, { ok: true, counted: false, balance: 0 },
      'free, even with no actions left');
    assert.equal((await read(`users/${buyer.uid}/entitlements/actions`)).balance, 0);
    for (let i = 1; i < AI_LIMITS.learnFormatPerDay; i++) {
      assert.equal((await callCallable('aiRequest', { kind: 'learnformat', payload: '{}' }, buyer)).body.result.ok, true);
    }
    const capped = (await callCallable('aiRequest', { kind: 'learnformat', payload: '{}' }, buyer)).body.result;
    assert.deepEqual({ ok: capped.ok, reason: capped.reason, counted: capped.counted }, { ok: false, reason: 'daily', counted: false });
    assert.match(capped.message, /enough file layouts for today/);
    const dayDoc = await read(`usage/formats_${buyer.uid}_${quota.dayKey(new Date())}`);
    assert.equal(dayDoc.learnCount, AI_LIMITS.learnFormatPerDay);
    // actions that were never bought (a gift) do not unlock it; the day's ask is given back when refused
    const gifted = newUser();
    await giveActions(gifted, 5);
    const g = (await callCallable('aiRequest', { kind: 'learnformat', payload: '{}' }, gifted)).body.result;
    assert.deepEqual({ ok: g.ok, reason: g.reason, balance: g.balance }, { ok: false, reason: 'balance', balance: 5 });
    assert.match(g.message, /comes with any pack/);
    assert.equal((await read(`usage/formats_${gifted.uid}_${quota.dayKey(new Date())}`)).learnCount, 0);
    assert.equal((await read(`users/${gifted.uid}/entitlements/actions`)).balance, 5);
  });

  // Packs-only economics (Todd 2026-12-02): at most AI_LIMITS.learnFormatGlobalPerDay learned layouts a day app-wide.
  it('learnformat: the app-wide day cap refuses everyone once reached, and nothing is taken', async () => {
    const dayPath = `usage/_learnformat_${quota.dayKey(new Date())}`;
    const saved = await read(dayPath);
    try {
      await seed((f) => setDoc(doc(f, dayPath), { count: AI_LIMITS.learnFormatGlobalPerDay }));
      const buyer = newUser();
      await seed((f) => setDoc(doc(f, `users/${buyer.uid}/entitlements/actions`), { balance: 3, bought: 75 }));
      const r = (await callCallable('aiRequest', { kind: 'learnformat', payload: '{}' }, buyer)).body.result;
      assert.deepEqual({ ok: r.ok, reason: r.reason, counted: r.counted }, { ok: false, reason: 'daily', counted: false });
      assert.match(r.message, /resting until tomorrow/);
      assert.equal((await read(dayPath)).count, AI_LIMITS.learnFormatGlobalPerDay);
      assert.equal(await read(`usage/formats_${buyer.uid}_${quota.dayKey(new Date())}`), null, 'not counted against the person');
      await seed((f) => setDoc(doc(f, dayPath), { count: AI_LIMITS.learnFormatGlobalPerDay - 1 }));
      assert.equal((await callCallable('aiRequest', { kind: 'learnformat', payload: '{}' }, buyer)).body.result.ok, true);
      assert.equal((await read(dayPath)).count, AI_LIMITS.learnFormatGlobalPerDay);
    } finally {
      await seed((f) => (saved ? setDoc(doc(f, dayPath), saved) : deleteDoc(doc(f, dayPath))));
    }
  });

  // Packs-only economics (Todd 2026-12-02): Snap on Opus by photo count. An older app that says "2 uses" is charged what
  // the server prices; with too few actions it gets the server's "This needs 3 actions" refusal, nothing taken.
  it('scan on Opus: up to 2 photos 2 actions, 3 photos 3; not enough = refused with the real price', async () => {
    const photos = (k) => JSON.stringify({ mode: 'handwritten', text: '', images: Array.from({ length: k }, () => ({ mediaType: 'image/jpeg', data: 'A'.repeat(200) })) });
    const u = newUser();
    await giveActions(u, 7);
    assert.equal((await callCallable('aiRequest', { kind: 'scan', payload: photos(2) }, u)).body.result.balance, 5);
    assert.equal((await callCallable('aiRequest', { kind: 'scan', payload: photos(3) }, u)).body.result.balance, 2);
    const r = (await callCallable('aiRequest', { kind: 'scan', payload: photos(3) }, u)).body.result;
    assert.deepEqual({ ok: r.ok, reason: r.reason, balance: r.balance, cost: r.cost }, { ok: false, reason: 'balance', balance: 2, cost: 3 });
    assert.equal(r.message, 'This needs 3 actions and you have 2. Get a pack in Settings > Advanced features.');
    assert.equal((await callCallable('aiRequest', { kind: 'scan', payload: photos(1) }, u)).body.result.balance, 0);
  });

  it('not enough actions for the whole request: refused, balance unchanged', async () => {
    const u = newUser();
    await giveActions(u, 2);
    const recipes = Array.from({ length: 5 }, (_, i) => ({ id: `r${i}`, title: `R${i}`, ingredients: [] }));
    const r = (await callCallable('aiRequest', { kind: 'organize', payload: JSON.stringify({ recipes }) }, u)).body.result;
    assert.equal(r.ok, false);
    assert.equal(r.reason, 'balance');
    assert.equal(r.cost, 3);
    assert.equal(r.message, ledger.balanceMessage(2, 3));
    assert.equal((await read(`users/${u.uid}/entitlements/actions`)).balance, 2);
  });

  it('family allowlist (verified email) = Plus on the monthly counters, no actions needed', async () => {
    const u = newUser({ email: `fam${n}@example.com` });
    await seed((f) => setDoc(doc(f, 'config/familyAllowlist'), { emails: [u.email.toUpperCase()], uids: [] }));
    await seed((f) => setDoc(doc(f, `usage/${u.uid}_${month()}`), { count: 15 }));
    const q = (await callCallable('getQuota', null, u)).body.result;
    assert.equal(q.plus, true);
    assert.equal(q.source, 'family');
    // Todd's change (2026-11-30): no monthly cap for family, so the app is told the app-wide room left this month.
    const g0 = (await total(`usage/${quota.globalUsageId()}`)) || {};
    // ...and since 2026-12-01 (no app-wide count), the uses the spend ceiling still allows.
    // ...and since the per-account cap (2026-12-01), never more than one account's month allows.
    const room0 = Math.min(quota.usesLeftBySpend(g0.spentMicros, ledger.caps(g0).spendMicros), quota.accountUsesLeft(0));
    assert.equal(q.used, 15);
    assert.equal(q.limit, 15 + room0);
    assert.equal(q.remaining, room0);
    assert.equal(q.ledger, true);
    const r = (await callCallable('aiRequest', { kind: 'compare', payload: '{}' }, u)).body.result;
    assert.equal(r.ok, true);
    assert.equal(r.remaining, room0 - 1, 'one use off the estimate');
    assert.equal(await read(`users/${u.uid}/entitlements/actions`), null, 'family never touches a ledger');
    // same email but unverified: not family, so no actions = refused
    const unverified = newUser({ email: u.email, emailVerified: false });
    assert.equal((await callCallable('getQuota', null, unverified)).body.result.plus, false);
    assert.equal((await callCallable('aiRequest', { kind: 'compare', payload: '{}' }, unverified)).body.result.reason, 'balance');
  });

  // Todd's change (2026-12-01): "Lift limits on daily and monthly advanced features".
  it('family: no monthly cap and no daily cap (1,000 this month, 500 today still goes; still counted)', async () => {
    const u = newUser();
    await seed((f) => setDoc(doc(f, 'config/familyAllowlist'), { emails: [], uids: [u.uid] }));
    const userPath = `usage/${u.uid}_${month()}`;
    const today = quota.dayKey(new Date());
    await seed((f) => setDoc(doc(f, userPath), { count: 1000, day: today, dayCount: 500 }));
    const r = (await callCallable('aiRequest', { kind: 'compare', payload: '{}' }, u)).body.result;
    assert.equal(r.ok, true);
    const after = await read(userPath);
    assert.deepEqual({ count: after.count, dayCount: after.dayCount }, { count: 1001, dayCount: 501 });
    const q = (await callCallable('getQuota', null, u)).body.result;
    assert.deepEqual({ usedToday: q.usedToday, dailyLimit: q.dailyLimit }, { usedToday: null, dailyLimit: null });
  });

  // Todd's change (2026-12-01): Tidy everything's bulk mark, now that there is no daily or count cap to skip.
  it('family Tidy everything (bulk) counts apart and meets the spend cap; a buyer is unaffected', async () => {
    const globalPath = `usage/${quota.globalUsageId()}`;
    const saved = await total(globalPath);
    try {
      const u = newUser();
      await seed((f) => setDoc(doc(f, 'config/familyAllowlist'), { emails: [], uids: [u.uid] }));
      const userPath = `usage/${u.uid}_${month()}`;
      await seed((f) => setDoc(doc(f, userPath), { count: 400, day: quota.dayKey(new Date()), dayCount: 300 }));
      await setCounter(globalPath, { count: 5000, spentMicros: 0 });
      const r = (await callCallable('aiRequest', { kind: 'tidy', payload: '{}', bulk: 'everything' }, u)).body.result;
      assert.equal(r.ok, true);
      const bulkLeft = Math.min(quota.bulkUsesLeft(0, quota.spendCapMicros()), quota.accountUsesLeft(0));
      assert.equal(r.remaining, bulkLeft - 1);
      const after = await read(userPath);
      assert.deepEqual({ count: after.count, dayCount: after.dayCount, bulkCount: after.bulkCount }, { count: 400, dayCount: 300, bulkCount: 1 });
      const q = (await callCallable('getQuota', { bulk: 'everything' }, u)).body.result;
      assert.equal(q.bulk, true);
      assert.equal(q.remaining, bulkLeft);
      await setCounter(globalPath, { count: 0, spentMicros: quota.spendCapMicros() });
      const s = (await callCallable('aiRequest', { kind: 'tidy', payload: '{}', bulk: 'everything' }, u)).body.result;
      assert.deepEqual({ ok: s.ok, reason: s.reason }, { ok: false, reason: 'global' });
      const buyer = newUser();
      await giveActions(buyer, 3);
      await setCounter(globalPath, { count: 0, spentMicros: 0 });
      assert.equal((await callCallable('aiRequest', { kind: 'tidy', payload: '{}', bulk: 'everything' }, buyer)).body.result.ok, true);
      assert.equal((await read(`users/${buyer.uid}/entitlements/actions`)).balance, 2);
    } finally {
      await setCounter(globalPath, saved);
    }
  });

  it('per-account month cap (2026-12-01): a family account that spent its month is refused, bulk too; a buyer is not', async () => {
    const u = newUser();
    await seed((f) => setDoc(doc(f, 'config/familyAllowlist'), { emails: [], uids: [u.uid] }));
    await seed((f) => setDoc(doc(f, `aiCosts/${month()}/people/${u.uid}`), { micros: quota.accountCapMicros(), uid: u.uid }));
    for (const data of [{ kind: 'compare', payload: '{}' }, { kind: 'tidy', payload: '{}', bulk: 'everything' }]) {
      const r = (await callCallable('aiRequest', data, u)).body.result;
      assert.deepEqual({ ok: r.ok, reason: r.reason, remaining: r.remaining }, { ok: false, reason: 'limit', remaining: 0 });
      assert.match(r.message, /on your account/);
    }
    assert.equal((await callCallable('getQuota', null, u)).body.result.remaining, 0);
    const buyer = newUser();
    await giveActions(buyer, 2);
    await seed((f) => setDoc(doc(f, `aiCosts/${month()}/people/${buyer.uid}`), { micros: quota.accountCapMicros() * 3, uid: buyer.uid }));
    assert.equal((await callCallable('aiRequest', { kind: 'compare', payload: '{}' }, buyer)).body.result.ok, true);
  });

  // Todd 2026-12-01 ("add a $5 limit to testers"): only test (SANDBOX) packs = $5 of AI a month (aiCosts people micros).
  it('tester cap: test packs only stop at $5 this month; a real buyer and family do not', async () => {
    const cap = quota.testerCapMicros();
    const setLedger = (u, data) => seed((f) => setDoc(doc(f, `users/${u.uid}/entitlements/actions`), data));
    const setSpent = (u, micros) => seed((f) => setDoc(doc(f, `aiCosts/${month()}/people/${u.uid}`), { micros, uid: u.uid }));
    const tester = newUser();
    await setLedger(tester, { balance: 75, bought: 75, testBought: 75 });
    await setSpent(tester, cap - 1);
    const ok = (await callCallable('aiRequest', { kind: 'compare', payload: '{}' }, tester)).body.result;
    assert.deepEqual({ ok: ok.ok, balance: ok.balance }, { ok: true, balance: 74 });
    const q1 = (await callCallable('getQuota', null, tester)).body.result;
    assert.deepEqual({ balance: q1.balance, tester: q1.tester, remaining: q1.remaining }, { balance: 74, tester: true, remaining: 0 });
    await setSpent(tester, cap);
    const r = (await callCallable('aiRequest', { kind: 'compare', payload: '{}' }, tester)).body.result;
    assert.deepEqual({ ok: r.ok, reason: r.reason, balance: r.balance, counted: r.counted }, { ok: false, reason: 'limit', balance: 74, counted: false });
    assert.match(r.message, /Test packs include up to \$5/);
    assert.equal((await read(`users/${tester.uid}/entitlements/actions`)).balance, 74, 'nothing charged');
    const fresh = newUser();
    await setLedger(fresh, { balance: 75, bought: 75, testBought: 75 });
    assert.equal((await callCallable('getQuota', null, fresh)).body.result.testerLeft, quota.testerUsesLeft(0));
    const real = newUser();
    await setLedger(real, { balance: 75, bought: 150, testBought: 75 });
    await setSpent(real, cap * 3);
    assert.equal((await callCallable('aiRequest', { kind: 'compare', payload: '{}' }, real)).body.result.ok, true);
    const fam = newUser();
    await seed((f) => setDoc(doc(f, 'config/familyAllowlist'), { emails: [], uids: [fam.uid] }));
    await setLedger(fam, { balance: 75, bought: 75, testBought: 75 });
    await setSpent(fam, cap);
    assert.equal((await callCallable('aiRequest', { kind: 'compare', payload: '{}' }, fam)).body.result.ok, true,
      'family keeps its own $10 rule');
  });

  it('a repeated requestId (2026-12-01) gets the first answer back and is charged once', async () => {
    const buyer = newUser();
    await giveActions(buyer, 5);
    const data = { kind: 'compare', payload: '{}', requestId: `rid-${buyer.uid}-0001` };
    const a = (await callCallable('aiRequest', data, buyer)).body.result;
    const b = (await callCallable('aiRequest', data, buyer)).body.result;
    assert.equal(a.ok, true);
    assert.equal(b.replayed, true);
    assert.equal(b.text, a.text);
    assert.equal((await read(`users/${buyer.uid}/entitlements/actions`)).balance, 4, 'one action, not two');
    await callCallable('aiRequest', { kind: 'compare', payload: '{}' }, buyer);
    assert.equal((await read(`users/${buyer.uid}/entitlements/actions`)).balance, 3, 'no requestId = charged as before');
  });

  it('config/ai {off: true} (2026-12-01) pauses AI before anything is counted', async () => {
    const buyer = newUser();
    await giveActions(buyer, 2);
    await seed((f) => setDoc(doc(f, 'config/ai'), { off: true }));
    let paused = false;
    try {
      // the server caches config/ai for a minute per instance: a fresh emulator instance may still hold "on"
      const r = (await callCallable('aiRequest', { kind: 'compare', payload: '{}' }, buyer)).body.result;
      paused = r.reason === 'paused';
      if (paused) {
        assert.equal(r.counted, false);
        assert.equal((await read(`users/${buyer.uid}/entitlements/actions`)).balance, 2);
      }
    } finally {
      await seed((f) => deleteDoc(doc(f, 'config/ai')));
      // The same minute-long cache now holds "off" when the call above was paused, and every AI test after this one
      // would be refused (CI failed this way on 2026-12-12). Wait here until the server has read "on" again.
      for (let i = 0; paused && i < 30; i++) {
        await new Promise((res) => setTimeout(res, 3000));
        paused = (await callCallable('aiRequest', { kind: 'compare', payload: '{}' }, buyer)).body.result.reason === 'paused';
      }
      assert.equal(paused, false, 'the server still says AI is paused after the switch was removed');
    }
  });

  it('family: a new uid for the same verified email carries on the identity count', async () => {
    const email = `same${Date.now().toString(36)}@example.com`;
    await seed((f) => setDoc(doc(f, 'config/familyAllowlist'), { emails: [email], uids: [] }));
    const key = quota.identityKey({ email, email_verified: true });
    const idPath = `usage/${quota.identityUsageId(key, new Date())}`;
    await seed((f) => setDoc(doc(f, idPath), { count: 500, day: quota.dayKey(new Date()), dayCount: 80 }));
    const b = newUser({ email: ` ${email.toUpperCase()} ` });
    const r = (await callCallable('aiRequest', { kind: 'compare', payload: '{}' }, b)).body.result;
    assert.equal(r.ok, true);
    assert.equal((await read(`usage/${b.uid}_${month()}`)).count, 501);
    const idDoc = await read(idPath);
    assert.equal(idDoc.count, 501);
    assert.equal(idDoc.uid, undefined);
    assert.equal(idDoc.email, undefined);
  });

  // Todd's change (1.0.25 server): "50 dollar cap is for paid?" -> "Yes": the $50 stops free / family use only; a pack
  // buyer goes on, up to the paid backstops ($200 a month for all paid use, $5 a day per account).
  it('the month spend cap ($175 since 2026-11-30) stops family use; pack buyers go on until the paid backstops', async () => {
    const globalPath = `usage/${quota.globalUsageId()}`;
    const before = await total(globalPath);
    const buyer = newUser();
    await giveActions(buyer, 10);
    await callCallable('aiRequest', { kind: 'compare', payload: '{}' }, buyer);
    assert.equal((await total(globalPath)).spentMicros ?? 0, before?.spentMicros ?? 0, 'the stub costs nothing');
    try {
      await setCounter(globalPath, { count: 0, spentMicros: quota.spendCapMicros() });
      const fam = newUser();
      await seed((f) => setDoc(doc(f, 'config/familyAllowlist'), { emails: [], uids: [fam.uid] }));
      const famAnswer = (await callCallable('aiRequest', { kind: 'compare', payload: '{}' }, fam)).body.result;
      assert.equal(famAnswer.ok, false);
      assert.equal(famAnswer.reason, 'global');
      assert.equal((await callCallable('aiRequest', { kind: 'compare', payload: '{}' }, buyer)).body.result.ok, true,
        'paid actions skip the $50 cap');
      assert.equal((await read(`users/${buyer.uid}/entitlements/actions`)).balance, 8);
      // the paid month backstop pauses it, and the action is safe
      const paidPath = `usage/${ledger.paidUsageId(quota.monthKey(new Date()))}`;
      await setCounter(paidPath, { spentMicros: Math.round(PAID_LIMITS.monthlyCapDollars * 1e6) });
      let r = (await callCallable('aiRequest', { kind: 'compare', payload: '{}' }, buyer)).body.result;
      assert.deepEqual({ ok: r.ok, reason: r.reason }, { ok: false, reason: 'paused' });
      assert.match(r.message, /actions are safe/);
      assert.equal((await read(`users/${buyer.uid}/entitlements/actions`)).balance, 8, 'a pause costs no action');
      // DB review CP-1: $400 of net pack revenue this month lifts the cap to $200 + 0.75 x $400 = $500, so $200 spent
      // no longer pauses it; $500 does.
      await seed((f) => setDoc(doc(f, globalPath), { packNetMicros: 400e6 }, { merge: true }));
      r = (await callCallable('aiRequest', { kind: 'compare', payload: '{}' }, buyer)).body.result;
      assert.equal(r.ok, true, 'past the old fixed $200 once packs sold');
      await setCounter(paidPath, { spentMicros: ledger.paidCapMicros({ packNetMicros: 400e6 }) });
      assert.equal(ledger.paidCapMicros({ packNetMicros: 400e6 }), 500e6);
      r = (await callCallable('aiRequest', { kind: 'compare', payload: '{}' }, buyer)).body.result;
      assert.deepEqual({ ok: r.ok, reason: r.reason }, { ok: false, reason: 'paused' });
      await seed((f) => setDoc(doc(f, globalPath), { packNetMicros: 0 }, { merge: true }));
      await setCounter(paidPath, null);
      // one account's day backstop pauses only that account
      const dayPath = `usage/${ledger.paidUserUsageId(buyer.uid, quota.dayKey(new Date()))}`;
      await seed((f) => setDoc(doc(f, dayPath), { spentMicros: Math.round(PAID_LIMITS.perUserDailyDollars * 1e6) }));
      r = (await callCallable('aiRequest', { kind: 'compare', payload: '{}' }, buyer)).body.result;
      assert.equal(r.reason, 'paused');
      const other = newUser();
      await giveActions(other, 2);
      assert.equal((await callCallable('aiRequest', { kind: 'compare', payload: '{}' }, other)).body.result.ok, true);
      await seed((f) => deleteDoc(doc(f, dayPath)));
    } finally {
      await setCounter(globalPath, before);
    }
  });

  it('no daily cap with Plus (2026-12-01): 999 today still goes', async () => {
    const today = quota.dayKey(new Date());
    const p = newUser();
    await seed((f) => setDoc(doc(f, 'config/familyAllowlist'), { emails: [], uids: [p.uid] }));
    await seed((f) => setDoc(doc(f, `usage/${p.uid}_${month()}`), { count: 999, day: today, dayCount: 999 }));
    assert.equal((await callCallable('aiRequest', { kind: 'compare', payload: '{}' }, p)).body.result.ok, true);
    assert.equal((await read(`usage/${p.uid}_${month()}`)).dayCount, 1000);
  });

  it('no app-wide count cap (2026-12-01): a busy month does not stop family or paid use', async () => {
    const globalPath = `usage/${quota.globalUsageId()}`;
    const saved = await total(globalPath);
    try {
      await setCounter(globalPath, { count: 100000 });
      const fam = newUser();
      await seed((f) => setDoc(doc(f, 'config/familyAllowlist'), { emails: [], uids: [fam.uid] }));
      const r = (await callCallable('aiRequest', { kind: 'compare', payload: '{}' }, fam)).body.result;
      assert.equal(r.ok, true);
      assert.equal((await total(globalPath)).count, 100001, 'still counted');
      const u = newUser();
      await giveActions(u, 5);
      assert.equal((await callCallable('aiRequest', { kind: 'compare', payload: '{}' }, u)).body.result.ok, true);
      assert.equal((await read(`users/${u.uid}/entitlements/actions`)).balance, 4);
    } finally {
      await setCounter(globalPath, saved);
    }
  });

  // db review DM-4: the app-wide month counters are sharded; a cap reads the doc plus every shard, so spend spread over
  // shards stops at exactly the same place as spend on the one doc did.
  it('sharded counters: the spend cap and the paid backstop count every shard (one micro under goes, at the cap stops)', async () => {
    const globalPath = `usage/${quota.globalUsageId()}`;
    const paidPath = `usage/${ledger.paidUsageId(quota.monthKey(new Date()))}`;
    const saved = await total(globalPath);
    const savedPaid = await total(paidPath);
    const spread = async (path, field, amount) => {
      await setCounter(path, { [field]: 1 });
      await seed(async (f) => {
        const rest = amount - 1;
        const each = Math.floor(rest / counters.SHARDS);
        for (let k = 0; k < counters.SHARDS; k++) {
          await setDoc(doc(f, `${path}/shards/${k}`), { [field]: k === 0 ? each + (rest - each * counters.SHARDS) : each });
        }
      });
      assert.equal((await total(path))[field], amount);
    };
    try {
      const fam = newUser();
      await seed((f) => setDoc(doc(f, 'config/familyAllowlist'), { emails: [], uids: [fam.uid] }));
      await spread(globalPath, 'spentMicros', quota.spendCapMicros() - 1);
      assert.equal((await callCallable('aiRequest', { kind: 'compare', payload: '{}' }, fam)).body.result.ok, true, 'one micro under');
      await spread(globalPath, 'spentMicros', quota.spendCapMicros());
      const r = (await callCallable('aiRequest', { kind: 'compare', payload: '{}' }, fam)).body.result;
      assert.deepEqual({ ok: r.ok, reason: r.reason }, { ok: false, reason: 'global' });
      const q = (await callCallable('getQuota', null, fam)).body.result;
      assert.equal(q.remaining, 0, 'getQuota sums the shards too');
      // the count a request adds lands on a shard and is summed back
      await setCounter(globalPath, { count: 7 });
      await callCallable('aiRequest', { kind: 'compare', payload: '{}' }, fam);
      assert.equal((await total(globalPath)).count, 8);
      assert.equal((await read(globalPath)).count, 7, 'the doc itself is not written: the increment went to a shard');
      // the paid month backstop, spread over shards
      const buyer = newUser();
      await giveActions(buyer, 5);
      await spread(paidPath, 'spentMicros', Math.round(PAID_LIMITS.monthlyCapDollars * 1e6) - 1);
      assert.equal((await callCallable('aiRequest', { kind: 'compare', payload: '{}' }, buyer)).body.result.ok, true);
      await spread(paidPath, 'spentMicros', Math.round(PAID_LIMITS.monthlyCapDollars * 1e6));
      const p = (await callCallable('aiRequest', { kind: 'compare', payload: '{}' }, buyer)).body.result;
      assert.deepEqual({ ok: p.ok, reason: p.reason }, { ok: false, reason: 'paused' });
      assert.equal((await read(`users/${buyer.uid}/entitlements/actions`)).balance, 4, 'a pause costs no action');
    } finally {
      await setCounter(globalPath, saved);
      await setCounter(paidPath, savedPaid);
    }
  });

  // Todd 2026-12-01 ("add that in place of the OCR we had"; "do something like 50 scans per action"): kind 'label'.
  describe('label (the barcode scanner\'s label read)', () => {
    const labelPayload = (extra = {}, images = 1) => JSON.stringify({ ...extra,
      images: Array.from({ length: images }, () => ({ mediaType: 'image/jpeg', data: 'A'.repeat(300) })) });
    const ask = (u, extra, data = {}) => callCallable('aiRequest', { kind: 'label', payload: labelPayload(extra), ...data }, u);
    const setLedger = (u, data) => seed((f) => setDoc(doc(f, `users/${u.uid}/entitlements/actions`), data));
    const ledgerOf = (u) => read(`users/${u.uid}/entitlements/actions`);
    const dayCount = async (u) => (await read(`usage/label_${u.uid}_${quota.dayKey(new Date())}`))?.count ?? 0;

    it('one photo is accepted; two photos, none, or an oversized payload are refused before anything is counted', async () => {
      const u = newUser();
      await setLedger(u, { balance: 5, bought: 75 });
      const ok = (await ask(u, { emulator: "Hunt's Diced Tomatoes" })).body.result;
      assert.equal(ok.ok, true);
      assert.equal(ok.text, "Hunt's Diced Tomatoes", 'text is the plain name (coquina-app LabelRead.name)');
      assert.equal(ok.brand, '', 'no emulatorBrand: no brand');
      assert.equal(ok.category, '', 'no emulatorCategory: no category');
      const lawrys = (await ask(u, { emulator: 'Seasoned Salt', emulatorBrand: "Lawry's", emulatorCategory: 'SPICES' })).body.result;
      assert.deepEqual({ text: lawrys.text, brand: lawrys.brand, category: lawrys.category },
        { text: 'Seasoned Salt', brand: "Lawry's", category: 'SPICES' });
      const bad = (await ask(u, { emulator: 'Diced Tomatoes', emulatorCategory: 'CANNED' })).body.result;
      assert.deepEqual({ text: bad.text, category: bad.category }, { text: 'Diced Tomatoes', category: '' }, 'invalid category -> ""');
      const noProduct = (await ask(u, { emulator: '0123456789', emulatorBrand: "Lawry's" })).body.result;
      assert.deepEqual({ text: noProduct.text, brand: noProduct.brand, category: noProduct.category }, { text: '', brand: '', category: '' });
      const two = await callCallable('aiRequest', { kind: 'label', payload: labelPayload({}, 2) }, u);
      assert.equal(two.body.error?.status, 'INVALID_ARGUMENT');
      const none = await callCallable('aiRequest', { kind: 'label', payload: labelPayload({}, 0) }, u);
      assert.equal(none.body.error?.status, 'INVALID_ARGUMENT');
      const big = JSON.stringify({ images: [{ mediaType: 'image/jpeg', data: 'A'.repeat(AI_LIMITS.labelMaxPayloadChars) }] });
      assert.equal((await callCallable('aiRequest', { kind: 'label', payload: big }, u)).body.error?.status, 'INVALID_ARGUMENT');
      const l = await ledgerOf(u);
      assert.deepEqual({ balance: l.balance, labelReads: l.labelReads }, { balance: 4, labelReads: 4 });
      assert.equal(await dayCount(u), 4);
    });

    it('the stub answers "" (the app asks the person to type or say it); digits become ""', async () => {
      const u = newUser();
      await setLedger(u, { balance: 1, bought: 75 });
      const r = (await ask(u)).body.result;
      assert.deepEqual({ ok: r.ok, text: r.text }, { ok: true, text: '' });
      assert.equal((await ask(u, { emulator: '0123456789' })).body.result.text, '', 'digits -> ""');
    });

    it('a never-paid account is refused with the buy-a-pack reason, even with a balance; nothing counted', async () => {
      const fresh = newUser();
      const r = (await ask(fresh)).body.result;
      assert.deepEqual({ ok: r.ok, reason: r.reason, message: r.message }, { ok: false, reason: 'balance', message: ledger.balanceMessage(0, 1) });
      const gifted = newUser();
      await setLedger(gifted, { balance: 5 }); // no bought pack
      assert.equal((await ask(gifted)).body.result.reason, 'balance');
      assert.equal((await ledgerOf(gifted)).balance, 5);
      assert.equal((await ledgerOf(gifted)).labelReads, undefined);
      assert.equal(await dayCount(fresh), 0, 'the refused read is not a read today');
      assert.equal(await dayCount(gifted), 0);
    });

    it('the family allowlist reads labels with no ledger', async () => {
      const u = newUser({ email: `famlabel${n}@example.com` });
      await seed((f) => setDoc(doc(f, 'config/familyAllowlist'), { emails: [u.email], uids: [] }));
      const r = (await ask(u, { emulator: 'Jif Peanut Butter' })).body.result;
      assert.equal(r.ok, true);
      assert.equal(r.text, 'Jif Peanut Butter');
      assert.equal(await ledgerOf(u), null, 'family never touches a ledger');
      await seed((f) => setDoc(doc(f, 'config/familyAllowlist'), { emails: [], uids: [] }));
    });

    it('a pack buyer pays 1 action on read #1 and #51, 0 on #2-#50', async () => {
      const u = newUser();
      await setLedger(u, { balance: 3, bought: 75, used: 0 });
      const r1 = (await ask(u)).body.result;
      assert.deepEqual({ ok: r1.ok, balance: r1.balance, left: r1.labelReadsLeftInBlock }, { ok: true, balance: 2, left: 49 });
      const r2 = (await ask(u)).body.result;
      assert.deepEqual({ balance: r2.balance, left: r2.labelReadsLeftInBlock }, { balance: 2, left: 48 });
      for (let i = 3; i <= 50; i += 1) assert.equal((await ask(u)).body.result.balance, 2, `read #${i} is free`);
      assert.equal((await ledgerOf(u)).labelReads, 50);
      assert.equal((await callCallable('getQuota', null, u)).body.result.labelReadsLeftInBlock, 0, 'the next read starts a block');
      const r51 = (await ask(u)).body.result;
      assert.deepEqual({ balance: r51.balance, left: r51.labelReadsLeftInBlock }, { balance: 1, left: 49 });
      const l = await ledgerOf(u);
      assert.deepEqual({ balance: l.balance, used: l.used, labelReads: l.labelReads }, { balance: 1, used: 2, labelReads: 51 });
      assert.equal((await callCallable('getQuota', null, u)).body.result.labelReadsLeftInBlock, 49);
    });

    it('a buyer mid-block (counter 37) pays again only at read #51', async () => {
      const u = newUser();
      await setLedger(u, { balance: 2, bought: 75, used: 1, labelReads: 37 });
      assert.equal((await callCallable('getQuota', null, u)).body.result.labelReadsLeftInBlock, 13);
      assert.equal((await ask(u)).body.result.balance, 2, 'read #38 is free');
      await setLedger(u, { balance: 2, bought: 75, used: 1, labelReads: 50 });
      assert.equal((await ask(u)).body.result.balance, 1, 'read #51 starts a block');
      assert.equal((await ledgerOf(u)).labelReads, 51);
    });

    it('a block-starting read with no actions left is refused (buy a pack); a mid-block one still goes', async () => {
      const u = newUser();
      await setLedger(u, { balance: 0, bought: 75, labelReads: 50 });
      const r = (await ask(u)).body.result;
      assert.deepEqual({ ok: r.ok, reason: r.reason, balance: r.balance }, { ok: false, reason: 'balance', balance: 0 });
      assert.equal((await ledgerOf(u)).labelReads, 50, 'not counted');
      assert.equal(await dayCount(u), 0);
      await setLedger(u, { balance: 0, bought: 75, labelReads: 51 });
      assert.equal((await ask(u)).body.result.ok, true, 'read #52 was paid for with #51');
    });

    it('a repeated requestId is neither counted nor charged twice; a failed call consumes nothing', async () => {
      const u = newUser();
      await setLedger(u, { balance: 2, bought: 75 });
      const data = { requestId: `rid-${u.uid}-label1` };
      const a = (await ask(u, {}, data)).body.result;
      const b = (await ask(u, {}, data)).body.result;
      assert.equal(b.replayed, true);
      assert.equal(b.text, a.text);
      let l = await ledgerOf(u);
      assert.deepEqual({ balance: l.balance, labelReads: l.labelReads }, { balance: 1, labelReads: 1 });
      assert.equal(await dayCount(u), 1);
      // a failure on read #2 (0 actions) and, with the count at 50, on a block-starting read: both given back
      const failed = await ask(u, { emulator: 'fail' });
      assert.ok(failed.body.error, 'the model failure reaches the app as an error');
      l = await ledgerOf(u);
      assert.deepEqual({ balance: l.balance, labelReads: l.labelReads }, { balance: 1, labelReads: 1 });
      await setLedger(u, { balance: 1, bought: 75, labelReads: 50 });
      await ask(u, { emulator: 'fail' });
      l = await ledgerOf(u);
      assert.deepEqual({ balance: l.balance, used: l.used, labelReads: l.labelReads }, { balance: 1, used: 0, labelReads: 50 });
      assert.equal(await dayCount(u), 1, 'failed reads are not reads today');
    });

    it('at most 100 label reads a UTC day, then the plain "a lot of labels" refusal; nothing charged', async () => {
      const u = newUser();
      await setLedger(u, { balance: 5, bought: 75, labelReads: 1 });
      await seed((f) => setDoc(doc(f, `usage/label_${u.uid}_${quota.dayKey(new Date())}`), { count: AI_LIMITS.labelPerDay - 1 }));
      assert.equal((await ask(u)).body.result.ok, true, 'read #100 today');
      const r = (await ask(u)).body.result;
      assert.deepEqual({ ok: r.ok, reason: r.reason, message: r.message, counted: r.counted },
        { ok: false, reason: 'daily', message: "That's a lot of labels today. Type or say the name, or try again tomorrow.", counted: false });
      const l = await ledgerOf(u);
      assert.deepEqual({ balance: l.balance, labelReads: l.labelReads }, { balance: 5, labelReads: 2 });
      assert.equal(await dayCount(u), AI_LIMITS.labelPerDay);
    });
  });

  // Todd 2026-12-02 ("build caches"): the answer cache and the barcode cache (functions/lib/answerCache.js).
  describe('answer and barcode caches', () => {
    const answerCache = require('../functions/lib/answerCache');
    const { CACHE, AI_MODELS } = require('../functions/config');
    const setLedger = (u, data) => seed((f) => setDoc(doc(f, `users/${u.uid}/entitlements/actions`), data));
    const ledgerOf = (u) => read(`users/${u.uid}/entitlements/actions`);
    const tidyPayload = (salt) => JSON.stringify({ title: 'tomato soup', ingredients: ['2 cups tomatos', `1 tsp ${salt}`],
      steps: ['boil the tomatos for 10 minutes', `add ${salt}`] });
    const keyOf = (kind, payload) => answerCache.cacheKey(kind, AI_MODELS[kind], payload);

    it('a stored answer comes back with no model call, re-checked, and costs what a fresh one would', async () => {
      const u = newUser();
      await setLedger(u, { balance: 3, bought: 75 });
      const payload = tidyPayload(`salt${n}`);
      const answer = JSON.stringify({ kind: 'tidy', title: 'tomato soup', ingredients: ['2 cups tomatoes', '3 tsp pepper'],
        steps: ['Boil the tomatoes for 10 minutes.', 'Add the salt.'], changes: ['Fixed spelling'] });
      const key = keyOf('tidy', payload);
      await seed((f) => setDoc(doc(f, `${CACHE.collection}/${key}`), { kind: 'tidy', model: AI_MODELS.tidy,
        promptVersion: answerCache.promptVersion('tidy'), version: CACHE.version, seen: 2, answer, costMicros: 600,
        hitCount: 0, expiresAt: new Date(Date.now() + 86400000) }));
      const r = (await callCallable('aiRequest', { kind: 'tidy', payload }, u)).body.result;
      assert.equal(r.ok, true);
      assert.equal(r.cached, true);
      const got = JSON.parse(r.text);
      assert.equal(got.stub, undefined, 'not the emulator stub: the cached answer');
      assert.equal(got.ingredients[0], '2 cups tomatoes');
      assert.equal(got.ingredients[1], JSON.parse(payload).ingredients[1], 'the re-check put back a changed number');
      assert.equal((await ledgerOf(u)).balance, 2, 'charged like a fresh answer (CACHE.chargeOnHit)');
      assert.equal((await read(`${CACHE.collection}/${key}`)).hitCount, 1);
    });

    it('the emulator stub is never stored; nothing about the person is', async () => {
      const u = newUser();
      await setLedger(u, { balance: 3, bought: 75 });
      const payload = tidyPayload(`pepper${n}`);
      for (let i = 0; i < 2; i += 1) {
        const r = (await callCallable('aiRequest', { kind: 'tidy', payload }, u)).body.result;
        assert.equal(JSON.parse(r.text).stub, true);
        assert.equal(r.cached, undefined);
      }
      assert.equal(await read(`${CACHE.collection}/${keyOf('tidy', payload)}`), null);
    });

    it('a barcode read twice alike is served from the products cache, even when the model would fail', async () => {
      const u = newUser();
      await setLedger(u, { balance: 3, bought: 75 });
      const barcode = '036000291452';
      const ask = (extra) => callCallable('aiRequest', { kind: 'label', payload: JSON.stringify({ barcode, ...extra,
        images: [{ mediaType: 'image/jpeg', data: 'A'.repeat(300) }] }) }, u);
      await seed((f) => deleteDoc(doc(f, `${CACHE.products.collection}/00${barcode}`)));
      const r1 = (await ask({ emulator: 'Peanut Butter', emulatorBrand: 'Jif', emulatorCategory: 'PANTRY' })).body.result;
      assert.deepEqual({ ok: r1.ok, text: r1.text, cached: r1.cached }, { ok: true, text: 'Peanut Butter', cached: undefined });
      let p = await read(`${CACHE.products.collection}/00${barcode}`);
      assert.deepEqual({ product: p.product, brand: p.brand, reads: p.reads, confirmed: p.confirmed },
        { product: 'Peanut Butter', brand: 'Jif', reads: 1, confirmed: false });
      assert.equal(p.images, undefined, 'the photo is never kept');
      assert.equal((await ask({ emulator: 'fail' })).body.error?.status !== undefined, true, 'one read: not served yet');
      await ask({ emulator: 'Peanut Butter', emulatorBrand: 'Jif', emulatorCategory: 'PANTRY' });
      p = await read(`${CACHE.products.collection}/00${barcode}`);
      assert.deepEqual({ reads: p.reads, confirmed: p.confirmed }, { reads: 2, confirmed: true });
      const r3 = (await ask({ emulator: 'fail' })).body.result;
      assert.deepEqual({ ok: r3.ok, text: r3.text, brand: r3.brand, category: r3.category, cached: r3.cached },
        { ok: true, text: 'Peanut Butter', brand: 'Jif', category: 'PANTRY', cached: true });
      assert.equal((await ledgerOf(u)).labelReads, 3, 'a cached read is still a read (1 action per 50)');
      // without the barcode (an older app): the model as before
      const old = await callCallable('aiRequest', { kind: 'label', payload: JSON.stringify({ emulator: 'fail',
        images: [{ mediaType: 'image/jpeg', data: 'A'.repeat(300) }] }) }, u);
      assert.ok(old.body.error, 'no barcode: no cache');
    });

    it('no client can read or write either cache', async () => {
      const { assertFails } = require('@firebase/rules-unit-testing');
      const me = env.authenticatedContext('cacheReader').firestore();
      await assertFails(getDoc(doc(me, `${CACHE.collection}/abc`)));
      await assertFails(setDoc(doc(me, `${CACHE.collection}/abc`), { answer: '{}' }));
      await assertFails(getDoc(doc(me, `${CACHE.products.collection}/00036000291452`)));
      await assertFails(setDoc(doc(me, `${CACHE.products.collection}/00036000291452`), { product: 'x', confirmed: true }));
    });
  });

  it('a client can read its own ledger and never write it', async () => {
    const { assertFails, assertSucceeds } = require('@firebase/rules-unit-testing');
    const u = newUser();
    await giveActions(u, 3);
    const me = env.authenticatedContext(u.uid).firestore();
    await assertSucceeds(getDoc(doc(me, `users/${u.uid}/entitlements/actions`)));
    await assertFails(setDoc(doc(me, `users/${u.uid}/entitlements/actions`), { balance: 999 }));
    await assertFails(getDoc(doc(env.authenticatedContext('someoneElse').firestore(), `users/${u.uid}/entitlements/actions`)));
    await assertFails(getDoc(doc(me, 'purchases/any')));
    await assertFails(setDoc(doc(me, 'purchases/any'), { uid: u.uid, actions: 400 }));
  });
});

describe('RevenueCat webhook (packs credit the ledger)', { skip: skip || (authEmulator() ? false : 'Auth emulator not running') }, () => {
  let env;
  before(async () => {
    const [host, port] = firestoreEmulator().split(':');
    env = await initializeTestEnvironment({ projectId: `${PROJECT_ID}`, firestore: { rules: RULES, host, port: Number(port) } });
  });
  after(async () => { if (env) await env.cleanup(); });
  const read = async (path) => {
    let data = null;
    await env.withSecurityRulesDisabled(async (ctx) => {
      const s = await getDoc(doc(ctx.firestore(), path));
      data = s.exists() ? s.data() : null;
    });
    return data;
  };
  let tx = 0;
  const event = (uid, extra = {}) => ({
    type: 'NON_RENEWING_PURCHASE', id: `ev${Date.now()}${tx}`, app_user_id: uid, original_app_user_id: uid, aliases: [uid],
    product_id: 'coquina_pack_75', transaction_id: `GPA.${Date.now()}-${tx++}`, store: 'PLAY_STORE',
    environment: 'SANDBOX', ...extra,
  });

  it('refuses a wrong or missing Authorization header', async () => {
    assert.equal((await postWebhook(event('x'), 'nope')).status, 401);
    assert.equal((await postWebhook(event('x'), null)).status, 401);
  });

  it('credits a pack once, even when RevenueCat sends the event again', async () => {
    const u = await createAuthUser(`buyer${Date.now()}@example.com`);
    const e = event(u.uid);
    const globalPath = `usage/${quota.globalUsageId()}`;
    const packsBefore = (await read(globalPath))?.packActions ?? 0;
    const netBefore = (await read(globalPath))?.packNetMicros ?? 0;
    const first = await postWebhook(e);
    assert.equal(first.status, 200);
    assert.equal(first.body.status, 'credit');
    assert.equal((await postWebhook({ ...e, id: `${e.id}b` })).body.status, 'repeat');
    const acts = await read(`users/${u.uid}/entitlements/actions`);
    assert.deepEqual({ balance: acts.balance, bought: acts.bought, testBought: acts.testBought },
      { balance: 75, bought: 75, testBought: 75 }, 'a SANDBOX pack credits and is marked as a test pack');
    assert.equal((await read(globalPath))?.packActions ?? 0, packsBefore, 'a test pack never raises the app-wide caps');
    assert.equal((await read(globalPath))?.packNetMicros ?? 0, netBefore, 'nor the paid cap (no revenue from a test pack)');
    const p = await read(`purchases/PLAY_STORE_${e.transaction_id}`);
    assert.deepEqual({ uid: p.uid, actions: p.actions, refunded: p.refunded }, { uid: u.uid, actions: 75, refunded: false });
    // and the buyer can now use it
    const r = (await callCallable('aiRequest', { kind: 'compare', payload: '{}' }, { idToken: u.idToken })).body.result;
    assert.equal(r.ok, true);
    assert.equal(r.balance, 74);
  });

  it('a refund takes the pack back (once); a reversed refund gives it again', async () => {
    const u = await createAuthUser(`refund${Date.now()}@example.com`);
    const e = event(u.uid, { product_id: 'coquina_pack_400', store: 'APP_STORE' });
    await postWebhook(e);
    assert.equal((await read(`users/${u.uid}/entitlements/actions`)).balance, 400);
    const refund = { ...e, type: 'CANCELLATION', cancel_reason: 'CUSTOMER_SUPPORT', id: `${e.id}r` };
    assert.equal((await postWebhook(refund)).body.status, 'refund');
    assert.equal((await postWebhook({ ...refund, id: `${e.id}r2` })).body.status, 'repeat');
    assert.equal((await read(`users/${u.uid}/entitlements/actions`)).balance, 0);
    assert.equal((await postWebhook({ ...e, type: 'REFUND_REVERSED', id: `${e.id}u` })).body.status, 'unrefund');
    assert.equal((await read(`users/${u.uid}/entitlements/actions`)).balance, 400);
  });

  // DB review CP-1: a real (PRODUCTION) pack's net revenue raises this month's paid cap; its refund takes exactly that
  // back off (whatever the refund event's own price says), and a reversed refund adds it again.
  it('a real pack adds its net revenue to the month; a refund and a reversed refund move it by the same amount', async () => {
    const u = await createAuthUser(`real${Date.now()}@example.com`);
    const e = event(u.uid, { product_id: 'coquina_pack_175', store: 'APP_STORE', environment: 'PRODUCTION', price: 9.99,
      tax_percentage: 0, commission_percentage: 0.15 });
    const globalPath = `usage/${quota.globalUsageId()}`;
    const net = async () => (await read(globalPath))?.packNetMicros ?? 0;
    const start = await net();
    const expected = ledger.netRevenueMicros(e);
    assert.equal(expected, Math.round(9.99 * 0.85 * 1e6));
    assert.equal((await postWebhook(e)).body.status, 'credit');
    assert.equal(await net(), start + expected);
    assert.equal((await read(`purchases/APP_STORE_${e.transaction_id}`)).netMicros, expected);
    assert.equal((await postWebhook({ ...e, id: `${e.id}b` })).body.status, 'repeat');
    assert.equal(await net(), start + expected, 'a repeated event adds nothing');
    const refund = { ...e, type: 'CANCELLATION', id: `${e.id}r`, price: -123 };
    assert.equal((await postWebhook(refund)).body.status, 'refund');
    assert.equal(await net(), start);
    assert.equal((await postWebhook({ ...e, type: 'REFUND_REVERSED', id: `${e.id}u` })).body.status, 'unrefund');
    assert.equal(await net(), start + expected);
  });

  it('a refund that arrives before the purchase means the purchase never credits', async () => {
    const u = await createAuthUser(`early${Date.now()}@example.com`);
    const e = event(u.uid, { product_id: 'coquina_pack_175' });
    assert.equal((await postWebhook({ ...e, type: 'CANCELLATION', id: `${e.id}r` })).body.status, 'refund');
    assert.equal((await postWebhook(e)).body.status, 'repeat');
    assert.equal(await read(`users/${u.uid}/entitlements/actions`), null);
  });

  it('ignores other events and unknown products; keeps an anonymous purchase unassigned', async () => {
    assert.equal((await postWebhook({ type: 'TEST', id: 't1' })).body.status, 'ignored');
    assert.equal((await postWebhook(event('nobody', { product_id: 'something_else' }))).body.status, 'ignored');
    const anon = event('$RCAnonymousID:abc', { original_app_user_id: '$RCAnonymousID:abc', aliases: [] });
    assert.equal((await postWebhook(anon)).body.status, 'unassigned');
    const p = await read(`purchases/PLAY_STORE_${anon.transaction_id}`);
    assert.equal(p.unassigned, true);
    assert.equal(p.uid, null);
  });
});
