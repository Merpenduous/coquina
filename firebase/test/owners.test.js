// Designate owner (2026-12-02): the transferGroupOwner callable (functions/owners.js) for a Family, a Friend Group and a
// Cooking Class, and what the unchanged rules and callables let the old and new owner do afterwards.
// Needs the Firestore + Functions emulators (skips without them):
//   firebase emulators:exec --only firestore,functions,auth --project demo-coquina "npm test"
'use strict';

const { describe, it, before, after, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const { doc, getDoc, setDoc, updateDoc, writeBatch, deleteField, arrayRemove, Timestamp, setLogLevel } = require('firebase/firestore');

setLogLevel('silent');
const { PROJECT_ID, RULES, firestoreEmulator, callCallable, functionsReachable } = require('./helpers');

const skip = firestoreEmulator() ? false : 'Firestore/Functions emulators not running (use firebase emulators:exec)';
const DAY = 24 * 60 * 60 * 1000;

describe('designate owner: transferGroupOwner', { skip }, () => {
  let env;

  before(async () => {
    const [host, port] = firestoreEmulator().split(':');
    env = await initializeTestEnvironment({ projectId: PROJECT_ID, firestore: { rules: RULES, host, port: Number(port) } });
    assert.ok(await functionsReachable(), 'functions emulator should answer on 5001');
  });
  after(async () => { if (env) await env.cleanup(); });
  beforeEach(async () => { await env.clearFirestore(); });

  const db = (uid) => env.authenticatedContext(uid).firestore();
  const seed = (fn) => env.withSecurityRulesDisabled((ctx) => fn(ctx.firestore()));
  const read = async (path) => {
    let data = null;
    await seed(async (f) => { const s = await getDoc(doc(f, path)); data = s.exists() ? s.data() : null; });
    return data;
  };
  const transfer = (data, uid) => callCallable('transferGroupOwner', data, uid ? { uid } : null);
  const status = (r) => r.body.error?.status || null;
  const t0 = Timestamp.fromMillis(Date.now() - 10 * DAY);
  const member = (name, role) => ({ name, photoUrl: null, joinedAt: t0, ...(role ? { role } : {}) });

  /** families/f1: ann (owner, created it), bob, cat; dan is in nobody's family. bob's advanced features are off. */
  async function seedFamily(extra = {}) {
    await seed(async (f) => {
      await setDoc(doc(f, 'families/f1'), {
        name: 'Home', createdBy: 'ann', ownerUid: 'ann', createdAt: t0, entitled: true,
        members: { ann: member('Ann'), bob: member('Bob'), cat: member('Cat') }, memberUids: ['ann', 'bob', 'cat'],
        advancedOffUids: ['bob'], ...extra,
      });
      for (const u of ['ann', 'bob', 'cat']) await setDoc(doc(f, `familyMembers/${u}`), { familyId: 'f1', familyIds: ['f1'] });
    });
  }

  /** groups/g1 (a Cooking Class): ann owns it, bob is a member; invite code ABCD2345 is ann's. */
  async function seedClass() {
    await seed(async (f) => {
      await setDoc(doc(f, 'groups/g1'), {
        name: 'Tuesday class', ownerUid: 'ann', createdAt: t0,
        members: { ann: member('Ann', 'owner'), bob: member('Bob', 'member') }, memberUids: ['ann', 'bob'],
        inviteCode: 'ABCD2345', inviteExpiresAt: Timestamp.fromMillis(Date.now() + 10 * DAY),
      });
      await setDoc(doc(f, 'invites/ABCD2345'), { groupId: 'g1', createdBy: 'ann', expiresAt: Timestamp.fromMillis(Date.now() + 10 * DAY) });
    });
  }

  it('family: the owner hands it to a member; ownerUid, audit and advancedOffUids move; a retry is a no-op', async () => {
    await seedFamily();
    const r = await transfer({ groupId: 'f1', newOwnerUid: 'bob' }, 'ann');
    assert.equal(r.status, 200, JSON.stringify(r.body));
    assert.deepEqual(r.body.result, { groupId: 'f1', kind: 'family', ownerUid: 'bob', previousOwnerUid: 'ann', already: false });
    const f = await read('families/f1');
    assert.equal(f.ownerUid, 'bob');
    assert.equal(f.createdBy, 'ann'); // history stays
    assert.equal(f.lastOwnerTransfer.from, 'ann');
    assert.equal(f.lastOwnerTransfer.to, 'bob');
    assert.ok(f.lastOwnerTransfer.at.toMillis() > Date.now() - 60000);
    assert.deepEqual(f.advancedOffUids, []);
    assert.deepEqual(f.memberUids, ['ann', 'bob', 'cat']);
    assert.equal(f.entitled, true); // the pack is anyone's, not the owner's: untouched
    // the same call again (a retry): answered, nothing changes
    const again = await transfer({ groupId: 'f1', newOwnerUid: 'bob' }, 'ann');
    assert.equal(again.status, 200, JSON.stringify(again.body));
    assert.equal(again.body.result.already, true);
    assert.equal((await read('families/f1')).ownerUid, 'bob');
    // the kind can be named
    const back = await transfer({ groupId: 'f1', newOwnerUid: 'ann', kind: 'family' }, 'bob');
    assert.equal(back.body.result.ownerUid, 'ann');
    assert.equal((await read('families/f1')).lastOwnerTransfer.from, 'bob');
  });

  it('refusals: signed out, not the owner, not a member, target not a member, yourself, no such group, bad input', async () => {
    await seedFamily();
    assert.equal(status(await transfer({ groupId: 'f1', newOwnerUid: 'bob' }, null)), 'UNAUTHENTICATED');
    assert.equal(status(await transfer({ groupId: 'f1', newOwnerUid: 'cat' }, 'bob')), 'PERMISSION_DENIED');
    assert.equal(status(await transfer({ groupId: 'f1', newOwnerUid: 'bob' }, 'bob')), 'PERMISSION_DENIED');
    assert.equal(status(await transfer({ groupId: 'f1', newOwnerUid: 'ann' }, 'dan')), 'NOT_FOUND');
    assert.equal(status(await transfer({ groupId: 'f1', newOwnerUid: 'dan' }, 'ann')), 'NOT_FOUND');
    assert.equal(status(await transfer({ groupId: 'f1', newOwnerUid: 'ann' }, 'ann')), 'FAILED_PRECONDITION');
    assert.equal(status(await transfer({ groupId: 'nope', newOwnerUid: 'bob' }, 'ann')), 'NOT_FOUND');
    assert.equal(status(await transfer({ groupId: 'f1', newOwnerUid: 'bob', kind: 'class' }, 'ann')), 'NOT_FOUND');
    assert.equal(status(await transfer({ groupId: 'f/1', newOwnerUid: 'bob' }, 'ann')), 'INVALID_ARGUMENT');
    assert.equal(status(await transfer({ groupId: 'f1' }, 'ann')), 'INVALID_ARGUMENT');
    assert.equal(status(await transfer({ groupId: 'f1', newOwnerUid: 'bob', kind: 'other' }, 'ann')), 'INVALID_ARGUMENT');
    const f = await read('families/f1');
    assert.equal(f.ownerUid, 'ann');
    assert.equal(f.lastOwnerTransfer, undefined);
    // clients still can't write ownerUid themselves (rules unchanged)
    await assertFails(updateDoc(doc(db('ann'), 'families/f1'), { ownerUid: 'bob' }));
  });

  it('two handovers at once: one wins, the other is refused, and the family has one owner', async () => {
    await seedFamily();
    const [x, y] = await Promise.all([
      transfer({ groupId: 'f1', newOwnerUid: 'bob' }, 'ann'),
      transfer({ groupId: 'f1', newOwnerUid: 'cat' }, 'ann'),
    ]);
    const ok = [x, y].filter((r) => r.status === 200);
    assert.equal(ok.length, 1, JSON.stringify([x.body, y.body]));
    assert.equal(status([x, y].find((r) => r.status !== 200)), 'PERMISSION_DENIED');
    assert.equal((await read('families/f1')).ownerUid, ok[0].body.result.ownerUid);
  });

  it('after the handover the new owner approves recipes and the old owner cannot; the old owner\'s adds now wait', async () => {
    await seedFamily();
    const pie = await callCallable('addToFamilyBox', { recipes: [{ fields: { title: 'Pie' } }] }, { uid: 'cat' });
    assert.equal(pie.body.result.pending, 1, JSON.stringify(pie.body));
    assert.equal((await transfer({ groupId: 'f1', newOwnerUid: 'bob' }, 'ann')).status, 200);
    // the queue now belongs to bob
    const bobView = await callCallable('familyBoxPending', {}, { uid: 'bob' });
    assert.equal(bobView.body.result.owner, true);
    assert.deepEqual(bobView.body.result.pending.map((p) => p.title), ['Pie']);
    const annView = await callCallable('familyBoxPending', {}, { uid: 'ann' });
    assert.equal(annView.body.result.owner, false);
    assert.deepEqual(annView.body.result.pending, []);
    assert.equal(status(await callCallable('decideFamilyBoxPending', { all: true, approve: true }, { uid: 'ann' })), 'PERMISSION_DENIED');
    const dec = await callCallable('decideFamilyBoxPending', { all: true, approve: true }, { uid: 'bob' });
    assert.equal(dec.status, 200, JSON.stringify(dec.body));
    assert.equal(dec.body.result.approved, 1);
    // ann is a member now: her add waits for bob
    const tart = await callCallable('addToFamilyBox', { recipes: [{ fields: { title: 'Tart' } }] }, { uid: 'ann' });
    assert.equal(tart.body.result.pending, 1);
    // the other owner-only tools follow too: removing someone, the per-member switch, the family-wide switch
    assert.equal(status(await callCallable('leaveFamily', { uid: 'cat' }, { uid: 'ann' })), 'PERMISSION_DENIED');
    assert.equal(status(await callCallable('setMemberAdvanced', { uid: 'cat', on: false }, { uid: 'ann' })), 'PERMISSION_DENIED');
    assert.equal((await callCallable('setMemberAdvanced', { uid: 'ann', on: false }, { uid: 'bob' })).status, 200);
    await assertFails(updateDoc(doc(db('ann'), 'families/f1'), { advancedOff: true }));
    await assertSucceeds(updateDoc(doc(db('bob'), 'families/f1'), { advancedOff: true }));
    // the old owner can be removed now, and the new one can't be removed by anyone else
    assert.equal(status(await callCallable('leaveFamily', { uid: 'bob' }, { uid: 'ann' })), 'PERMISSION_DENIED');
    assert.equal((await callCallable('leaveFamily', { uid: 'ann' }, { uid: 'bob' })).status, 200);
    assert.deepEqual((await read('families/f1')).memberUids, ['bob', 'cat']);
  });

  it('friend group: the same handover; the new owner removes people', async () => {
    await seed(async (f) => {
      await setDoc(doc(f, 'families/fg'), {
        name: 'Friends', kind: 'friends', createdBy: 'ann', ownerUid: 'ann', createdAt: t0,
        members: { ann: member('Ann'), bob: member('Bob'), cat: member('Cat') }, memberUids: ['ann', 'bob', 'cat'],
      });
      for (const u of ['ann', 'bob', 'cat']) await setDoc(doc(f, `familyMembers/${u}`), { friendGroupIds: ['fg'] });
    });
    const r = await transfer({ groupId: 'fg', newOwnerUid: 'cat' }, 'ann');
    assert.equal(r.status, 200, JSON.stringify(r.body));
    assert.equal(r.body.result.kind, 'friends');
    const g = await read('families/fg');
    assert.equal(g.ownerUid, 'cat');
    assert.equal(g.advancedOffUids, undefined); // nothing added to a friend group
    assert.equal(status(await callCallable('leaveFamily', { familyId: 'fg', uid: 'bob' }, { uid: 'ann' })), 'PERMISSION_DENIED');
    assert.equal((await callCallable('leaveFamily', { familyId: 'fg', uid: 'bob' }, { uid: 'cat' })).status, 200);
  });

  it('cooking class: ownerUid and both roles move; the unchanged rules then let the new owner run it and the old one leave', async () => {
    await seedClass();
    assert.equal(status(await transfer({ groupId: 'g1', newOwnerUid: 'ann' }, 'bob')), 'PERMISSION_DENIED');
    const r = await transfer({ groupId: 'g1', newOwnerUid: 'bob' }, 'ann');
    assert.equal(r.status, 200, JSON.stringify(r.body));
    assert.equal(r.body.result.kind, 'class');
    const g = await read('groups/g1');
    assert.equal(g.ownerUid, 'bob');
    assert.equal(g.members.bob.role, 'owner');
    assert.equal(g.members.ann.role, 'member');
    assert.equal(g.members.ann.name, 'Ann');
    assert.equal(g.lastOwnerTransfer.from, 'ann');
    assert.equal(g.inviteCode, 'ABCD2345'); // the code keeps working
    // owner tools: bob renames and rotates the code; ann no longer can
    await assertFails(updateDoc(doc(db('ann'), 'groups/g1'), { name: 'Mine' }));
    await assertSucceeds(updateDoc(doc(db('bob'), 'groups/g1'), { name: 'Bob\'s class' }));
    const bob = db('bob');
    const b = writeBatch(bob);
    const exp = Timestamp.fromMillis(Date.now() + 10 * DAY);
    b.update(doc(bob, 'groups/g1'), { inviteCode: 'WXYZ2345', inviteExpiresAt: exp });
    b.delete(doc(bob, 'invites/ABCD2345'));
    b.set(doc(bob, 'invites/WXYZ2345'), { groupId: 'g1', createdBy: 'bob', expiresAt: exp });
    await assertSucceeds(b.commit());
    // the old owner leaves like any member (an owner could not)
    await assertSucceeds(updateDoc(doc(db('ann'), 'groups/g1'), { 'members.ann': deleteField(), memberUids: arrayRemove('ann') }));
    assert.deepEqual((await read('groups/g1')).memberUids, ['bob']);
    // a retry after ann left is still answered as done
    assert.equal((await transfer({ groupId: 'g1', newOwnerUid: 'bob', kind: 'class' }, 'ann')).body.result.already, true);
  });
});
