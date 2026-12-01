// Family recipe box (2026-12-01): the website's twin of the app's FamilyBoxLists.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { familyBoxItems, familyBoxMembers, pulledSource } from '../src/family_box.js';
import { newRecipeFields } from '../src/model.js';

const family = { members: { ann: { name: 'Ann' }, bob: { name: 'Bob' }, cat: { name: 'Cat' } } };
const lists = [
  { owner: 'ann', part: 0, entries: [{ i: 'a1', t: 'Mine' }] },
  { owner: 'bob', part: 0, entries: [{ i: 'b1', t: 'zucchini bake' }, { i: 'b2', t: 'Apple pie', ph: true }, { i: 'b3', t: ' ' }] },
  { owner: 'gone', part: 0, entries: [{ i: 'g1', t: 'Old' }] },
];

test('familyBoxItems: other current members only, by title, with the owner name', () => {
  assert.deepEqual(familyBoxItems(lists, family, 'ann').map((x) => [x.key, x.ownerName]), [['bob:b2', 'Bob'], ['bob:b1', 'Bob']]);
  assert.deepEqual(familyBoxItems([], family, 'ann'), []);
});

test('familyBoxMembers: counts, and null for someone with no list', () => {
  assert.deepEqual(familyBoxMembers(lists, family, 'ann'), [{ uid: 'bob', name: 'Bob', count: 3 }, { uid: 'cat', name: 'Cat', count: null }]);
});

test('pulledSource: the recipe as a new one of your own, no notes and no phone-only photo', () => {
  const src = pulledSource({ title: 'Soup', ingredients: [{ raw: '1 onion' }], steps: [{ text: 'Cook' }], servings: 4, photo: '/phone/a.jpg', notes: 'theirs' });
  const f = newRecipeFields(src, 5);
  assert.equal(f.title, 'Soup');
  assert.deepEqual(f.ingredients, [{ raw: '1 onion' }]);
  assert.equal(f.photo, null);
  assert.equal(f.notes, '');
  assert.equal(f.favorite, false);
  assert.equal(f.servings, 4);
  assert.equal(pulledSource({ title: 'x', photo: 'https://a/b.jpg' }).photo, 'https://a/b.jpg');
});

test('a family box that is one member\'s: only theirs, for everyone, them included', () => {
  const f = { ...family, memberUids: ['ann', 'bob', 'cat'], boxOwnerUid: 'ann' };
  assert.deepEqual(familyBoxItems(lists, f, 'ann').map((x) => x.key), ['ann:a1']);
  assert.deepEqual(familyBoxItems(lists, f, 'bob').map((x) => x.key), ['ann:a1']);
  assert.deepEqual(familyBoxMembers(lists, f, 'bob'), [{ uid: 'ann', name: 'Ann', count: 1 }]);
  // the owner left: everyone's again
  const left = { members: { bob: { name: 'Bob' }, cat: { name: 'Cat' } }, memberUids: ['bob', 'cat'], boxOwnerUid: 'ann' };
  assert.deepEqual(familyBoxItems(lists, left, 'cat').map((x) => x.key), ['bob:b2', 'bob:b1']);
});
