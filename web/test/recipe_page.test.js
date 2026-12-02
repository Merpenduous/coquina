// The recipe page's app-parity rules (src/recipe_page.js): share text, tags, simplified steps, I made this, group share.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  shareTextOf, hasTag, withTag, boxTagsOf, shownSteps, hasSimplified, madeItMessage, drawFields, groupShareFields,
  sourceLinkOf, unitSystem, setUnitSystem,
} from '../src/recipe_page.js';

test('share text: the title and the link for a web recipe, as the app', () => {
  assert.equal(shareTextOf({ title: 'Soup', sourceUrl: ' https://example.com/soup ', ingredients: [{ raw: '1 onion' }] }),
    'Soup\nhttps://example.com/soup');
});

test('share text: everything written out when there is no link', () => {
  const r = { title: 'Soup', description: 'Warm.', sourceUrl: 'recipekeeper:12', ingredients: [{ raw: '1 onion', name: 'onion' }, { raw: '2 cups stock' }],
    steps: [{ text: 'Chop.' }, { text: 'Simmer.' }] };
  assert.equal(shareTextOf(r), 'Soup\n\nWarm.\n\nIngredients\n- 1 onion\n- 2 cups stock\n\nSteps\n1. Chop.\n2. Simmer.');
  assert.equal(shareTextOf({ title: 'Toast', description: '  ' }), 'Toast');
});

test('tags: no two that differ only in case; blanks ignored', () => {
  assert.deepEqual(withTag(['Pasta'], ' pasta '), ['Pasta']);
  assert.deepEqual(withTag(['Pasta'], '  '), ['Pasta']);
  assert.deepEqual(withTag(['Pasta'], ' Italian/Pasta '), ['Pasta', 'Italian/Pasta']);
  assert.equal(hasTag(['Soup'], 'SOUP'), true);
  assert.deepEqual(boxTagsOf([{ tags: ['soup', 'Winter'] }, { tags: ['Soup', 'apple', 7] }, {}]), ['apple', 'soup', 'Winter']);
});

test('simplified steps: shown only when asked for and there are some', () => {
  const r = { steps: [{ text: 'a' }, { text: 'b' }], simplifiedSteps: [{ text: 'ab' }] };
  assert.equal(hasSimplified(r), true);
  assert.deepEqual(shownSteps(r, true), [{ text: 'ab' }]);
  assert.deepEqual(shownSteps(r, false), r.steps);
  assert.equal(hasSimplified({ steps: [], simplifiedSteps: null }), false);
  assert.equal(hasSimplified({ steps: [{ text: 'a' }], simplifiedSteps: [] }), false);
  assert.deepEqual(shownSteps({ steps: [{ text: 'a' }], simplifiedSteps: [] }, true), [{ text: 'a' }]);
});

test('I made this: the app message', () => {
  assert.equal(madeItMessage(0), 'Logged. Enjoy!');
  assert.equal(madeItMessage(1), 'Logged, and 1 pantry item was drawn down.');
  assert.equal(madeItMessage(3), 'Logged, and 3 pantry items were drawn down.');
});

test('pantry draw fields: amount, uses and time; containers and count only when they matter', () => {
  const before = { id: 'p', level: 'FULL', fraction: 1, usesSinceRestock: 0, count: null, containers: null };
  assert.deepEqual(drawFields(before, { ...before, fraction: 0.95, usesSinceRestock: 1, updatedAt: 5 }),
    { level: 'FULL', fraction: 0.95, usesSinceRestock: 1, updatedAt: 5 });
  const jars = { ...before, containers: [1, 0.4] };
  assert.deepEqual(drawFields(jars, { ...jars, containers: [1, 0.3], fraction: 0.65, usesSinceRestock: 1, updatedAt: 6 }),
    { level: 'FULL', fraction: 0.65, usesSinceRestock: 1, updatedAt: 6, containers: [1, 0.3] });
  const cans = { ...before, count: 3 };
  assert.deepEqual(drawFields(cans, { ...cans, usesSinceRestock: 2, updatedAt: 7 }), { level: 'FULL', fraction: 1, usesSinceRestock: 2, updatedAt: 7 });
});

test('group share: the same recipe with nobody\'s marks and no backed-up photo (GroupDocs.forGroup)', () => {
  const r = { id: 'r1', _ts: { a: 1 }, _m: 2, title: 'Pie', favorite: true, rating: 5, notes: 'mine', cookedCount: 4, easeRating: 3,
    photo: '/data/user/0/photo.jpg', photoRef: 'users/u/recipes/r1/abc.jpg', tags: ['x'], simplifiedSteps: [{ text: 's' }] };
  const f = groupShareFields(r, { ownerUid: 'u', ownerName: 'Todd', now: 9 });
  assert.equal('id' in f || '_ts' in f || '_m' in f || 'photoRef' in f, false);
  assert.deepEqual({ fav: f.favorite, rating: f.rating, notes: f.notes, n: f.cookedCount, photo: f.photo, box: f.boxId },
    { fav: false, rating: null, notes: '', n: 0, photo: null, box: 'my-box' });
  assert.deepEqual({ o: f.ownerUid, n: f.ownerName, at: f.sharedAt, d: f.isDeleted, e: f.easeRating, t: f.tags, s: f.simplifiedSteps },
    { o: 'u', n: 'Todd', at: 9, d: false, e: 3, t: ['x'], s: [{ text: 's' }] });
  assert.equal(groupShareFields({ ...r, photo: 'https://x.test/p.jpg' }, { ownerUid: 'u', now: 1 }).photo, 'https://x.test/p.jpg');
});

test('source link: the page, else a name that is a web address, else none', () => {
  assert.equal(sourceLinkOf({ sourceUrl: 'https://a.test/x', sourceName: 'A' }), 'https://a.test/x');
  assert.equal(sourceLinkOf({ sourceUrl: 'javascript:alert(1)', sourceName: 'example.com' }), 'https://example.com');
  assert.equal(sourceLinkOf({ sourceName: 'Grandma' }), null);
});

test('metric units: remembered per browser, US by default, survives blocked storage', () => {
  const mem = new Map();
  const store = { getItem: (k) => mem.get(k) ?? null, setItem: (k, v) => mem.set(k, v) };
  assert.equal(unitSystem(store), 'US');
  setUnitSystem('METRIC', store);
  assert.equal(unitSystem(store), 'METRIC');
  const blocked = { getItem: () => { throw new Error('no'); }, setItem: () => { throw new Error('no'); } };
  setUnitSystem('METRIC', blocked);
  assert.equal(unitSystem(blocked), 'METRIC');
  setUnitSystem('US', blocked);
  assert.equal(unitSystem(blocked), 'US');
});
