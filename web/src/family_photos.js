// Family box photos on the website (Todd, 2026-12-01: the recipes he imported into the family box showed no photos).
// The photos stay server-only in Storage; the familyBoxPhotos callable hands a member up to 12 at a time after checking
// membership. Each photo is kept in this browser's Cache Storage once fetched, so a visit after the first downloads
// nothing it already has; cards ask only as they come near the screen, and asks made close together share one call.
//
// Sizes (2026-12-02, photo_sizes.js): cards ask for 'small', the recipe page for 'medium' (the server's WebP
// thumbnails); the cookbook for the original (the default). A size, or any larger one already kept, is shown without a
// call; a server from before thumbnails, or a thumbnail not made yet, sends the original, kept as such.
import { call } from './firebase.js';
import { familyPhotoOf, photoSizesFrom } from './photo_sizes.js';

const CACHE = 'coquina-family-photos-v1';
const BATCH = 12;
const urls = new Map(); // `${fid}/${id}|${size}` -> Promise<string|null>
let waiting = new Map(); // `${fid}/${id}|${size}` -> {fid, id, size, resolve}
let timer = null;

/** The cache key of a photo; the original keeps the address it had before sizes. */
const keyUrl = (fid, id, size = 'original') => `${location.origin}/__family-photo/${encodeURIComponent(fid)}/${encodeURIComponent(id)}${size === 'original' ? '' : `/${size}`}`;

async function fromCache(fid, id, size) {
  try {
    if (typeof caches === 'undefined') return null;
    const c = await caches.open(CACHE);
    for (const s of photoSizesFrom(size)) {
      const r = await c.match(keyUrl(fid, id, s));
      if (!r) continue;
      const web = r.headers.get('x-web-photo');
      if (web) return web;
      return URL.createObjectURL(await r.blob());
    }
    return null;
  } catch {
    return null;
  }
}

async function keep(fid, id, got) {
  try {
    if (typeof caches === 'undefined') return;
    const c = await caches.open(CACHE);
    if (got.u) await c.put(keyUrl(fid, id), new Response('', { headers: { 'x-web-photo': got.u } }));
    else await c.put(keyUrl(fid, id, got.z || 'original'), new Response(got.blob, { headers: { 'content-type': got.blob.type, 'x-photo-hash': got.h || '' } }));
  } catch {
    // a full or private-mode cache: shown this visit only
  }
}

function blobOf(b64, type = 'image/jpeg') {
  const s = atob(b64);
  const bytes = new Uint8Array(s.length);
  for (let i = 0; i < s.length; i++) bytes[i] = s.charCodeAt(i);
  return new Blob([bytes], { type });
}


async function flush() {
  timer = null;
  const jobs = [...waiting.values()];
  waiting = new Map();
  // One call per family and size (cards ask small, the recipe page medium), BATCH at a time.
  const groups = new Map();
  for (const j of jobs) {
    const g = `${j.fid}|${j.size}`;
    groups.set(g, [...(groups.get(g) || []), j]);
  }
  for (const list of groups.values()) {
    const { fid, size } = list[0];
    for (let at = 0; at < list.length; at += BATCH) {
      const part = list.slice(at, at + BATCH);
      let photos = {};
      try {
        const data = { familyId: fid, ids: part.map((j) => j.id) };
        if (size !== 'original') data.size = size;
        photos = (await call('familyBoxPhotos', data))?.photos || {};
      } catch {
        // offline or refused: asked again next visit
        for (const j of part) urls.delete(`${fid}/${j.id}|${size}`);
      }
      for (const j of part) {
        const got = familyPhotoOf(photos[j.id]);
        if (got && got.u) {
          keep(fid, j.id, { u: got.u });
          j.resolve(got.u);
        } else if (got) {
          const blob = blobOf(got.b, got.type);
          keep(fid, j.id, { blob, h: got.h, z: got.z });
          j.resolve(URL.createObjectURL(blob));
        } else {
          j.resolve(null);
        }
      }
    }
  }
}

/** The family recipe's photo to show at [size] ('small' cards, 'medium' the recipe page; default the original): an
 * object URL or a website address, or null. One fetch per photo and size, ever; a larger one kept does too. */
export function familyPhotoUrl(fid, id, size = 'original') {
  const k = `${fid}/${id}|${size}`;
  if (urls.has(k)) return urls.get(k);
  const p = fromCache(fid, id, size).then((hit) => hit || new Promise((resolve) => {
    waiting.set(k, { fid, id, size, resolve });
    timer ??= setTimeout(flush, 60);
  }));
  urls.set(k, p);
  return p;
}

/** Forgets the photos of a family this browser no longer belongs to (and everything when signing out). */
export async function forgetFamilyPhotos() {
  urls.clear();
  try { if (typeof caches !== 'undefined') await caches.delete(CACHE); } catch { /* nothing kept */ }
}
