// Everyone's marks on a shared recipe (2026-12-01): the pure decisions in boxMarks.js.
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const B = require('../boxMarks');

test('targetOf: a family or group, safe ids, one key per box and recipe', () => {
  assert.deepEqual(B.targetOf({ box: 'family', boxId: 'F1', recipeId: 'abc' }), { box: 'family', boxId: 'F1', recipeId: 'abc', key: 'f_F1_abc' });
  assert.equal(B.targetOf({ box: 'group', boxId: 'G', recipeId: 'r' }).key, 'g_G_r');
  assert.ok(B.targetOf({ box: 'users', boxId: 'x', recipeId: 'y' }).error);
  assert.ok(B.targetOf({ box: 'family', boxId: '../x', recipeId: 'y' }).error);
  assert.ok(B.targetOf({ box: 'family', boxId: 'F', recipeId: '' }).error);
});

test('marksOf: stars and faces 1..5, the heart; nothing left = remove; notes never kept', () => {
  assert.deepEqual(B.marksOf({ rating: 4, easeRating: 2, favorite: true, notes: 'secret' }), { rating: 4, easeRating: 2, favorite: true });
  assert.deepEqual(B.marksOf({ rating: 9, easeRating: 2.5, favorite: 'yes' }), null);
  assert.equal(B.marksOf({}), null);
});

test("peopleOf: everyone else's, current members only, named, best rated first", () => {
  const box = { memberUids: ['me', 'ann', 'bob'], members: { ann: { name: 'Ann' }, bob: { name: 'Bob' } } };
  const rows = [
    { uid: 'me', rating: 5 },
    { uid: 'bob', rating: 5, favorite: true },
    { uid: 'ann', rating: 3, easeRating: 4 },
    { uid: 'gone', rating: 1 },
  ];
  assert.deepEqual(B.peopleOf(rows, box, 'me'), [
    { uid: 'bob', name: 'Bob', rating: 5, easeRating: null, favorite: true },
    { uid: 'ann', name: 'Ann', rating: 3, easeRating: 4, favorite: false },
  ]);
});
