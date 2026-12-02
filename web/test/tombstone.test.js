// Deletes keep no content (privacy, 2026-12-02): the website's tombstone, the same shape as the server's nightly
// cleanup (firebase/functions/lib/tombstones.js) and the phones (coquina-app packages/core/src/sync/tombstones.ts).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { TOMBSTONE_SPECS, tombstoneSpecFor, tombstoneWrite, contentOf, stampedWrite, isLive } from '../src/model.js';
import { applyLocal } from '../src/localstore.js';

const require = createRequire(import.meta.url);
const server = require('../../firebase/functions/lib/tombstones.js');

const recipe = {
  title: 'Soup', description: 'Warm', ingredients: [{ raw: '1 onion' }], steps: [{ text: 'Cook' }], notes: 'Mom\'s',
  photoRef: 'users/u/recipes/r1/abc.jpg', servings: 4, isDeleted: false, id: 'r1', _m: { seconds: 1, nanoseconds: 0 },
  _ts: { title: 100, description: 100, ingredients: 100, steps: 100, notes: 300, photoRef: 101, servings: 100, isDeleted: 100 },
};

test('the website keeps the same tombstone shape as the server cleanup', () => {
  for (const [k, spec] of Object.entries(TOMBSTONE_SPECS)) assert.deepEqual(spec, server.SPECS[k], k);
  assert.deepEqual(server.ALWAYS_KEEP, ['isDeleted', '_ts', '_m', 'id']);
});

test('which paths clear content on delete: the delta-synced ones and the family wishes, never a group recipe', () => {
  assert.equal(tombstoneSpecFor('users/u/recipes'), TOMBSTONE_SPECS.recipes);
  assert.equal(tombstoneSpecFor('users/u/grocery'), TOMBSTONE_SPECS.grocery);
  assert.equal(tombstoneSpecFor('families/f/plan'), TOMBSTONE_SPECS.plan);
  assert.equal(tombstoneSpecFor('families/f/pantry'), TOMBSTONE_SPECS.pantry);
  assert.equal(tombstoneSpecFor('families/f/mealWishes'), TOMBSTONE_SPECS.mealWishes);
  assert.equal(tombstoneSpecFor('groups/g/recipes'), null, "the group owner's takedown may only touch isDeleted");
  assert.equal(tombstoneSpecFor('groups/g/mealTrains'), null);
  assert.equal(tombstoneSpecFor('families/f/recipes'), null);
  assert.equal(tombstoneSpecFor('users/u/mealWishes'), null);
});

test('a delete clears every content field, keeps the allowed ones, and stamps everything at one stamp past them all', () => {
  const w = tombstoneWrite(recipe, TOMBSTONE_SPECS.recipes, 200);
  assert.deepEqual(w, {
    title: '', description: null, ingredients: null, steps: null, notes: null, servings: null, isDeleted: true,
    _ts: { title: 301, description: 301, ingredients: 301, steps: 301, notes: 301, servings: 301, isDeleted: 301 },
  });
  // set(.., {merge: true}) leaves photoRef, id and _m alone
  assert.equal('photoRef' in w, false);
  assert.equal('id' in w, false);
  assert.equal('_m' in w, false);
});

test('the result is a delete that wins: no field is newer than isDeleted, so the phones\' merge keeps it deleted', () => {
  const w = tombstoneWrite(recipe, TOMBSTONE_SPECS.recipes, 1000);
  const after = { ...recipe, ...w, _ts: { ...recipe._ts, ...w._ts } };
  const del = after._ts.isDeleted;
  for (const [k, t] of Object.entries(after._ts)) assert.ok(t <= del || !(k in after), k);
  assert.equal(isLive(after), false);
  // an older edit from a phone that was offline loses to the cleared field
  assert.ok(after._ts.title > 900);
});

test('required fields get an empty value so every installed app can read the delete', () => {
  assert.deepEqual(tombstoneWrite({ key: 'milk', name: 'Milk', checked: false, _ts: { name: 5 } }, TOMBSTONE_SPECS.grocery, 10),
    { key: '', name: '', checked: null, isDeleted: true, _ts: { key: 10, name: 10, checked: 10, isDeleted: 10 } });
  const plan = tombstoneWrite({ epochDay: 20000, kind: 'RECIPE', title: 'Tacos', note: 'x', _ts: {} }, TOMBSTONE_SPECS.plan, 10);
  assert.deepEqual(plan, { title: '', note: null, isDeleted: true, _ts: { title: 10, note: 10, isDeleted: 10 } });
  assert.deepEqual(tombstoneWrite({ name: 'Salt', note: 'Kosher', _ts: {} }, TOMBSTONE_SPECS.pantry, 10).name, '');
});

test('a document that does not exist yet gets the bare tombstone; a clean tombstone needs no write', () => {
  assert.deepEqual(tombstoneWrite(null, TOMBSTONE_SPECS.recipes, 50), { isDeleted: true, _ts: { isDeleted: 50 } });
  assert.deepEqual(stampedWrite(null, { isDeleted: true }, 50), tombstoneWrite(null, TOMBSTONE_SPECS.recipes, 50));
  const clean = { isDeleted: true, title: '', notes: null, photoRef: 'p', _ts: { isDeleted: 9, title: 9, notes: 9 } };
  assert.equal(tombstoneWrite(clean, TOMBSTONE_SPECS.recipes, 50), null);
  // an old tombstone that still has content is cleaned by a second delete
  const old = { isDeleted: true, title: 'Soup', _ts: { isDeleted: 9, title: 4 } };
  assert.deepEqual(tombstoneWrite(old, TOMBSTONE_SPECS.recipes, 50), { title: '', isDeleted: true, _ts: { title: 50, isDeleted: 50 } });
});

test('Undo puts back exactly what the delete cleared', () => {
  const content = contentOf(recipe, TOMBSTONE_SPECS.recipes);
  assert.deepEqual(Object.keys(content).sort(), ['description', 'ingredients', 'isDeleted', 'notes', 'servings', 'steps', 'title'].filter((k) => k !== 'isDeleted').sort());
  const w = tombstoneWrite(recipe, TOMBSTONE_SPECS.recipes, 1000);
  const deleted = { ...recipe, ...w, _ts: { ...recipe._ts, ...w._ts } };
  const undo = stampedWrite(deleted, { ...content, isDeleted: false }, 1001);
  const back = { ...deleted, ...undo, _ts: { ...deleted._ts, ...undo._ts } };
  assert.equal(back.title, 'Soup');
  assert.deepEqual(back.ingredients, recipe.ingredients);
  assert.equal(back.notes, 'Mom\'s');
  assert.equal(isLive(back), true);
});

test('"Saved in this browser": a delete clears the local copy too', () => {
  const local = applyLocal(null, { title: 'Toast', notes: 'n', isDeleted: false }, 1000);
  const del = applyLocal(local, { isDeleted: true }, 2000, TOMBSTONE_SPECS.recipes);
  assert.deepEqual(del, { title: '', notes: null, isDeleted: true, _ts: { title: 2000, notes: 2000, isDeleted: 2000 } });
  // without a spec (anything else): the old bare flag
  assert.deepEqual(applyLocal(local, { isDeleted: true }, 2000), { ...local, isDeleted: true, _ts: { ...local._ts, isDeleted: 2000 } });
});
