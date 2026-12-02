// The Pantry page's "Probably low: cumin, flour. Add to list?" card (#148). Its Add puts every low item on the grocery
// list through #130's core path (grocery_core.js pantryItemsToList: the phone's pantryGroceryItem, merged by
// GroceryLists.merge as Add to list merges one item), and the view no longer calls the removed model.js
// newGroceryFields.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { coreTest as test, load, web as webDir } from './core.js';

const G = await load('grocery_core.js').catch(() => null);

/** As pushFields: a new document, or the fields merged into the one there. */
function apply(docs, writes) {
  const out = new Map(docs.map((d) => [d.id, d]));
  for (const w of writes) out.set(w.id, w.create ? { id: w.id, ...w.fields } : { ...out.get(w.id), ...w.fields });
  return [...out.values()];
}
const pantry = (id, name, more = {}) => ({ id, name, category: 'SPICES', level: 'FULL', ...more });

test('Probably low -> Add: every low item becomes a hand-added line with its brand, after the list', () => {
  const docs = [{ id: 'g1', ...G.itemFields(G.itemFromTyped('2 lb chicken thighs'), 3) }];
  const low = [pantry('p1', 'Ground Cumin', { brand: 'McCormick' }), pantry('p2', 'Flour', { category: 'BAKING' })];
  const writes = G.pantryItemsToList(docs, low);
  assert.equal(writes.length, 2);
  assert.ok(writes.every((w) => w.create && typeof w.id === 'string' && w.id !== ''));
  const after = apply(docs, writes);
  const cumin = after.find((d) => d.name === 'Ground Cumin');
  assert.equal(cumin.brand, 'McCormick');
  assert.equal(cumin.manual, true);
  assert.equal(cumin.checked, false);
  assert.equal(cumin.isDeleted, false);
  assert.equal(cumin.key, G.groceryKey('Ground Cumin'));
  assert.ok(writes.every((w) => w.fields.sortOrder > 3), 'after what the list holds');
});

test('Probably low -> Add: an item already waiting on the list merges into its line, not a second one', () => {
  const docs = [{ id: 'g1', ...G.itemFields(G.itemFromPantry(pantry('x', 'Ground Cumin')), 1) }];
  const writes = G.pantryItemsToList(docs, [pantry('p1', 'Ground Cumin'), pantry('p2', 'Flour')]);
  const after = apply(docs, writes).filter((d) => !d.isDeleted);
  assert.equal(after.filter((d) => d.key === G.groceryKey('Ground Cumin')).length, 1);
  assert.equal(after.filter((d) => d.key === G.groceryKey('Flour')).length, 1);
  assert.equal(writes.filter((w) => w.create).length, 1, 'only flour is new');
});

test('Probably low -> Add onto your own list while the family list shows: merged among themselves, stamped by time', () => {
  const now = Date.UTC(2026, 11, 2, 12);
  const writes = G.pantryItemsToList([], [pantry('p1', 'Cumin'), pantry('p2', 'cumin'), pantry('p3', 'Flour')], { own: true, now });
  assert.equal(writes.length, 2);
  assert.deepEqual(writes.map((w) => w.fields.sortOrder), [Math.floor(now / 1000), Math.floor(now / 1000) + 1]);
  assert.ok(writes.every((w) => w.create));
});

test('the Pantry view uses that path and nothing calls the removed newGroceryFields', () => {
  const view = readFileSync(join(webDir, 'src', 'views', 'pantry.js'), 'utf8');
  assert.match(view, /pantryItemsToList\(/);
  assert.doesNotMatch(view, /newGroceryFields/);
  assert.doesNotMatch(readFileSync(join(webDir, 'src', 'model.js'), 'utf8'), /export function newGroceryFields/);
});
