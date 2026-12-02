// Deletes keep no content (privacy, 2026-12-02), against the Firestore emulator (skips without it):
//   firebase emulators:exec --only firestore,functions,auth,storage --project demo-coquina "npm test"
// 1. The tombstone writes the apps now make (phone push transaction, website pushFields) are allowed by today's rules,
//    replayed with the exact shapes from the app and web code, in every collection that clears content on delete.
// 2. The nightly cleanup / backfill (functions/lib/tombstones.js, tools/scrub-tombstones.js): dry run writes nothing,
//    --apply clears content and nothing else, purge removes only old tombstones, everything else untouched.
'use strict';

const { describe, it, before, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const { doc, setDoc, getDoc, serverTimestamp, runTransaction, setLogLevel } = require('firebase/firestore');

setLogLevel('silent');
const { PROJECT_ID, RULES, firestoreEmulator } = require('./helpers');

const functionsDir = path.join(__dirname, '..', 'functions');
const fromFunctions = (id) => require(require.resolve(id, { paths: [functionsDir] }));
const T = require('../functions/lib/tombstones');
const SCRIPT = path.join(__dirname, '..', 'tools', 'scrub-tombstones.js');
const DAY = 24 * 60 * 60 * 1000;

const skip = firestoreEmulator() ? false : 'Firestore emulator not running (use firebase emulators:exec)';

// One after the other: the second suite starts from an empty database.
describe('tombstones', { skip, concurrency: 1 }, () => {
describe('rules accept the new delete writes', () => {
  let env;
  before(async () => {
    const [host, port] = firestoreEmulator().split(':');
    env = await initializeTestEnvironment({ projectId: PROJECT_ID, firestore: { rules: RULES, host, port: Number(port) } });
    await env.clearFirestore();
    await env.withSecurityRulesDisabled(async (ctx) => {
      const f = ctx.firestore();
      await setDoc(doc(f, 'users/ann/entitlements/actions'), { bought: 75, used: 0, balance: 75 });
      await setDoc(doc(f, 'families/f1'), { name: 'Clarks', members: { ann: { name: 'Ann' } }, memberUids: ['ann'] });
      await setDoc(doc(f, 'users/ann/recipes/r1'), {
        title: 'Soup', description: '', ingredients: [{ raw: '1 onion' }], steps: [{ text: 'Cook' }], notes: 'secret', isDeleted: false,
        photoRef: 'users/ann/recipes/r1/0123456789abcdef0123456789abcdef.jpg', _ts: { title: 1, description: 1, ingredients: 1, steps: 1, notes: 1, isDeleted: 1, photoRef: 2 },
      });
      for (const [p, data] of [
        ['users/ann/pantry/p1', { name: 'Salt', note: 'Kosher', level: 'FULL', _ts: { name: 1, note: 1, level: 1 } }],
        ['users/ann/plan/e1', { epochDay: 20000, kind: 'RECIPE', title: 'Tacos', recipeId: 'r1', _ts: { title: 1 } }],
        ['users/ann/grocery/g1', { key: 'milk', name: 'Milk', checked: false, sortOrder: 0, _ts: { name: 1 } }],
        ['families/f1/plan/e1', { epochDay: 20000, kind: 'NOTE', title: 'Pizza night', _ts: { title: 1 } }],
        ['families/f1/grocery/g1', { key: 'eggs', name: 'Eggs', _ts: { name: 1 } }],
        ['families/f1/pantry/p1', { name: 'Flour', brand: 'Acme', _ts: { name: 1 } }],
        ['families/f1/mealWishes/w1', { recipeId: 'r1', title: 'Soup', wishedBy: 'ann', wishedByName: 'Ann', wishedAt: 1, isDeleted: false, _ts: { title: 1 } }],
      ]) await setDoc(doc(f, p), data);
    });
  });
  after(async () => { if (env) await env.cleanup(); });

  const ann = () => env.authenticatedContext('ann').firestore();

  // The phone (coquina-app apps/mobile/src/services/firestoreRemote.ts): one transaction, get, then
  // set(changes + their _ts, {merge: true}) with _m = serverTimestamp() on the delta-synced collections. With the
  // scrub (packages/core/src/sync/tombstones.ts) the changes of a delete are isDeleted + every cleared field, one stamp.
  const phoneDelete = (p, cleared, at) => { const f = ann(); return runTransaction(f, async (tx) => {
    await tx.get(doc(f, p));
    const fields = { ...cleared, isDeleted: true };
    tx.set(doc(f, p), { ...fields, _ts: Object.fromEntries(Object.keys(fields).map((k) => [k, at])), _m: serverTimestamp() }, { merge: true });
  }); };

  it('the phone\'s scrubbed tombstone, personal and family, is allowed', async () => {
    await assertSucceeds(phoneDelete('users/ann/recipes/r1', { title: '', description: null, ingredients: null, steps: null, notes: null }, 10));
    await assertSucceeds(phoneDelete('users/ann/pantry/p1', { name: '', note: null, level: null }, 10));
    await assertSucceeds(phoneDelete('users/ann/plan/e1', { title: '', recipeId: null }, 10));
    await assertSucceeds(phoneDelete('users/ann/grocery/g1', { key: '', name: '', checked: null, sortOrder: null }, 10));
    await assertSucceeds(phoneDelete('families/f1/plan/e1', { title: '' }, 10));
    await assertSucceeds(phoneDelete('families/f1/grocery/g1', { key: '', name: '' }, 10));
    await assertSucceeds(phoneDelete('families/f1/pantry/p1', { name: '', brand: null }, 10));
    let r = {};
    await env.withSecurityRulesDisabled(async (ctx) => { r = (await getDoc(doc(ctx.firestore(), 'users/ann/recipes/r1'))).data(); });
    assert.equal(r.isDeleted, true);
    assert.equal(r.title, '');
    assert.equal(r.notes, null);
    assert.equal(r.photoRef, 'users/ann/recipes/r1/0123456789abcdef0123456789abcdef.jpg', 'photoRef stays for the photo sweep');
  });

  it('the phone\'s meal-wish removal (familyRemote.putWish, deleted) with the content cleared is allowed', async () => {
    const fields = { recipeId: null, title: null, wishedBy: null, wishedByName: null, wishedAt: null, plannedFor: null, planEntryId: null, isDeleted: true };
    await assertSucceeds(setDoc(doc(ann(), 'families/f1/mealWishes/w1'),
      { ...fields, _ts: Object.fromEntries(Object.keys(fields).map((k) => [k, 10])) }, { merge: true }));
  });

  it('the website\'s tombstone (model.js tombstoneWrite through pushFields) is allowed', async () => {
    const { tombstoneWrite, tombstoneSpecFor } = await import('../../web/src/model.js');
    for (const p of ['users/ann/recipes/r2', 'families/f1/grocery/g2']) {
      await env.withSecurityRulesDisabled((ctx) => setDoc(doc(ctx.firestore(), p), { title: 'X', name: 'Y', key: 'y', notes: 'n', _ts: { title: 1 } }));
      const col = p.split('/').slice(0, 3).join('/');
      const f = ann();
      await assertSucceeds(runTransaction(f, async (tx) => {
        const snap = await tx.get(doc(f, p));
        const write = tombstoneWrite(snap.data(), tombstoneSpecFor(col), Date.now());
        tx.set(doc(f, p), { ...write, _m: serverTimestamp() }, { merge: true });
      }));
    }
  });

  it('someone outside the family still cannot write a tombstone there', async () => {
    await assertFails(setDoc(doc(env.authenticatedContext('cat').firestore(), 'families/f1/plan/e1'), { title: '', isDeleted: true }, { merge: true }));
  });
});

describe('nightly cleanup and backfill', () => {
  let app;
  let db;
  const now = Date.now();
  const old = now - (T.PURGE_AFTER_DAYS + 5) * DAY;
  /** A recent stamp: n minutes after a day ago. */
  const t = (n) => now - DAY + n * 60000;

  const seed = async () => {
    const set = (p, d) => db.doc(p).set(d);
    // personal: a tombstone with content (old app), a clean one, a live doc, an edit-after-delete, an old purgeable one
    await set('users/u1/recipes/dirty', { title: 'Soup', notes: 'secret', ingredients: [{ raw: 'x' }], photoRef: 'users/u1/recipes/dirty/a.jpg', isDeleted: true, _ts: { title: t(5), notes: t(5), isDeleted: t(10) } });
    await set('users/u1/recipes/clean', { title: '', notes: null, isDeleted: true, _ts: { title: t(10), notes: t(10), isDeleted: t(10) } });
    await set('users/u1/recipes/live', { title: 'Keep me', notes: 'mine', isDeleted: false, _ts: { title: t(5), isDeleted: t(5) } });
    await set('users/u1/recipes/revived', { title: 'Edited later', isDeleted: true, _ts: { title: t(20), isDeleted: t(10) } });
    await set('users/u1/recipes/ancient', { title: '', isDeleted: true, _ts: { isDeleted: old, title: old }, _m: new Date(old) });
    await set('users/u1/grocery/g', { key: 'milk', name: 'Milk', checked: true, isDeleted: true, _ts: { isDeleted: t(3) } });
    await set('users/u1/plan/e', { epochDay: 20000, kind: 'RECIPE', title: 'Tacos', note: 'x', isDeleted: true, _ts: { isDeleted: t(3) } });
    await set('users/u1/pantry/withM', { name: 'Saffron', isDeleted: true, _ts: { isDeleted: t(4) }, _m: new Date(t(4)) });
    await set('users/u1/cooks/c', { recipeId: 'r', cookedAt: 9, photoRef: null, isDeleted: true, _ts: { isDeleted: t(3) } });
    await set('users/u1/entitlements/actions', { bought: 1, isDeleted: true }); // not a soft-delete collection: untouched
    // family and group
    await set('families/f1/pantry/p', { name: 'Flour', brand: 'Acme', isDeleted: true, _ts: { isDeleted: t(3) } });
    await set('families/f1/mealWishes/w', { title: 'Soup', wishedByName: 'Ann', isDeleted: true, _ts: { isDeleted: t(3) } });
    await set('families/f1/recipes/r', { title: 'Shared snapshot', isDeleted: true }); // never soft-deleted by the apps: untouched
    await set('groups/g1/recipes/r', { ownerUid: 'u1', ownerName: 'Ann', title: 'Pie', isDeleted: true, _ts: { isDeleted: t(3) } });
    await set('groups/g1/recipes/old', { ownerUid: 'u1', title: '', isDeleted: true, _ts: { isDeleted: old } });
    await set('groups/g1/recipes/old/ratings/u2', { stars: 4, at: 1 });
  };
  const read = async (p) => { const s = await db.doc(p).get(); return s.exists ? s.data() : null; };

  before(async () => {
    const { initializeApp } = fromFunctions('firebase-admin/app');
    const { getFirestore } = fromFunctions('firebase-admin/firestore');
    app = initializeApp({ projectId: PROJECT_ID }, `tombstones-test-${Date.now()}`);
    db = getFirestore(app);
    // Other suites' leftovers would only add to the counts; start from nothing.
    const [host, port] = firestoreEmulator().split(':');
    await fetch(`http://${host}:${port}/emulator/v1/projects/${PROJECT_ID}/databases/(default)/documents`, { method: 'DELETE' });
    await seed();
  });
  after(async () => { if (app) await app.delete(); });

  it('dry run: counts, writes nothing', async () => {
    const before = await read('users/u1/recipes/dirty');
    const c = await T.cleanTombstones(db, { write: false, purge: true, nowMs: now });
    assert.equal(c.tombstones, 12, JSON.stringify(c));
    assert.equal(c.scrubbed, 8); // dirty, pantry withM, grocery, plan, cooks, family pantry, wish, group recipe
    assert.equal(c.alreadyClean, 1);
    assert.equal(c.purged, 2);
    assert.equal(c.alive, 1);
    assert.deepEqual(await read('users/u1/recipes/dirty'), before);
    assert.ok(await read('users/u1/recipes/ancient'));
  });

  it('the backfill script\'s dry run prints counts only and writes nothing', () => {
    const out = execFileSync(process.execPath, [SCRIPT, '--project', PROJECT_ID, '--emulator', firestoreEmulator()], { encoding: 'utf8' });
    assert.match(out, /DRY RUN/);
    assert.match(out, /tombstones found: +\d+/);
    for (const secret of ['Soup', 'secret', 'u1', 'f1', 'g1', 'Acme', 'Ann', 'dirty']) assert.ok(!out.includes(secret), `no "${secret}" in the output`);
  });

  it('the backfill refuses a real run without the exact project and --confirm', () => {
    assert.throws(() => execFileSync(process.execPath, [SCRIPT, '--project', 'someone-else'], { encoding: 'utf8', stdio: 'pipe', env: { ...process.env, FIRESTORE_EMULATOR_HOST: '' } }));
    assert.throws(() => execFileSync(process.execPath, [SCRIPT, '--project', PROJECT_ID, '--emulator', firestoreEmulator(), '--apply'], { encoding: 'utf8', stdio: 'pipe' }));
  });

  it('--apply clears the content, keeps the allowed fields and stamps at the delete; nothing else changes', async () => {
    execFileSync(process.execPath, [SCRIPT, '--project', PROJECT_ID, '--emulator', firestoreEmulator(), '--apply', '--confirm', PROJECT_ID], { encoding: 'utf8' });
    const r = await read('users/u1/recipes/dirty');
    assert.deepEqual({ title: r.title, notes: r.notes, ingredients: r.ingredients, isDeleted: r.isDeleted, photoRef: r.photoRef },
      { title: '', notes: null, ingredients: null, isDeleted: true, photoRef: 'users/u1/recipes/dirty/a.jpg' });
    assert.deepEqual(r._ts, { title: t(10), notes: t(10), ingredients: t(10), isDeleted: t(10) });
    assert.deepEqual(await read('users/u1/recipes/live'), { title: 'Keep me', notes: 'mine', isDeleted: false, _ts: { title: t(5), isDeleted: t(5) } });
    assert.equal((await read('users/u1/recipes/revived')).title, 'Edited later', 'an edit after the delete is left for the merge');
    const g = await read('users/u1/grocery/g');
    assert.deepEqual([g.key, g.name, g.checked], ['', '', null]);
    const e = await read('users/u1/plan/e');
    assert.deepEqual([e.epochDay, e.kind, e.title, e.note], [20000, 'RECIPE', '', null]);
    assert.equal((await read('users/u1/cooks/c')).recipeId, null);
    assert.equal((await read('users/u1/entitlements/actions')).bought, 1);
    assert.deepEqual([(await read('families/f1/pantry/p')).name, (await read('families/f1/pantry/p')).brand], ['', null]);
    assert.equal((await read('families/f1/mealWishes/w')).wishedByName, null);
    // _m (the purge's clock): one microsecond later where there was one; a family wish without one gets the delete's
    // stamp (so the family stamp trigger, coquina #143, skips the write); none added elsewhere
    const pm = (await read('users/u1/pantry/withM'))._m;
    assert.deepEqual([pm.seconds, pm.nanoseconds], [Math.floor(t(4) / 1000), (t(4) % 1000) * 1e6 + 1000]);
    assert.equal((await read('users/u1/pantry/withM')).name, '');
    assert.equal((await read('families/f1/mealWishes/w'))._m.toMillis(), t(3));
    assert.equal((await read('users/u1/recipes/dirty'))._m, undefined);
    assert.equal((await read('groups/g1/recipes/r'))._m, undefined);
    assert.equal((await read('families/f1/recipes/r')).title, 'Shared snapshot');
    const gr = await read('groups/g1/recipes/r');
    assert.deepEqual([gr.ownerUid, gr.ownerName, gr.title], ['u1', null, null]);
    // without --purge nothing is hard-deleted, and a second run finds nothing to do
    assert.ok(await read('users/u1/recipes/ancient'));
    const again = await T.cleanTombstones(db, { write: false, nowMs: now });
    assert.equal(again.scrubbed, 0, JSON.stringify(again));
  });

  it('purge (the nightly function once enabled): only tombstones older than PURGE_AFTER_DAYS go, with what is under them', async () => {
    const deleted = [];
    const bucket = { deleteFiles: async ({ prefix }) => { deleted.push(prefix); } };
    const c = await T.cleanTombstones(db, { write: true, purge: true, nowMs: now, bucket });
    assert.equal(c.purged, 2, JSON.stringify(c));
    assert.equal(await read('users/u1/recipes/ancient'), null);
    assert.equal(await read('groups/g1/recipes/old'), null);
    assert.equal(await read('groups/g1/recipes/old/ratings/u2'), null);
    assert.deepEqual(deleted, ['users/u1/recipes/ancient/']);
    assert.ok(await read('users/u1/recipes/dirty'), 'a recent tombstone stays, so other devices still learn of it');
    assert.ok(await read('users/u1/recipes/live'));
  });
});
});
