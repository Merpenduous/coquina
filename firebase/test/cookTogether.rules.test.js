// Firestore rules for Cook Together: groups/{g}/cookSessions/{s} and .../progress/{uid}. Needs the Firestore
// emulator (skips without it):
//   firebase emulators:exec --only firestore,functions,auth --project demo-coquina "npm test"
'use strict';

const { describe, it, before, after, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const {
  doc, getDoc, getDocs, setDoc, updateDoc, deleteDoc, collection, query, where, serverTimestamp, Timestamp, setLogLevel,
} = require('firebase/firestore');

setLogLevel('silent');
const { PROJECT_ID, RULES, firestoreEmulator } = require('./helpers');

const skip = firestoreEmulator() ? false : 'Firestore emulator not running (use firebase emulators:exec)';

const HOUR = 60 * 60 * 1000;
const G = 'g1';
const S = 'live';

describe('firestore.rules: Cook Together', { skip }, () => {
  let env;

  before(async () => {
    const [host, port] = firestoreEmulator().split(':');
    env = await initializeTestEnvironment({ projectId: PROJECT_ID, firestore: { rules: RULES, host, port: Number(port) } });
  });
  after(async () => { if (env) await env.cleanup(); });

  // ann = host (group owner), bob = cook (member), eve = not in the group.
  const as = (uid) => env.authenticatedContext(uid, { email: `${uid}@example.com`, email_verified: true }).firestore();
  const ann = () => as('ann');
  const bob = () => as('bob');
  const cat = () => as('cat');
  const eve = () => as('eve');
  const anon = () => env.unauthenticatedContext().firestore();
  const seed = (fn) => env.withSecurityRulesDisabled((ctx) => fn(ctx.firestore()));

  const sessionPath = (sid = S, gid = G) => `groups/${gid}/cookSessions/${sid}`;
  const progressPath = (uid, sid = S, gid = G) => `${sessionPath(sid, gid)}/progress/${uid}`;

  const recipe = (over = {}) => ({
    title: 'Tomato Soup',
    servings: 4,
    ingredients: ['2 lb tomatoes', '1 onion'],
    steps: ['Chop', 'Simmer', 'Blend'],
    ...over,
  });

  /** A valid new session from ann. */
  const newSession = (over = {}) => ({
    recipeId: 'r1',
    recipe: recipe(),
    hostUid: 'ann',
    hostName: 'Ann',
    startedAt: serverTimestamp(),
    endsAt: Timestamp.fromMillis(Date.now() + 6 * HOUR),
    status: 'open',
    ...over,
  });

  /** A stored session (server values), seeded with rules off. */
  const storedSession = (over = {}) => ({
    recipeId: 'r1',
    recipe: recipe(),
    hostUid: 'ann',
    hostName: 'Ann',
    startedAt: Timestamp.fromMillis(Date.now() - HOUR),
    endsAt: Timestamp.fromMillis(Date.now() + 5 * HOUR),
    status: 'open',
    ...over,
  });

  const progress = (over = {}) => ({
    name: 'Bob', step: 1, totalSteps: 3, done: false, updatedAt: serverTimestamp(), ...over,
  });

  beforeEach(async () => {
    await env.clearFirestore();
    await seed(async (db) => {
      await setDoc(doc(db, `groups/${G}`), {
        name: 'Family',
        ownerUid: 'ann',
        members: { ann: { name: 'Ann', role: 'owner' }, bob: { name: 'Bob', role: 'member' }, cat: { name: 'Cat', role: 'member' } },
        memberUids: ['ann', 'bob', 'cat'],
      });
      await setDoc(doc(db, sessionPath()), storedSession());
    });
  });

  // ---------------------------------------------------------------- sessions: create

  it('the host (group owner) starts a session with the exact schema', async () => {
    await assertSucceeds(setDoc(doc(ann(), sessionPath('new1')), newSession()));
    await assertSucceeds(setDoc(doc(ann(), sessionPath('new2')), newSession({ recipe: recipe({ servings: null, ingredients: [] }) })));
  });

  it('a second open session is allowed by the rules (one-at-a-time is an app rule)', async () => {
    await assertSucceeds(setDoc(doc(ann(), sessionPath('another')), newSession()));
  });

  it('a non-host member cannot start a session, even naming themselves or the owner as host', async () => {
    await assertFails(setDoc(doc(bob(), sessionPath('x')), newSession({ hostUid: 'bob', hostName: 'Bob' })));
    await assertFails(setDoc(doc(bob(), sessionPath('x')), newSession())); // spoofed hostUid = ann
  });

  it('a non-member and a signed-out caller cannot start a session', async () => {
    await assertFails(setDoc(doc(eve(), sessionPath('x')), newSession({ hostUid: 'eve' })));
    await assertFails(setDoc(doc(anon(), sessionPath('x')), newSession()));
  });

  it('host cannot start a session in a group that does not exist', async () => {
    await assertFails(setDoc(doc(ann(), sessionPath('x', 'nogroup')), newSession()));
  });

  it('create: hostUid must be the caller', async () => {
    await assertFails(setDoc(doc(ann(), sessionPath('x')), newSession({ hostUid: 'bob' })));
  });

  it('create: startedAt must be the server time', async () => {
    await assertFails(setDoc(doc(ann(), sessionPath('x')), newSession({ startedAt: Timestamp.fromMillis(Date.now()) })));
    await assertFails(setDoc(doc(ann(), sessionPath('x')), newSession({ startedAt: null })));
  });

  it('create: endsAt must be about 6 hours after the server time', async () => {
    await assertSucceeds(setDoc(doc(ann(), sessionPath('a')), newSession({ endsAt: Timestamp.fromMillis(Date.now() + 6 * HOUR - 5 * 60000) })));
    await assertFails(setDoc(doc(ann(), sessionPath('x')), newSession({ endsAt: Timestamp.fromMillis(Date.now() + 7 * HOUR) })));
    await assertFails(setDoc(doc(ann(), sessionPath('x')), newSession({ endsAt: Timestamp.fromMillis(Date.now() + 24 * HOUR) })));
    await assertFails(setDoc(doc(ann(), sessionPath('x')), newSession({ endsAt: Timestamp.fromMillis(Date.now() + HOUR) })));
    await assertFails(setDoc(doc(ann(), sessionPath('x')), newSession({ endsAt: Date.now() + 6 * HOUR })));
    await assertFails(setDoc(doc(ann(), sessionPath('x')), newSession({ endsAt: serverTimestamp() })));
  });

  it('create: status must be open', async () => {
    for (const status of ['ended', 'OPEN', '', null]) {
      await assertFails(setDoc(doc(ann(), sessionPath('x')), newSession({ status })));
    }
  });

  it('create: exact keys (no extra, none missing)', async () => {
    await assertFails(setDoc(doc(ann(), sessionPath('x')), newSession({ extra: 1 })));
    const missing = newSession();
    delete missing.hostName;
    await assertFails(setDoc(doc(ann(), sessionPath('x')), missing));
  });

  it('create: recipeId / hostName sizes', async () => {
    await assertFails(setDoc(doc(ann(), sessionPath('x')), newSession({ recipeId: '' })));
    await assertFails(setDoc(doc(ann(), sessionPath('x')), newSession({ recipeId: 'r'.repeat(101) })));
    await assertFails(setDoc(doc(ann(), sessionPath('x')), newSession({ hostName: 'a'.repeat(61) })));
    await assertFails(setDoc(doc(ann(), sessionPath('x')), newSession({ hostName: 5 })));
  });

  it('create: the recipe snapshot is shape- and size-checked', async () => {
    const bad = [
      recipe({ title: '' }),
      recipe({ title: 't'.repeat(201) }),
      recipe({ servings: 0 }),
      recipe({ servings: 1001 }),
      recipe({ servings: '4' }),
      recipe({ steps: [] }),
      recipe({ steps: Array.from({ length: 201 }, (_, i) => `s${i}`) }),
      recipe({ ingredients: Array.from({ length: 151 }, (_, i) => `i${i}`) }),
      recipe({ ingredients: 'flour' }),
      recipe({ photo: 'https://x' }),
      { title: 'No steps key', servings: 2, ingredients: [] },
      'not a map',
    ];
    for (const r of bad) {
      await assertFails(setDoc(doc(ann(), sessionPath('x')), newSession({ recipe: r })));
    }
    await assertSucceeds(setDoc(doc(ann(), sessionPath('max')), newSession({
      recipe: recipe({ steps: Array.from({ length: 200 }, (_, i) => `s${i}`), ingredients: Array.from({ length: 150 }, (_, i) => `i${i}`) }),
    })));
  });

  // ---------------------------------------------------------------- sessions: read

  it('members and the host read the session; a non-member cannot', async () => {
    await assertSucceeds(getDoc(doc(ann(), sessionPath())));
    await assertSucceeds(getDoc(doc(bob(), sessionPath())));
    await assertFails(getDoc(doc(eve(), sessionPath())));
    await assertFails(getDoc(doc(anon(), sessionPath())));
  });

  it('members can list open sessions (the Groups card query); a non-member cannot', async () => {
    const q = (db) => query(collection(db, `groups/${G}/cookSessions`), where('status', '==', 'open'));
    await assertSucceeds(getDocs(q(bob())));
    await assertFails(getDocs(q(eve())));
  });

  it('members can list sessions not yet past endsAt (the 0.2.5 Groups card query); expired ones are not returned', async () => {
    await seed(async (db) => {
      await setDoc(doc(db, sessionPath('old')), storedSession({
        startedAt: Timestamp.fromMillis(Date.now() - 30 * HOUR), endsAt: Timestamp.fromMillis(Date.now() - 24 * HOUR),
      }));
    });
    const q = (db) => query(collection(db, `groups/${G}/cookSessions`), where('endsAt', '>', Timestamp.now()));
    const snap = await assertSucceeds(getDocs(q(bob())));
    assert.deepEqual(snap.docs.map((d) => d.id), [S], 'the never-ended old session is not downloaded');
    await assertFails(getDocs(q(eve())));
  });

  // ---------------------------------------------------------------- sessions: end / update / delete

  it('the host ends the session: open -> ended only', async () => {
    await assertSucceeds(updateDoc(doc(ann(), sessionPath()), { status: 'ended' }));
    // ended stays ended
    await assertFails(updateDoc(doc(ann(), sessionPath()), { status: 'open' }));
  });

  it('a non-host cannot end the session', async () => {
    await assertFails(updateDoc(doc(bob(), sessionPath()), { status: 'ended' }));
    await assertFails(updateDoc(doc(eve(), sessionPath()), { status: 'ended' }));
  });

  it('the host cannot change any other field (no extending, no recipe swap)', async () => {
    await assertFails(updateDoc(doc(ann(), sessionPath()), { endsAt: Timestamp.fromMillis(Date.now() + 48 * HOUR) }));
    await assertFails(updateDoc(doc(ann(), sessionPath()), { status: 'ended', endsAt: Timestamp.fromMillis(Date.now() + 48 * HOUR) }));
    await assertFails(updateDoc(doc(ann(), sessionPath()), { recipe: recipe({ title: 'Other' }) }));
    await assertFails(updateDoc(doc(ann(), sessionPath()), { hostUid: 'bob' }));
    await assertFails(updateDoc(doc(ann(), sessionPath()), { status: 'paused' }));
  });

  it('only the host deletes the session', async () => {
    await assertFails(deleteDoc(doc(bob(), sessionPath())));
    await assertFails(deleteDoc(doc(eve(), sessionPath())));
    await assertSucceeds(deleteDoc(doc(ann(), sessionPath())));
  });

  it('the generic group catch-all no longer opens cookSessions to members', async () => {
    // A member could write anything under groups/{g}/<other>; cookSessions must not inherit that.
    await assertFails(setDoc(doc(bob(), sessionPath('x')), { anything: true }));
    await assertFails(setDoc(doc(bob(), `${sessionPath()}/other/doc`), { anything: true }));
    // SR-1 (2026-12-02): no other group collection is client-writable any more either.
    await assertFails(setDoc(doc(bob(), `groups/${G}/lists/l1`), { anything: true }));
  });

  // ---------------------------------------------------------------- progress: write

  it('a member cook writes their own progress (create and update)', async () => {
    await assertSucceeds(setDoc(doc(bob(), progressPath('bob')), progress({ step: 0 })));
    await assertSucceeds(setDoc(doc(bob(), progressPath('bob')), progress({ step: 2 })));
    await assertSucceeds(setDoc(doc(bob(), progressPath('bob')), progress({ step: 3, done: true })));
  });

  it('the host can cook along and write their own progress', async () => {
    await assertSucceeds(setDoc(doc(ann(), progressPath('ann')), progress({ name: 'Ann' })));
  });

  it('nobody writes someone else\'s progress (spoofed uid)', async () => {
    await assertFails(setDoc(doc(bob(), progressPath('cat')), progress({ name: 'Cat' })));
    await assertFails(setDoc(doc(ann(), progressPath('bob')), progress())); // not even the host
    await assertFails(setDoc(doc(anon(), progressPath('bob')), progress()));
  });

  it('a non-member cannot write progress', async () => {
    await assertFails(setDoc(doc(eve(), progressPath('eve')), progress({ name: 'Eve' })));
  });

  it('no progress into an ended session', async () => {
    await seed((db) => setDoc(doc(db, sessionPath()), storedSession({ status: 'ended' })));
    await assertFails(setDoc(doc(bob(), progressPath('bob')), progress()));
  });

  it('no progress after endsAt (expired session still marked open)', async () => {
    await seed((db) => setDoc(doc(db, sessionPath()), storedSession({
      startedAt: Timestamp.fromMillis(Date.now() - 7 * HOUR), endsAt: Timestamp.fromMillis(Date.now() - HOUR),
    })));
    await assertFails(setDoc(doc(bob(), progressPath('bob')), progress()));
  });

  it('no progress after startedAt + 6 h even if endsAt says later', async () => {
    await seed((db) => setDoc(doc(db, sessionPath()), storedSession({
      startedAt: Timestamp.fromMillis(Date.now() - 6 * HOUR - 60000), endsAt: Timestamp.fromMillis(Date.now() + 24 * HOUR),
    })));
    await assertFails(setDoc(doc(bob(), progressPath('bob')), progress()));
  });

  it('no progress into a session that does not exist', async () => {
    await assertFails(setDoc(doc(bob(), progressPath('bob', 'nosuch')), progress()));
  });

  it('progress: exact keys', async () => {
    await assertFails(setDoc(doc(bob(), progressPath('bob')), progress({ extra: 1 })));
    const missing = progress();
    delete missing.done;
    await assertFails(setDoc(doc(bob(), progressPath('bob')), missing));
  });

  it('progress: 0 <= step <= totalSteps <= 200, integers', async () => {
    await assertSucceeds(setDoc(doc(bob(), progressPath('bob')), progress({ step: 0, totalSteps: 0 })));
    await assertSucceeds(setDoc(doc(bob(), progressPath('bob')), progress({ step: 200, totalSteps: 200 })));
    await assertFails(setDoc(doc(bob(), progressPath('bob')), progress({ step: -1 })));
    await assertFails(setDoc(doc(bob(), progressPath('bob')), progress({ step: 4, totalSteps: 3 })));
    await assertFails(setDoc(doc(bob(), progressPath('bob')), progress({ step: 201, totalSteps: 201 })));
    await assertFails(setDoc(doc(bob(), progressPath('bob')), progress({ step: 1.5 })));
    await assertFails(setDoc(doc(bob(), progressPath('bob')), progress({ totalSteps: '3' })));
  });

  it('progress: done is a bool, name a string of at most 60', async () => {
    await assertFails(setDoc(doc(bob(), progressPath('bob')), progress({ done: 'yes' })));
    await assertFails(setDoc(doc(bob(), progressPath('bob')), progress({ name: 'b'.repeat(61) })));
    await assertFails(setDoc(doc(bob(), progressPath('bob')), progress({ name: null })));
    await assertSucceeds(setDoc(doc(bob(), progressPath('bob')), progress({ name: 'b'.repeat(60) })));
  });

  it('progress: updatedAt must be the server time', async () => {
    await assertFails(setDoc(doc(bob(), progressPath('bob')), progress({ updatedAt: Timestamp.fromMillis(Date.now()) })));
    await assertFails(setDoc(doc(bob(), progressPath('bob')), progress({ updatedAt: Date.now() })));
  });

  // ---------------------------------------------------------------- progress: read / delete

  it('only the host reads everyone\'s progress; a cook reads only their own', async () => {
    await seed(async (db) => {
      await setDoc(doc(db, progressPath('bob')), { name: 'Bob', step: 1, totalSteps: 3, done: false, updatedAt: Timestamp.now() });
      await setDoc(doc(db, progressPath('cat')), { name: 'Cat', step: 2, totalSteps: 3, done: false, updatedAt: Timestamp.now() });
    });
    const all = (db) => getDocs(collection(db, `${sessionPath()}/progress`));
    await assertSucceeds(all(ann()));
    await assertSucceeds(getDoc(doc(ann(), progressPath('cat'))));
    await assertSucceeds(getDoc(doc(bob(), progressPath('bob'))));
    await assertFails(getDoc(doc(bob(), progressPath('cat'))));
    await assertFails(all(bob()));
    await assertFails(getDoc(doc(eve(), progressPath('bob'))));
    await assertFails(getDoc(doc(anon(), progressPath('bob'))));
  });

  it('progress delete: the host only, never the cook', async () => {
    await seed((db) => setDoc(doc(db, progressPath('bob')), { name: 'Bob', step: 1, totalSteps: 3, done: false, updatedAt: Timestamp.now() }));
    await assertFails(deleteDoc(doc(bob(), progressPath('bob'))));
    await assertFails(deleteDoc(doc(cat(), progressPath('bob'))));
    await assertFails(deleteDoc(doc(eve(), progressPath('bob'))));
    await assertSucceeds(deleteDoc(doc(ann(), progressPath('bob'))));
  });
});
