// tools/clean-idea-names.js: the pure parts always run; the dry run and the apply need the Firestore emulator (they skip
// without it).
//   firebase emulators:exec --only firestore,functions,auth --project demo-coquina "npm test"
// Never touches a real project: the e2e runs use --project demo-coquina --emulator. Fake names and addresses only.
'use strict';

const { describe, it, before, after } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');

const { decideTarget, kindOf, isEmailDerived, plan, render, shortId, NO_NAME, EMAIL_DERIVED } = require('../tools/clean-idea-names');
const { PROJECT_ID, firestoreEmulator } = require('./helpers');

const SCRIPT = path.join(__dirname, '..', 'tools', 'clean-idea-names.js');

/** The retired app function (coquina-app IdeaLimits.maskedName before #228), for the cases below. */
function maskedName(email) {
  const e = (email ?? '').trim();
  const at = e.indexOf('@');
  const local = [...(at < 0 ? e : e.substring(0, at))];
  if (local.length <= 5) return 'Anon';
  return `${local.slice(0, 2).join('')}...${local.slice(-2).join('')}`;
}

/** The app's core ideas.ts, when a checkout is at hand (COQUINA_CORE_DIR, or web/.core as the web CI clones it). */
function appIdeasTs() {
  for (const dir of [process.env.COQUINA_CORE_DIR, path.join(__dirname, '..', '..', 'web', '.core', 'packages', 'core')].filter(Boolean)) {
    const f = path.join(dir, 'src', 'ideas', 'ideas.ts');
    if (fs.existsSync(f)) return fs.readFileSync(f, 'utf8');
  }
  return null;
}

describe('clean-idea-names guard and rule (pure)', () => {
  it('dry run by default; --apply needs --confirm with the same project; only recipe-14bb2 for real', () => {
    assert.equal(decideTarget([], {}).ok, false);
    assert.equal(decideTarget(['--project', 'demo-coquina'], {}).ok, false);
    assert.equal(decideTarget(['--project', 'life-ring-sos-89408', '--emulator'], {}).ok, false);
    assert.deepEqual(decideTarget(['--project', 'recipe-14bb2'], {}), { ok: true, project: 'recipe-14bb2', emulatorHost: null, real: true, apply: false });
    assert.deepEqual(decideTarget(['--project', 'recipe-14bb2', '--dry-run'], {}).apply, false);
    assert.equal(decideTarget(['--project', 'recipe-14bb2', '--apply'], {}).ok, false);
    assert.equal(decideTarget(['--project', 'recipe-14bb2', '--apply', '--confirm', 'demo-coquina'], {}).ok, false);
    assert.equal(decideTarget(['--project', 'recipe-14bb2', '--confirm', 'recipe-14bb2'], {}).ok, false);
    assert.equal(decideTarget(['--project', 'recipe-14bb2', '--dry-run', '--apply', '--confirm', 'recipe-14bb2'], {}).ok, false);
    assert.equal(decideTarget(['--project', 'recipe-14bb2', '--apply', '--confirm', 'recipe-14bb2'], {}).apply, true);
    assert.equal(decideTarget(['--project', 'recipe-14bb2'], { FIRESTORE_EMULATOR_HOST: '127.0.0.1:8080' }).ok, false);
    const e = decideTarget(['--project', 'demo-coquina', '--emulator', '--apply', '--confirm', 'demo-coquina'], { FIRESTORE_EMULATOR_HOST: '127.0.0.1:9999' });
    assert.deepEqual(e, { ok: true, project: 'demo-coquina', emulatorHost: '127.0.0.1:9999', real: false, apply: true });
  });

  it('every output of the retired maskedName is email-derived', () => {
    for (const email of ['sam.example@example.com', 'fake.user1@example.com', 'abc@example.com', 'abcdef', '', null,
      'éé😀😀zz@example.com', 'ab@x', 'x.y.z.w@example.org']) {
      assert.equal(isEmailDerived(maskedName(email)), true, String(email));
    }
  });

  it('masks, "Anon" and anything with @ go; the neutral label, real names, the seed and blanks stay', () => {
    assert.equal(kindOf('sa...le'), 'mask');
    assert.equal(kindOf(' fa...e1 '), 'mask');
    assert.equal(kindOf('é😀...😀z'), 'mask');
    assert.equal(kindOf('Anon'), 'anon');
    assert.equal(kindOf('someone@example.com'), 'at');
    assert.equal(kindOf('Sam @home'), 'at');
    assert.equal(kindOf(NO_NAME), 'clean');
    assert.equal(kindOf('Sam'), 'name');
    assert.equal(kindOf('Coquina team'), 'name');
    assert.equal(kindOf('Anonymous'), 'name');
    assert.equal(kindOf('Jo...'), 'name');
    assert.equal(kindOf(''), 'blank');
    assert.equal(kindOf('  '), 'blank');
    assert.equal(kindOf(undefined), 'blank');
    assert.equal(kindOf(42), 'blank');
    assert.equal(NO_NAME, 'A Coquina cook');
  });

  it('the mask test is the app\'s (when a coquina-app checkout is found)', (t) => {
    const src = appIdeasTs();
    if (src === null || !src.includes('const EMAIL_DERIVED')) { t.skip('no coquina-app checkout with ideas.ts'); return; }
    assert.ok(src.includes(`const EMAIL_DERIVED = ${EMAIL_DERIVED.toString()};`), 'same regular expression as core ideas.ts');
    assert.ok(/n === 'Anon'/.test(src) && /n\.includes\('@'\)/.test(src));
  });

  it('prints counts and shapes only, never a stored name', () => {
    const docs = [
      { id: 'abcdefghij', firstName: 'sa...le' }, { id: 'klmnopqrst', firstName: 'Anon' },
      { id: 'uvwxyz0123', firstName: 'someone@example.com' }, { id: '4567890abc', firstName: 'Sam' },
      { id: 'defghijklm', firstName: NO_NAME }, { id: 'nopqrstuvw' },
    ];
    const p = plan(docs);
    assert.deepEqual(p.targets, ['abcdefghij', 'klmnopqrst', 'uvwxyz0123']);
    assert.deepEqual(p.counts, { scanned: 6, mask: 1, anon: 1, at: 1, clean: 1, blank: 1, name: 1 });
    const s = render(p, { apply: false, where: 'emulator' });
    assert.match(s, /DRY RUN/);
    assert.match(s, /6 scanned; email-derived firstName: 3 \(1 "xx\.\.\.yy" masks, 1 "Anon", 1 with @\)/);
    assert.match(s, /would set firstName to "A Coquina cook" on 3/);
    for (const v of ['sa...le', 'someone', 'example.com', 'Sam', 'abcdefghij']) assert.ok(!s.includes(v), v);
    assert.equal(shortId('abcdefghij'), 'abcd…');
    const a = render(p, { apply: true, where: 'emulator', written: 3, changedSinceRead: 0, remaining: 0 });
    assert.match(a, /APPLIED/);
    assert.match(a, /set firstName to "A Coquina cook" on 3; 0 changed since/);
    assert.match(a, /after the run: 0 email-derived firstName remaining/);
  });
});

const skip = firestoreEmulator() ? false : 'Firestore emulator not running (use firebase emulators:exec)';

describe('clean-idea-names against the emulator', { skip }, () => {
  let app;
  let db;
  let Timestamp;
  const T = 'cleanNames';
  const id = (k) => `${T}-${k}`;
  const ideaDoc = (firstName, extra = {}) => ({
    title: 'Dark mode', detail: '', uid: `${T}-u`, createdAt: Timestamp.fromMillis(1764000000000), votes: 2, up: 2,
    down: 0, score: 2, status: 'new', hidden: false, moderation: 'approved', moderationReason: '',
    moderatedAt: Timestamp.fromMillis(1764000100000), ...(firstName === undefined ? {} : { firstName }), ...extra,
  });
  const KINDS = ['mask', 'anon', 'at', 'named', 'team', 'clean', 'none'];
  const seedDocs = () => ({
    mask: ideaDoc('fa...e1'),
    anon: ideaDoc('Anon'),
    at: ideaDoc('fake.user@example.com'),
    named: ideaDoc('Sam'),
    team: ideaDoc('Coquina team'),
    clean: ideaDoc(NO_NAME),
    none: ideaDoc(undefined),
  });

  const seed = async () => {
    for (const [k, v] of Object.entries(seedDocs())) await db.doc(`ideas/${id(k)}`).set(v);
    await db.doc(`ideas/${id('mask')}/votes/${T}-voter`).set({ value: 1, at: Timestamp.fromMillis(1764000200000) });
    await db.doc(`ideaPosts/${T}-u`).set({ last: Timestamp.fromMillis(1764000000000) });
  };
  const run = (...extra) => execFileSync(process.execPath, [SCRIPT, '--project', PROJECT_ID, '--emulator', firestoreEmulator(), ...extra], { encoding: 'utf8', env: { ...process.env } });
  const snapshot = async () => {
    const out = {};
    for (const k of KINDS) out[k] = (await db.doc(`ideas/${id(k)}`).get()).data();
    out.vote = (await db.doc(`ideas/${id('mask')}/votes/${T}-voter`).get()).data();
    out.post = (await db.doc(`ideaPosts/${T}-u`).get()).data();
    return out;
  };
  const cleanup = async () => {
    for (const k of KINDS) await db.recursiveDelete(db.doc(`ideas/${id(k)}`));
    await db.doc(`ideaPosts/${T}-u`).delete();
  };

  before(async () => {
    const functionsDir = path.join(__dirname, '..', 'functions');
    const fromFunctions = (m) => require(require.resolve(m, { paths: [functionsDir] }));
    const { initializeApp } = fromFunctions('firebase-admin/app');
    const fs2 = fromFunctions('firebase-admin/firestore');
    Timestamp = fs2.Timestamp;
    app = initializeApp({ projectId: PROJECT_ID }, `clean-idea-names-test-${Date.now()}`);
    db = fs2.getFirestore(app);
    // Other suites may leave ideas behind: start from none of ours.
    const left = await db.collection('ideas').get();
    for (const d of left.docs) await db.recursiveDelete(d.ref);
    await seed();
  });

  after(async () => {
    if (db) await cleanup();
    if (app) await app.delete();
  });

  it('a dry run writes nothing and prints counts and shapes only', async () => {
    const before = await snapshot();
    const out = run();
    assert.match(out, /DRY RUN/);
    assert.match(out, /ideas: 7 scanned; email-derived firstName: 3 \(1 "xx\.\.\.yy" masks, 1 "Anon", 1 with @\)/);
    assert.match(out, /left alone: 1 already "A Coquina cook", 2 other names, 1 blank or missing/);
    for (const v of ['fa...e1', 'fake.user', 'example.com', 'Sam', 'Dark mode', `${T}-u`]) assert.ok(!out.includes(v), v);
    assert.deepEqual(await snapshot(), before);
  });

  it('--dry-run says the same and writes nothing', async () => {
    const before = await snapshot();
    assert.match(run('--dry-run'), /DRY RUN/);
    assert.deepEqual(await snapshot(), before);
  });

  it('apply sets only firstName on the three; everything else, and other collections, untouched; a second run is 0', async () => {
    const before = await snapshot();
    const out = run('--apply', '--confirm', PROJECT_ID);
    assert.match(out, /APPLIED/);
    assert.match(out, /set firstName to "A Coquina cook" on 3; 0 changed since/);
    assert.match(out, /after the run: 0 email-derived firstName remaining/);
    const after = await snapshot();
    for (const k of ['mask', 'anon', 'at']) {
      assert.deepEqual(after[k], { ...before[k], firstName: NO_NAME }, k);
      assert.ok(after[k].createdAt.isEqual(before[k].createdAt) && after[k].moderatedAt.isEqual(before[k].moderatedAt), `${k}: timestamps kept`);
    }
    for (const k of ['named', 'team', 'clean', 'none']) assert.deepEqual(after[k], before[k], k);
    assert.deepEqual(after.vote, before.vote);
    assert.deepEqual(after.post, before.post);
    const again = run('--apply', '--confirm', PROJECT_ID);
    assert.match(again, /email-derived firstName: 0 /);
    assert.match(again, /on 0;/);
    assert.deepEqual(await snapshot(), after);
    assert.match(run(), /email-derived firstName: 0 /);
  });
});
