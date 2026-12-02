// db review CP-3 / CP-4: the pure parts of groupVotes.js and familyStamps.js (the triggers run in the emulator suite).
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const V = require('../groupVotes');
const S = require('../familyStamps');

test('bucketOf: 16 stable buckets by the recipe id', () => {
  assert.match(V.bucketOf('abc'), /^b[0-9a-f]$/);
  assert.equal(V.bucketOf('abc'), V.bucketOf('abc'));
  const seen = new Set(Array.from({ length: 400 }, (_, k) => V.bucketOf(`recipe-${k}`)));
  assert.equal(seen.size, 16);
});

test('bucketsOf: every bucket written (an emptied one clears), each recipe in its own bucket, no empty recipes', () => {
  const by = new Map([['r1', new Map([['a', 4], ['b', 2]])], ['r2', new Map()]]);
  const out = V.bucketsOf(by);
  assert.equal(Object.keys(out).length, 16);
  assert.deepEqual(out[V.bucketOf('r1')].r1, { a: 4, b: 2 });
  assert.ok(Object.values(out).every((b) => !('r2' in b)));
  // a big class stays far below 1 MiB a doc: 1,000 recipes x 100 votes
  const big = new Map(Array.from({ length: 1000 }, (_, r) => [`recipe-${r}-xxxxxxxxxxxxxxxx`,
    new Map(Array.from({ length: 100 }, (_, u) => [`uid${String(u).padStart(25, '0')}`, 5]))]));
  const largest = Math.max(...Object.values(V.bucketsOf(big)).map((b) => Buffer.byteLength(JSON.stringify(b))));
  assert.ok(largest < 600 * 1024, `${largest}`);
});

test('starsOf: 1..5 whole stars only', () => {
  assert.equal(V.starsOf({ stars: 3 }), 3);
  for (const bad of [{ stars: 0 }, { stars: 6 }, { stars: 2.5 }, { stars: '4' }, null, {}]) assert.equal(V.starsOf(bad), null);
});

test('needsStamp: an unstamped or unchanged `_m` gets one; a writer\'s own stamp and the trigger\'s own write do not', () => {
  const ts = (n) => ({ n, isEqual: (o) => o && o.n === n });
  assert.equal(S.needsStamp(null, { title: 'x' }), true, 'an older app creating it');
  assert.equal(S.needsStamp({ _m: ts(1) }, { _m: ts(1), title: 'y' }), true, 'an older app editing a stamped doc');
  assert.equal(S.needsStamp({ _m: ts(1) }, { _m: ts(2) }), false, 'a writer that stamps (or the trigger itself)');
  assert.equal(S.needsStamp(null, { _m: ts(2) }), false);
  assert.equal(S.needsStamp({ title: 'x' }, { _m: ts(2), title: 'x' }), false, "the trigger's first stamp");
  assert.equal(S.needsStamp({ _m: ts(1) }, null), false, 'deleted');
});

// Sounds good on group recipes (Todd, 2026-12-02: "sounds good filter by people in family or group").
test('soundsGoodRequest: a group, a recipe and on/off', () => {
  assert.deepEqual(V.soundsGoodRequest({ groupId: 'g1', recipeId: 'r-1', on: true }), { groupId: 'g1', recipeId: 'r-1', on: true });
  assert.ok(V.soundsGoodRequest({ groupId: 'g/1', recipeId: 'r', on: true }).error);
  assert.ok(V.soundsGoodRequest({ groupId: 'g1', recipeId: '', on: true }).error);
  assert.ok(V.soundsGoodRequest({ groupId: 'g1', recipeId: 'r', on: 'yes' }).error);
  assert.ok(V.soundsGoodRequest(null).error);
});

test('staleSoundsGood: marks of people no longer in the group', () => {
  const bucket = { votes: {}, soundsGood: { r1: { a: 1, gone: 2 }, r2: { gone: 3 }, r3: null } };
  assert.deepEqual(V.staleSoundsGood(bucket, ['a', 'b']), [['r1', 'gone'], ['r2', 'gone']]);
  assert.deepEqual(V.staleSoundsGood(null, ['a']), []);
  assert.deepEqual(V.staleSoundsGood({ votes: {} }, ['a']), []);
});

test('soundsGoodPatch: sets or clears one mark (no cap), clears stale ones, leaves votes alone', () => {
  const FV = { delete: () => 'DEL', serverTimestamp: () => 'NOW' };
  assert.deepEqual(V.soundsGoodPatch('r1', 'a', 5, [['r2', 'gone']], FV), { soundsGood: { r1: { a: 5 }, r2: { gone: 'DEL' } }, at: 'NOW' });
  assert.deepEqual(V.soundsGoodPatch('r1', 'a', null, [], FV), { soundsGood: { r1: { a: 'DEL' } }, at: 'NOW' });
  assert.ok(!('votes' in V.soundsGoodPatch('r1', 'a', 5, [], FV)));
});
