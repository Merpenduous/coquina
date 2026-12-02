import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  epochDayOf, dateOfEpochDay, weekdayOf, isoOfEpochDay, epochDayOfIso, stampedWrite, newPlanFields, newGroceryFields,
  groceryKey, displayName, parseQuantity, guessAisle, slotOf, cookbookRecipes, isLive, amountText,
  boxCookbook, boxTags, groupCookbookTitle,
} from '../src/model.js';

test('epochDay matches java LocalDate.toEpochDay', () => {
  assert.equal(epochDayOf(1970, 1, 1), 0);
  assert.equal(epochDayOf(2026, 11, 26), 20783);
  assert.equal(epochDayOf(1969, 12, 31), -1);
  assert.deepEqual(dateOfEpochDay(20783), { y: 2026, m: 11, d: 26 });
  assert.equal(weekdayOf(0), 4); // Thursday
  assert.equal(weekdayOf(20783), 4); // 2026-11-26 is a Thursday
  assert.equal(isoOfEpochDay(20783), '2026-11-26');
  assert.equal(epochDayOfIso('2026-11-26'), 20783);
  assert.equal(epochDayOfIso('nope'), null);
});

test('stampedWrite stamps only changed fields, never behind the server stamp', () => {
  const remote = { title: 'Soup', epochDay: 5, _ts: { title: 100, epochDay: 9_000_000_000_000 } };
  const w = stampedWrite(remote, { title: 'Soup', epochDay: 6 }, 1000);
  assert.deepEqual(w, { epochDay: 6, _ts: { epochDay: 9_000_000_000_001 } });
  assert.equal(stampedWrite(remote, { title: 'Soup' }, 1000), null);
});

test('stampedWrite on a new doc writes everything at now', () => {
  const w = stampedWrite(null, { a: 1, b: null }, 50);
  assert.deepEqual(w, { a: 1, b: null, _ts: { a: 50, b: 50 } });
});

test('an edit to a deleted doc revives it, as FieldMerge does', () => {
  const w = stampedWrite({ isDeleted: true, checked: false, _ts: { isDeleted: 10, checked: 5 } }, { checked: true }, 20);
  assert.deepEqual(w, { checked: true, isDeleted: false, _ts: { checked: 20, isDeleted: 20 } });
  assert.equal(isLive({ isDeleted: 'TRUE' }), false);
  assert.equal(isLive({ isDeleted: false }), true);
});

test('new plan entry has the full PlanEntry field set', () => {
  const f = newPlanFields({ epochDay: 20783, title: 'Soup', recipeId: 'r1', course: 'DINNER' });
  assert.deepEqual(Object.keys(f).sort(),
    ['course', 'epochDay', 'isDeleted', 'kind', 'makesExtra', 'note', 'recipeId', 'servings', 'title'].sort());
  assert.throws(() => newPlanFields({ epochDay: 1.5, title: 'x' }));
  assert.throws(() => newPlanFields({ epochDay: 1, title: 'x', course: 'SNACKS' }));
});

test('new grocery item has the full GroceryItem field set; store only when set', () => {
  const f = newGroceryFields({ name: 'large eggs', sortOrder: 3 });
  assert.deepEqual(Object.keys(f).sort(), ['amount', 'category', 'checked', 'fromRecipes', 'isDeleted', 'key', 'manual',
    'name', 'pantryNote', 'sortOrder', 'sources', 'unit', 'unitText'].sort());
  assert.equal(f.name, 'Eggs');
  assert.equal(f.key, 'egg');
  assert.equal(newGroceryFields({ name: 'milk', sortOrder: 1, store: 'Meijer' }).store, 'Meijer');
});

test('grocery keys and names', () => {
  assert.equal(groceryKey('Tomatoes (canned), drained'), 'tomato');
  assert.equal(groceryKey('2 cups berries'), '2 berry');
  assert.equal(displayName('  fresh   basil '), 'Basil');
});

test('slot falls back to the recipe course, then dinner', () => {
  assert.equal(slotOf({ course: 'LUNCH' }, null), 'LUNCH');
  assert.equal(slotOf({}, { courses: ['SNACKS'] }), 'SNACK');
  assert.equal(slotOf({}, null), 'DINNER');
});

test('cookbook takes planned recipes in range, each once, in day order', () => {
  const recipes = new Map([['a', { id: 'a', title: 'A' }], ['b', { id: 'b', title: 'B', courses: ['BREAKFAST'] }]]);
  const plan = [
    { kind: 'RECIPE', recipeId: 'a', epochDay: 12, title: 'A' },
    { kind: 'RECIPE', recipeId: 'b', epochDay: 10, title: 'B' },
    { kind: 'RECIPE', recipeId: 'a', epochDay: 10, title: 'A' },
    { kind: 'NOTE', epochDay: 11, title: 'Out' },
    { kind: 'RECIPE', recipeId: 'gone', epochDay: 11, title: 'Gone' },
    { kind: 'RECIPE', recipeId: 'a', epochDay: 30, title: 'A' },
  ];
  const book = cookbookRecipes(plan, recipes, 10, 20);
  assert.deepEqual(book.map((b) => b.recipe.id), ['b', 'a']);
  assert.deepEqual(book[1].days.map((d) => d.epochDay), [10, 12]);
});

test('amounts read like the app', () => {
  assert.equal(amountText({ min: 1.5 }, 'CUP', null), '1½ cups');
  assert.equal(amountText({ min: 1 }, 'CUP', null), '1 cup');
  assert.equal(amountText({ min: 2, max: 3 }, null, 'cloves'), '2–3 cloves');
  assert.equal(amountText(null, null, null), '');
});

test('typed quantities and aisles', () => {
  assert.deepEqual(parseQuantity('3 ripe avocados'), { amount: { min: 3, max: null }, unitText: null, name: 'ripe avocados' });
  assert.deepEqual(parseQuantity('1 1/2 lb ham'), { amount: { min: 1.5, max: null }, unitText: 'lb', name: 'ham' });
  assert.deepEqual(parseQuantity('milk'), { amount: null, unitText: null, name: 'milk' });
  const f = newGroceryFields({ name: '3 ripe avocados', sortOrder: 1 });
  assert.equal(f.name, 'Avocados');
  assert.equal(f.key, 'avocado');
  assert.equal(f.category, 'PRODUCE');
  assert.equal(guessAisle('paper towel'), 'OTHER');
  assert.equal(guessAisle('chicken thigh'), 'MEAT_SEAFOOD');
});
import { parseIngredient, ingredientsFromText, mergeIngredients, newRecipeFields, recipeSnapshot, recipeFromSnapshot, newWishFields, normalizeInviteCode, formatCodeInput } from '../src/model.js';

test('ingredient lines parse into the app shape', () => {
  assert.deepEqual(parseIngredient('1 1/2 cups flour, sifted'), { raw: '1 1/2 cups flour, sifted', amount: { min: 1.5, max: null }, unit: 'CUP', unitText: null, name: 'flour', note: 'sifted', section: null });
  assert.deepEqual(parseIngredient('2-3 cloves garlic').amount, { min: 2, max: 3 });
  assert.equal(parseIngredient('2-3 cloves garlic').unitText, 'cloves');
  assert.equal(parseIngredient('½ tsp salt').unit, 'TSP');
  assert.equal(parseIngredient('salt to taste').amount, null);
  const list = ingredientsFromText('1 cup milk\n\nFor the glaze:\n1 cup sugar');
  assert.equal(list[1].section, 'For the glaze');
});

test('editing keeps unchanged ingredient objects exactly', () => {
  const old = [{ raw: '2 eggs', amount: { min: 2, max: null }, unit: null, unitText: null, name: 'eggs', note: null, section: null, extra: 'app' }];
  const out = mergeIngredients(old, '2 eggs\n1 cup milk');
  assert.equal(out[0], old[0]);
  assert.equal(out[1].unit, 'CUP');
});

test('a new recipe has every field', () => {
  const f = newRecipeFields({ title: ' Soup ', servings: 4 }, 123);
  assert.equal(f.title, 'Soup');
  assert.equal(f.boxId, 'my-box');
  assert.equal(f.createdAt, 123);
  assert.equal(f.isDeleted, false);
  assert.ok(!('easeRating' in f));
  assert.throws(() => newRecipeFields({ title: '' }, 1));
});

test('family snapshot, plan entry and wish shapes', () => {
  const r = { title: 'Pie', ingredients: [{ raw: '1 crust' }], steps: [{ text: 'Bake.' }], servings: 8, photo: '/local/file.jpg' };
  const s = recipeSnapshot(r);
  // 2026-12-02: the whole recipe rides along as one `copy` text (snapshotCopy); the rest is the snapshot as before.
  const { copy, ...plain } = s;
  assert.deepEqual(plain, { title: 'Pie', ingredients: ['1 crust'], steps: ['Bake.'], servings: 8 });
  assert.equal(JSON.parse(copy).fields.photo, null); // a phone's file is never shared
  assert.equal(recipeSnapshot(r, 'https://x/y.jpg').photoUrl, 'https://x/y.jpg');
  // Without a current copy (at is not the snapshot's sharedAt): read from the snapshot's own lines.
  const back = recipeFromSnapshot(s, 'r1');
  assert.equal(back.ingredients[0].name, 'crust');
  const w = newWishFields({ recipeId: 'r1', title: 'Pie', uid: 'u1', name: 'Ann', now: 9 });
  assert.ok(!('recipe' in w));
  assert.equal(w.title, 'Pie');
  assert.equal(w.plannedFor, null);
  assert.equal(w.wishedByName, 'Ann');
  assert.equal(normalizeInviteCode('abcd-2345'), 'ABCD2345');
  assert.equal(normalizeInviteCode('ABCD1234'), null); // 1 is not in the alphabet
});

test('the code box puts the hyphen in as you type', () => {
  assert.equal(formatCodeInput('ushh'), 'USHH');
  assert.equal(formatCodeInput('ushhb'), 'USHH-B');
  assert.equal(formatCodeInput('ushh bms3'), 'USHH-BMS3');
  assert.equal(formatCodeInput('USHH-BMS3X'), 'USHH-BMS3');
  assert.equal(formatCodeInput('https://coquina.classical.coffee/join/USHHBMS3'), 'https://coquina.classical.coffee/join/USHHBMS3');
});

test('webLink: only http(s) sources become links; junk never throws', async () => {
  const { webLink } = await import('../src/model.js');
  assert.equal(webLink('https://example.com/pie').hostname, 'example.com');
  assert.equal(webLink('http://x.org').protocol, 'http:');
  for (const bad of ['javascript:alert(1)', 'intent://x#Intent;end', 'data:text/html,hi', 'http://', '', null, 'recipe']) {
    assert.equal(webLink(bad), null, String(bad));
  }
});

test('averageMakeMinutes matches the app MakeTime average', async () => {
  const { averageMakeMinutes } = await import('../src/model.js');
  assert.equal(averageMakeMinutes({}), null);
  assert.equal(averageMakeMinutes({ makeSecondsTotal: 0, makeTimedCount: 2 }), null);
  assert.equal(averageMakeMinutes({ makeSecondsTotal: 5400, makeTimedCount: 2 }), 45);
  assert.equal(averageMakeMinutes({ makeSecondsTotal: 20, makeTimedCount: 1 }), 1);
});

test('a group cookbook: the whole box or one tag, in title order', () => {
  const rs = [
    { id: 'b', title: 'banana bread', tags: ['Baking', 'Breakfast'] },
    { id: 'a', title: 'Apple Pie', tags: ['baking '] },
    { id: 'c', title: 'Chili', tags: [] },
    { id: 'd', title: 'chili' },
  ];
  assert.deepEqual(boxCookbook(rs).map((b) => b.recipe.id), ['a', 'b', 'c', 'd']);
  assert.deepEqual(boxCookbook(rs, ' BAKING').map((b) => b.recipe.id), ['a', 'b']);
  assert.deepEqual(boxCookbook(rs)[0].days, []);
  assert.deepEqual(boxTags(rs), ['Baking', 'Breakfast']);
  assert.equal(groupCookbookTitle('Life Together'), 'Life Together Cookbook');
  assert.equal(groupCookbookTitle('  Supper  Club cookbook '), 'Supper Club cookbook');
  assert.equal(groupCookbookTitle(''), 'Our Cookbook');
});
