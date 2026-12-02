// users/{uid}/foodCourt/{day} (Rate) rules, item 10 of the 2026-12-01 audit, against the Firestore emulator.
//   firebase emulators:exec --only firestore --project demo-coquina "npm test"
'use strict';

const { describe, it, before, after } = require('node:test');
const { initializeTestEnvironment, assertFails, assertSucceeds } = require('@firebase/rules-unit-testing');
const { doc, setDoc, getDoc, deleteField, setLogLevel } = require('firebase/firestore');

setLogLevel('silent');
const { PROJECT_ID, RULES, firestoreEmulator } = require('./helpers');

const skip = firestoreEmulator() ? false : 'Firestore emulator not running (use firebase emulators:exec)';

const dayOf = (offsetDays) => new Date(Date.now() + offsetDays * 86400000).toISOString().slice(0, 10);
const votes = (n) => Object.fromEntries(Array.from({ length: n }, (_, i) => [`card${i}`, i % 2 ? 'up' : 'down']));

describe('Rate (foodCourt) rules', { skip }, () => {
  let env;
  before(async () => {
    const [host, port] = firestoreEmulator().split(':');
    env = await initializeTestEnvironment({ projectId: PROJECT_ID, firestore: { rules: RULES, host, port: Number(port) } });
  });
  after(async () => { if (env) await env.cleanup(); });

  const as = (uid) => env.authenticatedContext(uid).firestore();

  it('the owner writes up to 100 verdicts for today, merged, and reads them back', async () => {
    const f = as('ann');
    const ref = doc(f, `users/ann/foodCourt/${dayOf(0)}`);
    await assertSucceeds(setDoc(ref, { votes: votes(99), at: Date.now() }, { merge: true }));
    await assertSucceeds(setDoc(ref, { votes: { card99: 'up' }, at: Date.now() }, { merge: true }));
    await assertFails(setDoc(ref, { votes: { card101: 'up' }, at: Date.now() }, { merge: true }), '101st verdict');
    await assertSucceeds(setDoc(ref, { votes: { card99: deleteField() }, at: Date.now() }, { merge: true }), 'undo');
    await assertSucceeds(getDoc(ref));
  });

  it('refuses another day, a bad id, extra fields and other people', async () => {
    const f = as('bea');
    await assertSucceeds(setDoc(doc(f, `users/bea/foodCourt/${dayOf(-1)}`), { votes: votes(1), at: 1 }));
    await assertFails(setDoc(doc(f, `users/bea/foodCourt/${dayOf(-5)}`), { votes: votes(1), at: 1 }));
    await assertFails(setDoc(doc(f, `users/bea/foodCourt/${dayOf(5)}`), { votes: votes(1), at: 1 }));
    await assertFails(setDoc(doc(f, 'users/bea/foodCourt/today'), { votes: votes(1), at: 1 }));
    await assertFails(setDoc(doc(f, `users/bea/foodCourt/${dayOf(0)}`), { votes: votes(1), at: 1, extra: true }));
    await assertFails(setDoc(doc(as('cat'), `users/bea/foodCourt/${dayOf(0)}`), { votes: votes(1), at: 1 }));
  });
});
