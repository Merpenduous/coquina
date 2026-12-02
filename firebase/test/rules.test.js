// Firestore rules tests. Needs the Firestore emulator (skips without it):
//   firebase emulators:exec --only firestore,functions,auth --project demo-coquina "npm test"
'use strict';

const { describe, it, before, after, beforeEach } = require('node:test');
const {
  initializeTestEnvironment, assertSucceeds, assertFails,
} = require('@firebase/rules-unit-testing');
const { doc, getDoc, setDoc, updateDoc, deleteDoc, writeBatch, collection, getDocs, setLogLevel, serverTimestamp } = require('firebase/firestore');

// assertFails makes the SDK log every expected PERMISSION_DENIED; keep the output readable.
setLogLevel('silent');
const { PROJECT_ID, RULES, firestoreEmulator } = require('./helpers');

const skip = firestoreEmulator() ? false : 'Firestore emulator not running (use firebase emulators:exec)';

const TODD = { email: 'todd@bluegrass.digital', email_verified: true };

// SY-2 (2026-12-02): every write to a delta-synced collection stamps `_m` with the server's time, as the app and the
// website do.
const M = () => ({ _m: serverTimestamp() });

describe('firestore.rules', { skip }, () => {
  let env;

  before(async () => {
    const [host, port] = firestoreEmulator().split(':');
    env = await initializeTestEnvironment({
      projectId: PROJECT_ID,
      firestore: { rules: RULES, host, port: Number(port) },
    });
  });

  after(async () => { if (env) await env.cleanup(); });

  // 2026-11-28 ("lock down Firebase for free users"): sync writes need a pack or the allowlist. The test people are on
  // the allowlist; 'freeuser' is not (see the sync gate test).
  beforeEach(async () => {
    await env.clearFirestore();
    await env.withSecurityRulesDisabled((ctx) => setDoc(doc(ctx.firestore(), 'config/familyAllowlist'), {
      uids: ['a', 'alice', 'bob', 'claimer', 'eve', 'fam', 'member', 'org', 'outsider', 'todd', 'todd2'], emails: [],
    }));
  });

  it('sync gate: without a pack, sync writes are refused and reads stay open; a pack opens them', async () => {
    const f = env.authenticatedContext('freeuser').firestore();
    await assertFails(setDoc(doc(f, 'users/freeuser/recipes/r1'), { title: 'Soup', ...M() }));
    await assertFails(setDoc(doc(f, 'users/freeuser/plan/p1'), { title: 'Soup', ...M() }));
    await assertFails(setDoc(doc(f, 'users/freeuser/grocery/g1'), { name: 'milk', ...M() }));
    await assertFails(setDoc(doc(f, 'users/freeuser/pantry/x1'), { name: 'salt', ...M() }));
    await assertSucceeds(getDoc(doc(f, 'users/freeuser/recipes/r1')));
    await assertSucceeds(setDoc(doc(f, 'users/freeuser/cooks/c1'), { recipeId: 'r1', cookedAt: 1 }), 'other own data stays writable');
    await env.withSecurityRulesDisabled((ctx) =>
      setDoc(doc(ctx.firestore(), 'users/freeuser/entitlements/actions'), { bought: 75, used: 0, balance: 75 }));
    await assertSucceeds(setDoc(doc(f, 'users/freeuser/recipes/r1'), { title: 'Soup', ...M() }));
  });

  const db = (uid, token = {}) => env.authenticatedContext(uid, token).firestore();
  const anon = () => env.unauthenticatedContext().firestore();
  const seed = (fn) => env.withSecurityRulesDisabled((ctx) => fn(ctx.firestore()));

  // ---------------------------------------------------------------- own data
  it('a user reads and writes only their own data', async () => {
    await assertSucceeds(setDoc(doc(db('alice'), 'users/alice/recipes/r1'), { title: 'Soup', ...M() }));
    await assertSucceeds(getDoc(doc(db('alice'), 'users/alice/recipes/r1')));
    await assertSucceeds(setDoc(doc(db('alice'), 'users/alice'), { termsVersion: 1, termsAcceptedAt: serverTimestamp() }, { merge: true }));
    await assertFails(getDoc(doc(db('bob'), 'users/alice/recipes/r1')));
    await assertFails(setDoc(doc(db('bob'), 'users/alice/recipes/r2'), { title: 'Mine now', ...M() }));
    await assertFails(getDoc(doc(anon(), 'users/alice/recipes/r1')));
    await assertFails(getDocs(collection(db('bob'), 'users/alice/recipes')));
  });

  // 0.2.4: pantry docs gain a numeric `fraction` beside the old `level` name. new fields are
  // accepted and an old phone's level-only write still lands. (SR-1, 2026-12-02: keys are now on an allowlist.)
  it('pantry: the 0.2.4 fraction field and old level-only writes are both accepted', async () => {
    const p = doc(db('alice'), 'users/alice/pantry/starter-paprika');
    await assertSucceeds(setDoc(p, { name: 'Paprika', category: 'SPICES', level: 'HALF', fraction: 0.58, usesSinceRestock: 2, updatedAt: 1, ...M() }));
    await assertSucceeds(updateDoc(p, { fraction: 0.5, level: 'HALF', updatedAt: 2, ...M() }));
    await assertSucceeds(updateDoc(p, { level: 'LOW', updatedAt: 3, ...M() })); // 0.2.2/0.2.3 phone: level only
    await assertSucceeds(setDoc(doc(db('alice'), 'users/alice/pantry/old'), { name: 'Salt', level: 'FULL', ...M() }));
    await assertFails(updateDoc(doc(db('bob'), 'users/alice/pantry/starter-paprika'), { fraction: 0, ...M() }));
  });

  // 0.2.5: plan entries gain a `course` (BREAKFAST/LUNCH/DINNER/SNACK). New writes with
  // it and 0.2.4 writes without it both land.
  it('plan: the 0.2.5 course field and old course-less writes are both accepted', async () => {
    const p = doc(db('alice'), 'users/alice/plan/pl1');
    const old = { epochDay: 20000, kind: 'RECIPE', title: 'Soup', recipeId: 'r1', servings: null, note: null, makesExtra: false, ...M() };
    await assertSucceeds(setDoc(p, { ...old, course: 'LUNCH' }));
    await assertSucceeds(updateDoc(p, { course: 'SNACK', ...M() }));
    await assertSucceeds(updateDoc(p, { title: 'Tomato soup', ...M() })); // 0.2.4 phone: never sends course
    await assertSucceeds(setDoc(doc(db('alice'), 'users/alice/plan/old'), old));
    await assertSucceeds(setDoc(doc(db('alice'), 'users/alice/plan/n'), { ...old, course: null }));
    await assertFails(updateDoc(doc(db('bob'), 'users/alice/plan/pl1'), { course: 'DINNER', ...M() }));
  });

  it('entitlements are readable by the owner and writable by nobody', async () => {
    await seed((f) => setDoc(doc(f, 'users/alice/entitlements/play'), { active: true, expiresAt: 1 }));
    await assertSucceeds(getDoc(doc(db('alice'), 'users/alice/entitlements/play')));
    await assertFails(getDoc(doc(db('bob'), 'users/alice/entitlements/play')));
    await assertFails(setDoc(doc(db('alice'), 'users/alice/entitlements/play'), { active: true, expiresAt: 9e15 }));
    await assertFails(updateDoc(doc(db('alice'), 'users/alice/entitlements/play'), { active: true }));
    await assertFails(deleteDoc(doc(db('alice'), 'users/alice/entitlements/play')));
    await assertFails(setDoc(doc(db('alice'), 'users/alice/entitlements/family'), { active: true }));
  });

  // ---------------------------------------------------------------- usage counters
  it('usage: read own counter only, never write', async () => {
    await seed(async (f) => {
      await setDoc(doc(f, 'usage/alice_2026-11'), { count: 3 });
      await setDoc(doc(f, 'usage/_global_2026-11'), { count: 40 });
    });
    await assertSucceeds(getDoc(doc(db('alice'), 'usage/alice_2026-11')));
    await assertFails(getDoc(doc(db('bob'), 'usage/alice_2026-11')));
    await assertFails(getDoc(doc(db('alice'), 'usage/_global_2026-11')));
    await assertFails(setDoc(doc(db('alice'), 'usage/alice_2026-11'), { count: 0 }));
    await assertFails(getDocs(collection(db('alice'), 'usage')));
  });

  // ---------------------------------------------------------------- family allowlist
  it('family allowlist: only verified todd@bluegrass.digital reads or writes', async () => {
    const list = { emails: ['fam@example.com'], uids: [] };
    await assertSucceeds(setDoc(doc(db('todd', TODD), 'config/familyAllowlist'), list));
    await assertSucceeds(getDoc(doc(db('todd', TODD), 'config/familyAllowlist')));
    await assertFails(setDoc(doc(db('todd2', { email: 'todd@bluegrass.digital', email_verified: false }),
      'config/familyAllowlist'), list));
    await assertFails(setDoc(doc(db('eve', { email: 'eve@example.com', email_verified: true }),
      'config/familyAllowlist'), { emails: ['eve@example.com'] }));
    await assertFails(getDoc(doc(db('fam', { email: 'fam@example.com', email_verified: true }), 'config/familyAllowlist')));
    await assertFails(getDoc(doc(anon(), 'config/familyAllowlist')));
    await assertFails(setDoc(doc(db('todd', TODD), 'config/other'), { x: 1 }));
  });

  // ---------------------------------------------------------------- groups + meal trains
  const G = 'groups/g1';
  const T = `${G}/mealTrains/t1`;

  async function seedTrain() {
    await seed(async (f) => {
      // Groups layout (groups.test.js covers groups themselves): members map + memberUids list.
      const m = (role) => ({ name: role, role });
      await setDoc(doc(f, G), { name: 'Supper Club', ownerUid: 'org',
        members: { org: m('owner'), claimer: m('member'), member: m('member') }, memberUids: ['org', 'claimer', 'member'] });
      await setDoc(doc(f, T), { organizerUid: 'org', recipientName: 'The Smiths', startEpochDay: 20000, endEpochDay: 20006 });
      await setDoc(doc(f, `${T}/private/details`), { address: '1 Elm St', dropoffWindow: '5-6pm', recipientPhone: '555' });
      await setDoc(doc(f, `${T}/slots/20001`), { epochDay: 20001, volunteerUid: 'claimer', dishTitle: 'Ziti' });
      await setDoc(doc(f, `${T}/slots/20002`), { epochDay: 20002, volunteerUid: null });
      await setDoc(doc(f, `${T}/claims/claimer`), { slotId: '20001' });
    });
  }

  it('groups: members only', async () => {
    const owner = (uid) => ({ [uid]: { name: uid, role: 'owner' } });
    await assertSucceeds(setDoc(doc(db('a'), 'groups/new'), { name: 'Fam', ownerUid: 'a', members: owner('a'), memberUids: ['a'] }));
    await assertFails(setDoc(doc(db('a'), 'groups/new2'), { name: 'Fam', ownerUid: 'b', members: owner('b'), memberUids: ['b'] }));
    await seedTrain();
    await assertSucceeds(getDoc(doc(db('member'), G)));
    await assertFails(getDoc(doc(db('outsider'), G)));
    // Only the class's teacher (its owner) adds a recipe (Todd, 2026-12-02).
    await assertFails(setDoc(doc(db('member'), `${G}/recipes/r1`), { title: 'Pie', ownerUid: 'member' }));
    await assertSucceeds(setDoc(doc(db('org'), `${G}/recipes/r1`), { title: 'Pie', ownerUid: 'org' }));
    await assertFails(getDoc(doc(db('outsider'), `${G}/recipes/r1`)));
  });

  it('meal train: members read it, outsiders cannot', async () => {
    await seedTrain();
    await assertSucceeds(getDoc(doc(db('member'), T)));
    await assertFails(getDoc(doc(db('outsider'), T)));
    await assertFails(getDoc(doc(anon(), T)));
    await assertFails(getDoc(doc(db('outsider'), `${T}/slots/20001`)));
  });

  it('meal train privacy: organizer and claimer read details, other members and outsiders do not', async () => {
    await seedTrain();
    await assertSucceeds(getDoc(doc(db('org'), `${T}/private/details`)));
    await assertSucceeds(getDoc(doc(db('claimer'), `${T}/private/details`)));
    await assertFails(getDoc(doc(db('member'), `${T}/private/details`)));
    await assertFails(getDoc(doc(db('outsider'), `${T}/private/details`)));
    await assertFails(setDoc(doc(db('claimer'), `${T}/private/details`), { address: 'elsewhere' }));
    await assertSucceeds(setDoc(doc(db('org'), `${T}/private/details`), { address: '2 Oak St' }));
  });

  it('a claim index without a real slot claim grants nothing', async () => {
    await seedTrain();
    // member tries to fake a claim on someone else's slot
    await assertFails(setDoc(doc(db('member'), `${T}/claims/member`), { slotId: '20001' }));
    // stale claim: claimer released the day later, the old index doc no longer opens the address
    await seed((f) => setDoc(doc(f, `${T}/claims/member`), { slotId: '20002' }));
    await assertFails(getDoc(doc(db('member'), `${T}/private/details`)));
  });

  it('slots: a member claims an open day for themselves (slot + claim in one batch), then reads details', async () => {
    await seedTrain();
    const f = db('member');
    const b = writeBatch(f);
    b.update(doc(f, `${T}/slots/20002`), { volunteerUid: 'member', dishTitle: 'Soup' });
    // _ts = the app's sync stamps (FirestoreFieldSync); anything else on a claim is refused
    b.set(doc(f, `${T}/claims/member`), { slotId: '20002', updatedAt: 1, _ts: { slotId: 1, updatedAt: 1 } });
    await assertSucceeds(b.commit());
    await assertFails(setDoc(doc(f, `${T}/claims/member`), { slotId: '20002', address: 'x' }));
    await assertSucceeds(getDoc(doc(db('member'), `${T}/private/details`)));
  });

  it('slots: nobody takes a claimed day or claims for someone else; claimer or organizer edits', async () => {
    await seedTrain();
    await assertFails(updateDoc(doc(db('member'), `${T}/slots/20001`), { volunteerUid: 'member' }));
    await assertFails(updateDoc(doc(db('member'), `${T}/slots/20002`), { volunteerUid: 'claimer' }));
    await assertFails(setDoc(doc(db('member'), `${T}/slots/20009`), { epochDay: 20009, volunteerUid: 'claimer' }));
    // only the organizer makes days, and only inside the train's start..end
    await assertFails(setDoc(doc(db('member'), `${T}/slots/20003`), { epochDay: 20003, volunteerUid: 'member' }));
    await assertFails(setDoc(doc(db('member'), `${T}/slots/20004`), { epochDay: 20004, volunteerUid: null }));
    await assertFails(setDoc(doc(db('org'), `${T}/slots/19999`), { epochDay: 19999, volunteerUid: null }));
    await assertFails(setDoc(doc(db('org'), `${T}/slots/20007`), { epochDay: 20007, volunteerUid: null }));
    await assertFails(setDoc(doc(db('org'), `${T}/slots/20005`), { epochDay: '20005', volunteerUid: null }));
    await assertSucceeds(setDoc(doc(db('org'), `${T}/slots/20003`), { epochDay: 20003, volunteerUid: null }));
    await assertSucceeds(setDoc(doc(db('org'), `${T}/slots/20006`), { epochDay: 20006, volunteerUid: null }));
    await assertSucceeds(updateDoc(doc(db('claimer'), `${T}/slots/20001`), { dishTitle: 'Lasagna' }));
    // a claimer can't move their day or add fields outside the volunteer/dish set
    await assertFails(updateDoc(doc(db('claimer'), `${T}/slots/20001`), { epochDay: 20005 }));
    await assertFails(updateDoc(doc(db('claimer'), `${T}/slots/20001`), { address: '1 Elm St' }));
    // a claimer gives a day back, but cannot delete it
    await assertFails(deleteDoc(doc(db('claimer'), `${T}/slots/20001`)));
    await assertFails(updateDoc(doc(db('claimer'), `${T}/slots/20001`), { volunteerUid: 'member' }));
    await assertSucceeds(updateDoc(doc(db('claimer'), `${T}/slots/20001`), { volunteerUid: null }));
    await assertSucceeds(deleteDoc(doc(db('org'), `${T}/slots/20003`)));
    await assertSucceeds(deleteDoc(doc(db('org'), `${T}/slots/20006`)));
    await assertFails(deleteDoc(doc(db('member'), `${T}/slots/20002`)));
    await assertFails(setDoc(doc(db('outsider'), `${T}/slots/20004`), { epochDay: 20004, volunteerUid: 'outsider' }));
  });

  it('slots: a member who invents their own day + claim index still cannot read the private details', async () => {
    await seedTrain();
    const f = db('member');
    const b = writeBatch(f);
    b.set(doc(f, `${T}/slots/20005`), { epochDay: 20005, volunteerUid: 'member', dishTitle: 'Soup' });
    b.set(doc(f, `${T}/claims/member`), { slotId: '20005', updatedAt: 1 });
    await assertFails(b.commit());
    // and one by one: the slot is refused, so the index pointing at it is refused too
    await assertFails(setDoc(doc(f, `${T}/slots/20005`), { epochDay: 20005, volunteerUid: 'member' }));
    await assertFails(setDoc(doc(f, `${T}/claims/member`), { slotId: '20005', updatedAt: 1 }));
    await assertFails(getDoc(doc(f, `${T}/private/details`)));
  });

  it('slots: claiming an open day may not move it; the organizer creates train + days in one batch', async () => {
    await seedTrain();
    await assertFails(updateDoc(doc(db('member'), `${T}/slots/20002`), { volunteerUid: 'member', epochDay: 20009 }));
    await assertFails(updateDoc(doc(db('member'), `${T}/slots/20002`), { volunteerUid: 'member', organizerUid: 'member' }));
    // the app's full sync write (unchanged epochDay/trainId/isDeleted come along) is a claim, not a move
    await seed((f) => updateDoc(doc(f, `${T}/slots/20002`), { trainId: 't1', isDeleted: false }));
    await assertSucceeds(updateDoc(doc(db('member'), `${T}/slots/20002`), {
      trainId: 't1', epochDay: 20002, volunteerUid: 'member', volunteerName: 'Mem', dishTitle: 'Soup', recipeId: null,
      takeout: false, note: null, updatedAt: 5, isDeleted: false, _ts: { volunteerUid: 5 } }));
    const o = db('member');
    const b = writeBatch(o);
    b.set(doc(o, `${G}/mealTrains/t9`), { organizerUid: 'member', recipientName: 'Jo', startEpochDay: 100, endEpochDay: 101 });
    b.set(doc(o, `${G}/mealTrains/t9/slots/100`), { epochDay: 100, volunteerUid: null });
    b.set(doc(o, `${G}/mealTrains/t9/slots/101`), { epochDay: 101, volunteerUid: null });
    await assertSucceeds(b.commit());
  });

  it('meal train doc: organizer only edits, and no private fields on the shared doc', async () => {
    await seedTrain();
    await assertSucceeds(setDoc(doc(db('member'), `${G}/mealTrains/t2`), { organizerUid: 'member', recipientName: 'Jo' }));
    await assertFails(setDoc(doc(db('member'), `${G}/mealTrains/t3`), { organizerUid: 'member', address: '1 Elm' }));
    await assertFails(setDoc(doc(db('member'), `${G}/mealTrains/t4`), { organizerUid: 'org' }));
    await assertFails(updateDoc(doc(db('member'), T), { recipientName: 'Changed' }));
    await assertSucceeds(updateDoc(doc(db('org'), T), { recipientName: 'The Smith family' }));
    await assertFails(updateDoc(doc(db('org'), T), { dropoffWindow: '5-6pm' }));
    await assertFails(setDoc(doc(db('outsider'), `${G}/mealTrains/t5`), { organizerUid: 'outsider' }));
  });

  it('public summary: anyone with the token reads it, nobody lists, never an address', async () => {
    await seedTrain();
    const summary = { organizerUid: 'org', groupId: 'g1', trainId: 't1', recipientName: 'The Smiths', days: [] };
    await assertSucceeds(setDoc(doc(db('org'), 'publicSummaries/tok123'), summary));
    await assertSucceeds(getDoc(doc(anon(), 'publicSummaries/tok123')));
    await assertFails(getDocs(collection(anon(), 'publicSummaries')));
    await assertFails(setDoc(doc(db('org'), 'publicSummaries/tok456'), { ...summary, address: '1 Elm St' }));
    await assertFails(setDoc(doc(db('member'), 'publicSummaries/tok789'), { ...summary, organizerUid: 'member' }));
    await assertFails(updateDoc(doc(anon(), 'publicSummaries/tok123'), { recipientName: 'x' }));
    // only a member of the group may create one
    await seed((f) => setDoc(doc(f, 'groups/g2'), { name: 'Other', ownerUid: 'x', members: { x: { role: 'owner' } }, memberUids: ['x'] }));
    await seed((f) => setDoc(doc(f, 'groups/g2/mealTrains/t1'), { organizerUid: 'org' }));
    await assertFails(setDoc(doc(db('org'), 'publicSummaries/tokG2'), { ...summary, groupId: 'g2' }));
  });

  it('public summary update: bound to its train, organizer re-checked, writer must still be a member', async () => {
    await seedTrain();
    const summary = { organizerUid: 'org', groupId: 'g1', trainId: 't1', recipientName: 'The Smiths', days: [] };
    await seed(async (f) => {
      await setDoc(doc(f, 'publicSummaries/tok1'), summary);
      await setDoc(doc(f, `${G}/mealTrains/t2`), { organizerUid: 'org' });
    });
    await assertSucceeds(updateDoc(doc(db('org'), 'publicSummaries/tok1'), { recipientName: 'The Smith family' }));
    // groupId / trainId never change, even to another train the same person organizes
    await assertFails(updateDoc(doc(db('org'), 'publicSummaries/tok1'), { trainId: 't2' }));
    await assertFails(updateDoc(doc(db('org'), 'publicSummaries/tok1'), { groupId: 'g2' }));
    // the train now has another organizer: the old one can no longer rewrite the summary
    await seed((f) => updateDoc(doc(f, T), { organizerUid: 'member' }));
    await assertFails(updateDoc(doc(db('org'), 'publicSummaries/tok1'), { recipientName: 'x' }));
    await seed((f) => updateDoc(doc(f, T), { organizerUid: 'org' }));
    // removed from the group: no more writes either
    await seed((f) => setDoc(doc(f, G), { name: 'Supper Club', ownerUid: 'claimer',
      members: { claimer: { name: 'c', role: 'owner' } }, memberUids: ['claimer'] }));
    await assertFails(updateDoc(doc(db('org'), 'publicSummaries/tok1'), { recipientName: 'y' }));
  });
});
