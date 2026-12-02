// Fill my week must follow the phone's rule (coquina-app packages/core/src/plan/weekFill.ts).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { isDinner, fitsSlot, openDays, split, mixLabel, draftMix, draftWeek, swapPick, removePick, pickKey, whereFree, mainProtein, cuisine } from '../src/weekfill.js';

const ing = (name) => ({ raw: name, name });
const R = (id, o = {}) => ({ id, title: `Meal ${id}`, ingredients: [], tags: [], courses: [], ...o });
let seed = 1;
const random = () => { seed = (seed * 16807) % 2147483647; return seed / 2147483647; };

test('what counts as dinner and fits a slot', () => {
  assert.ok(isDinner(R('a', { courses: ['DINNER'] })));
  assert.ok(!isDinner(R('b', { courses: ['LUNCH'] })));
  assert.ok(isDinner(R('c', { title: 'Steak with Garlic Bread' })));
  assert.ok(!isDinner(R('d', { title: 'Garlic Bread' })));
  assert.ok(!isDinner(R('e', { tags: ['Dessert'] })));
  assert.ok(fitsSlot(R('f', { courses: ['SNACKS'] }), 'SNACK'));
});

test('open days: from today on, a slot with anything in it is taken', () => {
  const entries = [{ epochDay: 101, course: null, title: 'Leftovers' }, { epochDay: 102, course: 'LUNCH', title: 'x' }];
  assert.deepEqual(openDays(100, 101, entries, 'DINNER'), [102, 103, 104, 105, 106]);
  assert.deepEqual(openDays(100, 101, entries, 'LUNCH'), [101, 103, 104, 105, 106]);
});

test('the favorites / new split and its label', () => {
  assert.deepEqual(split(7, 50), [4, 3]);
  assert.equal(mixLabel(7, 50), '4 favorites, 3 new');
  assert.equal(mixLabel(7, 100), 'All 7 favorites');
  assert.equal(mixLabel(0, 50), 'Nothing open on those dates');
});

test('draft: no recipe twice, favorites and new by the slider, already planned recipes left out', () => {
  const recipes = [
    R('f1', { courses: ['DINNER'], favorite: true }), R('f2', { courses: ['DINNER'], rating: 5 }), R('f3', { courses: ['DINNER'], favorite: true }),
    R('n1', { courses: ['DINNER'] }), R('n2', { courses: ['DINNER'] }), R('l1', { courses: ['LUNCH'] }),
  ];
  const entries = [{ epochDay: 99, recipeId: 'f3', title: 'Meal f3', course: 'DINNER' }];
  const d = draftMix(50, [100, 101, 102, 103], recipes, entries, new Map(), 0, { random });
  const ids = d.picks.map((p) => p.recipe.id);
  assert.equal(new Set(ids).size, 4);
  assert.ok(!ids.includes('f3') && !ids.includes('l1'));
  assert.equal(ids.filter((i) => i.startsWith('f')).length, 2);
  const all = draftMix(100, [100, 101, 102, 103], recipes, entries, new Map(), 0, { random });
  assert.equal(all.picks.length, 4, 'the new line fills in when favorites run short');
  assert.equal(all.short, 0);
});

test('several slots never repeat a recipe, sorted by day then slot', () => {
  const recipes = [R('a', { courses: ['DINNER', 'LUNCH'] }), R('b', { courses: ['LUNCH'] }), R('c', { courses: ['DINNER'] })];
  const d = draftWeek(50, ['LUNCH', 'DINNER'], 100, 105, recipes, [], new Map(), 0, { random });
  assert.equal(d.openNights, 4);
  assert.equal(new Set(d.picks.map((p) => p.recipe.id)).size, d.picks.length);
  assert.deepEqual(d.picks.map((p) => `${p.epochDay}${p.slot[0]}`), [...d.picks].sort((x, y) => x.epochDay - y.epochDay || (x.slot === 'LUNCH' ? -1 : 1)).map((p) => `${p.epochDay}${p.slot[0]}`));
});

test('swap, remove and saving only where still free', () => {
  const recipes = ['a', 'b', 'c'].map((id) => R(id, { courses: ['DINNER'] }));
  let d = draftMix(0, [100], recipes, [], new Map(), 0, { random });
  const first = d.picks[0].recipe.id;
  d = swapPick(d, pickKey(d.picks[0]));
  assert.notEqual(d.picks[0].recipe.id, first);
  assert.equal(removePick(d, pickKey(d.picks[0])).picks.length, 0);
  const picks = [{ epochDay: 100, slot: 'DINNER', recipe: recipes[0] }, { epochDay: 101, slot: 'DINNER', recipe: recipes[1] }];
  assert.deepEqual(whereFree(picks, [{ epochDay: 100, course: null, recipeId: null }]).map((p) => p.epochDay), [101]);
  assert.deepEqual(whereFree(picks, [{ epochDay: 105, course: 'DINNER', recipeId: 'b' }]).map((p) => p.epochDay), [100]);
});

test('Mixed reads main protein and cuisine', () => {
  assert.equal(mainProtein(R('x', { title: 'Soup', ingredients: [ing('chicken broth'), ing('lentils')] })), 'beans');
  assert.equal(cuisine(R('y', { tags: ['Tex-Mex'] })), 'mexican');
});

test('Plan my meals: a range longer than a week, still no recipe twice, only from today on', () => {
  const recipes = Array.from({ length: 20 }, (_, i) => R(`r${i}`, { courses: ['DINNER'] }));
  const d = draftWeek(50, ['DINNER'], 100, 102, recipes, [{ epochDay: 105, course: null, recipeId: 'r3', title: 'Meal r3' }], new Map(), 0, { random, to: 113 });
  assert.equal(d.openNights, 11);
  assert.equal(d.picks.length, 11);
  assert.ok(d.picks.every((p) => p.epochDay >= 102 && p.epochDay <= 113 && p.epochDay !== 105));
  assert.equal(new Set(d.picks.map((p) => p.recipe.id)).size, 11);
  assert.ok(!d.picks.some((p) => p.recipe.id === 'r3'));
});

test('a recipe cooked in the last 60 days counts as a favorite (the cook log, as the app\'s WeekFill)', () => {
  const DAY = 86400000;
  const now = 1000 * DAY;
  const recipes = [R('cooked', { courses: ['DINNER'] }), R('n1', { courses: ['DINNER'] }), R('n2', { courses: ['DINNER'] })];
  const fav = (lastCooked) => draftMix(100, [100], recipes, [], lastCooked, now, { random }).picks.map((p) => p.recipe.id);
  assert.deepEqual(fav(new Map([['cooked', now - 10 * DAY]])), ['cooked']);
  // Long ago is not "lately": it is still not new, but no favorite either, so All favorites finds none and new fills in.
  assert.notDeepEqual(fav(new Map([['cooked', now - 90 * DAY]])), ['cooked']);
});
