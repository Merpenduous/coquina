// Todd (2026-12-01): "make Me, Family and Group views the exact same, you're literally just switching boxes". One recipe
// seen three ways, the same filters must answer the same: in My box (the whole recipe), as a family or friend box tile (the
// titles index, as firebase/functions/familyRecipes.js entryOf writes it, index v3) and in a Cooking Class group (whole
// recipe with your marks laid over). Twin of the app's test in packages/core/test/family/familyBox.test.ts.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { emptyQuery, filterRecipes } from '../src/filters.js';
import { familyBoxItems, tileRecipe, withMarks } from '../src/family_box.js';

const ing = (name) => ({ raw: name, name });
const mine = [
  { id: '1', title: 'Chicken wrap', courses: ['LUNCH'], easeRating: 5, tags: ['Wraps', 'Gluten-free'], totalMinutes: 20, ingredients: [ing('chicken breast'), ing('tortilla')] },
  { id: '2', title: 'Beef stew', courses: ['DINNER'], easeRating: 2, tags: ['Dinner Recipes', 'Winter', 'Dairy-free'], prepMinutes: 20, cookMinutes: 90, ingredients: [ing('beef chuck'), ing('onion')] },
  { id: '3', title: 'Tofu bowl', courses: ['LUNCH', 'DINNER'], easeRating: 3, protein: 'Tofu', tags: ['Vegan'], totalMinutes: 45, ingredients: [ing('tofu'), ing('rice')] },
  { id: '4', title: 'Toast', tags: ['Breakfast'], ingredients: [ing('bread')] },
  { id: '5', title: 'Lunch box', tags: ['Lunch Recipes', 'Dairy-free', 'a', 'b', 'c', 'd', 'e', 'f', 'g', 'h', 'i', 'j', 'Gluten-free'], ingredients: Array.from({ length: 30 }, (_, k) => ing(`thing ${k}`)) },
];
// As the server writes the index entry (entryOf).
const entryOf = (r) => ({
  i: String(r.id).padStart(24, '0'), t: r.title, by: 'ann',
  ...(r.tags.length ? { tg: r.tags.slice(0, 24) } : {}), ...(r.courses?.length ? { c: [...r.courses] } : {}),
  ...(r.easeRating ? { e: r.easeRating } : {}), ...(r.protein ? { p: r.protein } : {}),
  ...((r.totalMinutes ?? (r.prepMinutes || r.cookMinutes ? (r.prepMinutes || 0) + (r.cookMinutes || 0) : null)) ? { m: r.totalMinutes ?? (r.prepMinutes || 0) + (r.cookMinutes || 0) } : {}),
  g: [...new Set(r.ingredients.map((i) => i.name))].slice(0, 60), a: 1,
});
const family = familyBoxItems([{ entries: mine.map(entryOf) }], { members: { ann: { name: 'Ann' } } }).map((x) => tileRecipe(x));
const group = mine.map((r) => withMarks({ ...r }, null));
const ids = (list) => list.map((r) => r.title).sort();

const q = (patch) => ({ ...emptyQuery(), ...patch });
const cases = {
  'course lunch': q({ courses: new Set(['LUNCH']) }), 'course dinner': q({ courses: new Set(['DINNER']) }),
  'course breakfast (tag)': q({ courses: new Set(['BREAKFAST']) }),
  'ease easy': q({ ease: 'easy' }), 'ease medium': q({ ease: 'medium' }), 'ease effort': q({ ease: 'effort' }),
  'time quick': q({ time: 'quick' }), 'time average': q({ time: 'average' }), 'time long': q({ time: 'long' }), 'under 30': q({ under30: true }),
  'protein chicken': q({ proteins: new Set(['Chicken']) }), 'protein beef': q({ proteins: new Set(['Beef']) }), 'protein tofu': q({ proteins: new Set(['Tofu']) }),
  'lifestyle gluten-free': q({ diets: new Set(['glutenfree']) }), 'lifestyle vegan': q({ diets: new Set(['vegan']) }), 'lifestyle dairy-free': q({ diets: new Set(['dairyfree']) }),
  'ingredient onion': q({ ingredients: new Set(['onion']) }), 'ingredient rice': q({ ingredients: new Set(['rice']) }), 'ingredient 30th': q({ ingredients: new Set(['thing 29']) }),
  'tag winter': q({ tags: new Set(['Winter']) }),
  'course + ease': q({ courses: new Set(['LUNCH']), ease: 'easy' }),
  'text onion': q({ text: 'onion' }), 'text name': q({ text: 'wrap', fields: ['NAME'] }), 'none': q({}),
};

for (const [name, query] of Object.entries(cases)) {
  test(`every filter answers the same in My box, a family box and a group: ${name}`, () => {
    const want = ids(filterRecipes(mine, query));
    assert.deepEqual(ids(filterRecipes(family, query)), want);
    assert.deepEqual(ids(filterRecipes(group, query)), want);
  });
}

test('the sanity answers: Lunch finds the saved course and the course tag', () => {
  assert.deepEqual(ids(filterRecipes(family, cases['course lunch'])), ['Chicken wrap', 'Lunch box', 'Tofu bowl']);
});

test('Favorites and stars: your own marks are laid over a shared recipe, in a family box as in a group', () => {
  const marks = { favorite: true, rating: 4, easeRating: 5, notes: 'x' };
  const item = familyBoxItems([{ entries: [entryOf(mine[1])] }], null)[0];
  const t = tileRecipe(item, marks);
  assert.deepEqual([t.favorite, t.rating, t.easeRating], [true, 4, 5]);
  assert.equal(filterRecipes([t], q({ favorites: true })).length, 1);
  assert.equal(filterRecipes([t], q({ ease: 'easy' })).length, 1);
  assert.equal(filterRecipes([tileRecipe(item)], q({ favorites: true })).length, 0);
});

test('an index written before v3 (no c, e, p) still finds a recipe by its course tag, and loses nothing else', () => {
  const old = familyBoxItems([{ entries: [{ i: 'a'.repeat(24), t: 'Wrap', tg: ['Lunch Recipes'], by: 'ann' }] }], null).map((x) => tileRecipe(x));
  assert.equal(filterRecipes(old, q({ courses: new Set(['LUNCH']) })).length, 1);
  assert.equal(filterRecipes(old, q({ ease: 'easy' })).length, 0);
});
