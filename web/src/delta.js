// Delta reads for the website (Todd's cost audit, 2026-12-01), the browser twin of the phones' SyncCursors.
//
// Before: every visit listened to users/{uid}/recipes (and plan, grocery, pantry) whole. Firestore bills one read per
// document a new listener returns, and the browser's cache does not change that once the last visit is more than 30
// minutes old, so each visit cost the whole box: 1,211 reads for Todd's 951 recipes.
//
// Now: the first visit (and one every 30 days) reads a collection whole, as before, and notes in localStorage the
// newest `_m` it saw and how many documents it held. Later visits draw the page from the browser's own Firestore cache
// (a cache-only listener, free) and ask the server only for documents whose `_m` is at or after that mark. Every
// writer of these collections stamps `_m` (the phones since 1.0.36, this site's pushFields), so nothing is missed; a
// document from a very old app comes in with the 30-day read. If the browser's cache holds fewer documents than were
// noted (cleared or evicted), that visit reads whole again.

export const FULL_EVERY_MS = 30 * 24 * 60 * 60 * 1000;
const PREFIX = 'coquina.delta.';

/** The collections whose writers stamp `_m`; the same list as pushFields' DELTA_SYNCED. */
export const DELTA_SYNCED = /^(users\/[^/]+\/(recipes|pantry|plan|grocery)|families\/[^/]+\/(plan|grocery|pantry|mealWishes|recipes))$/; // family pantry: 2026-12-01; family wishes and recipe snapshots: db review CP-4 (the server stamps `_m` on writes from older apps)

/** A cursor as kept: {s, ns} = the newest `_m` seen (seconds, nanoseconds), n = documents then, full = epoch ms. */
export function decodeCursor(text) {
  if (typeof text !== 'string' || !text) return null;
  try {
    const j = JSON.parse(text);
    const ok = (v) => Number.isInteger(v) && v >= 0;
    if (!j || !ok(j.s) || !ok(j.ns) || j.ns >= 1e9 || !ok(j.n) || !ok(j.full)) return null;
    return { s: j.s, ns: j.ns, n: j.n, full: j.full };
  } catch {
    return null;
  }
}

export function encodeCursor(c) {
  return JSON.stringify({ s: c.s, ns: c.ns, n: c.n, full: c.full });
}

/** 'delta' with the cursor, or 'full'. */
export function planFor(cursor, nowMs) {
  if (!cursor || cursor.full > nowMs || nowMs - cursor.full >= FULL_EVERY_MS) return { mode: 'full' };
  return { mode: 'delta', cursor };
}

/** The greater of two {s, ns} marks (either may be null). */
export function laterOf(a, b) {
  if (!a) return b || null;
  if (!b) return a;
  return a.s > b.s || (a.s === b.s && a.ns >= b.ns) ? a : b;
}

/** The newest `_m` among Firestore documents' data (Timestamps with seconds / nanoseconds), or null. */
export function newestStamp(datas) {
  let best = null;
  for (const d of datas) {
    const m = d && d._m;
    if (!m || typeof m.seconds !== 'number' || typeof m.nanoseconds !== 'number') continue;
    best = laterOf(best, { s: m.seconds, ns: m.nanoseconds });
  }
  return best;
}

export function cursorKey(path) {
  return PREFIX + path;
}

export function readCursor(storage, path) {
  try {
    return decodeCursor(storage.getItem(cursorKey(path)));
  } catch {
    return null;
  }
}

export function writeCursor(storage, path, c) {
  try {
    if (c) storage.setItem(cursorKey(path), encodeCursor(c));
    else storage.removeItem(cursorKey(path));
  } catch {
    // the cursor only saves reads
  }
}
