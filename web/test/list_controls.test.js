// One search + Sort + Filters control for Recipes, Pantry and the List (Todd 2026-12-02: "recipes, plan, and pantry
// should all behave identically (just different locations)"): views/list_controls.js over the app's own words
// (coquina-app packages/core/src/misc/listControls.ts), used by every page that had its own pill row.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { bundle, coreTest } from './core.js';

const read = (f) => readFileSync(new URL(`../src/${f}`, import.meta.url), 'utf8');
const core = () => bundle("export * from '@coquina/core-src/misc/listControls';");

coreTest("the control's words are the app's", async () => {
  const c = await core();
  assert.equal(c.ControlWords.filtersButton(0), 'Filters');
  assert.equal(c.ControlWords.filtersButton(2), 'Filters, 2 on');
  assert.equal(c.ControlWords.sectionHead('Category', 1), 'CATEGORY · 1');
  assert.equal(c.ControlWords.clearAll, 'Clear all');
  assert.deepEqual(c.PANTRY_SORTS.map((s) => [s.value, s.label]), [['category', 'By category'], ['az', 'A–Z'], ['brand', 'Brand']]);
  assert.equal(c.PantryControlWords.search, 'Search the pantry');
  assert.equal(c.PantryControlWords.count(3, 9), '3 of 9 items');
  assert.equal(c.StoreChoiceWords.leftToBuy(4), '4 left to buy');
});

coreTest('the Store choice lists All first, then the stores, with what is left to buy', async () => {
  const c = await core();
  const n = { Kroger: 3, Walmart: 0 };
  assert.deepEqual(c.storeChoices(['Kroger', 'Walmart'], 2, (s) => n[s]).map((x) => [x.value, x.label]), [[null, 'All · 2'], ['Kroger', 'Kroger · 3'], ['Walmart', 'Walmart']]);
});

coreTest('the Pantry category filter keeps any of the picked categories', async () => {
  const c = await core();
  const items = [{ id: 'a', category: 'SPICES' }, { id: 'b', category: 'HERBS' }, { id: 'c', category: 'FRIDGE' }];
  assert.deepEqual(c.filterPantryByCategory(items, new Set()).map((p) => p.id), ['a', 'b', 'c']);
  assert.deepEqual(c.filterPantryByCategory(items, new Set(['SPICES', 'FRIDGE'])).map((p) => p.id), ['a', 'c']);
  assert.deepEqual(c.pantryCategoriesOffered(items, new Set(['FREEZER'])), ['HERBS', 'SPICES', 'FRIDGE', 'FREEZER']);
});

test('Recipes, Pantry and the List draw the one shared control', () => {
  for (const f of ['views/recipe_filters.js', 'views/pantry.js', 'views/grocery.js']) {
    assert.match(read(f), /from '\.\/list_controls\.js'/, `${f} uses list_controls.js`);
  }
  const helper = read('views/list_controls.js');
  assert.match(helper, /from '@coquina\/core-src\/misc\/listControls'/);
});

test('Pantry: the sort pills are gone; Sort and a Category filter are in the control', () => {
  const page = read('views/pantry.js');
  assert.ok(!page.includes('sortSwitch'), 'no pill row for the sort');
  assert.ok(!/'By category'|'A–Z'/.test(page), 'the sort words come from the core');
  assert.match(page, /sortSelect\(/);
  assert.match(page, /filterSection\(\{\s*title: PantryControlWords\.category/);
  assert.match(page, /filterPantryByCategory\(items, ui\.cats\)/);
});

test("List (Todd 2026-12-02): the place switcher in the head, the store pills back in the control, a store's Sort", () => {
  const page = read('views/grocery.js');
  assert.match(page, /placePills\('list'\)/, 'the place switcher Recipes, Plan and Pantry have');
  assert.match(page, /placeNote\('list'\)/);
  assert.ok(!page.includes('familyToggle'), 'the Me | Family toggle row went');
  assert.ok(!page.includes('choiceSelect'), 'one way to pick a store: the pills');
  assert.match(page, /h\('nav\.chips\.store-pills'/);
  // The All pill counts everything still to buy, in a store or not (bug hunt 2026-12-02; the app's GroceryUi.allCount).
  assert.match(page, /storeChoiceList\(stores, allLeft, leftOn\)/);
  assert.match(page, /const allLeft = items\.filter\(\(g\) => !g\.checked && !atHomeIds\.has\(g\.id\)\)\.length;/);
  assert.match(page, /holdable\(pill, \(\) => storeMenu\(/, "a store's pill holds for rename / move / delete");
  assert.match(page, /W\.addPill/);
  assert.match(page, /sortSelect\(\{ options: STORE_SORTS/);
  // What follows the store picked still reads ui.list: Send to Kroger cart / step-through shopping (shopBar).
  assert.match(page, /const chain = ui\.list \? chainOf\(ui\.list\) : 'other';/);
});

test("List (Todd's report 2026-12-02): the store picked is always a pill, else All; an empty store says so", () => {
  const page = read('views/grocery.js');
  assert.match(page, /if \(ui\.list\) ui\.list = stores\.find\(\(x\) => storeKey\(x\) === storeKey\(ui\.list\)\) \|\| '';/);
  assert.match(page, /W\.emptyStore\(ui\.list\)/);
});

test("the store pill words match the app's core", () => {
  const page = read('views/grocery.js');
  for (const w of ["addPill: '+ Store'", 'Nothing for ${store} yet. Add items here, or pick another store.', 'All done at ${store}. Everything here is bought.']) {
    assert.ok(page.includes(w), w);
  }
});
