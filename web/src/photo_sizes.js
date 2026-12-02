// Photo sizes on the website (Todd, 2026-12-02: ready for 500,000 users; photo downloads are the biggest Firebase cost).
// The twin of coquina-app packages/core/src/photo/photoSizes.ts (same names, numbers and paths; keep the two in step)
// and of the server's firebase/functions/lib/photoThumbs.js, which writes the thumbnails:
//
//   small  (384 px WebP)   cards and grids            medium (768 px WebP)   the recipe page
//   original (<=1600 px JPEG)  export, the cookbook PDF, sharing a snapshot
//
// A thumbnail that does not exist yet falls back to the original. Also here: the upload limits every client uses, and
// encodePhotoForUpload, which makes a picture the person chose into the JPEG storage.rules accept (for the website's
// photo upload on the recipe page).

export const PHOTO_THUMB_PX = Object.freeze({ small: 384, medium: 768 });
export const PHOTO_ORIGINAL_PX = 1600;
export const PHOTO_SIZES = Object.freeze(['small', 'medium', 'original']);

/** The size each place asks for (Rate's big card is medium: small would look blurry there). */
export const PHOTO_SIZE_FOR_USE = Object.freeze({
  grid: 'small', tile: 'small', row: 'small', rate: 'medium', page: 'medium', zoom: 'original', export: 'original',
});
export const photoSizeForUse = (use) => PHOTO_SIZE_FOR_USE[use] || 'original';

/** The sizes that will do for [size], best first: that size, then the larger ones. */
export const photoSizesFrom = (size) => PHOTO_SIZES.slice(Math.max(0, PHOTO_SIZES.indexOf(size)));

const ORIGINAL = /^((?:users\/[A-Za-z0-9_-]{1,128}\/(?:recipes|cooks)\/[A-Za-z0-9_-]{1,128})|(?:families\/[A-Za-z0-9_-]{1,128}\/familyBox\/[0-9a-f]{24}))\/([0-9a-f]{32})\.jpg$/;
const THUMB = /\/[0-9a-f]{32}_(?:384|768)\.webp$/;

/** The Storage path of [size] of a backed-up photo: the path itself for 'original', `<folder>/<hash>_<px>.webp` for a
 * thumbnail; null for anything that is not a recipe, cook or family box photo. */
export function photoPathFor(original, size) {
  if (typeof original !== 'string') return null;
  const m = ORIGINAL.exec(original);
  if (!m) return null;
  if (size === 'original') return original;
  const px = PHOTO_THUMB_PX[size];
  return px ? `${m[1]}/${m[2]}_${px}.webp` : null;
}

export const isThumbPath = (p) => typeof p === 'string' && THUMB.test(p);

/** "<url> 384w, <url> 768w, <url> 1600w" from the addresses at hand; null when none. */
export function photoSrcset(urls) {
  const parts = [];
  for (const s of PHOTO_SIZES) {
    const u = urls && urls[s];
    if (typeof u === 'string' && u) parts.push(`${u} ${s === 'original' ? PHOTO_ORIGINAL_PX : PHOTO_THUMB_PX[s]}w`);
  }
  return parts.length ? parts.join(', ') : null;
}

/** `sizes` for each place, in CSS pixels: the cards are 210-300 px in the grid (styles.css .grid), the recipe page's
 * photo 380. */
export const PHOTO_SIZES_ATTR = Object.freeze({
  grid: '(max-width: 520px) 50vw, 300px',
  page: '(max-width: 760px) 100vw, 380px',
});

/** Which sizes go in a place's srcset: the cards small and medium, the recipe page medium and the original. */
export const SRCSET_FOR_USE = Object.freeze({ grid: ['small', 'medium'], page: ['medium', 'original'] });

/** Pure: what a familyBoxPhotos answer for one recipe is: {u} a website photo, {b, h, z?, type} stored bytes (z = the
 * thumbnail's size when the server sent one), or null. */
export function familyPhotoOf(got) {
  if (got && typeof got.u === 'string') return { u: got.u };
  if (!got || typeof got.b !== 'string') return null;
  const z = got.z === 'small' || got.z === 'medium' ? got.z : null;
  return { b: got.b, h: got.h, z, type: z ? 'image/webp' : 'image/jpeg' };
}

/** What every upload is made into before it leaves the device: a JPEG of at most 1600 px, aiming for 150 KB, never
 * over 400 KB (storage.rules refuse anything but image/jpeg up to 512 KB). The app's encoder uses the same numbers. */
export const PHOTO_UPLOAD = Object.freeze({
  sides: Object.freeze([1600, 1280, 1024, 800]),
  qualities: Object.freeze([0.82, 0.74, 0.66, 0.58]),
  targetBytes: 150 * 1024,
  maxBytes: 400 * 1024,
  ruleMaxBytes: 512 * 1024,
  contentType: 'image/jpeg',
  cacheControl: 'private, max-age=31536000, immutable',
});

/** Pure: the [width, height] to draw a w x h picture at for longest side [side] (never enlarged). */
export function scaledTo(w, h, side) {
  const largest = Math.max(w, h);
  if (!(largest > 0)) return null;
  const k = Math.min(1, side / largest);
  return [Math.max(1, Math.round(w * k)), Math.max(1, Math.round(h * k))];
}

/** Pure: the longest sides to try for a picture whose longest side is [largest] (no repeats, never enlarged). */
export const uploadSidesFor = (largest) => [...new Set(PHOTO_UPLOAD.sides.map((s) => Math.min(s, largest)))];

/**
 * A picture the person chose (a File or Blob) as the JPEG to upload, as the app's encoder makes it: drawn fresh (so its
 * metadata, GPS included, is dropped, and it is the right way up), at most 1600 px, the first size and quality that
 * comes in at 150 KB or less, else the smallest under 400 KB. Null when the browser cannot read it or it will not fit.
 */
export async function encodePhotoForUpload(file) {
  let bitmap;
  try {
    bitmap = await createImageBitmap(file, { imageOrientation: 'from-image' });
  } catch {
    return null;
  }
  try {
    let best = null;
    for (const side of uploadSidesFor(Math.max(bitmap.width, bitmap.height))) {
      const [w, h] = scaledTo(bitmap.width, bitmap.height, side);
      const canvas = typeof OffscreenCanvas === 'function' ? new OffscreenCanvas(w, h) : Object.assign(document.createElement('canvas'), { width: w, height: h });
      canvas.getContext('2d').drawImage(bitmap, 0, 0, w, h);
      for (const quality of PHOTO_UPLOAD.qualities) {
        const blob = canvas.convertToBlob
          ? await canvas.convertToBlob({ type: 'image/jpeg', quality })
          : await new Promise((resolve) => canvas.toBlob(resolve, 'image/jpeg', quality));
        if (!blob) continue;
        if (blob.size <= PHOTO_UPLOAD.targetBytes) return blob;
        if (!best || blob.size < best.size) best = blob;
      }
    }
    return best && best.size <= PHOTO_UPLOAD.maxBytes ? best : null;
  } finally {
    bitmap.close?.();
  }
}
