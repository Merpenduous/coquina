// The members list's "Recipes added" column (views/members.js, Todd 2026-12-02): everyone shows a number, 0 for
// someone who added none, and the column is left out while the counts are not known.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { memberCount, recipesAddedLabel } from '../src/views/members.js';
import { boxCountsByAdder, sharedCountsByOwner } from '../src/family_box.js';

test('memberCount: the count, 0 for someone absent or with no counts', () => {
  const counts = boxCountsByAdder([{ entries: [{ i: 'a', t: 'A', by: 'ann' }, { i: 'b', t: 'B', by: 'ann' }, { i: 'c', t: 'C', by: 'bob' }] }]);
  assert.equal(memberCount(counts, 'ann'), 2);
  assert.equal(memberCount(counts, 'bob'), 1);
  assert.equal(memberCount(counts, 'cat'), 0);
  assert.equal(memberCount(sharedCountsByOwner([{ ownerUid: 'dan' }]), 'dan'), 1);
  assert.equal(memberCount(null, 'ann'), 0);
});

test('recipesAddedLabel: what a screen reader says beside the number', () => {
  assert.deepEqual([0, 1, 12].map(recipesAddedLabel), ['0 recipes added', '1 recipe added', '12 recipes added']);
});
