// Shopping mode (Todd 2026-12-03: "if someone adds something while you are shopping ... it puts a huge popup on the
// screen and says <family member> added X"). Two new fields, nothing else:
//   * a list line's addedBy (users/{uid}/grocery, families/{fid}/grocery): only ever the writer's own uid, or null (a
//     delete clears it). Another member's later edits never touch it, so they still go through.
//   * a device's shoppingUntil (users/{uid}/devices/{id}): a timestamp at most 3 hours on, or null.
// Needs the Firestore emulator (skips without it):
//   firebase emulators:exec --only firestore --project demo-coquina "node --test test/listAddedBy.rules.test.js"
'use strict';

const { describe, it, before, after, beforeEach } = require('node:test');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const { doc, setDoc, serverTimestamp, Timestamp, setLogLevel } = require('firebase/firestore');
const { PROJECT_ID, RULES, firestoreEmulator } = require('./helpers');

setLogLevel('silent');
const skip = firestoreEmulator() ? false : 'Firestore emulator not running (use firebase emulators:exec)';

const ME = 'alice';
const OTHER = 'bob';
const FID = 'fam1';

/** A new line as the app's core writes it (groceryItemToJson, encodeDefaults, plus sortOrder) with addedBy. */
const line = (name, addedBy) => ({
  key: name.toLowerCase(), name, amount: null, unit: null, unitText: null, category: 'OTHER', fromRecipes: [], checked: false,
  manual: true, pantryNote: null, sources: [], sortOrder: 1, addedBy, isDeleted: false, _ts: { name: 1, addedBy: 1 },
  _m: serverTimestamp(),
});

describe('Shopping mode: addedBy on list lines, shoppingUntil on devices', { skip }, () => {
  let env;
  before(async () => {
    const [host, port] = firestoreEmulator().split(':');
    env = await initializeTestEnvironment({ projectId: PROJECT_ID, firestore: { rules: RULES, host, port: Number(port) } });
  });
  after(async () => { if (env) await env.cleanup(); });
  const db = (uid = ME) => env.authenticatedContext(uid).firestore();
  const seed = (fn) => env.withSecurityRulesDisabled((ctx) => fn(ctx.firestore()));

  beforeEach(async () => {
    await env.clearFirestore();
    await seed(async (f) => {
      await setDoc(doc(f, 'config/familyAllowlist'), { uids: [ME, OTHER], emails: [] });
      await setDoc(doc(f, `families/${FID}`), { name: 'Fam', memberUids: [ME, OTHER], members: { [ME]: { name: 'Alice' }, [OTHER]: { name: 'Bob' } } });
    });
  });

  it('a new line on the family list carries its writer as addedBy; never someone else, never a non-uid', async () => {
    await assertSucceeds(setDoc(doc(db(), `families/${FID}/grocery/g1`), line('Eggs', ME), { merge: true }));
    await assertFails(setDoc(doc(db(), `families/${FID}/grocery/g2`), line('Milk', OTHER), { merge: true }));
    await assertFails(setDoc(doc(db(), `families/${FID}/grocery/g3`), line('Jam', 7), { merge: true }));
    await assertFails(setDoc(doc(db(), `families/${FID}/grocery/g4`), line('Jam', { uid: ME }), { merge: true }));
  });

  it("another member's edits of the line go through (they leave addedBy as it is), and cannot take it over", async () => {
    await assertSucceeds(setDoc(doc(db(), `families/${FID}/grocery/g1`), line('Eggs', ME), { merge: true }));
    await assertSucceeds(setDoc(doc(db(OTHER), `families/${FID}/grocery/g1`), { checked: true, _ts: { checked: 2 }, _m: serverTimestamp() }, { merge: true }));
    // The same value sent again (a whole-row push) is no change.
    await assertSucceeds(setDoc(doc(db(OTHER), `families/${FID}/grocery/g1`), { addedBy: ME, store: 'Kroger', _ts: { store: 3 }, _m: serverTimestamp() }, { merge: true }));
    await assertFails(setDoc(doc(db(OTHER), `families/${FID}/grocery/g1`), { addedBy: OTHER, _ts: { addedBy: 4 }, _m: serverTimestamp() }, { merge: true }));
  });

  it('a delete clears it (the tombstone writes null)', async () => {
    await assertSucceeds(setDoc(doc(db(), `families/${FID}/grocery/g1`), line('Eggs', ME), { merge: true }));
    await assertSucceeds(setDoc(doc(db(OTHER), `families/${FID}/grocery/g1`), {
      isDeleted: true, key: '', name: '', addedBy: null, checked: null, _ts: { isDeleted: 5, addedBy: 5 }, _m: serverTimestamp(),
    }, { merge: true }));
  });

  it("the person's own list: their own uid only; lines without addedBy (older apps, the website) as before", async () => {
    await assertSucceeds(setDoc(doc(db(), `users/${ME}/grocery/g1`), line('Eggs', ME), { merge: true }));
    await assertFails(setDoc(doc(db(), `users/${ME}/grocery/g2`), line('Eggs', OTHER), { merge: true }));
    const { addedBy, ...old } = line('Bread', ME); // eslint-disable-line no-unused-vars
    await assertSucceeds(setDoc(doc(db(), `users/${ME}/grocery/g3`), old, { merge: true }));
    await assertSucceeds(setDoc(doc(db(), `families/${FID}/grocery/g3`), old, { merge: true }));
  });

  it("a device's shoppingUntil: a timestamp a few hours on at most, or null; merged in as the app writes it", async () => {
    const d = `users/${ME}/devices/d1`;
    await assertSucceeds(setDoc(doc(db(), d), { token: 't', platform: 'android', familyNotify: true, updatedAt: serverTimestamp() }));
    const in2h = Timestamp.fromMillis(Date.now() + 2 * 3600_000);
    await assertSucceeds(setDoc(doc(db(), d), { shoppingUntil: in2h, updatedAt: serverTimestamp() }, { merge: true }));
    await assertSucceeds(setDoc(doc(db(), d), { shoppingUntil: null, updatedAt: serverTimestamp() }, { merge: true }));
    // Before the token (a phone that has not registered yet): its own doc, shoppingUntil alone.
    await assertSucceeds(setDoc(doc(db(), `users/${ME}/devices/d2`), { shoppingUntil: in2h, updatedAt: serverTimestamp() }, { merge: true }));
    await assertFails(setDoc(doc(db(), d), { shoppingUntil: Timestamp.fromMillis(Date.now() + 5 * 3600_000) }, { merge: true }));
    await assertFails(setDoc(doc(db(), d), { shoppingUntil: 'soon' }, { merge: true }));
    await assertFails(setDoc(doc(db(), d), { shoppingUntil: Date.now() + 1000 }, { merge: true }));
    await assertFails(setDoc(doc(db(), d), { shopping: true }, { merge: true }));
    await assertFails(setDoc(doc(db(OTHER), d), { shoppingUntil: in2h }, { merge: true }), "not someone else's phone");
  });
});
