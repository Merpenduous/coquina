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

  it('everything else in the bucket is closed', async () => {
    await seed('elsewhere/a.jpg');
    await seed(`users/ann/other/r1/${H}.jpg`);
    for (const p of ['elsewhere/a.jpg', `users/ann/other/r1/${H}.jpg`]) {
      await assertFails(getBytes(ref(as('ann'), p)));
      await assertFails(deleteObject(ref(as('ann'), p)));
    }
  });
});
