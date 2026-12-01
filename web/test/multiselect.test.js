import test from 'node:test';
import assert from 'node:assert/strict';
import { rangeIds, clickSelect, movePlan } from '../src/multiselect.js';

const order = ['a', 'b', 'c', 'd', 'e'];

test('rangeIds covers both ends in either direction', () => {
  assert.deepEqual(rangeIds(order, 'b', 'd'), ['b', 'c', 'd']);
  assert.deepEqual(rangeIds(order, 'd', 'b'), ['b', 'c', 'd']);
  assert.deepEqual(rangeIds(order, 'x', 'c'), ['c']);
});

test('a plain click is not a selecting click', () => {
  assert.equal(clickSelect(new Set(['a']), 'a', order, 'c', {}), null);
});

test('Ctrl-click toggles one and moves the anchor', () => {
  let r = clickSelect(new Set(['a']), 'a', order, 'c', { ctrl: true });
  assert.deepEqual([...r.ids].sort(), ['a', 'c']);
  assert.equal(r.anchor, 'c');
  r = clickSelect(r.ids, r.anchor, order, 'a', { ctrl: true });
  assert.deepEqual([...r.ids], ['c']);
});

test('Shift-click selects the run from the anchor; Ctrl+Shift adds it', () => {
  let r = clickSelect(new Set(['a', 'e']), 'b', order, 'd', { shift: true });
  assert.deepEqual([...r.ids], ['b', 'c', 'd']);
  assert.equal(r.anchor, 'b');
  r = clickSelect(new Set(['a']), 'c', order, 'e', { shift: true, ctrl: true });
  assert.deepEqual([...r.ids].sort(), ['a', 'c', 'd', 'e']);
  // No anchor yet (or it went away): just that one.
  r = clickSelect(new Set(), null, order, 'c', { shift: true });
  assert.deepEqual([...r.ids], ['c']);
});

test('movePlan skips items already there and remembers where the rest were', () => {
  const items = [{ id: '1', category: 'SPICES' }, { id: '2', category: 'BAKING' }, { id: '3' }];
  assert.deepEqual(movePlan(items, 'category', 'SPICES'), [{ id: '2', from: 'BAKING' }, { id: '3', from: null }]);
  assert.deepEqual(movePlan([{ id: '4', store: null }], 'store', ''), []);
});
