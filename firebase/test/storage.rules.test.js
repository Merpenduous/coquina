// Storage rules (photo backup) on the Storage emulator; skips without it:
//   firebase emulators:exec --only firestore,functions,auth,storage --project demo-coquina "npm test"
'use strict';

const { describe, it, before, after, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const {
  ref, uploadBytes, getBytes, getMetadata, updateMetadata, deleteObject, listAll, getDownloadURL,
} = require('firebase/storage');
const { PROJECT_ID, storageEmulator } = require('./helpers');

const H = '0123456789abcdef0123456789abcdef';
const H2 = 'f'.repeat(32);
const jpg = { contentType: 'image/jpeg' };
const bytes = (n) => new Uint8Array(n).fill(1);
const skip = storageEmulator() ? false : 'Storage emulator not running';

describe('storage.rules', { skip }, () => {
  let env;
  const as = (uid) => env.authenticatedContext(uid).storage();
  const anon = () => env.unauthenticatedContext().storage();
  const mine = `users/ann/recipes/r-1_A/${H}.jpg`;
  // async wrapper: an UploadTask is not a real promise, and the helper must wait for it.
  const seed = (p) => env.withSecurityRulesDisabled(async (c) => { await uploadBytes(ref(c.storage(), p), bytes(10), jpg); });

  before(async () => {
    const [host, port] = storageEmulator().split(':');
    env = await initializeTestEnvironment({
      projectId: PROJECT_ID,
      storage: { rules: fs.readFileSync(path.join(__dirname, '..', 'storage.rules'), 'utf8'), host, port: Number(port) },
    });
  });
  after(async () => { if (env) await env.cleanup(); });
  beforeEach(async () => { await env.clearStorage(); });

  it('the owner creates, reads and deletes recipe and cook photos', async () => {
    for (const p of [mine, `users/ann/cooks/log-1/${H}.jpg`]) {
      const r = ref(as('ann'), p);
      await assertSucceeds(uploadBytes(r, bytes(1000), jpg));
      assert.equal((await assertSucceeds(getBytes(r))).byteLength, 1000);
      await assertSucceeds(getMetadata(r));
      await assertSucceeds(deleteObject(r));
    }
  });

  it('exactly 512 KB is the most; empty is refused', async () => {
    await assertSucceeds(uploadBytes(ref(as('ann'), mine), bytes(512 * 1024), jpg));
    await assertFails(uploadBytes(ref(as('ann'), `users/ann/recipes/r2/${H}.jpg`), bytes(512 * 1024 + 1), jpg));
    await assertFails(uploadBytes(ref(as('ann'), `users/ann/recipes/r3/${H}.jpg`), bytes(0), jpg));
  });

  it('only image/jpeg', async () => {
    for (const contentType of ['image/png', 'text/html', 'image/svg+xml', 'application/octet-stream', 'image/jpegx']) {
      await assertFails(uploadBytes(ref(as('ann'), mine), bytes(10), { contentType }));
    }
  });

  it('only the exact path shape', async () => {
    for (const p of [
      `users/ann/recipes/${H}.jpg`, `users/ann/recipes/r1/x/${H}.jpg`, `users/ann/other/r1/${H}.jpg`,
      'users/ann/recipes/r1/photo.jpg', `users/ann/recipes/r1/${H}.png`, `users/ann/recipes/r1/${H}.jpg.html`,
      `users/ann/recipes/r1/${H.toUpperCase()}.jpg`, `users/ann/recipes/r1/${H}0.jpg`, `users/ann/recipes/r 1/${H}.jpg`,
      `users/ann/recipes/${'a'.repeat(129)}/${H}.jpg`, `users/ann/recipes/r1/${H}xjpg`,
      'users/ann', 'x.jpg', `public/${H}.jpg`, `groups/g1/recipes/r1/${H}.jpg`,
    ]) await assertFails(uploadBytes(ref(as('ann'), p), bytes(10), jpg));
  });

  it('never overwritten, metadata never changed', async () => {
    await seed(mine);
    await assertFails(uploadBytes(ref(as('ann'), mine), bytes(20), jpg));
    await assertFails(updateMetadata(ref(as('ann'), mine), { contentType: 'text/html' }));
    await assertFails(updateMetadata(ref(as('ann'), mine), { customMetadata: { a: 'b' } }));
  });

  it('someone else, or nobody, can do nothing with it', async () => {
    await seed(mine);
    for (const s of [as('bob'), anon()]) {
      await assertFails(getBytes(ref(s, mine)));
      await assertFails(getMetadata(ref(s, mine)));
      await assertFails(getDownloadURL(ref(s, mine)));
      await assertFails(deleteObject(ref(s, mine)));
      await assertFails(uploadBytes(ref(s, `users/ann/recipes/r1/${H2}.jpg`), bytes(10), jpg));
      await assertFails(uploadBytes(ref(s, mine), bytes(10), jpg));
      await assertFails(updateMetadata(ref(s, mine), { customMetadata: { a: 'b' } }));
    }
  });

  it('nobody lists, not even the owner', async () => {
    await seed(mine);
    for (const s of [as('ann'), as('bob'), anon()]) {
      for (const p of ['users', 'users/ann', 'users/ann/recipes', 'users/ann/recipes/r-1_A']) await assertFails(listAll(ref(s, p)));
    }
  });

  it('a missing photo of my own reads as not found, not refused', async () => {
    await assert.rejects(getBytes(ref(as('ann'), `users/ann/recipes/none/${H}.jpg`)), (e) => e.code === 'storage/object-not-found');
  });

  describe('thumbnails (2026-12-02): the owner reads them; nobody writes or deletes them', () => {
    const thumbs = [`users/ann/recipes/r-1_A/${H}_384.webp`, `users/ann/recipes/r-1_A/${H}_768.webp`, `users/ann/cooks/log-1/${H}_384.webp`];
    const webp = { contentType: 'image/webp' };
    const seedThumb = (p) => env.withSecurityRulesDisabled(async (c) => { await uploadBytes(ref(c.storage(), p), bytes(10), webp); });
    // Each test starts from an empty bucket and uses paths of its own (nothing left for the feedback tests below).
    beforeEach(async () => { await env.clearStorage(); });

    it('the owner gets one, its metadata and its download address', async () => {
      for (const p of thumbs) {
        await seedThumb(p);
        assert.equal((await assertSucceeds(getBytes(ref(as('ann'), p)))).byteLength, 10);
        await assertSucceeds(getMetadata(ref(as('ann'), p)));
        await assertSucceeds(getDownloadURL(ref(as('ann'), p)));
      }
    });

    it('a thumbnail not made yet reads as not found (the apps then show the original)', async () => {
      await assert.rejects(getBytes(ref(as('ann'), `users/ann/recipes/never/${H2}_384.webp`)), (e) => e.code === 'storage/object-not-found');
    });

    it('nobody else reads one', async () => {
      for (const p of thumbs) await seedThumb(p);
      for (const s of [as('bob'), anon()]) {
        for (const p of thumbs) {
          await assertFails(getBytes(ref(s, p)));
          await assertFails(getDownloadURL(ref(s, p)));
        }
      }
    });

    it('nobody creates, overwrites, changes or deletes one, the owner included', async () => {
      for (const ct of [webp, jpg]) await assertFails(uploadBytes(ref(as('ann'), thumbs[0]), bytes(10), ct));
      await seedThumb(thumbs[1]);
      await assertFails(uploadBytes(ref(as('ann'), thumbs[1]), bytes(10), webp));
      await assertFails(updateMetadata(ref(as('ann'), thumbs[1]), { cacheControl: 'no-store' }));
      await assertFails(deleteObject(ref(as('ann'), thumbs[1])));
    });

    it('only the two sizes, only WebP, only beside a recipe or cook photo', async () => {
      for (const p of [`users/ann/recipes/r1/${H}_256.webp`, `users/ann/recipes/r1/${H}_384.jpg`, `users/ann/recipes/r1/${H}_384.webp.html`,
        `users/ann/other/r1/${H}_384.webp`, `users/ann/recipes/r1/${H.toUpperCase()}_384.webp`, `users/ann/recipes/r1/x_384.webp`]) {
        await seedThumb(p);
        await assertFails(getBytes(ref(as('ann'), p)));
      }
    });

    it("the apps' and the website's real uploads are still accepted (unchanged)", async () => {
      // apps/mobile/src/services/photoStore.ts putFile, and web/src/firebase.js backUpPulledPhoto uploadBytes: the same.
      const real = { contentType: 'image/jpeg', cacheControl: 'private, max-age=31536000, immutable' };
      await assertSucceeds(uploadBytes(ref(as('ann'), `users/ann/recipes/r9/${H}.jpg`), bytes(150 * 1024), real));
      await assertSucceeds(uploadBytes(ref(as('ann'), `users/ann/cooks/c9/${H}.jpg`), bytes(400 * 1024), real));
      // The feedback screenshot upload (apps/mobile/src/services/feedbackImages.ts).
      await assertSucceeds(uploadBytes(ref(as('ann'), 'feedbackImages/ann/ZyXwVuTsRqPoNmLkJiHg/1.jpg'), bytes(100), { contentType: 'image/jpeg', cacheControl: 'private, max-age=0' }));
    });
  });

  describe('feedback screenshots (2026-11-30)', () => {
    const FID = 'AbCdEfGhIjKlMnOpQrSt';
    const shot = `feedbackImages/ann/${FID}/1.jpg`;
    const todd = () => env.authenticatedContext('todd-uid', { email: 'todd@bluegrass.digital', email_verified: true }).storage();
    const toddUnverified = () => env.authenticatedContext('todd-uid', { email: 'todd@bluegrass.digital', email_verified: false }).storage();

    it('the sender creates up to three, once; JPEG up to 512 KB', async () => {
      for (const n of [1, 2, 3]) await assertSucceeds(uploadBytes(ref(as('ann'), `feedbackImages/ann/${FID}/${n}.jpg`), bytes(1000), jpg));
      await assertFails(uploadBytes(ref(as('ann'), `feedbackImages/ann/${FID}/4.jpg`), bytes(10), jpg));
      await assertFails(uploadBytes(ref(as('ann'), shot), bytes(20), jpg)); // never overwritten
      await assertFails(uploadBytes(ref(as('ann'), `feedbackImages/ann/${FID}/0.jpg`), bytes(10), jpg));
      const other = 'ZZZZZZZZZZZZZZZZZZZZ';
      await assertFails(uploadBytes(ref(as('ann'), `feedbackImages/ann/${other}/1.jpg`), bytes(512 * 1024 + 1), jpg));
      await assertFails(uploadBytes(ref(as('ann'), `feedbackImages/ann/${other}/1.jpg`), bytes(0), jpg));
      await assertFails(uploadBytes(ref(as('ann'), `feedbackImages/ann/${other}/1.jpg`), bytes(10), { contentType: 'image/png' }));
      await assertSucceeds(uploadBytes(ref(as('ann'), `feedbackImages/ann/${other}/1.jpg`), bytes(512 * 1024), jpg));
    });

    it('only into their own folder, signed in, exact path', async () => {
      await assertFails(uploadBytes(ref(as('bob'), shot), bytes(10), jpg));
      await assertFails(uploadBytes(ref(anon(), shot), bytes(10), jpg));
      for (const p of [`feedbackImages/ann/short/1.jpg`, `feedbackImages/ann/${FID}/1.png`, `feedbackImages/ann/${FID}/x/1.jpg`,
        `feedbackImages/ann/1.jpg`, `feedbackImages/ann/${FID}A/1.jpg`]) await assertFails(uploadBytes(ref(as('ann'), p), bytes(10), jpg));
    });

    it('only Todd (verified) reads one; not the sender, not anyone else', async () => {
      await seed(shot);
      assert.equal((await assertSucceeds(getBytes(ref(todd(), shot)))).byteLength, 10);
      for (const s of [as('ann'), as('bob'), anon(), toddUnverified(),
        env.authenticatedContext('x', { email: 'someone@example.com', email_verified: true }).storage()]) {
        await assertFails(getBytes(ref(s, shot)));
        await assertFails(getDownloadURL(ref(s, shot)));
      }
    });

    it('nobody lists, changes or deletes them, Todd included', async () => {
      await seed(shot);
      for (const s of [todd(), as('ann'), as('bob')]) {
        for (const p of ['feedbackImages', 'feedbackImages/ann', `feedbackImages/ann/${FID}`]) await assertFails(listAll(ref(s, p)));
        await assertFails(deleteObject(ref(s, shot)));
        await assertFails(updateMetadata(ref(s, shot), { customMetadata: { a: 'b' } }));
      }
    });
  });

  it('everything else in the bucket is closed', async () => {
    await seed('elsewhere/a.jpg');
    await seed(`users/ann/other/r1/${H}.jpg`);
    for (const p of ['elsewhere/a.jpg', `users/ann/other/r1/${H}.jpg`]) {
      await assertFails(getBytes(ref(as('ann'), p)));
      await assertFails(deleteObject(ref(as('ann'), p)));
    }
  });
});
