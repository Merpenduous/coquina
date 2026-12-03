// Shopping mode on the website (src/shopping_mode.js): the app's popup rules (coquina-app core grocery/shoppingMode.ts),
// the same cases as the app's core test: who and what pops up, stacking, the person's own adds (this browser, or
// another of their devices), Me vs the family's list, the auto-end.
// It is the core's own module now (bundled as build.mjs bundles it; test/core.js).
import assert from 'node:assert/strict';
import { coreTest as test, load } from './core.js';

const { AddPopup, AddWatch, firstName, itemsText, Shopping, SHOPPING_AWAY_MS, SHOPPING_MAX_MS, SHOPPING_SETTLE_MS, ShoppingWords } =
  (await load('shopping_mode.js')) ?? {};

const MIN = 60_000;
const line = (id, name, f = {}) => ({ id, name, checked: false, store: null, addedBy: null, ...f });
const shopping = { me: 'me', shared: true, shopping: true };

test('auto-end: 2 hours; 30 minutes out of sight; coming back in time keeps it on', () => {
  const s = Shopping.start(1000);
  assert.equal(Shopping.endsWhy(s, 1000 + SHOPPING_MAX_MS - 1), null);
  assert.equal(Shopping.endsWhy(s, 1000 + SHOPPING_MAX_MS), 'max');
  let a = Shopping.away(Shopping.start(0), 10 * MIN);
  assert.equal(Shopping.endsWhy(a, 10 * MIN + SHOPPING_AWAY_MS - 1), null);
  assert.equal(Shopping.endsWhy(a, 10 * MIN + SHOPPING_AWAY_MS), 'away');
  assert.equal(Shopping.away(a, 20 * MIN).awaySince, 10 * MIN);
  a = Shopping.back(a);
  assert.equal(Shopping.endsWhy(a, 60 * MIN), null);
  assert.equal(Shopping.msLeft(Shopping.away(Shopping.start(0), 10 * MIN), 15 * MIN), 25 * MIN);
  assert.equal(SHOPPING_MAX_MS, 2 * 60 * MIN);
  assert.equal(SHOPPING_AWAY_MS, 30 * MIN);
  assert.equal(Shopping.endedText('max'), ShoppingWords.endedMax);
});

test("another member's new line pops with its store; the first look, own lines, checked lines and Me don't", () => {
  const w = new AddWatch();
  assert.deepEqual(w.see([line('a', 'Milk', { addedBy: 'sarah' })], shopping), []);
  assert.deepEqual(w.see([line('a', 'Milk'), line('b', 'Eggs', { addedBy: 'sarah', store: 'Kroger' })], shopping), [{ id: 'b', name: 'Eggs', store: 'Kroger', by: 'sarah' }]);
  assert.deepEqual(w.see([line('c', 'Bread', { addedBy: 'me' })], shopping), [], 'another of my devices');
  assert.deepEqual(w.see([line('d', 'Jam')], { ...shopping, mine: new Set(['d']) }), [], 'this browser');
  assert.deepEqual(w.see([line('e', 'Done', { checked: true, addedBy: 'sarah' })], shopping), []);
  const me = new AddWatch();
  me.see([], { ...shopping, shared: false });
  assert.deepEqual(me.see([line('x', 'Milk', { addedBy: 'sarah' })], { ...shopping, shared: false }), []);
  assert.deepEqual(me.see([line('x', 'Milk', { addedBy: 'sarah' })], shopping), [], 'learned meanwhile');
});

test('no addedBy: "Someone added"; after the place changes, the list filling in is learned', () => {
  const w = new AddWatch();
  w.see([], shopping);
  const adds = w.see([line('x', 'Butter')], shopping);
  assert.equal(AddPopup.text(adds, () => 'Sarah'), 'Someone added Butter');
  w.reset(1000 + SHOPPING_SETTLE_MS);
  w.see([], shopping, 1000);
  assert.deepEqual(w.see([line('f', 'Eggs', { addedBy: 'sarah' })], shopping, 2000), []);
});

test('the popup: first names, stacking, the store when every line has it', () => {
  const names = { sarah: 'Sarah Jane', tom: 'Tom' };
  const nameOf = (u) => names[u] ?? null;
  const add = (id, name, by, store = null) => ({ id, name, by, store });
  assert.equal(AddPopup.text([add('1', 'eggs', 'sarah', 'Kroger')], nameOf), 'Sarah added eggs · Kroger');
  assert.deepEqual(AddPopup.parts([add('1', 'eggs', 'sarah', 'Kroger')], nameOf), { line: 'Sarah added eggs', store: 'Kroger' });
  let p = AddPopup.stack(null, [add('1', 'eggs', 'sarah')]);
  p = AddPopup.stack(p, [add('2', 'milk', 'sarah'), add('1', 'eggs', 'sarah'), add('3', 'bread', 'sarah'), add('4', 'jam', 'sarah')]);
  assert.equal(AddPopup.text(p, nameOf), 'Sarah added eggs, milk and 2 more');
  assert.equal(AddPopup.text([add('1', 'eggs', 'sarah', 'Kroger'), add('2', 'milk', 'sarah', 'Aldi')], nameOf), 'Sarah added eggs and milk');
  assert.equal(AddPopup.text([add('1', 'eggs', 'sarah'), add('2', 'milk', 'tom')], nameOf), 'Sarah and Tom added eggs and milk');
  assert.equal(AddPopup.text([add('1', 'eggs', 'sarah'), add('2', 'milk', null)], nameOf), 'Sarah added eggs and milk');
  assert.equal(firstName('  '), null);
  assert.equal(itemsText(['a', 'b', 'c']), 'a, b and 1 more');
});
