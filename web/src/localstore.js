// "Saved in this browser": Todd's choice (2026-11-30) for a person with no feature pack. The server's sync gate
// (firestore.rules mayCloudSync) refuses their saves to users/{uid}/recipes|plan|pantry|grocery, so the website keeps
// those documents in this browser's localStorage instead, in exactly the cloud format (fields + per-field `_ts` +
// isDeleted tombstones, written with stampedWrite). The phone's free tier does the same on the phone. When the person
// gets a pack, store.js moves every local document up to their account with pushFields and clears this copy.
//
// Pure helpers first (node --test loads this file); the localStorage part needs a browser.
import { stampedWrite, isLive, tombstoneWrite } from './model.js';

/** The collections the server's sync gate covers (keep in step with firestore.rules mayCloudSync). */
export const LOCAL_SEGMENTS = ['recipes', 'plan', 'pantry', 'grocery'];
export const BACKUP_KIND = 'coquina-browser-backup';

/**
 * Pure: applies [fields] to one document the way pushFields does in the cloud. [current] is the local copy, else the
 * cloud copy the person sees (so an edit to a recipe that came from the phone keeps all its other fields), else null.
 * Returns the new whole document, or null when nothing changed. [tombstoneSpec] (model.js tombstoneSpecFor): a delete
 * ({isDeleted: true}) then clears the content as the cloud's does.
 */
export function applyLocal(current, fields, now, tombstoneSpec = null) {
  // A delete clears the content here too (model.js tombstoneWrite), as it does in the cloud.
  const write = fields.isDeleted === true && tombstoneSpec ? tombstoneWrite(current, tombstoneSpec, now) : stampedWrite(current, fields, now);
  if (!write) return null;
  const { _ts: ts, ...rest } = write;
  const base = current ? { ...current } : {};
  delete base.id;
  return { ...base, ...rest, _ts: { ...(current?._ts || {}), ...ts } };
}

/** Pure: what the person sees: the cloud documents with the local ones laid over them, deleted ones left out. */
export function mergeViews(cloud, local) {
  const out = new Map();
  for (const [id, d] of cloud) out.set(id, d);
  for (const [id, d] of Object.entries(local || {})) {
    if (isLive(d)) out.set(id, { ...d, id });
    else out.delete(id);
  }
  return out;
}

/** Pure: the fields to send up when moving a local document to the cloud (pushFields stamps them afresh). */
export function fieldsForUpload(d) {
  const { _ts, id, _m, ...fields } = d;
  return fields;
}

/** Pure: a backup file's contents for [uid]'s local documents. */
export function backupOf(uid, all, now) {
  const out = { kind: BACKUP_KIND, version: 1, savedAt: new Date(now).toISOString(), uid };
  for (const seg of LOCAL_SEGMENTS) out[seg] = all[seg] || {};
  return out;
}

/** Pure: checks a backup file; returns {segment: {id: doc}} of the documents in it, or throws a plain-words Error. */
export function readBackup(json) {
  let b;
  try { b = typeof json === 'string' ? JSON.parse(json) : json; } catch { throw new Error("That file isn't a Coquina backup."); }
  if (!b || b.kind !== BACKUP_KIND || b.version !== 1) throw new Error("That file isn't a Coquina backup.");
  const out = {};
  for (const seg of LOCAL_SEGMENTS) {
    const docs = b[seg];
    if (docs == null) continue;
    if (typeof docs !== 'object' || Array.isArray(docs)) throw new Error('That backup file is damaged.');
    out[seg] = {};
    for (const [id, d] of Object.entries(docs)) {
      if (!/^[A-Za-z0-9_-]{1,64}$/.test(id) || !d || typeof d !== 'object' || Array.isArray(d)) continue;
      out[seg][id] = d;
    }
  }
  return out;
}

/** Pure: how many live documents of each kind. */
export function countsOf(all) {
  const n = {};
  for (const seg of LOCAL_SEGMENTS) n[seg] = Object.values(all[seg] || {}).filter(isLive).length;
  return n;
}

// ------------------------------------------------------------------------------------------- localStorage

const key = (uid, seg) => `coquina.browser.${uid}.${seg}`;
const listeners = new Set();

/** {id: doc} of one collection in this browser. */
export function readLocal(uid, seg) {
  try {
    const raw = globalThis.localStorage?.getItem(key(uid, seg));
    const v = raw ? JSON.parse(raw) : {};
    return v && typeof v === 'object' && !Array.isArray(v) ? v : {};
  } catch {
    return {};
  }
}

export function readAllLocal(uid) {
  const all = {};
  for (const seg of LOCAL_SEGMENTS) all[seg] = readLocal(uid, seg);
  return all;
}

/** Writes one collection; throws an Error with a plain message when the browser's storage is full. */
export function writeLocal(uid, seg, docs) {
  try {
    if (Object.keys(docs).length) localStorage.setItem(key(uid, seg), JSON.stringify(docs));
    else localStorage.removeItem(key(uid, seg));
  } catch (e) {
    const err = new Error("This browser's storage for Coquina is full, so that wasn't saved. Download a backup from Account.");
    err.code = 'local-full';
    err.cause = e;
    throw err;
  }
  for (const fn of listeners) fn(uid, seg);
}

export function hasLocal(uid) {
  return LOCAL_SEGMENTS.some((seg) => Object.keys(readLocal(uid, seg)).length > 0);
}

export function clearLocal(uid, seg) {
  writeLocal(uid, seg, {});
}

/** [fn](uid, seg) on every local change, in this tab or another one. Returns the unsubscribe function. */
export function onLocalChange(fn) {
  listeners.add(fn);
  return () => listeners.delete(fn);
}

globalThis.addEventListener?.('storage', (e) => {
  const m = /^coquina\.browser\.([^.]+)\.([a-z]+)$/.exec(e.key || '');
  if (m) for (const fn of listeners) fn(m[1], m[2]);
});
