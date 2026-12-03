// Plan quick add (Todd, 2026-12-02): the same cases as the app's core test/plan/quickAdd.test.ts.
import test from 'node:test';
import assert from 'node:assert/strict';
import { QUICK_ADD_SLOTS, quickAddRows, quickAddSlot, quickAddLabel, nameEntryBase } from '../src/quick_add.js';

const box = [
  { id: 'a', title: 'Spaghetti Carbonara', from: 'mine' },
  { id: 'b', title: 'Baked spaghetti', from: 'mine' },
  { id: 'c', title: 'Grilled Cheese', from: 'mine' },
  { id: 'f1', title: 'Spaghetti Carbonara', from: 'family' },
  { id: 'f2', title: 'Crème brûlée', from: 'family' },
  { id: 'x', title: '   ', from: 'mine' },
];
const ids = (rows) => rows.map((r) => (r.kind === 'recipe' ? r.recipe.id : 'name'));

test('the first row is always Add "<typed text>"; recipes whose name has every word follow, starts-with first', () => {
  const rows = quickAddRows('  spaghetti ', box);
  assert.deepEqual(rows[0], { kind: 'name', title: 'spaghetti' });
  assert.deepEqual(ids(rows).slice(1), ['a', 'f1', 'b']);
  assert.deepEqual(ids(quickAddRows('cheese grilled', box)), ['name', 'c']);
  assert.deepEqual(ids(quickAddRows('creme', box)), ['name', 'f2']);
  assert.deepEqual(quickAddRows('tacos', box), [{ kind: 'name', title: 'tacos' }]);
});

test('nothing typed: every recipe A-Z, no name row; the list is capped', () => {
  assert.deepEqual(ids(quickAddRows('', box)), ['b', 'f2', 'c', 'a', 'f1']);
  assert.equal(quickAddRows('', box, 2).length, 2);
});

test('the meal: the one clicked, else Dinner; the name-only entry', () => {
  assert.equal(quickAddSlot(null), 'DINNER');
  assert.equal(quickAddSlot('BREAKFAST'), 'BREAKFAST');
  // Bug hunt 2026-12-03 (#24): Snack is a chip too, in Add to a day's order.
  assert.equal(quickAddSlot('SNACK'), 'SNACK');
  assert.deepEqual(QUICK_ADD_SLOTS, ['BREAKFAST', 'LUNCH', 'DINNER', 'SNACK']);
  assert.deepEqual(nameEntryBase(20000, '  grilled   cheese ', 'LUNCH'), { epochDay: 20000, kind: 'NOTE', title: 'grilled cheese', course: 'LUNCH' });
  assert.equal(quickAddLabel(' spaghetti ', 'Tuesday'), 'Add "spaghetti" to Tuesday');
});
