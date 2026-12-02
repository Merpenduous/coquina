// Family recipe box (2026-12-01): the website's twin of the app's FamilyBoxLists (the family's own box).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  familyBoxItems, familyBoxMembers, boxCountsByAdder, sharedCountsByOwner, memberRecipeCountText, pulledSource, recipeForFamily, fingerprint, familyMarkKey, NO_MARKS, marksFrom, marksEmpty, othersFrom,
  groupMarkKey, votesFrom, groupAverage, groupOthers, simplifiedToBoxRequest, simplifiedToBoxMessage, simplifiedToBoxFailed,
  tileRecipe, openingByline,
} from '../src/family_box.js';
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
  assert.deepEqual(r, { fields: { title: 'Soup', photoRef: 'users/u/recipes/r1/a.jpg', rating: 5 }, photoRef: 'users/u/recipes/r1/a.jpg', move: false, ownId: 'r1' });
});

test('fingerprint: same recipe written differently matches; same name with other ingredients does not', () => {
  const a = { title: 'Mac and Cheese', ingredients: [{ name: 'macaroni' }, { name: 'Cheddar' }] };
  const b = { title: ' mac  and cheese', ingredients: [{ raw: '2 cups cheddar', name: 'cheddar' }, { name: 'macaroni' }] };
  assert.equal(fingerprint(a), fingerprint(b));
  assert.notEqual(fingerprint(a), fingerprint({ title: 'Mac and Cheese', ingredients: [{ name: 'shells' }] }));
  assert.equal(fingerprint({ title: 'Soup', sourceUrl: 'https://www.x.com/soup/' }), fingerprint({ title: 'soup', sourceUrl: 'http://x.com/soup' }));
});

test('your own marks on a family recipe use the app\'s sharedMarks key and shape', () => {
  assert.equal(familyMarkKey('fam1', 'abc'), 'f_fam1_abc');
  assert.deepEqual(marksFrom(null), NO_MARKS);
  assert.deepEqual(marksFrom({ rating: 4, easeRating: 9, favorite: 'yes', notes: 'salt', at: 1 }),
    { rating: 4, easeRating: null, favorite: false, notes: 'salt' });
  assert.equal(marksEmpty(NO_MARKS), true);
  assert.equal(marksEmpty({ ...NO_MARKS, notes: '  ' }), true);
  assert.equal(marksEmpty({ ...NO_MARKS, favorite: true }), false);
});

test('everyone else\'s votes come from boxMarks, anything unusable left out', () => {
  assert.deepEqual(othersFrom(null), []);
  assert.deepEqual(othersFrom({ people: [{ uid: 'a', name: 'Ann', rating: 5, easeRating: 2, favorite: true }, { name: 'no uid' }, { uid: 'b', rating: 0 }] }), [
    { uid: 'a', name: 'Ann', rating: 5, easeRating: 2, favorite: true },
    { uid: 'b', name: 'Member', rating: null, easeRating: null, favorite: false },
  ]);
});

test('a group recipe: votes from the ratings docs, average, and everyone else by vote then name', () => {
  assert.equal(groupMarkKey('g1', 'r1'), 'g_g1_r1');
  const votes = votesFrom([['me', { stars: 2 }], ['ann', { stars: 5 }], ['bob', { stars: 9 }], ['gone', { stars: 4 }]]);
  assert.deepEqual([...votes], [['me', 2], ['ann', 5], ['gone', 4]]);
  assert.equal(groupAverage(votes), 11 / 3);
  assert.equal(groupAverage(new Map()), null);
  const names = new Map([['me', 'Me'], ['ann', 'Ann'], ['cat', 'Cat']]);
  const rows = [{ uid: 'cat', name: 'x', rating: 3, easeRating: 4, favorite: true }, { uid: 'ann', name: 'x', rating: null, easeRating: 1, favorite: false }];
  assert.deepEqual(groupOthers(rows, votes, names, 'me'), [
    { uid: 'ann', name: 'Ann', rating: 5, easeRating: 1, favorite: false },
    { uid: 'cat', name: 'Cat', rating: null, easeRating: 4, favorite: true },
  ]);
});

test('member recipe counts: by who added each box recipe (de-duplicated, blank titles skipped) or who shared it', () => {
  const c = boxCountsByAdder(parts);
  assert.deepEqual([...c.entries()].sort(), [['ann', 1], ['bob', 1], ['gone', 1]]);
  assert.equal(boxCountsByAdder([]).size, 0);
  const s = sharedCountsByOwner([{ ownerUid: 'ann' }, { ownerUid: 'ann' }, { ownerUid: 'bob' }, {}, null]);
  assert.deepEqual([s.get('ann'), s.get('bob'), s.get('cat')], [2, 1, undefined]);
  assert.deepEqual([0, 1, 12].map(memberRecipeCountText), ['No recipes yet', '1 recipe', '12 recipes']);
});

test('Simplify on a family recipe goes to the box as an edit: the owner\'s straight in, a member\'s to the owner', () => {
  const base = { id: 'x1', title: 'Soup', steps: [{ text: 'Cook.' }], simplifiedSteps: null, tidy: { cleanup: 3 }, _ts: { title: 1 } };
  const steps = [{ text: 'Cook it.', section: null, ingredientRefs: [], detail: null, highlights: [] }];
  const req = simplifiedToBoxRequest('fam1', 'x1', base, steps);
  assert.deepEqual(req, { familyId: 'fam1', id: 'x1', fields: { title: 'Soup', steps: [{ text: 'Cook.' }], simplifiedSteps: steps } });
  assert.equal('tidy' in req.fields, false); // the box keeps its own flags; the single-recipe Simplify sets none
  // The app's FamilyBoxRecipeScreen words.
  assert.equal(simplifiedToBoxMessage('updated', 'the family box'), 'Simplified steps saved to the family box.');
  assert.equal(simplifiedToBoxMessage('updated', 'Supper club'), 'Simplified steps saved to Supper club.');
  assert.equal(simplifiedToBoxMessage('pending', 'the family box'), "Simplified steps sent to the family's owner for approval.");
  assert.equal(simplifiedToBoxFailed('the family box'), "Simplified here, but they couldn't be saved to the family box.");
});

test('familyBoxItems reads the v 4 buckets (db review DM-2) and the old numbered parts alike, one item per id', () => {
  const docs = [
    { part: 0, entries: [{ i: 'a1', t: 'Soup', by: 'ann' }] },
    { bucket: '', split: true, entries: [], v: 4 },
    { bucket: 'a', entries: [{ i: 'a1', t: 'Soup', by: 'ann' }, { i: 'a9', t: 'Pie', by: 'bob' }], v: 4 },
  ];
  assert.deepEqual(familyBoxItems(docs, family).map((x) => x.key), ['a9', 'a1']);
  assert.deepEqual([...boxCountsByAdder(docs)].sort(), [['ann', 1], ['bob', 1]]);
});

test('opening a box recipe: the page shows what the titles know at once (the app\'s tile placeholder), same words', () => {
  // Todd (2026-12-02): "it's taking a long time to load stuff". The recipe comes from the server (familyBoxRecipe); until
  // then the page has its title, time, servings, photo and who added it, all from the index already on the page.
  const [item] = familyBoxItems([{ entries: [{ i: 'c1', t: 'Weeknight Chili', by: 'ann', m: 45, s: 6, ph: true }] }], family);
  const r = tileRecipe(item);
  assert.deepEqual([r.title, r.totalMinutes, r.servings], ['Weeknight Chili', 45, 6]);
  assert.equal(openingByline(item, 'the family box'), 'In the family box, added by Ann.');
  assert.equal(openingByline(item, 'Supper club'), 'In Supper club, added by Ann.');
});
