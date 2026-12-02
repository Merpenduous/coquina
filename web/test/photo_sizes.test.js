// Photo sizes on the website (2026-12-02): the twin of coquina-app packages/core/test/photo/photoSizes.test.ts (the same
// cases), the server's thumbnail names (firebase/functions/lib/photoThumbs.js), and the familyBoxPhotos answers.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  familyPhotoOf, isThumbPath, PHOTO_SIZE_FOR_USE, PHOTO_THUMB_PX, PHOTO_UPLOAD, photoPathFor, photoSizeForUse, photoSizesFrom,
  photoSrcset, scaledTo, SRCSET_FOR_USE, uploadSidesFor,
} from '../src/photo_sizes.js';

const H = '0123456789abcdef0123456789abcdef';
const FID = 'fam_1';
const BID = 'a'.repeat(24);

test("the sizes are the server's: 384 and 768 px", () => {
  assert.deepEqual({ ...PHOTO_THUMB_PX }, { small: 384, medium: 768 });
  const server = readFileSync(new URL('../../firebase/functions/lib/photoThumbs.js', import.meta.url), 'utf8');
  assert.match(server, /THUMB_SIZES = Object\.freeze\(\{ small: 384, medium: 768 \}\)/);
});

test('cards ask small, the recipe page and Rate medium, zoom and export the original', () => {
  assert.equal(photoSizeForUse('grid'), 'small');
  assert.equal(photoSizeForUse('tile'), 'small');
  assert.equal(photoSizeForUse('row'), 'small');
  assert.equal(photoSizeForUse('rate'), 'medium');
  assert.equal(photoSizeForUse('page'), 'medium');
  assert.equal(photoSizeForUse('zoom'), 'original');
  assert.equal(photoSizeForUse('export'), 'original');
  assert.equal(photoSizeForUse('anything else'), 'original');
  assert.deepEqual(Object.keys(PHOTO_SIZE_FOR_USE).sort(), ['export', 'grid', 'page', 'rate', 'row', 'tile', 'zoom']);
  assert.deepEqual(SRCSET_FOR_USE.grid, ['small', 'medium']);
  assert.deepEqual(SRCSET_FOR_USE.page, ['medium', 'original']);
});

test('what will do for a size: it, then the larger ones', () => {
  assert.deepEqual(photoSizesFrom('small'), ['small', 'medium', 'original']);
  assert.deepEqual(photoSizesFrom('medium'), ['medium', 'original']);
  assert.deepEqual(photoSizesFrom('original'), ['original']);
});

test('thumbnail paths sit beside the original, for recipe, cook and family box photos only', () => {
  for (const dir of ['users/u1/recipes/r-1_A', 'users/u1/cooks/log1', `families/${FID}/familyBox/${BID}`]) {
    const o = `${dir}/${H}.jpg`;
    assert.equal(photoPathFor(o, 'small'), `${dir}/${H}_384.webp`);
    assert.equal(photoPathFor(o, 'medium'), `${dir}/${H}_768.webp`);
    assert.equal(photoPathFor(o, 'original'), o);
    assert.equal(isThumbPath(photoPathFor(o, 'small')), true);
    assert.equal(isThumbPath(o), false);
  }
  for (const bad of [`feedbackImages/u1/${'A'.repeat(20)}/1.jpg`, `users/u1/recipes/r1/${H}_384.webp`, 'https://example.com/a.jpg',
    `users/u1/recipes/r1/${H}.png`, `groups/g/recipes/r/${H}.jpg`, '', null, undefined]) {
    assert.equal(photoPathFor(bad, 'small'), null, String(bad));
  }
  assert.equal(photoPathFor(`users/u1/recipes/r1/${H}.jpg`, 'huge'), null);
});

test('srcset: width descriptors, missing ones left out', () => {
  assert.equal(photoSrcset({ small: 'https://s', medium: 'https://m', original: 'https://o' }), 'https://s 384w, https://m 768w, https://o 1600w');
  assert.equal(photoSrcset({ medium: 'https://m', original: null }), 'https://m 768w');
  assert.equal(photoSrcset({}), null);
  assert.equal(photoSrcset(null), null);
});

test('upload: the same limits as the app, under the rules’ 512 KB; sizes never enlarged', () => {
  assert.deepEqual([...PHOTO_UPLOAD.sides], [1600, 1280, 1024, 800]);
  assert.ok(PHOTO_UPLOAD.maxBytes < PHOTO_UPLOAD.ruleMaxBytes);
  assert.equal(PHOTO_UPLOAD.contentType, 'image/jpeg');
  assert.deepEqual(uploadSidesFor(4032), [1600, 1280, 1024, 800]);
  assert.deepEqual(uploadSidesFor(900), [900, 800]);
  assert.deepEqual(uploadSidesFor(500), [500]);
  assert.deepEqual(scaledTo(4032, 3024, 1600), [1600, 1200]);
  assert.deepEqual(scaledTo(3024, 4032, 1600), [1200, 1600]);
  assert.deepEqual(scaledTo(300, 200, 1600), [300, 200]);
  assert.equal(scaledTo(0, 0, 1600), null);
});

test('familyBoxPhotos answers: a thumbnail (z), the original (a server from before), a website photo, or nothing', () => {
  assert.deepEqual(familyPhotoOf({ h: 'x', b: 'AAAA', z: 'small', t: 'image/webp' }), { b: 'AAAA', h: 'x', z: 'small', type: 'image/webp' });
  assert.deepEqual(familyPhotoOf({ h: 'x', b: 'AAAA' }), { b: 'AAAA', h: 'x', z: null, type: 'image/jpeg' });
  assert.deepEqual(familyPhotoOf({ h: 'x', b: 'AAAA', z: 'huge' }), { b: 'AAAA', h: 'x', z: null, type: 'image/jpeg' });
  assert.deepEqual(familyPhotoOf({ u: 'https://example.com/a.jpg' }), { u: 'https://example.com/a.jpg' });
  assert.equal(familyPhotoOf(undefined), null);
  assert.equal(familyPhotoOf({}), null);
});
