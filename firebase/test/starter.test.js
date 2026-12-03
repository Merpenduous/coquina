// One-time starter actions (functions/lib/starter.js; AI economics review, Todd 2026-12-02 "your recommendations"),
// over the real callable wire protocol against the emulators:
//   firebase emulators:exec --only firestore,functions,auth --project demo-coquina "npm test"
// 10 free actions once per PERSON (identity hash) after a verified sign-in; only for requests that run on Haiku or
// Sonnet; never `balance` / `bought` / `used` on the ledger, so they turn on no cloud sync.
'use strict';

const { describe, it, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { initializeTestEnvironment, assertFails, assertSucceeds } = require('@firebase/rules-unit-testing');
const { doc, setDoc, getDoc, serverTimestamp, setLogLevel } = require('firebase/firestore');

setLogLevel('silent');
const { PROJECT_ID, RULES, firestoreEmulator, callCallable, functionsReachable } = require('./helpers');
const { STARTER } = require('../functions/config');
const quota = require('../functions/lib/quota');
const starter = require('../functions/lib/starter');

const skip = firestoreEmulator() ? false : 'Firestore/Functions emulators not running (use firebase emulators:exec)';

let n = 0;
const stamp = () => `${Date.now().toString(36)}${n++}`;
/** A verified sign-in (the fake token says email_verified unless told otherwise). */
const verified = (email = `cook${stamp()}@example.com`) => ({ uid: `s${stamp()}`, email });
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

describe('one-time starter actions', { skip }, () => {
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
  const quotaOf = async (u) => (await callCallable('getQuota', null, u)).body.result;
  /** aiRequest; another suite's config/ai {off: true} can stay cached for a minute per instance, so wait it out. */
  const ask = async (u, kind, payload = '{"title":"Soup"}') => {
    for (let i = 0; i < 15; i++) {
      const r = (await callCallable('aiRequest', { kind, payload }, u)).body.result;
      if (!(r && r.reason === 'paused' && /Nothing was used/.test(r.message || ''))) return r;
      await sleep(5000);
    }
    throw new Error('aiRequest stayed paused');
  };

  it('a verified account gets 10 starter actions once, shown apart from pack actions', async () => {
    const u = verified();
    const q = await quotaOf(u);
    assert.deepEqual({ balance: q.balance, remaining: q.remaining, packBalance: q.packBalance, starterBalance: q.starterBalance,
      starterGranted: q.starterGranted, ledger: q.ledger, plus: q.plus },
    { balance: STARTER.actions, remaining: STARTER.actions, packBalance: 0, starterBalance: STARTER.actions,
      starterGranted: STARTER.actions, ledger: true, plus: false });
    // What it covers comes from today's models: Clean up and Simplify yes, Snap and Adapt (Opus) no.
    assert.ok(q.starterKinds.includes('tidy') && q.starterKinds.includes('simplify'), q.starterKinds.join());
    assert.ok(!q.starterKinds.includes('scan') && !q.starterKinds.includes('adapt') && !q.starterKinds.includes('label'));
    const acts = await read(`users/${u.uid}/entitlements/actions`);
    assert.equal(acts.starterBalance, STARTER.actions);
    // Never the fields cloud sync, families and label reads read.
    assert.equal(acts.balance, undefined);
    assert.equal(acts.bought, undefined);
    assert.equal(acts.used, undefined);
    // The claim is keyed on the identity hash only: no uid, no email.
    const claim = await read(`usage/${starter.claimId(quota.identityKey({ email: u.email, email_verified: true }))}`);
    assert.equal(claim.actions, STARTER.actions);
    assert.equal(claim.uid, undefined);
    assert.equal(claim.email, undefined);
    // Asking again grants nothing more.
    assert.equal((await quotaOf(u)).starterBalance, STARTER.actions);
  });

  it('covered features spend the starter; Opus features are refused with a plain reason, nothing taken', async () => {
    const u = verified();
    const r = await ask(u, 'simplify');
    assert.equal(r.ok, true);
    assert.deepEqual({ balance: r.balance, remaining: r.remaining, starterBalance: r.starterBalance },
      { balance: STARTER.actions - 1, remaining: STARTER.actions - 1, starterBalance: STARTER.actions - 1 });
    const scan = await ask(u, 'scan', '{}');
    assert.equal(scan.ok, false);
    assert.equal(scan.reason, 'balance');
    assert.equal(scan.message, starter.NOT_COVERED_MESSAGE);
    assert.equal(scan.starterBalance, STARTER.actions - 1);
    const acts = await read(`users/${u.uid}/entitlements/actions`);
    assert.deepEqual({ starterBalance: acts.starterBalance, starterUsed: acts.starterUsed, used: acts.used, balance: acts.balance },
      { starterBalance: STARTER.actions - 1, starterUsed: 1, used: undefined, balance: undefined });
  });

  it('a starter turns on no cloud sync (the rules still need a pack)', async () => {
    const u = verified();
    await quotaOf(u);
    const db = env.authenticatedContext(u.uid, { email: u.email, email_verified: true }).firestore();
    const write = () => setDoc(doc(db, `users/${u.uid}/recipes/r1`), { title: 'Soup', _m: serverTimestamp() });
    await assertFails(write());
    // The same write passes once a pack is bought: it was the sync gate, not the shape.
    await seed((f) => setDoc(doc(f, `users/${u.uid}/entitlements/actions`), { bought: 75, balance: 75 }, { merge: true }));
    await assertSucceeds(write());
  });

  it('one starter per person: a new account (or a reinstall) on the same identity gets none', async () => {
    const email = `same${stamp()}@example.com`;
    const first = verified(email);
    assert.equal((await quotaOf(first)).starterBalance, STARTER.actions);
    const again = verified(` ${email.toUpperCase()} `);
    const q = await quotaOf(again);
    assert.deepEqual({ starterBalance: q.starterBalance, starterGranted: q.starterGranted, balance: q.balance },
      { starterBalance: 0, starterGranted: 0, balance: 0 });
    assert.equal((await ask(again, 'tidy')).reason, 'balance');
  });

  it('no verified sign-in, no starter (yet)', async () => {
    const anon = { uid: `a${stamp()}` }; // no email and no Google id in the token: no identity key
    assert.equal((await quotaOf(anon)).starterBalance, 0);
    const unverified = { uid: `v${stamp()}`, email: `nv${stamp()}@example.com`, emailVerified: false };
    assert.equal((await quotaOf(unverified)).starterBalance, 0);
    assert.equal(await read(`users/${unverified.uid}/entitlements/actions`), null, 'nothing written for them');
  });

  it('existing pack buyers get it once too, and it pays before their pack; a batch can use both', async () => {
    const u = verified();
    await seed((f) => setDoc(doc(f, `users/${u.uid}/entitlements/actions`), { balance: 5, bought: 75, used: 70 }));
    const q = await quotaOf(u);
    assert.deepEqual({ balance: q.balance, packBalance: q.packBalance, starterBalance: q.starterBalance }, { balance: 15, packBalance: 5, starterBalance: 10 });
    await seed((f) => setDoc(doc(f, `users/${u.uid}/entitlements/actions`), { starterBalance: 2 }, { merge: true }));
    const recipes = Array.from({ length: 4 }, (_, i) => ({ id: `r${i}`, title: `R${i}`, ingredients: ['1 egg'], steps: ['Cook.'] }));
    const r = await ask(u, 'tidybatch', JSON.stringify({ recipes }));
    assert.equal(r.ok, true);
    const acts = await read(`users/${u.uid}/entitlements/actions`);
    const given = r.givenBack || 0;
    // 4 recipes: 2 from the starter, 2 from the pack (given-back recipes return to the pack first).
    assert.equal(acts.starterBalance, given > 2 ? given - 2 : 0);
    assert.equal(acts.balance, 5 - 2 + Math.min(given, 2));
    assert.equal(acts.used, 70 + 2 - Math.min(given, 2));
    // A pack feature still runs on the pack.
    const scan = await ask(u, 'scan', '{}');
    assert.equal(scan.ok, true);
  });

  it('the month\'s starter pool: once used up, starter actions rest (honest message), packs still pay', async () => {
    const ledger = require('../functions/lib/ledger');
    const path = `usage/${ledger.starterUsageId(quota.monthKey(new Date()))}`;
    const u = verified();
    await quotaOf(u);
    await seed((f) => setDoc(doc(f, path), { spentMicros: 1e12 }));
    try {
      const q = await quotaOf(u);
      assert.deepEqual({ starterBalance: q.starterBalance, starterKinds: q.starterKinds, paused: typeof q.starterPausedUntil },
        { starterBalance: STARTER.actions, starterKinds: [], paused: 'string' });
      const r = await ask(u, 'tidy');
      assert.deepEqual({ ok: r.ok, reason: r.reason, message: r.message }, { ok: false, reason: 'balance', message: starter.poolMessage(new Date()) });
      assert.equal((await read(`users/${u.uid}/entitlements/actions`)).starterBalance, STARTER.actions, 'nothing taken');
      await seed((f) => setDoc(doc(f, `users/${u.uid}/entitlements/actions`), { balance: 3, bought: 75 }, { merge: true }));
      const paid = await ask(u, 'tidy');
      assert.equal(paid.ok, true, 'a pack still pays while the pool rests');
      const acts = await read(`users/${u.uid}/entitlements/actions`);
      assert.equal(acts.starterBalance, STARTER.actions);
    } finally {
      await seed((f) => setDoc(doc(f, path), { spentMicros: 0 }));
    }
  });

  it('the family allowlist is never given a starter (it spends no actions)', async () => {
    const email = `fam${stamp()}@example.com`;
    await seed((f) => setDoc(doc(f, 'config/familyAllowlist'), { emails: [email], uids: [] }));
    const u = verified(email);
    const q = await quotaOf(u);
    assert.equal(q.plus, true);
    assert.equal(await read(`users/${u.uid}/entitlements/actions`), null);
    await seed((f) => setDoc(doc(f, 'config/familyAllowlist'), { emails: [], uids: [] }));
  });

  // 2026-12-03: an account given its starter (and maybe a pack) before it was allowlisted, like the App Review account.
  // The app and website show "Covered by your family · N bought actions saved for later" with N = balance less
  // starterBalance, and a "free actions to try" line whenever starterBalance > 0: so balance = bought, no starterBalance.
  it('a family account that had a starter first: balance is the bought actions only, no starterBalance', async () => {
    const u = verified();
    assert.equal((await quotaOf(u)).starterBalance, STARTER.actions, 'the starter, before the allowlist');
    await seed((f) => setDoc(doc(f, 'config/familyAllowlist'), { emails: [], uids: [u.uid] }));
    try {
      let q = await quotaOf(u);
      assert.deepEqual({ plus: q.plus, source: q.source, ledger: q.ledger, balance: q.balance, packBalance: q.packBalance,
        hasStarter: 'starterBalance' in q }, { plus: true, source: 'family', ledger: true, balance: 0, packBalance: 0, hasStarter: false });
      await seed((f) => setDoc(doc(f, `users/${u.uid}/entitlements/actions`), { balance: 75, bought: 75 }, { merge: true }));
      q = await quotaOf(u);
      assert.deepEqual({ balance: q.balance, packBalance: q.packBalance, hasStarter: 'starterBalance' in q },
        { balance: 75, packBalance: 75, hasStarter: false });
      q = (await callCallable('getQuota', { bulk: 'everything' }, u)).body.result;
      assert.deepEqual({ bulk: q.bulk, balance: q.balance, hasStarter: 'starterBalance' in q }, { bulk: true, balance: 75, hasStarter: false });
      assert.equal((await read(`users/${u.uid}/entitlements/actions`)).starterBalance, STARTER.actions, 'the starter is kept');
    } finally {
      await seed((f) => setDoc(doc(f, 'config/familyAllowlist'), { emails: [], uids: [] }));
    }
    // Off the allowlist again: the starter is back in balance, the split apart, as before.
    const q = await quotaOf(u);
    assert.deepEqual({ plus: q.plus, balance: q.balance, packBalance: q.packBalance, starterBalance: q.starterBalance },
      { plus: false, balance: 75 + STARTER.actions, packBalance: 75, starterBalance: STARTER.actions });
  });
});
