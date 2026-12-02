// Firestore rules for feedback/{id}. Needs the Firestore emulator (skips without it):
//   firebase emulators:exec --only firestore,functions,auth --project demo-coquina "npm test"
'use strict';

const { describe, it, before, after, beforeEach } = require('node:test');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const {
  doc, getDoc, setDoc, updateDoc, deleteDoc, collection, getDocs, addDoc, serverTimestamp, Timestamp, setLogLevel,
  query, where,
} = require('firebase/firestore');

setLogLevel('silent');
const { PROJECT_ID, RULES, firestoreEmulator } = require('./helpers');

const skip = firestoreEmulator() ? false : 'Firestore emulator not running (use firebase emulators:exec)';

describe('firestore.rules: feedback', { skip }, () => {
  let env;

  before(async () => {
    const [host, port] = firestoreEmulator().split(':');
    env = await initializeTestEnvironment({ projectId: PROJECT_ID, firestore: { rules: RULES, host, port: Number(port) } });
  });
  after(async () => { if (env) await env.cleanup(); });
  beforeEach(async () => { await env.clearFirestore(); });

  const ALICE = { email: 'alice@example.com', email_verified: true };
  const alice = () => env.authenticatedContext('alice', ALICE).firestore();
  const anon = () => env.unauthenticatedContext().firestore();
  const seed = (fn) => env.withSecurityRulesDisabled((ctx) => fn(ctx.firestore()));

  /** A valid doc (signed in as alice unless overridden). */
  const valid = (over = {}) => ({
    type: 'bug',
    message: 'The timer stopped when I locked the phone.',
    screen: 'Recipes',
    appVersion: '0.2.3 (5)',
    device: 'Google Pixel 8',
    os: 'Android 15 (API 35)',
    uid: 'alice',
    email: 'alice@example.com',
    createdAt: serverTimestamp(),
    status: 'new',
    ...over,
  });
  const signedOut = (over = {}) => valid({ uid: null, email: null, ...over });
  const create = (db, data) => addDoc(collection(db, 'feedback'), data);

  it('valid signed-in create', async () => {
    await assertSucceeds(create(alice(), valid()));
    await assertSucceeds(create(alice(), valid({ email: null }))); // account without an email shared
    await assertSucceeds(create(alice(), valid({ type: 'idea', screen: '' })));
    await assertSucceeds(create(alice(), valid({ type: 'other' })));
  });

  it('valid signed-out create', async () => {
    await assertSucceeds(create(anon(), signedOut()));
    await assertSucceeds(setDoc(doc(anon(), 'feedback/fixed-id'), signedOut()));
  });

  it('type must be bug, idea or other', async () => {
    for (const type of ['Bug', 'IDEA', 'feature', '', 1, null]) {
      await assertFails(create(alice(), valid({ type })));
    }
  });

  it('message: string of 1..2000', async () => {
    await assertSucceeds(create(alice(), valid({ message: 'x' })));
    await assertSucceeds(create(alice(), valid({ message: 'a'.repeat(2000) })));
    await assertFails(create(alice(), valid({ message: '' })));
    await assertFails(create(alice(), valid({ message: '   ' }))); // whitespace only
    await assertFails(create(anon(), signedOut({ message: '\n\t \r\n' })));
    await assertSucceeds(create(alice(), valid({ message: '\n ok \n' })));
    await assertSucceeds(create(alice(), valid({ message: '\u{1F600}'.repeat(1000) }))); // size() counts UTF-16 units, like Kotlin length
    await assertFails(create(alice(), valid({ message: '\u{1F600}'.repeat(1001) })));
    await assertFails(create(alice(), valid({ message: 'a'.repeat(2001) }))); // oversize
    await assertFails(create(alice(), valid({ message: 42 })));
    await assertFails(create(alice(), valid({ message: null })));
  });

  it('screen / appVersion / device / os: strings with max sizes', async () => {
    await assertSucceeds(create(alice(), valid({ screen: 's'.repeat(100), appVersion: 'v'.repeat(40), device: 'd'.repeat(100), os: 'o'.repeat(40) })));
    await assertFails(create(alice(), valid({ screen: 's'.repeat(101) })));
    await assertFails(create(alice(), valid({ appVersion: 'v'.repeat(41) })));
    await assertFails(create(alice(), valid({ device: 'd'.repeat(101) })));
    await assertFails(create(alice(), valid({ os: 'o'.repeat(41) })));
    await assertFails(create(alice(), valid({ screen: null })));
    await assertFails(create(alice(), valid({ appVersion: 5 })));
    await assertFails(create(alice(), valid({ device: ['x'] })));
    await assertFails(create(alice(), valid({ os: { v: 15 } })));
  });

  it('appVersion naming the running update or website build (2026-12-02) fits the same field', async () => {
    // The app (core misc/updateLabel.ts diagnosticVersionText) and the website (web/src/feedback.js webVersionText).
    for (const appVersion of ['2.0.0 (1013) · update 12.02.26.9a', '2.0.0 (1013) · built in', '2.0.0 (1012) · update 12.02.26.1',
      '2.0.0 (10130) · update 12.31.26.23zz', 'web · build 202612021530', 'web']) {
      await assertSucceeds(create(alice(), valid({ appVersion })));
      await assertSucceeds(create(anon(), signedOut({ appVersion })));
    }
    // size() counts the middle dot as one character, as the app's 40-character check does.
    await assertSucceeds(create(alice(), valid({ appVersion: '·'.repeat(40) })));
    await assertFails(create(alice(), valid({ appVersion: '·'.repeat(41) })));
  });

  it('uid: must be the signer, or null when signed out (no spoofing)', async () => {
    await assertFails(create(alice(), valid({ uid: 'bob' }))); // spoof another uid
    await assertFails(create(alice(), valid({ uid: null }))); // signed in but claims anonymous
    await assertFails(create(anon(), signedOut({ uid: 'alice' }))); // signed out claims a uid
    await assertFails(create(anon(), signedOut({ uid: '' })));
  });

  it('email: null or the sign-in token email', async () => {
    await assertFails(create(alice(), valid({ email: 'bob@example.com' })));
    await assertFails(create(alice(), valid({ email: 'ALICE@example.com' })));
    await assertFails(create(anon(), signedOut({ email: 'alice@example.com' })));
    const noEmail = env.authenticatedContext('carol', {}).firestore();
    await assertSucceeds(create(noEmail, valid({ uid: 'carol', email: null })));
    await assertFails(create(noEmail, valid({ uid: 'carol', email: 'carol@example.com' })));
  });

  it('createdAt must be the server time', async () => {
    await assertFails(create(alice(), valid({ createdAt: Timestamp.fromMillis(Date.now()) })));
    await assertFails(create(alice(), valid({ createdAt: Date.now() })));
    await assertFails(create(alice(), valid({ createdAt: null })));
  });

  it('status must be "new"', async () => {
    for (const status of ['done', 'New', '', null]) {
      await assertFails(create(alice(), valid({ status })));
    }
  });

  it('exact key set: no extra key, no missing key', async () => {
    await assertFails(create(alice(), valid({ screenshot: 'data:image/png;base64,AAAA' }))); // extra key
    await assertFails(create(anon(), signedOut({ admin: true })));
    for (const k of ['type', 'message', 'screen', 'appVersion', 'device', 'os', 'uid', 'email', 'createdAt', 'status']) {
      const d = valid();
      delete d[k];
      await assertFails(create(alice(), d));
    }
  });

  // Todd's change (app 1.0.20): a signed-in person reads their OWN feedback (Settings > Feedback shows its status).
  it('the author reads their own: get, and a list that asks for uid == their uid', async () => {
    await seed(async (f) => {
      await setDoc(doc(f, 'feedback/mine'), { ...valid(), createdAt: Timestamp.now(), shippedIn: '1.0.20' });
      await setDoc(doc(f, 'feedback/mine2'), { ...valid({ type: 'idea' }), createdAt: Timestamp.now(), closedReason: 'Not planned' });
      await setDoc(doc(f, 'feedback/bobs'), { ...valid({ uid: 'bob', email: 'bob@example.com' }), createdAt: Timestamp.now() });
      await setDoc(doc(f, 'feedback/anon'), { ...signedOut(), createdAt: Timestamp.now() });
    });
    const snap = await assertSucceeds(getDoc(doc(alice(), 'feedback/mine')));
    if (snap.data().shippedIn !== '1.0.20') throw new Error('shippedIn not readable');
    const list = await assertSucceeds(getDocs(query(collection(alice(), 'feedback'), where('uid', '==', 'alice'))));
    if (list.size !== 2) throw new Error(`expected 2 of alice's, got ${list.size}`);
  });

  it("nobody reads someone else's, a signed-out one, or lists without the uid filter", async () => {
    await seed(async (f) => {
      await setDoc(doc(f, 'feedback/mine'), { ...valid(), createdAt: Timestamp.now() });
      await setDoc(doc(f, 'feedback/bobs'), { ...valid({ uid: 'bob', email: 'bob@example.com' }), createdAt: Timestamp.now() });
      await setDoc(doc(f, 'feedback/anon'), { ...signedOut(), createdAt: Timestamp.now() });
    });
    await assertFails(getDoc(doc(alice(), 'feedback/bobs')));
    await assertFails(getDoc(doc(alice(), 'feedback/anon')));
    await assertFails(getDoc(doc(alice(), 'feedback/missing')));
    await assertFails(getDocs(collection(alice(), 'feedback'))); // no filter
    await assertFails(getDocs(query(collection(alice(), 'feedback'), where('uid', '==', 'bob'))));
    await assertFails(getDocs(query(collection(alice(), 'feedback'), where('type', '==', 'bug'))));
    // Signed out: nothing, not even the null-uid ones.
    await assertFails(getDoc(doc(anon(), 'feedback/anon')));
    await assertFails(getDoc(doc(anon(), 'feedback/mine')));
    await assertFails(getDocs(query(collection(anon(), 'feedback'), where('uid', '==', null))));
    await assertFails(getDocs(collection(anon(), 'feedback')));
  });

  it('no client update or delete (signed in, signed out, even the author or Todd)', async () => {
    await seed((f) => setDoc(doc(f, 'feedback/f1'), { ...valid(), createdAt: Timestamp.now() }));
    for (const db of [alice(), anon(), env.authenticatedContext('todd', { email: 'todd@bluegrass.digital', email_verified: true }).firestore()]) {
      await assertFails(updateDoc(doc(db, 'feedback/f1'), { status: 'done' }));
      await assertFails(updateDoc(doc(db, 'feedback/f1'), { shippedIn: '1.0.20' }));
      await assertFails(setDoc(doc(db, 'feedback/f1'), valid()));
      await assertFails(deleteDoc(doc(db, 'feedback/f1')));
    }
    // Todd reads them with the Admin SDK, not from a client.
    const todd = env.authenticatedContext('todd', { email: 'todd@bluegrass.digital', email_verified: true }).firestore();
    await assertFails(getDoc(doc(todd, 'feedback/f1')));
    await assertFails(getDocs(collection(todd, 'feedback')));
  });
});
