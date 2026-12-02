// Todd (2026-12-01): "is there a reason stores aren't setup-able in web?" The person's stores follow the account at
// users/{uid}/settings/stores, the doc the phone app reads and writes (coquina-app packages/core/src/grocery/
// storeSync.ts has the rules and the merge; apps/mobile/src/services/storeSync.ts does the phone's side). This is the
// website's copy of the doc format and of how an edit is stamped, kept here rather than taken from the app through
// coquina-core.ref so the website does not wait on the app's pull request. Pure, so it is unit-tested
// (test/stores_sync.test.js).
//
// The doc: { v: 1, stores: { <key>: { name, order, sort, path, deleted, _ts: { name, order, sort, path, deleted } } } }.
// <key> is the name lower-cased with spaces squeezed ("azure standard"). Each field is last-writer-wins on its own
// epoch-millis stamp, so the website writes only the fields it changes, each with its stamp (setDoc merge: true), and
// the phones merge. Taking a store away writes deleted: true (never removes the entry), so the removal reaches every
// phone. `path` is the phone's learned walking order (AislePath JSON); the website reads it and never edits it.

export const MAX_STORE_NAME = 40; // StoreBook.MAX_NAME
export const MAX_STORES = 20; // StoreBook.MAX_STORES
export const STORE_SORTS = Object.freeze([['path', 'Your usual path'], ['az', 'A-Z'], ['aisle', 'By aisle']]);
const FIELDS = ['name', 'order', 'sort', 'path', 'deleted'];
const SORTS = new Set(['path', 'az', 'aisle']);
const isMap = (v) => typeof v === 'object' && v !== null && !Array.isArray(v);

/** StoreBook.norm: the key a store is known by. */
export const storeKey = (name) => String(name ?? '').trim().toLowerCase().replace(/\s+/g, ' ');

/** StoreBook.clean: a tidy name, or null when empty or too long. */
export function cleanStoreName(name) {
  const t = String(name ?? '').trim().replace(/\s+/g, ' ');
  return t.length === 0 || t.length > MAX_STORE_NAME ? null : t;
}

/** Firestore refuses a map key like `__x__`. */
const syncable = (key) => key !== '' && !/^__.*__$/.test(key);

/** The doc's stores by key (StoreSync.fromDoc); a missing doc is an empty map. */
export function storesFromDoc(d) {
  const out = new Map();
  if (!isMap(d) || !isMap(d.stores)) return out;
  for (const [k, v] of Object.entries(d.stores)) {
    if (!isMap(v) || typeof v.name !== 'string') continue;
    const name = cleanStoreName(v.name);
    if (name === null || storeKey(name) !== k) continue;
    const t = isMap(v._ts) ? v._ts : {};
    const ts = Object.fromEntries(FIELDS.map((f) => [f, typeof t[f] === 'number' && Number.isFinite(t[f]) ? t[f] : 0]));
    out.set(k, {
      name,
      order: typeof v.order === 'number' && Number.isFinite(v.order) ? v.order : 0,
      sort: SORTS.has(v.sort) ? v.sort : 'path',
      path: typeof v.path === 'string' && v.path !== '' ? v.path : null,
      deleted: v.deleted === true,
      ts,
    });
  }
  return out;
}

const byOrder = ([ka, a], [kb, b]) => a.order - b.order || (ka < kb ? -1 : ka > kb ? 1 : 0);

/** The stores still set up, in the person's order: [key, entry] pairs (StoreSync.live). */
export function liveStores(entries) {
  return [...entries].filter(([, e]) => !e.deleted).sort(byOrder).slice(0, MAX_STORES);
}

/**
 * The store names to show: the account's, in order, then any store an item on the list names that the account
 * doesn't have (as the phone's StoreBook.withNames; shown, not written).
 */
export function storeNames(entries, itemStores = []) {
  const names = liveStores(entries).map(([, e]) => e.name);
  const have = new Set(names.map(storeKey));
  for (const s of itemStores) {
    const c = cleanStoreName(s);
    if (c === null || have.has(storeKey(c))) continue;
    have.add(storeKey(c));
    names.push(c);
  }
  return names;
}

/** The account's entry for name, or null. */
export const storeEntry = (entries, name) => {
  const e = entries.get(storeKey(name));
  return e && !e.deleted ? e : null;
};

/** One store's fields with their stamps, as setDoc(merge) writes them: { key: { f: v, _ts: { f: now } } }. */
function write(key, fields, now) {
  return { [key]: { ...fields, _ts: Object.fromEntries(Object.keys(fields).map((f) => [f, now])) } };
}

const nextOrder = (entries) => Math.max(-1, ...liveStores(entries).map(([, e]) => e.order)) + 1;

/**
 * Adds a store at the end, as the phone's StoreBook.add: null when the name is empty, too long, already set up, or
 * there are MAX_STORES. A new store's place, sort and path go in unstamped (the phone's rule for a new store); one
 * that was taken away before comes back at the end.
 */
export function addStore(entries, name, now) {
  const c = cleanStoreName(name);
  if (c === null || !syncable(storeKey(c)) || storeEntry(entries, c) || liveStores(entries).length >= MAX_STORES) return null;
  const key = storeKey(c);
  const order = nextOrder(entries);
  if (entries.has(key)) return write(key, { name: c, deleted: false, order }, now);
  return { [key]: { name: c, order, sort: 'path', path: null, deleted: false, _ts: { name: now, order: 0, sort: 0, path: 0, deleted: now } } };
}

/**
 * Renames a store, as StoreBook.rename: null when the new name is empty, too long, or another store's. Only the case
 * or spacing changed: just the name. Otherwise the old store is taken away and the new one keeps its place, sort and
 * learned path.
 */
export function renameStore(entries, from, to, now) {
  const old = storeEntry(entries, from);
  const c = cleanStoreName(to);
  if (!old || c === null || !syncable(storeKey(c))) return null;
  const was = storeKey(old.name);
  const key = storeKey(c);
  if (key === was) return c === old.name ? null : write(key, { name: c }, now);
  if (storeEntry(entries, c)) return null;
  return {
    ...write(was, { deleted: true, path: null }, now),
    ...write(key, { name: c, order: old.order, sort: old.sort, path: old.path, deleted: false }, now),
  };
}

/** Takes a store away (its items go back to All: the caller clears their store), as StoreBook.remove. */
export function removeStore(entries, name, now) {
  const e = storeEntry(entries, name);
  return e ? write(storeKey(e.name), { deleted: true, path: null }, now) : null;
}

/** Undo for removeStore: [before] is the entry as it was. */
export function restoreStore(before, now) {
  return write(storeKey(before.name), { name: before.name, order: before.order, sort: before.sort, path: before.path, deleted: false }, now);
}

/** Moves a store by `by` places (negative = earlier), as StoreBook.move: every place that changes is written. */
export function moveStore(entries, name, by, now) {
  const live = liveStores(entries);
  const i = live.findIndex(([k]) => k === storeKey(name));
  if (i < 0) return null;
  const j = Math.min(Math.max(i + by, 0), live.length - 1);
  if (i === j) return null;
  const l = [...live];
  const [moved] = l.splice(i, 1);
  l.splice(j, 0, moved);
  let out = {};
  l.forEach(([k, e], n) => { if (e.order !== n) out = { ...out, ...write(k, { order: n }, now) }; });
  return out;
}

/** A store's list sort ('path' | 'az' | 'aisle'), as StoreBook.sortBy. */
export function sortStore(entries, name, sort, now) {
  const e = storeEntry(entries, name);
  if (!e || !SORTS.has(sort) || e.sort === sort) return null;
  return write(storeKey(e.name), { sort }, now);
}
