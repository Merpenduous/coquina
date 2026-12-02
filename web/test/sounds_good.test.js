// Plan my meals' "Include Sounds good recipes" (Todd, 2026-12-02), as the app's (coquina-app packages/core
// test/plan/soundsGood.test.ts): the Sounds good list, and the planner with the option on and off.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { draftMix, draftWeek, mixLabel, swapPick, pickKey } from '../src/weekfill.js';
import { fromRate, fromWishes, mergeMarks, stillToTry, marksToRecipes, rateSinceId } from '../src/sounds_good.js';

const DAY = 86400000;
const R = (id, o = {}) => ({ id, title: `Meal ${id}`, ingredients: [], tags: [], courses: [], ...o });
const seeded = (s) => () => { s = (s * 16807) % 2147483647; return s / 2147483647; };
const ids = (d) => d.picks.map((p) => p.recipe.id);
const days = (n, from = 100) => Array.from({ length: n }, (_, i) => from + i);
const box = [
  ...['f0', 'f1', 'f2', 'f3', 'f4', 'f5'].map((id) => R(id, { courses: ['DINNER'], favorite: true })),
  ...['n0', 'n1', 'n2', 'n3', 'n4', 'n5'].map((id) => R(id, { courses: ['DINNER'] })),
];
const sg = ['s0', 's1', 's2', 's3'].map((id) => R(id, { courses: ['DINNER'] }));
const withSg = [...box, ...sg];

test('off (omitted or empty) is exactly the draft without the option', () => {
  for (const percent of [0, 50, 100]) {
    for (let s = 1; s < 10; s++) {
      const plain = draftMix(percent, days(7), withSg, [], new Map(), 0, { random: seeded(s) });
      const off = draftMix(percent, days(7), withSg, [], new Map(), 0, { random: seeded(s), soundsGood: [] });
      assert.deepEqual(off, plain);
      assert.equal(off.soundsGood, 0);
      const mixedPlain = draftMix(percent, days(7), withSg, [], new Map(), 0, { random: seeded(s), mixed: true });
      const mixedOff = draftMix(percent, days(7), withSg, [], new Map(), 0, { random: seeded(s), mixed: true, soundsGood: [] });
      assert.deepEqual(mixedOff, mixedPlain);
    }
  }
  // At All favorites, off, none of them is picked.
  assert.ok(!ids(draftMix(100, days(5), withSg, [], new Map(), 0, { random: seeded(3) })).some((id) => id.startsWith('s')));
});

test('on: every Sounds good recipe goes in, spread out, and the slider splits the rest', () => {
  for (let s = 1; s < 10; s++) {
    const d = draftMix(100, days(7), withSg, [], new Map(), 0, { random: seeded(s), soundsGood: sg.slice(0, 2) });
    assert.equal(d.picks.length, 7);
    assert.deepEqual(ids(d).filter((id) => id.startsWith('s')).sort(), ['s0', 's1']);
    assert.equal(d.soundsGood, 2);
    assert.ok(d.picks.filter((p) => !p.recipe.id.startsWith('s')).every((p) => p.recipe.favorite));
    assert.ok(!ids(d).slice(0, 2).every((id) => id.startsWith('s')));
    assert.equal(new Set(ids(d)).size, 7);
  }
  const half = draftMix(50, days(7), withSg, [], new Map(), 0, { random: seeded(5), soundsGood: sg.slice(0, 3) });
  assert.equal(half.picks.filter((p) => p.recipe.favorite).length, 2);
  assert.equal(half.picks.filter((p) => p.recipe.id.startsWith('n')).length, 2);
  assert.equal(mixLabel(half.openNights, 50, half.soundsGood), '3 Sounds good, 2 favorites, 2 new');
  assert.equal(mixLabel(2, 50, 2), 'All 2 Sounds good');
  assert.equal(mixLabel(7, 50, 0), '4 favorites, 3 new');
});

test('on: more than days fills every day in list order; the rest are first for Swap', () => {
  const d = draftMix(50, days(2), withSg, [], new Map(), 0, { random: seeded(2), soundsGood: sg });
  assert.deepEqual(ids(d), ['s0', 's1']);
  assert.deepEqual(d.spare.slice(0, 2).map((r) => r.id), ['s2', 's3']);
  assert.equal(swapPick(d, pickKey(d.picks[0])).picks[0].recipe.id, 's2');
});

test('on: it keeps to the meal, what is already planned, one per title, and never twice over several meals', () => {
  const cake = R('cake', { title: 'Chocolate Cake', courses: ['SNACKS'] });
  const wrap = R('wrap', { title: 'Turkey Wrap', courses: ['LUNCH'] });
  const planned = R('planned', { courses: ['DINNER'] });
  const twin = R('twin', { title: 'Meal f0', courses: ['DINNER'] });
  const entries = [{ epochDay: 100, recipeId: 'planned', title: 'Meal planned', course: 'DINNER' }, { epochDay: 101, recipeId: 'f0', title: 'Meal f0', course: 'DINNER' }];
  const d = draftMix(50, days(5, 102), [...box, cake, wrap, planned, twin], entries, new Map(), 0, { random: seeded(4), soundsGood: [cake, wrap, planned, twin] });
  for (const id of ['cake', 'wrap', 'planned', 'twin']) assert.ok(!ids(d).includes(id), id);
  assert.equal(d.soundsGood, 0);

  const soup = R('soup', { title: 'Soup', courses: ['LUNCH', 'DINNER'] });
  const lunches = ['l0', 'l1', 'l2'].map((id) => R(id, { courses: ['LUNCH'] }));
  const w = draftWeek(50, ['LUNCH', 'DINNER'], 100, 100, [...box, ...lunches, wrap, soup], [], new Map(), 0, { random: seeded(6), to: 102, soundsGood: [soup, wrap] });
  const lunchIds = w.picks.filter((p) => p.slot === 'LUNCH').map((p) => p.recipe.id);
  assert.ok(lunchIds.includes('wrap') && lunchIds.includes('soup'));
  assert.equal(w.picks.filter((p) => p.recipe.id === 'soup').length, 1);
  assert.equal(w.soundsGood, 2);
  assert.equal(new Set(ids(w)).size, w.picks.length);
});

test('on: a family snapshot that is not in your box can be planned', () => {
  const snap = { ...R('fam1', { title: 'Grandma Lasagna' }), snapshot: true };
  assert.ok(ids(draftMix(50, days(3), box, [], new Map(), 0, { random: seeded(7), soundsGood: [snap] })).includes('fam1'));
});

test("the list: Rate's thumbs up on your own recipes, latest answer wins, newest first", () => {
  const d = (iso) => Math.floor(Date.parse(`${iso}T00:00:00Z`) / DAY);
  const docs = [
    ['2026-12-01', { votes: { m_a: 'up', m_b: 'up', m_c: 'down', f_fam_x: 'up', g_grp_y: 'up' }, at: 1 }],
    ['2026-11-20', { votes: { m_d: 'up' } }],
    ['2026-12-02', { votes: { m_b: 'down', m_c: 'up' } }],
    ['junk', { votes: { m_z: 'up' } }],
  ];
  assert.deepEqual(fromRate(docs), [
    { recipeId: 'c', since: d('2026-12-02') },
    { recipeId: 'a', since: d('2026-12-01') },
    { recipeId: 'd', since: d('2026-11-20') },
  ]);
  assert.equal(rateSinceId(d('2026-12-02')), '2026-09-04');
});

test('the list: waiting family wishes, most votes first; merge; still to try; resolve', () => {
  const wishes = [
    { recipeId: 'r1', wishedBy: 'me', wishedAt: 10 * DAY, plannedFor: null },
    { recipeId: 'r2', wishedBy: 'sis', wishedAt: 11 * DAY, plannedFor: null },
    { recipeId: 'r2', wishedBy: 'me', wishedAt: 12 * DAY + 5, plannedFor: null },
    { recipeId: 'r3', wishedBy: 'me', wishedAt: 13 * DAY, plannedFor: 20 },
  ];
  assert.deepEqual(fromWishes(wishes), [{ recipeId: 'r2', since: 12 }, { recipeId: 'r1', since: 10 }]);
  assert.deepEqual(fromWishes(wishes, 'sis'), [{ recipeId: 'r2', since: 11 }]);
  assert.deepEqual(mergeMarks([{ recipeId: 'a', since: 5 }, { recipeId: 'b', since: 1 }], [{ recipeId: 'b', since: 9 }, { recipeId: 'c', since: 2 }]),
    [{ recipeId: 'a', since: 5 }, { recipeId: 'b', since: 9 }, { recipeId: 'c', since: 2 }]);
  const marks = ['plannedAfter', 'plannedBefore', 'cookedAfter', 'untouched'].map((recipeId) => ({ recipeId, since: 100 }));
  const plan = [{ epochDay: 100, recipeId: 'plannedAfter' }, { epochDay: 90, recipeId: 'plannedBefore' }, { epochDay: 95, recipeId: null }];
  assert.deepEqual(stillToTry(marks, plan, new Map([['cookedAfter', 101 * DAY]])).map((m) => m.recipeId), ['plannedBefore', 'untouched']);
  const have = new Map([['a', R('a')], ['c', R('c')]]);
  assert.deepEqual(marksToRecipes([{ recipeId: 'c' }, { recipeId: 'b' }, { recipeId: 'a' }], (id) => have.get(id) || null).map((r) => r.id), ['c', 'a']);
});
