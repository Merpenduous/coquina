// config/app (the minimum-version gate) against the Firestore emulator: anyone can GET it, signed in or not, because
// the app and the website read it before sign-in; nobody lists the config collection or writes it from a client; the
// other config docs stay private.
//   firebase emulators:exec --only firestore --project demo-coquina "npm test"
'use strict';

const { describe, it, before, after } = require('node:test');
const { initializeTestEnvironment, assertFails, assertSucceeds } = require('@firebase/rules-unit-testing');
const { doc, setDoc, getDoc, getDocs, updateDoc, deleteDoc, collection, setLogLevel } = require('firebase/firestore');

setLogLevel('silent');
const { PROJECT_ID, RULES, firestoreEmulator } = require('./helpers');

const skip = firestoreEmulator() ? false : 'Firestore emulator not running (use firebase emulators:exec)';

// The doc as Todd writes it in the console (the shape the app's AppUpdate.parse and the website's parseConfig read).
const APP_DOC = { minBuild: { android: 1012, ios: 1012 }, recommendBuild: { android: 1013, ios: 1013 },
  minWeb: 202612021200, recommendWeb: 202612030900, message: 'This one fixes sign-in.' };

describe('config/app rules (minimum-version gate)', { skip }, () => {
  let env;
  before(async () => {
    const [host, port] = firestoreEmulator().split(':');
    env = await initializeTestEnvironment({ projectId: PROJECT_ID, firestore: { rules: RULES, host, port: Number(port) } });
    await env.withSecurityRulesDisabled(async (ctx) => {
      const f = ctx.firestore();
      await setDoc(doc(f, 'config/app'), APP_DOC);
      await setDoc(doc(f, 'config/familyAllowlist'), { emails: ['someone@example.com'], uids: [] });
      await setDoc(doc(f, 'config/ai'), { off: false });
    });
  });
  after(async () => { if (env) await env.cleanup(); });

  const signedOut = () => env.unauthenticatedContext().firestore();
  const as = (uid, token) => env.authenticatedContext(uid, token).firestore();
  const todd = () => as('todd', { email: 'todd@bluegrass.digital', email_verified: true });

  it('anyone gets config/app: signed out (app launch, website before sign-in) and signed in', async () => {
    const out = await assertSucceeds(getDoc(doc(signedOut(), 'config/app')));
    if (JSON.stringify(out.data()) !== JSON.stringify(APP_DOC)) throw new Error('read the doc as written');
    await assertSucceeds(getDoc(doc(as('alice'), 'config/app')));
    await assertSucceeds(getDoc(doc(todd(), 'config/app')));
  });

  it('a missing config/app can be read too (the gate then asks nothing)', async () => {
    await env.withSecurityRulesDisabled((ctx) => deleteDoc(doc(ctx.firestore(), 'config/app')));
    const snap = await assertSucceeds(getDoc(doc(signedOut(), 'config/app')));
    if (snap.exists()) throw new Error('expected no doc');
    await env.withSecurityRulesDisabled((ctx) => setDoc(doc(ctx.firestore(), 'config/app'), APP_DOC));
  });

  it('nobody writes it from a client, Todd included (console only)', async () => {
    for (const f of [signedOut(), as('alice'), todd()]) {
      await assertFails(setDoc(doc(f, 'config/app'), { minBuild: { android: 1 } }));
      await assertFails(updateDoc(doc(f, 'config/app'), { message: 'x' }));
      await assertFails(deleteDoc(doc(f, 'config/app')));
    }
  });

  it('nobody lists the config collection; the other config docs stay private', async () => {
    await assertFails(getDocs(collection(signedOut(), 'config')));
    await assertFails(getDocs(collection(as('alice'), 'config')));
    for (const f of [signedOut(), as('alice')]) {
      await assertFails(getDoc(doc(f, 'config/familyAllowlist')));
      await assertFails(getDoc(doc(f, 'config/ai')));
      await assertFails(getDoc(doc(f, 'config/application')));
    }
    // Todd's existing access to the allowlist is unchanged.
    await assertSucceeds(getDoc(doc(todd(), 'config/familyAllowlist')));
  });
});
