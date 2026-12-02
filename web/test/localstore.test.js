// "Saved in this browser" keeps the cloud's document format, so moving it up later is an ordinary pushFields.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { applyLocal, mergeViews, fieldsForUpload, backupOf, readBackup, countsOf } from '../src/localstore.js';

test('a new document gets every field stamped in _ts', () => {
  const d = applyLocal(null, { title: 'Toast', isDeleted: false }, 1000);
  assert.deepEqual(d, { title: 'Toast', isDeleted: false, _ts: { title: 1000, isDeleted: 1000 } });
});

test('an edit keeps the other fields and their stamps, and stamps only what changed', () => {
  const cloud = { title: 'Soup', servings: 4, _ts: { title: 5, servings: 5 }, _m: 'x', id: 'r1' };
  const d = applyLocal(cloud, { servings: 6, title: 'Soup' }, 2000);
  assert.equal(d.title, 'Soup');
  assert.equal(d.servings, 6);
  assert.deepEqual(d._ts, { title: 5, servings: 2000 });
  assert.equal('id' in d, false);
  assert.equal(applyLocal(d, { servings: 6 }, 3000), null);
});

test('the view lays local over cloud and hides local tombstones', () => {
  const cloud = new Map([['a', { id: 'a', title: 'A' }], ['b', { id: 'b', title: 'B' }]]);
  const view = mergeViews(cloud, { b: { title: 'B2' }, a: { title: 'A', isDeleted: true }, c: { title: 'C' } });
  assert.deepEqual([...view.keys()].sort(), ['b', 'c']);
  assert.equal(view.get('b').title, 'B2');
  assert.equal(view.get('c').id, 'c');
});

test('upload fields drop the bookkeeping', () => {
  assert.deepEqual(fieldsForUpload({ id: 'x', title: 'T', _ts: { title: 1 }, _m: 1, isDeleted: false }), { title: 'T', isDeleted: false });
});

test('a backup round-trips and junk is refused', () => {
  const all = { recipes: { r1: { title: 'T' }, r2: { title: 'gone', isDeleted: true } }, plan: {}, grocery: { g1: { name: 'lemons' } } };
  const b = JSON.stringify(backupOf('u1', all, 0));
  const back = readBackup(b);
  assert.deepEqual(back.recipes, all.recipes);
  assert.deepEqual(back.grocery, all.grocery);
  assert.deepEqual(countsOf(back), { recipes: 1, plan: 0, pantry: 0, grocery: 1 });
  assert.throws(() => readBackup('{"kind":"other"}'), /isn't a Coquina backup/);
  assert.throws(() => readBackup('not json'), /isn't a Coquina backup/);
  const bad = readBackup(JSON.stringify({ kind: 'coquina-browser-backup', version: 1, recipes: { '../x': { a: 1 }, ok: [1] } }));
  assert.deepEqual(bad.recipes, {});
});

// Todd (2026-12-01): every recipe carries Tidy up's flags (`tidy`, written by the phone app). The website has no Tidy
// up, but its edits must never drop them: an edit on the web leaves the recipe tidied ("don't have editing a recipe count
// as new again"), so the app doesn't re-run (and charge for) it.
test("a web edit leaves the phone app's tidy flags alone, in the cloud write and in this browser", async () => {
  const { stampedWrite } = await import('../src/model.js');
  const cloud = { title: 'Soup', tidy: { cleanup: 5, organize: 6 }, _ts: { title: 5, tidy: 6 } };
  const write = stampedWrite(cloud, { title: 'Better soup', updatedAt: 9 }, 1000);
  assert.equal('tidy' in write, false); // set with merge: the field stays as it is
  assert.equal('tidy' in write._ts, false);
  const local = applyLocal(cloud, { title: 'Better soup' }, 1000);
  assert.deepEqual(local.tidy, { cleanup: 5, organize: 6 });
  assert.deepEqual(fieldsForUpload(local).tidy, { cleanup: 5, organize: 6 });
});
