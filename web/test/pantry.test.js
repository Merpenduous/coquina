// The grocery list's "At home" is the phone's own (coquina-app PantryIndex, GroceryLists.skipPantry, atHomeLeftovers,
// through src/grocery_core.js; test/core.js bundles it with the core as the build does).
import assert from 'node:assert/strict';
import { coreTest as test, load } from './core.js';

const { splitAtHome, atHomeLeftovers, GroceryLists, itemOf, pantryOf } = (await load('grocery_core.js')) ?? {};
const skipPantry = (items, pantry) => GroceryLists.skipPantry(items.map(itemOf), pantry.map(pantryOf));
const matching = (pantry, name) => skipPantry([G('x', name)], pantry)[1];

const P = (name, level = 'FULL') => ({ id: name, name, level });
const G = (id, name, o = {}) => ({ id, name, manual: false, checked: false, store: null, sources: [], fromRecipes: [], ...o });

test('names match like the phone: plurals, descriptors, but not a compound', () => {
  const pantry = [P('Garlic'), P('butter'), P('jalapeño pepper')];
  assert.equal(matching(pantry, '3 cloves garlic, minced').length, 1);
  assert.equal(matching(pantry, 'Garlic cloves').length, 1);
  assert.equal(matching(pantry, 'Unsalted butter').length, 1);
  assert.equal(matching(pantry, 'Peanut butter').length, 0);
  assert.equal(matching(pantry, 'Jalapeños').length, 1);
});

test('skipPantry: FULL/HALF/LOW cover it, OUT gets a note, hand-added always to buy', () => {
  const pantry = [P('Cumin', 'LOW'), P('Milk', 'OUT')];
  const [toBuy, covered] = skipPantry([G('a', 'Cumin'), G('b', 'Milk'), G('c', 'Cumin', { manual: true }), G('d', 'Eggs')], pantry);
  assert.deepEqual(covered.map((g) => g.id), ['a']);
  assert.deepEqual(toBuy.map((g) => g.id), ['b', 'c', 'd']);
  assert.equal(toBuy[0].pantryNote, 'From your pantry: out');
});

test('splitAtHome: an item in a store or already bought is never hidden as at home', () => {
  const [toBuy, atHome] = splitAtHome([G('a', 'Cumin'), G('b', 'Cumin', { store: 'Kroger' }), G('c', 'Cumin', { checked: true })], [P('Cumin')]);
  assert.deepEqual(atHome.map((g) => g.id), ['a']);
  assert.deepEqual(toBuy.map((g) => g.id).sort(), ['b', 'c']);
});

test('PR #28: clearing a recipe takes its at-home rows with it, unless the recipe or another still needs buying', () => {
  const pantry = [P('Garlic'), P('Cumin')];
  const s = (x) => [`recipe:${x}`];
  const items = [
    G('tort', 'Tortillas', { sources: s('burrito'), checked: true }),
    G('gar', 'Garlic', { sources: s('burrito') }),
    G('cum', 'Cumin', { sources: [...s('burrito'), ...s('chili')] }),
    G('beans', 'Beans', { sources: s('chili') }),
  ];
  assert.deepEqual(atHomeLeftovers(items, pantry, [items[0]]).map((g) => g.id), ['gar']);
  assert.deepEqual(atHomeLeftovers(items, pantry, [items[0], items[3]]).map((g) => g.id), ['gar', 'cum']);
  assert.deepEqual(atHomeLeftovers(items, pantry, [G('x', 'Salt')]), []);
});
