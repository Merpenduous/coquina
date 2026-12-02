// The photoThumbnails / photoThumbnailsCleanup Storage triggers (2026-12-02) on the Storage + Functions emulators, and
// tools/backfill-photo-thumbs.js against the Storage emulator. Skips without them:
//   firebase emulators:exec --only firestore,functions,auth,storage --project demo-coquina "npm test"
'use strict';

const { describe, it, before, after } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const { initializeTestEnvironment } = require('@firebase/rules-unit-testing');
const { ref, uploadBytes, getBytes, getMetadata, getDownloadURL, deleteObject } = require('firebase/storage');
const { PROJECT_ID, storageEmulator, functionsReachable } = require('./helpers');

const fnRequire = (m) => require(require.resolve(m, { paths: [path.join(__dirname, '..', 'functions')] }));
const sharp = fnRequire('sharp');

const BUCKET = 'gs://demo-coquina.appspot.com';
const SCRIPT = path.join(__dirname, '..', 'tools', 'backfill-photo-thumbs.js');
const hash = (n) => n.toString(16).padStart(32, '0');
const jpegOf = (w, h) => sharp({ create: { width: w, height: h, channels: 3, background: { r: 30, g: 120, b: 60 } } }).jpeg().toBuffer();
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

describe('photo thumbnails (Storage trigger)', { skip: storageEmulator() ? false : 'Storage emulator not running' }, () => {
  let env;
  let fnUp = false;
  const as = (uid) => env.authenticatedContext(uid).storage(BUCKET);
  const admin = (fn) => env.withSecurityRulesDisabled((c) => fn(c.storage(BUCKET)));
  // withSecurityRulesDisabled resolves to nothing, so the answer is carried out in a variable.
  const exists = async (p) => {
    let here = false;
    await admin(async (s) => { here = await getMetadata(ref(s, p)).then(() => true, () => false); });
    return here;
  };
  async function until(cond, ms = 30000) {
    const end = Date.now() + ms;
    while (Date.now() < end) {
      if (await cond()) return true;
      await sleep(250);
    }
    return false;
  }

  before(async () => {
    const [host, port] = storageEmulator().split(':');
    env = await initializeTestEnvironment({
      projectId: PROJECT_ID,
      storage: { rules: fs.readFileSync(path.join(__dirname, '..', 'storage.rules'), 'utf8'), host, port: Number(port) },
    });
    fnUp = await functionsReachable();
  });
  after(async () => { if (env) await env.cleanup(); });

  it('an app upload gets both thumbnails, cached a year, with one stable download address; they go with it', async (t) => {
    if (!fnUp) return t.skip('Functions emulator not running');
    const uid = `thumb-${Date.now().toString(36)}`;
    const orig = `users/${uid}/recipes/r1/${hash(1)}.jpg`;
    const small = `users/${uid}/recipes/r1/${hash(1)}_384.webp`;
    const medium = `users/${uid}/recipes/r1/${hash(1)}_768.webp`;
    // Exactly the app's upload (photoStore.ts putFile): its own folder, image/jpeg, a year's immutable caching.
    await uploadBytes(ref(as(uid), orig), await jpegOf(1600, 1200), { contentType: 'image/jpeg', cacheControl: 'private, max-age=31536000, immutable' });
    assert.ok(await until(async () => (await exists(small)) && (await exists(medium))), 'thumbnails made');
    // Read past the rules here: who may read a thumbnail is storage.rules' business (storage.rules.test.js).
    await admin(async (s) => {
      const m = await sharp(Buffer.from(await getBytes(ref(s, small)))).metadata();
      assert.equal(m.format, 'webp');
      assert.equal(m.width, 384);
      assert.equal((await sharp(Buffer.from(await getBytes(ref(s, medium)))).metadata()).width, 768);
      const meta = await getMetadata(ref(s, medium));
      assert.equal(meta.contentType, 'image/webp');
      assert.equal(meta.cacheControl, 'private, max-age=31536000, immutable');
      const u1 = await getDownloadURL(ref(s, small));
      const u2 = await getDownloadURL(ref(s, small));
      assert.match(u1, /[?&]token=/);
      assert.equal(u1, u2, 'the same address every time, so caches work');
    });
    await deleteObject(ref(as(uid), orig));
    assert.ok(await until(async () => !(await exists(small)) && !(await exists(medium))), 'thumbnails deleted with the original');
  });

  it('family box photos get them too (server-only); feedback screenshots, odd names and junk do not', async (t) => {
    if (!fnUp) return t.skip('Functions emulator not running');
    const fam = `families/fam${Date.now().toString(36)}/familyBox/${'b'.repeat(24)}/${hash(2)}.jpg`;
    await admin(async (s) => {
      await uploadBytes(ref(s, fam), await jpegOf(900, 700), { contentType: 'image/jpeg' });
      await uploadBytes(ref(s, 'feedbackImages/fbuser/AbCdEfGhIjKlMnOpQrSt/1.jpg'), await jpegOf(900, 700), { contentType: 'image/jpeg' });
      await uploadBytes(ref(s, `users/odd/recipes/r1/${hash(3)}.png`), await jpegOf(900, 700), { contentType: 'image/jpeg' });
      await uploadBytes(ref(s, `users/odd/recipes/r2/${hash(4)}.jpg`), new Uint8Array(50).fill(7), { contentType: 'image/jpeg' });
    });
    assert.ok(await until(() => exists(fam.replace(/\.jpg$/, '_768.webp'))), 'family thumbnail made');
    await sleep(1500);
    assert.equal(await exists('feedbackImages/fbuser/AbCdEfGhIjKlMnOpQrSt/1_384.webp'), false);
    assert.equal(await exists(`users/odd/recipes/r1/${hash(3)}_384.webp`), false);
    assert.equal(await exists(`users/odd/recipes/r2/${hash(4)}_384.webp`), false);
  });
});

describe('tools/backfill-photo-thumbs.js: target and counting (pure)', () => {
  const { decideTarget, missingOf, REAL_BUCKET } = require('../tools/backfill-photo-thumbs');
  const thumbs = require('../functions/lib/photoThumbs');

  it('dry run by default; --write needs --confirm with the same id; only recipe-14bb2 for real', () => {
    const real = decideTarget(['--project', 'recipe-14bb2'], {});
    assert.deepEqual({ ok: real.ok, write: real.write, bucket: real.bucket, prefixes: real.prefixes },
      { ok: true, write: false, bucket: REAL_BUCKET, prefixes: ['users/', 'families/'] });
    assert.equal(decideTarget(['--project', 'recipe-14bb2', '--write'], {}).ok, false);
    assert.equal(decideTarget(['--project', 'recipe-14bb2', '--write', '--confirm', 'demo-coquina'], {}).ok, false);
    assert.equal(decideTarget(['--project', 'recipe-14bb2', '--write', '--confirm', 'recipe-14bb2'], {}).write, true);
    assert.equal(decideTarget(['--project', 'recipe-14bb2', '--confirm', 'recipe-14bb2'], {}).ok, false);
    assert.equal(decideTarget(['--project', 'someone-else'], {}).ok, false);
    assert.equal(decideTarget([], {}).ok, false);
    assert.equal(decideTarget(['--project', 'recipe-14bb2'], { FIREBASE_STORAGE_EMULATOR_HOST: 'x:1' }).ok, false, 'never real while an emulator is set');
    const emu = decideTarget(['--project', 'demo-coquina', '--emulator', '127.0.0.1:9199'], {});
    assert.equal(emu.bucket, 'demo-coquina.appspot.com');
    assert.equal(emu.emulatorHost, '127.0.0.1:9199');
    assert.deepEqual(decideTarget(['--project', 'demo-coquina', '--emulator', '--prefix', 'families/f1/'], {}).prefixes, ['families/f1/']);
    for (const bad of ['feedbackImages/', '/', 'users/../x', '']) assert.equal(decideTarget(['--project', 'demo-coquina', '--emulator', '--prefix', bad], {}).ok, false);
  });

  it('counts originals and the ones missing a thumbnail', () => {
    const a = `users/u/recipes/r1/${hash(1)}.jpg`;
    const b = `users/u/recipes/r2/${hash(2)}.jpg`;
    const c = `families/f/familyBox/${'c'.repeat(24)}/${hash(3)}.jpg`;
    const names = [a, a.replace('.jpg', '_384.webp'), a.replace('.jpg', '_768.webp'), b, b.replace('.jpg', '_384.webp'), c, 'users/u/other.txt'];
    const got = missingOf(names, thumbs);
    assert.equal(got.originals, 3);
    assert.deepEqual(got.missing, [b, c]);
  });
});

describe('tools/backfill-photo-thumbs.js (Storage emulator)', { skip: storageEmulator() ? false : 'Storage emulator not running' }, () => {
  const run = (...args) => execFileSync(process.execPath, [SCRIPT, '--project', 'demo-coquina', '--emulator', storageEmulator(), ...args], { encoding: 'utf8' });
  let env;
  before(async () => {
    const [host, port] = storageEmulator().split(':');
    env = await initializeTestEnvironment({ projectId: PROJECT_ID, storage: { rules: 'rules_version = \'2\'; service firebase.storage { match /b/{bucket}/o { match /{p=**} { allow read, write: if false; } } }', host, port: Number(port) } });
  });
  after(async () => { if (env) await env.cleanup(); });

  it('dry run counts and writes nothing; --write makes the missing ones; counts only, no names', async () => {
    const uid = `bf${Date.now().toString(36)}`;
    const prefix = `users/${uid}/`;
    const orig = `${prefix}recipes/r1/${hash(9)}.jpg`;
    const admin = (fn) => env.withSecurityRulesDisabled((c) => fn(c.storage(BUCKET)));
    const has = async (p) => {
      let here = false;
      await admin(async (s) => { here = await getMetadata(ref(s, p)).then(() => true, () => false); });
      return here;
    };
    await admin(async (s) => uploadBytes(ref(s, orig), await jpegOf(1000, 800), { contentType: 'image/jpeg' }));
    // The trigger (when the functions emulator runs) makes them too: wait for it, then take them away again, as for a
    // photo from before the trigger.
    if (await functionsReachable()) {
      const end = Date.now() + 30000;
      while (Date.now() < end && !((await has(orig.replace('.jpg', '_384.webp'))) && (await has(orig.replace('.jpg', '_768.webp'))))) await sleep(250);
    }
    await admin(async (s) => {
      for (const n of ['_384.webp', '_768.webp']) await deleteObject(ref(s, orig.replace('.jpg', n))).catch(() => {});
    });
    const out = run('--prefix', prefix);
    assert.match(out, /DRY RUN/);
    assert.match(out, /originals:\s+1\n/);
    assert.match(out, /missing a thumbnail:\s+1\n/);
    assert.doesNotMatch(out, new RegExp(uid), 'never prints object names');
    assert.equal(await has(orig.replace('.jpg', '_384.webp')), false, 'a dry run writes nothing');
    const wrote = run('--prefix', prefix, '--write', '--confirm', 'demo-coquina');
    assert.match(wrote, /WROTE/);
    assert.match(wrote, /thumbnails made:\s+2\n/);
    assert.equal(await has(orig.replace('.jpg', '_384.webp')), true);
    assert.equal(await has(orig.replace('.jpg', '_768.webp')), true);
    assert.match(run('--prefix', prefix), /missing a thumbnail:\s+0\n/);
  });
});
