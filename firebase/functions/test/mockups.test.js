// The mockup gallery's callable (mockups.js) and its pure parts (lib/mockups.js), against an in-memory Firestore and
// bucket: who gets in (owner by verified address, reviewers by ops/mockups reviewerUids, everyone else "not-found"),
// uploads, the list, images, feedback and the approved (locked) state. The emulator run is firebase/test/mockups.test.js.
'use strict';

const { describe, it } = require('node:test');
const assert = require('node:assert/strict');
const lib = require('../lib/mockups');
const { makeMockups, saveMockup, removeMockup } = require('../mockups');

class HttpsError extends Error {
  constructor(code, message) { super(message); this.code = code; }
}

let clock = Date.parse('2026-12-03T12:00:00Z');
const FieldValue = { serverTimestamp: () => new Date((clock += 1000)) };

function fakeDb() {
  const docs = new Map();
  let auto = 0;
  const snap = (path) => {
    const d = docs.get(path);
    return { id: path.split('/').pop(), exists: d !== undefined, data: () => (d ? { ...d } : undefined), get: (k) => d?.[k] };
  };
  const docRef = (path) => ({
    id: path.split('/').pop(), path,
    get: async () => snap(path),
    set: async (d, o) => { docs.set(path, o && o.merge ? { ...(docs.get(path) || {}), ...d } : { ...d }); },
    delete: async () => { docs.delete(path); },
  });
  const collection = (cpath) => {
    const q = { order: null, n: Infinity };
    const api = {
      doc: (id) => docRef(`${cpath}/${id}`),
      add: async (d) => { const id = `auto${++auto}`; docs.set(`${cpath}/${id}`, { ...d }); return { id }; },
      orderBy: (f, dir) => { q.order = [f, dir]; return api; },
      limit: (n) => { q.n = n; return api; },
      get: async () => {
        let rows = [...docs.keys()].filter((p) => p.startsWith(`${cpath}/`) && !p.slice(cpath.length + 1).includes('/')).map(snap);
        if (q.order) {
          const [f, dir] = q.order;
          rows = rows.filter((r) => r.get(f) != null).sort((a, b) => (dir === 'desc' ? -1 : 1) * (lib.millis(a.get(f)) - lib.millis(b.get(f))));
        }
        rows = rows.slice(0, q.n);
        return { docs: rows, empty: rows.length === 0, size: rows.length };
      },
    };
    return api;
  };
  return { docs, collection, doc: docRef };
}

function fakeBucket() {
  const files = new Map();
  return { files, file: (p) => ({
    save: async (bytes, opts) => { files.set(p, { bytes: Buffer.from(bytes), opts }); },
    download: async () => { if (!files.has(p)) { const e = new Error('No such object'); e.code = 404; throw e; } return [files.get(p).bytes]; },
    delete: async () => { files.delete(p); },
  }) };
}

const PNG = Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), Buffer.from('fake png body')]);
const JPG = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.from('fake jpeg body')]);

const OWNER = { uid: 'ownerUid1', token: { email: 'todd@bluegrass.digital', email_verified: true, name: 'Todd Example' } };
const REVIEWER = { uid: 'reviewerUid1', token: { email: 'someone@example.com', email_verified: true, name: 'Riley Example' } };
const STRANGER = { uid: 'strangerUid1', token: { email: 'x@example.com', email_verified: true, name: 'Stranger Danger' } };

function setup({ reviewers = [REVIEWER.uid] } = {}) {
  const db = fakeDb();
  const bucket = fakeBucket();
  const m = makeMockups({ db, bucket, FieldValue });
  db.docs.set('ops/mockups', { reviewerUids: reviewers });
  const as = (who, data) => m.handle({ auth: who, data }, HttpsError);
  return { db, bucket, m, as };
}

async function code(p) {
  try { await p; } catch (e) { return e.code; }
  return 'ok';
}

describe('lib/mockups (pure)', () => {
  it('slugs, entries and ids', () => {
    assert.equal(lib.slug('Plan quick add', 60), 'plan-quick-add');
    assert.equal(lib.slug('Récipes — tab!', 60), 'recipes-tab');
    assert.equal(lib.slug('  ', 60), '');
    const e = lib.entryOf({ screen: 'Recipes tab', version: 2, notes: 'a\r\n\r\n\r\n\r\nb\u0007' });
    assert.equal(e.ok, true);
    assert.deepEqual(e.entry, { id: 'recipes-tab--2', screenId: 'recipes-tab', screen: 'Recipes tab', versionId: '2', version: '2',
      title: 'Recipes tab 2', notes: 'a\n\nb' });
    assert.equal(lib.entryOf({ screen: 'X' }).ok, false);
    assert.equal(lib.entryOf({ version: 'v1' }).ok, false);
    assert.equal(lib.entryOf({ screen: '!!!', version: 'v1' }).ok, false);
    assert.equal(lib.entryOf(null).ok, false);
    assert.equal(lib.isMockupId('recipes-tab--v1'), true);
    assert.equal(lib.isMockupId('../x--v1'), false);
    assert.equal(lib.isMockupId('recipes-tab'), false);
    assert.equal(lib.isScreenId('recipes-tab'), true);
    assert.equal(lib.isScreenId('Recipes tab'), false);
    assert.equal(lib.storagePath(e.entry, 'image/png'), 'mockups/recipes-tab/2.png');
  });

  it('images are recognized by their bytes, not their names', () => {
    assert.equal(lib.sniffMime(PNG), 'image/png');
    assert.equal(lib.sniffMime(JPG), 'image/jpeg');
    assert.equal(lib.sniffMime(Buffer.from('RIFF\0\0\0\0WEBPVP8 ')), 'image/webp');
    assert.equal(lib.sniffMime(Buffer.from('<svg onload=alert(1)>')), null);
    assert.equal(lib.imageProblem(Buffer.alloc(0)), 'The image is empty.');
    assert.match(lib.imageProblem(Buffer.from('GIF89a')), /PNG, JPEG or WebP/);
    assert.match(lib.imageProblem(Buffer.concat([PNG, Buffer.alloc(lib.MOCKUPS.maxImageBytes)])), /over 3 MB/);
  });

  it('first names come from the signed-in display name only', () => {
    assert.equal(lib.firstNameOf({ name: 'Todd Example' }), 'Todd');
    assert.equal(lib.firstNameOf({ name: '  José  María ' }), 'José');
    assert.equal(lib.firstNameOf({ name: '<script>' }), 'script');
    assert.equal(lib.firstNameOf({}), null);
    assert.equal(lib.nameFor({}, 'owner'), 'Owner');
    assert.equal(lib.nameFor({}, 'reviewer'), 'Reviewer');
  });

  it('roles: owner by verified address, reviewers by uid, nobody else', () => {
    const cfg = { reviewerUids: [REVIEWER.uid] };
    assert.equal(lib.roleOf(OWNER, cfg), 'owner');
    assert.equal(lib.roleOf(OWNER, null), 'owner');
    assert.equal(lib.roleOf({ ...OWNER, token: { ...OWNER.token, email_verified: false } }, cfg), null);
    assert.equal(lib.roleOf(REVIEWER, cfg), 'reviewer');
    assert.equal(lib.roleOf(REVIEWER, null), null);
    assert.equal(lib.roleOf(STRANGER, cfg), null);
    assert.equal(lib.roleOf(null, cfg), null);
    assert.equal(lib.roleOf({ uid: '' }, { reviewerUids: [''] }), null);
  });

  it('feedback requests and reviewer lists', () => {
    assert.deepEqual(lib.feedbackOf({ id: 'a--v1', verdict: 'good' }), { ok: true, feedback: { mockupId: 'a--v1', verdict: 'good', comment: '' } });
    assert.equal(lib.feedbackOf({ id: 'a--v1', verdict: 'meh' }).ok, false);
    assert.equal(lib.feedbackOf({ id: 'a--v1', comment: '   ' }).ok, false);
    assert.equal(lib.feedbackOf({ id: 'a--v1', comment: ' bigger button ' }).feedback.comment, 'bigger button');
    assert.equal(lib.feedbackOf({ id: 'nope', verdict: 'good' }).ok, false);
    assert.equal(lib.feedbackOf({ id: 'a--v1', comment: 'x'.repeat(5000) }).feedback.comment.length, 1000);
    assert.deepEqual(lib.reviewersAfter(['a'], 'b', 'add'), ['a', 'b']);
    assert.deepEqual(lib.reviewersAfter(['a', 'b'], 'b', 'add'), ['a', 'b']);
    assert.deepEqual(lib.reviewersAfter(['a', 'b'], 'a', 'remove'), ['b']);
    assert.throws(() => lib.reviewersAfter(Array.from({ length: 10 }, (_, i) => `u${i}`), 'new', 'add'), /At most 10/);
  });
});

describe('mockupReview callable', () => {
  it('signed out, strangers and an unverified owner address all get "not-found"', async () => {
    const { as } = setup();
    assert.equal(await code(as(null, { step: 'list' })), 'not-found');
    assert.equal(await code(as(STRANGER, { step: 'list' })), 'not-found');
    assert.equal(await code(as({ ...OWNER, token: { ...OWNER.token, email_verified: false } }, { step: 'list' })), 'not-found');
    assert.equal(await code(as(STRANGER, { step: 'image', id: 'a--v1' })), 'not-found');
    assert.equal(await code(as(STRANGER, { step: 'feedback', id: 'a--v1', verdict: 'good' })), 'not-found');
  });

  it('a reviewer gets in only while their uid is in ops/mockups', async () => {
    const { as, db } = setup();
    assert.equal((await as(REVIEWER, { step: 'list' })).role, 'reviewer');
    db.docs.set('ops/mockups', { reviewerUids: [] });
    assert.equal(await code(as(REVIEWER, { step: 'list' })), 'not-found');
    db.docs.delete('ops/mockups');
    assert.equal(await code(as(REVIEWER, { step: 'list' })), 'not-found');
    assert.equal((await as(OWNER, { step: 'list' })).role, 'owner', 'the owner needs no config doc');
  });

  it('the owner uploads; reviewers cannot; the list has screens, versions (newest first) and the image', async () => {
    const { as, bucket } = setup();
    const up = (over) => as(OWNER, { step: 'upload', screen: 'Recipes tab', version: 'v1', data: PNG.toString('base64'), ...over });
    assert.equal(await code(as(REVIEWER, { step: 'upload', screen: 'Recipes tab', version: 'v1', data: PNG.toString('base64') })), 'permission-denied');
    assert.equal(await code(up({ data: Buffer.from('not an image').toString('base64') })), 'invalid-argument');
    assert.equal(await code(up({ screen: '' })), 'invalid-argument');
    assert.deepEqual(await up(), { ok: true, id: 'recipes-tab--v1', replaced: false, reopened: false });
    await up({ version: 'v2', notes: 'Bigger cards' });
    await up({ screen: 'Plan quick add', version: 'v1', data: JPG.toString('base64') });
    assert.ok(bucket.files.has('mockups/recipes-tab/v1.png'));
    assert.ok(bucket.files.has('mockups/plan-quick-add/v1.jpg'));
    assert.equal(bucket.files.get('mockups/recipes-tab/v1.png').opts.contentType, 'image/png');

    const l = await as(REVIEWER, { step: 'list' });
    assert.deepEqual(l.screens.map((s) => [s.id, s.title, s.status]).sort(), [['plan-quick-add', 'Plan quick add', 'open'], ['recipes-tab', 'Recipes tab', 'open']]);
    assert.deepEqual(l.versions.map((v) => v.id), ['plan-quick-add--v1', 'recipes-tab--v2', 'recipes-tab--v1']);
    const v2 = l.versions.find((v) => v.id === 'recipes-tab--v2');
    assert.equal(v2.notes, 'Bigger cards');
    assert.equal(v2.uploadedBy, 'Todd');
    assert.equal(v2.mime, 'image/png');
    assert.ok(!('path' in v2), 'no storage path goes out');
    assert.equal(l.me.firstName, 'Riley');

    const img = await as(REVIEWER, { step: 'image', id: 'recipes-tab--v1' });
    assert.equal(img.mime, 'image/png');
    assert.deepEqual(Buffer.from(img.data, 'base64'), PNG);
    assert.equal(await code(as(REVIEWER, { step: 'image', id: 'nope--v9' })), 'not-found');
    assert.equal(await code(as(REVIEWER, { step: 'image', id: '../../users' })), 'invalid-argument');
  });

  it('a re-upload of the same version replaces it (another type leaves no old object)', async () => {
    const { as, bucket } = setup();
    await as(OWNER, { step: 'upload', screen: 'Recipes tab', version: 'v1', data: PNG.toString('base64') });
    const r = await as(OWNER, { step: 'upload', screen: 'Recipes tab', version: 'v1', data: JPG.toString('base64') });
    assert.equal(r.replaced, true);
    assert.deepEqual([...bucket.files.keys()], ['mockups/recipes-tab/v1.jpg']);
  });

  it('feedback: who said what and when, first names only; mine is marked', async () => {
    const { as, db } = setup();
    await as(OWNER, { step: 'upload', screen: 'Recipes tab', version: 'v1', data: PNG.toString('base64') });
    const a = await as(REVIEWER, { step: 'feedback', id: 'recipes-tab--v1', verdict: 'change', comment: 'Make the + bigger' });
    assert.equal(a.feedback.firstName, 'Riley');
    assert.equal(a.feedback.verdict, 'change');
    assert.equal(a.feedback.mine, true);
    assert.ok(a.feedback.at);
    await as(OWNER, { step: 'feedback', id: 'recipes-tab--v1', verdict: 'good' });
    assert.equal(await code(as(REVIEWER, { step: 'feedback', id: 'recipes-tab--v1', verdict: 'nope' })), 'invalid-argument');
    assert.equal(await code(as(REVIEWER, { step: 'feedback', id: 'recipes-tab--v9', verdict: 'good' })), 'not-found');
    const stored = [...db.docs.entries()].filter(([p]) => p.startsWith('ops/mockups/feedback/')).map(([, d]) => d);
    assert.equal(stored.length, 2);
    assert.deepEqual(stored.map((d) => d.uid).sort(), [OWNER.uid, REVIEWER.uid].sort());
    assert.ok(stored.every((d) => !('email' in d)), 'no email kept');

    const l = await as(OWNER, { step: 'list' });
    assert.deepEqual(l.feedback.map((f) => [f.firstName, f.verdict, f.comment, f.mine]),
      [['Todd', 'good', '', true], ['Riley', 'change', 'Make the + bigger', false]]);
    assert.ok(l.feedback.every((f) => !('uid' in f)), 'no uid goes out');
  });

  it('approved locks the screen; only the owner approves; a new version reopens it', async () => {
    const { as } = setup();
    await as(OWNER, { step: 'upload', screen: 'Recipes tab', version: 'v1', data: PNG.toString('base64') });
    assert.equal(await code(as(REVIEWER, { step: 'status', screen: 'recipes-tab', status: 'approved' })), 'permission-denied');
    assert.equal(await code(as(OWNER, { step: 'status', screen: 'nope', status: 'approved' })), 'not-found');
    assert.equal(await code(as(OWNER, { step: 'status', screen: 'recipes-tab', status: 'done' })), 'invalid-argument');
    const s = await as(OWNER, { step: 'status', screen: 'recipes-tab', status: 'approved' });
    assert.equal(s.screen.status, 'approved');
    assert.equal(s.screen.statusBy, 'Todd');
    assert.equal(await code(as(REVIEWER, { step: 'feedback', id: 'recipes-tab--v1', verdict: 'good' })), 'failed-precondition');
    assert.equal((await as(REVIEWER, { step: 'list' })).screens[0].status, 'approved');
    const r = await as(OWNER, { step: 'upload', screen: 'Recipes tab', version: 'v2', data: PNG.toString('base64') });
    assert.equal(r.reopened, true);
    assert.equal((await as(REVIEWER, { step: 'list' })).screens[0].status, 'open');
    await as(OWNER, { step: 'status', screen: 'recipes-tab', status: 'approved' });
    await as(OWNER, { step: 'status', screen: 'recipes-tab', status: 'open' });
    assert.equal((await as(REVIEWER, { step: 'feedback', id: 'recipes-tab--v2', verdict: 'good' })).ok, true);
  });

  it('unknown steps are refused; the upload tool helpers save and remove', async () => {
    const { as, db, bucket } = setup();
    assert.equal(await code(as(OWNER, { step: 'drop' })), 'invalid-argument');
    const e = lib.entryOf({ screen: 'Cook mode', version: 'v1' }).entry;
    await assert.rejects(saveMockup({ db, bucket, FieldValue }, e, Buffer.from('nope')), /PNG, JPEG or WebP/);
    const r = await saveMockup({ db, bucket, FieldValue }, e, PNG, { by: 'Todd' });
    assert.equal(r.path, 'mockups/cook-mode/v1.png');
    assert.deepEqual(await removeMockup({ db, bucket }, 'cook-mode--v1'), { removed: true });
    assert.equal(bucket.files.size, 0);
    assert.deepEqual(await removeMockup({ db, bucket }, 'cook-mode--v1'), { removed: false });
    await assert.rejects(removeMockup({ db, bucket }, '../x'), /Not a mockup id/);
  });
});
