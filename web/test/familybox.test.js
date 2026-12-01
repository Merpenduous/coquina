// Family recipe box (2026-12-01): the website's twin of the app's FamilyBoxLists (the family's own box).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { familyBoxItems, familyBoxMembers, pulledSource, recipeForFamily, fingerprint } from '../src/family_box.js';
import { newRecipeFields } from '../src/model.js';

const family = { members: { ann: { name: 'Ann' }, bob: { name: 'Bob' }, cat: { name: 'Cat' } } };
const parts = [
  { part: 0, entries: [{ i: 'x1', t: 'zucchini bake', by: 'bob' }, { i: 'x2', t: 'Apple pie', by: 'gone', ph: true }, { i: 'x3', t: ' ', by: 'ann' }] },
  { part: 1, entries: [{ i: 'x4', t: 'Mine', by: 'ann' }, { i: 'x1', t: 'zucchini bake', by: 'bob' }] },
];

test('familyBoxItems: every family recipe by title, with who added it (a former member when they left)', () => {
  assert.deepEqual(familyBoxItems(parts, family).map((x) => [x.key, x.addedByName]), [['x2', 'a former member'], ['x4', 'Ann'], ['x1', 'Bob']]);
  assert.deepEqual(familyBoxItems([], family), []);
});

test('familyBoxMembers: how many each added; null for none', () => {
  assert.deepEqual(familyBoxMembers(parts, family), [
    { uid: 'ann', name: 'Ann', count: 1 }, { uid: 'bob', name: 'Bob', count: 1 }, { uid: 'cat', name: 'Cat', count: null }]);
});

test('pulledSource: the recipe as a new one of your own, no notes and no phone-only photo', () => {
  const f = newRecipeFields(pulledSource({ title: 'Soup', ingredients: [{ raw: '1 onion' }], steps: [{ text: 'Cook' }], servings: 4, photo: '/phone/a.jpg', notes: 'theirs' }), 5);
  assert.deepEqual([f.title, f.photo, f.notes, f.favorite, f.servings], ['Soup', null, '', false, 4]);
  assert.equal(pulledSource({ title: 'x', photo: 'https://a/b.jpg' }).photo, 'https://a/b.jpg');
});

test('recipeForFamily: the fields without id or stamps, with the backed-up photo', () => {
  const r = recipeForFamily({ id: 'r1', title: 'Soup', _ts: { title: 1 }, photoRef: 'users/u/recipes/r1/a.jpg', rating: 5 });
  assert.deepEqual(r, { fields: { title: 'Soup', photoRef: 'users/u/recipes/r1/a.jpg', rating: 5 }, photoRef: 'users/u/recipes/r1/a.jpg', move: false });
});

test('fingerprint: same recipe written differently matches; same name with other ingredients does not', () => {
  const a = { title: 'Mac and Cheese', ingredients: [{ name: 'macaroni' }, { name: 'Cheddar' }] };
  const b = { title: ' mac  and cheese', ingredients: [{ raw: '2 cups cheddar', name: 'cheddar' }, { name: 'macaroni' }] };
  assert.equal(fingerprint(a), fingerprint(b));
  assert.notEqual(fingerprint(a), fingerprint({ title: 'Mac and Cheese', ingredients: [{ name: 'shells' }] }));
  assert.equal(fingerprint({ title: 'Soup', sourceUrl: 'https://www.x.com/soup/' }), fingerprint({ title: 'soup', sourceUrl: 'http://x.com/soup' }));
});
