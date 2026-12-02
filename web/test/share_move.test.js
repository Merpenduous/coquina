// Todd (2026-12-02): "shared recipe open in the last box you used" and "moving to family box should move everything".
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { sharedText, shareHref, handedLink } from '../src/share_in.js';
import { resolveBox, rememberedTarget, startingBox, targetsOf } from '../src/box_targets.js';
import { marksFrom, marksEmpty, NO_MARKS, cookHistoryOf, copiedFields, recipeForFamily, withMarks, tileRecipe } from '../src/family_box.js';

test('a share into the installed site opens Add a recipe with what was shared; anything else is not a share', () => {
  assert.equal(sharedText('?title=Soup&text=Try%20this%20https%3A%2F%2Fex.com%2Fsoup&url='), 'Try this https://ex.com/soup Soup');
  assert.equal(sharedText('?url=https%3A%2F%2Fex.com%2Fa&text=x'), 'https://ex.com/a x');
  assert.equal(shareHref('/share', '?url=https%3A%2F%2Fex.com%2Fa'), `/#/add?from=link&shared=${encodeURIComponent('https://ex.com/a')}`);
  assert.equal(shareHref('/share/', ''), '/#/add?from=link');
  assert.equal(shareHref('/', '?url=x'), null);
  assert.equal(shareHref('/shared', '?url=x'), null);
  assert.equal(handedLink(new URLSearchParams('shared=hello')), 'hello');
  assert.equal(handedLink(new URLSearchParams('url=https%3A%2F%2Fex.com')), 'https://ex.com');
  assert.equal(handedLink(new URLSearchParams('from=link')), null);
  assert.equal(handedLink(null), null);
});

test('a new recipe starts on the box this tab showed, else the one shown last in this browser, else My box', () => {
  assert.deepEqual(startingBox('family', { key: 'c1', label: 'Knife Skills' }), { key: 'family', label: null });
  assert.deepEqual(startingBox(null, { key: 'friends:fg1', label: 'Supper Club' }), { key: 'friends:fg1', label: 'Supper Club' });
  assert.deepEqual(startingBox('', null), { key: 'me', label: null });
  assert.deepEqual(startingBox(null, { key: 5 }), { key: 'me', label: null });
});

test('while the family and groups load, the box last used waits under its remembered name; then it is there or falls back', () => {
  const loading = { family: null, friends: [], classes: [], loaded: false };
  assert.deepEqual(resolveBox('family', loading), { target: { key: 'family', kind: 'family', label: 'Family' }, fallback: null, waiting: true });
  assert.deepEqual(resolveBox('friends:fg1', loading, 'Supper Club'), { target: { key: 'friends:fg1', kind: 'friends', id: 'fg1', label: 'Supper Club' }, fallback: null, waiting: true });
  assert.equal(resolveBox('c1', loading).target.label, 'your group');
  assert.deepEqual(resolveBox('me', loading), { target: targetsOf(loading)[0], fallback: null });
  // listed: there at once
  assert.deepEqual(resolveBox('family', { ...loading, family: 'Ours' }), { target: { key: 'family', kind: 'family', label: 'Family' }, fallback: null });
  // loaded and gone: My recipes, and why
  assert.equal(resolveBox('friends:fg1', { ...loading, loaded: true }, 'Supper Club').fallback, "You're not in that group any more. It goes in My recipes instead.");
  assert.equal(rememberedTarget('friends:', 'x'), null);
  assert.equal(rememberedTarget('me', 'x'), null);
});

test('marks carry the cook history a move into the box brought: read, shown, kept, brought back with a copy', () => {
  const doc = { rating: 5, easeRating: null, favorite: true, notes: 'n'.repeat(5000), cookedCount: 3, makeSecondsTotal: 3600, makeTimedCount: 2, at: 1 };
  const m = marksFrom(doc);
  assert.deepEqual(m, { rating: 5, easeRating: null, favorite: true, notes: 'n'.repeat(5000), cookedCount: 3, makeSecondsTotal: 3600, makeTimedCount: 2 });
  assert.deepEqual(marksFrom({ cookedCount: -1, makeSecondsTotal: 60 }), NO_MARKS);
  assert.deepEqual(cookHistoryOf({ cookedCount: 2 }), { cookedCount: 2 });
  // only cook history left: still something to keep (the doc isn't deleted)
  assert.equal(marksEmpty({ ...NO_MARKS, cookedCount: 1 }), false);
  assert.equal(marksEmpty(NO_MARKS), true);
  // the tile and the page as the person sees it
  const tile = tileRecipe({ key: 'b1', entry: { i: 'b1', t: 'Stew' } }, doc);
  assert.deepEqual([tile.rating, tile.favorite, tile.cookedCount, tile.makeTimedCount], [5, true, 3, 2]);
  assert.equal(withMarks({ id: 'x', cookedCount: 0 }, { rating: 2 }).cookedCount, 0);
  // Copy to My box / leaving with Copy all: everything comes back
  const f = copiedFields({ title: 'Stew' }, 1, { marks: m });
  assert.deepEqual([f.rating, f.favorite, f.notes.length, f.cookedCount, f.makeSecondsTotal, f.makeTimedCount], [5, true, 5000, 3, 3600, 2]);
});

test('a move sends the whole recipe, the person’s own fields too, and its id in My box', () => {
  const own = { id: 'own1', title: 'Stew', rating: 4, favorite: true, notes: 'mine', cookedCount: 2, makeSecondsTotal: 600, makeTimedCount: 1, tags: ['x'], _ts: { title: 1 } };
  const sent = { ...recipeForFamily(own), move: true };
  assert.equal(sent.ownId, 'own1');
  for (const k of ['rating', 'favorite', 'notes', 'cookedCount', 'makeSecondsTotal', 'makeTimedCount', 'tags']) assert.deepEqual(sent.fields[k], own[k], k);
  // a copy from another box has no id of the person's own
  assert.equal(recipeForFamily({ ...own, _fromBox: { familyId: 'f1', id: 'a'.repeat(24) } }).ownId, undefined);
  assert.equal(recipeForFamily({ title: 'No id' }).ownId, undefined);
});
