// In-app invites, 2026-12-01: familyInviteTo + the familyInvitesTo rules, and inviteByEmail (groups and family).
// Needs the Firestore + Functions + Auth emulators (skips without them):
//   firebase emulators:exec --only firestore,functions,auth --project demo-coquina "npm test"
'use strict';

const { describe, it, before, after, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const { doc, getDoc, setDoc, updateDoc, deleteDoc, collection, getDocs, query, where, Timestamp, setLogLevel } = require('firebase/firestore');

setLogLevel('silent');
const { PROJECT_ID, RULES, firestoreEmulator, callCallable, functionsReachable, authEmulator, createAuthUser } = require('./helpers');

const skip = firestoreEmulator() ? false : 'Firestore/Functions emulators not running (use firebase emulators:exec)';
const DAY = 24 * 60 * 60 * 1000;

/** Marks an Auth emulator user's email verified (admin call, emulator "owner" credential). */
async function verifyEmail(uid) {
  const res = await fetch(`http://${authEmulator()}/identitytoolkit.googleapis.com/v1/projects/${PROJECT_ID}/accounts:update`, {
    method: 'POST', headers: { 'Content-Type': 'application/json', Authorization: 'Bearer owner' },
    body: JSON.stringify({ localId: uid, emailVerified: true }),
  });
  if (!res.ok) throw new Error(`verify failed ${res.status}`);
}

describe('in-app invites: familyInviteTo, inviteByEmail, familyInvitesTo rules', { skip }, () => {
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
  const member = (name) => ({ name, photoUrl: null, joinedAt: Timestamp.now() });

  /** Family f1: owner "ann" and "bob". Group g1 ("Supper Club"): "ann" and "cat", so ann shares a group with cat. */
  async function seedAll() {
    await seed(async (f) => {
      await setDoc(doc(f, 'families/f1'), {
        name: 'Clarks', createdBy: 'ann', ownerUid: 'ann', createdAt: Timestamp.now(),
        members: { ann: member('Ann'), bob: member('Bob') }, memberUids: ['ann', 'bob'], entitled: false,
      });
      await setDoc(doc(f, 'familyMembers/ann'), { familyId: 'f1', familyIds: ['f1'] });
      await setDoc(doc(f, 'familyMembers/bob'), { familyId: 'f1', familyIds: ['f1'] });
      await setDoc(doc(f, 'groups/g1'), {
        name: 'Supper Club', ownerUid: 'ann', inviteCode: 'ABCD2345', inviteExpiresAt: Timestamp.fromMillis(Date.now() + 10 * DAY),
        members: { ann: { name: 'Ann', role: 'owner' }, cat: { name: 'Cat', role: 'member' } }, memberUids: ['ann', 'cat'],
      });
      await setDoc(doc(f, 'invites/ABCD2345'), { groupId: 'g1', createdBy: 'ann', expiresAt: Timestamp.fromMillis(Date.now() + 10 * DAY) });
    });
  }

  it('the family owner invites someone they share a group with; only the invitee reads or deletes it; joining works', async () => {
    await seedAll();
    const r = await callCallable('familyInviteTo', { toUid: 'cat' }, { uid: 'ann', email: 'ann@example.com' });
    assert.deepEqual(r.body.result, { ok: true }, JSON.stringify(r.body));
    const inv = await read('familyInvitesTo/cat_f1');
    assert.equal(inv.familyName, 'Clarks');
    assert.equal(inv.fromUid, 'ann');
    assert.match(inv.code, /^[A-HJKMNP-Z2-9]{8}$/);
    await assertSucceeds(getDocs(query(collection(db('cat'), 'familyInvitesTo'), where('toUid', '==', 'cat'))));
    await assertFails(getDoc(doc(db('ann'), 'familyInvitesTo/cat_f1')));
    await assertFails(getDoc(doc(db('bob'), 'familyInvitesTo/cat_f1')));
    await assertFails(setDoc(doc(db('ann'), 'familyInvitesTo/zed_f1'), { toUid: 'zed', familyId: 'f1', code: 'ABCD2345' }));
    await assertFails(setDoc(doc(db('cat'), 'familyInvitesTo/cat_f2'), { toUid: 'cat', familyId: 'f2', code: 'ABCD2345' }));
    await assertFails(updateDoc(doc(db('cat'), 'familyInvitesTo/cat_f1'), { code: 'ZZZZ2345' }));
    const joined = await callCallable('joinFamily', { code: inv.code, keep: true }, { uid: 'cat' });
    assert.equal(joined.body.result?.alreadyMember, false, JSON.stringify(joined.body));
    await assertFails(deleteDoc(doc(db('ann'), 'familyInvitesTo/cat_f1')));
    await assertSucceeds(deleteDoc(doc(db('cat'), 'familyInvitesTo/cat_f1')));
  });

  it('familyInviteTo refuses a member who is not the owner, strangers, and people already in', async () => {
    await seedAll();
    const notOwner = await callCallable('familyInviteTo', { toUid: 'cat' }, { uid: 'bob' });
    assert.equal(notOwner.body.error?.status, 'PERMISSION_DENIED');
    const stranger = await callCallable('familyInviteTo', { toUid: 'zed' }, { uid: 'ann' });
    assert.equal(stranger.body.error?.status, 'PERMISSION_DENIED');
    const already = await callCallable('familyInviteTo', { toUid: 'bob' }, { uid: 'ann' });
    assert.equal(already.body.error?.status, 'ALREADY_EXISTS');
    assert.equal(await read('familyInvitesTo/cat_f1'), null);
  });

  it('inviteByEmail answers the same for a real account, an unknown email and an unverified one', { skip: authEmulator() ? false : 'Auth emulator not running' }, async () => {
    await seedAll();
    const tag = Date.now().toString(36);
    const real = await createAuthUser(`real-${tag}@example.com`);
    await verifyEmail(real.uid);
    const unverified = await createAuthUser(`unv-${tag}@example.com`);
    const ask = (email) => callCallable('inviteByEmail', { email, groupId: 'g1' }, { uid: 'ann', email: 'ann@example.com' });
    const answers = [await ask(`REAL-${tag}@example.com `), await ask(`nobody-${tag}@example.com`), await ask(`unv-${tag}@example.com`)];
    for (const a of answers) assert.deepEqual(a.body, { result: { ok: true } }, JSON.stringify(a.body));
    const inv = await read(`groupInvites/${real.uid}_g1`);
    assert.equal(inv.groupName, 'Supper Club');
    assert.equal(inv.code, 'ABCD2345');
    assert.equal(await read(`groupInvites/${unverified.uid}_g1`), null);
    // family: owner only; a member who isn't gets an error about THEM, never about the email
    const fam = await callCallable('inviteByEmail', { email: `real-${tag}@example.com`, family: true }, { uid: 'ann' });
    assert.deepEqual(fam.body, { result: { ok: true } }, JSON.stringify(fam.body));
    assert.equal((await read(`familyInvitesTo/${real.uid}_f1`)).familyName, 'Clarks');
    const bob = await callCallable('inviteByEmail', { email: `nobody-${tag}@example.com`, family: true }, { uid: 'bob' });
    assert.equal(bob.body.error?.status, 'PERMISSION_DENIED');
    // a stranger to the group can't use it, and the send count was kept
    const zed = await callCallable('inviteByEmail', { email: `real-${tag}@example.com`, groupId: 'g1' }, { uid: 'zed' });
    assert.equal(zed.body.error?.status, 'PERMISSION_DENIED');
    assert.equal((await read('inviteSends/ann')).n, 4);
    await assertFails(getDoc(doc(db('ann'), 'inviteSends/ann')));
  });

  it('inviteByEmail stops after the daily limit, whatever the emails are', async () => {
    await seedAll();
    const day = new Date().toISOString().slice(0, 10);
    await seed((f) => setDoc(doc(f, 'inviteSends/ann'), { day, n: 30 }));
    const r = await callCallable('inviteByEmail', { email: 'x@example.com', groupId: 'g1' }, { uid: 'ann' });
    assert.equal(r.body.error?.status, 'RESOURCE_EXHAUSTED');
    const bad = await callCallable('inviteByEmail', { email: 'not an email', groupId: 'g1' }, { uid: 'ann' });
    assert.equal(bad.body.error?.status, 'INVALID_ARGUMENT');
  });
});
