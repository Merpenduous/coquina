// The web's recipe filters must pick what the phone's Recipes screen picks (coquina-app recipeSearch.ts).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  fold, words, dietKey, isDiet, ingredientKey, proteinOf, easeOf, timeOf, emptyQuery, filterRecipes, filterCount,
  clearFilters, offers, sortBy,
} from '../src/filters.js';

const ing = (name, raw = name) => ({ raw, name, note: null, section: null });
const R = (o) => ({ title: '', ingredients: [], tags: [], courses: [], steps: [], description: '', notes: '', ...o });

const tacos = R({ id: 't', title: 'Chicken Tacos', ingredients: [ing('chicken thighs'), ing('Tortillas'), ing('water')], courses: ['DINNER'], tags: ['Mexican', 'Gluten free'], favorite: true, rating: 5, easeRating: 4, totalMinutes: 25, updatedAt: 30 });
const salad = R({ id: 's', title: 'Crème Fraîche Salad', ingredients: [ing('ripe Roma tomatoes'), ing('lettuce')], courses: ['LUNCH'], tags: ['Quick'], rating: 3, easeRating: 3, prepMinutes: 20, cookMinutes: 20, updatedAt: 10 });
const cake = R({ id: 'c', title: 'Lemon cake', ingredients: [ing('eggs'), ing('flour'), ing('sugar')], courses: ['SNACKS'], tags: ['mexican'], easeRating: 1, totalMinutes: 90, updatedAt: 20 });
const box = [tacos, salad, cake];
const ids = (list) => list.map((r) => r.id).join(',');
const q = (patch) => ({ ...emptyQuery(), ...patch });

test('fold drops accents and apostrophes and splits on anything else', () => {
  assert.equal(fold("Crème Fraîche—Mom's"), 'creme fraiche moms');
  assert.deepEqual(words('  Tacos tacos  chicken '), ['tacos', 'chicken']);
});

test('diet keys and what reads as a diet', () => {
  assert.equal(dietKey('Gluten free'), dietKey('GLUTEN-FREE'));
  assert.ok(isDiet('Nut free'));
  assert.ok(!isDiet('Mexican'));
});

test('ingredient keys are the grocery merge key', () => {
  assert.equal(ingredientKey('ripe Roma tomatoes'), 'roma tomato');
  assert.equal(ingredientKey('Large Eggs (about 2)'), 'egg');
  assert.equal(ingredientKey('salt, to taste'), 'salt');
});

test('protein: the pick wins, else a guess; eggs in baking do not count', () => {
  assert.equal(proteinOf(tacos), 'Chicken');
  assert.equal(proteinOf(cake), 'Vegetarian');
  assert.equal(proteinOf({ ...cake, protein: 'Beef' }), 'Beef');
  assert.equal(proteinOf(R({ title: 'Toast' })), 'Other');
});

test('ease and time buckets', () => {
  assert.deepEqual([easeOf(tacos), easeOf(salad), easeOf(cake), easeOf(R({}))], ['easy', 'medium', 'effort', null]);
  assert.deepEqual([timeOf(tacos), timeOf(salad), timeOf(cake), timeOf(R({}))], ['quick', 'average', 'long', null]);
});

test('search: everywhere by default, only the ticked fields when ticked', () => {
  assert.equal(ids(filterRecipes(box, q({ text: 'creme' }))), 's');
  assert.equal(ids(filterRecipes(box, q({ text: 'tomato' }))), 's');
  assert.equal(ids(filterRecipes(box, q({ text: 'mexican' }))), 't,c');
  assert.equal(ids(filterRecipes(box, q({ text: 'mexican', fields: ['NAME'] }))), '');
  assert.equal(ids(filterRecipes(box, q({ text: 'tortillas', fields: ['NAME'] }))), '');
  assert.equal(ids(filterRecipes(box, q({ text: 'tortillas', fields: ['INGREDIENTS'] }))), 't');
});

test('several of one kind mean any of them; kinds combine with AND', () => {
  assert.equal(ids(filterRecipes(box, q({ courses: new Set(['DINNER', 'LUNCH']) }))), 't,s');
  assert.equal(ids(filterRecipes(box, q({ courses: new Set(['DINNER', 'LUNCH']), ease: 'medium' }))), 's');
  assert.equal(ids(filterRecipes(box, q({ favorites: true }))), 't');
  assert.equal(ids(filterRecipes(box, q({ time: 'long' }))), 'c');
  assert.equal(ids(filterRecipes(box, q({ proteins: new Set(['Chicken', 'Vegetarian']) }))), 't,s,c');
  assert.equal(ids(filterRecipes(box, q({ diets: new Set([dietKey('Gluten-free')]) }))), 't');
  assert.equal(ids(filterRecipes(box, q({ ingredients: new Set(['roma tomato', 'egg']) }))), 's,c');
  assert.equal(ids(filterRecipes(box, q({ tags: new Set(['Mexican']) }))), 't,c');
  assert.equal(ids(filterRecipes(box, q({ under30: true }))), 't');
});

test('the Filters count leaves out Favorites, and Clear all keeps it and the search', () => {
  const full = q({ text: 'x', favorites: true, courses: new Set(['DINNER']), ease: 'easy', proteins: new Set(['Beef']) });
  assert.equal(filterCount(full), 3);
  const cleared = clearFilters(full);
  assert.equal(filterCount(cleared), 0);
  assert.equal(cleared.favorites, true);
  assert.equal(cleared.text, 'x');
});

test('offers: built-in lifestyles first, top tags without diets, ingredients without water, proteins present', () => {
  const o = offers(box);
  assert.equal(o.diets[0].label, 'Gluten-free');
  assert.ok(o.tags.includes('Mexican') && !o.tags.some((t) => /gluten/i.test(t)));
  assert.equal(o.tags[0], 'Mexican');
  assert.ok(!o.ingredients.includes('water'));
  assert.deepEqual(o.proteins, ['Chicken', 'Vegetarian']);
});

test('sorts: recently changed, A-Z, rating best first, cook time short to long', () => {
  assert.equal(ids(sortBy(box, 'recent')), 't,c,s');
  assert.equal(ids(sortBy(box, 'az')), 't,s,c');
  assert.equal(ids(sortBy(box, 'stars')), 't,s,c');
  assert.equal(ids(sortBy(box, 'time')), 't,s,c');
});

// Todd (2026-12-01): "when I hit the filter and 'lunch' it doesn't find anything". Page and file imports put the site's
// category in the tags and leave courses empty, so the Course chips found nothing.
test('a course filter also finds recipes whose course is only a tag', () => {
  const t = (id, tags, courses = []) => R({ id, tags, courses });
  const books = [t('wrap', ['Lunch', 'Quick']), t('sandwich', ['lunch recipes']), t('lunches', ['LUNCHES']), t('stored', [], ['LUNCH']),
    t('eggs', ['Brunch']), t('toast', ['Breakfast Ideas']), t('roast', ['Supper', 'Main Dish']), t('dip', ['Appetizers']), t('cookie', ['Snack']),
    t('party', ['Dinner Party']), t('swap', ['Breakfast for Dinner']), t('plain', ['Italian'])];
  const f = (c) => ids(filterRecipes(books, q({ courses: new Set([c]) })));
  assert.equal(f('LUNCH'), 'wrap,sandwich,lunches,stored');
  assert.equal(f('BREAKFAST'), 'eggs,toast');
  assert.equal(f('DINNER'), 'roast');
  assert.equal(f('SNACKS'), 'dip,cookie');
});
