// Photo thumbnails (2026-12-02): names, which objects get them, the real encoding (sharp), and the trigger's work on an
// in-memory bucket (idempotent, never overwrites, cleans up after a deleted original). The emulator test
// (firebase/test/photoThumbs.test.js) runs the deployed trigger itself.
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const sharp = require('sharp');
const T = require('../lib/photoThumbs');
const R = require('../familyRecipes');

const H = '0123456789abcdef0123456789abcdef';
const FID = 'fam_1';
const BID = 'a'.repeat(24);

/** A real JPEG of w x h. */
const jpegOf = (w, h) => sharp({ create: { width: w, height: h, channels: 3, background: { r: 200, g: 80, b: 40 } } }).jpeg({ quality: 85 }).toBuffer();

/** Just enough of an Admin SDK bucket: exists / download / save (with ifGenerationMatch: 0) / delete. */
function fakeBucket() {
  const objects = new Map(); // name -> {bytes, contentType, metadata}
  const calls = { saves: [], deletes: [], downloads: [] };
  const err = (code) => Object.assign(new Error(String(code)), { code });
  return {
    objects, calls,
    file(name) {
      return {
        name,
        exists: async () => [objects.has(name)],
        download: async () => {
          calls.downloads.push(name);
          if (!objects.has(name)) throw err(404);
          return [objects.get(name).bytes];
        },
        save: async (bytes, opts) => {
          calls.saves.push(name);
          if (opts?.preconditionOpts?.ifGenerationMatch === 0 && objects.has(name)) throw err(412);
          objects.set(name, { bytes, contentType: opts.contentType, metadata: opts.metadata });
        },
        delete: async () => {
          calls.deletes.push(name);
          if (!objects.delete(name)) throw err(404);
        },
      };
    },
  };
}

const put = (bucket, name, bytes) => {
  bucket.objects.set(name, { bytes, contentType: 'image/jpeg' });
  return { name, size: bytes.length, contentType: 'image/jpeg' };
};

test('which objects are originals, and their thumbnail names', () => {
  for (const [name, dir] of [
    [`users/u1/recipes/r-1_A/${H}.jpg`, 'users/u1/recipes/r-1_A'],
    [`users/u1/cooks/log1/${H}.jpg`, 'users/u1/cooks/log1'],
    [`families/${FID}/familyBox/${BID}/${H}.jpg`, `families/${FID}/familyBox/${BID}`],
  ]) {
    assert.equal(T.originalOf(name).dir, dir);
    assert.equal(T.thumbNameOf(name, 'small'), `${dir}/${H}_384.webp`);
    assert.equal(T.thumbNameOf(name, 'medium'), `${dir}/${H}_768.webp`);
    assert.equal(T.thumbNameOf(name, 'original'), null);
    assert.deepEqual(T.thumbsOf(name).map((t) => t.px), [384, 768]);
    for (const t of T.thumbsOf(name)) {
      assert.equal(T.isThumb(t.name), true);
      assert.equal(T.originalOf(t.name), null, 'a thumbnail never makes thumbnails');
    }
  }
  assert.equal(T.originalOf(`users/u1/recipes/r1/${H}.jpg`).owned, true);
  assert.equal(T.originalOf(`families/${FID}/familyBox/${BID}/${H}.jpg`).owned, false);
  for (const name of [
    `feedbackImages/u1/${'A'.repeat(20)}/1.jpg`, `users/u1/recipes/r1/${H}_384.webp`, `users/u1/recipes/r1/${H}.png`,
    `users/u1/other/r1/${H}.jpg`, `users/u1/recipes/${H}.jpg`, `families/${FID}/familyBox/short/${H}.jpg`,
    `families/${FID}/familyBoxPending/${BID}/${H}.jpg`, `speak/v/${H}.mp3`, `groups/g1/recipes/r1/${H}.jpg`, '', null,
  ]) assert.equal(T.originalOf(name), null, String(name));
});

test('renderThumbs: WebP, longest side 384 / 768, upright, never enlarged', async () => {
  const big = await T.renderThumbs(await jpegOf(1600, 1200), sharp);
  assert.deepEqual(big.map((t) => t.size), ['small', 'medium']);
  for (const t of big) {
    const m = await sharp(t.bytes).metadata();
    assert.equal(m.format, 'webp');
    assert.equal(Math.max(m.width, m.height), t.px);
    assert.equal(m.exif, undefined, 'metadata dropped');
  }
  // EXIF orientation 6 (rotated): the thumbnail is turned upright, so it is taller than wide.
  const rotated = await sharp(await jpegOf(1200, 800)).withMetadata({ orientation: 6 }).jpeg().toBuffer();
  const [small] = await T.renderThumbs(rotated, sharp);
  const sm = await sharp(small.bytes).metadata();
  assert.ok(sm.height > sm.width);
  const tiny = await T.renderThumbs(await jpegOf(200, 100), sharp);
  for (const t of tiny) assert.equal((await sharp(t.bytes).metadata()).width, 200);
  // Smaller than the original, by a lot.
  const orig = await jpegOf(1600, 1200);
  assert.ok(big[0].bytes.length < orig.length / 4);
});

test('makeThumbnails: both sizes, cached for a year, a download token only on owned photos', async () => {
  const b = fakeBucket();
  const own = put(b, `users/u1/recipes/r1/${H}.jpg`, await jpegOf(1000, 800));
  let n = 0;
  const r = await T.makeThumbnails(b, own, { sharp, uuid: () => `tok-${++n}` });
  assert.deepEqual(r, { made: 2, skipped: null });
  const small = b.objects.get(`users/u1/recipes/r1/${H}_384.webp`);
  assert.equal(small.contentType, 'image/webp');
  assert.equal(small.metadata.cacheControl, 'private, max-age=31536000, immutable');
  assert.equal(small.metadata.metadata.firebaseStorageDownloadTokens, 'tok-1');
  const fam = put(b, `families/${FID}/familyBox/${BID}/${H}.jpg`, await jpegOf(1000, 800));
  assert.equal((await T.makeThumbnails(b, fam, { sharp })).made, 2);
  assert.equal(b.objects.get(`families/${FID}/familyBox/${BID}/${H}_768.webp`).metadata.metadata, undefined, 'server-only: no token');
});

test('makeThumbnails: idempotent, never overwrites (the download address stays the same)', async () => {
  const b = fakeBucket();
  const own = put(b, `users/u1/recipes/r1/${H}.jpg`, await jpegOf(900, 900));
  await T.makeThumbnails(b, own, { sharp, uuid: () => 'first' });
  const saves = b.calls.saves.length;
  assert.deepEqual(await T.makeThumbnails(b, own, { sharp, uuid: () => 'second' }), { made: 0, skipped: 'already there' });
  assert.equal(b.calls.saves.length, saves);
  assert.equal(b.calls.downloads.length, 1, 'not even downloaded again');
  // Only one is missing: only that one is made; a race that loses (412) keeps the other run's.
  b.objects.delete(`users/u1/recipes/r1/${H}_768.webp`);
  assert.deepEqual(await T.makeThumbnails(b, own, { sharp, uuid: () => 'third' }), { made: 1, skipped: null });
  assert.equal(b.objects.get(`users/u1/recipes/r1/${H}_384.webp`).metadata.metadata.firebaseStorageDownloadTokens, 'first');
});

test('makeThumbnails: skips what is not ours, too big, gone or unreadable; never throws for a bad picture', async () => {
  const b = fakeBucket();
  assert.equal((await T.makeThumbnails(b, { name: `users/u1/recipes/r1/${H}_384.webp`, size: 10 }, { sharp })).skipped, 'thumbnail');
  assert.equal((await T.makeThumbnails(b, { name: 'speak/x.mp3', size: 10 }, { sharp })).skipped, 'not a photo');
  assert.equal((await T.makeThumbnails(b, { name: `users/u1/recipes/r1/${H}.jpg`, size: 10, contentType: 'text/html' }, { sharp })).skipped, 'not a JPEG');
  assert.equal((await T.makeThumbnails(b, { name: `users/u1/recipes/r1/${H}.jpg`, size: 9 * 1024 * 1024 }, { sharp })).skipped, 'size');
  assert.equal((await T.makeThumbnails(b, { name: `users/u1/recipes/r1/${H}.jpg`, size: 0 }, { sharp })).skipped, 'size');
  assert.equal((await T.makeThumbnails(b, { name: `users/u1/recipes/r1/${H}.jpg`, size: 10 }, { sharp })).skipped, 'gone');
  const junk = put(b, `users/u1/recipes/r2/${H}.jpg`, Buffer.from('<html>not a picture</html>'));
  assert.equal((await T.makeThumbnails(b, junk, { sharp })).skipped, 'unreadable');
  assert.equal(b.calls.saves.length, 0);
});

test('makeThumbnails: an original deleted meanwhile takes its new thumbnails with it', async () => {
  const b = fakeBucket();
  const name = `users/u1/recipes/r1/${H}.jpg`;
  const o = put(b, name, await jpegOf(800, 600));
  const real = b.file.bind(b);
  b.file = (n) => {
    const f = real(n);
    if (n.endsWith('_768.webp')) {
      const save = f.save;
      f.save = async (...a) => { await save(...a); b.objects.delete(name); }; // deleted while the second was written
    }
    return f;
  };
  assert.deepEqual(await T.makeThumbnails(b, o, { sharp }), { made: 0, skipped: 'gone' });
  assert.deepEqual([...b.objects.keys()], []);
});

test('deleteThumbnails: after the original goes; not after an overwrite; nothing for other objects', async () => {
  const b = fakeBucket();
  const name = `families/${FID}/familyBox/${BID}/${H}.jpg`;
  await T.makeThumbnails(b, put(b, name, await jpegOf(800, 600)), { sharp });
  assert.equal(await T.deleteThumbnails(b, name), 0, 'the original is still there (an overwrite)');
  assert.equal(b.objects.size, 3);
  b.objects.delete(name);
  assert.equal(await T.deleteThumbnails(b, name), 2);
  assert.equal(b.objects.size, 0);
  assert.equal(await T.deleteThumbnails(b, name), 0, 'twice is fine');
  assert.equal(await T.deleteThumbnails(b, `feedbackImages/u1/${'A'.repeat(20)}/1.jpg`), 0);
  assert.equal(b.calls.deletes.filter((d) => d.startsWith('feedback')).length, 0);
});

test('familyBoxPhotos: only small or medium ask for a thumbnail; anything else is the original as before', () => {
  assert.equal(R.photoSizeOf({ size: 'small' }), 'small');
  assert.equal(R.photoSizeOf({ size: 'medium' }), 'medium');
  for (const d of [{}, null, { size: 'original' }, { size: 'large' }, { size: 384 }, { size: ['small'] }]) assert.equal(R.photoSizeOf(d), null);
});
