// lib/tombstones.js: what a deleted document may keep, and when it may be purged (pure parts; the walk over Firestore
// is tested against the emulator in firebase/test/tombstones.test.js).
'use strict';

const { test } = require('node:test');
const assert = require('node:assert/strict');
const T = require('../lib/tombstones');

const DAY = 24 * 60 * 60 * 1000;

test('specs: every soft-delete collection has one; anything else is never touched', () => {
  assert.equal(T.specFor('users', 'recipes'), T.SPECS.recipes);
  assert.equal(T.specFor('users', 'cooks'), T.SPECS.cooks);
  assert.equal(T.specFor('families', 'pantry'), T.SPECS.pantry);
  assert.equal(T.specFor('families', 'mealWishes'), T.SPECS.mealWishes);
  assert.equal(T.specFor('groups', 'recipes'), T.SPECS.groupRecipes);
  assert.equal(T.specFor('users', 'entitlements'), null);
  assert.equal(T.specFor('families', 'recipes'), null, 'family recipe snapshots are never soft-deleted');
  assert.equal(T.specFor('families', 'familyBox'), null, 'the family box is hard-deleted by the server');
  assert.equal(T.specFor('groups', 'mealTrains'), null);
});

test('a tombstone with content: every content field cleared, stamped at the delete', () => {
  const data = {
    id: 'r1', title: 'Soup', notes: 'secret', ingredients: [{ raw: 'onion' }], photoRef: 'users/u/recipes/r1/a.jpg',
    isDeleted: true, _m: { seconds: 5, nanoseconds: 0 }, _ts: { title: 10, notes: 20, ingredients: 10, photoRef: 11, isDeleted: 30 },
  };
  const p = T.scrubPlan(data, T.SPECS.recipes);
  assert.equal(p.kind, 'scrub');
  assert.deepEqual(p.fields, { title: '', notes: null, ingredients: null });
  assert.equal(p.at, 30);
  const args = T.updateArgs(p);
  assert.equal(args.length, 12);
  assert.deepEqual(args.filter((_, i) => i % 2 === 1), ['', 30, null, 30, null, 30]);
  assert.equal(String(args[2]), '_ts.title');
});

test('required fields get an empty value; plan keeps its day and kind; group recipes keep ownerUid', () => {
  assert.deepEqual(T.scrubPlan({ key: 'milk', name: 'Milk', checked: true, sortOrder: 3, isDeleted: true, _ts: { isDeleted: 5 } }, T.SPECS.grocery).fields,
    { key: '', name: '', checked: null, sortOrder: null });
  assert.deepEqual(T.scrubPlan({ epochDay: 20000, kind: 'RECIPE', title: 'Tacos', recipeId: 'r', isDeleted: true, _ts: { isDeleted: 5 } }, T.SPECS.plan).fields,
    { title: '', recipeId: null });
  assert.deepEqual(T.scrubPlan({ ownerUid: 'u', ownerName: 'Ann', title: 'Pie', isDeleted: true, _ts: { isDeleted: 5 } }, T.SPECS.groupRecipes).fields,
    { ownerName: null, title: null });
});

test('clean, live and "really alive" tombstones are left alone', () => {
  assert.equal(T.scrubPlan({ title: '', notes: null, isDeleted: true, _ts: { title: 5, notes: 5, isDeleted: 5 } }, T.SPECS.recipes).kind, 'clean');
  assert.equal(T.scrubPlan({ isDeleted: true, _ts: { isDeleted: 5 } }, T.SPECS.recipes).kind, 'clean');
  assert.equal(T.scrubPlan({ title: 'Soup', isDeleted: false, _ts: { isDeleted: 5 } }, T.SPECS.recipes).kind, 'live');
  assert.equal(T.scrubPlan({ title: 'Soup', _ts: {} }, T.SPECS.recipes).kind, 'live');
  // an edit newer than the delete: the next merge on any device revives it, so its content is not ours to clear
  assert.equal(T.scrubPlan({ title: 'Soup', isDeleted: true, _ts: { title: 9, isDeleted: 5 } }, T.SPECS.recipes).kind, 'live');
  // even a cleared value stamped after the delete revives it in the apps' merge, so it is left alone too
  assert.equal(T.scrubPlan({ notes: null, isDeleted: true, _ts: { notes: 9, isDeleted: 5 } }, T.SPECS.recipes).kind, 'live');
  // an unstamped field counts as written at 0 (the merge's rule): content in it is cleared
  assert.deepEqual(T.scrubPlan({ notes: 'x', isDeleted: true, _ts: { isDeleted: 5 } }, T.SPECS.recipes).fields, { notes: null });
  // the old string form of the flag counts
  assert.equal(T.scrubPlan({ title: 'Soup', isDeleted: 'TRUE', _ts: { isDeleted: 5 } }, T.SPECS.recipes).kind, 'scrub');
});

test('purgeDue: only after PURGE_AFTER_DAYS by both the delete stamp and the server time', () => {
  const now = Date.UTC(2027, 5, 1);
  const old = now - (T.PURGE_AFTER_DAYS + 1) * DAY;
  const recent = now - (T.PURGE_AFTER_DAYS - 1) * DAY;
  const m = (ms) => ({ toMillis: () => ms });
  assert.equal(T.purgeDue({ isDeleted: true, _ts: { isDeleted: old }, _m: m(old) }, now), true);
  assert.equal(T.purgeDue({ isDeleted: true, _ts: { isDeleted: old } }, now), true, 'no _m (cooks, wishes, group recipes)');
  assert.equal(T.purgeDue({ isDeleted: true, _ts: { isDeleted: old }, _m: m(recent) }, now), false, 'a slow phone clock');
  assert.equal(T.purgeDue({ isDeleted: true, _ts: { isDeleted: recent }, _m: m(old) }, now), false);
  assert.equal(T.purgeDue({ isDeleted: false, _ts: { isDeleted: old } }, now), false);
  assert.equal(T.purgeDue({ isDeleted: true, _ts: {} }, now), false, 'no delete stamp: never');
  assert.ok(T.PURGE_AFTER_DAYS >= 180, 'well above the phones\' 90-day re-read and 30-day full read');
});

test('photoFolderOf: only a personal recipe, one path segment each', () => {
  assert.equal(T.photoFolderOf({ path: 'users/u1/recipes/r1' }), 'users/u1/recipes/r1/');
  assert.equal(T.photoFolderOf({ path: 'users/u1/pantry/p1' }), null);
  assert.equal(T.photoFolderOf({ path: 'groups/g/recipes/r1' }), null);
});

test('modifiedForScrub: the purge clock (_m) stays at the delete, and the family stamp trigger skips the write', () => {
  // the trigger (coquina #143 familyStamps.needsStamp) stamps a write whose _m is unchanged or missing
  const needsStamp = (before, after) => {
    const a = after._m;
    if (!a) return true;
    const b = before ? before._m : null;
    return !!(b && b.seconds === a.seconds && b.nanoseconds === a.nanoseconds);
  };
  const m = { seconds: 1700000000, nanoseconds: 999999500 };
  const next = T.modifiedForScrub({ _m: m }, 'families', 'mealWishes');
  assert.deepEqual(next, [1700000001, 500]);
  assert.equal(needsStamp({ _m: m }, { _m: { seconds: next[0], nanoseconds: next[1] } }), false);
  assert.deepEqual(T.modifiedForScrub({ _m: { _seconds: 5, _nanoseconds: 0 } }, 'users', 'recipes'), [5, 1000]);
  // a wish from before the trigger: _m = the delete's own stamp
  const w = T.modifiedForScrub({ isDeleted: true, _ts: { isDeleted: 1700000000123 } }, 'families', 'mealWishes');
  assert.deepEqual(w, [1700000000, 123000000]);
  assert.equal(needsStamp({}, { _m: { seconds: w[0], nanoseconds: w[1] } }), false);
  // no _m elsewhere: left alone
  assert.equal(T.modifiedForScrub({ isDeleted: true, _ts: { isDeleted: 5 } }, 'users', 'cooks'), null);
  assert.equal(T.modifiedForScrub({ isDeleted: true, _ts: { isDeleted: 5 } }, 'groups', 'recipes'), null);
  // and the purge still counts from the delete: one microsecond changes nothing
  const DAYS = T.PURGE_AFTER_DAYS * 24 * 60 * 60 * 1000;
  const del = 1700000000000;
  const scrubbed = { isDeleted: true, _ts: { isDeleted: del }, _m: { toMillis: () => del + 1 } };
  assert.equal(T.purgeDue(scrubbed, del + DAYS + 10), true);
});
