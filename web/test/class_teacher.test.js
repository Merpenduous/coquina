// Todd (2026-12-02): "cooking class - add recipe is teacher only". Only a class's teacher (its owner, ownerUid) adds
// recipes; a member's + and imports go to My recipes with why, Share recipes and Copy to the class aren't offered, and
// their recipes shared before stay (they can still update or take out their own). Twin of the app's core
// Groups.canAdd / GroupsRepository.shareRecipe.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { canAddToClass, maySendToClass, TEACHER_ONLY } from '../src/class_share.js';
import { targetsOf, resolveBox } from '../src/box_targets.js';
import { sendTargets } from '../src/box_send.js';

const cls = { id: 'c1', name: 'Knife Skills', ownerUid: 'teach' };

test('only the teacher (the owner) adds; nobody signed out; the words match the app', () => {
  assert.equal(canAddToClass(cls, 'teach'), true);
  assert.equal(canAddToClass(cls, 'mem'), false);
  assert.equal(canAddToClass(cls, null), false);
  assert.equal(canAddToClass(null, 'teach'), false);
  // After Designate owner the new owner is the teacher.
  assert.equal(canAddToClass({ ...cls, ownerUid: 'mem' }, 'mem'), true);
  assert.equal(TEACHER_ONLY, 'Only the teacher adds recipes to this class.');
});

test('a member may still update a recipe of theirs already in the class, not add one or put back one taken out', () => {
  const shared = new Map([
    ['old', { id: 'old', ownerUid: 'mem' }],
    ['gone', { id: 'gone', ownerUid: 'mem', isDeleted: true }],
    ['t1', { id: 't1', ownerUid: 'teach' }],
  ]);
  assert.equal(maySendToClass(cls, 'mem', 'old', shared), true);
  assert.equal(maySendToClass(cls, 'mem', 'new', shared), false);
  assert.equal(maySendToClass(cls, 'mem', 'gone', shared), false);
  assert.equal(maySendToClass(cls, 'mem', 't1', shared), false);
  assert.equal(maySendToClass(cls, 'teach', 'new', shared), true);
  assert.equal(maySendToClass(cls, 'mem', 'old', [...shared.values()]), true);
});

test('a class the person does not teach: not a target, and the + on it adds to My recipes with why', () => {
  const b = { family: null, friends: [], loaded: true, classes: [{ id: 'c1', name: 'Knife Skills', canAdd: canAddToClass(cls, 'mem') }] };
  assert.deepEqual(targetsOf(b).map((t) => t.key), ['me']);
  assert.deepEqual(resolveBox('c1', b), {
    target: { key: 'me', kind: 'me', label: 'My recipes' },
    fallback: 'Only the teacher adds recipes to Knife Skills. It goes in My recipes instead.',
  });
  const t = { ...b, classes: [{ id: 'c1', name: 'Knife Skills', canAdd: canAddToClass(cls, 'teach') }] };
  assert.equal(resolveBox('c1', t).target.key, 'c1');
  assert.equal(resolveBox('c1', t).fallback, null);
});

test('My box > Select: a class is offered only to its teacher (the view filters before sendTargets)', () => {
  const classes = [cls, { id: 'c2', name: 'Baking', ownerUid: 'mem' }];
  const mine = (uid) => sendTargets({ classes: classes.filter((g) => canAddToClass(g, uid)) }).map((x) => x.id);
  assert.deepEqual(mine('mem'), ['c2']);
  assert.deepEqual(mine('teach'), ['c1']);
});
