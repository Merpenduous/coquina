// tools/migrate-brand-field.js and its rule (tools/lib/pantry-note-split.js): the pure parts always run, including the
// parity cases shared with the phone (coquina-app packages/core/test/pantry/brand.test.ts NOTE_CASES); the dry run and
// the apply need the Firestore emulator (they skip without it).
//   firebase emulators:exec --only firestore,functions,auth --project demo-coquina "npm test"
// Never touches a real project: the e2e runs use --project demo-coquina --emulator.
'use strict';

const { describe, it, before, after } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');

const { decideTarget, planPantryDoc, planAccount, renderCounts, updateData } = require('../tools/migrate-brand-field');
const { KNOWN_BRANDS, knownBrandSet, detailsFromNote, looksLikeBrand } = require('../tools/lib/pantry-note-split');
const { PROJECT_ID, firestoreEmulator } = require('./helpers');

const SCRIPT = path.join(__dirname, '..', 'tools', 'migrate-brand-field.js');

// The phone's cases, word for word (coquina-app test/pantry/brand.test.ts NOTE_CASES): keep the two in step.
const NOTE_CASES = [
  ["8 oz pack · Lawry's", { brand: "Lawry's", quantity: '8 oz', note: null }],
  ['500 g pack · Hacendado', { brand: 'Hacendado', quantity: '500 g', note: null }],
  ['1.5 l pack · Great Value', { brand: 'Great Value', quantity: '1.5 l', note: null }],
  ['1.7 oz pack', { brand: null, quantity: '1.7 oz', note: null }],
  ['2 lb pack', { brand: null, quantity: '2 lb', note: null }],
  ["Lawry's", { brand: "Lawry's", quantity: null, note: null }],
  ['mccormick', { brand: 'mccormick', quantity: null, note: null }],
  ['16 oz pack · use by Thu · McCormick', { brand: 'McCormick', quantity: '16 oz', note: 'use by Thu' }],
  ['8 oz pack · use by Thu', { brand: null, quantity: '8 oz', note: 'use by Thu' }],
  ['8 oz pack · Opened Monday 3rd', { brand: null, quantity: '8 oz', note: 'Opened Monday 3rd' }],
  ["opened · Lawry's", { brand: "Lawry's", quantity: null, note: 'opened' }],
  ['Hacendado', null],
  ['Opened', null],
  ['use by Thu', null],
  ['opened · Hacendado', null],
  ['Costco size, opened.', null],
  ['8 ounces', null],
  ['', null],
  [null, null],
];

/** The app's core, when a checkout is at hand (COQUINA_CORE_DIR, or web/.core as the web CI clones it). */
function appBrandTs() {
  for (const dir of [process.env.COQUINA_CORE_DIR, path.join(__dirname, '..', '..', 'web', '.core', 'packages', 'core')].filter(Boolean)) {
    const f = path.join(dir, 'src', 'pantry', 'brand.ts');
    if (fs.existsSync(f)) return fs.readFileSync(f, 'utf8');
  }
  return null;
}

describe('the note split (pure, same rule as the phone)', () => {
  it('every phone case gives the same brand / size / note', () => {
    const known = knownBrandSet();
    for (const [note, want] of NOTE_CASES) assert.deepEqual([note, detailsFromNote(note, known)], [note, want]);
  });

  it('brands the account already has count as known; brand looks', () => {
    assert.deepEqual(detailsFromNote('Hacendado', knownBrandSet(['Hacendado'])), { brand: 'Hacendado', quantity: null, note: null });
    assert.equal(looksLikeBrand("Frank's RedHot"), true);
    assert.equal(looksLikeBrand('use by Thu'), false);
  });

  it('the known brands are the app\'s list (when a coquina-app checkout is found)', (t) => {
    const src = appBrandTs();
    if (src === null || !src.includes('export const KNOWN_BRANDS')) { t.skip('no coquina-app checkout with brand.ts'); return; }
    const start = src.indexOf('[', src.indexOf('export const KNOWN_BRANDS'));
    const end = src.indexOf('];', start);
    const theirs = new Function(`return ${src.slice(start, end + 1)};`)();
    assert.deepEqual([...KNOWN_BRANDS], theirs);
  });
});

describe('migrate-brand-field guard and plan (pure)', () => {
  it('dry run by default; --apply needs --confirm with the same project; only recipe-14bb2 for real', () => {
    assert.equal(decideTarget([], {}).ok, false);
    assert.equal(decideTarget(['--project', 'demo-coquina'], {}).ok, false);
    assert.equal(decideTarget(['--project', 'life-ring-sos-89408', '--emulator'], {}).ok, false);
    assert.deepEqual(decideTarget(['--project', 'recipe-14bb2'], {}), { ok: true, project: 'recipe-14bb2', emulatorHost: null, real: true, apply: false });
    assert.equal(decideTarget(['--project', 'recipe-14bb2', '--apply'], {}).ok, false);
    assert.equal(decideTarget(['--project', 'recipe-14bb2', '--apply', '--confirm', 'demo-coquina'], {}).ok, false);
    assert.equal(decideTarget(['--project', 'recipe-14bb2', '--confirm', 'recipe-14bb2'], {}).ok, false);
    assert.equal(decideTarget(['--project', 'recipe-14bb2', '--apply', '--confirm', 'recipe-14bb2'], {}).apply, true);
    assert.equal(decideTarget(['--project', 'recipe-14bb2'], { FIRESTORE_EMULATOR_HOST: '127.0.0.1:8080' }).ok, false);
    const e = decideTarget(['--project', 'demo-coquina', '--emulator', '--apply', '--confirm', 'demo-coquina'], { FIRESTORE_EMULATOR_HOST: '127.0.0.1:9999' });
    assert.deepEqual(e, { ok: true, project: 'demo-coquina', emulatorHost: '127.0.0.1:9999', real: false, apply: true });
  });

  it('writes brand, quantity and the cleaned note with stamps past the old ones; nothing else', () => {
    const known = knownBrandSet();
    const p = planPantryDoc({ name: 'Seasoned salt', note: "8 oz pack · Lawry's", level: 'FULL', _ts: { note: 5000, name: 10 } }, known, 1000);
    assert.deepEqual(p, { kind: 'change', write: { brand: "Lawry's", quantity: '8 oz', note: null, _ts: { brand: 1000, quantity: 1000, note: 5001 } } });
    assert.deepEqual(updateData(p.write, 'SERVER'), { brand: "Lawry's", quantity: '8 oz', note: null, '_ts.brand': 1000, '_ts.quantity': 1000, '_ts.note': 5001, _m: 'SERVER' });
    assert.equal(planPantryDoc({ note: 'Opened' }, known, 1).kind, 'ambiguous');
    assert.equal(planPantryDoc({ note: "8 oz pack · Lawry's", brand: "Lawry's" }, known, 1).kind, 'already');
    assert.equal(planPantryDoc({ note: '8 oz pack', quantity: '8 oz' }, known, 1).kind, 'already');
    assert.equal(planPantryDoc({ name: 'x' }, known, 1).kind, 'noNote');
    assert.equal(planPantryDoc({ note: "Lawry's", isDeleted: true }, known, 1).kind, 'deleted');
  });

  it('an account\'s own brands are known for its brand-only notes', () => {
    const plans = planAccount([{ id: 'a', data: { note: 'Hacendado' } }, { id: 'b', data: { note: 'x', brand: 'Hacendado' } }], 1);
    assert.deepEqual(plans.map((p) => p.kind), ['change', 'already']);
  });

  it('prints counts only', () => {
    const c = { scanned: 4, change: 2, ambiguous: 1, already: 1, noNote: 0, deleted: 0 };
    const s = renderCounts(c, { scanned: 3 }, { apply: false, where: 'emulator' });
    assert.match(s, /DRY RUN/);
    assert.match(s, /4 scanned, 2 would change, 1 left alone as ambiguous, 1 already moved/);
  });
});

const skip = firestoreEmulator() ? false : 'Firestore emulator not running (use firebase emulators:exec)';

describe('migrate-brand-field against the emulator', { skip }, () => {
  let app;
  let db;
  const U = 'brandMigrateUser1';

  const seed = async () => {
    const col = db.collection(`users/${U}/pantry`);
    for (const d of await col.listDocuments()) await d.delete();
    await col.doc('scanner').set({ name: 'Seasoned salt', note: "8 oz pack · Lawry's", level: 'FULL', _ts: { name: 1, note: 1, level: 1 } });
    await col.doc('brandOnly').set({ name: 'Paprika', note: 'McCormick', level: 'HALF', _ts: { name: 1, note: 1 } });
    await col.doc('ambiguous').set({ name: 'Cumin', note: 'use by Thu', _ts: { note: 1 } });
    await col.doc('done').set({ name: 'Pepper', note: 'top shelf', brand: 'Badia', quantity: '2 oz', _ts: { brand: 9, quantity: 9 } });
    await db.doc(`users/${U}/grocery/g1`).set({ name: 'Salt', key: 'salt', _ts: { name: 1 } });
  };
  const run = (...extra) => execFileSync(process.execPath, [SCRIPT, '--project', PROJECT_ID, '--emulator', firestoreEmulator(), ...extra], { encoding: 'utf8', env: { ...process.env } });
  const snapshot = async () => Object.fromEntries((await db.collection(`users/${U}/pantry`).get()).docs.map((d) => [d.id, d.data()]));

  before(async () => {
    const functionsDir = path.join(__dirname, '..', 'functions');
    const fromFunctions = (id) => require(require.resolve(id, { paths: [functionsDir] }));
    const { initializeApp } = fromFunctions('firebase-admin/app');
    const { getFirestore } = fromFunctions('firebase-admin/firestore');
    app = initializeApp({ projectId: PROJECT_ID }, `brand-migrate-test-${Date.now()}`);
    db = getFirestore(app);
    await seed();
  });

  after(async () => {
    if (db) {
      for (const d of await db.collection(`users/${U}/pantry`).listDocuments()) await d.delete();
      await db.doc(`users/${U}/grocery/g1`).delete();
    }
    if (app) await app.delete();
  });

  it('a dry run writes nothing and prints counts only', async () => {
    const before = await snapshot();
    const out = run();
    assert.match(out, /DRY RUN/);
    assert.match(out, /pantry \(users\/\*\/pantry\): 4 scanned, 2 would change, 1 left alone as ambiguous, 1 already moved/);
    assert.match(out, /grocery .*: 1 scanned, 0 would change/);
    assert.ok(!out.includes("Lawry's") && !out.includes(U) && !out.includes('use by Thu'), 'never prints names, notes or uids');
    assert.deepEqual(await snapshot(), before);
  });

  it('apply moves brand and size as a phone edit would; a second apply changes nothing', async () => {
    const out = run('--apply', '--confirm', PROJECT_ID);
    assert.match(out, /APPLIED/);
    assert.match(out, /2 changed/);
    const after = await snapshot();
    assert.equal(after.scanner.brand, "Lawry's");
    assert.equal(after.scanner.quantity, '8 oz');
    assert.equal(after.scanner.note, null);
    assert.equal(after.scanner.name, 'Seasoned salt');
    assert.equal(after.scanner.level, 'FULL');
    assert.ok(after.scanner._ts.brand > 1 && after.scanner._ts.note > 1 && after.scanner._ts.quantity > 1);
    assert.equal(after.scanner._ts.name, 1, 'other stamps untouched');
    assert.ok(after.scanner._m, '_m stamped for delta sync');
    assert.deepEqual([after.brandOnly.brand, after.brandOnly.note, after.brandOnly.quantity], ['McCormick', null, undefined]);
    assert.equal(after.ambiguous.note, 'use by Thu');
    assert.equal(after.ambiguous.brand, undefined);
    assert.deepEqual(after.done, { name: 'Pepper', note: 'top shelf', brand: 'Badia', quantity: '2 oz', _ts: { brand: 9, quantity: 9 } });
    const again = run('--apply', '--confirm', PROJECT_ID);
    assert.match(again, /0 changed/);
    assert.deepEqual(await snapshot(), after);
  });
});
