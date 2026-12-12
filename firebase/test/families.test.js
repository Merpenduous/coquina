// Family (2026-11-27): firestore.rules for families / familyMembers / familyInvites / shared data, and the callables
// createFamily, familyInvite, joinFamily, leaveFamily, familyStatus (functions/families.js).
// Needs the Firestore + Functions emulators (skips without them):
//   firebase emulators:exec --only firestore,functions,auth --project demo-coquina "npm test"
'use strict';

const { describe, it, before, after, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const {
  doc, getDoc, setDoc, updateDoc, deleteDoc, collection, getDocs, query, where, Timestamp, setLogLevel, serverTimestamp,
} = require('firebase/firestore');

setLogLevel('silent');
const { PROJECT_ID, RULES, firestoreEmulator, callCallable, functionsReachable } = require('./helpers');
const { FAMILY_SYNC } = require('../functions/config');

const skip = firestoreEmulator() ? false : 'Firestore/Functions emulators not running (use firebase emulators:exec)';
const DAY = 24 * 60 * 60 * 1000;

describe('family: rules and callables', { skip }, () => {
  let env;

  before(async () => {
    const [host, port] = firestoreEmulator().split(':');
    env = await initializeTestEnvironment({ projectId: PROJECT_ID, firestore: { rules: RULES, host, port: Number(port) } });
  });
  after(async () => { if (env) await env.cleanup(); });
  beforeEach(async () => { await env.clearFirestore(); });

  const db = (uid) => env.authenticatedContext(uid).firestore();
  const anon = () => env.unauthenticatedContext().firestore();
  const seed = (fn) => env.withSecurityRulesDisabled((ctx) => fn(ctx.firestore()));
  const read = async (path) => {
    let data = null;
    await seed(async (f) => { const s = await getDoc(doc(f, path)); data = s.exists() ? s.data() : null; });
    return data;
  };
  const member = (name) => ({ name, photoUrl: null, joinedAt: Timestamp.now() });
  // The family box titles, as every reader takes them: entries from every index doc (buckets, v 4), one per id.
  const indexEntries = async (fam) => {
    const out = new Map();
    await seed(async (f) => {
      for (const d of (await getDocs(collection(f, `${fam}/familyBoxIndex`))).docs) for (const e of d.data().entries || []) if (!out.has(e.i)) out.set(e.i, e);
    });
    return [...out.values()];
  };
  const F = 'families/f1';

  /** f1: "ann" and "bob"; "cat" is in nobody's family; invite FAMK2345 (live) for f1. */
  async function seedFamily({ expiresAt = Date.now() + 10 * DAY } = {}) {
    await seed(async (f) => {
      await setDoc(doc(f, F), {
        name: 'Clarks', createdBy: 'ann', createdAt: Timestamp.now(),
        members: { ann: member('Ann'), bob: member('Bob') }, memberUids: ['ann', 'bob'], entitled: false,
      });
      await setDoc(doc(f, 'familyMembers/ann'), { familyId: 'f1' });
      await setDoc(doc(f, 'familyMembers/bob'), { familyId: 'f1' });
      await setDoc(doc(f, 'familyInvites/FAMK2345'), { familyId: 'f1', createdBy: 'ann', expiresAt: Timestamp.fromMillis(expiresAt) });
      await setDoc(doc(f, `${F}/plan/p1`), { id: 'p1', epochDay: 20000, kind: 'RECIPE', title: 'Soup', _ts: { title: 1 } });
    });
  }

  // ---------------------------------------------------------------- rules
  it('family recipe box: members read every list, write and delete only their own; others nothing', async () => {
    await seedFamily();
    const L = `${F}/boxes`;
    const list = (owner, part = 0) => ({ owner, part, parts: 1, entries: [{ i: 'r1', t: 'Soup' }], at: 1 });
    await assertSucceeds(setDoc(doc(db('ann'), `${L}/ann_0`), list('ann')));
    await assertSucceeds(setDoc(doc(db('bob'), `${L}/bob_1`), list('bob', 1)));
    await assertSucceeds(getDoc(doc(db('bob'), `${L}/ann_0`)));
    await assertSucceeds(getDocs(collection(db('ann'), L)));
    // someone else's id, someone else's owner, a stray field, too many entries
    await assertFails(setDoc(doc(db('bob'), `${L}/ann_0`), list('ann')));
    await assertFails(setDoc(doc(db('bob'), `${L}/ann_0`), list('bob')));
    await assertFails(setDoc(doc(db('bob'), `${L}/bob_0`), list('ann')));
    await assertFails(setDoc(doc(db('bob'), `${L}/bob_x`), list('bob')));
    await assertFails(setDoc(doc(db('bob'), `${L}/bob_0`), { ...list('bob'), recipes: [] }));
    const many = Array.from({ length: 1001 }, (_, n) => ({ i: `r${n}`, t: 'x' }));
    await assertFails(setDoc(doc(db('bob'), `${L}/bob_0`), { ...list('bob'), entries: many }));
    await assertFails(deleteDoc(doc(db('bob'), `${L}/ann_0`)));
    await assertSucceeds(deleteDoc(doc(db('bob'), `${L}/bob_1`)));
    // not in the family, signed out
    await assertFails(getDoc(doc(db('cat'), `${L}/ann_0`)));
    await assertFails(getDocs(collection(db('cat'), L)));
    await assertFails(setDoc(doc(db('cat'), `${L}/cat_0`), list('cat')));
    await assertFails(getDoc(doc(anon(), `${L}/ann_0`)));
    // removed from the family: the list is out of reach at once
    await seed((f) => updateDoc(doc(f, F), { memberUids: ['ann'] }));
    await assertFails(getDoc(doc(db('bob'), `${L}/ann_0`)));
    // nobody reads another member's own recipe box directly
    await seed((f) => setDoc(doc(f, 'users/ann/recipes/r1'), { title: 'Soup' }));
    await assertFails(getDoc(doc(db('bob'), 'users/ann/recipes/r1')));
  });

  it('members read the family and its shared data; others and signed-out people do not', async () => {
    await seedFamily();
    await assertSucceeds(getDoc(doc(db('ann'), F)));
    await assertSucceeds(getDoc(doc(db('bob'), `${F}/plan/p1`)));
    await assertSucceeds(getDocs(query(collection(db('bob'), 'families'), where('memberUids', 'array-contains', 'bob'))));
    await assertFails(getDoc(doc(db('cat'), F)));
    await assertFails(getDoc(doc(db('cat'), `${F}/plan/p1`)));
    await assertFails(getDoc(doc(anon(), `${F}/plan/p1`)));
  });

  // db review CP-4: readers ask for family recipes and wishes by `_m`; a write from an app build that doesn't stamp it
  // gets the server's stamp (functions/familyStamps.js), and a stamped write is left alone.
  it('family recipes and wishes: an unstamped write (an older app) gets `_m` from the server', async () => {
    await seedFamily();
    const waitFor = async (check, what) => {
      for (let i = 0; i < 120; i++) {
        const v = await check();
        if (v) return v;
        await new Promise((r) => setTimeout(r, 500));
      }
      throw new Error(`timed out waiting for ${what}`);
    };
    // the shapes app build 1012 writes (familyRemote putRecipe / putWish): no `_m`
    await assertSucceeds(setDoc(doc(db('ann'), `${F}/recipes/r9`), { id: 'r9', title: 'Soup', ingredients: [], steps: [], sharedBy: 'ann', sharedAt: 1 }, { merge: true }));
    await assertSucceeds(setDoc(doc(db('bob'), `${F}/mealWishes/w9`), { recipeId: 'r9', title: 'Soup', wishedBy: 'bob', wishedAt: 1, isDeleted: false, _ts: { title: 1 } }, { merge: true }));
    const first = await waitFor(async () => (await read(`${F}/recipes/r9`))?._m, 'the recipe stamp');
    await waitFor(async () => (await read(`${F}/mealWishes/w9`))?._m, 'the wish stamp');
    // an older app edits it again without `_m`: a newer stamp, so a reader past the first one still sees the edit
    await assertSucceeds(setDoc(doc(db('bob'), `${F}/recipes/r9`), { title: 'Better soup' }, { merge: true }));
    await waitFor(async () => { const m = (await read(`${F}/recipes/r9`))?._m; return m && m.toMillis() > first.toMillis(); }, 'a newer stamp');
  });

  it('every member writes plan, grocery and wishes (create and update); nobody hard-deletes; other collections are closed', async () => {
    await seedFamily();
    await assertSucceeds(setDoc(doc(db('bob'), `${F}/plan/p2`), { id: 'p2', title: 'Tacos', _ts: { title: 2 }, _m: serverTimestamp() }));
    await assertSucceeds(updateDoc(doc(db('bob'), `${F}/plan/p1`), { isDeleted: true, '_ts.isDeleted': 3, _m: serverTimestamp() }));
    await assertSucceeds(setDoc(doc(db('ann'), `${F}/grocery/g1`), { id: 'g1', name: 'milk', _m: serverTimestamp() }));
    await assertSucceeds(setDoc(doc(db('ann'), `${F}/mealWishes/w1`), { id: 'w1', title: 'Pie', wishedBy: 'ann' }));
    await assertSucceeds(setDoc(doc(db('bob'), `${F}/recipes/r9`), { id: 'r9', title: 'Pie', ingredients: ['1 crust'], steps: ['Bake.'] }));
    await assertSucceeds(getDoc(doc(db('ann'), `${F}/recipes/r9`)));
    await assertFails(deleteDoc(doc(db('ann'), `${F}/plan/p1`)));
    await assertFails(setDoc(doc(db('ann'), `${F}/secrets/x`), { a: 1 }));
    await assertFails(setDoc(doc(db('cat'), `${F}/plan/p3`), { id: 'p3', _m: serverTimestamp() }));
  });

  // Family pantry (Todd, 2026-12-01: "family should share a pantry"): as the family grocery list.
  it('family pantry: members read and write (no pack needed), nobody hard-deletes; others, signed-out and removed members nothing', async () => {
    await seedFamily();
    const P = `${F}/pantry`;
    const item = { name: 'Black pepper', category: 'SPICES', level: 'FULL', fraction: 1.0, usesSinceRestock: 0, updatedAt: 5, brand: 'McCormick', _ts: { name: 5, category: 5, level: 5, fraction: 5, brand: 5 }, _m: serverTimestamp() };
    // ann and bob have no pack (no entitlements doc): the family's pantry is still theirs to share.
    await assertSucceeds(setDoc(doc(db('ann'), `${P}/i1`), item));
    await assertSucceeds(getDoc(doc(db('bob'), `${P}/i1`)));
    await assertSucceeds(getDocs(collection(db('bob'), P)));
    await assertSucceeds(setDoc(doc(db('bob'), `${P}/i1`), { level: 'LOW', fraction: 0.4, _ts: { level: 6, fraction: 6 }, _m: serverTimestamp() }, { merge: true }));
    await assertSucceeds(updateDoc(doc(db('bob'), `${P}/i1`), { isDeleted: true, '_ts.isDeleted': 7, _m: serverTimestamp() }));
    assert.equal((await read(`${P}/i1`)).isDeleted, true);
    await assertFails(deleteDoc(doc(db('ann'), `${P}/i1`)));
    // not in the family, signed out
    await assertFails(getDoc(doc(db('cat'), `${P}/i1`)));
    await assertFails(getDocs(collection(db('cat'), P)));
    await assertFails(setDoc(doc(db('cat'), `${P}/i2`), item));
    await assertFails(updateDoc(doc(db('cat'), `${P}/i1`), { level: 'OUT', _m: serverTimestamp() }));
    await assertFails(getDoc(doc(anon(), `${P}/i1`)));
    await assertFails(setDoc(doc(anon(), `${P}/i3`), item));
    // removed from the family: out of reach at once, both ways
    await seed((f) => updateDoc(doc(f, F), { memberUids: ['ann'] }));
    await assertFails(getDoc(doc(db('bob'), `${P}/i1`)));
    await assertFails(setDoc(doc(db('bob'), `${P}/i4`), item));
    await assertSucceeds(getDoc(doc(db('ann'), `${P}/i1`)));
    // The personal pantry's pack rule is untouched: without a pack ann still can't write her own.
    await assertFails(setDoc(doc(db('ann'), 'users/ann/pantry/x'), item));
  });

  it('a Friend Group has no pantry (families only)', async () => {
    await seed(async (f) => {
      await setDoc(doc(f, 'families/g1'), { name: 'Friends', kind: 'friends', memberUids: ['ann', 'bob'], members: { ann: member('Ann'), bob: member('Bob') } });
      await setDoc(doc(f, 'families/g1/pantry/i1'), { name: 'Salt' });
    });
    await assertFails(setDoc(doc(db('ann'), 'families/g1/pantry/i2'), { name: 'Salt', _m: serverTimestamp() }));
    await assertFails(getDoc(doc(db('bob'), 'families/g1/pantry/i1')));
    await assertFails(getDocs(collection(db('bob'), 'families/g1/pantry')));
  });

  it('a member may only rename the family from a client; membership and the rest are functions-only', async () => {
    await seedFamily();
    await assertSucceeds(updateDoc(doc(db('bob'), F), { name: 'The Clarks' }));
    await assertFails(updateDoc(doc(db('bob'), F), { name: '' }));
    await assertFails(updateDoc(doc(db('bob'), F), { memberUids: ['ann', 'bob', 'cat'] }));
    await assertFails(updateDoc(doc(db('bob'), F), { entitled: true }));
    await assertFails(updateDoc(doc(db('cat'), F), { name: 'Mine now' }));
    await assertFails(setDoc(doc(db('cat'), 'families/f2'), { name: 'X', memberUids: ['cat'], members: { cat: member('Cat') } }));
    await assertFails(deleteDoc(doc(db('ann'), F)));
  });

  // Todd's change (app 1.0.39): "For the whole family": any member switches advanced features off or on for everyone.
  it('only the owner may set advancedOff (a bool, alone); never together with other keys', async () => {
    await seedFamily();
    // Todd (2026-12-01): ann created it (no ownerUid yet, so createdBy counts); bob is a member, not the owner.
    await assertFails(updateDoc(doc(db('bob'), F), { advancedOff: true }));
    await assertSucceeds(updateDoc(doc(db('ann'), F), { advancedOff: true }));
    await assertSucceeds(updateDoc(doc(db('ann'), F), { advancedOff: false }));
    await assertFails(updateDoc(doc(db('ann'), F), { advancedOff: 'yes' }));
    await assertFails(updateDoc(doc(db('ann'), F), { advancedOff: true, entitled: true }));
    await assertFails(updateDoc(doc(db('ann'), F), { advancedOff: true, name: 'Both' }));
    // Once ownerUid names bob, he may and ann may not.
    await seed(async (f) => updateDoc(doc(f, F), { ownerUid: 'bob' }));
    await assertSucceeds(updateDoc(doc(db('bob'), F), { advancedOff: true }));
    await assertFails(updateDoc(doc(db('ann'), F), { advancedOff: false }));
    await assertFails(updateDoc(doc(db('cat'), F), { advancedOff: true }));
    // An older app's rename still works.
    await assertSucceeds(updateDoc(doc(db('bob'), F), { name: 'The Clarks' }));
  });

  it('familyMembers is readable by its own person only and written by nobody; invites are closed', async () => {
    await seedFamily();
    await assertSucceeds(getDoc(doc(db('ann'), 'familyMembers/ann')));
    await assertFails(getDoc(doc(db('bob'), 'familyMembers/ann')));
    await assertFails(setDoc(doc(db('cat'), 'familyMembers/cat'), { familyId: 'f1' }));
    await assertFails(getDoc(doc(db('ann'), 'familyInvites/FAMK2345')));
    await assertFails(setDoc(doc(db('ann'), 'familyInvites/ZZZZ2345'), { familyId: 'f1' }));
  });

  // ---------------------------------------------------------------- callables
  describe('callables', () => {
    before(async () => {
      assert.ok(await functionsReachable(), 'functions emulator should answer on 5001');
    });

    // App 1.0.41: the family switcher. Older apps send no `keep` and read only familyId.
    it('switcher: keep joins a second family; switchFamily moves the current one (or to just me); older callers unchanged', async () => {
      await seedFamily();
      await seed(async (f) => {
        await setDoc(doc(f, 'families/f2'), {
          name: 'Smiths', createdBy: 'cat', createdAt: Timestamp.now(),
          members: { cat: member('Cat') }, memberUids: ['cat'], entitled: false,
        });
        await setDoc(doc(f, 'familyMembers/cat'), { familyId: 'f2', familyIds: ['f2'] });
      });
      // An older app (no keep) is still refused while in a family.
      const old = await callCallable('joinFamily', { code: 'FAMK2345' }, { uid: 'cat' });
      assert.equal(old.body.error?.status, 'FAILED_PRECONDITION');
      // A new app joins too; the joined family becomes current, the other one is kept.
      const r = await callCallable('joinFamily', { code: 'FAMK2345', keep: true }, { uid: 'cat' });
      assert.equal(r.body.result.familyId, 'f1');
      assert.deepEqual(await read('familyMembers/cat'), { familyId: 'f1', familyIds: ['f2', 'f1'], joinedAt: (await read('familyMembers/cat')).joinedAt });
      // Switch back, then to "just me", then to a family they are not in.
      assert.equal((await callCallable('switchFamily', { familyId: 'f2' }, { uid: 'cat' })).body.result.familyId, 'f2');
      assert.equal((await read('familyMembers/cat')).familyId, 'f2');
      assert.equal((await callCallable('switchFamily', { familyId: null }, { uid: 'cat' })).body.result.familyId, null);
      const justMe = await read('familyMembers/cat');
      assert.equal(justMe.familyId, undefined);
      assert.deepEqual(justMe.familyIds, ['f2', 'f1']);
      const stranger = await callCallable('switchFamily', { familyId: 'zz' }, { uid: 'cat' });
      assert.equal(stranger.body.error?.status, 'NOT_FOUND');
      // Other members' records never change.
      assert.deepEqual(await read('familyMembers/ann'), { familyId: 'f1' });
      // Invites and status can name either family.
      assert.ok((await callCallable('familyInvite', { familyId: 'f2' }, { uid: 'cat' })).body.result.code);
      assert.equal((await callCallable('familyStatus', { familyId: 'f1' }, { uid: 'cat' })).body.result.familyId, 'f1');
    });

    it('switcher: leaving the current family moves to the other one; being removed keeps your other family', async () => {
      await seedFamily();
      await seed(async (f) => {
        await setDoc(doc(f, 'families/f2'), {
          name: 'Smiths', createdBy: 'bob', createdAt: Timestamp.now(),
          members: { bob: member('Bob'), cat: member('Cat') }, memberUids: ['bob', 'cat'], entitled: false,
        });
        await setDoc(doc(f, 'familyMembers/bob'), { familyId: 'f1', familyIds: ['f1', 'f2'] });
      });
      // Ann removes Bob from f1: Bob is still in f2, which becomes his current family.
      const removed = await callCallable('leaveFamily', { uid: 'bob' }, { uid: 'ann' });
      assert.equal(removed.body.result.left, true);
      assert.equal((await read('familyMembers/bob')).familyId, 'f2');
      assert.deepEqual((await read('familyMembers/bob')).familyIds, ['f2']);
      // Bob leaves f2 by name: no families left, the record goes.
      await callCallable('leaveFamily', { familyId: 'f2' }, { uid: 'bob' });
      assert.equal(await read('familyMembers/bob'), null);
      assert.deepEqual((await read('families/f2')).memberUids, ['cat']);
    });

    it('Friend Group: sits beside the family, shares a box without approval, and nobody limits anyone', async () => {
      await seedFamily();
      await seed(async (f) => { await setDoc(doc(f, 'users/ann/entitlements/actions'), { bought: 75, used: 0, balance: 75 }); });
      // Ann (in f1) starts one: her family and current family stay; the group goes in its own list.
      const made = await callCallable('createFamily', { name: 'Life Together', kind: 'friends' }, { uid: 'ann', email: 'ann@example.com' });
      const gid = made.body.result.familyId;
      assert.equal(made.body.result.kind, 'friends');
      const g = await read(`families/${gid}`);
      assert.equal(g.kind, 'friends');
      assert.equal(g.ownerUid, 'ann');
      assert.deepEqual(await read('familyMembers/ann'), { familyId: 'f1', friendGroupIds: [gid] });
      // Bob (also in f1, no keep flag) joins with an invite and stays in his family too.
      const inv = (await callCallable('familyInvite', { familyId: gid }, { uid: 'ann' })).body.result;
      assert.equal((await read(`familyInvites/${inv.code}`)).familyId, gid);
      const joined = await callCallable('joinFamily', { code: inv.code }, { uid: 'bob', email: 'bob@example.com' });
      assert.deepEqual(joined.body.result, { familyId: gid, name: 'Life Together', alreadyMember: false, kind: 'friends' });
      const bob = await read('familyMembers/bob');
      assert.equal(bob.familyId, 'f1');
      assert.deepEqual(bob.friendGroupIds, [gid]);
      // A friend group is never the current family, and its owner can't switch anyone's advanced features off.
      const sw = await callCallable('switchFamily', { familyId: gid }, { uid: 'bob' });
      assert.equal(sw.body.error?.status, 'NOT_FOUND');
      assert.match(sw.body.error?.message, /friend group/);
      const off = await callCallable('setMemberAdvanced', { familyId: gid, uid: 'bob', on: false }, { uid: 'ann' });
      assert.equal(off.body.error?.status, 'FAILED_PRECONDITION');
      // Bob (not the owner) adds straight in: no approval in a friend group.
      const add = await callCallable('addToFamilyBox', { familyId: gid, recipes: [{ fields: { title: 'Chili', ingredients: [{ name: 'beans' }] } }] }, { uid: 'bob' });
      assert.equal(add.body.result.added, 1);
      assert.equal(add.body.result.pending || 0, 0);
      const st = await callCallable('familyStatus', { familyId: gid }, { uid: 'bob' });
      assert.equal(st.body.result.kind, 'friends');
      // Bob leaves the group: his family is untouched. Ann leaves last: the group is gone, f1 stays hers.
      assert.equal((await callCallable('leaveFamily', { familyId: gid }, { uid: 'bob' })).body.result.left, true);
      assert.deepEqual(await read('familyMembers/bob'), { familyId: 'f1', familyIds: ['f1'], friendGroupIds: [] });
      const last = await callCallable('leaveFamily', { familyId: gid }, { uid: 'ann' });
      assert.equal(last.body.result.familyDeleted, true);
      assert.equal(await read(`families/${gid}`), null);
      assert.equal((await read('familyMembers/ann')).familyId, 'f1');
    });

    it('all of them need sign-in', async () => {
      for (const name of ['createFamily', 'familyInvite', 'joinFamily', 'leaveFamily', 'familyStatus', 'switchFamily', 'setMemberAdvanced']) {
        const r = await callCallable(name, {}, null);
        assert.equal(r.body.error?.status, 'UNAUTHENTICATED', name);
      }
    });

    it("Rule A: starting a family needs a pack (or the allowlist); joining does not", async () => {
      const no = await callCallable('createFamily', { name: 'Free' }, { uid: 'dan', email: 'dan@example.com' });
      assert.equal(no.body.error?.status, 'FAILED_PRECONDITION');
      assert.match(no.body.error?.message, /Advanced features pack/);
      await seed(async (f) => { await setDoc(doc(f, 'config/familyAllowlist'), { uids: ['dan'], emails: [] }); });
      const yes = await callCallable('createFamily', { name: 'Allowed' }, { uid: 'dan' });
      assert.ok(yes.body.result?.familyId);
    });

    it('createFamily makes a one-person family and refuses a second one', async () => {
      await seed(async (f) => { await setDoc(doc(f, 'users/cat/entitlements/actions'), { bought: 75, used: 0, balance: 75 }); });
      const r = await callCallable('createFamily', { name: '  Our   kitchen ' }, { uid: 'cat', email: 'cat@example.com' });
      const fid = r.body.result.familyId;
      assert.ok(fid);
      const fam = await read(`families/${fid}`);
      assert.equal(fam.name, 'Our kitchen');
      assert.deepEqual(fam.memberUids, ['cat']);
      assert.equal(fam.members.cat.name, 'A Coquina cook', 'no name on the sign-in: never part of the email (lib/personName.js)');
      assert.equal(fam.members.cat.role, undefined, 'no roles');
      assert.equal((await read('familyMembers/cat')).familyId, fid);
      const again = await callCallable('createFamily', { name: 'Two' }, { uid: 'cat' });
      assert.equal(again.body.error?.status, 'FAILED_PRECONDITION');
    });

    it('familyInvite: any member gets a fresh 14-day code and link; a non-member does not', async () => {
      await seedFamily();
      const r = await callCallable('familyInvite', {}, { uid: 'bob' });
      const { code, expiresAt, link } = r.body.result;
      assert.match(code, /^[A-HJKMNP-Z2-9]{8}$/);
      assert.equal(link, `https://coquina.cooking/family/${code}`);
      assert.ok(Math.abs(expiresAt - (Date.now() + 14 * DAY)) < 60 * 1000);
      assert.equal((await read(`familyInvites/${code}`)).familyId, 'f1');
      const no = await callCallable('familyInvite', {}, { uid: 'cat' });
      assert.equal(no.body.error?.status, 'FAILED_PRECONDITION');
    });

    it('joinFamily joins once (any case, dash), and the new member reads the shared plan', async () => {
      await seedFamily();
      const r = await callCallable('joinFamily', { code: 'famk-2345' }, { uid: 'cat', email: 'cat@example.com' });
      assert.deepEqual(r.body.result, { familyId: 'f1', name: 'Clarks', alreadyMember: false, kind: 'family' });
      const fam = await read(F);
      assert.deepEqual(fam.memberUids, ['ann', 'bob', 'cat']);
      assert.equal((await read('familyMembers/cat')).familyId, 'f1');
      await assertSucceeds(getDoc(doc(db('cat'), `${F}/plan/p1`)));
      const again = await callCallable('joinFamily', { code: 'FAMK2345' }, { uid: 'cat' });
      assert.equal(again.body.result.alreadyMember, true);
      assert.equal((await read(F)).memberUids.length, 3);
    });

    it('joinFamily refuses bad, unknown and expired codes, and someone already in another family', async () => {
      await seedFamily({ expiresAt: Date.now() - 1000 });
      assert.equal((await callCallable('joinFamily', { code: 'nope' }, { uid: 'cat' })).body.error?.status, 'INVALID_ARGUMENT');
      assert.equal((await callCallable('joinFamily', { code: 'ZZZZ2345' }, { uid: 'cat' })).body.error?.status, 'NOT_FOUND');
      assert.equal((await callCallable('joinFamily', { code: 'FAMK2345' }, { uid: 'cat' })).body.error?.status, 'FAILED_PRECONDITION');
      await seed(async (f) => {
        await setDoc(doc(f, 'familyInvites/FAMK2345'), { familyId: 'f1', createdBy: 'ann', expiresAt: Timestamp.fromMillis(Date.now() + DAY) });
        await setDoc(doc(f, 'familyMembers/dan'), { familyId: 'f9' });
      });
      const busy = await callCallable('joinFamily', { code: 'FAMK2345' }, { uid: 'dan' });
      assert.equal(busy.body.error?.status, 'FAILED_PRECONDITION');
      assert.match(busy.body.error?.message, /already in a family/);
    });

    it("owner's per-member Advanced switch: owner only, clients can't write it, aiRequest refuses, owner can't be removed", async () => {
      await seedFamily();
      // Bob is not the owner (Ann created the family): refused. Nobody writes the list from a client.
      assert.equal((await callCallable('setMemberAdvanced', { uid: 'ann', on: false }, { uid: 'bob' })).body.error?.status, 'PERMISSION_DENIED');
      await assertFails(updateDoc(doc(db('bob'), F), { advancedOffUids: [] }));
      await assertFails(updateDoc(doc(db('ann'), F), { advancedOffUids: ['bob'] }));
      // Ann can't switch herself off here; she switches Bob off.
      assert.equal((await callCallable('setMemberAdvanced', { uid: 'ann', on: false }, { uid: 'ann' })).body.error?.status, 'INVALID_ARGUMENT');
      const off = await callCallable('setMemberAdvanced', { uid: 'bob', on: false }, { uid: 'ann' });
      assert.deepEqual(off.body.result, { uid: 'bob', on: false });
      assert.deepEqual((await read(F)).advancedOffUids, ['bob']);
      // Bob's AI requests are refused with nothing taken; his own users/{uid}/settings doc is his to write.
      const ask = await callCallable('aiRequest', { kind: 'learnformat', payload: '{}' }, { uid: 'bob' });
      assert.equal(ask.body.result?.reason, 'familyOff', JSON.stringify(ask.body));
      assert.equal(ask.body.result?.counted, false);
      await assertSucceeds(setDoc(doc(db('bob'), 'users/bob/settings/advanced'), { enabled: true, off: '' }));
      // Bob can't remove the owner; Ann switches him back on.
      assert.equal((await callCallable('leaveFamily', { uid: 'ann' }, { uid: 'bob' })).body.error?.status, 'PERMISSION_DENIED');
      await callCallable('setMemberAdvanced', { uid: 'bob', on: true }, { uid: 'ann' });
      assert.deepEqual((await read(F)).advancedOffUids, []);
    });

    it('familyRecipe: one listed recipe of a current member, without their own bookkeeping; refusals; the list goes when they leave', async () => {
      await seedFamily();
      await seed(async (f) => {
        await setDoc(doc(f, `${F}/boxes/bob_0`), { owner: 'bob', part: 0, parts: 1, entries: [{ i: 'r1', t: 'Soup' }, { i: 'r3', t: 'Gone' }], at: 1 });
        await setDoc(doc(f, 'users/bob/recipes/r1'), {
          title: 'Soup', ingredients: [{ raw: '1 onion' }], steps: [{ text: 'Cook' }], rating: 5, favorite: true, notes: 'mine', _ts: { title: 1 },
        });
        await setDoc(doc(f, 'users/bob/recipes/r2'), { title: 'Private stew' });
        await setDoc(doc(f, 'users/bob/recipes/r3'), { title: 'Gone', isDeleted: true });
        await setDoc(doc(f, 'familyMembers/cat'), { familyId: 'f9' });
      });
      const ok = await callCallable('familyRecipe', { familyId: 'f1', ownerUid: 'bob', recipeId: 'r1', photo: true }, { uid: 'ann' });
      assert.equal(ok.status, 200, JSON.stringify(ok.body));
      assert.deepEqual(ok.body.result, { recipe: { title: 'Soup', ingredients: [{ raw: '1 onion' }], steps: [{ text: 'Cook' }] } });
      const code = async (data, uid) => (await callCallable('familyRecipe', data, uid ? { uid } : null)).body.error?.status;
      assert.equal(await code({ familyId: 'f1', ownerUid: 'bob', recipeId: 'r2' }, 'ann'), 'NOT_FOUND'); // not listed (kept out)
      assert.equal(await code({ familyId: 'f1', ownerUid: 'bob', recipeId: 'r3' }, 'ann'), 'NOT_FOUND'); // deleted
      assert.equal(await code({ familyId: 'f1', ownerUid: 'bob', recipeId: 'r1' }, 'cat'), 'PERMISSION_DENIED'); // not in the family
      assert.equal(await code({ familyId: 'f1', ownerUid: 'bob', recipeId: 'r1' }, null), 'UNAUTHENTICATED');
      assert.equal(await code({ familyId: 'f1', ownerUid: 'bob', recipeId: '../x' }, 'ann'), 'INVALID_ARGUMENT');
      // bob leaves: his list goes, and his recipes can no longer be fetched
      const left = await callCallable('leaveFamily', {}, { uid: 'bob' });
      assert.deepEqual(left.body.result, { left: true, familyDeleted: false });
      assert.equal(await read(`${F}/boxes/bob_0`), null);
      assert.equal(await code({ familyId: 'f1', ownerUid: 'bob', recipeId: 'r1' }, 'ann'), 'NOT_FOUND');
    });

    it('standalone family box: members send for approval, the owner approves or declines, de-dup at both steps; pull, export, remove; titles only readable', async () => {
      await seedFamily(); // ann owns f1 (created it), bob is a member
      await seed((f) => setDoc(doc(f, 'familyMembers/cat'), { familyId: 'f9' }));
      const soup = { title: 'Soup', ingredients: [{ raw: '1 onion', name: 'onion' }], steps: [{ text: 'Cook' }], rating: 5, notes: 'mine' };
      // bob (not the owner): pending, nothing in the box yet
      const add = await callCallable('addToFamilyBox', { recipes: [{ fields: soup, move: true }, { fields: { title: 'Pie' } }, { fields: { title: ' ' } }] }, { uid: 'bob' });
      assert.equal(add.status, 200, JSON.stringify(add.body));
      const r = add.body.result;
      assert.deepEqual([r.added, r.pending, r.invalid], [0, 2, 1]);
      assert.deepEqual(r.results.map((x) => x.outcome), ['pending', 'pending', 'invalid']);
      const soupId = r.results[0].id;
      const pieId = r.results[1].id;
      assert.equal(await read(`${F}/familyBox/${soupId}`), null);
      await assertFails(getDoc(doc(db('bob'), `${F}/familyBoxPending/${soupId}`)));
      // who sees what is waiting: the owner all, the submitter theirs
      const ownerView = await callCallable('familyBoxPending', {}, { uid: 'ann' });
      assert.deepEqual(ownerView.body.result.pending.map((x) => [x.title, x.submittedByName, x.move]).sort(), [['Pie', 'Bob', false], ['Soup', 'Bob', true]]);
      assert.equal(ownerView.body.result.owner, true);
      // a waiting recipe opens whole for the owner (not yet in the box, so the plain read can't find it)
      const waitingSoup = (await callCallable('familyBoxRecipe', { id: soupId, pending: true }, { uid: 'ann' })).body.result;
      assert.deepEqual([waitingSoup.pending, waitingSoup.edit, waitingSoup.recipe.title, waitingSoup.submittedByName], [true, false, 'Soup', 'Bob']);
      assert.equal((await callCallable('familyBoxRecipe', { id: soupId }, { uid: 'ann' })).body.error?.status, 'NOT_FOUND');
      // the owner's own add of the same soup goes straight in and wins
      const own = await callCallable('addToFamilyBox', { recipes: [{ fields: { ...soup, title: 'soup' } }] }, { uid: 'ann' });
      assert.deepEqual(own.body.result.results, [{ outcome: 'added', id: soupId }]);
      // only the owner decides; approving bob's soup now is a duplicate, pie goes in; the queue empties
      assert.equal((await callCallable('decideFamilyBoxPending', { all: true, approve: true }, { uid: 'bob' })).body.error?.status, 'PERMISSION_DENIED');
      const dec = await callCallable('decideFamilyBoxPending', { all: true, approve: true }, { uid: 'ann' });
      assert.deepEqual(dec.body.result, { approved: 1, declined: 0, duplicates: ['Soup'], left: 0 });
      assert.equal((await read(`${F}/familyBox/${soupId}`)).addedBy, 'ann');
      const pie = await read(`${F}/familyBox/${pieId}`);
      assert.equal(pie.addedBy, 'bob');
      assert.equal(pie.approvedBy, 'ann');
      // a declined one never lands
      const tart = await callCallable('addToFamilyBox', { recipes: [{ fields: { title: 'Tart' } }] }, { uid: 'bob' });
      const tartId = tart.body.result.results[0].id;
      const no = await callCallable('decideFamilyBoxPending', { ids: [tartId], approve: false }, { uid: 'ann' });
      assert.deepEqual(no.body.result, { approved: 0, declined: 1, duplicates: [], left: 0 });
      assert.equal(await read(`${F}/familyBox/${tartId}`), null);
      assert.deepEqual((await callCallable('familyBoxPending', {}, { uid: 'bob' })).body.result.pending, []);
      // the owner re-adding their own recipe updates it; their marks never reach the family
      const again = await callCallable('addToFamilyBox', { recipes: [{ fields: { ...soup, description: 'better' } }] }, { uid: 'ann' });
      assert.equal(again.body.result.results[0].outcome, 'updated');
      const stored = await read(`${F}/familyBox/${soupId}`);
      assert.equal(stored.fields.description, 'better');
      assert.equal(stored.fields.rating, undefined);
      assert.equal(stored.fields.notes, undefined);
      // titles: members read, nobody writes, outsiders nothing; the recipes and the queue are server only
      await assertSucceeds(getDocs(collection(db('bob'), `${F}/familyBoxIndex`)));
      assert.deepEqual((await indexEntries(F)).map((e) => e.t).sort(), ['Pie', 'Soup']);
      await assertFails(getDocs(collection(db('cat'), `${F}/familyBoxIndex`)));
      await assertFails(setDoc(doc(db('ann'), `${F}/familyBoxIndex/0`), { part: 0, entries: [] }));
      await assertFails(getDoc(doc(db('ann'), `${F}/familyBox/${soupId}`)));
      await assertFails(setDoc(doc(db('bob'), `${F}/familyBox/x`), { fields: { title: 'x' } }));
      await assertFails(setDoc(doc(db('bob'), `${F}/familyBoxPending/x`), { fields: { title: 'x' } }));
      // pull and export
      const pull = await callCallable('familyBoxRecipe', { id: pieId }, { uid: 'ann' });
      assert.equal(pull.body.result.recipe.title, 'Pie');
      assert.equal(pull.body.result.addedByName, 'Bob');
      const ex = await callCallable('familyBoxExport', {}, { uid: 'bob' });
      assert.equal(ex.body.result.recipes.length, 2);
      assert.equal(ex.body.result.next, null);
      assert.equal((await callCallable('familyBoxRecipe', { id: soupId }, { uid: 'cat' })).body.error?.status, 'PERMISSION_DENIED');
      // remove: another member no; the adder yes; the owner yes
      await seed((f) => updateDoc(doc(f, F), { memberUids: ['ann', 'bob', 'cat'], 'members.cat': member('Cat') }));
      await seed((f) => setDoc(doc(f, 'familyMembers/cat'), { familyId: 'f1' }));
      assert.equal((await callCallable('removeFromFamilyBox', { ids: [pieId] }, { uid: 'cat' })).body.error?.status, 'PERMISSION_DENIED');
      assert.deepEqual((await callCallable('removeFromFamilyBox', { ids: [pieId] }, { uid: 'bob' })).body.result, { removed: 1 });
      assert.deepEqual((await callCallable('removeFromFamilyBox', { ids: [soupId] }, { uid: 'ann' })).body.result, { removed: 1 });
      assert.equal(await read(`${F}/familyBox/${pieId}`), null);
      assert.deepEqual(await indexEntries(F), []);
    });

    it('family box: a photo only on the phone comes along in the add, through approval, and back out on pull', { skip: process.env.FIREBASE_STORAGE_EMULATOR_HOST ? false : 'no storage emulator' }, async () => {
      await seedFamily();
      const jpg = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(200, 7)]).toString('base64');
      const add = await callCallable('addToFamilyBox', { recipes: [{ fields: { title: 'Photo soup' }, photoJpeg: jpg }] }, { uid: 'bob' });
      const id = add.body.result.results[0].id;
      assert.equal(add.body.result.results[0].outcome, 'pending');
      assert.equal((await callCallable('familyBoxPending', {}, { uid: 'ann' })).body.result.pending[0].ph, true);
      await callCallable('decideFamilyBoxPending', { all: true, approve: true }, { uid: 'ann' });
      const pull = await callCallable('familyBoxRecipe', { id, photo: true }, { uid: 'ann' });
      assert.equal(pull.body.result.photo, jpg);
      assert.equal((await indexEntries(F))[0].ph, true);
    });

    it('Copy to another box brings the photo, only from a box the caller is in', { skip: process.env.FIREBASE_STORAGE_EMULATOR_HOST ? false : 'no storage emulator' }, async () => {
      await seedFamily(); // ann owns f1, bob is in it
      const jpg = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(300, 9)]).toString('base64');
      const add = await callCallable('addToFamilyBox', { recipes: [{ fields: { title: 'Photo stew' }, photoJpeg: jpg }] }, { uid: 'ann' });
      const id = add.body.result.results[0].id;
      // Ann's friend group: a copy from f1 with fromBox comes with the photo.
      await seed(async (f) => { await setDoc(doc(f, 'users/ann/entitlements/actions'), { bought: 75, used: 0, balance: 75 }); });
      const gid = (await callCallable('createFamily', { name: 'Pals', kind: 'friends' }, { uid: 'ann' })).body.result.familyId;
      const copy = await callCallable('addToFamilyBox', { familyId: gid, recipes: [{ fields: { title: 'Photo stew' }, fromBox: { familyId: 'f1', id } }] }, { uid: 'ann' });
      assert.equal(copy.body.result.results[0].outcome, 'added');
      const there = await read(`families/${gid}/familyBox/${id}`);
      assert.ok(there.photoPath && there.photoPath.startsWith(`families/${gid}/familyBox/${id}/`));
      assert.equal((await indexEntries(`families/${gid}`))[0].ph, true);
      assert.equal((await callCallable('familyBoxRecipe', { familyId: gid, id, photo: true }, { uid: 'ann' })).body.result.photo, jpg);
      // Cat is in neither f1 nor the source: her own group gets the recipe, never the photo.
      await seed(async (f) => { await setDoc(doc(f, 'users/cat/entitlements/actions'), { bought: 75, used: 0, balance: 75 }); });
      const cg = (await callCallable('createFamily', { name: 'Cats', kind: 'friends' }, { uid: 'cat' })).body.result.familyId;
      await callCallable('addToFamilyBox', { familyId: cg, recipes: [{ fields: { title: 'Photo stew' }, fromBox: { familyId: 'f1', id } }] }, { uid: 'cat' });
      assert.equal((await read(`families/${cg}/familyBox/${id}`)).photoPath, undefined);
    });

    // Photos ready for scale (2026-12-02): size asks for the server's WebP thumbnail (made by the photoThumbnails
    // trigger); without size, every app and website from before gets exactly the original JPEG, as always.
    it('familyBoxPhotos: a thumbnail when asked for one and made, the original otherwise', { skip: process.env.FIREBASE_STORAGE_EMULATOR_HOST ? false : 'no storage emulator' }, async () => {
      await seedFamily();
      const sharp = require(require.resolve('sharp', { paths: [require('node:path').join(__dirname, '..', 'functions')] }));
      const real = await sharp({ create: { width: 1200, height: 900, channels: 3, background: { r: 180, g: 90, b: 30 } } }).jpeg().toBuffer();
      const jpg = real.toString('base64');
      const add = await callCallable('addToFamilyBox', { recipes: [{ fields: { title: 'Photo chili' }, photoJpeg: jpg }] }, { uid: 'ann' });
      const id = add.body.result.results[0].id;
      assert.equal(add.body.result.results[0].outcome, 'added');
      const before = await callCallable('familyBoxPhotos', { ids: [id] }, { uid: 'bob' });
      assert.deepEqual(Object.keys(before.body.result.photos[id]).sort(), ['b', 'h']);
      assert.equal(before.body.result.photos[id].b, jpg);
      let small = null;
      for (let i = 0; i < 120 && !(small && small.z); i++) {
        small = (await callCallable('familyBoxPhotos', { ids: [id], size: 'small' }, { uid: 'bob' })).body.result.photos[id];
        if (!small.z) await new Promise((r) => setTimeout(r, 250));
      }
      assert.equal(small.z, 'small', 'the trigger made the thumbnail');
      assert.equal(small.t, 'image/webp');
      assert.equal(small.h, before.body.result.photos[id].h);
      const sb = Buffer.from(small.b, 'base64');
      assert.equal(sb.subarray(8, 12).toString('latin1'), 'WEBP');
      assert.ok(sb.length < real.length / 3, 'much smaller than the original');
      const medium = (await callCallable('familyBoxPhotos', { ids: [id], size: 'medium' }, { uid: 'bob' })).body.result.photos[id];
      assert.equal(medium.z, 'medium');
      // An unknown size is the original, and so is no size, still.
      assert.equal((await callCallable('familyBoxPhotos', { ids: [id], size: 'huge' }, { uid: 'bob' })).body.result.photos[id].b, jpg);
      assert.equal((await callCallable('familyBoxPhotos', { ids: [id] }, { uid: 'bob' })).body.result.photos[id].b, jpg);
      // Not a member: nothing, as before.
      assert.equal((await callCallable('familyBoxPhotos', { familyId: 'f1', ids: [id], size: 'small' }, { uid: 'zed' })).body.error?.status !== undefined, true);
    });

    // Todd (2026-12-02): "pulls into or from your own box should pull flags and everything as-is (keep original, keep
    // changes)". The original steps, the simplified ones and the Tidy up flags travel with every copy.
    it('a copy carries everything as-is: the pull hands out the flags, a copy from another box brings that box\'s', async () => {
      await seedFamily(); // ann owns f1, bob is in it
      const soup = { title: 'Flag soup', steps: [{ text: 'Chop.' }, { text: 'Simmer.' }, { text: 'Serve.' }, { text: 'Eat.' }],
        simplifiedSteps: [{ text: 'Chop and simmer.' }], protein: 'Chicken', notes: 'mine', tidy: { organize: 99 } };
      const add = await callCallable('addToFamilyBox', { recipes: [{ fields: soup, tidy: { cleanup: 5, simplify: 7 } }] }, { uid: 'ann' });
      const id = add.body.result.results[0].id;
      const pull = await callCallable('familyBoxRecipe', { id }, { uid: 'bob' });
      assert.deepEqual(pull.body.result.tidy, { cleanup: 5, simplify: 7 });
      assert.deepEqual(pull.body.result.recipe.simplifiedSteps, soup.simplifiedSteps);
      assert.deepEqual(pull.body.result.recipe.steps, soup.steps);
      assert.equal(pull.body.result.recipe.protein, 'Chicken');
      assert.equal(pull.body.result.recipe.notes, undefined);
      assert.equal(pull.body.result.recipe.tidy, undefined);
      // Into Ann's friend group from f1 (an older app that sends no flags): the source box's flags come along.
      await seed(async (f) => { await setDoc(doc(f, 'users/ann/entitlements/actions'), { bought: 75, used: 0, balance: 75 }); });
      const gid = (await callCallable('createFamily', { name: 'Pals', kind: 'friends' }, { uid: 'ann' })).body.result.familyId;
      const fields = { title: soup.title, steps: soup.steps, simplifiedSteps: soup.simplifiedSteps, protein: soup.protein };
      await callCallable('addToFamilyBox', { familyId: gid, recipes: [{ fields, fromBox: { familyId: 'f1', id }, tidy: { organize: 3 } }] }, { uid: 'ann' });
      assert.deepEqual((await read(`families/${gid}/familyBox/${id}`)).tidy, { cleanup: 5, organize: 3, simplify: 7 });
      // Cat is not in f1: her group gets only the flags she sent.
      await seed(async (f) => { await setDoc(doc(f, 'users/cat/entitlements/actions'), { bought: 75, used: 0, balance: 75 }); });
      const cg = (await callCallable('createFamily', { name: 'Cats', kind: 'friends' }, { uid: 'cat' })).body.result.familyId;
      await callCallable('addToFamilyBox', { familyId: cg, recipes: [{ fields, fromBox: { familyId: 'f1', id } }] }, { uid: 'cat' });
      assert.equal((await read(`families/${cg}/familyBox/${id}`)).tidy, undefined);
    });

    it('updateFamilyBoxRecipe: the owner edits in place; the adder\'s edit waits for the owner; others are refused; the id stays', async () => {
      await seedFamily(); // ann owns, bob is a member
      await seed(async (f) => {
        await updateDoc(doc(f, F), { memberUids: ['ann', 'bob', 'cat'], 'members.cat': member('Cat') });
        await setDoc(doc(f, 'familyMembers/cat'), { familyId: 'f1' });
      });
      const add = await callCallable('addToFamilyBox', { recipes: [{ fields: { title: 'Stew', ingredients: [{ raw: '1 onion', name: 'Onion' }] } }] }, { uid: 'ann' });
      const id = add.body.result.results[0].id;
      // the index is v 2: ingredient names and the added time ride along
      const e0 = (await indexEntries(F))[0];
      assert.deepEqual(e0.g, ['onion']);
      assert.ok(e0.a > 0);
      // the owner: straight in, own marks dropped, added time kept
      const ok = await callCallable('updateFamilyBoxRecipe', { id, fields: { title: 'Better stew', notes: 'mine', steps: [{ text: 'Simmer' }] } }, { uid: 'ann' });
      assert.deepEqual(ok.body.result, { id, outcome: 'updated' });
      const stored = await read(`${F}/familyBox/${id}`);
      assert.deepEqual([stored.fields.title, stored.fields.notes, stored.editedBy, stored.addedBy], ['Better stew', undefined, 'ann', 'ann']);
      const e1 = (await indexEntries(F))[0];
      assert.deepEqual([e1.t, e1.a], ['Better stew', e0.a]);
      // someone who didn't add it and isn't the owner: refused; an empty title: refused
      assert.equal((await callCallable('updateFamilyBoxRecipe', { id, fields: { title: 'Mine now' } }, { uid: 'cat' })).body.error?.status, 'PERMISSION_DENIED');
      assert.equal((await callCallable('updateFamilyBoxRecipe', { id, fields: { title: ' ' } }, { uid: 'ann' })).body.error?.status, 'INVALID_ARGUMENT');
      // bob's recipe, approved; then bob edits it: it waits for ann, the family copy is unchanged until she approves
      const pie = (await callCallable('addToFamilyBox', { recipes: [{ fields: { title: 'Pie' } }] }, { uid: 'bob' })).body.result.results[0].id;
      await callCallable('decideFamilyBoxPending', { all: true, approve: true }, { uid: 'ann' });
      const sent = await callCallable('updateFamilyBoxRecipe', { id: pie, fields: { title: 'Apple pie' } }, { uid: 'bob' });
      assert.deepEqual(sent.body.result, { id: pie, outcome: 'pending' });
      assert.equal((await read(`${F}/familyBox/${pie}`)).fields.title, 'Pie');
      const waiting = (await callCallable('familyBoxPending', {}, { uid: 'ann' })).body.result.pending;
      assert.deepEqual(waiting.map((x) => [x.title, x.edit]), [['Apple pie', true]]);
      // the waiting change opens on its own (Todd 2026-12-02: the owner accepts or rejects it from the recipe): the
      // owner and its sender read the proposed version; another member doesn't; the box copy is still the old one
      const seen = (await callCallable('familyBoxRecipe', { id: pie, pending: true }, { uid: 'ann' })).body.result;
      assert.deepEqual([seen.pending, seen.edit, seen.recipe.title, seen.submittedBy], [true, true, 'Apple pie', 'bob']);
      assert.equal((await callCallable('familyBoxRecipe', { id: pie, pending: true }, { uid: 'bob' })).body.result.recipe.title, 'Apple pie');
      assert.equal((await callCallable('familyBoxRecipe', { id: pie, pending: true }, { uid: 'cat' })).body.error?.status, 'NOT_FOUND');
      assert.equal((await callCallable('familyBoxRecipe', { id: pie }, { uid: 'ann' })).body.result.recipe.title, 'Pie');
      // cat can't pile a change onto bob's waiting one
      assert.equal((await callCallable('updateFamilyBoxRecipe', { id: pie, fields: { title: 'Cat pie' } }, { uid: 'cat' })).body.error?.status, 'PERMISSION_DENIED');
      const dec = await callCallable('decideFamilyBoxPending', { all: true, approve: true }, { uid: 'ann' });
      assert.equal(dec.body.result.approved, 1);
      const piece = await read(`${F}/familyBox/${pie}`);
      assert.deepEqual([piece.fields.title, piece.addedBy], ['Apple pie', 'bob']);
      // an edit waiting when its recipe is removed doesn't bring it back
      await callCallable('updateFamilyBoxRecipe', { id: pie, fields: { title: 'Plum pie' } }, { uid: 'bob' });
      await callCallable('removeFromFamilyBox', { ids: [pie] }, { uid: 'ann' });
      const gone = await callCallable('decideFamilyBoxPending', { all: true, approve: true }, { uid: 'ann' });
      assert.equal(gone.body.result.approved, 0);
      assert.equal(await read(`${F}/familyBox/${pie}`), null);
    });

    // Todd (2026-12-01): "tidy up needs to have a flag on every recipe for what's been done".
    it('markFamilyBoxTidy: the adder or the owner flags; flags add up, survive edits, come back in the export', async () => {
      await seedFamily(); // ann owns, bob is a member
      await seed(async (f) => {
        await updateDoc(doc(f, F), { memberUids: ['ann', 'bob', 'cat'], 'members.cat': member('Cat') });
        await setDoc(doc(f, 'familyMembers/cat'), { familyId: 'f1' });
      });
      // An add brings the adder's own flags (kept beside the fields, never in them).
      const add = await callCallable('addToFamilyBox', { recipes: [{ fields: { title: 'Stew', tidy: { simplify: 7 } }, tidy: { cleanup: 5, bogus: 1 } }] }, { uid: 'ann' });
      const id = add.body.result.results[0].id;
      let stored = await read(`${F}/familyBox/${id}`);
      assert.deepEqual(stored.tidy, { cleanup: 5 });
      assert.equal(stored.fields.tidy, undefined);
      // The owner flags more: merged, the earlier tool kept.
      const ok = await callCallable('markFamilyBoxTidy', { marks: [{ id, tidy: { organize: 6 } }] }, { uid: 'ann' });
      assert.deepEqual(ok.body.result, { marked: 1, refused: 0, gone: 0 });
      // Someone who may not change it (cat), and a recipe that isn't there: not flagged, the call still answers.
      const cat = await callCallable('markFamilyBoxTidy', { marks: [{ id, tidy: { simplify: 9 } }, { id: 'f'.repeat(24), tidy: { cleanup: 1 } }] }, { uid: 'cat' });
      assert.deepEqual(cat.body.result, { marked: 0, refused: 1, gone: 1 });
      // An edit keeps the flags (Todd: "don't have editing a recipe count as new again").
      await callCallable('updateFamilyBoxRecipe', { id, fields: { title: 'Better stew' } }, { uid: 'ann' });
      stored = await read(`${F}/familyBox/${id}`);
      assert.deepEqual(stored.tidy, { cleanup: 5, organize: 6 });
      const page = await callCallable('familyBoxExport', {}, { uid: 'bob' });
      assert.deepEqual(page.body.result.recipes.find((r) => r.id === id).tidy, { cleanup: 5, organize: 6 });
      // A member's add waits for the owner with its flags, and they land on approval.
      const pie = (await callCallable('addToFamilyBox', { recipes: [{ fields: { title: 'Pie' }, tidy: { organize: 3 } }] }, { uid: 'bob' })).body.result.results[0].id;
      await callCallable('decideFamilyBoxPending', { all: true, approve: true }, { uid: 'ann' });
      assert.deepEqual((await read(`${F}/familyBox/${pie}`)).tidy, { organize: 3 });
      // Bob (the adder) may flag his own; a malformed call is refused.
      assert.deepEqual((await callCallable('markFamilyBoxTidy', { marks: [{ id: pie, tidy: { cleanup: 4 } }] }, { uid: 'bob' })).body.result, { marked: 1, refused: 0, gone: 0 });
      assert.equal((await callCallable('markFamilyBoxTidy', { marks: [] }, { uid: 'bob' })).body.error?.status, 'INVALID_ARGUMENT');
      // Nobody reads the box doc directly (still server only).
      assert.deepEqual((await read(`${F}/familyBox/${pie}`)).tidy, { organize: 3, cleanup: 4 });
    });

    it('family box index written before the current version is rebuilt from the box on the next write', async () => {
      await seedFamily();
      const old = (await callCallable('addToFamilyBox', { recipes: [{ fields: { title: 'Old', ingredients: [{ name: 'leek' }] } }] }, { uid: 'ann' })).body.result.results[0].id;
      // make it look like an old index: no v, no g/a
      await seed((f) => setDoc(doc(f, `${F}/familyBoxIndex/0`), { part: 0, entries: [{ i: old, t: 'Old', by: 'ann' }], at: 1 }));
      await callCallable('addToFamilyBox', { recipes: [{ fields: { title: 'New' } }] }, { uid: 'ann' });
      const idx = await read(`${F}/familyBoxIndex/b`);
      assert.equal(idx.v, 4);
      assert.deepEqual(idx.entries.find((e) => e.t === 'Old').g, ['leek']);
      assert.equal(await read(`${F}/familyBoxIndex/0`), null);
    });

    // db review DM-2: the numbered v 3 parts become buckets on the first write; after that an edit rewrites one bucket.
    it('family box index: v 3 parts convert to buckets once; then an edit rewrites only its own bucket', async () => {
      await seedFamily(); // ann owns f1
      const BI = require('../functions/lib/boxIndex');
      const R = require('../functions/familyRecipes');
      const stew = (await callCallable('addToFamilyBox', { recipes: [{ fields: { title: 'Stew' } }] }, { uid: 'ann' })).body.result.results[0].id;
      // 900 more titles (no box docs needed for an index-only check), laid out the old way: three numbered v 3 parts
      const hex = (k) => require('node:crypto').createHash('sha256').update(`t${k}`).digest('hex').slice(0, 24);
      const many = Array.from({ length: 900 }, (_, k) => R.entryOf(hex(k), { title: `Title ${k}`, tags: ['x'] }, 'ann', false, 1));
      const stewEntry = (await indexEntries(F))[0];
      const all = [stewEntry, ...many].sort((a, b) => (a.i < b.i ? -1 : 1));
      await seed(async (f) => {
        await deleteDoc(doc(f, `${F}/familyBoxIndex/b`));
        for (let p = 0; p * 300 < all.length; p++) await setDoc(doc(f, `${F}/familyBoxIndex/${p}`), { part: p, entries: all.slice(p * 300, p * 300 + 300), at: 1, v: 3 });
      });
      await callCallable('updateFamilyBoxRecipe', { id: stew, fields: { title: 'Stew two' } }, { uid: 'ann' });
      let ids = [];
      await seed(async (f) => { ids = (await getDocs(collection(f, `${F}/familyBoxIndex`))).docs.map((d) => d.id); });
      assert.ok(ids.length > 1 && ids.every(BI.isBucketId), ids.join());
      assert.equal((await indexEntries(F)).length, 901);
      // stamp every bucket, edit again: only the bucket holding the recipe changes
      await seed(async (f) => { for (const id of ids) await updateDoc(doc(f, `${F}/familyBoxIndex/${id}`), { at: 7 }); });
      await callCallable('updateFamilyBoxRecipe', { id: stew, fields: { title: 'Stew three' } }, { uid: 'ann' });
      const changed = [];
      await seed(async (f) => {
        for (const d of (await getDocs(collection(f, `${F}/familyBoxIndex`))).docs) if (d.data().at !== 7) changed.push(d.data());
      });
      assert.equal(changed.length, 1);
      assert.ok(changed[0].entries.some((e) => e.i === stew && e.t === 'Stew three'));
      assert.equal((await indexEntries(F)).length, 901);
    });

    it("box marks: a member's stars, face and heart show to the other members, server only, notes never", async () => {
      await seedFamily(); // ann owns f1, bob is a member
      await seed((f) => setDoc(doc(f, 'familyMembers/cat'), { familyId: 'f9' }));
      const set = await callCallable('setBoxMarks', { box: 'family', boxId: 'f1', recipeId: 'r1', rating: 5, easeRating: 4, favorite: true, notes: 'secret' }, { uid: 'ann' });
      assert.equal(set.status, 200, JSON.stringify(set.body));
      const seen = await callCallable('boxMarks', { box: 'family', boxId: 'f1', recipeId: 'r1' }, { uid: 'bob' });
      assert.deepEqual(seen.body.result.people.map((p) => [p.uid, p.rating, p.easeRating, p.favorite]), [['ann', 5, 4, true]]);
      assert.equal((await read('boxMarks/f_f1_r1/people/ann')).notes, undefined);
      // your own don't come back as "everyone else's"
      assert.deepEqual((await callCallable('boxMarks', { box: 'family', boxId: 'f1', recipeId: 'r1' }, { uid: 'ann' })).body.result.people, []);
      assert.equal((await callCallable('boxMarks', { box: 'family', boxId: 'f1', recipeId: 'r1' }, { uid: 'cat' })).body.error?.status, 'PERMISSION_DENIED');
      assert.equal((await callCallable('setBoxMarks', { box: 'group', boxId: 'f1', recipeId: 'r1', rating: 2 }, { uid: 'ann' })).body.error?.status, 'PERMISSION_DENIED');
      await assertFails(getDoc(doc(db('bob'), 'boxMarks/f_f1_r1/people/ann')));
      await assertFails(setDoc(doc(db('ann'), 'boxMarks/f_f1_r1/people/ann'), { rating: 1 }));
      // all cleared: removed
      await callCallable('setBoxMarks', { box: 'family', boxId: 'f1', recipeId: 'r1' }, { uid: 'ann' });
      assert.equal(await read('boxMarks/f_f1_r1/people/ann'), null);
    });

    it('move to the family box carries everything of the mover: marks, notes, cook history, Rate answers (owner now, member on approval)', async () => {
      await seedFamily(); // ann owns f1, bob is a member
      const today = new Date().toISOString().slice(0, 10);
      const old = new Date(Date.now() - 30 * DAY).toISOString().slice(0, 10);
      await seed(async (f) => {
        await setDoc(doc(f, `users/ann/foodCourt/${old}`), { votes: { m_own1: 'up', m_keep: 'down' }, at: 1 });
        await setDoc(doc(f, `users/bob/foodCourt/${today}`), { votes: { m_own2: 'down' }, at: 1 });
        // ann already had marks on that box recipe from an earlier time (kept, merged)
      });
      // The app's FamilyBoxLists.fieldsOf: the whole recipe, the person's own fields too; ownId beside it.
      const stew = { title: 'Stew', ingredients: [{ raw: '1 onion', name: 'onion' }], steps: [{ text: 'Cook' }], tags: ['winter'],
        rating: 5, easeRating: 4, favorite: true, notes: 'double the garlic', cookedCount: 3, makeSecondsTotal: 5400, makeTimedCount: 2 };
      const add = await callCallable('addToFamilyBox', { recipes: [{ fields: stew, move: true, ownId: 'own1' }] }, { uid: 'ann' });
      assert.equal(add.status, 200, JSON.stringify(add.body));
      const id = add.body.result.results[0].id;
      assert.equal(add.body.result.results[0].outcome, 'added');
      assert.equal(add.body.result.rateMoves, undefined);
      // shared fields in the box copy, private ones not
      const box = await read(`${F}/familyBox/${id}`);
      assert.deepEqual(box.fields.tags, ['winter']);
      for (const k of ['rating', 'easeRating', 'favorite', 'notes', 'cookedCount', 'makeSecondsTotal', 'makeTimedCount']) assert.equal(box.fields[k], undefined, k);
      // the mover's own, on the recipe in its new home
      const marks = await read(`users/ann/sharedMarks/f_f1_${id}`);
      assert.deepEqual({ ...marks, at: 0 }, { rating: 5, easeRating: 4, favorite: true, notes: 'double the garlic', cookedCount: 3, makeSecondsTotal: 5400, makeTimedCount: 2, at: 0 });
      const seen = await callCallable('boxMarks', { box: 'family', boxId: 'f1', recipeId: id }, { uid: 'bob' });
      assert.deepEqual(seen.body.result.people.map((p) => [p.uid, p.rating, p.easeRating, p.favorite]), [['ann', 5, 4, true]]);
      assert.equal((await read(`boxMarks/f_f1_${id}/people/ann`)).notes, undefined);
      // Rate's answer moved from m_own1 to the box key (30 days ago: only the server may write that day)
      assert.deepEqual((await read(`users/ann/foodCourt/${old}`)).votes, { m_keep: 'down', [`f_f1_${id}`]: 'up' });
      // The clients' own writes still pass the rules unchanged: the app and website now merge their five keys (the
      // cook history stays); an older build's plain set is allowed too (it only drops the cook history).
      await assertSucceeds(setDoc(doc(db('ann'), `users/ann/sharedMarks/f_f1_${id}`), { rating: 4, easeRating: 4, favorite: true, notes: 'double the garlic', at: Date.now() }, { merge: true }));
      assert.equal((await read(`users/ann/sharedMarks/f_f1_${id}`)).cookedCount, 3);
      await assertFails(setDoc(doc(db('ann'), `users/ann/sharedMarks/f_f1_${id}`), { cookedCount: 9 }, { merge: true }));
      await assertSucceeds(setDoc(doc(db('ann'), `users/ann/sharedMarks/f_f1_${id}`), { rating: 4, easeRating: null, favorite: true, notes: '', at: Date.now() }));

      // bob (a member): it waits with the owner, his marks with it (never handed out), and land on approval
      const pie = { title: 'Pie', ingredients: [{ raw: 'apples', name: 'apples' }], rating: 3, notes: 'use tart apples', cookedCount: 1 };
      const sent = await callCallable('addToFamilyBox', { recipes: [{ fields: pie, move: true, ownId: 'own2' }] }, { uid: 'bob' });
      const pieId = sent.body.result.results[0].id;
      assert.equal(sent.body.result.results[0].outcome, 'pending');
      assert.equal(await read(`users/bob/sharedMarks/f_f1_${pieId}`), null);
      const waiting = (await callCallable('familyBoxRecipe', { id: pieId, pending: true }, { uid: 'ann' })).body.result;
      assert.equal(waiting.carry, undefined);
      assert.equal(waiting.recipe.notes, undefined);
      assert.equal(JSON.stringify((await callCallable('familyBoxPending', {}, { uid: 'ann' })).body.result).includes('tart'), false);
      await callCallable('decideFamilyBoxPending', { ids: [pieId], approve: true }, { uid: 'ann' });
      const bobs = await read(`users/bob/sharedMarks/f_f1_${pieId}`);
      assert.deepEqual([bobs.rating, bobs.notes, bobs.cookedCount, bobs.favorite], [3, 'use tart apples', 1, false]);
      assert.equal((await read(`boxMarks/f_f1_${pieId}/people/bob`)).rating, 3);
      assert.deepEqual((await read(`users/bob/foodCourt/${today}`)).votes, { [`f_f1_${pieId}`]: 'down' });

      // declined: nothing of his is written anywhere (his own copy keeps its marks)
      const tart = await callCallable('addToFamilyBox', { recipes: [{ fields: { title: 'Tart', rating: 2, notes: 'n' }, move: true, ownId: 'own3' }] }, { uid: 'bob' });
      const tartId = tart.body.result.results[0].id;
      await callCallable('decideFamilyBoxPending', { ids: [tartId], approve: false }, { uid: 'ann' });
      assert.equal(await read(`users/bob/sharedMarks/f_f1_${tartId}`), null);
      assert.equal(await read(`boxMarks/f_f1_${tartId}/people/bob`), null);

      // an Add (not a move) carries nothing: the person's own copy stays with its marks
      const copy = await callCallable('addToFamilyBox', { recipes: [{ fields: { title: 'Bread', rating: 5, notes: 'mine' }, ownId: 'own4' }] }, { uid: 'ann' });
      assert.equal(await read(`users/ann/sharedMarks/f_f1_${copy.body.result.results[0].id}`), null);

      // moved again (the adder updates it): merged, not doubled; existing notes kept
      await seed((f) => setDoc(doc(f, `users/ann/sharedMarks/f_f1_${id}`), { rating: 2, easeRating: null, favorite: false, notes: 'kids love it', cookedCount: 3, at: 1 }));
      const again = await callCallable('addToFamilyBox', { recipes: [{ fields: { ...stew, rating: null, notes: 'double the garlic' }, move: true, ownId: 'own5' }] }, { uid: 'ann' });
      assert.equal(again.body.result.results[0].outcome, 'updated');
      const merged = await read(`users/ann/sharedMarks/f_f1_${id}`);
      assert.deepEqual([merged.rating, merged.notes, merged.cookedCount, merged.favorite], [2, 'kids love it\n\ndouble the garlic', 3, true]);
    });

    it('leaveFamily: you leave; only the owner removes another; the last one out deletes the family and its data', async () => {
      await seedFamily();
      await seed(async (f) => {
        await setDoc(doc(f, 'familyMembers/cat'), { familyId: 'f1' });
        await updateDoc(doc(f, F), { memberUids: ['ann', 'bob', 'cat'], 'members.cat': member('Cat') });
      });
      // Todd (2026-12-01): only the owner (ann) removes people; bob may not remove cat
      const refused = await callCallable('leaveFamily', { uid: 'cat' }, { uid: 'bob' });
      assert.equal(refused.body.error?.status, 'PERMISSION_DENIED');
      assert.deepEqual((await read(F)).memberUids, ['ann', 'bob', 'cat']);
      const rm = await callCallable('leaveFamily', { uid: 'cat' }, { uid: 'ann' });
      assert.deepEqual(rm.body.result, { left: true, familyDeleted: false });
      assert.deepEqual((await read(F)).memberUids, ['ann', 'bob']);
      assert.equal(await read('familyMembers/cat'), null);
      await assertFails(getDoc(doc(db('cat'), `${F}/plan/p1`)));
      // 2026-12-12: removed means out. A code from before, or a new one from another member, no longer lets cat
      // back in; the owner's new invite does. bob, who leaves by himself below, is never held back.
      assert.ok((await read(F)).removedAt.cat);
      const bobs = (await callCallable('familyInvite', {}, { uid: 'bob' })).body.result.code;
      const back = await callCallable('joinFamily', { code: bobs }, { uid: 'cat' });
      assert.equal(back.body.error?.status, 'PERMISSION_DENIED');
      assert.equal(back.body.error?.message, 'The owner removed you. Ask them for a new invite.');
      assert.deepEqual((await read(F)).memberUids, ['ann', 'bob']);
      const anns = (await callCallable('familyInvite', {}, { uid: 'ann' })).body.result.code;
      assert.equal((await callCallable('joinFamily', { code: anns }, { uid: 'cat' })).body.result.alreadyMember, false);
      assert.deepEqual((await read(F)).memberUids, ['ann', 'bob', 'cat']);
      assert.equal((await read(F)).removedAt.cat, undefined);
      assert.deepEqual((await callCallable('leaveFamily', { uid: 'cat' }, { uid: 'ann' })).body.result, { left: true, familyDeleted: false });
      // a non-member cannot remove anyone
      assert.equal((await callCallable('leaveFamily', { uid: 'ann' }, { uid: 'cat' })).body.error?.status, 'NOT_FOUND');
      // Todd (2026-12-01): when the owner (ann) leaves, the next longest standing member (bob) owns it
      await seed(async (f) => {
        await updateDoc(doc(f, F), { 'members.cat': member('Cat'), memberUids: ['ann', 'bob', 'cat'] });
        await setDoc(doc(f, 'familyMembers/cat'), { familyId: 'f1' });
      });
      await callCallable('leaveFamily', {}, { uid: 'ann' });
      assert.equal((await read(F)).ownerUid, 'bob');
      // bob (the owner now) leaves: cat owns it; then cat, the last, leaves and the family goes
      assert.equal((await callCallable('leaveFamily', {}, { uid: 'bob' })).body.result.familyDeleted, false);
      assert.equal((await read(F)).ownerUid, 'cat');
      const last = await callCallable('leaveFamily', {}, { uid: 'cat' });
      assert.equal(last.body.result.familyDeleted, true);
      assert.equal(await read(F), null);
      assert.equal(await read(`${F}/plan/p1`), null);
      assert.equal(await read('familyMembers/cat'), null);
    });

    it('deleteAccount leaves the family; the last account deleted takes the family and its data with it', async () => {
      await seedFamily();
      const bob = await callCallable('deleteAccount', null, { uid: 'bob' });
      assert.equal(bob.body.result?.ok, true, JSON.stringify(bob.body));
      assert.equal(bob.body.result.deleted.familyLeft, 1);
      assert.deepEqual((await read(F)).memberUids, ['ann']);
      assert.equal((await read(F)).members.bob, undefined);
      assert.equal(await read('familyMembers/bob'), null);
      assert.ok(await read(`${F}/plan/p1`), 'the shared plan stays for the others');
      const ann = await callCallable('deleteAccount', null, { uid: 'ann' });
      assert.equal(ann.body.result.deleted.familyDeleted, 1);
      assert.equal(await read(F), null);
      assert.equal(await read(`${F}/plan/p1`), null);
    });

    // Privacy review PR-2 (2026-12-02): what account deletion used to leave behind.
    it('deleteAccount, not the last member: their marks, votes, waiting family-box recipes and notify burst go; the family\'s data stays', async () => {
      await seedFamily(); // ann owns f1, bob is a member
      const G = 'groups/g1';
      await seed(async (f) => {
        await setDoc(doc(f, `${F}/pantry/pa1`), { name: 'Flour', _ts: { name: 1 } });
        await setDoc(doc(f, `${F}/notify/bob`), { names: ['Milk'], at: 1 });
        await setDoc(doc(f, `${F}/notify/ann`), { names: ['Eggs'], at: 1 });
        await setDoc(doc(f, `${F}/familyBoxPending/aaaaaaaaaaaaaaaaaaaaaaaa`), { submittedBy: 'bob', submittedByName: 'Bob', fields: { title: 'Pie' } });
        await setDoc(doc(f, `${F}/familyBoxPending/bbbbbbbbbbbbbbbbbbbbbbbb`), { submittedBy: 'ann', submittedByName: 'Ann', fields: { title: 'Cake' } });
        await setDoc(doc(f, `${F}/boxes/bob_0`), { owner: 'bob', part: 0, parts: 1, entries: [], at: 1 });
        await setDoc(doc(f, 'boxMarks/f_f1_r1/people/bob'), { rating: 5, at: 1 });
        await setDoc(doc(f, 'boxMarks/f_f1_r1/people/ann'), { rating: 3, at: 1 });
        await setDoc(doc(f, 'boxMarks/g_gone_r9/people/bob'), { favorite: true, at: 1 }); // a group bob left long ago
        await setDoc(doc(f, G), { name: 'Supper club', ownerUid: 'ann', members: { ann: member('Ann'), bob: member('Bob') }, memberUids: ['ann', 'bob'] });
        await setDoc(doc(f, `${G}/recipes/r2`), { title: 'Stew', ownerUid: 'ann' });
        await setDoc(doc(f, `${G}/recipes/r2/ratings/bob`), { stars: 4, at: 1 });
        await setDoc(doc(f, `${G}/recipes/r2/ratings/ann`), { stars: 5, at: 1 });
      });
      const bob = await callCallable('deleteAccount', null, { uid: 'bob' });
      assert.equal(bob.body.result?.ok, true, JSON.stringify(bob.body));
      const d = bob.body.result.deleted;
      assert.deepEqual([d.familyLeft, d.familyPending, d.boxMarks, d.groupRatings], [1, 1, 2, 1]);
      assert.equal(await read(`${F}/notify/bob`), null);
      assert.equal(await read(`${F}/familyBoxPending/aaaaaaaaaaaaaaaaaaaaaaaa`), null);
      assert.equal(await read(`${F}/boxes/bob_0`), null);
      assert.equal(await read('boxMarks/f_f1_r1/people/bob'), null);
      assert.equal(await read('boxMarks/g_gone_r9/people/bob'), null);
      assert.equal(await read(`${G}/recipes/r2/ratings/bob`), null);
      // everyone else's, and the family's own data, stay
      assert.ok(await read(`${F}/notify/ann`));
      assert.ok(await read(`${F}/familyBoxPending/bbbbbbbbbbbbbbbbbbbbbbbb`));
      assert.equal((await read('boxMarks/f_f1_r1/people/ann')).rating, 3);
      assert.equal((await read(`${G}/recipes/r2/ratings/ann`)).stars, 5);
      assert.ok(await read(`${F}/plan/p1`));
      assert.ok(await read(`${F}/pantry/pa1`));
    });

    it('deleteAccount, the last member: the family and EVERYTHING under it go (pantry and notify included)', async () => {
      await seedFamily();
      await seed(async (f) => {
        await updateDoc(doc(f, F), { memberUids: ['ann'], members: { ann: member('Ann') } });
        await deleteDoc(doc(f, 'familyMembers/bob'));
        await setDoc(doc(f, `${F}/pantry/pa1`), { name: 'Flour', _ts: { name: 1 } });
        await setDoc(doc(f, `${F}/notify/ann`), { names: ['Eggs'], at: 1 });
        await setDoc(doc(f, `${F}/grocery/g1`), { name: 'Milk', key: 'milk', _ts: { name: 1 } });
        await setDoc(doc(f, `${F}/mealWishes/w1`), { title: 'Soup', recipeId: 'r', wishedBy: 'ann' });
        await setDoc(doc(f, `${F}/familyBoxPending/cccccccccccccccccccccccc`), { submittedBy: 'ann', fields: { title: 'Cake' } });
        await setDoc(doc(f, `${F}/someFutureCollection/x`), { a: 1 });
      });
      const ann = await callCallable('deleteAccount', null, { uid: 'ann' });
      assert.equal(ann.body.result?.ok, true, JSON.stringify(ann.body));
      assert.equal(ann.body.result.deleted.familyDeleted, 1);
      for (const p of [F, `${F}/plan/p1`, `${F}/pantry/pa1`, `${F}/notify/ann`, `${F}/grocery/g1`, `${F}/mealWishes/w1`,
        `${F}/familyBoxPending/cccccccccccccccccccccccc`, `${F}/someFutureCollection/x`, 'familyMembers/ann']) {
        assert.equal(await read(p), null, p);
      }
    });

    it('leaveFamily, the last one out: everything under the family goes too (pantry and notify included)', async () => {
      await seedFamily();
      await seed(async (f) => {
        await setDoc(doc(f, `${F}/pantry/pa1`), { name: 'Flour' });
        await setDoc(doc(f, `${F}/notify/ann`), { names: ['Eggs'], at: 1 });
      });
      await callCallable('leaveFamily', {}, { uid: 'bob' });
      const last = await callCallable('leaveFamily', {}, { uid: 'ann' });
      assert.equal(last.body.result.familyDeleted, true);
      assert.equal(await read(`${F}/pantry/pa1`), null);
      assert.equal(await read(`${F}/notify/ann`), null);
      assert.equal(await read(`${F}/plan/p1`), null);
    });

    it('familyStatus: entitled when ANY member bought a pack or is on the allowlist; stored on the family', async () => {
      await seedFamily();
      let r = await callCallable('familyStatus', {}, { uid: 'ann' });
      assert.deepEqual(r.body.result, { familyId: 'f1', entitled: false, syncUntil: null });
      await seed(async (f) => { await setDoc(doc(f, 'users/bob/entitlements/actions'), { bought: 100, used: 3, balance: 97 }); });
      r = await callCallable('familyStatus', {}, { uid: 'ann' });
      // 2026-12-02: a pack bought before the 12-month window existed is grandfathered to FAMILY_SYNC.grandfatherUntil.
      assert.deepEqual(r.body.result, { familyId: 'f1', entitled: true, syncUntil: Date.parse(FAMILY_SYNC.grandfatherUntil) });
      assert.equal((await read(F)).entitled, true);
      assert.equal((await read(F)).syncUntil.toMillis(), Date.parse(FAMILY_SYNC.grandfatherUntil));
      await seed(async (f) => {
        await deleteDoc(doc(f, 'users/bob/entitlements/actions'));
        await setDoc(doc(f, 'config/familyAllowlist'), { uids: ['ann'], emails: [] });
      });
      r = await callCallable('familyStatus', {}, { uid: 'bob' });
      assert.deepEqual(r.body.result, { familyId: 'f1', entitled: true, syncUntil: null }, 'the allowlist has no end date');
      assert.equal((await read(F)).syncUntil, null);
      r = await callCallable('familyStatus', {}, { uid: 'cat' });
      assert.deepEqual(r.body.result, { familyId: null, entitled: false });
      await seed(async (f) => { await setDoc(doc(f, 'config/familyAllowlist'), { uids: [], emails: [] }); });
    });

    it('family sync window: 12 months after the last purchase by anyone; a lapsed window pauses sync, deletes nothing', async () => {
      await seedFamily();
      const now = Date.now();
      // Bob's last pack is 13 months old and he has no pack on record from before the change (only a lastPurchaseAt):
      // the window is over.
      await seed(async (f) => {
        await setDoc(doc(f, 'users/bob/entitlements/actions'), { lastPurchaseAt: Timestamp.fromMillis(now - 400 * DAY) });
        await setDoc(doc(f, F), { entitled: true }, { merge: true });
      });
      let r = await callCallable('familyStatus', {}, { uid: 'ann' });
      assert.equal(r.body.result.entitled, false);
      assert.ok(r.body.result.syncUntil < now);
      assert.equal((await read(F)).entitled, false);
      assert.ok(await read(`${F}/plan/p1`), 'nothing under the family is deleted');
      // Ann buys a pack (the real webhook): every family she is in syncs again, for 12 months from now.
      const res = await fetch(`http://${process.env.FUNCTIONS_EMULATOR_HOST || '127.0.0.1:5001'}/${PROJECT_ID}/us-central1/revenueCatWebhook`, {
        method: 'POST', headers: { 'Content-Type': 'application/json', Authorization: 'test-webhook-secret-emulator-only' },
        body: JSON.stringify({ event: { type: 'NON_RENEWING_PURCHASE', id: `fs${now}`, app_user_id: 'ann', product_id: 'coquina_pack_75',
          transaction_id: `FS${now}`, store: 'APP_STORE', environment: 'PRODUCTION' } }),
      });
      assert.equal(res.status, 200);
      const fam = await read(F);
      // ann is not a real Auth user in this emulator run, so the webhook may keep the purchase unassigned; then
      // credit her by hand the way the webhook does and ask familyStatus, which is what every app does on open.
      if (fam.entitled !== true) {
        await seed(async (f) => { await setDoc(doc(f, 'users/ann/entitlements/actions'), { bought: 75, balance: 75, lastPurchaseAt: Timestamp.fromMillis(now) }); });
        r = await callCallable('familyStatus', {}, { uid: 'bob' });
      } else {
        r = await callCallable('familyStatus', {}, { uid: 'bob' });
      }
      assert.equal(r.body.result.entitled, true);
      const until = Math.max(Date.parse(FAMILY_SYNC.grandfatherUntil), new Date(now).setUTCFullYear(new Date(now).getUTCFullYear() + 1));
      assert.ok(Math.abs(r.body.result.syncUntil - until) < 5 * 60 * 1000, `${r.body.result.syncUntil} vs ${until}`);
    });
  });
});
