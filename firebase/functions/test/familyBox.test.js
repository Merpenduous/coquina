// Family recipe box (2026-12-01): the pure decisions in familyBox.js.
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const B = require('../familyBox');

const fam = (...uids) => ({ memberUids: uids });
const list = (owner, ...ids) => ({ owner, entries: ids.map((i) => ({ i, t: `Recipe ${i}` })) });

test('decideFamilyRecipe: both current members and the owner lists it', () => {
  assert.deepEqual(B.decideFamilyRecipe({ family: fam('a', 'b'), uid: 'a', owner: 'b', recipeId: 'r1', lists: [list('b', 'r1')] }), { ok: true });
});

test('decideFamilyRecipe: the caller left, the owner left, the family is gone', () => {
  assert.equal(B.decideFamilyRecipe({ family: fam('b'), uid: 'a', owner: 'b', recipeId: 'r1', lists: [list('b', 'r1')] }).code, 'permission-denied');
  assert.equal(B.decideFamilyRecipe({ family: fam('a'), uid: 'a', owner: 'b', recipeId: 'r1', lists: [list('b', 'r1')] }).code, 'not-found');
  assert.equal(B.decideFamilyRecipe({ family: null, uid: 'a', owner: 'b', recipeId: 'r1', lists: [] }).code, 'not-found');
});

test('decideFamilyRecipe: a recipe the owner keeps out of the family box (not listed) is refused', () => {
  assert.equal(B.decideFamilyRecipe({ family: fam('a', 'b'), uid: 'a', owner: 'b', recipeId: 'r2', lists: [list('b', 'r1')] }).code, 'not-found');
  // Someone else's list naming it does not count: only the owner's own.
  assert.equal(B.decideFamilyRecipe({ family: fam('a', 'b', 'c'), uid: 'a', owner: 'b', recipeId: 'r2', lists: [list('c', 'r2')] }).code, 'not-found');
});

test('shareableFields: drops the owner\'s own bookkeeping and a phone-only photo path', () => {
  const doc = {
    title: 'Soup', ingredients: [{ raw: '1 onion' }], steps: [{ text: 'Cook' }], tags: ['easy'],
    _ts: { title: 1 }, _m: { seconds: 1, nanoseconds: 0 }, isDeleted: false, photoRef: 'users/b/recipes/r1/' + 'a'.repeat(32) + '.jpg',
    favorite: true, rating: 5, easeRating: 3, cookedCount: 4, makeSecondsTotal: 60, makeTimedCount: 1, boxId: 'x', notes: 'mine',
    photo: '/data/user/0/app/files/photo.jpg',
  };
  assert.deepEqual(B.shareableFields(doc), { title: 'Soup', ingredients: [{ raw: '1 onion' }], steps: [{ text: 'Cook' }], tags: ['easy'] });
  assert.equal(B.shareableFields({ ...doc, photo: 'https://x.com/a.jpg' }).photo, 'https://x.com/a.jpg');
});

test('shareableFields: deleted or untitled is nothing', () => {
  assert.equal(B.shareableFields({ title: 'Soup', isDeleted: true }), null);
  assert.equal(B.shareableFields({ title: '  ' }), null);
  assert.equal(B.shareableFields(null), null);
});

test('photoPathOf: only the owner\'s own recipe photo object', () => {
  const ok = 'users/b/recipes/r1/' + 'a'.repeat(32) + '.jpg';
  assert.equal(B.photoPathOf({ photoRef: ok }, 'b'), ok);
  assert.equal(B.photoPathOf({ photoRef: ok }, 'c'), null);
  assert.equal(B.photoPathOf({ photoRef: 'users/b/cooks/r1/' + 'a'.repeat(32) + '.jpg' }, 'b'), null);
  assert.equal(B.photoPathOf({ photoRef: ok + '\n' }, 'b'), null);
  assert.equal(B.photoPathOf({}, 'b'), null);
});

test('familyBoxOwner and decideFamilyRecipe: while the box is one member\'s, only their recipes come', () => {
  assert.equal(B.familyBoxOwner({ memberUids: ['a', 'b'], boxOwnerUid: 'b' }), 'b');
  assert.equal(B.familyBoxOwner({ memberUids: ['a'], boxOwnerUid: 'b' }), null); // left: everyone's again
  assert.equal(B.familyBoxOwner({ memberUids: ['a'] }), null);
  const family = { memberUids: ['a', 'b', 'c'], boxOwnerUid: 'b' };
  assert.deepEqual(B.decideFamilyRecipe({ family, uid: 'a', owner: 'b', recipeId: 'r1', lists: [list('b', 'r1')] }), { ok: true });
  assert.equal(B.decideFamilyRecipe({ family, uid: 'a', owner: 'c', recipeId: 'r2', lists: [list('c', 'r2')] }).code, 'not-found');
});

test('decideSetFamilyBox: owner only', () => {
  const family = { members: { a: {}, b: {} } };
  assert.deepEqual(B.decideSetFamilyBox({ family, uid: 'a', ownerUid: 'a' }), { ok: true });
  assert.equal(B.decideSetFamilyBox({ family, uid: 'b', ownerUid: 'a' }).code, 'permission-denied');
  assert.equal(B.decideSetFamilyBox({ family, uid: 'z', ownerUid: 'a' }).code, 'not-found');
});
