// The mockup gallery end to end (functions/mockups.js, tools/mockups-upload.js, tools/mockups-reviewers.js):
//   firebase emulators:exec --only firestore,functions,auth,storage --project demo-coquina "npm test"
// The pure tool parts always run. Against the emulators: the sample fixtures (test/fixtures/mockups: generic "Sample"
// pictures, never uploaded anywhere real) go up with the upload tool, a reviewer is added with the reviewers tool, and
// the deployed mockupReview callable answers the owner and the reviewer and says "not-found" to anyone else. No client
// can read ops/mockups/* or Storage mockups/* through the rules (that is why no rules change was needed).
'use strict';

const { describe, it, before, after } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const { initializeTestEnvironment, assertFails } = require('@firebase/rules-unit-testing');
const { doc, getDoc, setLogLevel } = require('firebase/firestore');
const { ref, getBytes, uploadBytes } = require('firebase/storage');

setLogLevel('silent');
const { PROJECT_ID, RULES, firestoreEmulator, storageEmulator, authEmulator, callCallable, functionsReachable } = require('./helpers');
const { decideTarget, readManifest } = require('../tools/mockups-upload');
const { decideCommand } = require('../tools/mockups-reviewers');

const FIXTURES = path.join(__dirname, 'fixtures', 'mockups');
const UPLOAD = path.join(__dirname, '..', 'tools', 'mockups-upload.js');
const REVIEWERS = path.join(__dirname, '..', 'tools', 'mockups-reviewers.js');
const STORAGE_RULES = fs.readFileSync(path.join(__dirname, '..', 'storage.rules'), 'utf8');

describe('mockup tools (pure)', () => {
  it('real runs take only recipe-14bb2, writes need --confirm, emulator runs take a demo-* id', () => {
    assert.equal(decideTarget([], {}).ok, false);
    assert.equal(decideTarget(['f', '--project', 'some-other'], {}).ok, false);
    assert.equal(decideTarget(['f', '--project', 'life-ring-sos-89408', '--emulator'], {}).ok, false);
    assert.equal(decideTarget(['f', '--project', 'recipe-14bb2', '--write'], {}).ok, false);
    assert.equal(decideTarget(['f', '--project', 'recipe-14bb2', '--confirm', 'recipe-14bb2'], {}).ok, false);
    assert.equal(decideTarget(['f', '--project', 'recipe-14bb2'], { FIRESTORE_EMULATOR_HOST: 'x:1' }).ok, false);
    const real = decideTarget(['folder', '--project', 'recipe-14bb2', '--write', '--confirm', 'recipe-14bb2'], {});
    assert.deepEqual([real.ok, real.real, real.write, real.positional, real.bucket], [true, true, true, ['folder'], 'recipe-14bb2.firebasestorage.app']);
    const emu = decideTarget(['--emulator', '--project', 'demo-coquina', 'folder'], { FIRESTORE_EMULATOR_HOST: '127.0.0.1:8181' });
    assert.deepEqual([emu.ok, emu.real, emu.write, emu.positional, emu.emulator.firestore], [true, false, false, ['folder'], '127.0.0.1:8181']);
    assert.deepEqual(decideTarget(['--remove', 'a--v1', '--project', 'recipe-14bb2'], {}, { valueFlags: ['--remove'] }).positional, []);
    assert.deepEqual(decideCommand(['add', 'Someone@Example.com']), { ok: true, cmd: 'add', email: 'someone@example.com' });
    assert.equal(decideCommand(['add']).ok, false);
    assert.equal(decideCommand(['drop', 'a@b.co']).ok, false);
    assert.equal(decideCommand(['list']).ok, true);
  });

  it('reads the sample manifest; refuses files outside the folder, non-images and duplicates', () => {
    const r = readManifest(FIXTURES);
    assert.deepEqual(r.problems, []);
    assert.deepEqual(r.items.map((i) => [i.entry.id, i.mime]),
      [['sample-list--v1', 'image/png'], ['sample-list--v2', 'image/png'], ['sample-form--v1', 'image/png']]);
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'mockups-'));
    fs.copyFileSync(path.join(FIXTURES, 'sample-form-v1.png'), path.join(dir, 'ok.png'));
    fs.writeFileSync(path.join(dir, 'fake.png'), '<svg/>');
    fs.writeFileSync(path.join(dir, 'mockups.json'), JSON.stringify([
      { screen: 'A', version: 'v1', file: 'ok.png' },
      { screen: 'A', version: 'v1', file: 'ok.png' },
      { screen: 'B', version: 'v1', file: '../outside.png' },
      { screen: 'C', version: 'v1', file: 'fake.png' },
      { screen: 'D', file: 'ok.png' },
    ]));
    const bad = readManifest(dir);
    assert.deepEqual(bad.items.map((i) => i.entry.id), ['a--v1']);
    assert.equal(bad.problems.length, 4);
    assert.match(bad.problems.join('\n'), /listed twice[\s\S]*inside the folder[\s\S]*PNG, JPEG or WebP[\s\S]*needs a "version"/);
    assert.match(readManifest(path.join(dir, 'nope')).problems[0], /no such file/);
    fs.rmSync(dir, { recursive: true, force: true });
  });
});

const skip = firestoreEmulator() && storageEmulator() && authEmulator() ? false
  : 'Firestore/Storage/Auth/Functions emulators not running (use firebase emulators:exec)';

function b64url(obj) {
  return Buffer.from(JSON.stringify(obj)).toString('base64url');
}
/** Unsigned id token with a display name (the functions emulator decodes it without verifying). */
function token({ uid, email, name }) {
  const now = Math.floor(Date.now() / 1000);
  return `${b64url({ alg: 'none', typ: 'JWT' })}.${b64url({ iss: `https://securetoken.google.com/${PROJECT_ID}`, aud: PROJECT_ID,
    sub: uid, user_id: uid, iat: now, exp: now + 3600, auth_time: now, firebase: { sign_in_provider: 'google.com' },
    email, email_verified: true, name })}.`;
}

describe('mockup gallery end to end (emulators)', { skip }, () => {
  let env;
  let admin;
  let reviewerUid;
  const OWNER = { uid: 'mkOwner', email: 'todd@bluegrass.digital', name: 'Todd Example' };
  const STRANGER = { uid: 'mkStranger', email: 'stranger@example.com', name: 'Sam Stranger' };
  const run = (script, args) => execFileSync(process.execPath, [script, ...args, '--project', PROJECT_ID, '--emulator'],
    { encoding: 'utf8', env: process.env });
  const as = (who, data) => callCallable('mockupReview', data, { idToken: token(who) });

  before(async () => {
    const [host, port] = firestoreEmulator().split(':');
    const [shost, sport] = storageEmulator().split(':');
    env = await initializeTestEnvironment({ projectId: PROJECT_ID, firestore: { rules: RULES, host, port: Number(port) },
      storage: { rules: STORAGE_RULES, host: shost, port: Number(sport) } });
    const fnDir = path.join(__dirname, '..', 'functions');
    const need = (id) => require(require.resolve(id, { paths: [fnDir] }));
    const app = need('firebase-admin/app').initializeApp({ projectId: PROJECT_ID, storageBucket: `${PROJECT_ID}.appspot.com` }, `mockups-test-${Date.now()}`);
    admin = { db: need('firebase-admin/firestore').getFirestore(app), auth: need('firebase-admin/auth').getAuth(app) };
    await admin.db.recursiveDelete(admin.db.doc('ops/mockups'));
    const email = `mk-reviewer-${Date.now()}@example.com`;
    reviewerUid = (await admin.auth.createUser({ email, displayName: 'Riley Example' })).uid;
    // The reviewers tool, as Todd runs it: dry run first (nothing written), then for real.
    assert.match(run(REVIEWERS, ['add', email]), /DRY RUN: would add Riley/);
    assert.equal((await admin.db.doc('ops/mockups').get()).exists, false);
    assert.match(run(REVIEWERS, ['add', email, '--write', '--confirm', PROJECT_ID]), /Added Riley\. 1 reviewer/);
    assert.match(run(REVIEWERS, ['list']), /1 reviewer besides the owner: Riley\./);
    // The upload tool with the sample fixtures.
    assert.match(run(UPLOAD, [FIXTURES]), /DRY RUN[\s\S]*sample-list--v2/);
    assert.match(run(UPLOAD, [FIXTURES, '--write', '--confirm', PROJECT_ID]), /added sample-list--v1[\s\S]*added sample-form--v1/);
  });

  after(async () => {
    if (admin) await admin.db.recursiveDelete(admin.db.doc('ops/mockups')).catch(() => {});
    if (env) await env.cleanup();
  });

  it('the owner and the named reviewer get the gallery; everyone else gets not-found', async () => {
    assert.ok(await functionsReachable(), 'functions emulator answers');
    const o = await as(OWNER, { step: 'list' });
    assert.equal(o.status, 200, JSON.stringify(o.body));
    assert.equal(o.body.result.role, 'owner');
    assert.deepEqual(o.body.result.versions.map((v) => v.id).sort(), ['sample-form--v1', 'sample-list--v1', 'sample-list--v2']);
    const r = await as({ uid: reviewerUid, email: 'whatever@example.com', name: 'Riley Example' }, { step: 'list' });
    assert.equal(r.body.result.role, 'reviewer');
    assert.equal(r.body.result.me.firstName, 'Riley');
    const s = await as(STRANGER, { step: 'list' });
    assert.equal(s.status, 404);
    assert.equal(s.body.error.status, 'NOT_FOUND');
    const anon = await callCallable('mockupReview', { step: 'list' }, null);
    assert.equal(anon.body.error.status, 'NOT_FOUND');
    const unverified = await callCallable('mockupReview', { step: 'list' }, { uid: 'mkX', email: OWNER.email, emailVerified: false });
    assert.equal(unverified.body.error.status, 'NOT_FOUND');
  });

  it('images, feedback and approval through the callable', async () => {
    const riley = { uid: reviewerUid, email: 'whatever@example.com', name: 'Riley Example' };
    const img = await as(riley, { step: 'image', id: 'sample-list--v2' });
    assert.deepEqual(Buffer.from(img.body.result.data, 'base64'), fs.readFileSync(path.join(FIXTURES, 'sample-list-v2.png')));
    const f = await as(riley, { step: 'feedback', id: 'sample-list--v2', verdict: 'change', comment: 'Cards a bit shorter' });
    assert.equal(f.body.result.feedback.firstName, 'Riley');
    assert.equal((await as(riley, { step: 'status', screen: 'sample-list', status: 'approved' })).body.error.status, 'PERMISSION_DENIED');
    assert.equal((await as(OWNER, { step: 'status', screen: 'sample-list', status: 'approved' })).body.result.screen.status, 'approved');
    assert.equal((await as(riley, { step: 'feedback', id: 'sample-list--v2', verdict: 'good' })).body.error.status, 'FAILED_PRECONDITION');
    const l = (await as(OWNER, { step: 'list' })).body.result;
    assert.deepEqual(l.feedback.map((x) => [x.firstName, x.verdict, x.comment, x.mine]), [['Riley', 'change', 'Cards a bit shorter', false]]);
    assert.equal(l.screens.find((x) => x.id === 'sample-list').statusBy, 'Todd');
    // Removing a version with the tool takes its image down.
    assert.match(run(UPLOAD, ['--remove', 'sample-form--v1', '--write', '--confirm', PROJECT_ID]), /Removed sample-form--v1/);
    assert.equal((await as(OWNER, { step: 'image', id: 'sample-form--v1' })).body.error.status, 'NOT_FOUND');
  });

  it('no client reads ops/mockups/* or Storage mockups/*, not even the owner (no rule matches them)', async () => {
    const todd = env.authenticatedContext('mkOwner', { email: OWNER.email, email_verified: true });
    const riley = env.authenticatedContext(reviewerUid, { email: 'whatever@example.com', email_verified: true });
    for (const ctx of [todd, riley]) {
      await assertFails(getDoc(doc(ctx.firestore(), 'ops/mockups')));
      await assertFails(getDoc(doc(ctx.firestore(), 'ops/mockups/versions/sample-list--v1')));
      await assertFails(getBytes(ref(ctx.storage(), 'mockups/sample-list/v1.png')));
      await assertFails(uploadBytes(ref(ctx.storage(), 'mockups/sample-list/v9.png'), new Uint8Array([0x89, 0x50, 0x4e, 0x47]), { contentType: 'image/png' }));
    }
  });
});
