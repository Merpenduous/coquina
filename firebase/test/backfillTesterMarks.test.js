// tools/backfill-tester-marks.js: pure parts always run; the end-to-end run needs the Firestore emulator (skips without it).
//   firebase emulators:exec --only firestore,functions,auth --project demo-coquina "npm test"
// Never touches a real project: the e2e runs use --project demo-coquina --emulator.
'use strict';

const { describe, it, before, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const { execFileSync } = require('node:child_process');

const { decideTarget, computeTotals, planFor } = require('../tools/backfill-tester-marks');
const { PROJECT_ID, firestoreEmulator } = require('./helpers');

const SCRIPT = path.join(__dirname, '..', 'tools', 'backfill-tester-marks.js');

describe('backfill-tester-marks guard and math (pure)', () => {
  it('refuses anything but recipe-14bb2 for a real run, and --apply without a matching --confirm', () => {
    assert.equal(decideTarget([], {}).ok, false);
    assert.equal(decideTarget(['--project', 'demo-coquina'], {}).ok, false);
    assert.equal(decideTarget(['--project', 'life-ring-sos-89408', '--emulator'], {}).ok, false);
    assert.equal(decideTarget(['--project', 'recipe-14bb2'], { FIRESTORE_EMULATOR_HOST: '127.0.0.1:8080' }).ok, false);
    const dry = decideTarget(['--project', 'recipe-14bb2'], {});
    assert.equal(dry.ok, true);
    assert.equal(dry.apply, false);
    assert.equal(decideTarget(['--project', 'recipe-14bb2', '--apply'], {}).ok, false);
    assert.equal(decideTarget(['--project', 'recipe-14bb2', '--apply', '--confirm', 'demo-coquina'], {}).ok, false);
    assert.equal(decideTarget(['--project', 'recipe-14bb2', '--apply', '--confirm'], {}).ok, false);
    assert.equal(decideTarget(['--project', 'recipe-14bb2', '--apply', '--confirm', 'recipe-14bb2'], {}).apply, true);
  });

  it('counts credited sandbox purchases only (case-insensitive), refunds into testRefunded', () => {
    const { totals, skipped } = computeTotals([
      { id: 'a', data: { uid: 'u1', environment: 'SANDBOX', actions: 50, credited: true, refunded: false } },
      { id: 'b', data: { uid: 'u1', environment: 'sandbox', actions: 20, credited: true, refunded: true } },
      { id: 'c', data: { uid: 'u1', environment: 'PRODUCTION', actions: 100, credited: true } },
      { id: 'd', data: { uid: 'u1', environment: '', actions: 100, credited: true } },
      { id: 'e', data: { uid: 'u2', environment: 'SANDBOX', actions: 10, credited: false, refunded: true } },
      { id: 'f', data: { uid: null, environment: 'SANDBOX', actions: 10, credited: true } },
    ]);
    assert.deepEqual([...totals.keys()], ['u1']);
    assert.deepEqual(totals.get('u1'), { testBought: 70, testRefunded: 20, purchases: 2 });
    assert.equal(skipped, 4);
  });

  it('planFor takes max(current, computed) and reports no change when already there', () => {
    assert.deepEqual(planFor({ testBought: 100, testRefunded: 0 }, { testBought: 70, testRefunded: 20 }),
      { testBought: 100, testRefunded: 20, changes: true });
    assert.equal(planFor({ testBought: 70, testRefunded: 20 }, { testBought: 70, testRefunded: 20 }).changes, false);
    assert.equal(planFor(null, { testBought: 5, testRefunded: 0 }).changes, true);
  });
});

const skip = firestoreEmulator() ? false : 'Firestore emulator not running (use firebase emulators:exec)';

describe('backfill-tester-marks against the emulator', { skip }, () => {
  let app;
  let db;
  const ledgerOf = async (uid) => (await db.doc(`users/${uid}/entitlements/actions`).get()).data();
  const run = (...extra) => execFileSync(process.execPath, [SCRIPT, '--project', PROJECT_ID, '--emulator', firestoreEmulator(), ...extra],
    { encoding: 'utf8', env: { ...process.env } });

  before(async () => {
    const functionsDir = path.join(__dirname, '..', 'functions');
    const fromFunctions = (id) => require(require.resolve(id, { paths: [functionsDir] }));
    const { initializeApp } = fromFunctions('firebase-admin/app');
    const { getFirestore } = fromFunctions('firebase-admin/firestore');
    app = initializeApp({ projectId: PROJECT_ID }, `backfill-test-${Date.now()}`);
    db = getFirestore(app);
    for (const d of await db.collection('purchases').listDocuments()) await d.delete();
    const led = { balance: 40, bought: 100, used: 5, refunded: 20, updatedAt: 'keep' };
    // tester1: a sandbox pack and a refunded sandbox pack, no marks yet.
    await db.doc('users/tester1uid/entitlements/actions').set({ ...led, bought: 70, refunded: 20 });
    await db.doc('purchases/app_store_t1').set({ uid: 'tester1uid', productId: 'p', actions: 50, environment: 'SANDBOX', credited: true, refunded: false });
    await db.doc('purchases/app_store_t2').set({ uid: 'tester1uid', productId: 'p', actions: 20, environment: 'sandbox', credited: true, refunded: true });
    // payer1: production only.
    await db.doc('users/payer1uid/entitlements/actions').set(led);
    await db.doc('purchases/app_store_p1').set({ uid: 'payer1uid', productId: 'p', actions: 100, environment: 'PRODUCTION', credited: true, refunded: false });
    // mixed1: production plus a sandbox pack that already has its mark from #100 (testBought 50 must stay 50, not 100).
    await db.doc('users/mixed1uid/entitlements/actions').set({ ...led, bought: 150, testBought: 50 });
    await db.doc('purchases/app_store_m1').set({ uid: 'mixed1uid', productId: 'p', actions: 100, environment: 'PRODUCTION', credited: true, refunded: false });
    await db.doc('purchases/app_store_m2').set({ uid: 'mixed1uid', productId: 'p', actions: 50, environment: 'SANDBOX', credited: true, refunded: false });
    // unknown environment: ignored.
    await db.doc('users/unk1uid/entitlements/actions').set(led);
    await db.doc('purchases/app_store_u1').set({ uid: 'unk1uid', productId: 'p', actions: 30, environment: '', credited: true });
  });

  after(async () => {
    if (db) {
      for (const d of await db.collection('purchases').listDocuments()) await d.delete();
      for (const u of ['tester1uid', 'payer1uid', 'mixed1uid', 'unk1uid']) await db.doc(`users/${u}/entitlements/actions`).delete();
    }
    if (app) await app.delete();
  });

  it('dry run prints a short-uid table and writes nothing', async () => {
    const before = await Promise.all(['tester1uid', 'payer1uid', 'mixed1uid', 'unk1uid'].map(ledgerOf));
    const out = run();
    assert.match(out, /DRY RUN/);
    assert.match(out, /tester… +0 -> 70 +0 -> 20 +false -> true/);
    assert.ok(!out.includes('tester1uid'), 'never the full uid');
    assert.match(out, /mixed1… +50 -> 50 .*\(no change\)/);
    assert.match(out, /1 need a change, 1 would become tester-only/);
    assert.deepEqual(await Promise.all(['tester1uid', 'payer1uid', 'mixed1uid', 'unk1uid'].map(ledgerOf)), before);
  });

  it('refuses --apply without --confirm', () => {
    assert.throws(() => execFileSync(process.execPath, [SCRIPT, '--project', PROJECT_ID, '--emulator', firestoreEmulator(), '--apply'],
      { encoding: 'utf8', stdio: 'pipe', env: { ...process.env } }), /needs --confirm/);
  });

  it('--apply writes only testBought and testRefunded, and a second run changes nothing', async () => {
    const before = await ledgerOf('tester1uid');
    const out1 = run('--apply', '--confirm', PROJECT_ID);
    assert.match(out1, /1 ledger\(s\) written/);
    const after1 = await ledgerOf('tester1uid');
    assert.equal(after1.testBought, 70);
    assert.equal(after1.testRefunded, 20);
    for (const k of ['balance', 'bought', 'used', 'refunded', 'updatedAt']) assert.equal(after1[k], before[k], k);
    assert.deepEqual(Object.keys(after1).sort(), [...Object.keys(before), 'testBought', 'testRefunded'].sort());
    assert.equal((await ledgerOf('payer1uid')).testBought, undefined);
    assert.equal((await ledgerOf('unk1uid')).testBought, undefined);
    assert.equal((await ledgerOf('mixed1uid')).testBought, 50, 'a mark from #100 is not counted twice');
    const snapshot = await Promise.all(['tester1uid', 'payer1uid', 'mixed1uid', 'unk1uid'].map(ledgerOf));
    const out2 = run('--apply', '--confirm', PROJECT_ID);
    assert.match(out2, /0 need a change/);
    assert.match(out2, /0 ledger\(s\) written/);
    assert.deepEqual(await Promise.all(['tester1uid', 'payer1uid', 'mixed1uid', 'unk1uid'].map(ledgerOf)), snapshot);
  });
});
