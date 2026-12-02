// Moving a recipe into a family or Friend Group box carries the mover's own part with it (lib/moveCarry.js).
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const C = require('../lib/moveCarry');
const R = require('../familyRecipes');

test('carryOf: the mover’s marks, notes and cook history from the fields they sent; nothing to carry is null', () => {
  const raw = { title: 'Soup', rating: 5, easeRating: 4, favorite: true, notes: 'less salt', cookedCount: 3, makeSecondsTotal: 3600, makeTimedCount: 2, tags: ['x'] };
  assert.deepEqual(C.carryOf(raw, 'own-1'), {
    rating: 5, easeRating: 4, favorite: true, notes: 'less salt', cookedCount: 3, makeSecondsTotal: 3600, makeTimedCount: 2, ownId: 'own-1',
  });
  assert.equal(C.carryOf({ title: 'Soup' }, null), null);
  assert.equal(C.carryOf({ title: 'Soup', rating: 0, notes: '  ' }), null);
  // only the id: Rate's answers still move
  assert.deepEqual(C.carryOf({ title: 'Soup' }, 'r1'), { rating: null, easeRating: null, favorite: false, notes: '', cookedCount: 0, makeSecondsTotal: 0, makeTimedCount: 0, ownId: 'r1' });
  // junk is dropped, never thrown
  const j = C.carryOf({ rating: 9, easeRating: '3', favorite: 'yes', notes: 7, cookedCount: -2, makeSecondsTotal: 60, makeTimedCount: 0 }, '../x');
  assert.equal(j, null);
  // these are exactly the fields cleanFields keeps out of the family copy
  const kept = R.cleanFields(raw);
  for (const k of ['rating', 'easeRating', 'favorite', 'notes', 'cookedCount', 'makeSecondsTotal', 'makeTimedCount']) assert.equal(kept[k], undefined, k);
});

test('mergedMarks: the moved recipe’s marks win, the existing ones fill gaps, notes join, cook history never doubles', () => {
  const c = C.carryOf({ rating: 4, favorite: false, notes: 'add lime', cookedCount: 2, makeSecondsTotal: 1200, makeTimedCount: 1 }, 'r1');
  const m = C.mergedMarks({ rating: 2, easeRating: 5, favorite: true, notes: 'kids love it', cookedCount: 5, at: 1 }, c, 99);
  assert.deepEqual(m, { rating: 4, easeRating: 5, favorite: true, notes: 'kids love it\n\nadd lime', at: 99, cookedCount: 5, makeSecondsTotal: 1200, makeTimedCount: 1 });
  // the same notes (moved, pulled back, moved again) are not repeated
  assert.equal(C.mergedMarks({ notes: 'kids love it\n\nadd lime' }, c, 1).notes, 'kids love it\n\nadd lime');
  assert.equal(C.joinNotes('', 'b'), 'b');
  assert.equal(C.joinNotes('a', ' '), 'a');
  assert.equal(C.joinNotes('a', 'a and more'), 'a and more');
  // no existing marks
  assert.deepEqual(C.mergedMarks(null, c, 5), { rating: 4, easeRating: null, favorite: false, notes: 'add lime', at: 5, cookedCount: 2, makeSecondsTotal: 1200, makeTimedCount: 1 });
  // the make-time pair with more timed cooks behind it
  const more = C.mergedMarks({ makeSecondsTotal: 9000, makeTimedCount: 6 }, c, 1);
  assert.deepEqual([more.makeSecondsTotal, more.makeTimedCount], [9000, 6]);
});

test('boxPartOf: stars, face and heart for the family, never notes; none = null', () => {
  assert.deepEqual(C.boxPartOf({ rating: 5, easeRating: null, favorite: true, notes: 'secret' }, 7), { rating: 5, easeRating: null, favorite: true, at: 7 });
  assert.equal(C.boxPartOf({ rating: null, easeRating: null, favorite: false, notes: 'secret' }), null);
});

test('hasMarks / cleanCarry: a stored carry reads back the same way; an id alone changes no marks', () => {
  assert.equal(C.hasMarks(null), false);
  assert.equal(C.hasMarks(C.carryOf({}, 'r1')), false);
  assert.equal(C.hasMarks({ notes: 'x' }), true);
  assert.equal(C.hasMarks({ cookedCount: 1 }), true);
  assert.deepEqual(C.cleanCarry({ rating: 5, ownId: 'r1', extra: 1 }), { rating: 5, easeRating: null, favorite: false, notes: '', cookedCount: 0, makeSecondsTotal: 0, makeTimedCount: 0, ownId: 'r1' });
});

test('writeCarry: sharedMarks merged, boxMarks only with something the family sees, nothing when only an id', () => {
  const sets = [];
  const tx = { set: (ref, d) => sets.push([ref, d]) };
  const refs = { marks: 'M', box: 'B' };
  C.writeCarry(tx, refs, { exists: true, data: () => ({ notes: 'old' }) }, { notes: 'new', rating: 3 }, 1);
  assert.deepEqual(sets, [['M', { rating: 3, easeRating: null, favorite: false, notes: 'old\n\nnew', at: 1 }], ['B', { rating: 3, easeRating: null, favorite: false, at: 1 }]]);
  sets.length = 0;
  C.writeCarry(tx, refs, null, { notes: 'only notes' }, 1);
  assert.deepEqual(sets.map(([r]) => r), ['M']);
  sets.length = 0;
  assert.equal(C.writeCarry(tx, refs, null, { ownId: 'r1' }, 1), null);
  assert.deepEqual(sets, []);
});

test('rekeyedVotes: Rate’s answer on m_<own id> moves to the box key; a later answer already there stays', () => {
  const days = [
    { id: '2026-12-01', votes: { m_r1: 'up', m_r2: 'down', f_f1_x: 'up' } },
    { id: '2026-12-02', votes: { m_r1: 'down', 'f_f1_aaa': 'up' } },
    { id: '2026-12-03', votes: { other: 'up' } },
  ];
  assert.deepEqual(C.rekeyedVotes(days, [['r1', 'f_f1_aaa']]), [
    { id: '2026-12-01', set: { f_f1_aaa: 'up' }, drop: ['m_r1'] },
    { id: '2026-12-02', set: {}, drop: ['m_r1'] },
  ]);
  assert.deepEqual(C.rekeyedVotes(days, [['zz', 'f_f1_b']]), []);
  assert.equal(C.markKey('f1', 'abc'), 'f_f1_abc');
});
