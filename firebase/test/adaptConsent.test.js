// Todd's change (1.0.22): the Adapt disclaimer record (users/{uid}/consents/adapt_v{N}) and the adapt verdict, against
// the emulators:
//   firebase emulators:exec --only firestore,functions,auth,storage --project demo-coquina "npm test"
// Rules: create-only by the owner, acceptedAt == request.time, a closed field list with types, no update / delete.
// aiRequest: no Adapt without the record; "not" = a refusal with nothing taken; "partly" = free until Save
// ('adaptsave', once per token); the stand-in answers a verdict only for the emulator:<verdict> test preferences.
'use strict';

const { describe, it, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { initializeTestEnvironment, assertFails, assertSucceeds } = require('@firebase/rules-unit-testing');
const { doc, setDoc, getDoc, updateDoc, deleteDoc, deleteField, serverTimestamp, Timestamp, setLogLevel } = require('firebase/firestore');

setLogLevel('silent');
const { PROJECT_ID, RULES, firestoreEmulator, callCallable, functionsReachable, authEmulator, createAuthUser } =
  require('./helpers');
const { ADAPT_DISCLAIMER } = require('../functions/config');
const adaptLib = require('../functions/lib/adapt');

const skip = firestoreEmulator() ? false : 'Firestore emulator not running (use firebase emulators:exec)';

const record = (extra = {}) => ({
  disclaimerVersion: ADAPT_DISCLAIMER.version, textHash: ADAPT_DISCLAIMER.textHash, acceptedAt: serverTimestamp(),
  appVersion: '1.0.22 (122)', platform: 'android', ...extra,
});
const path = (uid, id = ADAPT_DISCLAIMER.docId) => `users/${uid}/consents/${id}`;

describe('consents rules (the Adapt disclaimer record)', { skip }, () => {
  let env;
  before(async () => {
    const [host, port] = firestoreEmulator().split(':');
    env = await initializeTestEnvironment({ projectId: PROJECT_ID, firestore: { rules: RULES, host, port: Number(port) } });
  });
  after(async () => { if (env) await env.cleanup(); });

  const as = (uid) => env.authenticatedContext(uid).firestore();

  it('the owner creates it once, with the server time; the owner reads it', async () => {
    const f = as('c-alice');
    await assertSucceeds(setDoc(doc(f, path('c-alice')), record()));
    const s = await assertSucceeds(getDoc(doc(f, path('c-alice'))));
    assert.equal(s.data().textHash, ADAPT_DISCLAIMER.textHash);
    assert.ok(s.data().acceptedAt instanceof Timestamp);
  });

  it('appVersion names the running update or website build (2026-12-02), in the same field', async () => {
    // What the app sends now (core misc/updateLabel.ts diagnosticVersionText) and what the website sends (feedback.js
    // webVersionText). The record is create-once, so each shape gets its own person.
    const shapes = ['2.0.0 (1013) · update 12.02.26.9a', '2.0.0 (1013) · built in', '2.0.0 (1012) · update 12.02.26.1',
      '2.0.0 (10130) · update 12.31.26.23zz', 'web · build 202612021530', 'web', '2.0.0'];
    for (const [i, appVersion] of shapes.entries()) {
      const uid = `c-label-${i}`;
      await assertSucceeds(setDoc(doc(as(uid), path(uid)), record({ appVersion, platform: appVersion.startsWith('web') ? 'other' : 'ios' })));
    }
  });

  it('no update and no delete from any client, the owner included', async () => {
    const f = as('c-bob');
    await assertSucceeds(setDoc(doc(f, path('c-bob')), record()));
    await assertFails(setDoc(doc(f, path('c-bob')), record()));
    await assertFails(updateDoc(doc(f, path('c-bob')), { appVersion: '9' }));
    await assertFails(setDoc(doc(f, path('c-bob')), { appVersion: '9' }, { merge: true }));
    await assertFails(deleteDoc(doc(f, path('c-bob'))));
  });

  it('only the owner: nobody else writes or reads it, signed out nothing', async () => {
    await assertFails(setDoc(doc(as('c-eve'), path('c-carol')), record()));
    await env.withSecurityRulesDisabled((ctx) => setDoc(doc(ctx.firestore(), path('c-carol')), record()));
    await assertFails(getDoc(doc(as('c-eve'), path('c-carol'))));
    await assertFails(getDoc(doc(env.unauthenticatedContext().firestore(), path('c-carol'))));
    await assertFails(setDoc(doc(env.unauthenticatedContext().firestore(), path('c-nobody')), record()));
  });

  it('acceptedAt must be the server time of the write', async () => {
    const f = as('c-dan');
    await assertFails(setDoc(doc(f, path('c-dan')), record({ acceptedAt: Timestamp.fromDate(new Date(2020, 0, 1)) })));
    await assertFails(setDoc(doc(f, path('c-dan')), record({ acceptedAt: Timestamp.now() })));
    await assertFails(setDoc(doc(f, path('c-dan')), record({ acceptedAt: 'now' })));
  });

  it('the field list is closed and typed; the id names the version', async () => {
    const f = as('c-fay');
    const { acceptedAt, ...noTime } = record();
    for (const bad of [
      { extra: true }, { disclaimerVersion: '1' }, { disclaimerVersion: 1.5 }, { textHash: 'abc' },
      { textHash: ADAPT_DISCLAIMER.textHash.toUpperCase() }, { textHash: 5 }, { appVersion: 122 },
      { appVersion: 'x'.repeat(41) }, { platform: 'windows' }, { platform: 1 },
    ]) {
      await assertFails(setDoc(doc(f, path('c-fay')), record(bad)), JSON.stringify(Object.keys(bad)));
    }
    await assertFails(setDoc(doc(f, path('c-fay')), noTime));
    assert.ok(acceptedAt);
    await assertFails(setDoc(doc(f, path('c-fay', 'adapt_v2')), record()), 'id and version disagree');
    await assertFails(setDoc(doc(f, path('c-fay', 'ai_v1')), record()), 'only adapt_v{N} ids');
    await assertFails(setDoc(doc(f, `users/c-fay/consents/adapt_v1/more/x`), record()), 'nothing below a record');
    await assertSucceeds(setDoc(doc(f, path('c-fay', 'adapt_v2')), record({ disclaimerVersion: 2 })));
    await assertSucceeds(setDoc(doc(f, path('c-fay')), record({ platform: 'ios' })));
  });

  it('the rest of the person\'s own data is unchanged (still writable), entitlements still closed', async () => {
    const f = as('c-gus');
    // 2026-11-28: sync writes need a pack (or the allowlist): c-gus has one.
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'users/c-gus/entitlements/actions'), { bought: 75, used: 0, balance: 75 });
      await setDoc(doc(ctx.firestore(), 'config/familyAllowlist'), { uids: [], emails: [] });
    });
    await assertSucceeds(setDoc(doc(f, 'users/c-gus/recipes/r1'), { title: 'Soup', _m: serverTimestamp() }));
    await assertFails(setDoc(doc(f, 'users/c-gus/entitlements/adaptPending'), { token: 'x', state: 'paid' }));
    await assertSucceeds(getDoc(doc(f, 'users/c-gus/entitlements/adaptPending')));
  });
});

let n = 0;
const newUser = () => ({ uid: `a${Date.now().toString(36)}${n++}` });

describe('aiRequest adapt: disclaimer record and verdict', { skip }, () => {
  let env;
  before(async () => {
    const [host, port] = firestoreEmulator().split(':');
    env = await initializeTestEnvironment({ projectId: PROJECT_ID, firestore: { rules: RULES, host, port: Number(port) } });
    assert.ok(await functionsReachable(), 'functions emulator should answer on 5001');
  });
  after(async () => { if (env) await env.cleanup(); });

  const seed = (fn) => env.withSecurityRulesDisabled((ctx) => fn(ctx.firestore()));
  const read = async (p) => {
    let data = null;
    await seed(async (f) => { const s = await getDoc(doc(f, p)); data = s.exists() ? s.data() : null; });
    return data;
  };
  const giveActions = (u, balance) => seed((f) => setDoc(doc(f, `users/${u.uid}/entitlements/actions`), { balance }));
  // Written as the app writes it: through the rules, as the person.
  const accept = (u) => setDoc(doc(env.authenticatedContext(u.uid).firestore(), path(u.uid)), record());
  const adaptPayload = (prefs) => JSON.stringify({ title: 'Cheesecake', ingredients: ['2 cups cream cheese'],
    steps: ['Beat the cream cheese.'], preferences: prefs });
  const ask = (u, prefs) => callCallable('aiRequest', { kind: 'adapt', payload: adaptPayload(prefs) }, u);
  const save = (u, token) => callCallable('aiRequest', { kind: 'adaptsave', payload: JSON.stringify({ token }) }, u);
  const balance = async (u) => (await read(`users/${u.uid}/entitlements/actions`)).balance;

  // AI economics review (Todd 2026-12-02): Adapt runs on Opus until its side-by-side passes, and costs 2 actions there.
  it('no record = refused with reason consent, nothing taken; with the record it runs (stub: 2 actions on Opus)', async () => {
    const u = newUser();
    await giveActions(u, 3);
    const r = (await ask(u, ['No dairy'])).body.result;
    assert.deepEqual({ ok: r.ok, reason: r.reason, counted: r.counted, message: r.message },
      { ok: false, reason: 'consent', counted: false, message: adaptLib.CONSENT_MESSAGE });
    assert.equal(await balance(u), 3);
    assert.equal((await read(`users/${u.uid}/entitlements/actions`)).used, undefined);
    await accept(u);
    const ok = (await ask(u, ['No dairy'])).body.result;
    assert.equal(ok.ok, true);
    assert.equal(JSON.parse(ok.text).stub, true);
    assert.equal(await balance(u), 1);
  });

  it('a record for another version does not count', async () => {
    const u = newUser();
    await giveActions(u, 3);
    await setDoc(doc(env.authenticatedContext(u.uid).firestore(), path(u.uid, 'adapt_v999')), record({ disclaimerVersion: 999 }));
    assert.equal((await ask(u, ['No dairy'])).body.result.reason, 'consent');
    assert.equal(await balance(u), 3);
  });

  it('"not": a refusal with the reason, the action given back, nothing pending', async () => {
    const u = newUser();
    await giveActions(u, 2);
    await accept(u);
    const r = (await ask(u, ['emulator:not'])).body.result;
    assert.equal(r.ok, false);
    assert.equal(r.reason, 'notAdaptable');
    assert.equal(r.counted, false);
    assert.match(r.why, /Cheesecake depends on cream cheese/);
    assert.equal(r.message, adaptLib.notAdaptableMessage(r.why));
    assert.equal(r.balance, 2);
    const acts = await read(`users/${u.uid}/entitlements/actions`);
    assert.deepEqual({ balance: acts.balance, used: acts.used }, { balance: 2, used: 0 });
    assert.equal(await read(`users/${u.uid}/entitlements/adaptPending`), null);
  });

  it('"adaptable": charged when asked, as before (2 actions on Opus)', async () => {
    const u = newUser();
    await giveActions(u, 3);
    await accept(u);
    const r = (await ask(u, ['emulator:adaptable'])).body.result;
    assert.equal(r.ok, true);
    assert.equal(JSON.parse(r.text).verdict, 'adaptable');
    assert.equal(JSON.parse(r.text).saveToken, undefined);
    assert.equal(r.balance, 1);
  });

  // Store build 1012 and its OTA updates say Adapt costs 1. The server decides: with 1 action left it is refused with
  // words that say what it needs, nothing is taken, and the balance the app is told stays right.
  it('1 action left (what an older app thinks is enough): refused with the real price, nothing taken', async () => {
    const u = newUser();
    await giveActions(u, 1);
    await accept(u);
    const r = (await ask(u, ['emulator:adaptable'])).body.result;
    assert.deepEqual({ ok: r.ok, reason: r.reason, balance: r.balance, cost: r.cost },
      { ok: false, reason: 'balance', balance: 1, cost: 2 });
    assert.equal(r.message, 'This needs 2 actions and you have 1. Get a pack in Settings > Advanced features.');
    assert.equal(await balance(u), 1);
  });

  it('"partly": free to ask; Save pays the Adapt price (2 on Opus) once; a repeat or a wrong token takes nothing', async () => {
    const u = newUser();
    await giveActions(u, 3);
    await accept(u);
    const r = (await ask(u, ['emulator:partly'])).body.result;
    assert.equal(r.ok, true);
    assert.equal(r.counted, false);
    assert.equal(r.balance, 3, 'nothing taken for a partly answer');
    const body = JSON.parse(r.text);
    assert.equal(body.verdict, 'partly');
    assert.deepEqual(body.unmetPreferences, ['No nuts']);
    assert.match(body.saveToken, /^[0-9a-f-]{36}$/);
    const pending = await read(`users/${u.uid}/entitlements/adaptPending`);
    assert.deepEqual({ state: pending.state, cost: pending.cost }, { state: 'open', cost: 2 }, 'priced on the model that answered');

    assert.equal((await save(u, 'ffffffff-ffff-4fff-bfff-ffffffffffff')).body.result.reason, 'expired');
    assert.equal(await balance(u), 3);

    const s1 = (await save(u, body.saveToken)).body.result;
    assert.equal(s1.ok, true);
    assert.equal(JSON.parse(s1.text).saved, true);
    assert.equal(s1.balance, 1);
    const s2 = (await save(u, body.saveToken)).body.result;
    assert.equal(s2.ok, true, 'saving again (a retry) answers ok');
    assert.equal(await balance(u), 1, '...and takes nothing');
    assert.equal((await read(`users/${u.uid}/entitlements/adaptPending`)).state, 'paid');
    assert.equal((await read(`users/${u.uid}/entitlements/actions`)).used, 2);
  });

  it('a "partly" answer saved at the price it was asked at; one from before the price was kept pays today\'s', async () => {
    const u = newUser();
    await giveActions(u, 2);
    await accept(u);
    const one = JSON.parse((await ask(u, ['emulator:partly'])).body.result.text);
    // as if it had been answered on Sonnet (config/ai models.adapt): Save takes 1
    await seed((f) => updateDoc(doc(f, `users/${u.uid}/entitlements/adaptPending`), { cost: 1 }));
    assert.equal((await save(u, one.saveToken)).body.result.balance, 1);
    await giveActions(u, 2);
    const two = JSON.parse((await ask(u, ['emulator:partly'])).body.result.text);
    // a pending answer written before `cost` existed: today's Adapt price (2 on Opus)
    await seed((f) => updateDoc(doc(f, `users/${u.uid}/entitlements/adaptPending`), { cost: deleteField() }));
    assert.equal((await save(u, two.saveToken)).body.result.balance, 0);
  });

  it('"partly" Save without enough actions left: refused (balance), the answer can still be saved later', async () => {
    const u = newUser();
    await giveActions(u, 2);
    await accept(u);
    const body = JSON.parse((await ask(u, ['emulator:partly'])).body.result.text);
    await giveActions(u, 1);
    const s = (await save(u, body.saveToken)).body.result;
    assert.deepEqual({ ok: s.ok, reason: s.reason, cost: s.cost }, { ok: false, reason: 'balance', cost: 2 });
    assert.equal((await read(`users/${u.uid}/entitlements/adaptPending`)).state, 'open');
    await giveActions(u, 2);
    assert.equal((await save(u, body.saveToken)).body.result.ok, true);
    assert.equal(await balance(u), 0);
  });

  it('a "partly" answer older than a day can no longer be saved', async () => {
    const u = newUser();
    await giveActions(u, 2);
    await accept(u);
    const body = JSON.parse((await ask(u, ['emulator:partly'])).body.result.text);
    await seed((f) => updateDoc(doc(f, `users/${u.uid}/entitlements/adaptPending`),
      { createdAt: Timestamp.fromMillis(Date.now() - 25 * 3600 * 1000) }));
    assert.equal((await save(u, body.saveToken)).body.result.reason, 'expired');
    assert.equal(await balance(u), 2);
  });

  it('adaptsave needs sign-in', async () => {
    const r = await save(null, 'x');
    assert.equal(r.body.error?.status, 'UNAUTHENTICATED');
  });

  it('deleteAccount takes the consent record and the pending answer with the account', { skip: authEmulator() ? false : 'Auth emulator not running' }, async () => {
    const me = await createAuthUser(`adapt-${Date.now().toString(36)}@example.com`);
    await seed(async (f) => {
      await setDoc(doc(f, path(me.uid)), { ...record(), acceptedAt: Timestamp.now() });
      await setDoc(doc(f, `users/${me.uid}/entitlements/adaptPending`), { token: 'x', state: 'open' });
    });
    const r = await callCallable('deleteAccount', null, me);
    assert.equal(r.body.result?.ok, true, JSON.stringify(r.body));
    assert.equal(await read(path(me.uid)), null);
    assert.equal(await read(`users/${me.uid}/entitlements/adaptPending`), null);
  });
});
