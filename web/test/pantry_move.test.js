// "Move my pantry to the family pantry" (Todd, 2026-12-02): the same cases as the app's core test
// (test/pantry/familyPantry.test.ts, "Move my pantry to the family pantry"), on the core at coquina-core.ref.
import assert from 'node:assert/strict';
import { coreTest, load } from './core.js';

const move = await load('pantry_move.js');
const core = await load('pantry_core.js');
const doc = (id, name, category, more = {}) => ({ id, name, category, level: 'FULL', fraction: 1, usesSinceRestock: 0, updatedAt: 1, ...more });

coreTest('everything moves; duplicates are combined as Tidy pantry combines them; nothing is lost', () => {
  const item = core.asPantryItem;
  const family = [item(doc('f-beans', 'Black beans', 'PANTRY', { count: 2 })), item(doc('f-pap', 'Paprika', 'SPICES', { level: 'LOW', fraction: 0.2, note: 'smoked' }))];
  const mine = [
    item(doc('m-beans', 'black bean', 'PANTRY', { count: 3 })),
    item(doc('m-pap', 'paprika', 'SPICES', { brand: 'McCormick' })),
    item(doc('m-cumin', 'Cumin', 'SPICES')),
    item(doc('m-cumin2', 'cumin', 'SPICES', { level: 'HALF', fraction: 0.6 })),
  ];
  let n = 0;
  const plan = move.planMoveAll(mine, family, () => `new-${++n}`);
  assert.equal(plan.moved.length, 4);
  assert.deepEqual(plan.combined.map((c) => c.before.id).sort(), ['f-beans', 'f-pap']);
  const beans = plan.combined.find((c) => c.before.id === 'f-beans').after;
  assert.equal(beans.count, 5);
  const pap = plan.combined.find((c) => c.before.id === 'f-pap').after;
  assert.equal(pap.id, 'f-pap');
  assert.equal(pap.brand, 'McCormick');
  assert.equal(pap.note, 'smoked');
  assert.equal(plan.placed.length, 1);
  assert.equal(plan.placed[0].id, 'new-1');
  assert.equal(plan.placed[0].containers?.length, 2);
  assert.equal(plan.placedFrom['new-1'], 'm-cumin');
});

coreTest('the confirm says how many, and how many are combined (the app\'s words)', () => {
  const W = move.PANTRY_MOVE_WORDS;
  assert.equal(W.moveAllConfirm(12, 0), 'All 12 items in your pantry go into the family pantry, where everyone in the family sees them. Nothing is lost, and your own pantry is left empty.');
  assert.match(W.moveAllConfirm(1, 1), /^The 1 item in your pantry goes/);
  assert.match(W.moveAllConfirm(5, 2), /2 the family pantry already has are combined with its own\./);
  assert.equal(W.movedAll(5), 'Moved 5 items to the family pantry.');
});
