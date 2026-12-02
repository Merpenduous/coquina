// Plan entries follow a recipe moved into a box (Todd, 2026-12-02), the website's twin of the app's
// core plan/planFollow.ts: which plans follow, and the writes.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { followCopies, followMoves, followTargets, planRepoints } from '../src/plan_follow.js';

const plan = (...es) => new Map(es.map((e) => [e.id, e]));

test('planRepoints: entries on a moved recipe name its new id; deleted, notes and other recipes are left', () => {
  const p = plan(
    { id: 'e1', recipeId: 'mine1', title: 'Soup' },
    { id: 'e2', recipeId: 'mine1', title: 'Soup', isDeleted: true },
    { id: 'e3', recipeId: 'other' },
    { id: 'e4', recipeId: null, kind: 'NOTE' },
    { id: 'e5', recipeId: 'mine2' },
  );
  assert.deepEqual(planRepoints(p, [['mine1', 'boxA'], ['mine2', 'boxB'], ['x', 'x'], ['', 'y']]),
    [{ id: 'e1', recipeId: 'boxA' }, { id: 'e5', recipeId: 'boxB' }]);
  assert.deepEqual(planRepoints([...p.values()], []), []);
  assert.deepEqual(planRepoints(null, [['a', 'b']]), []);
});

test("followTargets: own plan on screen -> it follows; the family's on screen -> own elsewhere, and the family's only for its own box", () => {
  assert.deepEqual(followTargets({ space: 'users/ann', uid: 'ann', boxFamilyId: 'f1' }), { onScreen: true, ownElsewhere: false, snapshotIn: null });
  assert.deepEqual(followTargets({ space: 'families/f1', uid: 'ann', boxFamilyId: 'f1' }), { onScreen: true, ownElsewhere: true, snapshotIn: 'f1' });
  // A Friend Group's box: the family's plan stays (the rest of the family can't open that box).
  assert.deepEqual(followTargets({ space: 'families/f1', uid: 'ann', boxFamilyId: 'g1' }), { onScreen: false, ownElsewhere: true, snapshotIn: null });
  // Copy all (no box): the own plan only.
  assert.deepEqual(followTargets({ space: 'families/f1', uid: 'ann' }), { onScreen: false, ownElsewhere: true, snapshotIn: null });
});

function io(over = {}) {
  const writes = [];
  const snaps = [];
  return {
    writes, snaps,
    space: 'users/ann', uid: 'ann', plan: new Map(), recipes: new Map([['mine1', { id: 'mine1', title: 'Soup' }]]),
    pushFields: async (owner, seg, id, f) => { writes.push([owner, seg, id, f]); },
    ownPlanIdsOn: async () => [],
    shareSnapshot: async (fid, r, id) => { snaps.push([fid, r.title, id]); },
    ...over,
  };
}

test('followMoves, own plan on screen: one field write per entry; no snapshot', async () => {
  const x = io({ plan: plan({ id: 'e1', recipeId: 'mine1' }, { id: 'e2', recipeId: 'mine1' }) });
  assert.equal(await followMoves([['mine1', 'boxA']], 'f1', x), 2);
  assert.deepEqual(x.writes, [['users/ann', 'plan', 'e1', { recipeId: 'boxA' }], ['users/ann', 'plan', 'e2', { recipeId: 'boxA' }]]);
  assert.deepEqual(x.snaps, []);
});

test("followMoves into the family's box with its plan on screen: the family's entries, the snapshot under the box id, and the own plan in the cloud", async () => {
  const x = io({
    space: 'families/f1',
    plan: plan({ id: 'f1e', recipeId: 'mine1' }),
    ownPlanIdsOn: async (uid, rid) => (uid === 'ann' && rid === 'mine1' ? ['own1'] : []),
  });
  assert.equal(await followMoves([['mine1', 'boxA']], 'f1', x), 2);
  assert.deepEqual(x.writes, [['families/f1', 'plan', 'f1e', { recipeId: 'boxA' }], ['users/ann', 'plan', 'own1', { recipeId: 'boxA' }]]);
  assert.deepEqual(x.snaps, [['f1', 'Soup', 'boxA']]);
});

test("followMoves into a Friend Group's box with the family's plan on screen: only the own plan follows", async () => {
  const x = io({ space: 'families/f1', plan: plan({ id: 'f1e', recipeId: 'mine1' }), ownPlanIdsOn: async () => ['own1'] });
  assert.equal(await followMoves([['mine1', 'gA']], 'g1', x), 1);
  assert.deepEqual(x.writes, [['users/ann', 'plan', 'own1', { recipeId: 'gA' }]]);
  assert.deepEqual(x.snaps, []);
});

test('followMoves: a failed write leaves that entry; nothing signed in, nothing written', async () => {
  let k = 0;
  const x = io({ plan: plan({ id: 'e1', recipeId: 'mine1' }, { id: 'e2', recipeId: 'mine1' }), pushFields: async () => { if (k++ === 0) throw new Error('offline'); } });
  assert.equal(await followMoves([['mine1', 'boxA']], 'f1', x), 1);
  assert.equal(await followMoves([['mine1', 'boxA']], 'f1', io({ uid: null, plan: plan({ id: 'e1', recipeId: 'mine1' }) })), 0);
});

test('followCopies (Copy all on leaving): the own plan names the copies, never the family plan on screen', async () => {
  const own = io({ plan: plan({ id: 'e1', recipeId: 'boxA' }) });
  assert.equal(await followCopies([['boxA', 'copy1']], own), 1);
  assert.deepEqual(own.writes, [['users/ann', 'plan', 'e1', { recipeId: 'copy1' }]]);
  const fam = io({ space: 'families/f1', plan: plan({ id: 'f1e', recipeId: 'boxA' }), ownPlanIdsOn: async () => ['own1'] });
  assert.equal(await followCopies([['boxA', 'copy1']], fam), 1);
  assert.deepEqual(fam.writes, [['users/ann', 'plan', 'own1', { recipeId: 'copy1' }]]);
});
