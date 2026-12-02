// Plan my meals' "Include Sounds good recipes" (Todd, 2026-12-02), as the app's (coquina-app packages/core
// test/plan/soundsGood.test.ts): the Sounds good list, and the planner with the option on and off.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { draftMix, draftWeek, mixLabel, swapPick, pickKey } from '../src/weekfill.js';
import {
  fromRate, fromWishes, mergeMarks, stillToTry, order, byPeople, marksToRecipes, rateSinceId, RATE_ALL, whoInBox, people, withoutBlocked,
  saidBy, parseSoundsGoodCopy, wishIdOf, ANYONE,
} from '../src/sounds_good.js';
import { emptyQuery, filterRecipes, filterCount, clearFilters } from '../src/filters.js';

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

test('the list: family wishes (planned ones too, round 4), most votes first, who said it; merge; the rotation; resolve', () => {
  const wishes = [
    { recipeId: 'r1', wishedBy: 'me', wishedAt: 10 * DAY, plannedFor: null },
    { recipeId: 'r2', wishedBy: 'sis', wishedAt: 11 * DAY, plannedFor: null },
    { recipeId: 'r2', wishedBy: 'me', wishedAt: 12 * DAY + 5, plannedFor: null },
    { recipeId: 'r3', wishedBy: 'me', wishedAt: 13 * DAY, plannedFor: 20 },
  ];
  assert.deepEqual(fromWishes(wishes), [{ recipeId: 'r2', since: 12, by: ['sis', 'me'] }, { recipeId: 'r3', since: 13, by: ['me'] }, { recipeId: 'r1', since: 10, by: ['me'] }]);
  assert.deepEqual(fromWishes(wishes, 'sis'), [{ recipeId: 'r2', since: 11, by: ['sis'] }]);
  assert.deepEqual(mergeMarks([{ recipeId: 'a', since: 5 }, { recipeId: 'b', since: 1 }], [{ recipeId: 'b', since: 9 }, { recipeId: 'c', since: 2 }]),
    [{ recipeId: 'a', since: 5 }, { recipeId: 'b', since: 9 }, { recipeId: 'c', since: 2 }]);
  const marks = ['plannedAfter', 'plannedBefore', 'cookedAfter', 'untouched'].map((recipeId) => ({ recipeId, since: 100 }));
  const plan = [{ epochDay: 100, recipeId: 'plannedAfter' }, { epochDay: 90, recipeId: 'plannedBefore' }, { epochDay: 95, recipeId: null }];
  // Nothing is dropped any more: the ones not planned or cooked since first, then the least recently used.
  assert.deepEqual(order(marks, plan, new Map([['cookedAfter', 101 * DAY]])).map((m) => m.recipeId), ['plannedBefore', 'untouched', 'plannedAfter', 'cookedAfter']);
  assert.deepEqual(stillToTry(marks, plan, new Map([['cookedAfter', 101 * DAY]])), order(marks, plan, new Map([['cookedAfter', 101 * DAY]])));
  const have = new Map([['a', R('a')], ['c', R('c')]]);
  assert.deepEqual(marksToRecipes([{ recipeId: 'c' }, { recipeId: 'b' }, { recipeId: 'a' }], (id) => have.get(id) || null).map((r) => r.id), ['c', 'a']);
});

// Round 4 (Todd, 2026-12-02): "Sounds good stays until the person changes it" and "sounds good filter by people in
// family or group", as the app's core (coquina-app packages/core/test/plan/soundsGood.test.ts).
test('no expiry: every Rate answer is read, a years-old thumbs up counts until a later answer changes it', () => {
  assert.equal(RATE_ALL < '1970-01-01', true);
  const docs = [['2019-03-04', { votes: { m_old: 'up', m_gone: 'up' } }], ['2026-12-01', { votes: { m_gone: 'down' } }]];
  assert.deepEqual(fromRate(docs).map((m) => m.recipeId), ['old']);
  assert.deepEqual(fromRate(docs, 'me'), [{ recipeId: 'old', since: Math.floor(Date.parse('2019-03-04T00:00:00Z') / DAY), by: ['me'] }]);
});

test('merge keeps everyone; the planner\'s people choice keeps only the people picked', () => {
  assert.deepEqual(mergeMarks([{ recipeId: 'a', since: 5, by: ['me'] }], [{ recipeId: 'a', since: 3, by: ['sis', 'me'] }]), [{ recipeId: 'a', since: 5, by: ['me', 'sis'] }]);
  const marks = [{ recipeId: 'a', since: 1, by: ['me'] }, { recipeId: 'b', since: 1, by: ['sis'] }, { recipeId: 'c', since: 1, by: ['dad', 'me'] }];
  assert.deepEqual(byPeople(marks, null).map((m) => m.recipeId), ['a', 'b', 'c']);
  assert.deepEqual(byPeople(marks, new Set(['me'])).map((m) => m.recipeId), ['a', 'c']);
  assert.deepEqual(byPeople(marks, new Set(['sis', 'dad'])).map((m) => m.recipeId), ['b', 'c']);
});

test('who said it, per box: your Rate answers on that box, the family or friend group wishes, a class\'s marks', () => {
  const days = [['2026-12-01', { votes: { m_a: 'up', m_b: 'down', f_fam_k1: 'up', f_pals_k9: 'up', g_cls_r1: 'up', g_other_r1: 'up' } }]];
  const wishes = [{ recipeId: 'a', wishedBy: 'sis' }, { recipeId: 'k1', wishedBy: 'dad', plannedFor: 3 }, { recipeId: 'k1', wishedBy: 'me' }];
  const as = (m) => Object.fromEntries([...m].map(([k, v]) => [k, [...v].sort()]));
  assert.deepEqual(as(whoInBox({ kind: 'own' }, { me: 'me', days, wishes })), { a: ['me', 'sis'], k1: ['dad', 'me'] });
  assert.deepEqual(as(whoInBox({ kind: 'family', familyId: 'fam' }, { me: 'me', days, wishes })), { a: ['sis'], k1: ['dad', 'me'] });
  assert.deepEqual(as(whoInBox({ kind: 'family', familyId: 'pals' }, { me: 'me', days })), { k9: ['me'] });
  const groupMarks = new Map([['r1', { ann: 5 }], ['r2', { me: 6, bob: 7 }]]);
  assert.deepEqual(as(whoInBox({ kind: 'group', groupId: 'cls' }, { me: 'me', days, wishes, groupMarks })), { r1: ['ann', 'me'], r2: ['bob', 'me'] });
  assert.deepEqual(as(whoInBox({ kind: 'own' }, { me: null, days })), {});
});

test('the people offered: Anyone and You first, then by name; blocked people left out', () => {
  const who = new Map([['a', new Set(['me', 'zed'])], ['b', new Set(['amy', 'blocked'])]]);
  const names = new Map([['zed', 'Zed'], ['amy', 'amy'], ['blocked', 'Mallory']]);
  assert.deepEqual(people(who, 'me', names, new Set(['blocked'])), [
    { uid: ANYONE, name: 'Anyone' }, { uid: 'me', name: 'You' }, { uid: 'amy', name: 'amy' }, { uid: 'zed', name: 'Zed' },
  ]);
  assert.deepEqual(people(new Map([['a', new Set(['me'])]]), 'me', names), [{ uid: 'me', name: 'You' }]);
  assert.deepEqual([...withoutBlocked(who, new Set(['blocked'])).entries()].map(([k, v]) => [k, [...v]]), [['a', ['me', 'zed']], ['b', ['amy']]]);
});

test('the Filters panel\'s Sounds good: a person, several (any of them), Anyone; counted, cleared by Clear all', () => {
  const rs = [R('a'), R('b'), R('c')];
  const who = new Map([['a', new Set(['me'])], ['b', new Set(['sis', 'dad'])]]);
  const q = (people) => ({ ...emptyQuery(), people: new Set(people) });
  assert.deepEqual(filterRecipes(rs, q(['me']), who).map((r) => r.id), ['a']);
  assert.deepEqual(filterRecipes(rs, q(['sis', 'dad']), who).map((r) => r.id), ['b']);
  assert.deepEqual(filterRecipes(rs, q(['me', 'dad']), who).map((r) => r.id), ['a', 'b']);
  assert.deepEqual(filterRecipes(rs, q([ANYONE]), who).map((r) => r.id), ['a', 'b']);
  assert.deepEqual(filterRecipes(rs, q(['me'])).map((r) => r.id), []);
  assert.deepEqual(filterRecipes(rs, emptyQuery(), who).map((r) => r.id), ['a', 'b', 'c']);
  assert.equal(filterCount(q(['me', 'sis'])), 2);
  assert.equal(clearFilters(q(['me'])).people.size, 0);
  assert.equal(saidBy(who, 'c', new Set([ANYONE])), false);
});

test('a class\'s vote copy carries who said Sounds good; a friend group\'s wish id is one per person per recipe', () => {
  const m = parseSoundsGoodCopy([
    ['meta', { built: true, v: 1, soundsGood: { x: { y: 1 } } }],
    ['b1', { votes: { r1: { ann: 4 } }, soundsGood: { r1: { ann: 100, bob: 'x' }, r2: { cat: 5 }, r3: null, r4: { dan: null } } }],
    ['b2', { soundsGood: { r9: { bob: 7 } } }],
  ]);
  assert.deepEqual(Object.fromEntries(m), { r1: { ann: 100 }, r2: { cat: 5 }, r9: { bob: 7 } });
  assert.equal(wishIdOf('u1', 'k/1'), 'sg-u1-k_1');
});
