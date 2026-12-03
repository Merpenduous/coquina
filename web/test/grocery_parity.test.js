// The grocery list on the website must come out exactly as the phone's (Todd: "Ensure parity from the App to the
// Website"). Every case in fixtures/grocery_parity.json runs twice: through the app's own code path (coquina-app
// packages/core: an in-memory DataContainer, GroceryRepository.addRecipeOnce / addItems, restockFromGrocery, as the
// phone's Plan and List screens call them) and through the website's (src/grocery_core.js on synced documents, its
// writes applied as pushFields applies them). Both must agree with each other, and with the answers written here.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { coreTest as test, bundle, coreDir, web as webDir } from './core.js';

const F = JSON.parse(readFileSync(join(webDir, 'test', 'fixtures', 'grocery_parity.json'), 'utf8'));
const m = coreDir ? await bundle(`export * as web from './src/grocery_core.js';
export { DataContainer } from '@coquina/core-src/data/dataContainer';
export { GroceryMerger, AisleCategorizer, GroceryLists } from '@coquina/core-src/grocery/merger';
export { itemFromText, restockFromGrocery } from '@coquina/core-src/grocery/groceryList';
export { groceryItemFromJson, recipeFromJson, pantryItemFromJson } from '@coquina/core-src/model/models';
export { nodeSql } from ${JSON.stringify(join(coreDir, 'test', 'data', 'nodeSql.ts'))};`) : null;
const { web } = m ?? {};

// ------------------------------------------------------------------------------------------------ helpers

/** As pushFields: a new document, or the fields merged into the one there. */
function apply(docs, writes) {
  const out = new Map(docs.map((d) => [d.id, d]));
  for (const w of writes) out.set(w.id, w.create ? { id: w.id, ...w.fields } : { ...out.get(w.id), ...w.fields });
  return [...out.values()].filter((d) => !d.isDeleted);
}
const amt = (a) => (a === null ? null : [a.min, a.max ?? null]);
/** What a person sees of a line (ids differ: both sides make new ones). */
const line = (g) => ({
  key: g.key, name: g.name, amount: amt(g.amount), unit: g.unit, unitText: g.unitText, category: g.category,
  fromRecipes: [...g.fromRecipes], checked: g.checked, manual: g.manual, sources: [...g.sources], store: g.store, brand: g.brand, note: g.note,
});
const coreItem = (d) => {
  const { sortOrder, ...rest } = d; // eslint-disable-line no-unused-vars
  return m.groceryItemFromJson(rest);
};
const app = () => m.DataContainer.inMemory(m.nodeSql(), m.nodeSql());
const webList = (docs) => web.listOrder(docs).map(web.itemOf).map(line);
const recipe = (id) => m.recipeFromJson(F.recipes[id]);

// ------------------------------------------------------------------------------------------------ the pieces

test('merge keys: the app\'s GroceryMerger.keyOf, on both sides', () => {
  for (const [name, want] of F.keys) {
    assert.equal(m.GroceryMerger.keyOf(name), want, `app: ${name}`);
    assert.equal(web.groceryKey(name), want, `web: ${name}`);
  }
});

test("aisles: the app's AisleCategorizer (the head noun wins), on both sides", () => {
  for (const [name, want] of F.aisles) {
    assert.equal(m.AisleCategorizer.categorize(name), want, `app: ${name}`);
    assert.equal(web.aisleOf(name), want, `web: ${name}`);
  }
});

test('typed items: the app\'s parser (units as units, "2 lb" is LB), written as the phone writes them', () => {
  for (const t of F.typed) {
    const a = line(m.itemFromText(t));
    const w = line(web.itemOf({ id: 'x', ...web.itemFields(web.itemFromTyped(t), 1) }));
    assert.deepEqual(w, a, t);
  }
  const chicken = web.itemFromTyped('2 lb chicken thighs');
  assert.deepEqual([chicken.name, chicken.key, amt(chicken.amount), chicken.unit, chicken.unitText, chicken.category, chicken.manual],
    ['Chicken thighs', 'chicken thigh', [2, null], 'LB', null, 'MEAT_SEAFOOD', true]);
  assert.equal(web.itemFromTyped('Paper towels').amount, null);
  assert.equal(web.itemFromTyped('milk', 'Kroger').store, 'Kroger');
});

// ------------------------------------------------------------------------------------------------ whole lists

for (const c of F.lists) {
  test(`list: ${c.name}`, () => {
    // The phone: PlanScreen addAll (TabScreens.tsx) and the List's Add (GroceryController.addManual).
    const d = app();
    d.grocery.replaceAll(c.list.map(coreItem));
    for (const e of c.plan ?? []) {
      if (e.recipeId === null) continue;
      const r = recipe(e.recipeId);
      d.grocery.addRecipeOnce(r, e.servings !== null && r.servings ? e.servings / r.servings : 1, `plan:${e.id}`);
    }
    for (const t of c.typed ?? []) d.grocery.addItems([m.itemFromText(t)]);
    const want = d.grocery.all().map(line);

    // The website: addPlanToGrocery and the Add box, on documents.
    let docs = c.list.map((x) => ({ ...x }));
    const jobs = (c.plan ?? []).filter((e) => e.recipeId !== null)
      .map((e) => ({ recipe: F.recipes[e.recipeId], factor: web.planFactor(e, F.recipes[e.recipeId]), source: `plan:${e.id}` }));
    if (jobs.length) docs = apply(docs, web.addRecipes(docs, jobs).writes);
    for (const t of c.typed ?? []) docs = apply(docs, web.addItems(docs, [web.itemFromTyped(t)]).writes);
    assert.deepEqual(webList(docs), want);
  });
}

test('a week of meals: scaled by the planned servings, tsp + tbsp and lb + oz added up, no water or ice, into a store\'s item too', () => {
  const c = F.lists[0];
  const jobs = c.plan.filter((e) => e.recipeId !== null)
    .map((e) => ({ recipe: F.recipes[e.recipeId], factor: web.planFactor(e, F.recipes[e.recipeId]), source: `plan:${e.id}` }));
  const res = web.addRecipes(c.list, jobs);
  assert.deepEqual([res.added, res.skipped], [3, 1], 'plan:old is on the list already');
  const by = new Map(res.list.map((g) => [g.key, g]));
  assert.ok(!by.has('water') && !by.has('ice'), 'water and ice are assumed');
  // soup x2 (8 of 4 servings) + soup x1: 4 + 2 tbsp olive oil, plus tacos' 1 tbsp, plus the 1 tbsp already there = 8 tbsp = ½ cup.
  assert.deepEqual([amt(by.get('olive oil').amount), by.get('olive oil').unit], [[0.5, null], 'CUP']);
  assert.equal(by.get('olive oil').id, 'g1', 'merged into the line already there');
  // Salt: the bought line is never merged into; soup 2 + 1 tsp, tacos 3 tsp = 6 tsp = 2 tbsp.
  assert.deepEqual(res.list.filter((g) => g.key === 'salt').map((g) => [g.checked, amt(g.amount), g.unit]), [[true, [1, null], 'TSP'], [false, [2, null], 'TBSP']]);
  // Ground beef: 1 lb + 8 oz = 1½ lb.
  assert.deepEqual([amt(by.get('beef').amount), by.get('beef').unit], [[1.5, null], 'LB']);
  // Bay leaves merge into the Bay leaf line in Kroger (an amount-less line takes the amount: 4 + 2).
  assert.deepEqual([by.get('bay leaf').id, by.get('bay leaf').store, amt(by.get('bay leaf').amount)], ['g2', 'Kroger', [6, null]]);
  assert.deepEqual([by.get('black pepper').category, by.get('chicken broth').category, by.get('peanut butter').category], ['SPICES', 'CANNED_JARRED', 'CONDIMENTS']);
  // Only what changed is written; new lines whole, after the rest.
  const g1 = res.writes.find((w) => w.id === 'g1');
  assert.deepEqual(Object.keys(g1.fields).sort(), ['amount', 'fromRecipes', 'sources', 'unit']);
  assert.ok(res.writes.filter((w) => w.create).every((w) => w.fields.sortOrder > 4 && w.fields.isDeleted === false));
});

// Bug hunt 2026-12-02: the app's Add to a day ("Also add to grocery list") tags its lines recipe:<id>; Add this week's
// meals then added the recipe again (Milk 2 cups for 1). One such add covers one planned meal of that recipe.
test('a recipe the app already put on the list with Add to a day is not added again by Add this week\'s meals', () => {
  const viaAddToDay = web.addRecipes([], [{ recipe: F.recipes.soup, factor: 1, source: 'recipe:soup' }]);
  const docs = apply([], viaAddToDay.writes);
  const week = [{ id: 'p1', recipeId: 'soup' }, { id: 'p2', recipeId: 'tacos' }];
  const jobs = (es) => es.map((e) => ({ recipe: F.recipes[e.recipeId], factor: 1, source: `plan:${e.id}`, recipeId: e.recipeId }));
  const res = web.addRecipes(docs, jobs(week));
  assert.deepEqual([res.added, res.skipped], [1, 1], 'tacos added; the soup was on the list already');
  const again = web.addRecipes(apply(docs, res.writes), jobs(week));
  assert.deepEqual([again.added, again.skipped], [0, 2], 'a second tap adds nothing');
  // The soup twice in the week: the Add to a day covers one; the other is added.
  const twice = web.addRecipes(docs, jobs([{ id: 'p1', recipeId: 'soup' }, { id: 'p3', recipeId: 'soup' }]));
  assert.deepEqual([twice.added, twice.skipped], [1, 1]);
});

// Bug hunt 2026-12-03 (verify p2, new issue 1): the check went by recipe, so the same recipe a week later added nothing
// ("Already on your list."). Now by planned meal (the app's core WeekToList.covered): another week adds, merged into the
// lines still to buy; the same meal again adds nothing; an older recipe:<id> tag stands for one meal, the earliest.
test('the same recipe next week is added again; the same week again is not', () => {
  const thu = { id: 'thu', epochDay: 20790, recipeId: 'soup' };
  const tue = { id: 'tue', epochDay: 20795, recipeId: 'soup' };
  const job = (e) => ({ recipe: F.recipes.soup, factor: 1, source: `plan:${e.id}`, entry: e });
  let docs = apply([], web.addRecipes([], [job(thu)], undefined, [thu, tue]).writes);
  const one = webList(docs).map((g) => [g.key, g.amount]);
  const res = web.addRecipes(docs, [job(tue)], undefined, [thu, tue]);
  assert.deepEqual([res.added, res.skipped], [1, 0], 'next week: added');
  docs = apply(docs, res.writes);
  const two = webList(docs).map((g) => [g.key, g.amount]);
  assert.equal(two.length, one.length, 'merged into the same lines');
  const amount = (list, key) => list.find(([k]) => k === key)?.[1];
  const thighs = one.find(([k]) => /chicken thigh/.test(k))[0];
  assert.deepEqual([amount(one, thighs), amount(two, thighs)], [[1, null], [2, null]], 'chicken thighs: 1 lb, then 2 lb');
  const again = web.addRecipes(docs, [job(tue), job(thu)], undefined, [thu, tue]);
  assert.deepEqual([again.added, again.skipped], [0, 2], 'each meal once');
});

test("an older list's recipe:<id> tag covers the earliest meal of that recipe, not next week's", () => {
  const thu = { id: 'thu', epochDay: 20790, recipeId: 'soup' };
  const tue = { id: 'tue', epochDay: 20795, recipeId: 'soup' };
  const docs = apply([], web.addRecipes([], [{ recipe: F.recipes.soup, factor: 1, source: 'recipe:soup' }]).writes);
  const items = web.listOrder(docs).map(web.itemOf);
  assert.deepEqual([...web.coveredMeals(items, [tue, thu])], ['thu']);
  const job = (e) => ({ recipe: F.recipes.soup, factor: 1, source: `plan:${e.id}`, entry: e });
  const res = web.addRecipes(docs, [job(tue)], undefined, [thu, tue]);
  assert.deepEqual([res.added, res.skipped], [1, 0], 'the reported case: next week adds');
  const same = web.addRecipes(docs, [job(thu)], undefined, [thu, tue]);
  assert.deepEqual([same.added, same.skipped], [0, 1], 'its own week: already there');
  // Bought already: it covers nothing.
  const bought = items.map((it) => ({ ...it, checked: true }));
  assert.deepEqual([...web.coveredMeals(bought, [thu, tue])], []);
  assert.deepEqual(web.aroundDays(20790), [20762, 20832]);
  assert.deepEqual(web.aroundDays(20790, 20900, 20906), [20762, 20906]);
});

// ------------------------------------------------------------------------------------------------ bought = full in the pantry

for (const c of F.restock) {
  test(`restock: ${c.name}`, () => {
    const d = app();
    d.pantry.upsert(c.pantry.map((p) => m.pantryItemFromJson(p)));
    for (const g of c.bought) m.restockFromGrocery(d, coreItem(g));
    const view = (p) => [p.name, p.category, p.level, p.fraction, p.count, p.containers, p.brand, p.usesSinceRestock];
    const byName = (a, b) => (a[0] < b[0] ? -1 : 1);
    const want = d.pantry.all().map(view).sort(byName);

    let docs = c.pantry.map((p) => ({ ...p }));
    const undos = [];
    for (const g of c.bought) {
      const r = web.restockFor(docs, g, 9);
      undos.push(r.undo);
      docs = apply(docs, [r.write]);
    }
    assert.deepEqual(docs.map(web.pantryOf).map(view).sort(byName), want);
    // Checking them back on puts the pantry back as it was.
    for (const u of undos.reverse()) docs = apply(docs, [{ ...u, create: false }]);
    assert.deepEqual(docs.map(web.pantryOf).map(view).sort(byName), c.pantry.map(web.pantryOf).map(view).sort(byName));
  });
}

// ------------------------------------------------------------------------------------------------ At home, as text, typed names

test('At home: the phone\'s pantry check (Out gets its note; in a store or bought stays on the list)', () => {
  const pantry = [{ id: 'p1', name: 'Ground cumin', level: 'FULL' }, { id: 'p2', name: 'Milk', level: 'OUT' }, { id: 'p3', name: 'Butter', level: 'LOW' }];
  const g = (id, name, more = {}) => ({ id, key: web.groceryKey(name), name, sources: ['recipe:r'], ...more });
  const docs = [g('a', 'Cumin'), g('b', 'Milk'), g('c', 'Butter', { store: 'Kroger' }), g('d', 'Peanut butter'), g('e', 'Butter', { manual: true }), g('f', 'cumin', { checked: true })];
  const [toBuy, atHome] = web.splitAtHome(docs, pantry);
  assert.deepEqual(atHome.map((x) => x.id), ['a']);
  assert.deepEqual(toBuy.map((x) => x.id).sort(), ['b', 'c', 'd', 'e', 'f']);
  assert.equal(toBuy.find((x) => x.id === 'b').pantryNote, 'From your pantry: out');
  const [appToBuy, appSkipped] = m.GroceryLists.skipPantry(docs.map(web.itemOf), pantry.map(web.pantryOf));
  assert.deepEqual(appSkipped.map((x) => x.id), ['a', 'c', 'f']);
  assert.deepEqual(appToBuy.map((x) => x.id), ['b', 'd', 'e']);
  // Clearing the rest of the recipe takes its at-home row with it.
  assert.deepEqual(web.atHomeLeftovers(docs, pantry, docs.filter((x) => x.id !== 'a')).map((x) => x.id), ['a']);
});

test('Text the list: the phone\'s text, by aisle', () => {
  const docs = [
    { id: 'a', key: 'lemon', name: 'Lemons', amount: { min: 3, max: null }, category: 'PRODUCE' },
    { id: 'b', key: 'salt', name: 'Salt', category: 'SPICES' },
    { id: 'c', key: 'egg', name: 'Eggs', amount: { min: 12, max: null }, category: 'DAIRY_EGGS', checked: true },
    { id: 'd', key: 'chicken thigh', name: 'Chicken thighs', amount: { min: 2, max: null }, unit: 'LB', category: 'MEAT_SEAFOOD' },
  ];
  const want = m.GroceryLists.shareText(docs.map(web.itemOf));
  assert.equal(web.shareText(docs), want);
  assert.equal(want, 'Grocery list\n\nPRODUCE\n- Lemons, 3\n\nMEAT & SEAFOOD\n- Chicken thighs, 2 lb\n\nSPICES\n- Salt');
  assert.equal(web.shareText([]), 'Grocery list');
});

test('typed names: newest first, each once; offers start-with first, then contains (StoreBookFile)', () => {
  let h = [];
  for (const n of ['Milk', 'Oat milk', 'Butter', 'milk']) h = web.typedName(h, n);
  assert.deepEqual(h, ['milk', 'Butter', 'Oat milk']);
  assert.deepEqual(web.nameSuggestions(h, 'mi'), ['milk', 'Oat milk']);
  assert.deepEqual(web.nameSuggestions(h, 'm'), [], 'two letters first');
  assert.deepEqual(web.nameSuggestions(h, 'milk'), ['Oat milk'], 'not the name already typed');
});

// ------------------------------------------------------------------------------------------------ a store's path

test("a store's path: check-offs on one trip are learned when the trip ends, and written to the account", () => {
  const entries = new Map([['aldi', { name: 'Aldi', order: 0, sort: 'path', path: null, deleted: false, ts: { name: 1, order: 0, sort: 0, path: 0, deleted: 1 } }]]);
  const g = (id, name, category) => ({ id, key: web.groceryKey(name), name, category, store: 'Aldi' });
  const trip = [g('a', 'Bananas', 'PRODUCE'), g('b', 'Milk', 'DAIRY_EGGS'), g('c', 'Bread', 'BAKERY')];
  let local = web.localBook(null);
  const t0 = 1_000_000_000_000;
  trip.forEach((x, i) => {
    const r = web.checkedOffIn(entries, local, 'aldi', x, t0 + i * 60_000);
    assert.equal(r.writes, null, 'nothing learned mid-trip');
    local = r.local;
  });
  // Kept in this browser as the phone keeps it (pending check-offs), then learned once the trip is over.
  const kept = web.localBook(JSON.parse(JSON.stringify(web.localBookJson(local))));
  const later = web.settled(entries, kept, t0 + 3 * 60 * 60 * 1000);
  assert.deepEqual(Object.keys(later.writes.aldi), ['path', '_ts']);
  const learnedEntries = new Map([['aldi', { ...entries.get('aldi'), path: later.writes.aldi.path }]]);
  const order = web.orderedIn(learnedEntries, web.localBook(null), 'Aldi', [trip[2], trip[1], trip[0]]);
  assert.deepEqual([order.learned, order.rows.map((x) => x.id)], [true, ['a', 'b', 'c']]);
  // Move up: Bread before Milk, as the phone's reorder.
  const w = web.movedInStore(learnedEntries, web.localBook(null), 'Aldi', order.rows, 2, 1, t0 + 4 * 60 * 60 * 1000);
  const moved = web.orderedIn(new Map([['aldi', { ...learnedEntries.get('aldi'), path: w.aldi.path }]]), web.localBook(null), 'Aldi', order.rows);
  assert.deepEqual(moved.rows.map((x) => x.id), ['a', 'c', 'b']);
  // Where it went last time.
  const pushed = web.pushedTo(entries, web.localBook(null), [trip[1]], 'aldi');
  assert.equal(web.lastStoreOf(entries, pushed, { id: 'z', key: 'milk', name: 'Milk' }), 'Aldi');
});
