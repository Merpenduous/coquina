// Todd (2026-12-02): a new recipe goes to the box the Recipes screen shows; the + on every box opens Add with that box.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { targetsOf, resolveBox, boxHref } from '../src/box_targets.js';

const b = {
  family: 'The Family', loaded: true,
  friends: [{ id: 'fg1', name: 'Supper Club' }],
  classes: [{ id: 'c1', name: 'Knife Skills' }, { id: 'c2', name: 'Teacher only', canAdd: false }],
};

test('targets: My recipes first, then the family, friend groups and the classes one may add to', () => {
  assert.deepEqual(targetsOf(b).map((t) => [t.key, t.label]),
    [['me', 'My recipes'], ['family', 'Family'], ['friends:fg1', 'Supper Club'], ['c1', 'Knife Skills']]);
  assert.deepEqual(targetsOf({ family: null, friends: [], classes: [] }).map((t) => t.key), ['me']);
});

test('resolve: the box showing when one may add there', () => {
  for (const key of ['me', 'family', 'friends:fg1', 'c1']) assert.equal(resolveBox(key, b).target.key, key);
  assert.equal(resolveBox('', b).target.key, 'me');
  assert.equal(resolveBox('family', b).fallback, null);
});

test('resolve: falls back to My recipes and says why; waits while the boxes load', () => {
  assert.deepEqual(resolveBox('family', { ...b, family: null }),
    { target: targetsOf({ ...b, family: null })[0], fallback: "You're not in a family right now. It goes in My recipes instead." });
  assert.equal(resolveBox('friends:gone', b).fallback, "You're not in that group any more. It goes in My recipes instead.");
  assert.equal(resolveBox('c2', b).fallback, 'Only the teacher adds recipes to Teacher only. It goes in My recipes instead.');
  // waiting, as remembered (2026-12-02: a share opens in the last box you used; test/share_move.test.js)
  assert.deepEqual(resolveBox('family', { family: null, friends: [], classes: [], loaded: false }), { target: { key: 'family', kind: 'family', label: 'Family' }, fallback: null, waiting: true });
});

test('after adding, the box page', () => {
  const href = (key) => boxHref(resolveBox(key, b).target);
  assert.deepEqual(['me', 'family', 'friends:fg1', 'c1'].map(href), ['#/box', '#/familybox', '#/friends/fg1', '#/grouprecipes/c1']);
});

test("a member's import waits in My box: approved -> it leaves My box; declined or another's copy -> it stays", async () => {
  const { settleMoves } = await import('../src/family_box.js');
  const moves = { boxA: 'mineA', boxB: 'mineB', boxC: 'mineC', boxD: 'mineD' };
  const r = settleMoves(moves, {
    pendingIds: ['boxA'], // still waiting
    entries: [{ i: 'boxB', by: 'me' }, { i: 'boxC', by: 'someoneElse' }], // B approved as mine; C is another member's
    me: 'me', // D: declined (not in the box)
  });
  // goneTo: the approved one with its box id, so its plan entries follow it (plan_follow.js).
  assert.deepEqual(r, { gone: ['mineB'], goneTo: [['mineB', 'boxB']], moves: { boxA: 'mineA' } });
  assert.deepEqual(settleMoves({}, { pendingIds: [], entries: [], me: 'me' }), { gone: [], goneTo: [], moves: {} });
});
