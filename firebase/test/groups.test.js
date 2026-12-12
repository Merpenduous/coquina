// Groups: firestore.rules for groups/invites/shared recipes/ratings, and the joinGroup callable.
// Needs the Firestore + Functions emulators (skips without them):
//   firebase emulators:exec --only firestore,functions,auth --project demo-coquina "npm test"
'use strict';

const { describe, it, before, after, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const {
  doc, getDoc, setDoc, updateDoc, deleteDoc, writeBatch, collection, getDocs, query, where,
  deleteField, arrayRemove, arrayUnion, Timestamp, setLogLevel,
} = require('firebase/firestore');

setLogLevel('silent');
const { PROJECT_ID, RULES, firestoreEmulator, callCallable, functionsReachable } = require('./helpers');

const skip = firestoreEmulator() ? false : 'Firestore/Functions emulators not running (use firebase emulators:exec)';
const DAY = 24 * 60 * 60 * 1000;

describe('groups: rules and joinGroup', { skip }, () => {
  let env;

  before(async () => {
    const [host, port] = firestoreEmulator().split(':');
    env = await initializeTestEnvironment({ projectId: PROJECT_ID, firestore: { rules: RULES, host, port: Number(port) } });
  });
  after(async () => { if (env) await env.cleanup(); });
  // 2026-11-28: starting a Cooking Class needs a pack (or the allowlist): alice is on the allowlist, 'freebie' is not.
  beforeEach(async () => {
    await env.clearFirestore();
    await env.withSecurityRulesDisabled((ctx) =>
      setDoc(doc(ctx.firestore(), 'config/familyAllowlist'), { uids: ['alice', 'own', 'mem', 'mem2', 'eve'], emails: [] }));
  });

  it('create: without a pack a free account cannot start a Cooking Class', async () => {
    const me = db('freebie');
    const b = writeBatch(me);
    b.set(doc(me, 'groups/free'), {
      name: 'Free club', ownerUid: 'freebie', memberUids: ['freebie'],
      members: { freebie: { name: 'F', photoUrl: null, role: 'owner', joinedAt: Timestamp.now() } },
      inviteCode: 'FREE2345', inviteExpiresAt: Timestamp.fromMillis(Date.now() + DAY), createdAt: Timestamp.now(),
    });
    b.set(doc(me, 'invites/FREE2345'), { groupId: 'free', createdBy: 'freebie', expiresAt: Timestamp.fromMillis(Date.now() + DAY), createdAt: Timestamp.now() });
    await assertFails(b.commit());
  });

  const db = (uid) => env.authenticatedContext(uid).firestore();
  const anon = () => env.unauthenticatedContext().firestore();
  const seed = (fn) => env.withSecurityRulesDisabled((ctx) => fn(ctx.firestore()));
  const read = async (path) => {
    let data = null;
    await seed(async (f) => { const s = await getDoc(doc(f, path)); data = s.exists() ? s.data() : null; });
    return data;
  };

  const member = (name, role = 'member') => ({ name, photoUrl: null, role, joinedAt: Timestamp.now() });
  const G = 'groups/g1';

  /** g1: owner "own", members "mem" and "mem2"; invite code ABCD2345 (live). */
  async function seedGroup({ code = 'ABCD2345', expiresAt = Date.now() + 30 * DAY } = {}) {
    await seed(async (f) => {
      await setDoc(doc(f, G), {
        name: 'Supper Club', ownerUid: 'own',
        members: { own: member('Own', 'owner'), mem: member('Mem'), mem2: member('Mem2') },
        memberUids: ['own', 'mem', 'mem2'],
        inviteCode: code, inviteExpiresAt: Timestamp.fromMillis(expiresAt), createdAt: Timestamp.now(),
      });
      await setDoc(doc(f, `invites/${code}`), { groupId: 'g1', createdBy: 'own', expiresAt: Timestamp.fromMillis(expiresAt) });
      await setDoc(doc(f, `${G}/recipes/r1`), { title: 'Pie', ownerUid: 'mem', sharedAt: 1 });
      await setDoc(doc(f, `${G}/recipes/r1/ratings/mem`), { stars: 4, at: 1 });
    });
  }

  // ---------------------------------------------------------------- create
  it('create: you must be the owner and the only member, with a matching invite', async () => {
    const me = db('alice');
    const b = writeBatch(me);
    b.set(doc(me, 'groups/new'), {
      name: 'Family', ownerUid: 'alice', members: { alice: member('Alice', 'owner') }, memberUids: ['alice'],
      inviteCode: 'HJKM2345', inviteExpiresAt: Timestamp.fromMillis(Date.now() + 30 * DAY), createdAt: Timestamp.now(),
    });
    b.set(doc(me, 'invites/HJKM2345'), { groupId: 'new', createdBy: 'alice', expiresAt: Timestamp.fromMillis(Date.now() + 30 * DAY) });
    await assertSucceeds(b.commit());

    // someone else as member / owner, or no owner role
    await assertFails(setDoc(doc(me, 'groups/x1'), { name: 'X', ownerUid: 'alice',
      members: { alice: member('A', 'owner'), bob: member('B') }, memberUids: ['alice', 'bob'] }));
    await assertFails(setDoc(doc(me, 'groups/x2'), { name: 'X', ownerUid: 'bob', members: { bob: member('B', 'owner') }, memberUids: ['bob'] }));
    await assertFails(setDoc(doc(me, 'groups/x3'), { name: 'X', ownerUid: 'alice', members: { alice: member('A') }, memberUids: ['alice'] }));
    await assertFails(setDoc(doc(anon(), 'groups/x4'), { name: 'X', ownerUid: 'alice', members: { alice: member('A', 'owner') }, memberUids: ['alice'] }));
  });

  it('invites: never readable; only the owner makes one for their own group; at most 31 days', async () => {
    await seedGroup();
    await assertFails(getDoc(doc(db('mem'), 'invites/ABCD2345')));
    await assertFails(getDoc(doc(db('own'), 'invites/ABCD2345')));
    await assertFails(getDocs(collection(db('own'), 'invites')));
    // a member cannot mint a code
    const m = db('mem');
    const bad = writeBatch(m);
    bad.set(doc(m, 'invites/QRST6789'), { groupId: 'g1', createdBy: 'mem', expiresAt: Timestamp.fromMillis(Date.now() + DAY) });
    await assertFails(bad.commit());
    // owner rotates: new code on the group + new invite + delete old
    const o = db('own');
    const ok = writeBatch(o);
    ok.update(doc(o, G), { inviteCode: 'QRST6789', inviteExpiresAt: Timestamp.fromMillis(Date.now() + 30 * DAY) });
    ok.delete(doc(o, 'invites/ABCD2345'));
    ok.set(doc(o, 'invites/QRST6789'), { groupId: 'g1', createdBy: 'own', expiresAt: Timestamp.fromMillis(Date.now() + 30 * DAY) });
    await assertSucceeds(ok.commit());
    // too long, or a code that isn't the group's current one
    const long = writeBatch(o);
    long.update(doc(o, G), { inviteCode: 'WXYZ2345' });
    long.set(doc(o, 'invites/WXYZ2345'), { groupId: 'g1', createdBy: 'own', expiresAt: Timestamp.fromMillis(Date.now() + 90 * DAY) });
    await assertFails(long.commit());
    await assertFails(setDoc(doc(o, 'invites/WXYZ3456'), { groupId: 'g1', createdBy: 'own', expiresAt: Timestamp.fromMillis(Date.now() + DAY) }));
  });

  // ---------------------------------------------------------------- read
  it('non-members cannot read the group, its recipes or ratings; members can (incl. the array-contains query)', async () => {
    await seedGroup();
    await assertSucceeds(getDoc(doc(db('mem'), G)));
    await assertSucceeds(getDocs(query(collection(db('mem'), 'groups'), where('memberUids', 'array-contains', 'mem'))));
    await assertSucceeds(getDoc(doc(db('mem2'), `${G}/recipes/r1`)));
    await assertSucceeds(getDocs(collection(db('mem2'), `${G}/recipes/r1/ratings`)));

    await assertFails(getDoc(doc(db('outsider'), G)));
    await assertFails(getDocs(query(collection(db('outsider'), 'groups'), where('memberUids', 'array-contains', 'mem'))));
    await assertFails(getDocs(collection(db('outsider'), 'groups')));
    await assertFails(getDoc(doc(db('outsider'), `${G}/recipes/r1`)));
    await assertFails(getDocs(collection(db('outsider'), `${G}/recipes`)));
    await assertFails(getDoc(doc(db('outsider'), `${G}/recipes/r1/ratings/mem`)));
    await assertFails(getDoc(doc(anon(), G)));
  });

  // db review CP-3: the server's copy of every vote (functions/groupVotes.js), read with one listener.
  it('vote copy: members read it, nobody writes it; the trigger builds it, then follows each vote', async () => {
    await seedGroup(); // r1 with mem's 4 stars
    const waitFor = async (check, what) => {
      for (let i = 0; i < 120; i++) {
        const v = await check();
        if (v) return v;
        await new Promise((r) => setTimeout(r, 500));
      }
      throw new Error(`timed out waiting for ${what}`);
    };
    const votesOf = async (rid) => {
      const out = {};
      await seed(async (f) => {
        for (const d of (await getDocs(collection(f, `${G}/recipeVotes`))).docs) Object.assign(out, (d.data().votes || {})[rid] || {});
      });
      return out;
    };
    // the app's own vote write (ratings/{uid} {stars, at}) starts it; the first one builds the whole group
    await assertSucceeds(setDoc(doc(db('mem2'), `${G}/recipes/r1/ratings/mem2`), { stars: 2, at: Date.now() }));
    await waitFor(async () => (await read(`${G}/recipeVotes/meta`))?.built === true, 'the copy to be built');
    await waitFor(async () => { const v = await votesOf('r1'); return v.mem === 4 && v.mem2 === 2; }, 'both votes');
    // a changed vote and a removed one follow
    await assertSucceeds(setDoc(doc(db('mem2'), `${G}/recipes/r1/ratings/mem2`), { stars: 5, at: Date.now() }));
    await waitFor(async () => (await votesOf('r1')).mem2 === 5, 'the changed vote');
    await assertSucceeds(deleteDoc(doc(db('mem'), `${G}/recipes/r1/ratings/mem`)));
    await waitFor(async () => (await votesOf('r1')).mem === undefined, 'the removed vote');
    // rules: members read (one listener's query), outsiders don't, nobody writes
    await assertSucceeds(getDocs(collection(db('mem'), `${G}/recipeVotes`)));
    await assertFails(getDocs(collection(db('outsider'), `${G}/recipeVotes`)));
    await assertFails(setDoc(doc(db('mem'), `${G}/recipeVotes/b0`), { votes: { r1: { mem: 1 } } }));
    await assertFails(setDoc(doc(db('own'), `${G}/recipeVotes/meta`), { built: true }));
    await assertFails(deleteDoc(doc(db('own'), `${G}/recipeVotes/meta`)));
  });

  // Todd (2026-12-02): "sounds good filter by people in family or group". groupSoundsGood keeps a member's own thumbs up
  // in the vote copy (soundsGood.{recipeId}.{uid} = when), next to the votes, so members see who said it with the one
  // listener they already have. No rules change: the copy stays server-written.
  it('Sounds good: groupSoundsGood marks your own, builds the copy, survives a vote rebuild, members only', async (t) => {
    if (!(await functionsReachable())) return t.skip('Functions emulator not running');
    await seedGroup(); // r1 with mem's 4 stars, no copy yet
    await seed(async (f) => { await setDoc(doc(f, `${G}/recipes/r2`), { title: 'Soup', ownerUid: 'own', sharedAt: 2 }); });
    const sgOf = async (rid) => {
      const out = {};
      await seed(async (f) => {
        for (const d of (await getDocs(collection(f, `${G}/recipeVotes`))).docs) Object.assign(out, ((d.data().soundsGood || {})[rid]) || {});
      });
      return out;
    };
    const on = await callCallable('groupSoundsGood', { groupId: 'g1', recipeId: 'r1', on: true }, { uid: 'mem2' });
    assert.equal(on.status, 200, JSON.stringify(on.body));
    assert.deepEqual(on.body.result, { ok: true, on: true });
    // the copy was built on the way (readers switch to it), with the votes AND the mark
    assert.equal((await read(`${G}/recipeVotes/meta`))?.built, true);
    assert.equal(typeof (await sgOf('r1')).mem2, 'number');
    // no cap: many recipes, many people; planning has nothing to do with it (nothing here reads the plan)
    assert.equal((await callCallable('groupSoundsGood', { groupId: 'g1', recipeId: 'r2', on: true }, { uid: 'mem2' })).status, 200);
    assert.equal((await callCallable('groupSoundsGood', { groupId: 'g1', recipeId: 'r1', on: true }, { uid: 'own' })).status, 200);
    assert.deepEqual(Object.keys(await sgOf('r1')).sort(), ['mem2', 'own']);
    // a rebuild of the votes (meta gone: the trigger's first-vote path) keeps every Sounds good
    await seed(async (f) => { await deleteDoc(doc(f, `${G}/recipeVotes/meta`)); });
    await assertSucceeds(setDoc(doc(db('mem2'), `${G}/recipes/r1/ratings/mem2`), { stars: 3, at: Date.now() }));
    for (let i = 0; i < 120 && (await read(`${G}/recipeVotes/meta`))?.built !== true; i++) await new Promise((r) => setTimeout(r, 500));
    assert.deepEqual(Object.keys(await sgOf('r1')).sort(), ['mem2', 'own']);
    assert.equal(typeof (await sgOf('r2')).mem2, 'number');
    // taking it back
    assert.deepEqual((await callCallable('groupSoundsGood', { groupId: 'g1', recipeId: 'r1', on: false }, { uid: 'own' })).body.result, { ok: true, on: false });
    assert.deepEqual(Object.keys(await sgOf('r1')), ['mem2']);
    // outsiders, someone else's name, a recipe the group doesn't have, a bad request
    assert.equal((await callCallable('groupSoundsGood', { groupId: 'g1', recipeId: 'r1', on: true }, { uid: 'eve' })).body.error?.status, 'PERMISSION_DENIED');
    assert.equal((await callCallable('groupSoundsGood', { groupId: 'g1', recipeId: 'nope', on: true }, { uid: 'mem' })).body.error?.status, 'NOT_FOUND');
    assert.equal((await callCallable('groupSoundsGood', { groupId: 'g1', recipeId: 'r1' }, { uid: 'mem' })).body.error?.status, 'INVALID_ARGUMENT');
    assert.equal((await callCallable('groupSoundsGood', { groupId: 'g1', recipeId: 'r1', on: true }, null)).body.error?.status, 'UNAUTHENTICATED');
    // someone who left: their mark goes the next time that bucket is written
    await seed(async (f) => { await updateDoc(doc(f, G), { 'members.mem2': deleteField(), memberUids: ['own', 'mem'] }); });
    assert.equal((await callCallable('groupSoundsGood', { groupId: 'g1', recipeId: 'r1', on: true }, { uid: 'mem' })).status, 200);
    assert.deepEqual(Object.keys(await sgOf('r1')), ['mem']);
    // members read it (the copy's rule, unchanged), nobody writes it from a client
    await assertSucceeds(getDocs(collection(db('mem'), `${G}/recipeVotes`)));
    await assertFails(getDocs(collection(db('outsider'), `${G}/recipeVotes`)));
    await assertFails(setDoc(doc(db('mem'), `${G}/recipeVotes/b0`), { soundsGood: { r1: { mem: 1 } } }, { merge: true }));
  });

  // ---------------------------------------------------------------- membership changes
  it('nobody adds themselves from a client; owner renames and removes; members only leave', async () => {
    await seedGroup();
    // outsider tries to add themselves
    await assertFails(updateDoc(doc(db('eve'), G), { 'members.eve': member('Eve'), memberUids: ['own', 'mem', 'mem2', 'eve'] }));
    // a member tries to add a friend, rename, or remove someone else
    await assertFails(updateDoc(doc(db('mem'), G), { 'members.pal': member('Pal'), memberUids: ['own', 'mem', 'mem2', 'pal'] }));
    await assertFails(updateDoc(doc(db('mem'), G), { name: 'Mine now' }));
    await assertFails(updateDoc(doc(db('mem'), G), { 'members.mem2': deleteField(), memberUids: arrayRemove('mem2') }));
    // even the owner cannot add people directly
    await assertFails(updateDoc(doc(db('own'), G), { 'members.pal': member('Pal'), memberUids: ['own', 'mem', 'mem2', 'pal'] }));
    // owner renames, removes mem2
    await assertSucceeds(updateDoc(doc(db('own'), G), { name: 'Sunday Supper' }));
    await assertSucceeds(updateDoc(doc(db('own'), G), { 'members.mem2': deleteField(), memberUids: arrayRemove('mem2') }));
    // inconsistent members/memberUids is refused
    await assertFails(updateDoc(doc(db('own'), G), { memberUids: arrayRemove('mem') }));
    // owner can't hand the group away or drop their own entry
    await assertFails(updateDoc(doc(db('own'), G), { ownerUid: 'mem' }));
    await assertFails(updateDoc(doc(db('own'), G), { 'members.own': deleteField(), memberUids: arrayRemove('own') }));
    // a leaver can't write the list back with repeats (the owner could never manage or delete the group again)
    await assertFails(updateDoc(doc(db('mem'), G), { 'members.mem': deleteField(), memberUids: ['own', 'own', 'own'] }));
    // mem leaves (only themselves)
    await assertSucceeds(updateDoc(doc(db('mem'), G), { 'members.mem': deleteField(), memberUids: arrayRemove('mem') }));
    assert.deepEqual((await read(G)).memberUids, ['own']);
    assert.equal((await read(G)).name, 'Sunday Supper');
    // owner deletes only once alone
    await assertSucceeds(deleteDoc(doc(db('own'), G)));
  });

  it('owner removes a member: entry gone, uid barred, invite rotated, all in one batch (FirestoreGroupsRemote)', async () => {
    await seedGroup();
    const o = db('own');
    const b = writeBatch(o);
    b.update(doc(o, G), {
      'members.mem2': deleteField(), memberUids: arrayRemove('mem2'), removedUids: arrayUnion('mem2'),
      inviteCode: 'QRST6789', inviteExpiresAt: Timestamp.fromMillis(Date.now() + 30 * DAY),
    });
    b.delete(doc(o, 'invites/ABCD2345'));
    b.set(doc(o, 'invites/QRST6789'), { groupId: 'g1', createdBy: 'own', expiresAt: Timestamp.fromMillis(Date.now() + 30 * DAY) });
    await assertSucceeds(b.commit());
    const g = await read(G);
    assert.deepEqual(g.removedUids, ['mem2']);
    assert.equal(await read('invites/ABCD2345'), null);
    // removedUids is the owner's alone: a member can't bar someone, a leaver isn't barred
    await assertFails(updateDoc(doc(db('mem'), G), { removedUids: arrayUnion('own') }));
    await assertFails(updateDoc(doc(db('mem'), G), { 'members.mem': deleteField(), memberUids: arrayRemove('mem'), removedUids: arrayUnion('mem') }));
    await assertFails(updateDoc(doc(o, G), { removedUids: 'mem2' }));
  });

  it('invites: the CURRENT group owner may delete one the previous owner created', async () => {
    await seedGroup();
    // ownership passed to mem (deleteAccount does this with the Admin SDK)
    await seed((f) => updateDoc(doc(f, G), { ownerUid: 'mem', 'members.mem.role': 'owner', 'members.own': deleteField(), memberUids: arrayRemove('own') }));
    await assertFails(deleteDoc(doc(db('mem2'), 'invites/ABCD2345')));
    await assertSucceeds(deleteDoc(doc(db('mem'), 'invites/ABCD2345')));
    // the creator can still clean up their own (e.g. an orphan whose group is gone)
    await seed((f) => setDoc(doc(f, 'invites/WXYZ2345'), { groupId: 'gone', createdBy: 'own', expiresAt: Timestamp.now() }));
    await assertFails(deleteDoc(doc(db('mem'), 'invites/WXYZ2345')));
    await assertSucceeds(deleteDoc(doc(db('own'), 'invites/WXYZ2345')));
  });

  it('owner cannot delete while others are in the group', async () => {
    await seedGroup();
    await assertFails(deleteDoc(doc(db('own'), G)));
    await assertFails(deleteDoc(doc(db('mem'), G)));
  });

  // ---------------------------------------------------------------- shared recipes + ratings
  it('shared recipes: only the teacher (owner) adds; only the sharer edits; group owner may take one down', async () => {
    await seedGroup();
    // Teacher only (Todd, 2026-12-02): a member's new one is refused; the owner's goes in. classTeacherAdds.rules.test.js
    // replays the app's and the website's own writes.
    await assertFails(setDoc(doc(db('mem2'), `${G}/recipes/r2`), { title: 'Soup', ownerUid: 'mem2', sharedAt: 2, _ts: { title: 2 } }));
    await assertSucceeds(setDoc(doc(db('own'), `${G}/recipes/r2`), { title: 'Soup', ownerUid: 'own', sharedAt: 2, _ts: { title: 2 } }));
    await assertFails(setDoc(doc(db('own'), `${G}/recipes/r5`), { title: 'Forged', ownerUid: 'mem' }));
    await assertFails(setDoc(doc(db('mem2'), `${G}/recipes/r3`), { title: 'Forged', ownerUid: 'mem' }));
    await assertFails(setDoc(doc(db('outsider'), `${G}/recipes/r4`), { title: 'Spam', ownerUid: 'outsider' }));
    await assertFails(updateDoc(doc(db('mem2'), `${G}/recipes/r1`), { title: 'Not yours' }));
    await assertSucceeds(updateDoc(doc(db('mem'), `${G}/recipes/r1`), { title: 'Better pie' }));
    await assertFails(updateDoc(doc(db('own'), `${G}/recipes/r1`), { title: 'Owner edit' }));
    await assertSucceeds(updateDoc(doc(db('own'), `${G}/recipes/r1`), { isDeleted: true }));
  });

  it('ratings: a member writes only their own vote, 1..5', async () => {
    await seedGroup();
    const R = `${G}/recipes/r1/ratings`;
    await assertSucceeds(setDoc(doc(db('mem2'), `${R}/mem2`), { stars: 5, at: 2 }));
    await assertSucceeds(setDoc(doc(db('mem2'), `${R}/mem2`), { stars: 3, at: 3, _ts: { stars: 3, at: 3 } }));
    await assertFails(setDoc(doc(db('mem2'), `${R}/mem`), { stars: 1, at: 2 }));
    await assertFails(updateDoc(doc(db('mem2'), `${R}/mem`), { stars: 1 }));
    await assertFails(deleteDoc(doc(db('mem2'), `${R}/mem`)));
    await assertFails(setDoc(doc(db('mem2'), `${R}/mem2`), { stars: 6, at: 2 }));
    await assertFails(setDoc(doc(db('mem2'), `${R}/mem2`), { stars: 0, at: 2 }));
    await assertFails(setDoc(doc(db('mem2'), `${R}/mem2`), { stars: 4, at: 2, extra: 'x' }));
    await assertFails(setDoc(doc(db('outsider'), `${R}/outsider`), { stars: 5, at: 2 }));
    assert.equal((await read(`${R}/mem`)).stars, 4);
  });

  // ---------------------------------------------------------------- joinGroup
  describe('joinGroup callable', () => {
    before(async () => {
      assert.ok(await functionsReachable(), 'functions emulator should answer on 5001');
    });

    it('requires sign-in', async () => {
      await seedGroup();
      const r = await callCallable('joinGroup', { code: 'ABCD2345' }, null);
      assert.equal(r.body.error?.status, 'UNAUTHENTICATED');
    });

    it('joins with a valid code (any case, spaces), once', async () => {
      await seedGroup();
      const r = await callCallable('joinGroup', { code: ' abcd 2345 ' }, { uid: 'newbie', email: 'newbie@example.com' });
      assert.deepEqual(r.body.result, { groupId: 'g1', name: 'Supper Club', alreadyMember: false });
      const g = await read(G);
      assert.ok(g.memberUids.includes('newbie'));
      assert.equal(g.members.newbie.role, 'member');
      assert.equal(g.members.newbie.name, 'A Coquina cook', 'no name on the sign-in: never part of the email (lib/personName.js)');
      // the new member can now read the group box
      await assertSucceeds(getDoc(doc(db('newbie'), `${G}/recipes/r1`)));
      // again = already a member, no duplicate
      const again = await callCallable('joinGroup', { code: 'ABCD2345' }, { uid: 'newbie' });
      assert.equal(again.body.result.alreadyMember, true);
      assert.equal((await read(G)).memberUids.filter((u) => u === 'newbie').length, 1);
    });

    it('a joiner with a name on the sign-in shows as the first name only', async () => {
      await seedGroup();
      const r = await callCallable('joinGroup', { code: 'ABCD2345' }, { uid: 'nia', email: 'nia.fakename@example.com', name: 'Nia Fakename' });
      assert.equal(r.body.result?.alreadyMember, false);
      assert.equal((await read(G)).members.nia.name, 'Nia');
    });

    it('refuses an expired code', async () => {
      await seedGroup({ expiresAt: Date.now() - 1000 });
      const r = await callCallable('joinGroup', { code: 'ABCD2345' }, { uid: 'late' });
      assert.equal(r.body.error?.status, 'FAILED_PRECONDITION');
      assert.ok(!(await read(G)).memberUids.includes('late'));
    });

    it('refuses someone the owner removed, even with the new code; a leaver can rejoin', async () => {
      await seedGroup();
      await seed((f) => updateDoc(doc(f, G), { 'members.mem2': deleteField(), memberUids: arrayRemove('mem2'), removedUids: ['mem2'] }));
      const r = await callCallable('joinGroup', { code: 'ABCD2345' }, { uid: 'mem2' });
      assert.equal(r.body.error?.status, 'PERMISSION_DENIED');
      assert.ok(!(await read(G)).memberUids.includes('mem2'));
      // mem leaves on their own and comes back with the code
      await assertSucceeds(updateDoc(doc(db('mem'), G), { 'members.mem': deleteField(), memberUids: arrayRemove('mem') }));
      const back = await callCallable('joinGroup', { code: 'ABCD2345' }, { uid: 'mem' });
      assert.equal(back.body.result?.alreadyMember, false, JSON.stringify(back.body));
    });

    it('refuses garbage, unknown and replaced codes', async () => {
      await seedGroup();
      for (const code of ['', 'nope', 'ABCD234', 'ABCD23450', 'ABCD234O', '<script>', 42, null]) {
        const r = await callCallable('joinGroup', { code }, { uid: 'eve' });
        assert.equal(r.body.error?.status, 'INVALID_ARGUMENT', `code ${JSON.stringify(code)}`);
      }
      const unknown = await callCallable('joinGroup', { code: 'ZZZZ2345' }, { uid: 'eve' });
      assert.equal(unknown.body.error?.status, 'NOT_FOUND');
      // the group moved to a new code but the old invite doc lingers: still refused
      await seed((f) => updateDoc(doc(f, G), { inviteCode: 'QRST6789' }));
      const stale = await callCallable('joinGroup', { code: 'ABCD2345' }, { uid: 'eve' });
      assert.equal(stale.body.error?.status, 'NOT_FOUND');
      assert.ok(!(await read(G)).memberUids.includes('eve'));
    });
  });

  // App 1.0.43: in-app invites (feedback rn6tEHKwllnbVmHG5yrd).
  describe('inviteToGroup callable + groupInvites rules', () => {
    before(async () => {
      assert.ok(await functionsReachable(), 'functions emulator should answer on 5001');
    });

    /** "bob" shares family f1 with "mem"; "zed" shares nothing with anyone. */
    const seedFamily = () => seed((f) => setDoc(doc(f, 'families/f1'), { name: 'Fam', memberUids: ['mem', 'bob'] }));

    it('a member invites someone they share a family with; only the invitee reads or deletes it; joining works', async () => {
      await seedGroup();
      await seedFamily();
      const r = await callCallable('inviteToGroup', { groupId: 'g1', toUid: 'bob' }, { uid: 'mem', email: 'mem@example.com' });
      assert.deepEqual(r.body.result, { ok: true }, JSON.stringify(r.body));
      const inv = await read('groupInvites/bob_g1');
      assert.equal(inv.groupName, 'Supper Club');
      assert.equal(inv.fromUid, 'mem');
      assert.equal(inv.code, 'ABCD2345');
      // only bob reads it (the query too); nobody writes one from a client
      await assertSucceeds(getDocs(query(collection(db('bob'), 'groupInvites'), where('toUid', '==', 'bob'))));
      await assertFails(getDoc(doc(db('mem'), 'groupInvites/bob_g1')));
      await assertFails(getDoc(doc(db('zed'), 'groupInvites/bob_g1')));
      await assertFails(setDoc(doc(db('mem'), 'groupInvites/zed_g1'), { toUid: 'zed', groupId: 'g1', code: 'ABCD2345' }));
      await assertFails(updateDoc(doc(db('bob'), 'groupInvites/bob_g1'), { code: 'ZZZZ2345' }));
      // bob joins with the code and clears the invite
      const joined = await callCallable('joinGroup', { code: inv.code }, { uid: 'bob' });
      assert.equal(joined.body.result?.alreadyMember, false, JSON.stringify(joined.body));
      await assertFails(deleteDoc(doc(db('mem'), 'groupInvites/bob_g1')));
      await assertSucceeds(deleteDoc(doc(db('bob'), 'groupInvites/bob_g1')));
    });

    it('refuses strangers, non-members, people already in, and a group without a working code', async () => {
      await seedGroup();
      await seedFamily();
      const stranger = await callCallable('inviteToGroup', { groupId: 'g1', toUid: 'zed' }, { uid: 'mem' });
      assert.equal(stranger.body.error?.status, 'PERMISSION_DENIED');
      const outsider = await callCallable('inviteToGroup', { groupId: 'g1', toUid: 'mem' }, { uid: 'bob' });
      assert.equal(outsider.body.error?.status, 'PERMISSION_DENIED');
      const already = await callCallable('inviteToGroup', { groupId: 'g1', toUid: 'mem2' }, { uid: 'mem' });
      assert.equal(already.body.error?.status, 'ALREADY_EXISTS');
      const nobody = await callCallable('inviteToGroup', { groupId: 'g1', toUid: 'bob' }, null);
      assert.equal(nobody.body.error?.status, 'UNAUTHENTICATED');
      await seed((f) => updateDoc(doc(f, G), { inviteCode: 'QRST6789' }));
      const noCode = await callCallable('inviteToGroup', { groupId: 'g1', toUid: 'bob' }, { uid: 'mem' });
      assert.equal(noCode.body.error?.status, 'FAILED_PRECONDITION');
      assert.equal(await read('groupInvites/bob_g1'), null);
    });
  });
});
