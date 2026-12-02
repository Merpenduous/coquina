// SY-2 (2026-12-02): functions/lib/tsClamp.js (the nightly clampFutureStamps job) and tools/clamp-future-stamps.js.
// Pure parts always run; the rest needs the Firestore emulator (skips without it). Never touches a real project.
'use strict';

const { describe, it, before, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const { execFileSync } = require('node:child_process');

const { futureStamps, isSyncPath, clampFutureStamps, DAY_MS } = require('../functions/lib/tsClamp');
const { PROJECT_ID, firestoreEmulator } = require('./helpers');

const SCRIPT = path.join(__dirname, '..', 'tools', 'clamp-future-stamps.js');
const NOW = 1_800_000_000_000;

describe('tsClamp (pure)', () => {
  it('finds stamps more than a day ahead, nothing else', () => {
    assert.deepEqual(futureStamps({ _ts: { a: NOW, b: NOW + DAY_MS, c: NOW + DAY_MS + 1, d: 9e15, e: 'x' } }, NOW), { c: NOW + DAY_MS + 1, d: 9e15 });
    assert.deepEqual(futureStamps({ title: 'x' }, NOW), {});
    assert.deepEqual(futureStamps({ _ts: [NOW * 2] }, NOW), {});
    assert.deepEqual(futureStamps(null, NOW), {});
  });

  it('only the person\'s and the family\'s sync copies', () => {
    assert.ok(isSyncPath('users/u1/recipes/r1'));
    assert.ok(isSyncPath('families/f1/pantry/p1'));
    assert.ok(!isSyncPath('families/f1/recipes/r1'), 'family snapshots are not per-field synced');
    assert.ok(!isSyncPath('groups/g1/recipes/r1'));
    assert.ok(!isSyncPath('users/u1/recipes/r1/x/y'));
  });
});

const skip = firestoreEmulator() ? false : 'Firestore emulator not running (use firebase emulators:exec)';

describe('tsClamp against the emulator', { skip }, () => {
  let app;
  let admin;
  let db;
  const future = Date.now() + 400 * DAY_MS;

  before(async () => {
    const functionsDir = path.join(__dirname, '..', 'functions');
    const fromFunctions = (id) => require(require.resolve(id, { paths: [functionsDir] }));
    const { initializeApp } = fromFunctions('firebase-admin/app');
    admin = fromFunctions('firebase-admin/firestore');
    app = initializeApp({ projectId: PROJECT_ID }, `ts-clamp-test-${Date.now()}`);
    db = admin.getFirestore(app);
    const { Timestamp } = admin;
    const old = Timestamp.fromMillis(Date.now() - 3 * DAY_MS);
    const fresh = Timestamp.fromMillis(Date.now() - 60_000);
    await db.doc('users/clampu1/recipes/bad').set({ title: 'Pinned', notes: 'n', _ts: { title: future, notes: 5 }, _m: fresh });
    await db.doc('users/clampu1/recipes/ok').set({ title: 'Fine', _ts: { title: Date.now() }, _m: fresh });
    await db.doc('families/clampf1/grocery/bad').set({ name: 'Milk', _ts: { name: future }, _m: fresh });
    await db.doc('users/clampu1/pantry/olderbad').set({ name: 'Salt', _ts: { name: future }, _m: old });
    await db.doc('groups/clampg1/recipes/x').set({ title: 'Group copy', _ts: { title: future } });
  });

  after(async () => {
    if (db) {
      for (const p of ['users/clampu1/recipes/bad', 'users/clampu1/recipes/ok', 'families/clampf1/grocery/bad',
        'users/clampu1/pantry/olderbad', 'groups/clampg1/recipes/x']) await db.doc(p).delete();
    }
    if (app) await app.delete();
  });

  const deps = () => ({ Timestamp: admin.Timestamp, FieldPath: admin.FieldPath, FieldValue: admin.FieldValue });
  const tsOf = async (p) => (await db.doc(p).get()).data()._ts;

  it('nightly dry run: reports the recently written ones and changes nothing', async () => {
    const res = await clampFutureStamps(db, deps(), { sinceMs: Date.now() - 26 * 3600_000, apply: false });
    assert.deepEqual(res.errors, []);
    const mine = res.examples.filter((e) => e.includes('clamp'));
    assert.deepEqual(mine.sort(), ['families/clampf1/grocery/bad (name)', 'users/clampu1/recipes/bad (title)']);
    assert.equal(res.clamped, 0);
    assert.equal((await tsOf('users/clampu1/recipes/bad')).title, future);
  });

  it('nightly apply: clamps to now, stamps _m, leaves the rest; the old doc waits for the one-time tool', async () => {
    const before = Date.now();
    const res = await clampFutureStamps(db, deps(), { sinceMs: Date.now() - 26 * 3600_000, apply: true });
    assert.ok(res.clamped >= 2);
    const doc = (await db.doc('users/clampu1/recipes/bad').get()).data();
    assert.ok(doc._ts.title >= before && doc._ts.title <= Date.now(), 'set back to now');
    assert.equal(doc._ts.notes, 5);
    assert.equal(doc.title, 'Pinned', 'values untouched');
    assert.ok(doc._m.toMillis() >= before - 5000, '_m restamped so phones re-read it');
    assert.ok((await tsOf('families/clampf1/grocery/bad')).name <= Date.now());
    assert.equal((await tsOf('users/clampu1/pantry/olderbad')).name, future);
    assert.equal((await tsOf('groups/clampg1/recipes/x')).title, future, 'group copies are not touched');
  });

  it('the one-time tool: dry run by default, --apply --confirm clamps everything left', async () => {
    const run = (...extra) => execFileSync(process.execPath, [SCRIPT, '--project', PROJECT_ID, '--emulator', firestoreEmulator(), ...extra],
      { encoding: 'utf8', env: { ...process.env } });
    const dry = run();
    assert.match(dry, /DRY RUN/);
    assert.match(dry, /users\/clampu1\/pantry\/olderbad \(name\)/);
    assert.equal((await tsOf('users/clampu1/pantry/olderbad')).name, future);
    assert.throws(() => execFileSync(process.execPath, [SCRIPT, '--project', PROJECT_ID, '--emulator', firestoreEmulator(), '--apply'],
      { encoding: 'utf8', stdio: 'pipe', env: { ...process.env } }), /needs --confirm/);
    const out = run('--apply', '--confirm', PROJECT_ID);
    assert.match(out, /[1-9][0-9]* clamped/);
    assert.ok((await tsOf('users/clampu1/pantry/olderbad')).name <= Date.now());
  });
});
