// Todd (2026-12-01): "is there a reason stores aren't setup-able in web?" The person's stores follow the account at
// users/{uid}/settings/stores, the doc the phone app reads and writes. The rules are the app's own (coquina-app
// packages/core/src/grocery/storeBook.ts and storeSync.ts, through coquina-core.ref): every change here is the phone's
// StoreBook change (add, rename, move, remove, sort, a learned path) stamped by the phone's StoreSync.stamp. What this
// file adds is the website's write: only the fields whose stamp moved (setDoc merge: true), so a change made here
// never overwrites a field another device changed. Unit-tested with the core (test/stores_sync.test.js).
//
// The doc: { v: 1, stores: { <key>: { name, order, sort, path, deleted, _ts: { name, order, sort, path, deleted } } } }.
// <key> is the name lower-cased with spaces squeezed ("azure standard"). Each field is last-writer-wins on its own
// epoch-millis stamp. Taking a store away writes deleted: true (never removes the entry), so the removal reaches every
// phone. `path` is the store's learned walking order (AislePath JSON): the phone and, since the website learns from
// check-offs in a store's list and from Move up / Move down too, this site.
import { StoreBook, STORE_SORTS as CORE_SORTS } from '@coquina/core-src/grocery/storeBook';
import { StoreSync, STORE_SYNC_FIELDS } from '@coquina/core-src/grocery/storeSync';

export const MAX_STORE_NAME = StoreBook.MAX_NAME;
export const MAX_STORES = StoreBook.MAX_STORES;
/** [wire, label] in the app's order. */
export const STORE_SORTS = Object.freeze(CORE_SORTS.map((s) => [s.wire, s.label]));

/** StoreBook.norm: the key a store is known by. */
export const storeKey = (name) => StoreBook.norm(String(name ?? ''));

/** StoreBook.clean: a tidy name, or null when empty or too long. */
export const cleanStoreName = (name) => StoreBook.clean(String(name ?? ''));

/** The doc's stores by key (StoreSync.fromDoc); a missing doc is an empty map. */
export const storesFromDoc = (d) => StoreSync.fromDoc(d);

/** The stores still set up, in the person's order: [key, entry] pairs (StoreSync.live). */
export const liveStores = (entries) => StoreSync.live(entries);

/** The account's stores as the phone's book (names, order, sorts, paths), with this browser's own memory (`local`: what
 * went to which store last time, a trip not yet learned) for the stores still there. */
export const bookOf = (entries, local = StoreBook.EMPTY) => StoreSync.toBook(entries, local);

/**
 * The store names to show: the account's, in order, then any store an item on the list names that the account
 * doesn't have (the phone's StoreBook.withNames; shown, not written).
 */
export const storeNames = (entries, itemStores = []) => bookOf(entries).withNames(itemStores).stores;

/** The account's entry for name, or null. */
export const storeEntry = (entries, name) => {
  const e = entries.get(storeKey(name));
  return e && !e.deleted ? e : null;
};

/**
 * What to write for `book` (the account's stores after a change on this device), stamped at `now` by the phone's
 * StoreSync.stamp: per store, only the fields whose stamp moved, with those stamps; a store new to the doc whole. Null
 * when nothing changed.
 */
export function storeWrites(entries, book, now) {
  const merged = StoreSync.stamp(entries, book, now);
  const out = {};
  for (const k of StoreSync.changed(entries, merged)) {
    const b = entries.get(k);
    const m = merged.get(k);
    if (b === undefined) {
      out[k] = StoreSync.entryDoc(m);
      continue;
    }
    const fields = {};
    const ts = {};
    for (const f of STORE_SYNC_FIELDS) {
      if (m.ts[f] === b.ts[f] && JSON.stringify(m[f]) === JSON.stringify(b[f])) continue;
      fields[f] = m[f];
      ts[f] = m.ts[f];
    }
    if (Object.keys(fields).length) out[k] = { ...fields, _ts: ts };
  }
  return Object.keys(out).length ? out : null;
}

const change = (entries, op, now, local) => {
  const before = bookOf(entries, local);
  const after = op(before);
  return after === before ? null : storeWrites(entries, after, now);
};

/** Adds a store at the end (StoreBook.add): null when the name is empty, too long, already set up, or there are
 * MAX_STORES. */
export function addStore(entries, name, now) {
  const c = cleanStoreName(name);
  if (c === null || !StoreSync.syncable(storeKey(c))) return null;
  return change(entries, (b) => b.add(c), now);
}

/** Renames a store (StoreBook.rename): null when the new name is empty, too long, or another store's. The new name
 * keeps the store's sort and learned path; the old entry is taken away. */
export function renameStore(entries, from, to, now) {
  const c = cleanStoreName(to);
  if (c === null || !StoreSync.syncable(storeKey(c))) return null;
  return change(entries, (b) => b.rename(from, c), now);
}

/** Takes a store away (StoreBook.remove; its items go back to All: the caller clears their store). */
export const removeStore = (entries, name, now) => change(entries, (b) => b.remove(name), now);

/** Undo for removeStore: [before] is the entry as it was (the website's Undo; the phone has none). */
export function restoreStore(before, now) {
  const fields = { name: before.name, order: before.order, sort: before.sort, path: before.path, deleted: false };
  return { [storeKey(before.name)]: { ...fields, _ts: Object.fromEntries(Object.keys(fields).map((f) => [f, now])) } };
}

/** Moves a store by `by` places (negative = earlier), as StoreBook.move. */
export const moveStore = (entries, name, by, now) => change(entries, (b) => b.move(name, by), now);

/** A store's list sort ('path' | 'az' | 'aisle'), as StoreBook.sortBy. */
export function sortStore(entries, name, sort, now) {
  if (!STORE_SORTS.some(([w]) => w === sort)) return null;
  return change(entries, (b) => (b.find(name) === null || b.sortOf(name) === sort ? b : b.sortBy(name, sort)), now);
}
