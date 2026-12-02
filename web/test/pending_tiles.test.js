// Waiting recipes as faded tiles at the top of the family box (Todd, 2026-12-02): the website's twin of the app's
// core family/pendingTiles.ts.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { pendingTiles, matchingPending, pendingKey, pendingIdOf, pendingChanges, PENDING_PREFIX } from '../src/pending_tiles.js';
import { familyBoxItems } from '../src/family_box.js';

const family = { members: { ann: { name: 'Ann' }, bob: { name: 'Bob' } } };
const items = familyBoxItems([{ part: 0, entries: [{ i: 'pie1', t: 'Pie', by: 'bob', ph: true, m: 50, s: 8 }] }], family);
const waiting = (id, title, more = {}) => ({ id, title, submittedBy: 'bob', submittedByName: 'Bob', move: false, ph: false, ...more });

test('pendingTiles: in the order sent, one each, keys apart from box ids; the owner sees who sent it', () => {
  const tiles = pendingTiles([waiting('soup1', 'Soup', { m: 30, s: 4 }), waiting('pie1', 'Apple pie', { edit: true }), waiting('soup1', 'Again'), waiting('x', ' '), null], items, true);
  assert.deepEqual(tiles.map((t) => [t.key, t.badge, t.byline, t.minutes, t.servings]), [
    [`${PENDING_PREFIX}soup1`, 'Waiting', 'From Bob', 30, 4],
    [`${PENDING_PREFIX}pie1`, 'Changes waiting', 'Changed by Bob', 50, 8],
  ]);
  assert.equal(tiles[0].current, null);
  assert.equal(tiles[1].current.key, 'pie1');
  assert.equal(pendingIdOf(pendingKey('pie1')), 'pie1');
  assert.equal(pendingIdOf('pie1'), null);
});

test('pendingTiles: a member sees their own as "Waiting for approval", no sender named', () => {
  const tiles = pendingTiles([waiting('soup1', 'Soup'), waiting('pie1', 'Apple pie', { edit: true })], items, false);
  assert.deepEqual(tiles.map((t) => [t.badge, t.byline]), [['Waiting for approval', 'Added by you'], ['Waiting for approval', 'Your change']]);
});

test('matchingPending: all with no search text; typed words narrow them by title (folded)', () => {
  const tiles = pendingTiles([waiting('z', 'Zucchini soup'), waiting('a', 'Almond cake'), waiting('c', 'Crème brûlée')], [], true);
  assert.deepEqual(matchingPending(tiles, '').map((t) => t.title), ['Zucchini soup', 'Almond cake', 'Crème brûlée']);
  assert.deepEqual(matchingPending(tiles, '  ').length, 3);
  assert.deepEqual(matchingPending(tiles, 'SOUP').map((t) => t.title), ['Zucchini soup']);
  assert.deepEqual(matchingPending(tiles, 'cake almond').map((t) => t.title), ['Almond cake']);
  assert.deepEqual(matchingPending(tiles, 'creme').map((t) => t.title), ['Crème brûlée']);
  assert.deepEqual(matchingPending(tiles, 'pie'), []);
});

test('pendingChanges: what a waiting change does, in short lines', () => {
  const cur = { title: 'Pie', ingredients: [{ raw: '2 apples' }, { raw: '1 cup sugar' }], steps: [{ text: 'Bake' }], servings: 6, tags: ['Dessert'] };
  assert.deepEqual(pendingChanges(cur, cur), []);
  assert.deepEqual(pendingChanges(cur, { ...cur, title: 'Apple pie', ingredients: [{ raw: '3 apples' }, { raw: '1 cup sugar' }, { raw: '1 tsp cinnamon' }], servings: 8, cookMinutes: 45 }),
    ['Title: “Pie” → “Apple pie”', 'Ingredients: 2 added, 1 removed', 'Servings: 6 → 8', 'Cook: none → 45 min']);
  assert.deepEqual(pendingChanges(cur, { ...cur, ingredients: [...cur.ingredients].reverse(), steps: [{ text: 'Bake 45 min' }], tags: ['dessert'] }),
    ['Ingredients reordered', 'Steps reworded']);
  assert.deepEqual(pendingChanges(null, { title: 'x', steps: [{ text: 'a' }, { text: 'b' }] }), ['Title: “” → “x”', 'Steps: 0 → 2']);
});
