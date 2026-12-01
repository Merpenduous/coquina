// Family box photos on the website (Todd, 2026-12-01: the recipes he imported into the family box showed no photos).
// The photos stay server-only in Storage; the familyBoxPhotos callable hands a member up to 12 at a time after checking
// membership. Each photo is kept in this browser's Cache Storage once fetched, so a visit after the first downloads
// nothing it already has; cards ask only as they come near the screen, and asks made close together share one call.
import { call } from './firebase.js';

const CACHE = 'coquina-family-photos-v1';
const BATCH = 12;
const urls = new Map(); // `${fid}/${id}` -> Promise<string|null>
let waiting = new Map(); // `${fid}/${id}` -> {fid, id, resolve}
let timer = null;

const keyUrl = (fid, id) => `${location.origin}/__family-photo/${encodeURIComponent(fid)}/${encodeURIComponent(id)}`;

async function fromCache(fid, id) {
  try {
    if (typeof caches === 'undefined') return null;
    const c = await caches.open(CACHE);
    const r = await c.match(keyUrl(fid, id));
    if (!r) return null;
    const web = r.headers.get('x-web-photo');
    if (web) return web;
    return URL.createObjectURL(await r.blob());
  } catch {
    return null;
  }
}

async function keep(fid, id, got) {
  try {
    if (typeof caches === 'undefined') return;
    const c = await caches.open(CACHE);
    if (got.u) await c.put(keyUrl(fid, id), new Response('', { headers: { 'x-web-photo': got.u } }));
    else await c.put(keyUrl(fid, id), new Response(got.blob, { headers: { 'content-type': 'image/jpeg', 'x-photo-hash': got.h || '' } }));
  } catch {
    // a full or private-mode cache: shown this visit only
  }
}

function blobOf(b64) {
  const s = atob(b64);
  const bytes = new Uint8Array(s.length);
  for (let i = 0; i < s.length; i++) bytes[i] = s.charCodeAt(i);
  return new Blob([bytes], { type: 'image/jpeg' });
}

async function flush() {
  timer = null;
  const jobs = [...waiting.values()];
  waiting = new Map();
  const byFamily = new Map();
  for (const j of jobs) byFamily.set(j.fid, [...(byFamily.get(j.fid) || []), j]);
  for (const [fid, list] of byFamily) {
    for (let at = 0; at < list.length; at += BATCH) {
      const part = list.slice(at, at + BATCH);
      let photos = {};
      try {
        photos = (await call('familyBoxPhotos', { familyId: fid, ids: part.map((j) => j.id) }))?.photos || {};
      } catch {
        // offline or refused: asked again next visit
        for (const j of part) urls.delete(`${fid}/${j.id}`);
      }
      for (const j of part) {
        const got = photos[j.id];
        if (got && typeof got.u === 'string') {
          keep(fid, j.id, { u: got.u });
          j.resolve(got.u);
        } else if (got && typeof got.b === 'string') {
          const blob = blobOf(got.b);
          keep(fid, j.id, { blob, h: got.h });
          j.resolve(URL.createObjectURL(blob));
        } else {
          j.resolve(null);
        }
      }
    }
  }
}

/** The family recipe's photo to show (an object URL or a website address), or null. One fetch per photo, ever. */
export function familyPhotoUrl(fid, id) {
  const k = `${fid}/${id}`;
  if (urls.has(k)) return urls.get(k);
  const p = fromCache(fid, id).then((hit) => hit || new Promise((resolve) => {
    waiting.set(k, { fid, id, resolve });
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
