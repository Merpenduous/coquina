// reports/* and users/{uid}/blocked/* rules (app 1.0.13, store readiness) against the Firestore emulator.
//   firebase emulators:exec --only firestore --project demo-coquina "npm test"
'use strict';

const { describe, it, before, after } = require('node:test');
const { initializeTestEnvironment, assertFails, assertSucceeds } = require('@firebase/rules-unit-testing');
const { doc, setDoc, getDoc, updateDoc, deleteDoc, addDoc, collection, serverTimestamp, setLogLevel } =
  require('firebase/firestore');

setLogLevel('silent');
const { PROJECT_ID, RULES, firestoreEmulator } = require('./helpers');

const skip = firestoreEmulator() ? false : 'Firestore emulator not running (use firebase emulators:exec)';

const report = (uid, extra = {}) => ({
  reporterUid: uid, targetType: 'idea', targetPath: 'ideas/abc', targetOwnerUid: 'someone', reason: 'spam',
  note: '', excerpt: 'Buy now', kind: '', createdAt: serverTimestamp(), status: 'new', ...extra,
});

describe('reports + blocks rules', { skip }, () => {
  let env;
  before(async () => {
    const [host, port] = firestoreEmulator().split(':');
    env = await initializeTestEnvironment({ projectId: PROJECT_ID, firestore: { rules: RULES, host, port: Number(port) } });
  });
  after(async () => { if (env) await env.cleanup(); });

  const as = (uid, token) => env.authenticatedContext(uid, token).firestore();

  it('a signed-in person files a report in the exact shape; nobody else can write it for them', async () => {
    const f = as('alice');
    await assertSucceeds(addDoc(collection(f, 'reports'), report('alice')));
    await assertSucceeds(addDoc(collection(f, 'reports'), report('alice', {
      targetType: 'aiAnswer', targetPath: 'ai/simplify', targetOwnerUid: null, reason: 'wrong', kind: 'simplify',
      excerpt: 'x'.repeat(2000), note: 'n'.repeat(500),
    })));
    await assertFails(addDoc(collection(f, 'reports'), report('bob')));
    await assertFails(addDoc(collection(env.unauthenticatedContext().firestore(), 'reports'), report('alice')));
  });

  it('refuses a bad shape: unknown reason or type, too long, extra fields, a made-up time or status', async () => {
    const f = as('alice');
    for (const bad of [
      { reason: 'meh' }, { targetType: 'user' }, { note: 'n'.repeat(501) }, { excerpt: 'x'.repeat(2001) },
      { targetPath: '' }, { status: 'done' }, { createdAt: new Date(0) }, { extra: true },
    ]) {
      await assertFails(addDoc(collection(f, 'reports'), report('alice', bad)));
    }
  });

  it('only Todd (verified) reads them; nobody changes or deletes one', async () => {
    await env.withSecurityRulesDisabled((ctx) => setDoc(doc(ctx.firestore(), 'reports/r1'), { reporterUid: 'alice' }));
    await assertFails(getDoc(doc(as('alice'), 'reports/r1')));
    const todd = as('todd', { email: 'todd@bluegrass.digital', email_verified: true });
    await assertSucceeds(getDoc(doc(todd, 'reports/r1')));
    await assertFails(getDoc(doc(as('t2', { email: 'todd@bluegrass.digital', email_verified: false }), 'reports/r1')));
    await assertFails(updateDoc(doc(todd, 'reports/r1'), { status: 'done' }));
    await assertFails(deleteDoc(doc(as('alice'), 'reports/r1')));
  });

  it('a person keeps their own block list; nobody else reads or writes it', async () => {
    const f = as('alice');
    await assertSucceeds(setDoc(doc(f, 'users/alice/blocked/bob'), { name: 'Bob', at: serverTimestamp() }));
    await assertSucceeds(getDoc(doc(f, 'users/alice/blocked/bob')));
    await assertFails(getDoc(doc(as('bob'), 'users/alice/blocked/bob')));
    await assertFails(setDoc(doc(as('bob'), 'users/alice/blocked/carol'), { name: 'Carol' }));
    await assertSucceeds(deleteDoc(doc(f, 'users/alice/blocked/bob')));
  });

  it('consent and terms answers sit on the person\'s own user doc', async () => {
    const f = as('alice');
    await assertSucceeds(setDoc(doc(f, 'users/alice'), { aiConsentVersion: 1, aiConsentAt: serverTimestamp() }, { merge: true }));
    await assertSucceeds(setDoc(doc(f, 'users/alice'), { termsVersion: 1, termsAcceptedAt: serverTimestamp() }, { merge: true }));
    await assertFails(setDoc(doc(as('bob'), 'users/alice'), { termsVersion: 1 }, { merge: true }));
  });
});
