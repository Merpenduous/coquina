// Recipe photo thumbnails (Todd, 2026-12-02: "do all your recommendations now to prepare us for that level of scale";
// at 500,000 users photo downloads are the biggest Firebase cost). Every recipe, cook and family/friend box photo gets
// two smaller WebP copies, written next to the original by the photoThumbnails Storage trigger (index.js):
//
//   users/{uid}/recipes/{recipeId}/{hash}.jpg        -> {hash}_384.webp, {hash}_768.webp in the same folder
//   users/{uid}/cooks/{logId}/{hash}.jpg             -> the same
//   families/{fid}/familyBox/{id}/{hash}.jpg         -> the same (family AND friend boxes; served only by familyBoxPhotos)
//
// Not here: feedback screenshots (only Todd reads them, at most 3 per report, deleted after 90 days), the voice cache,
// and Cooking Class copies (a group copy never carries a Storage photo, only a website address: GroupDocs in the app).
//
// Names are versioned by the content hash (the original never changes: storage.rules refuse overwrites), so a thumbnail
// is "immutable" and cached for a year. Clients choose the size (coquina-app packages/core/src/photo/photoSizes.ts,
// web/src/photo_sizes.js: keep the names and sizes in step) and fall back to the original while a thumbnail does not
// exist yet. WebP: every client decodes it (iOS 14+, Android, every current browser; the app already ships .webp
// samples), and it is about a third smaller than JPEG at the same look.
'use strict';

const { randomUUID } = require('node:crypto');

/** The thumbnail sizes, longest side in pixels (never enlarged). small: grids, tiles, list rows; medium: recipe page. */
const THUMB_SIZES = Object.freeze({ small: 384, medium: 768 });
const WEBP_QUALITY = 72;
/** Anything larger is not one of ours (rules cap uploads at 512 KB; copyBoxPhoto's sanity cap is 8 MB). */
const MAX_SOURCE_BYTES = 8 * 1024 * 1024;
/** Decompression-bomb guard: a 1600 px photo is 2.6 MP; 40 MP is far beyond anything a phone uploads after encoding. */
const MAX_SOURCE_PIXELS = 40 * 1000 * 1000;
const CACHE_CONTROL = 'private, max-age=31536000, immutable';

const ORIGINALS = [
  /^(users\/[A-Za-z0-9_-]{1,128}\/(?:recipes|cooks)\/[A-Za-z0-9_-]{1,128})\/([0-9a-f]{32})\.jpg$/,
  /^(families\/[A-Za-z0-9_-]{1,128}\/familyBox\/[0-9a-f]{24})\/([0-9a-f]{32})\.jpg$/,
];
const THUMB = /\/[0-9a-f]{32}_(?:384|768)\.webp$/;

/** Pure: {dir, hash, owned} for an original photo's object name, else null. owned = under users/ (the owner reads it
 * with their own sign-in, so it gets a download token like every client upload); family photos stay server-only. */
function originalOf(name) {
  if (typeof name !== 'string') return null;
  for (const re of ORIGINALS) {
    const m = re.exec(name);
    if (m) return { dir: m[1], hash: m[2], owned: name.startsWith('users/') };
  }
  return null;
}

/** Pure: the thumbnail object name of [name] at [size] ('small' | 'medium'), or null. */
function thumbNameOf(name, size) {
  const o = originalOf(name);
  const px = THUMB_SIZES[size];
  return o && px ? `${o.dir}/${o.hash}_${px}.webp` : null;
}

/** Pure: every thumbnail of an original, [{size, px, name}], or [] for anything else. */
function thumbsOf(name) {
  if (!originalOf(name)) return [];
  return Object.entries(THUMB_SIZES).map(([size, px]) => ({ size, px, name: thumbNameOf(name, size) }));
}

const isThumb = (name) => typeof name === 'string' && THUMB.test(name);

/** Encodes the thumbnails: [{size, px, bytes}]. Upright (EXIF orientation applied), metadata dropped, never enlarged. */
async function renderThumbs(bytes, sharp) {
  const out = [];
  for (const [size, px] of Object.entries(THUMB_SIZES)) {
    const buf = await sharp(bytes, { limitInputPixels: MAX_SOURCE_PIXELS, failOn: 'error' })
      .rotate()
      .resize({ width: px, height: px, fit: 'inside', withoutEnlargement: true })
      .webp({ quality: WEBP_QUALITY, effort: 4 })
      .toBuffer();
    out.push({ size, px, bytes: buf });
  }
  return out;
}

const code = (e) => (e && (e.code ?? (e.response && e.response.status))) || null;
const notFound = (e) => code(e) === 404 || code(e) === '404';
const exists412 = (e) => code(e) === 412 || code(e) === '412';

async function existsQuietly(file) {
  try {
    const [here] = await file.exists();
    return here;
  } catch {
    return false;
  }
}

/**
 * Makes the thumbnails of one object, if it is an original photo that lacks them. [object] = {name, size, contentType}
 * (the Storage event's data, or a listed file's metadata). Idempotent: thumbnails already there are left exactly as they
 * are (a precondition refuses an overwrite, so a thumbnail's download address never changes). Returns
 * {made, skipped: reason | null}. Never throws for a photo it cannot read: that is "skipped".
 */
async function makeThumbnails(bucket, object, { sharp, uuid = randomUUID } = {}) {
  const name = object && object.name;
  const o = originalOf(name);
  if (!o) return { made: 0, skipped: isThumb(name) ? 'thumbnail' : 'not a photo' };
  if (object.contentType && object.contentType !== 'image/jpeg') return { made: 0, skipped: 'not a JPEG' };
  const size = Number(object.size);
  if (!(size > 0 && size <= MAX_SOURCE_BYTES)) return { made: 0, skipped: 'size' };
  const wanted = [];
  for (const t of thumbsOf(name)) if (!(await existsQuietly(bucket.file(t.name)))) wanted.push(t);
  if (wanted.length === 0) return { made: 0, skipped: 'already there' };
  let bytes;
  try {
    [bytes] = await bucket.file(name).download();
  } catch (e) {
    if (notFound(e)) return { made: 0, skipped: 'gone' };
    throw e;
  }
  let thumbs;
  try {
    thumbs = await renderThumbs(bytes, sharp);
  } catch {
    return { made: 0, skipped: 'unreadable' };
  }
  let made = 0;
  const written = [];
  for (const t of thumbs) {
    const target = wanted.find((w) => w.size === t.size);
    if (!target) continue;
    const metadata = { cacheControl: CACHE_CONTROL };
    // The owner's website reads it with getDownloadURL, which needs a token (client uploads get one by themselves).
    if (o.owned) metadata.metadata = { firebaseStorageDownloadTokens: uuid() };
    try {
      await bucket.file(target.name).save(t.bytes, {
        resumable: false, contentType: 'image/webp', metadata, preconditionOpts: { ifGenerationMatch: 0 },
      });
      made++;
      written.push(target.name);
    } catch (e) {
      if (!exists412(e)) throw e; // another run wrote it first: theirs stays
    }
  }
  // The original was deleted while these were made (an account deletion, a family box removal): take them away again.
  if (written.length && !(await existsQuietly(bucket.file(name)))) {
    await Promise.all(written.map((n) => bucket.file(n).delete().catch(() => {})));
    return { made: 0, skipped: 'gone' };
  }
  return { made, skipped: null };
}

/**
 * The original [name] was deleted: delete its thumbnails. An original that is there again (an overwrite also sends a
 * delete event for the old copy) keeps them. Returns how many were deleted.
 */
async function deleteThumbnails(bucket, name) {
  const thumbs = thumbsOf(name);
  if (!thumbs.length) return 0;
  if (await existsQuietly(bucket.file(name))) return 0;
  let deleted = 0;
  await Promise.all(thumbs.map(async (t) => {
    try {
      await bucket.file(t.name).delete();
      deleted++;
    } catch (e) {
      if (!notFound(e)) throw e;
    }
  }));
  return deleted;
}

module.exports = {
  THUMB_SIZES, WEBP_QUALITY, MAX_SOURCE_BYTES, MAX_SOURCE_PIXELS, CACHE_CONTROL,
  originalOf, thumbNameOf, thumbsOf, isThumb, renderThumbs, makeThumbnails, deleteThumbnails,
};
