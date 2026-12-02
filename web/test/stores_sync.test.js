// The stores the website sets up (src/stores_sync.js) must read and write users/{uid}/settings/stores exactly as the
// phone does: the changes are the app's own (coquina-app packages/core/src/grocery/storeBook.ts + storeSync.ts, bundled
// as build.mjs bundles them; test/core.js). Todd 2026-12-01: "is there a reason stores aren't setup-able in web?"
import assert from 'node:assert/strict';
import { coreTest as test, bundle } from './core.js';

const m = await bundle(`export * from './src/stores_sync.js';
export { StoreSync } from '@coquina/core-src/grocery/storeSync';
export { StoreBook } from '@coquina/core-src/grocery/storeBook';
export { AislePath, CheckOff } from '@coquina/core-src/grocery/aislePath';`);
const {
  storesFromDoc, liveStores, storeNames, storeEntry, storeKey, cleanStoreName, addStore, renameStore, removeStore,
  restoreStore, moveStore, sortStore, storeWrites, bookOf, MAX_STORES, STORE_SORTS, StoreSync, StoreBook, AislePath, CheckOff,
} = m ?? {};

/** Firestore's setDoc(..., { merge: true }): nested maps merge, everything else is replaced. */
function setMerge(doc, changes) {
  const merge = (a, b) => {
    const out = { ...(a || {}) };
    for (const [k, v] of Object.entries(b)) {
      out[k] = v && typeof v === 'object' && !Array.isArray(v) && out[k] && typeof out[k] === 'object' ? merge(out[k], v) : v;
    }
    return out;
  };
  return merge(doc, { v: 1, stores: changes });
}
const names = (doc) => liveStores(storesFromDoc(doc)).map(([, e]) => e.name);

/** A doc as the phone writes it on its first sync (StoreSync.stamp + entryDoc). */
const phoneDoc = {
  v: 1,
  stores: {
    kroger: { name: 'Kroger', order: 0, sort: 'az', path: '{"items":{"milk":[0,1]},"categories":{},"trips":1}', deleted: false,
      _ts: { name: 1000, order: 0, sort: 1000, path: 1000, deleted: 1000 } },
    aldi: { name: 'Aldi', order: 1, sort: 'path', path: null, deleted: false, _ts: { name: 1000, order: 0, sort: 0, path: 0, deleted: 1000 } },
    walmart: { name: 'Walmart', order: 2, sort: 'path', path: null, deleted: true, _ts: { name: 900, order: 0, sort: 0, path: 950, deleted: 950 } },
  },
};

test("reads the phone's doc: live stores in order, removed ones left out", () => {
  const m = storesFromDoc(phoneDoc);
  assert.deepEqual(names(phoneDoc), ['Kroger', 'Aldi']);
  assert.equal(m.get('kroger').sort, 'az');
  assert.equal(storeEntry(m, 'KROGER ').name, 'Kroger');
  assert.equal(storeEntry(m, 'walmart'), null);
  assert.equal(storesFromDoc(null).size, 0);
  assert.equal(storesFromDoc({ stores: { wrong: { name: 'Meijer' }, x: 5 } }).size, 0, 'a key must be its name');
});

test('names as the phone keeps them', () => {
  assert.equal(storeKey('  Azure   Standard '), 'azure standard');
  assert.equal(cleanStoreName(' Azure   Standard '), 'Azure Standard');
  assert.equal(cleanStoreName('x'.repeat(41)), null);
  assert.equal(cleanStoreName('  '), null);
});

test('add: at the end, place/sort/path unstamped; a removed one comes back stamped', () => {
  let doc = setMerge(phoneDoc, addStore(storesFromDoc(phoneDoc), 'Meijer', 2000));
  assert.deepEqual(names(doc), ['Kroger', 'Aldi', 'Meijer']);
  assert.deepEqual(doc.stores.meijer._ts, { name: 2000, order: 0, sort: 0, path: 0, deleted: 2000 });
  assert.equal(addStore(storesFromDoc(doc), 'meijer', 2100), null, 'already there');
  assert.equal(addStore(storesFromDoc(doc), '', 2100), null);
  doc = setMerge(doc, addStore(storesFromDoc(doc), 'Walmart', 3000));
  assert.deepEqual(names(doc), ['Kroger', 'Aldi', 'Meijer', 'Walmart']);
  assert.equal(doc.stores.walmart._ts.deleted, 3000);
  assert.equal(doc.stores.walmart._ts.order, 3000);
});

test('no more than the phone holds', () => {
  let doc = { v: 1, stores: {} };
  for (let i = 0; i < MAX_STORES; i++) doc = setMerge(doc, addStore(storesFromDoc(doc), `S${i}`, i + 1));
  assert.equal(addStore(storesFromDoc(doc), 'One more', 99), null);
});

test('rename: the old store is taken away, the new one keeps its place, sort and path', () => {
  const doc = setMerge(phoneDoc, renameStore(storesFromDoc(phoneDoc), 'Kroger', 'Kroger Scottsville Rd', 2000));
  assert.deepEqual(names(doc), ['Kroger Scottsville Rd', 'Aldi']);
  const e = storesFromDoc(doc).get('kroger scottsville rd');
  assert.equal(e.sort, 'az');
  assert.equal(e.path, phoneDoc.stores.kroger.path);
  assert.equal(doc.stores.kroger.deleted, true);
  assert.equal(doc.stores.kroger.path, null);
  assert.equal(doc.stores.kroger.name, 'Kroger', 'the removed entry keeps its name');
  assert.equal(renameStore(storesFromDoc(phoneDoc), 'Kroger', 'aldi', 2000), null, "another store's name");
  const cased = setMerge(phoneDoc, renameStore(storesFromDoc(phoneDoc), 'Aldi', 'ALDI', 2000));
  assert.deepEqual(names(cased), ['Kroger', 'ALDI']);
  assert.deepEqual(Object.keys(renameStore(storesFromDoc(phoneDoc), 'Aldi', 'ALDI', 2000)), ['aldi']);
});

test('remove and Undo', () => {
  const before = storeEntry(storesFromDoc(phoneDoc), 'Kroger');
  let doc = setMerge(phoneDoc, removeStore(storesFromDoc(phoneDoc), 'Kroger', 2000));
  assert.deepEqual(names(doc), ['Aldi']);
  assert.equal(doc.stores.kroger._ts.deleted, 2000);
  doc = setMerge(doc, restoreStore(before, 2100));
  assert.deepEqual(names(doc), ['Kroger', 'Aldi']);
  assert.equal(storesFromDoc(doc).get('kroger').path, phoneDoc.stores.kroger.path);
  assert.equal(removeStore(storesFromDoc(phoneDoc), 'Costco', 1), null);
});

test('move writes every place that changes, stamped', () => {
  const doc = setMerge(phoneDoc, moveStore(storesFromDoc(phoneDoc), 'Aldi', -1, 2000));
  assert.deepEqual(names(doc), ['Aldi', 'Kroger']);
  assert.equal(doc.stores.aldi._ts.order, 2000);
  assert.equal(doc.stores.kroger._ts.order, 2000);
  assert.equal(doc.stores.kroger._ts.path, 1000, 'nothing else touched');
  assert.equal(moveStore(storesFromDoc(phoneDoc), 'Kroger', -1, 2000), null);
});

test('sort: only that field, stamped', () => {
  const ch = sortStore(storesFromDoc(phoneDoc), 'Aldi', 'aisle', 2000);
  assert.deepEqual(ch, { aldi: { sort: 'aisle', _ts: { sort: 2000 } } });
  assert.equal(sortStore(storesFromDoc(phoneDoc), 'Aldi', 'path', 2000), null, 'unchanged');
  assert.equal(sortStore(storesFromDoc(phoneDoc), 'Aldi', 'nope', 2000), null);
});

test("the pills: the account's stores, then stores items name that it doesn't have", () => {
  assert.deepEqual(storeNames(storesFromDoc(phoneDoc), ['aldi', 'Costco', '', 'costco']), ['Kroger', 'Aldi', 'Costco']);
  assert.deepEqual(storeNames(new Map(), ['Meijer']), ['Meijer']);
});

test("every change is the phone's: the doc after the website's write reads exactly as StoreSync.stamp makes it", () => {
  const entries = storesFromDoc(phoneDoc);
  const ops = [
    (b) => b.add('Meijer'), (b) => b.rename('Kroger', 'Kroger East'), (b) => b.remove('Aldi'), (b) => b.move('Aldi', -1),
    (b) => b.sortBy('Aldi', 'az'), (b) => b.add('Walmart'),
  ];
  for (const op of ops) {
    const book = op(bookOf(entries));
    const want = StoreSync.stamp(entries, book, 5000);
    const got = storesFromDoc(setMerge(phoneDoc, storeWrites(entries, book, 5000) ?? {}));
    const text = (es) => JSON.stringify([...es].sort(([a], [b]) => (a < b ? -1 : 1)).map(([k, e]) => [k, StoreSync.entryDoc(e)]));
    assert.equal(text(got), text(want));
  }
  assert.equal(storeWrites(entries, bookOf(entries), 5000), null, 'nothing changed, nothing written');
});

test('a learned path (a trip, or Move up / down) is written alone, stamped', () => {
  const entries = storesFromDoc(phoneDoc);
  const book = bookOf(entries);
  const item = (key, category) => ({ key, category, name: key });
  const learned = book.placed('Aldi', item('eggs', 'DAIRY_EGGS'), null, null, [item('eggs', 'DAIRY_EGGS')]);
  const w = storeWrites(entries, learned, 6000);
  assert.deepEqual(Object.keys(w), ['aldi']);
  assert.deepEqual(Object.keys(w.aldi), ['path', '_ts']);
  assert.deepEqual(w.aldi._ts, { path: 6000 });
  assert.ok(AislePath.fromJson(JSON.parse(w.aldi.path)).learned);
});

test("the sorts are the app's, in its order", () => {
  assert.deepEqual(STORE_SORTS, [['path', 'Your usual path'], ['az', 'A-Z'], ['aisle', 'By aisle']]);
  assert.equal(MAX_STORES, StoreBook.MAX_STORES);
  assert.ok(CheckOff);
});
