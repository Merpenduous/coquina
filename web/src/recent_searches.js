// Todd's ask (2026-12-07): "recently searched" under the Recipes search box, as on the phone (coquina-app
// packages/core/src/search/recentSearches.ts, same rules: newest first, no repeats in any case, at most 8, two letters
// or more). Kept in this browser only (localStorage, per signed-in account), never synced: syncing it would cost
// server reads and writes, and anything that costs is a paid feature.

export const RECENT_SEARCHES_MAX = 8;
export const RECENT_SEARCH_MIN_LENGTH = 2;

/** The list with [text] added on top: trimmed, inner spaces folded, an earlier copy (any case) taken out, cut to the max. */
export function addRecent(list, text) {
  const term = String(text ?? '').trim().replace(/\s+/g, ' ');
  if (term.length < RECENT_SEARCH_MIN_LENGTH) return [...list];
  const key = term.toLowerCase();
  return [term, ...list.filter((s) => s.toLowerCase() !== key)].slice(0, RECENT_SEARCHES_MAX);
}

/** One search taken out (any case). */
export function removeRecent(list, text) {
  const key = String(text ?? '').trim().toLowerCase();
  return list.filter((s) => s.toLowerCase() !== key);
}

/** A JSON array of strings; anything else reads as empty. */
export function decodeRecent(saved) {
  if (!saved) return [];
  try {
    const v = JSON.parse(saved);
    return Array.isArray(v) ? v.filter((s) => typeof s === 'string' && s.trim() !== '').slice(0, RECENT_SEARCHES_MAX) : [];
  } catch {
    return [];
  }
}

const keyFor = (uid) => `coquina.recentSearches.${uid || 'none'}`;

/** This browser's recent searches for [uid] (null: signed out). */
export function recentSearches(uid, storage = globalThis.localStorage) {
  try { return decodeRecent(storage.getItem(keyFor(uid))); } catch { return []; }
}

function save(uid, list, storage) {
  try {
    if (list.length) storage.setItem(keyFor(uid), JSON.stringify(list));
    else storage.removeItem(keyFor(uid));
  } catch { /* storage off: nothing is remembered */ }
}

export function noteRecentSearch(uid, text, storage = globalThis.localStorage) {
  const before = recentSearches(uid, storage);
  const after = addRecent(before, text);
  if (after.length !== before.length || after.some((s, i) => s !== before[i])) save(uid, after, storage);
}

export const forgetRecentSearch = (uid, text, storage = globalThis.localStorage) => save(uid, removeRecent(recentSearches(uid, storage), text), storage);
export const clearRecentSearches = (uid, storage = globalThis.localStorage) => save(uid, [], storage);
